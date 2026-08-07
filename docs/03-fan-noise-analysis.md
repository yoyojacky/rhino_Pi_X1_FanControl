# 03 风扇啸叫根因分析（底层调查全过程）

## 症状

板子开机后风扇恒速运转，发出固定音调的啸叫/嗡嗡声。用户怀疑 PWM 频率或占空比不合适——**怀疑基本正确**。

## 结论（TL;DR）

1. 风扇由内核 `pwm-fan` 驱动控制，设备树中配置的 PWM 周期是 **15,655,232 ns ≈ 64Hz**——落在人耳最敏感的可闻频段内
2. 风扇的驱动线是 **TLMM GPIO9**（非硬件 PWM 输出引脚；kalama TLMM 没有风扇可用的 PWM 功能），厂商驱动以低频斩波方式驱动它
3. 64Hz 方波斩波 = 风扇每秒通断 64 次，电磁与机械脉冲激发 audible 噪声；只有 0%（停）和 100%（恒定导通）两种占空比是干净的
4. 原温控策略 35°C 即起转，而待机温度恰好在 34~37°C 徘徊 → 风扇永远以 1 档恒速啸叫
5. 修复：用户态开关式温控服务（见 [04](04-fan-control-service.md)），只用"停 / 满速"两个干净状态

## 调查过程与证据

### 1. 确认风扇在 thermal 框架中的位置

```
/sys/class/thermal/cooling_device7: type=pwm-fan, max_state=5
绑定关系（thermal_zone2 = cpuss-1，CPU 温度区）：
  cdev0 → trip_2 (0°C)      # 关
  cdev1 → trip_3 (35°C)     # 1 档  ← 待机 36.5°C 时命中，风扇常转
  cdev2 → trip_4 (60°C)     # 2 档
  cdev3 → trip_5 (70°C)     # 3 档
  cdev4 → trip_6 (80°C)     # 4 档
  cdev5 → trip_7 (90°C)     # 5 档
同区另有 115°C 被动降频 trip（cpufreq 冷却兜底）
```

### 2. 设备树 pwm-fan 节点（/proc/device-tree/soc/pwm-fan）

- `compatible = "pwm-fan"`（厂商有定制属性）
- `cooling-levels = <0 51 102 153 204 255>` —— 6 档，每档 20% 步进
- `pwms = <&pm8550_lpg 4 15655232>` —— 引用 PM8550 电源芯片 LPG（LED PWM）通道 4，
  **周期 15,655,232 ns ≈ 63.9Hz**（DT 单元为大端，原始字节 `00 EF 41 40`）
- `company_fan_gpio = <&tlmm 9 0>` —— 厂商自定义属性，TLMM GPIO9，高有效
- `pinctrl-0` → `fan_pwm_active`（TLMM 中名为 `fan`/`fan_pwm_active` 的引脚组）

### 3. 供电路径

- 设备树另有 `soc:fan-power` 节点：`regulator-fixed` 固定电源，使能脚为 TLMM GPIO43，
  带 `regulator-always-on` → 风扇电源常开（运行时已确认 `regulator.15 state=enabled`）
- 因此风扇停/转完全由驱动线（GPIO9 斩波）决定

### 4. 排除"使用真正的硬件 PWM"的可能性

- PM8550 LPG 通道存在于 `/sys/kernel/debug/pwm`（pwmchip0：red/green/blue LED、DSI 背光、pwm-fan 占通道 4）
- 实验：解绑 pwm-fan 驱动 → 导出 LPG pwm4 → 设 25kHz / 20%、25kHz / 100% → **风扇均不转**
  （注意：此时 GPIO9 因厂商驱动 remove 不干净处于泄漏/未知状态，实验有干扰，不能 100% 排除 LPG 通路；
  但结合下一点，驱动线走 GPIO9 的判断成立）
- TLMM 的 pinmux-functions 中**没有任何风扇可用的 PWM 功能**（仅 gpio50 有 tsense_pwm），
  而 DT 里风扇引脚组就挂在 GPIO9 上 → 厂商是用软件定时器翻转 GPIO9 来产生 PWM（bit-bang）
