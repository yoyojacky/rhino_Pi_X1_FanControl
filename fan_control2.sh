#!/bin/sh
# RhinoPi X1 静音风扇控制（开关式）- 可视化版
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

# 可视化配置（可根据终端宽度调整 BAR_WIDTH）
BAR_WIDTH=30
TEMP_MIN=30      # 进度条起始温度（对应空条）
TEMP_MAX=80      # 进度条满格温度（对应满条）

# ANSI 颜色
C_RST="\033[0m"
C_DIM="\033[2m"
C_BLD="\033[1m"
C_GRN="\033[32m"
C_YLW="\033[33m"
C_RED="\033[31m"

# 接管前关闭内核对该温控区的自动调速（该区只绑定了 pwm-fan）
echo disabled > "$ZONE/mode"

restore() {
    printf "\n\033[K${C_RST}正在恢复内核自动温控...\n"
    echo enabled > "$ZONE/mode" 2>/dev/null
    exit 0
}
trap restore TERM INT

state=0
echo 0 > "$CDEV/cur_state"

# 清屏并打印静态标题（只执行一次）
printf "\033[2J\033[H"
printf "${C_BLD}RhinoPi X1 静音风扇控制器${C_RST}\n"
printf "${C_DIM}停转≤${OFF_TEMP}°C  |  满速≥${ON_TEMP}°C${C_RST}\n\n"

# 生成并打印进度条（原地刷新）
draw_bar() {
    _t="$1"

    # 计算填充长度（整数）
    _filled=$(echo "scale=0; (_t - $TEMP_MIN) * $BAR_WIDTH / ($TEMP_MAX - $TEMP_MIN)" | bc 2>/dev/null)
    case "$_filled" in
        ''|*[!0-9]*) _filled=0 ;;
    esac
    if [ "$_filled" -lt 0 ]; then _filled=0; fi
    if [ "$_filled" -gt "$BAR_WIDTH" ]; then _filled=$BAR_WIDTH; fi
    _empty=$((BAR_WIDTH - _filled))

    # 根据温度选择颜色与状态文字
    if [ $(echo "$_t >= $ON_TEMP" | bc) -eq 1 ]; then
        _color="$C_RED"
        _status="◈ FULL SPEED"
    elif [ $(echo "$_t >= $OFF_TEMP" | bc) -eq 1 ]; then
        _color="$C_YLW"
        _status="○ STANDBY   "
    else
        _color="$C_GRN"
        _status="○ OFF       "
    fi

    # 构建进度条字符串
    _bar=""
    i=0
    while [ $i -lt "$_filled" ]; do
        _bar="${_bar}█"
        i=$((i + 1))
    done
    i=0
    while [ $i -lt "$_empty" ]; do
        _bar="${_bar}░"
        i=$((i + 1))
    done

    # 原地刷新：\r 回到行首，\033[K 清到行尾
    printf "\r\033[K${_color}${C_BLD}${_t}°C${C_RST} ${_color}[${_bar}]${C_RST} ${_color}${_status}${C_RST}"
}

while true; do
    t_raw=$(cat "$ZONE/temp" 2>/dev/null)
    # 温度单位转换：毫摄氏度 → 摄氏度
    t=$(echo "scale=2; $t_raw / 1000.0" | bc)

    # 校验温度是否合法数字，异常强制拉满风扇
    case "$t" in
        ''|*[!0-9.]*)
            t=$ON_TEMP
            ;;
    esac

    # 绘制进度条（同一行原地更新，不刷屏）
    draw_bar "$t"

    # 带迟滞的开关控制
    if [ $(echo "$t >= $ON_TEMP" | bc) -eq 1 ] && [ "$state" -ne "$FULL" ]; then
        state=$FULL
        echo $FULL > "$CDEV/cur_state"
    elif [ $(echo "$t <= $OFF_TEMP" | bc) -eq 1 ] && [ "$state" -ne 0 ]; then
        state=0
        echo 0 > "$CDEV/cur_state"
    fi

    sleep 2
done
