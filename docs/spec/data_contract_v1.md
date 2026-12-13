# 《沃野纪事》数据契约 v1（P1 冻结稿 · 2026-12-13）

> 本文件记录**代码与数据已经形成的事实约定**，不是未来设计愿景。
> 每条约定都由 `tests/test_datacontract.tscn`（35 条断言）守卫；改数据必须先改测试，再谈迁移。
> 运行：`godot --headless --path . res://tests/test_datacontract.tscn`

## 1. ID 空间

| 域 | 权威来源 | ID 形态 | 示例 |
|---|---|---|---|
| 作物（生长定义） | `data/crops.json` | 裸 `crop_id` | `wheat` |
| 作物种子（库存物品） | 派生 `seed_<crop_id>` | 有前缀 | `seed_wheat` |
| 作物产物（库存物品） | 派生 `crop_<crop_id>` | 有前缀 | `crop_wheat` |
| 工具（库存物品） | `data/items.json` | 裸短名 | `hoe` / `watering_can` / `sickle` / `seed_bag` |
| 工具运行时定义 | `data/tools.json` | `tool_<短名>` | `tool_hoe`（`action_id` = `farm.hoe`） |
| 特殊物品/材料 | `data/items.json` `special` | 裸短名 | `timber` / `plank` / `flour` |
| 家具（可摆放物品） | `data/items.json` `furniture` | `furniture_*` | `furniture_stool` |
| 料理成品 | `KitchenManager` 注册 | `food_*` | `food_lettuce_salad` |
| 建筑/设施 | `data/buildings.json` | 裸短名 | `house` / `water_pump` / `seed_drill` |
| 设施实例（运行时） | `FacilityInstance` 分配 | 运行时生成，不入 data | — |
| 容器 | `data/containers.json` | 裸短名 | `bag` / `warehouse` / `fridge` |
| 厨房配方 | `data/recipes.json` | `recipe_*` | `recipe_lettuce_salad` |
| 工坊配方 | `data/crafting_recipes.json` | `workshop_*` | `workshop_make_plank` |
| 建造项目 | `data/construction_projects.json` | 自由命名（`house_*` / `workshop_*` / `farm_*`） | `house_east_wing` |
| 收购订单 | `data/market.json` | `order_*` | `order_wheat_mill` |
| 加工配方（P3） | `data/processing_recipes.json` | `mill_*` | `mill_wheat_flour` |
| 加工设施实例（P3） | `ProductionManager.queues/buffers` 的键 | 设施实例 ID（运行时） | `facility_...` |

规则：
1. **跨域可重名，域内必须唯一**（`hoe` 物品与 `tool_hoe` 工具是两条记录）。
2. 库存里出现的作物物品**永远是** `seed_*` / `crop_*`，不允许写裸 `wheat`；代码侧统一走 `CropManager.get_seed_item()` / `get_produce_item()`。
3. 新增作物只改 `crops.json`，种子/产物物品定义会自动派生；新增工具必须同时改 `items.json` 与 `tools.json`，并带 `action_id`。
4. 删除/改名任何 ID = 破坏存档，必须走迁移并补契约测试。

## 2. 批次（batches）

`InventoryContainer.batches` 条目结构（D4 起）：

```
{ batch_id, count, created, source, quality, legacy }（批次按 item_id 分组存：`batches[item_id] = [ ... ]`）
```

- `fresh_factor` 按容器定义缩放腐败速度（实测：`fridge` 0.25、`house_cellar` 0.35、`grain_bin` 0.5、`house_storage` 0.9，其余 1.0）。
- FIFO 取用：同物品多批次按 `created` 先入先出。
- 旧档无批次字段时，`deserialize` 生成 `legacy=true` 的兼容批次，不伪造来源。
- 加工产物沿用同一批次结构，`source=processing`，批次谱系暂只到设施实例级。
- 批次随容器一起进档（`containers` 块），不在 `batches` 顶层重复存。

## 3. 设施端口（ports）

端口定义仅存在于 `data/buildings.json`，`FacilityRegistry` 只做校验与索引：

```
{ port_id, resource_type("water"|"power"), direction("input"|"output"|"bidirectional"), local_anchor:[x,y], facing:0..3 }
```

- 加工设施：`mill`（`open_mill`）、`jam_workshop` / `dryer`（`open_processor`），均不带资源端口，生产由 `ProductionManager` 按实例 ID 记录；输出槽容量取设施定义 `output_capacity`（缺省 20）。
- 已实现端口的 7 个设施：`water_pump`、`water_tank`、`water_sprinkler`、`water_pipe`、`water_valve`、`seed_drill`、`harvester`。
- 同一定义内 `port_id` 唯一；`direction` 必须落在三值枚举内。
- 建筑上的 `interact` 值必须在已登记动作表中（当前 6 个：`enter` / `open_seed_drill` / `open_tank` / `operate_pump` / `rotate_sprinkler` / `toggle_valve`），新增动作先登记再写数据。

## 4. 统一时间入口

- 世界时间**只能**经 `TimeManager.advance_minutes()` 推进；除 `time_manager.gd` 外任何脚本不得直接写 `total_minutes`（契约测试会扫 `scripts/` 源码）。
- 倍速三档：`SPEED_VALUES = [0, 1, 2]`（暂停 / 1x / 2x），4x 已按 2026-12-13 决策删除。
- 单帧推进上限 `MAX_MINUTES_PER_FRAME = 480`，超出部分留在 `_accum` 由后续帧消化。
- `GameManager.paused` 或 `is_ui_blocking()` 为真时冻结时间并清空零头；`set_suspended(true/false)` 对应 Android 切后台/回前台，后台时长不补算。
- 睡眠：`< 06:00` 睡到当日 06:00，其余睡到次日 06:00。

## 5. 存档块（v17）

- `SAVE_VERSION = 17`（v15→v16 补 `production` 空队列；v16→v17 加工块升 v2 补 `buffers`，都不动旧库存），`REQUIRED_KEYS = [calendar, economy, inventory, soil, buildings]`，缺任一键拒绝读取、不覆盖原档。
- 全量块：`calendar / weather / economy / inventory / kitchen / soil / buildings / water / facility_operations / room_state / npcs / journal / codex / research / pets / market / households / environment / construction / workshop / crafting / production / world_objects / tool_states / hotbar / containers / batches / player / touch_mode`。
- `soil.cells[]` 单格字段：`c`(坐标) `t`(开垦) `s`(土种) `m`(湿度) `f`(旧肥力) `n/p/k`(N/P/K 指数点) `lf`(上一茬科属) `rot`(最近 3 茬科属) `id`(作物) `g`(生长) `pd`(播种日) `lc`(上一茬作物)；老档缺 `n/p/k/lf/rot` 时按土种底肥与 `lc` 补齐。
- 迁移函数按 `vN → vN+1` 单步纯函数实现，必须幂等；新增字段一律"缺则补默认值"，不擅改旧数值。

## 6. 当前已知缺口（不影响 P0/P1，留给后续阶段）

| 项 | 现状 | 归属阶段 |
|---|---|---|
| 加工设施独立生产队列 | 磨坊/果酱作坊/干燥机已落地，含输出槽与完成待取；腌渍、品质继承、副产品、能源扣费未做 | P3 余项 |
| 土壤 N/P/K 与肥料 | `soil.cells[]` 已有 `n/p/k/lf/rot`（指数点 0–100，向后兼容）；均衡堆肥与施肥动作已做，单一养分肥/绿肥未做 | P4 |
| 育种谱系 | 无品种/亲本字段 | P4b |
| 畜牧/宠物经济 | `pets` 只有亲密度与表现 | P5 |
