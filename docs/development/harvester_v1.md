# 自动收割机 v1

日期：2026-12-13
分支：`feat/market-order-partial`
基线：`e7cf2ad`（自动播种机）

## 1. 定位

农业自动化第三级，把“开垦—播种—浇灌—收割”闭成环：

| 环节 | 谁负责 |
| --- | --- |
| 开垦 | 玩家（还没有自动开垦，属于未来内容） |
| 播种 | 播种机（每 tick 3 格，吃动力） |
| 浇灌 | 自动水泵 + 洒水器（吃动力，按水位启停） |
| 收割 | **收割机（本版）**，只收成熟作物，产物进背包 |

收完的空地是已开垦的空地，正好留给播种机补种，所以“收割 + 播种 + 灌溉”三台机器摆在田边就能自循环，玩家只需要备种子和检修。

## 2. 数据

`data/buildings.json` → `harvester`

| 字段 | 值 | 说明 |
| --- | --- | --- |
| 占地 | 1×1 | 贴田边摆，`allow_adjacent` / `allow_farm_edge` |
| 成本 | 木料 5 + 石料 2 + 木板 4 | 比播种机贵一点，回收期更长 |
| 旋转 | `free`，可旋转 | 覆盖范围跟着朝向走 |
| 覆盖 | `front_5x3`：正前方 5 格宽 × 3 格深 | 一整条田垄 |
| 节奏 | 每 tick 最多 6 格 | `cells_per_tick = 6` |
| 动力 | 需求 4000/tick，半径 4 格 | 晴天一台风车只有 3150 → 只收 5 格；两台或水轮才能满速 |

`data/facility_maintenance.json` → `harvester`：耐久 110，磨损 3/天，检修木料 1 + 木板 1。

## 3. 收割规则

`scripts/farm/harvester_service.gd`（autoload `HarvesterService`，向 `FacilitySimulationService` 注册 `farm_harvest` 模块）

一个 tick 的判定顺序：

1. 设施停用 → 「设施已停用」；耐久不足 → 「耐久不足，等待检修」；
2. 动力为 0 → 「没有动力（半径 4 格内没有运转的风车或水轮）」；
3. 动力 0–100% 按比例减格：`budget = max(round(6 × 动力比), 1)`；
4. 逐格看覆盖范围（按朝向前方 5×3）：
   - 空格 → 跳过，记「覆盖范围内没有成熟的作物」；
   - 生长度 < 0.999 → 跳过，记「覆盖范围里的作物还没长熟」（**不抢收**）；
   - 成熟 → 调 `CropManager.harvest(cell, silent=true)`，产物按产量与地力结算，直接进背包；
5. 结果写「收割 N 格：小麦×12、番茄×4」，动力不满时附「（动力 79%）」。

`CropManager.harvest()` 新增可选参数 `silent`：自动收割一次收多格，逐格播收割音效会叠成噪声，所以批量收割静音。玩家手动收割行为不变。

## 4. 接口

- `HarvesterService.status(id)` → `{harvested_last_tick, reason, power_ratio}`
- `HarvesterService.coverage_cells(inst)` → 按朝向算出的 5×3 覆盖格（也兼容 `front_3x2` 配置）
- `HarvesterService.run_once(inst, now)` → `{ok, instance_id, harvested, items, reason}`
- `harvested` 信号：`(instance_id, count, items)`

存档：与播种机一致，`harvested_last_tick` / `power_ratio` / `reason` 都是推导状态，**不入档**，读档后从 0 开始。

## 5. 界面

- 设施面板「已建设施」里，收割机行显示「收割：上次 6 格」+ 原因行 + 动力不足时的「动力 xx%」，没有「换作物」按钮（收割机不挑作物）。
- 建造板块和播种机同属「建造农业自动化设施」，图标是 32×32 占位图（绿色机身 + 割台 + 双轮）。
- 设施台账（`facility_admin.gd`）走同一套耐久与维护流程，没有额外的收割统计。

## 6. 测试

`tests/test_harvester.gd/.tscn`，**37 通过 / 0 失败**：

- 定义与 `farm_harvest` 模块注册、维护数据存在；
- 朝北 15 格覆盖、旋转后落到机器下方、不含机器脚下；
- 覆盖范围内全是未熟作物时一格不收；
- 满动力（两台晴天风车 6300 ≥ 4000）一 tick 收 6 格，产物进背包，田里剩 9 格；
- 混合熟/未熟时只收熟的那一行；
- 没动力不收且原因写明；单台风车 79% → 只收 5 格且状态记录倍率；
- 停用、耐久归零都拦住；
- 走真实调度器 tick（`TimeManager.advance_minutes(10)`）也能收。

回归（全部 0 失败）：seed_drill 52、power_sources 53、irrigation_auto 56、water_network 68、water_save 28、facility_placement 51、facility_durability 28、facility_interaction 25、scheduler_facility 44、interaction 78、environment 81、construction 83、save_safety 80、migration 35、art_assets 64、d6_integration 19、tools 81、batches 65、economy_simulation 12、ui_smoke 93。

## 7. 截图

```
xvfb-run -a -s "-screen 0 1280x820x24" Godot --path . --resolution 1280x820 -- \
  --demo --harvester --weather=clear --noon --harvest-view --shot
xvfb-run -a -s "-screen 0 1280x820x24" Godot --path . --resolution 1280x820 -- \
  --demo --facility-ui --harvester --weather=clear --noon --panel-scroll=1.0 --shot
```

- `docs/development/screenshots/harvester_field.png`：田里的收割机与两台供能风车。
- `docs/development/screenshots/harvester_panel.png`：「收割：上次 6 格」「收割 6 格：番茄×23、南瓜×3」。

调试机位：`--harvester`（田里摆一台收割机 + 两台风车，演示田铺好后把覆盖范围内的作物强制成熟并跑一次收割）、`--harvest-view`（相机落到收割机旁）。
顺便修了截图辅助的两个老问题：`--panel-scroll` 现在等布局结算后再滚（原来 max_value 是旧值，滚不到底），`--panel-scroll=1.0` 直接拉到底。

## 8. 没做 / 待平衡

- **数值全是待平衡参数**：4000 动力、每 tick 6 格、覆盖 5×3、耐久 110/磨损 3。
- 产物直接进背包，没有粮桶/料斗；背包满时的丢弃规则仍走 `InventoryManager.add_item` 的既有行为。
- 不自动补种、不识别作物（不挑作物、不按市场价格优先收）。
- 没有“收获后直接送仓库/卖单”的联动。
- 美术是 32×32 占位图，等正式素材替换。
