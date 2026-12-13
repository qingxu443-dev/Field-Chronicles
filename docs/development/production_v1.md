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
