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

- 加工设施：`mill`（`open_mill`）、`jam_workshop` / `dryer` / `pickling_crocks`（`open_processor`），生产由 `ProductionManager` 按实例 ID 记录；输出槽容量取设施定义 `output_capacity`（缺省 20）。腌渍缸由 `farm_pickling_crocks` 施工项目落位。
- 已实现端口的 7 个设施：`water_pump`、`water_tank`、`water_sprinkler`、`water_pipe`、`water_valve`、`seed_drill`、`harvester`。
- 同一定义内 `port_id` 唯一；`direction` 必须落在三值枚举内。
- 建筑上的 `interact` 值必须在已登记动作表中（当前 6 个：`enter` / `open_seed_drill` / `open_tank` / `operate_pump` / `rotate_sprinkler` / `toggle_valve`），新增动作先登记再写数据。

## 4. 统一时间入口

- 世界时间**只能**经 `TimeManager.advance_minutes()` 推进；除 `time_manager.gd` 外任何脚本不得直接写 `total_minutes`（契约测试会扫 `scripts/` 源码）。
- 倍速三档：`SPEED_VALUES = [0, 1, 2]`（暂停 / 1x / 2x），4x 已按 2026-12-13 决策删除。
- 单帧推进上限 `MAX_MINUTES_PER_FRAME = 480`，超出部分留在 `_accum` 由后续帧消化。
- `GameManager.paused` 或 `is_ui_blocking()` 为真时冻结时间并清空零头；`set_suspended(true/false)` 对应 Android 切后台/回前台，后台时长不补算。
- 睡眠：`< 06:00` 睡到当日 06:00，其余睡到次日 06:00。

## 5. 存档块（v21）

- `SAVE_VERSION = 21`（v15→v16 补 `production` 空队列；v16→v17 加工块升 v2 补 `buffers`；v17→v18 新增 `daily_reports`；v18→v19 新增 `breeding` 谱系块；v19→v20 新增 `animals` 畜栏块；v20→v21 新增 `regions` 探索区域与 `forage` 采集点，都不动旧库存与生产队列），`REQUIRED_KEYS = [calendar, economy, inventory, soil, buildings]`，缺任一键拒绝读取、不覆盖原档。
- 全量块：`calendar / weather / economy / inventory / kitchen / soil / buildings / water / facility_operations / room_state / npcs / journal / codex / research / pets / market / households / environment / construction / workshop / crafting / production / daily_reports / world_objects / tool_states / hotbar / containers / batches / player / touch_mode`。
- `soil.cells[]` 单格字段：`c`(坐标) `t`(开垦) `s`(土种) `m`(湿度) `f`(旧肥力) `n/p/k`(N/P/K 指数点) `lf`(上一茬科属) `rot`(最近 3 茬科属) `id`(作物) `var`(品种 ID) `g`(生长) `pd`(播种日) `lc`(上一茬作物)；老档缺 `n/p/k/lf/rot` 时按土种底肥与 `lc` 补齐；老档缺 `var` 时回填该作物当前品种 ID。
- 迁移函数按 `vN → vN+1` 单步纯函数实现，必须幂等；新增字段一律"缺则补默认值"，不擅改旧数值。

## 6. 当前已知缺口（不影响 P0/P1，留给后续阶段）

| 项 | 现状 | 归属阶段 |
|---|---|---|
| 加工设施独立生产队列 | 磨坊/果酱作坊/干燥机/腌渍缸已落地，含输出槽、完成待取、品质继承、副产品与按批电费 | 已闭环 |
| 土壤 N/P/K 与肥料 | `soil.cells[]` 已有 `n/p/k/lf/rot`（指数点 0–100，向后兼容）；均衡堆肥与施肥动作已做，单一养分肥/绿肥未做 | P4 |
| 育种谱系 | 已有 4 个基因位点、原种/自交/杂交/自然授粉、谱系与当前品种；耐储系数已接批次腐败，品种进图鉴，良种收成在市场有品质溢价 | 已闭环 |
| 畜牧/宠物经济 | 鸡舍/牛棚建筑 + 场景动物实体 + 面板式畜栏（购买/喂食/日产/收取/出售/存档）；繁殖未做 | 已可玩 |


## 7. 育种数据块（v19 新增，可选块）

`breeding` 保存品种谱系与每种作物的当前播种品种，缺少此块的旧存档在迁移时只生成原种：

```
{
  schema_version: 1,
  varieties: [
    { id, crop_id, name, generation, parents:[a,b], lineage:[...], loci:{位点:[等位基因,等位基因]}, created_day, stable, founder? }
  ],
  active_by_crop: { crop_id: variety_id }
}
```

