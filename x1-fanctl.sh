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
ON_TEMP=58000    # 满速阈值（毫摄氏度）
OFF_TEMP=50000   # 停转阈值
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
    t=$(cat "$ZONE/temp" 2>/dev/null)
    case "$t" in
        ''|*[!0-9]*) t=99999 ;;  # 读数异常时按过热处理，风扇拉满
    esac
    if [ "$t" -ge "$ON_TEMP" ] && [ "$state" -ne "$FULL" ]; then
        state=$FULL
        echo $FULL > "$CDEV/cur_state"
    elif [ "$t" -le "$OFF_TEMP" ] && [ "$state" -ne 0 ]; then
        state=0
        echo 0 > "$CDEV/cur_state"
    fi
    sleep 2
done
