# D7 NPC 基础生活 · 阶段报告

- 阶段：D7（依据《02｜NPC 日常、对话与关系系统规格》）
- 仓库：`qingxu443-dev/Field-Chronicles`，分支 `dev`（未合并 `main`）
- 引擎：Godot 4.7.2（`4.7.2.stable.official.ed1daf0bf`）
- 结论：**代码完成 + 自动化测试全绿**。未做真机试玩与实机截图，本报告不含“实机验收通过”的结论。

## 一、交付内容

| 能力 | 实现位置 |
| --- | --- |
| NPC 身份 / 日程 / 在场校验 / 关系阶段 / 委托状态机 | `scripts/systems/npc_manager.gd`（新增，autoload `NpcManager`） |
| 日程驱动的室内摆放（在就出现，不在就完全不出现） | `scripts/world/interior_world.gd`（`refresh_npcs`） |
| `<npc_id>_talk` 条件交互目标 + `dialogue` 分发 | `scripts/systems/interaction_router.gd` |
| 对话面板（台词 / 关系 / 选项 / 交付委托） | `scripts/ui/ui_panels.gd`（`_build_dialogue`） |
| 存档 v4（`npcs` 块 + `3→4` 迁移） | `scripts/core/save_manager.gd` |
| 数据：2 位 NPC / 7 段对话 / 2 个委托 | `data/npcs.json`、`data/dialogues.json`、`data/quests.json`（新增） |
| 配置：NPC 摆件打 `npc` 标记、路由跳过静态注册 | `data/interiors.json` |
| 测试套件 N1–N10（89 断言） | `tests/test_npc.gd` / `tests/test_npc.tscn`（新增） |

## 二、接口变化

**NpcManager（对外稳定入口）**

- 身份：`has_npc` / `npc_ids` / `display_name` / `sprite_of` / `spot_in`
- 日程：`schedule_entry` / `current_room` / `current_activity` / `room_name` / `presence_check` / `present_in` / `refresh_schedule`
- 对话：`pick_dialogue` / `talk(npc, room)` / `choose(npc, index)`，当前对话挂在 `NpcManager.pending`（UI 只读）
- 关系：`relationship_score` / `relationship_stage` / `relationship_text` / `has_flag` / `dialogue_done`
- 委托：`quest_state_of` / `accept_quest` / `quest_ready` / `deliver_quest` / `deliverable_quests`
- 存档：`serialize` / `deserialize` / `reset_new_game`

**交互路由**

- 新增 `dialogue` 类型（`save = npcs`，服务 = `NpcManager`），前置条件为“NPC 此刻必须在这一间房”。
- 静态目标 `warehouse_dad` / `shop_mom` 不再注册；对话入口统一为 `<npc_id>_talk`，由日程现算定义。
- 交互矩阵由 29 个静态目标降为 27 个（24 配置 + 3 自动出口）。

**存档**

- `SAVE_VERSION 3 → 4`；新增可选块 `npcs`（`{version, npcs{rel,completed,flags,last_talk,cooldowns}, quests{state,accepted_at,completed_at}}`）。
- 迁移链 `1→2→3→4`；`_migrate_3_to_4` 给老档补 `{"version":1,"npcs":{},"quests":{}}`，老档一律“刚认识、没做过任何事”。

## 三、一致性规则（与规格对齐的硬约束）

1. 对话文本永不直接改库存/资金：选项效果一律经 `EconomyManager` / `InventoryManager` 执行，未知效果类型直接报 `BAD_EFFECT`。
2. 委托交付先全量校验再扣除；单条扣除不足会立即回补，绝不吃玩家物品（`QUEST_ATOMIC_FAILED`）。
3. 奖励幂等：`COMPLETED` 后再交付返回 `QUEST_DONE`，不再发钱、不再加关系。
4. 重复对话不得无限加分：关系分只来自一次性事件与委托结算；闲聊只有冷却，不给分。
5. 对话中不传送离开：`talk` 只做在场校验与选段，不改世界状态。

## 四、测试证据（真实运行）

命令：`godot --headless --path . res://tests/<suite>.tscn`（vm Linux，逐套件串行）

| 套件 | 断言 | 失败 |
| --- | --- | --- |
| test_runner | 144 | 0 |
| test_migration | 35 | 0 |
| test_containers | 89 | 0 |
| test_batches | 65 | 0 |
| test_interaction | 73 | 0 |
| test_room_state | 85 | 0 |
| test_save_safety | 80 | 0 |
| test_npc（新增） | 89 | 0 |
| test_d6_integration | 15 | 0 |
| ui_smoke | 39 | 0 |
| **合计** | **714** | **0** |

阶段收尾（改完只影响文案的三处后）复跑：`test_npc 89/0`、`test_interaction 73/0`、`test_room_state 85/0`。

测试链已加入 `test_npc`：`tools/bootstrap.sh` 与 `tools/bootstrap.ps1` 的 `--test` 段各加一行。

## 五、顺带修掉的遗留项

- 存档面板把自动存档标成“槽位 1”的文案错误（05 技术架构遗留）改为“槽位 0”。
- `tests/test_migration.gd` 的“磁盘存档升级为 v3”改按 `SaveManager.SAVE_VERSION` 断言，避免以后每次升版本都要改测试。
- `tests/test_room_state.gd` 的版本断言改为当前版本 4。

## 六、核验说明（回应 D7 资料包 §11）

- §11 要求的“D6 完成报告”不存在需要补写的问题：D6 报告已随 `327133d` 入库，本阶段不再补写第二份。
- §11 的 8 项开工前代码核对（时间事件语义 / 交互路由 / 库存 / 经济 / 存档 / 容器 / 房间状态 / 场景装配）已在动手前逐项读过接口并据此接入，核对结果直接体现在上面的“接口变化”里，未单独出勾选表。

## 七、未做 / 已知限制

- **未做真机试玩与实机截图**：无头模式下 `--shot` 拿不到画面（ALSA 音频报错；换 `--audio-driver Dummy` 后进程超时无产物），所以本阶段只有自动化证据。
- 礼物系统、节日/生日日历、委托 `EXPIRED` 自动过期（目前只有状态常量，未接日历驱动）按规格 §10 暂缓，留给后续阶段。
- 本阶段文件通过 GitHub 连接器推送，仓库提交由远端完成；本地工作副本与 `origin/dev` 已逐字节对齐（16 个文件全部 `OK`）。

## 八、下一步

- D8 日记系统、D9 宠物互动、D10 订单 / 研究的原文条目尚未取得，需要先读对应规格再动手。
- S0-C1 / D1 / E 的平台原型仍未做。