- 旁证：64Hz 不是 PM8550 LPG 硬件能合成的频率（19.2MHz 时钟经固定分频得不出 63.9Hz），
  进一步说明这个周期是软件 bit-bang 定时器用的

### 5. 逐档听感实测（用户确认）

| 档位 | 占空比 | 听感 |
|---|---|---|
| 0 | 0% | 无声 |
| 1 | 20% | 明显啸叫 |
| 2 | 40% | 明显啸叫 |
| 3 | 60% | 有啸叫 |
| 4 | 80% | 有啸叫 |
| 5 | 100% | **平稳风声，几乎无啸叫** |

与"64Hz 斩波"理论完全吻合：占空比越接近两端脉冲越稀疏/越连续，
100% 时没有开关动作，等效直流供电，只剩气动噪声。

### 6. 为什么非 100% 占空比会啸叫（机理）

64Hz 方波直接斩风扇的驱动/供电：

- **电磁激励**：每次通断，电机绕组电流阶跃，线圈受电磁力冲击产生振动；
  64Hz 基频及其谐波（128Hz、192Hz、256Hz…）都在人耳可闻且敏感的范围
- **机械激励**：转矩以 64Hz 脉动，转子/轴承/扇叶被周期性"踹"，低速时表现为嗡嗡声与颤动
- **内部驱动电路受冲击**：无刷风扇内部的驱动板和输入电容每秒被 64 次大电流阶跃充电，
  电容压电效应与电感振动也会发声
- 对比：100% 占空比 = 纯直流，无任何开关激励，只剩风声（气动噪声，频谱宽而柔和，不刺耳）

### 7. 生产端（厂商）应该怎么做

按优先级：

1. **把风扇接到真正的硬件 PWM 输出，频率 ≥20kHz（行业标准 25kHz）**
   - 4 线风扇的正确接法：电源恒定供电，PWM 控制线接硬件 PWM 源，21~28kHz
   - 板上有现成的 PM8550 LPG 通道，但它是**电流阱（current sink）**输出，
     需上拉电阻/电平转换才能当电压 PWM 用——硬件设计时要考虑这一点
2. **若只能 2 线斩波供电**：PWM 频率同样要 ≥20kHz，由硬件 PWM + MOSFET 实现；
   不能用软件 GPIO 翻转做高频（kHz 级 hrtimer 翻转 GPIO 的 CPU 开销和抖动都不可接受，
   这大概也是厂商退而用 64Hz 的原因）
3. **软件保底**：设备树 `pwms` 周期 / 驱动定时器频率是这次问题的直接来源；
   即便维持现有硬件，64Hz 也是糟糕的选择
4. 温控策略兜底：起转温度设在合理水平（原 35°C 低于待机温度，等于常转）

## 关键文件/路径速查（板子上）

| 项目 | 路径 |
|---|---|
| 风扇冷却设备 | `/sys/class/thermal/cooling_device7`（pwm-fan, state 0~5） |
| CPU 温控区 | `/sys/class/thermal/thermal_zone2`（cpuss-1, mode/temp/trip_point_*） |
| DT pwm-fan 节点 | `/proc/device-tree/soc/pwm-fan` |
| 风扇电源 regulator | `/sys/class/regulator/regulator.15`（fan-power, GPIO43, always-on） |
| 风扇驱动引脚 | TLMM GPIO9（sysfs 编号 310 = 基址 301 + 9） |
| LPG 调试 | `/sys/kernel/debug/pwm`（pwmchip0 = pm8550@1 pwm@e800，ch4=pwm-fan） |

## 遗留风险与备注

- 解绑过 pwm-fan 驱动后发现其 remove 路径有资源泄漏迹象（GPIO9 解绑后仍 EBUSY，
  pinmux 显示 MUX UNCLAIMED 但 gpiolib 认为已占用），重启可恢复；当前方案不再解绑该驱动，无影响
- 中间档位（1~4）在硬件层面无法变安静，除非厂商改硬件/驱动（见上节）
- 64Hz 周期的解读基于 DT 大端字节解码 + 听感实测 + LPG 频率不可能性三方互证；
  "bit-bang GPIO9" 这一推断证据充分但未读驱动源码验证
