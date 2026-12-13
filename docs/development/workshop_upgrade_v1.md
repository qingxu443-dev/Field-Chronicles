# 工坊升级 W0–W4 与工坊服务页签｜实施记录

日期：2026-12-13
分支：`feat/market-order-partial`
规格：《08｜室内环境、季节与住宅扩建规格》§11.3 工坊成长 / §12.2 第一阶段交付边界 / §12.16 UI 控件映射
Godot：4.7.2 stable（Windows 本机）

## 1. 开工前事实

- `workshop` 已有建筑定义、室内布局、工匠 NPC（托马斯·库珀）、木工台配方与施工订单，但**没有工坊等级**：`construction_projects.json` 只有 4 个工程（东厢、工坊、储藏室、工作间），配方解锁只看 `requires_building: workshop`。
- 工坊管理站（`facility_station`）只有「设施台账」一面，规格要求的「材料加工 / 工坊升级 / 建筑项目」页签都不存在。
- 存档 `SAVE_VERSION = 14`，无 workshop 块。

## 2. 本轮实现

### 2.1 数据

- 新增 `data/workshop_upgrades.json`：W0 基础工坊、W1 木工区、W2 石材区、W3 金属区、W4 精密工区，登记等级、设备站、配方、对应工程 ID、是否开放与未开放原因。
- `data/construction_projects.json` 新增 `workshop_upgrade_w1`（木工区）：800 ALF + 木料×10 + 木板×4，D1，1 天 + 材料等级 0.25 天 → **1800 游戏分钟（1 天 6 小时）**，前置 `workshop_build`，效果 `workshop_upgrade / level 1`。
- `data/crafting_recipes.json`：全部配方加 `requires_level`；新增 `workshop_make_stool`（木板×2 → 木凳×1，90 分钟，需 W1），木凳是可摆进房间的真实家具。

### 2.2 服务

- 新增 `scripts/systems/workshop_manager.gd`（autoload `WorkshopManager`）：等级权威、阶段表、设备解锁、`apply_upgrade()`（只前进、同级幂等）、`reconcile()`（按施工完工记录补等级）、序列化。
- `ConstructionManager._complete()` 新增 `workshop_upgrade` 效果类型，完工时调 `WorkshopManager.apply_upgrade()`，不改动其它效果分支。
- `ConstructionManager.reconcile()` 末尾对齐工坊等级，老档「已升级但没有等级字段」不会被退回 W0。
- `CraftingManager.is_unlocked()` 增加阶段门槛；新增 `lock_reason()`，把「得先盖好工坊」和「需要工坊升级到 W1（木工区）」分开说明；`can_start()` 直接用这个原因，不再一律回「得先盖好工坊」。
- 存档升到 `SAVE_VERSION = 15`：新增 `workshop` 块、`_migrate_14_to_15`、可选块类型校验、读档顺序（先 `WorkshopManager.deserialize()` 再 `ConstructionManager.reconcile()`）、新游戏 `reset()`。

### 2.3 UI

- 工坊管理站顶部加页签：**设施台账 / 工坊升级 / 材料加工 / 施工订单**。
- 新增「工坊升级」页：当前阶段、已解锁设备、下一阶段、W0–W4 阶段表（含「暂未开放 + 原因」）、可接的升级工程卡片（复用既有 `_project_card`，不另造第二套订单 UI）。
- 木工台内容抽成 `_craft_body(v)`，工坊面板与「材料加工」页签共用；配方卡在未解锁时显示具体门槛。
- 「扩建与工坊」页在工坊建成后显示当前工坊阶段。

## 3. 测试

`tests/test_workshop_upgrade.gd` / `.tscn` → **76 通过 / 0 失败**

- W1 配置完整性：5 个阶段、等级连续、W2–W4 未开放且都写了原因、已开放阶段的配方全部真实存在、木凳产出是真实家具定义、升级工程效果与依赖正确、工期 1800 分钟。
- W2 等级门槛：W0 能做木板不能做木箱；越级被拒且材料不扣；W1 后木箱/木凳解锁、设备列表包含木工台、木凳能做完并进背包。
- W3 升级工程：未建工坊时接单失败；建好后接单 → 交料 → 开工扣 800 → 1799 分钟不升级、1800 分钟升 W1 → 记完工 → 不可重复接单 → 重复完工事件不重复升级。
- W4 只前进：降级被拒、同级幂等、不存在阶段被拒、未开放阶段没有配方。
- W5 存档：v15、序列化往返、只有完工记录时补齐等级、v14 老档迁移补 workshop 块且不动原有字段、迁移幂等、类型错误被校验拦住。
- W6 UI 映射：页签存在并指向真实模式、升级页复用施工卡片、加工页与木工台共用主体、未开放阶段显示原因、锁定文案随等级变化。

回归（本轮实跑，Windows headless）：`test_construction` 83/0、`test_migration` 35/0、`test_save_safety` 80/0、`ui_smoke` 93/0、`test_runner` 156/0、`test_containers` 89/0、`test_batches` 65/0、`test_market` 125/0、`test_market_patch` 43/0、`test_household` 24/0、`test_water_save` 28/0、`test_d6_integration` 19/0、`test_facility_durability` 28/0、`test_workshop_station` 30/0、`test_interaction` 78/0、`test_art_assets` 60/0、`test_save_transfer` 34/0、`test_environment` 81/0。

## 4. 待平衡参数

- `workshop_upgrade_w1` 的 800 ALF、木料×10、木板×4、D1 工期。
- W0/W1 的配方归属与耗时（木板 120、木料 90、木箱 90、木凳 90 分钟）。
- 阶段设备列表（`workshop_upgrades.json` 的 `stations`）目前只用于 UI 展示，尚未参与产能计算。

## 5. 明确未完成

- **W2 石材区、W3 金属区、W4 精密工区只有配置与未开放原因，没有工程、没有配方**：缺 `stone_block`、铁锭、玻璃物品与对应加工链。配置里写明了缺口，UI 显示「暂未开放」，不接单、不发假按钮。
- 设备站没有产能/队列加成：`stations` 只是解锁标记。
- 工坊升级没有平面/效果预览，只有成本、工期与状态（与扩建预览缺口相同）。
- Android 未验收（无 SDK/设备）。
- `ci.yml` 的套件列表已在本地加入 `test_workshop_upgrade`，但当前 PAT 缺 `workflow` scope，CI 改动仍推不上去。

## 6. 完成度判定

- 已实现且自动化通过：W0/W1 等级、W1 升级工程事务与完工、配方门槛、工坊管理站四个页签、存档 v15 与迁移。
- 已实现未覆盖：工坊页签的 Windows 人工点击（只有 headless + 源码断言）。
- 仅有设计：W2–W4 的设备与配方。
- Android：待验收。
