# 自动灌溉（水泵自动模式）v1

日期：2026-12-13
分支：`feat/market-order-partial`
基线：`fab2eb7`

## 1. 这次补的是什么

水网早就做到“洒水器自动灌溉”：只要水泵在转，`WaterNetwork._settle_network` 就会挑出覆盖范围内已开垦、有作物、湿度 < 0.98 的格子，按需求分水、经 `SoilManager.apply_irrigation` 落到土里。

缺的只有最前面一段：**水泵必须玩家站在旁边按住 E**（`player.gd::_begin_pump_hold`）。人一松手泵就停，所以整条链路实际上还是手动的。这一版补的是“泵自己决定开/停”，也就是自动化阶梯的第一级。

## 2. 规则

每台水泵多一个 `auto` 开关（默认关，仍旧沿用原来的手动按住 E）。

自动判定发生在每个 10 分钟 tick 的结算**之前**（`_apply_auto_pumps`），因此决定了开就是这一 tick 真的产水，决定了停就不会产水、也不会产生溢流。

| 当前状态 | 条件 | 结果 |
| --- | --- | --- |
| 已停机 | 覆盖范围内有缺水格（已开垦 + 有作物 + 湿度 < 0.98） | 启动 |
| 已停机 | 网络最低水位 < `low_ratio`（默认 35%） | 启动补库 |
| 已停机 | 以上都不满足 | 保持待机 |
| 已运行 | 有缺水格 | 继续 |
| 已运行 | 水位 < `high_ratio`（默认 95%） | 继续 |
| 已运行 | 不缺水且水位 ≥ 95% | 停机 |

- 用“低水位启动 / 高水位停机”做滞回，区间内维持原状态，避免每 10 分钟抖动。
- 没有水箱的网络，水位记为“无”，只看缺水格。
- 设施停用、耐久不足、水源失效三种硬门控一律停机，并写进 `pump_auto_reason()` 供台账与面板显示。

## 3. 数据与接口

- `data/buildings.json` → `water_pump.water.automation`：`auto_available` / `auto_default` / `low_ratio` / `high_ratio` / `balance_note`。
- `WaterNetwork.set_pump_auto(instance_id, auto)`，也可走 `command_device(..., "set_pump_auto", {"auto": true})`。
- 只读：`pump_auto()`、`pump_auto_reason()`；`get_device_connection_state()` 增加 `auto` / `auto_reason`；`snapshot()` 增加 `auto_pump_count`。
- 关闭自动会立刻把泵停机，不会留下“自动开起来、切回手动后还在转”的泵。

## 4. 存档

- 水网块 `schema_version` 2 → **3**，`pump_states.<id>` 增加 `auto`。
- 老档（v2 及更早）没有该字段：按**手动**读入，绝不因为读档把泵点着。
- 读档同样不会把 `active` 变成自动启动，`active` 仍以存档值为准并受设施状态校验。

## 5. 测试

`tests/test_irrigation_auto.tscn` —— 56 通过 / 0 失败，覆盖：

- 定义与默认值（含阈值缺口写明“待平衡参数”）
- 开启/关闭、切回手动立刻停机、非水泵与远离水源的拒绝
- 缺水启动并实际灌溉（9 WU 产水、6 WU 接纳、3 WU 进箱、守恒差 0）
- 满水且不缺水停机、无溢流
- 滞回区间（50% 保持停机、<35% 补库、区间内运行中继续、≥95% 停机）
- 手动泵完全不被接管
- 设施停用后停机
- 存档往返与 v2 老档兼容

回归（本机 Linux headless，同一 HEAD）：

| 套件 | 结果 |
| --- | --- |
| test_water_network | 68 / 0 |
| test_water_save | 28 / 0 |
| test_water_valve | 44 / 0 |
| test_water_diagnostics | 47 / 0 |
| test_scheduler_facility | 44 / 0 |
| test_facility_durability | 28 / 0 |
| test_facility_interaction | 25 / 0 |

## 6. 界面与截图

设施管理面板（`B`）的「已建设施」里，水泵行会显示 `自动模式：运行中 · 自动：水箱低于 35%` 这样的实时原因，右侧按钮变成「切到手动」。工坊管理站的设施台账用同一套文案。

![自动水泵的设施面板](../screenshots/irrigation_auto_panel.png)

截图命令（Linux headless + Xvfb，实跑无脚本报错）：

```
godot --path . --resolution 1280x820 -- --demo --facility-ui --auto-pump --panel-scroll=0.42 --noon --shot
```

新增两个截图专用调试参数：`--auto-pump`（把演示水泵切到自动并跑一个 tick，让面板显示真实判定）与 `--panel-scroll=<0–1>`（把面板滚动到指定位置，便于截到靠下的行）。

## 7. 明确没做

- **没有油耗/电费**：自动泵不消耗任何资源，所以“全自动”目前是纯收益。等动力与能源设施（风车/水轮、燃料）落地后再补运行成本。
- **没有按天配额**：不会因为连续灌溉抽干地下水，水源目前是无限的。
- **没有自动播种/收获**：这一版只解决“水”，播种与收割仍是玩家操作。
- **没有 Android 真机验收**：本机无 SDK/设备，只做了 headless 与源码级验证。
- **Windows 人工点测未做**：上面那张是 Linux + Xvfb 的实机渲染截图，不是 Windows 桌面点击验收。
- `ci.yml` 未登记本套件（PAT 缺 `workflow` scope，推不上去，与之前几轮同一阻塞）。
