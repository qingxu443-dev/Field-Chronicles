# 厨房扩展｜实施记录

日期：2026-12-13
规格：《08｜室内环境、季节与住宅扩建规格》§9.3 厨房扩展（复用 KitchenManager）
分支：`feat/market-order-partial`

## 1. 开工前事实

- `KitchenManager` 只有 `task` 一个字典字段，全局只能同时做一道菜；`is_busy()` 就是 `task` 非空。
- 施工现场只有东厢/工坊/储藏室/工作间四个项目，没有厨房扩展。
- 厨房面板只显示一句「正在做 X xN · 还需 M 分钟」。

## 2. 改动

| 位置 | 改动 |
| --- | --- |
| `data/construction_projects.json` | 新增 `house_kitchen_extension`：1200 ALF + 木料×12 + 石料×8，D2，工期 1.5 天 + 材料等级，前置 `house_east_wing`，效果 `kitchen_extension / slots 1` |
| `scripts/systems/kitchen_manager.gd` | `task` 改为兼容字段，新增 `tasks` 数组与 `slots_bonus`；`slots()` / `free_slots()` / `task_list()` / `apply_kitchen_extension()`；`craft()` 占位、`_on_minute_advanced()` 逐锅倒计时、`_finish_task(t)` 按锅结算；序列化写入 `tasks` + `slots_bonus`，读档兼容旧的单个 `task`；`reset_new_game()` 清空加成 |
| `scripts/systems/construction_manager.gd` | `_complete()` 处理 `kitchen_extension` 效果；`reconcile()` 在「有完工记录但灶位没生效」时补 1 个灶位（只加不减） |
| `scripts/ui/ui_panels.gd` | 厨房面板显示「N 个灶位」并列出每口锅的菜名/份数/剩余分钟；未扩展时提示接单入口 |

## 3. 测试

`tests/test_kitchen_extension.gd` / `.tscn` → **55 通过 / 0 失败**

- K1 配置：效果类型/只加 1 灶位/依赖东厢/1200 金/木料+石料/工期落在 1–3 天。
- K2 单灶：第一道能上灶，第二道被拒且不扣料，5 分钟后出锅入包，灶位恢复。
- K3 双灶：扩展后 1→2，两道同时进行；5 分钟时 1 份的先出锅、2 份的仍在；再 5 分钟总计 3 份；灶位上限被夹住（不超过 3）。
- K4 施工：东厢完成后可接单 → 交料 → 开工扣 1200 → 施工中仍 1 灶位 → 完工后 2 灶位 → 不可重复接单；只有完工记录时 `reconcile` 补灶位。
- K5 存档：序列化含 `tasks`/`slots_bonus` 且不再写旧 `task`；读回两道活与加成；旧档 `{"task": {...}}` 读成 1 道活且不凭空加灶位，并能正常收尾；整档 `_collect()` 往返保留加成。
- K6 UI：面板显示灶位数、列出多道活、未扩展时给入口提示、不再直接读旧 `task`。

回归（本轮实跑）：`test_runner` 156/0、`test_d6_integration` 19/0、`ui_smoke` 93/0、`test_construction` 83/0。

`test_runner` 里 5 处读取 `KitchenManager.task` 的断言改为读 `task_list()[0]`，断言条件（线性耗时、读档不减时间、推进 3 分钟只减 3）没有放宽。

## 4. 待平衡参数

- 1200 ALF、木料×12、石料×8、D2 工期。
- 灶位上限 2（`apply_kitchen_extension` 夹在 0–2，`slots()` 最多 3）。

## 5. 明确未完成

- **房间平面没改**：规格 §9.3 要求厨房扩成 L 形并加一段台面，本轮只做产能（并行灶位），平面仍是原来的 24×11 布局。
- 扩展后没有新的室内贴图/家具位置调整。
- Windows 人工点测（同时做两道菜并看到两条进度）未做，只有 headless + 面板源码断言。
- Android 未验收。
