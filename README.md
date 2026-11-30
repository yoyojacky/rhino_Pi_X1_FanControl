# rhino_Pi_X1_FanControl

犀牛派 X1（RhinoPi X1）静音风扇控制脚本 —— 解决原厂风扇"开机即啸叫"的问题。

风扇的噪音忍不了，看到大佬已经写了脚本，添砖加瓦。

## 背景：为什么风扇会啸叫？

X1 的板载风扇由内核 `pwm-fan` 驱动以 **约 64Hz 的低频 PWM** 斩波驱动（软件翻转 GPIO 模拟 PWM），正好落在人耳最敏感的可闻频段：

- 中间档位（1~4 档，20%~80% 占空比）：**明显啸叫/嗡嗡声**
- 0 档（停转）和 5 档（满速，恒定导通等效直流）：**安静**

更糟的是原厂温控策略 35°C 起转，而整机待机温度恰好在 34~37°C 徘徊 —— 于是风扇从开机起就永远以 1 档啸叫。

完整的底层排查过程（设备树、供电路径、逐档听感实测、机理分析）见
[docs/03-fan-noise-analysis.md](docs/03-fan-noise-analysis.md)，
给厂商的改进建议见 [docs/06-vendor-feedback(1).md](docs/06-vendor-feedback%281%29.md)。

## 解决思路

既然中间档位注定吵，那就**只用"停 / 满速"两个干净的档位**，做带迟滞的开关式（bang-bang）控制：

- 温度 **≥ 58°C** → 风扇满速（5 档）
- 温度 **≤ 50°C** → 风扇停转（0 档）
- 50~58°C 之间保持原状态（迟滞，避免风扇频繁启停）

脚本接管风扇前会关闭内核对该温控区的自动调速；退出时（含 `systemctl stop`、`Ctrl+C`）自动恢复内核温控兜底，读数异常时按过热处理强制拉满风扇，安全可靠。

## 文件说明

| 文件 | 说明 |
|---|---|
| `start.sh` | 交互式入口，可选择手动运行模式、安装/查看 systemd 服务，以及修改满速启动温度 |
| `fan_control.sh` | 交互运行版，逐行打印当前温度，状态变化时提示 |
| `fan_control2.sh` | 交互运行可视化版，终端进度条原地刷新，带颜色状态指示 |
| `x1-fanctl.sh` | 守护进程版，无输出、纯整数运算（不依赖 `bc`），配合 systemd 使用 |
| `x1-fanctl.service` | systemd 服务单元，开机自启、异常自动重启 |
| `docs/` | 风扇啸叫根因分析、厂商反馈等调查文档 |
| `imgs/` | 运行效果截图 |

## 使用方法

> 所有操作都需要在 X1 板子上执行（SSH 或串口登录 AidLux），且需要 root 权限（写 sysfs）。

### 一站式菜单

在仓库目录运行菜单入口：

```bash
chmod +x start.sh
./start.sh
```

菜单示例：

```text
===== RhinoPi X1 风扇控制 =====
1) 普通输出版（sudo ./fan_control.sh）
2) 可视化进度条版（sudo ./fan_control2.sh）
3) 安装并设置开机自启动服务 / 查看服务状态
4) 修改满速启动温度阈值
0) 退出
请选择：
```

选择手动模式后会通过 `sudo` 启动对应脚本。选择服务选项时，如果服务已运行会显示状态；如果尚未安装，会安装脚本和服务文件并启用开机自启动、立即启动服务。阈值选项会同步修改仓库中的三个控制脚本；如果 systemd 服务已安装，也会更新系统中的服务脚本并重启服务。

### 方式一：手动临时运行（适合体验/调阈值）

交互版依赖 `bc`（AidLux 自带，若无则 `sudo apt install bc`）：

```bash
chmod +x fan_control.sh fan_control2.sh

# 普通输出版
sudo ./fan_control.sh

# 或可视化进度条版
sudo ./fan_control2.sh
```

运行效果：

![fan_control.sh 运行效果](imgs/fan_control.png)

![fan_control2.sh 可视化进度条](imgs/fan_control2.png)

`Ctrl+C` 退出，脚本会自动恢复内核自动温控。

### 方式二：systemd 开机自启（推荐长期使用）

```bash
# 安装脚本与服务
sudo cp x1-fanctl.sh /usr/local/bin/
sudo chmod +x /usr/local/bin/x1-fanctl.sh
sudo cp x1-fanctl.service /etc/systemd/system/

# 启用并立即启动
sudo systemctl daemon-reload
sudo systemctl enable --now x1-fanctl.service
```

### 自定义温度阈值

可在 `./start.sh` 菜单中选择“修改满速启动温度阈值”，输入摄氏度数值（需高于停转阈值 50°C，最多三位小数）。菜单会同步更新仓库里的手动脚本和服务脚本；如果 systemd 服务已安装，也会更新 `/usr/local/bin/x1-fanctl.sh` 并重启服务。

也可以手动编辑脚本开头的变量（注意单位不同）：

- `fan_control.sh` / `fan_control2.sh`：`ON_TEMP=58.00`（摄氏度）
- `x1-fanctl.sh`：`ON_TEMP=58000`（毫摄氏度）

手动修改已安装的服务脚本后，重启服务使其生效：`sudo systemctl restart x1-fanctl`

## 运行状态查看

```bash
# 服务运行状态
systemctl status x1-fanctl

# 当前 CPU 温度（毫摄氏度 ÷ 1000 = 摄氏度）
cat /sys/class/thermal/thermal_zone2/temp

# 当前风扇档位（0 = 停转，5 = 满速）
cat /sys/class/thermal/cooling_device7/cur_state

# 停止服务（自动恢复内核温控）
sudo systemctl stop x1-fanctl
```

`systemctl status` 正常时应显示 `active (running)`。实测待机温度（34~50°C）下风扇停转完全无声，高负载超过 58°C 时满速介入，温度回落到 50°C 以下自动停转。

## 感谢

- 感谢原作者：徐佳宇 [帖子](https://forum.aidlux.com/t/topic/74831?u=xujiayuxian)
- 感谢番茄ROS机器人
- 感谢我自己哈哈
- 感谢SimonLiu 提供了启动脚本

## License

见 [LICENSE](LICENSE)。
