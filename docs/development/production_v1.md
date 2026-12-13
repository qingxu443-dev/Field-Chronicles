# 加工生产 v1（P3 垂直切片：磨坊）

对应规格：《农场食品加工产业链规格｜设施、配方、生产队列、成本与销售闭环》§6 / §14 / §16 / §18。
本轮按规格 §16 的顺序走「统一生产内核 → 单设施垂直切片」，只做**磨坊 + 两道谷物配方**，不铺开果酱/干燥/乳品。

## 做了什么

| 层 | 改动 | 文件 |
| --- | --- | --- |
| 数据 | 新增 1 个加工设施 `mill`（2×2，`interact=open_mill`，材料 木板4/木料8/石料4） | `data/buildings.json` |
| 数据 | 新增 2 道谷物配方：`mill_wheat_flour`（小麦5 → 面粉4，120 分钟）、`mill_corn_meal`（玉米5 → 玉米粉4，100 分钟） | `data/processing_recipes.json` |
| 数据 | 新物品 `cornmeal`（玉米粉）登记进物品表与经济目录，可卖不可买 | `data/items.json`、`data/economy_catalog.json` |
| 服务 | 新增 `ProductionManager`（自动加载）：配方校验、原子扣料、任务队列、按世界分钟推进、完成入库、事务幂等 | `scripts/systems/production_manager.gd` |
| 存档 | v15 → v16：补 `production` 块；旧档空队列，不动库存 | `scripts/core/save_manager.gd` |
| 交互 | 玩家对磨坊按 E → `open_mill(instance_id)`；设施面板新增「建造加工设施」分区 | `scripts/world/player.gd`、`scripts/ui/ui_manager.gd`、`scripts/ui/ui_panels.gd` |
| 日记 | 新增 `production_done` 文案，每张任务只用 `task_id` 去重记一条 | `scripts/systems/journal_manager.gd` |
| 测试 | 新增 `test_production` 47 项；契约测试补加工配方与磨坊 3 项；迁移测试补 production 占位块 1 项 | `tests/` |

## 口径与实现选择

- **唯一时间入口**：只订阅 `TimeManager.minute_advanced`。暂停菜单/阻塞式 UI 打开时世界时间本来就不推进，任务自然冻结；睡眠一次推进 480 分钟会逐分钟结算，不会跳步丢任务。
- **原料锁定在入队时**：先整体校验仓库（`warehouse`）是否够，再逐项扣除；任何一项不足都不动库存。取消只允许 `QUEUED`，原料原样退回；`RUNNING` 取消会被拒绝（规格允许的态度）。
- **成品直接进仓库**：本作仓库无容量上限，等价于"输出槽永远够"。规格里的 `COMPLETED_WAITING_OUTPUT` / 输出槽满阻塞没有实现——因为造一个会堵住的输出槽需要有容量模型，现在硬造只会加一个假状态。
- **不做品质数值**：批次只带 `source=processing` 与完成时间；品质档位尚未冻结，不在这里先拍系数。
- **不做副产品**：麸皮/胚芽没有对应物品与用途，按规格 §7.4「首期可以暂不产出副产品」处理，数量差直接体现为工艺损耗。
- **不做能源/用水扣费**：能源与水资源账本尚未与设施生产绑定，配方只写时间与投入产出。
- **事务幂等**：`enqueue/cancel` 都收 `tx`，重复请求返回 `repeat=true` 且不重复扣料/入队；`_complete` 用 `task_id` 去重日记，任务完成即从活动队列移除，重复推进不会二次产出。

## 验收

- `test_production` 47 / 0；`test_datacontract` 38 / 0；`test_migration` 36 / 0；`test_save_transfer` 34 / 0；`test_facility_registry` 36 / 0；`test_facility_placement` 51 / 0；`test_kitchen_extension` 55 / 0；`test_workshop_station` 30 / 0；`test_facility_network` 24 / 0；`test_simulation_batch_time` 19 / 0；`test_batches` 65 / 0；`test_market` 142 / 0；`test_save_safety` 80 / 0；`ui_smoke` 93 / 0；`test_runner` 173 / 0。
- 桌面 1600×720 实拍：`docs/development/screenshots/mill_panel.png`（玉米粉不足置灰、小麦磨粉可点、队列 0/5）。
- 未出 APK（本轮按用户要求只推进开发）。

## 已知缺口（按规格顺序留给后续）

1. 输出槽容量与 `BLOCKED_OUTPUT`：需要容器容量模型，当前仓库无限。
2. 果酱作坊 / 干燥机 / 腌渍：等统一内核稳定后按 §18 首期清单继续加配方与设施。
3. 品质继承、原料新鲜度惩罚：等品质档位与腐败接口冻结。
4. 能源/用水/维护费：等资源账本接入生产。
5. 多生产槽与设施升级：`production_slots` 字段尚未引入。
6. 磨坊贴图仍是风车占位（`windmill_placeholder.png`），正式美术待补。
7. Android 真机未验收（本轮不出包）。

## 追加：P3 余项（2026-12-13 第二轮）

第一轮磨坊垂直切片跑通后，按同一内核补齐保存加工与输出槽：

- **新增两座设施**：`jam_workshop`（果酱作坊）、`dryer`（干燥机），与磨坊共用 `open_processor` 交互与同一个面板；面板按设施定义 id 过滤配方，标题取设施名。
- **新增四道配方**：草莓果酱（草莓5→果酱3，150 分钟）、南瓜果泥（南瓜4→果泥3，120）、草莓干（草莓4→草莓干2，240）、番茄干（番茄5→番茄干2，240）。
- **新物品**：`food_strawberry_jam` / `food_pumpkin_puree` / `dried_strawberry` / `dried_tomato`，均带 `shelf_hours`（168 / 96 / 720 / 720 小时）参与腐败结算，并登记经济目录。
- **输出槽与完成待取**：每座设施输出槽默认 20 单位。成品先进槽、玩家点“全部领到仓库”后才入仓；槽满时任务停在 `COMPLETED_WAITING_OUTPUT`，不丢成品、不启动下一单，领取腾空后自动落槽。
- **设施-配方匹配**：入队校验 `recipe.facility == 设施定义 id`，磨坊做不了果酱、果酱作坊看不到谷物配方。
- **存档 v16 → v17**：加工块升到 v2，补 `buffers`；老档输出槽为空，队列与库存不动。
- **验收**：production 75（新增输出槽/设施匹配/果酱 27 条）、contract 40、migration 37、save_transfer 34、batches 65、containers 89、kitchen 55、market 142、market_batch 52、ui_smoke 93、runner 173，全 0 失败；桌面实拍 `mill_output_slot.png`、`jam_workshop_panel.png`。

## 仍未做

1. 品质继承与原料新鲜度惩罚（依赖品质档位冻结）。
2. 副产品（麸皮/果渣）与堆肥/饲料去向。
3. 能源、用水、维护费扣费（依赖资源账本接入生产）。
4. 多生产槽与设施升级（`production_slots` 字段未引入）。
5. 正式美术：磨坊/果酱作坊/干燥机仍是风车占位图。
6. 输出槽的单条/部分领取（现在只有整槽领取）。
