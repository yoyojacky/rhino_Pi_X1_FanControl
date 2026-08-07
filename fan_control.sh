#!/bin/sh
# RhinoPi X1 静音风扇控制（开关式）
#
# 背景：板载风扇由 pwm-fan 驱动以 ~64Hz 低频 PWM 斩波驱动，
# 中间档位（1-4）会产生明显啸叫，只有 0（停）和 5（满速，恒定导通）安静。
# 因此本服务采用带迟滞的开关控制：>= ON_TEMP 满速，<= OFF_TEMP 停转。
#
# 安全：本服务退出（含 systemctl stop）时恢复内核自动温控兜底。

ZONE=/sys/class/thermal/thermal_zone2        # cpuss-1
CDEV=/sys/class/thermal/cooling_device7      # pwm-fan
ON_TEMP=58.00    # 满速阈值
OFF_TEMP=50.00   # 停转阈值
FULL=5

# 接管前关闭内核对该温控区的自动调速（该区只绑定了 pwm-fan）
echo disabled > "$ZONE/mode"

restore() {
    echo enabled > "$ZONE/mode" 2>/dev/null
    exit 0
}
trap restore TERM INT

state=0
echo 0 > "$CDEV/cur_state"

while true; do
    t_raw=$(cat "$ZONE/temp" 2>/dev/null)
    # 温度单位转换：毫摄氏度 → 摄氏度
    t=$(echo "scale=2; $t_raw / 1000.0" | bc)
    echo -e "\e[32;40m 当前温度\e[0m\e[33;40m: $t\e[0m\e[32;40m摄氏度\e[0m"

    # 校验温度是否合法数字，异常强制拉满风扇
    case "$t" in
        ''|*[!0-9.]*)
            t=$ON_TEMP
            ;;
    esac

    # bc 返回 1 代表条件成立，0 不成立
    # 温度 >= 开启阈值 且 当前不是满速
    if [ $(echo "$t >= $ON_TEMP" | bc) -eq 1 ] && [ "$state" -ne "$FULL" ]; then
        state=$FULL
        echo $FULL > "$CDEV/cur_state"
        echo "温度超标，风扇拉满全速"
    # 温度 <= 关闭阈值 且 当前不是停止状态
    elif [ $(echo "$t <= $OFF_TEMP" | bc) -eq 1 ] && [ "$state" -ne 0 ]; then
        state=0
        echo 0 > "$CDEV/cur_state"
        echo "温度回落，风扇停止运转"
    fi

    sleep 2
done
