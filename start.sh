#!/bin/sh
# RhinoPi X1 风扇控制交互入口

SCRIPT_DIR=$(CDPATH= cd "$(dirname "$0")" && pwd)
SERVICE_NAME=x1-fanctl.service
SERVICE_SCRIPT=/usr/local/bin/x1-fanctl.sh

run_manual() {
    script_path=$1
    if [ ! -f "$SCRIPT_DIR/$script_path" ]; then
        echo "找不到脚本：$SCRIPT_DIR/$script_path"
        return 1
    fi
    sudo "$SCRIPT_DIR/$script_path"
}

show_service_status() {
    sudo systemctl status --no-pager "$SERVICE_NAME"
}

install_or_start_service() {
    if ! command -v systemctl >/dev/null 2>&1; then
        echo "当前系统未找到 systemctl，无法设置自启动服务。"
        return 1
    fi

    if sudo systemctl is-active --quiet "$SERVICE_NAME"; then
        echo "风扇服务已经运行，当前状态如下："
        show_service_status
        return
    fi

    if [ ! -f "/etc/systemd/system/$SERVICE_NAME" ] || [ ! -x "$SERVICE_SCRIPT" ]; then
        echo "未检测到完整安装，正在安装风扇服务..."
        if ! sudo cp "$SCRIPT_DIR/x1-fanctl.sh" "$SERVICE_SCRIPT"; then
            echo "复制服务脚本失败。"
            return 1
        fi
        if ! sudo chmod +x "$SERVICE_SCRIPT"; then
            echo "设置服务脚本权限失败。"
            return 1
        fi
        if ! sudo cp "$SCRIPT_DIR/x1-fanctl.service" "/etc/systemd/system/$SERVICE_NAME"; then
            echo "复制 systemd 服务文件失败。"
            return 1
        fi
        if ! sudo systemctl daemon-reload; then
            echo "systemd 配置重载失败。"
            return 1
        fi
    else
        echo "服务文件已安装但当前未运行，正在启用并启动..."
    fi

    if sudo systemctl enable --now "$SERVICE_NAME"; then
        echo "风扇服务已设置为开机自启动并立即启动："
    else
        echo "启用或启动服务失败，当前状态如下："
    fi
    show_service_status
}

set_threshold() {
    printf '请输入满速启动温度 ON_TEMP（摄氏度，需高于停转阈值 50°C，例如 58.00）：'
    IFS= read -r threshold || return

    if ! awk -v value="$threshold" 'BEGIN {
        if (value !~ /^[0-9]+([.][0-9]+)?$/) exit 1
        parts = split(value, decimal, /[.]/)
        if (parts == 2 && length(decimal[2]) > 3) exit 1
        if ((value + 0) <= 50) exit 1
    }'; then
        echo "输入无效。请输入大于 50°C、最多三位小数的温度。"
        return 1
    fi

    milli_temp=$(awk -v value="$threshold" 'BEGIN { printf "%.0f", value * 1000 }')
    manual_script="$SCRIPT_DIR/fan_control.sh"
    visual_script="$SCRIPT_DIR/fan_control2.sh"
    service_source="$SCRIPT_DIR/x1-fanctl.sh"

    for script_path in "$manual_script" "$visual_script" "$service_source"; do
        if [ ! -f "$script_path" ] || ! grep -q '^ON_TEMP=' "$script_path"; then
            echo "脚本不存在或找不到 ON_TEMP 配置：$script_path"
            return 1
        fi
    done

    if ! sed -i "s/^ON_TEMP=.*/ON_TEMP=$threshold/" "$manual_script" "$visual_script"; then
        echo "更新手动控制脚本失败。"
        return 1
    fi
    if ! sed -i "s/^ON_TEMP=.*/ON_TEMP=$milli_temp/" "$service_source"; then
        echo "更新服务脚本失败。"
        return 1
    fi

    printf '已更新手动脚本阈值：ON_TEMP=%s°C\n' "$threshold"
    printf '已更新服务脚本阈值：ON_TEMP=%s 毫摄氏度\n' "$milli_temp"

    if [ -e "$SERVICE_SCRIPT" ]; then
        if ! sudo sed -i "s/^ON_TEMP=.*/ON_TEMP=$milli_temp/" "$SERVICE_SCRIPT"; then
            echo "仓库脚本已更新，但更新系统服务脚本失败。"
            return 1
        fi
    fi

    if sudo systemctl cat "$SERVICE_NAME" >/dev/null 2>&1; then
        echo "正在重启风扇服务以应用新阈值..."
        if sudo systemctl restart "$SERVICE_NAME"; then
            show_service_status
        else
            echo "服务重启失败，请检查服务状态："
            show_service_status
        fi
    else
        echo "服务尚未安装；安装服务后将使用新阈值。"
    fi
}

while :; do
    echo
    echo "===== RhinoPi X1 风扇控制 ====="
    echo "1) 普通输出版（sudo ./fan_control.sh）"
    echo "2) 可视化进度条版（sudo ./fan_control2.sh）"
    echo "3) 安装并设置开机自启动服务 / 查看服务状态"
    echo "4) 修改满速启动温度阈值"
    echo "0) 退出"
    printf '请选择：'

    IFS= read -r choice || break
    case "$choice" in
        1) run_manual fan_control.sh ;;
        2) run_manual fan_control2.sh ;;
        3) install_or_start_service ;;
        4) set_threshold ;;
        0) break ;;
        *) echo "无效选项，请重新选择。" ;;
    esac
done
