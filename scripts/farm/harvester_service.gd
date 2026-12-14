extends Node
## HarvesterService —— 农业自动化第三级：收割机（P7）
##
## 边界：
## - 只收成熟作物（growth >= 0.999），不满的格子一律跳过，不“抢收”；
## - 收下来的产物直接进玩家背包（与播种机扣种子同一套简化：不做粮桶/料斗）；
## - 由 FacilitySimulationService 每 10 分钟 tick 批量调用，自己不做 _process；
## - 不补种、不浇水：收割完的空地留给播种机，形成“收—播—浇”三段接力。
##
## 数据配置：`data/buildings.json` → harvester.farm_automation

const PowerSources := preload("res://scripts/power/power_sources.gd")

const MODULE_ID := "farm_harvest"
const DEFAULT_CELLS_PER_TICK := 6

signal harvested(instance_id: String, count: int, items: Dictionary)

## instance_id -> {reason, harvested_last_tick, power_ratio}
var states: Dictionary = {}

var _ready_done := false


func _ready() -> void:
	if not is_instance_valid(FacilitySimulationService):
		return
	FacilitySimulationService.register_module(MODULE_ID, self)
	_ready_done = true


func is_registered() -> bool:
	return _ready_done and is_instance_valid(FacilitySimulationService) \
		and FacilitySimulationService.has_module(MODULE_ID)


static func _cfg(inst: FacilityInstance) -> Dictionary:
	if inst == null or not is_instance_valid(BuildingManager):
		return {}
	var def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
	var raw: Variant = def.get("farm_automation", {})
	return raw if raw is Dictionary else {}


## 只读状态：UI 与测试共用。
func status(instance_id: String) -> Dictionary:
	var st: Dictionary = states.get(instance_id, {})
	return {
		"harvested_last_tick": int(st.get("harvested_last_tick", 0)),
		"reason": String(st.get("reason", "")),
		"power_ratio": float(st.get("power_ratio", 1.0)),
	}


## 收割覆盖：正前方 5 格宽 × 3 格深，按设施朝向旋转（与播种机同一套旋转规则）。
func coverage_cells(inst: FacilityInstance) -> Array:
	if inst == null:
		return []
	var cfg := _cfg(inst)
	var pattern := String(cfg.get("coverage_pattern", "front_5x3"))
	var half_w := 2
	var depth := 3
	if pattern == "front_3x2":
		half_w = 1
		depth = 2
	var local: Array = []
	for dy in range(-depth, 0):
		for dx in range(-half_w, half_w + 1):
			local.append(Vector2i(dx, dy))
	var out: Array = []
	for raw in local:
		var v: Vector2i = raw
		var r := v
		for _i in range(FacilityInstance.normalize_orientation(inst.orientation)):
			r = Vector2i(-r.y, r.x)
		out.append(inst.cell + r)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.y != b.y:
			return a.y < b.y
		return a.x < b.x
	)
	return out


# ---------------------------------------------------------------- 调度入口
func simulate_batch(context: Dictionary, entities: Array) -> void:
	var now := int(context.get("world_minutes", -1))
	if now < 0 and is_instance_valid(TimeManager):
		now = TimeManager.get_world_minutes_total()
	for raw in entities:
		var entity: Dictionary = raw
		var inst: FacilityInstance = entity.get("instance", null)
		if inst == null:
			continue
		run_once(inst, now)


## 单台收割机跑一次（测试可直接调用）。
func run_once(inst: FacilityInstance, now_minutes: int = -1) -> Dictionary:
	if inst == null:
		return {"ok": false, "harvested": 0, "reason": "没有设施"}
	var st := _state(inst.instance_id)
	st["harvested_last_tick"] = 0
	if inst.state != FacilityInstance.STATE_ACTIVE and inst.state != FacilityInstance.STATE_STANDBY:
		return _done(inst, st, 0, {}, "设施已停用")
	if not FacilityDurability.is_operational(inst.instance_id):
		return _done(inst, st, 0, {}, "耐久不足，等待检修")

	var cfg := _cfg(inst)
	var power := PowerSources.supply_for(inst)
	var ratio := 1.0
	if not PowerSources.demand_def(inst).is_empty():
		ratio = float(power.get("capped_ratio", 0.0))
		st["power_ratio"] = ratio
		if ratio <= 0.0:
			return _done(inst, st, 0, {}, "没有动力（%s）" % String(power.get("reason", "半径为 0")))

	var per_tick := maxi(int(cfg.get("cells_per_tick", DEFAULT_CELLS_PER_TICK)), 1)
	var budget := maxi(int(round(float(per_tick) * minf(ratio, 1.0))), 1)
	var cells_taken := 0
	var items: Dictionary = {}
	var last_skip := ""
	for cell in coverage_cells(inst):
		if cells_taken >= budget:
			break
		var c := SoilManager.get_cell(cell)
		if c == null:
			continue
		if String(c.crop_id) == "":
			last_skip = "覆盖范围内没有成熟的作物"
			continue
		if float(c.growth) < 0.999:
			last_skip = "覆盖范围里的作物还没长熟"
			continue
		var crop_id := String(c.crop_id)
		var profit := CropManager.harvest(c, true)
		if profit.is_empty():
			continue
		var item := String(profit.get("item", ""))
		var amount := int(profit.get("amount", 0))
		if item == "" or amount <= 0:
			continue
		InventoryManager.add_batch_to("bag", item, amount, TimeManager.get_world_minutes_total(),
			"harvester", String(profit.get("quality", "common")), false, float(profit.get("keeping", 1.0)))
		BreedingManager.register_variety_harvest(crop_id, String(profit.get("variety_id", "")))
		ProfileProgress.crop_harvested(crop_id, amount)
		items[item] = int(items.get(item, 0)) + amount
		cells_taken += 1
	if cells_taken > 0:
		var parts := PackedStringArray()
		for item in items:
			parts.append("%s×%d" % [_item_name(String(item)), int(items[item])])
		var reason := "收割 %d 格：%s" % [cells_taken, "、".join(parts)]
		if ratio < 1.0:
			reason += "（动力 %.0f%%）" % (ratio * 100.0)
		harvested.emit(inst.instance_id, cells_taken, items)
		return _done(inst, st, cells_taken, items, reason)
	return _done(inst, st, 0, {}, last_skip if last_skip != "" else "覆盖范围内没有可收的格子")


func _item_name(item_id: String) -> String:
	if is_instance_valid(InventoryManager):
		return InventoryManager.item_name(item_id)
	return item_id


func _done(inst: FacilityInstance, st: Dictionary, count: int, items: Dictionary, reason: String) -> Dictionary:
	st["harvested_last_tick"] = count
	st["reason"] = reason
	states[inst.instance_id] = st
	return {"ok": true, "instance_id": inst.instance_id, "harvested": count, "items": items, "reason": reason}


func _state(instance_id: String) -> Dictionary:
	if not states.has(instance_id):
		states[instance_id] = {"harvested_last_tick": 0, "reason": "", "power_ratio": 1.0}
	return states[instance_id]