- 原种 ID 固定为 `base:<crop_id>`；其他品种 ID 为 `<crop_id>:<n>`，只增不改。
- 位点当前为 `vigor/yield/water/keeping`，大写等位基因按 `data/breeding.json` 的 `per_copy` 叠加；长势/产量/耐旱在播种时写入地块，收获后清空。
- 品种上限 24、世代上限 6，均为候选数值；超出时拒绝新增，不删除旧品种。

## 8. 畜栏数据块（v20 新增，可选块）

`animals` 保存面板式畜栏的动物实例，缺少此块的旧存档按空畜栏开始：

```
{
  version: 1,
  next_id: int,
  animals: [
    { id:"animal_<n>", species:"chicken|cow", name, happiness:0..100, last_fed_day:int, pending:int, born_day:int }
  ]
}
```

- `pending` 是已产出但未收取的数量；出售前必须清零，避免动物带走产物。
- 日产在 `TimeManager.day_started` 结算：只有 `last_fed_day == 当日-1` 且精神 ≥30 才产。
- 精神每天未喂下降，最低 0；当前不做死亡与疾病。

## 9. 日报数据块（v18 新增，可选块）

`daily_reports` 不参与 P1 业务数据 ID、库存、设施端口或经济规则；它是一个独立的只读历史摘要与待处理任务块。缺少此块的旧存档可正常读取。

结构：

```
{
  storage_version: 1,
  last_generated_day_index: int,
  reports: [最多 5 份日报，按 day_index 倒序],
  pending_jobs: [
    {
      day_index,
      generated_at_world_minutes,
      snapshots
    }
  ]
}
```

规则：

1. 报告 ID 固定为 `daily_report:<day_index>`；同一游戏日最多一份，历史最多保留五份。
2. 日报生成目标日为 `day_settled(new_day_index)` 的 `new_day_index - 1`。`day_settled` 必须在 `day_started` 全部同步监听器返回后发出。
3. 每份 pending job 在结算当刻冻结对应游戏日的账本、日记、摊位交易、前一日/报告日报价与订单快照。不能在后续帧用当前订单状态冒充历史订单状态。
4. 日报按阶段跨帧处理。持久化回调必须把报告历史、水位与剩余 pending jobs 作为同一候选块原子写入；写入成功才提交内存历史并移除任务。
5. 生成失败时保留任务并可重试；应用重启后从存档 pending_jobs 恢复，不重复生成已提交日期。
6. v17 及更早存档迁移时不伪造历史日报：初始化空 reports/pending_jobs，并将水位设为 `calendar.day_index - 1`，只从下一次真实结算开始生成。
7. 报价比较键为商户、商品、报价方向与游戏日；不同商户的报价不得互相比较。
8. 报告保存生成时订单快照；查看时的当前活动订单单独实时读取，不回写旧报告。
9. 数据源达到各自保留上限时标记 partial；不能将缺失记录补成 0。


## 9. 探索区域块（v21 新增，可选块）

`regions` 只保存已发现区域，不保存区域定义；缺块旧档从“只发现农场”开始：

```json
{
  "version": 1,
  "discovered": {"farm": true, "forest": true}
}
```

- 区域定义在 `data/regions.json`，当前四片：`farm`（默认）、`forest`（南面林地）、`riverbank`（河岸，需先发现林地）、`hills`（东面山坡，需先发现河岸）。
- 区域不切场景，都在同一张地图的边缘；`RegionManager.note_position()` 在玩家跨格时判定并解锁。

## 10. 野外采集块（v21 新增，可选块）

`forage` 只保存每个采集点最近一次采集的日序号：

```json
{"version": 1, "picked_day": {"forest_mushroom_1": 5}}
```

- 采集点定义在 `data/forage.json`，按区域与 `respawn_days` 刷新；未发现区域不会长出可采节点。
- 采集产物 `wild_mushroom` / `wild_berries` / `wild_herb` 已登记进 `data/items.json`。

## 11. 腌渍与品质规则

- 腌渍配方：`pickle_carrot`、`pickle_tomato`，设施 `pickling_crocks`；输入需 `crop_* + salt`，产出腌菜，副产品 `compost`。
- 每批 `energy_cost` 从家庭资金扣除；不足则拒绝排产。
- 成品品质继承输入批次的最差有效品质（`UNKNOWN` 的盐等辅料不降级），耐储系数取输入批次最大值。
- 批次新增可选字段 `keeping`（默认 1.0）；实际保质 = 物品基础保质 × `keeping` × 品质系数（良 1.15 / 优 1.35）。
- 市场订单交付时按交付批次品质给溢价：良 +8%、优 +20%，耐储额外最高 +4%，完成 `research_seed_selection` 再 +5%。
