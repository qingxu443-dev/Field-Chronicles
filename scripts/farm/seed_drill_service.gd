extends Node
## SeedDrillService —— 农业自动化第一级：播种机（P7）
##
## 边界：
## - 一台播种机 = 一个设施实例 + 一份配置（种什么作物），不做全局“农田自动化”总控。
## - 由 FacilitySimulationService 每 10 分钟 tick 批量调用，自己没有 _process、不订阅时间信号。
## - 种子从玩家背包扣（规格未定“种子箱/料斗”），所以背包没种子时机器会明确停在“缺种子”，不会偷跑。
## - 季节规则完全复用 CropManager.can_plant_season(crop, cell)：温室内照旧豁免，室外按季节。
## - 只播种，不收割、不浇水；浇水仍归 WaterNetwork 的洒水器。
##
## 数据配置：`data/buildings.json` → seed_drill.farm_automation
##   action / coverage_pattern / cells_per_tick / default_crop / power

const PowerSources := preload("res://scripts/power/power_sources.gd")

const MODULE_ID := "farm"
const DEFAULT_CROP := "wheat"
const DEFAULT_CELLS_PER_TICK := 3

signal drill_planted(instance_id: String, crop_id: String, count: int)

## instance_id -> {reason, planted_last_tick, crop_id, power_ratio}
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


## 播种机配置里指定的作物；读档后配置仍在设施实例上。
func crop_of(instance_id: String) -> String:
	var inst := BuildingManager.get_instance(instance_id)
	var cfg := _cfg(inst)
	var crop := String(inst.configuration.get("crop_id", "")) if inst != null else ""
	if crop == "":
		crop = String(cfg.get("default_crop", DEFAULT_CROP))
	return crop


## 设定播种机要种的作物。只接受 crops.json 里存在的作物。
func set_crop(instance_id: String, crop_id: String) -> Dictionary:
	var inst := BuildingManager.get_instance(instance_id)
	if inst == null:
		return {"ok": false, "message": "没有这台播种机"}
	if CropManager.get_def(crop_id).is_empty():
		return {"ok": false, "message": "没有这种作物：%s" % crop_id}
	if not BuildingManager.set_instance_configuration(instance_id, "crop_id", crop_id):
		return {"ok": false, "message": "设置作物失败"}
	_mark_dirty(instance_id)
	return {"ok": true, "crop_id": crop_id, "name": String(CropManager.get_def(crop_id).get("name", crop_id))}


## 玩家背包里现成的种子作物（UI 换作物时用）。
func crops_with_seeds() -> Array:
	var out: Array = []
	for crop_id in CropManager.order:
		var seed_item := CropManager.get_seed_item(String(crop_id))
		if seed_item != "" and InventoryManager.has_item(seed_item, 1):
			out.append(String(crop_id))
	return out


## 只读状态：UI 与测试共用。
func status(instance_id: String) -> Dictionary:
	var st: Dictionary = states.get(instance_id, {})
	var crop := crop_of(instance_id)
	var seed_item := CropManager.get_seed_item(crop)
	return {
		"crop_id": crop,
		"seeds": InventoryManager.get_count(seed_item) if seed_item != "" else 0,
		"seed_item": seed_item,
		"planted_last_tick": int(st.get("planted_last_tick", 0)),
		"reason": String(st.get("reason", "")),
		"power_ratio": float(st.get("power_ratio", 1.0)),
	}


## 播种覆盖：与洒水器同一套 front_3x2，按设施朝向旋转。
func coverage_cells(inst: FacilityInstance) -> Array:
	if inst == null:
		return []
	var local: Array = [
		Vector2i(-1, -2), Vector2i(0, -2), Vector2i(1, -2),
		Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1),
	]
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


## 单台播种机跑一次（测试可直接调用）。返回本次结果字典。
func run_once(inst: FacilityInstance, now_minutes: int = -1) -> Dictionary:
	if inst == null:
		return {"ok": false, "planted": 0, "reason": "没有设施"}
	var now := now_minutes
	if now < 0 and is_instance_valid(TimeManager):
		now = TimeManager.get_world_minutes_total()
	var st := _state(inst.instance_id)
	st["planted_last_tick"] = 0
	if inst.state != FacilityInstance.STATE_ACTIVE and inst.state != FacilityInstance.STATE_STANDBY:
		return _done(inst, st, 0, "设施已停用")
	if not FacilityDurability.is_operational(inst.instance_id):
		return _done(inst, st, 0, "耐久不足，等待检修")

	var cfg := _cfg(inst)
	var power := PowerSources.supply_for(inst)
	var ratio := 1.0
	if not PowerSources.demand_def(inst).is_empty():
		ratio = float(power.get("capped_ratio", 0.0))
		st["power_ratio"] = ratio
		if ratio <= 0.0:
			return _done(inst, st, 0, "没有动力（%s）" % String(power.get("reason", "半径为 0")))
	var crop := crop_of(inst.instance_id)
	var crop_def := CropManager.get_def(crop)
	if crop_def.is_empty():
		return _done(inst, st, 0, "作物配置无效：%s" % crop)
	st["crop_id"] = crop
	var seed_item := CropManager.get_seed_item(crop)
	if seed_item == "":
		return _done(inst, st, 0, "这种作物没有种子物品")

	var per_tick := maxi(int(cfg.get("cells_per_tick", DEFAULT_CELLS_PER_TICK)), 1)
	# 动力不足按比例少播：至少保留 1 格，避免“有一点电却完全不动”的观感断层。
	var budget := maxi(int(round(float(per_tick) * minf(ratio, 1.0))), 1)
	var planted := 0
	var last_skip := ""
	for cell in coverage_cells(inst):
		if planted >= budget:
			break
		var c := SoilManager.get_cell(cell)
		if c == null or not c.tilled:
			last_skip = "覆盖范围内没有开垦好的空地"
			continue
		if String(c.crop_id) != "":
			last_skip = "覆盖范围内都已经种上了"
			continue
		if not CropManager.can_plant_season(crop, cell):
			last_skip = "%s不适合在%s季种植（温室除外）" % [
				String(crop_def.get("name", crop)), TimeManager.get_season_name()]
			continue
		if not InventoryManager.has_item(seed_item, 1):
			last_skip = "背包里没有%s种子" % String(crop_def.get("name", crop))
			break
		InventoryManager.remove_item(seed_item, 1)
		SoilManager.set_crop(cell, crop, TimeManager.day_index)
		planted += 1
	if planted > 0:
		var reason := "播下 %d 格%s" % [planted, String(crop_def.get("name", crop))]
		if ratio < 1.0:
			reason += "（动力 %.0f%%）" % (ratio * 100.0)
		drill_planted.emit(inst.instance_id, crop, planted)
		return _done(inst, st, planted, reason)
	return _done(inst, st, 0, last_skip if last_skip != "" else "没有可播的格子")


func _done(inst: FacilityInstance, st: Dictionary, planted: int, reason: String) -> Dictionary:
	st["planted_last_tick"] = planted
	st["reason"] = reason
	states[inst.instance_id] = st
	return {"ok": true, "instance_id": inst.instance_id, "planted": planted, "reason": reason}


func _state(instance_id: String) -> Dictionary:
	if not states.has(instance_id):
		states[instance_id] = {"planted_last_tick": 0, "reason": "", "power_ratio": 1.0}
	return states[instance_id]


func _mark_dirty(instance_id: String) -> void:
	if is_instance_valid(FacilitySimulationService):
		FacilitySimulationService.mark_dirty(instance_id, "seed_drill_config")
