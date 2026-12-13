# 动力设施（风车 / 水轮）与水泵耗能 v1

日期：2026-12-13
分支：`feat/market-order-partial`
基线：`605fb6c`（自动灌溉）

## 1. 为什么加这一层

上一轮（自动灌溉）解决了“泵自己开”，但自动泵不耗任何东西——建一台泵就等于永久免费灌溉，自动化成了纯收益，玩家没有取舍。这一版给自动化接上代价：

- 自动模式必须有动力源（风车或水轮）在**半径 4 格**内；
- 动力不足时按比例降速，不是“要么全有要么全无”；
- 手动摇泵不受限制——玩家自己出力就是动力，所以开局仍然可以先手动种地。

## 2. 两种动力源

| 设施 | 占地 | 成本 | 出力 | 特点 |
| --- | --- | --- | --- | --- |
| 风车 | 2×2 | 木料 8 + 石料 4 + 木板 3 | 9000 × 风力因子 | 随天气变化：晴天最弱、雷暴最强 |
| 水轮 | 2×2 | 木料 6 + 石料 8 | 9000（恒定） | 必须紧挨水面才能架，不受天气影响 |

风力因子 = `0.30 + 1.0 × 天气风强`，上限 1.15。天气风强沿用 `data/weather_visual.json` 的 `wind.levels`（晴 0.05 / 多云 0.15 / 雨 0.45 / 暴 0.85），所以：

| 天气 | 风车因子 | 风车出力 | 单泵动力比 |
| --- | --- | --- | --- |
| 晴 | 0.35 | 3150 | 35% |
| 多云 | 0.45 | 4050 | 45% |
| 雨 | 0.75 | 6750 | 75% |
| 暴 | 1.15 | 10350 | 100%（封顶） |

一台满功率风车刚好带动一台满速水泵；雷暴天一台能带一台还有余量，晴天要两台才够。

## 3. 结算顺序与实现边界

1. 风车/水轮是**被动设施**：`simulation_profile.module = "none"`，不进入 `FacilitySimulationService` 的 tick 批处理，也没有自己的存档字段。
2. `WaterNetwork._settle_network` 每个 tick 在决定自动泵开停、算产水量时，按需调用 `PowerSources.supply_for_pump()` 现算动力。
3. 自动泵：动力为 0 直接不启动，原因写「自动：没有动力（半径 4 格内没有运转的风车或水轮）」；动力 0–100% 之间照常运行但产水按倍率打折，原因里带「动力 62%」。
4. 手动泵：`manual_ok = true`，不吃动力、不降速。
5. 动力源停用、耐久归零、被拆除，下一 tick 立刻断供。

这样既没有引入第二套电网拓扑，也不给被动设施增加 tick 开销：代价是“动力不能远距离输送”，只能贴着泵建。

## 4. 数据与接口

- `data/buildings.json`：
  - 新增 `windmill` / `water_wheel`，`power.role = "source"`、`kind`、`output_per_tick`、`range`、`wind_base` / `wind_gain` / `max_factor`；
  - `water_pump.water.power`：`demand_per_tick`、`range_from_pump`、`manual_ok`、`auto_needs_power`。
  - 所有数值都带 `balance_note`，明确是**待平衡参数**。
- `data/facility_maintenance.json`：风车/水轮耐久 120/140，磨损 2/天，检修消耗木料+木板 / 木料+石料。
- `data/buildings.json` 的 `placement_rules` 新增两项规则：
  - `allow_bank`：允许落在河岸软土（水轮）；
  - `require_water_adjacent`：占地必须与水面八邻接，否则「必须紧挨水面才能架水轮」。
- `scripts/power/power_sources.gd`（纯静态计算，无 autoload）：
  - `source_output(inst)` → `{ok, output, factor, kind, reason}`
  - `supply_for_pump(pump_inst)` → `{supply, demand, ratio, capped_ratio, radius, sources, reason}`
  - `wind_strength()` → 当前天气风强
- `WaterNetwork`：`pump_power_ratio()` / `pump_power_reason()`，`get_device_connection_state()` 增加 `power_ratio` / `power_supply` / `power_demand` / `power_reason`。
- 存档：动力倍率是推导值，**不写进存档**；水泵原本的 `auto` / `active` 不变，所以水网存档仍是 v3，没有迁移。

## 5. 界面

- 设施管理面板「建造水利与动力设施」里多了风车、水轮两行，成本用现有材料文案。
- 水泵行在自动模式下会多一行「动力 35%」，并和海停原因并列显示（`自动：田间缺水 · 动力 35%`）。
- 工坊管理站的设施台账用同一套文案。

## 6. 测试

`tests/test_power_sources.tscn` —— 53 通过 / 0 失败：

- 定义与参数（含待平衡标注）
- 水轮必须临水、普通设施不能压河岸、风车按普通建筑规则
- 四档天气的风力因子与出力单调性
- 供能半径（4 格内 / 超出不算）
- 自动泵无动力不启动、写明原因、仍记需求
- 动力不足降速（晴天 3150 mWU、倍率 0.35、只灌了一部分、守恒差 0）；雷暴满速 9000
- 水轮恒定 9000、暴雨不受影响、满供能
- 两台动力源叠加（6300 / 倍率 0.70）
- 手动泵满速不受限
- 动力源停用后断供

回归（Linux headless，同一 HEAD 全 0 失败）：water_network 68、irrigation_auto 56、water_save 28、water_valve 44、water_diagnostics 47、facility_interaction 25、facility_placement 51、facility_durability 28、scheduler_facility 44、interaction 78、environment 81、construction 83、workshop_station 30。

自动灌溉套件为此改成固定雷暴天并给泵配一台风车——它验证的是水泵自动逻辑，风力映射归动力套件覆盖，避免两套断言互相牵制。

## 7. 截图

多云天（风车因子 0.45）下的设施面板：水泵显示「自动模式：运行中 · 自动：水箱低于 35%」与「动力 45%」，水箱这一 tick 只进了 4.05 WU，正好是 9000 × 0.45。

![动力不足时的自动泵](../screenshots/power_sources_panel.png)

```
godot --path . --resolution 1280x820 -- --demo --facility-ui --windmill --auto-pump --panel-scroll=0.42 --noon --weather=cloudy --shot
```

新增截图机位 `--windmill`（在演示水泵旁放一台风车），并把 `--weather=` 的落地抽成 `_force_weather_from_args()`，保证截图前天气已经生效。

## 8. 明确没做

- **没有电网/电缆**：动力只能就近（4 格）供给，不能拉到远处；多泵共用一台风车时按“每台各自 4 格内汇总”算，不做网络级配额分配。
- **没有油/煤/蒸汽**：风车、水轮都是无燃料设施，代价只体现在建造与维护。
- **水轮不随水流季节变化**：河流没有枯水期，出力恒定；等水文系统落地再改。
- **诊断没有新增类别**：水网诊断仍是原 12 类，没有“自动泵缺动力”的独立条目，只在设施面板文案里说明。
- **没有自动播种/收割**：动力这一层只是给水泵用，农业自动化的下一级还没做。
- **没有 Android 真机与 Windows 桌面点测**：截图来自 Linux + Xvfb 实机渲染。
- `ci.yml` 里已加入本套件，但仍留在本地未提交（PAT 缺 `workflow` scope）。
