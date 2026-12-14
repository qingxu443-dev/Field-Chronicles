extends Node
## LivestockCareService —— P3b 自动照料台
##
## 边界：
## - 不做第二套计时器；由 FacilitySimulationService 每 10 分钟 tick 调用一次。
## - 一台照料台覆盖半径内的畜群；饲料从仓库扣，饮水仍从家庭资金扣。
## - 自动喂料 / 饮水 / 收产物 / 清粪都在这里做规则判定，AnimalManager 仍是动物数据权威。
## - P3c：接电力（风车/水轮，半径 4 格）。动力不足时按比例少照料畜群并逐 tick 轮转，
##   不会永远只照顾第一群；完全没有动力则本 tick 不干活，等玩家补上动力源。

const PowerSources := preload("res://scripts/power/power_sources.gd")

const MODULE_ID := "livestock_care"
const DEFAULT_RANGE := 8
const DEFAULT_CLEAN_THRESHOLD := 3
const DEFAULT_CLEAN_FLOOR := 40

signal care_ran(instance_id: String, result: Dictionary)

## instance_id -> 最近一次运行状态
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


func _cfg(inst: FacilityInstance) -> Dictionary:
	if inst == null or not is_instance_valid(BuildingManager):
		return {}
	var def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
	var raw: Variant = def.get("farm_automation", {})
	return raw if raw is Dictionary else {}


func status(instance_id: String) -> Dictionary:
	var st: Dictionary = states.get(instance_id, {})
	return {
		"fed_last_tick": int(st.get("fed_last_tick", 0)),
		"watered_last_tick": int(st.get("watered_last_tick", 0)),
		"collected_last_tick": int(st.get("collected_last_tick", 0)),
		"cleaned_last_tick": int(st.get("cleaned_last_tick", 0)),
		"groups": int(st.get("groups", 0)),
		"power_ratio": float(st.get("power_ratio", 1.0)),
		"reason": String(st.get("reason", "")),
	}


func simulate_batch(_context: Dictionary, entities: Array) -> void:
	for raw in entities:
		var entity: Dictionary = raw
		var inst: FacilityInstance = entity.get("instance", null)
		if inst == null:
			continue
		run_once(inst)


## 单台照料台跑一次；测试可直接调用，不依赖调度器。
func run_once(inst: FacilityInstance, _now_minutes: int = -1) -> Dictionary:
	if inst == null:
		return {"ok": false, "reason": "没有设施"}
	var st := _state(inst.instance_id)
	st["fed_last_tick"] = 0
	st["watered_last_tick"] = 0
	st["collected_last_tick"] = 0
	st["cleaned_last_tick"] = 0
	st["groups"] = 0
	if inst.state != FacilityInstance.STATE_ACTIVE and inst.state != FacilityInstance.STATE_STANDBY:
		return _done(inst, st, "设施已停用")
	if not FacilityDurability.is_operational(inst.instance_id):
		return _done(inst, st, "耐久不足，等待检修")

	var power := PowerSources.supply_for(inst)
	var power_def := PowerSources.demand_def(inst)
	var ratio := 1.0
	if not power_def.is_empty():
		ratio = float(power.get("capped_ratio", 0.0))
		st["power_ratio"] = ratio
		if ratio <= 0.0:
			return _done(inst, st, "没有动力（%s）" % String(power.get("reason", "半径内没有运转的风车或水轮")))
	var cfg := _cfg(inst)
	var range := maxi(int(cfg.get("range_cells", DEFAULT_RANGE)), 1)
	var clean_threshold := maxi(int(cfg.get("clean_manure_threshold", DEFAULT_CLEAN_THRESHOLD)), 0)
	var clean_floor := clampi(int(cfg.get("cleanliness_floor", DEFAULT_CLEAN_FLOOR)), 0, 100)
	var auto_feed := bool(cfg.get("auto_feed", true))
	var auto_water := bool(cfg.get("auto_water", true))
	var auto_collect := bool(cfg.get("auto_collect", true))
	var auto_clean := bool(cfg.get("auto_clean", true))

	var groups: Array = AnimalManager.groups_snapshot()
	if groups.is_empty():
		return _done(inst, st, "还没有畜群")
	var covered: Array = []
	for raw in groups:
		var gg: Dictionary = raw
		if _in_range(inst, gg, range):
			covered.append(gg)
	if covered.is_empty():
		return _done(inst, st, "覆盖半径 %d 格内没有畜群" % range)
	# 动力不足按比例少照料：每 tick 至少 1 群，起始位置逐 tick 轮转，避免总从第一群开始。
	var budget := clampi(int(ceil(float(covered.size()) * minf(ratio, 1.0))), 1, covered.size())
	var start := int(st.get("cursor", 0)) % covered.size()
	var reasons: Array = []
	for k in range(budget):
		var g: Dictionary = covered[(start + k) % covered.size()]
		var gid := String(g.get("id", ""))
		st["groups"] = int(st.get("groups", 0)) + 1
		if auto_feed:
			var fr := AnimalManager.feed_group_from_storage(gid)
			if bool(fr.get("ok", false)):
				st["fed_last_tick"] = int(st.get("fed_last_tick", 0)) + int(fr.get("fed", 0))
			elif String(fr.get("reason", "")) not in ["already_fed", ""]:
				reasons.append("饲料不足")
		if auto_water:
			var wr := AnimalManager.drink_group(gid)
			if bool(wr.get("ok", false)):
				st["watered_last_tick"] = int(st.get("watered_last_tick", 0)) + int(wr.get("watered", 0))
			elif String(wr.get("reason", "")) not in ["already_watered", ""]:
				reasons.append("饮水失败：%s" % String(wr.get("reason", "")))
		if auto_collect:
			var cr := AnimalManager.collect_group(gid)
			if bool(cr.get("ok", false)):
				st["collected_last_tick"] = int(st.get("collected_last_tick", 0)) + int(cr.get("amount", 0))
			elif String(cr.get("reason", "")) not in ["nothing_to_collect", ""]:
				reasons.append("收取失败：%s" % String(cr.get("reason", "")))
		if auto_clean:
			var need_clean := int(g.get("manure", 0)) >= clean_threshold \
				or int(g.get("cleanliness", 100)) < clean_floor
			if need_clean:
				var clr := AnimalManager.clean_group(gid)
				if bool(clr.get("ok", false)):
					st["cleaned_last_tick"] = int(st.get("cleaned_last_tick", 0)) + 1
				else:
					reasons.append("清粪失败：%s" % String(clr.get("reason", "")))
	st["cursor"] = (start + budget) % covered.size()
	var reason := "；".join(PackedStringArray(reasons))
	if reason == "":
		reason = "待机：已喂过、饮过，暂无待收产物" \
			if int(st.get("fed_last_tick", 0)) == 0 and int(st.get("watered_last_tick", 0)) == 0 \
			else "照料完成"
	if ratio < 0.999:
		reason += "（动力 %.0f%%，本 tick 照料 %d/%d 群）" % [
			ratio * 100.0, budget, covered.size()]
	return _done(inst, st, reason)


func _done(inst: FacilityInstance, st: Dictionary, reason: String) -> Dictionary:
	st["reason"] = reason
	states[inst.instance_id] = st
	var result := status(inst.instance_id).duplicate(true)
	care_ran.emit(inst.instance_id, result)
	return result


func _state(instance_id: String) -> Dictionary:
	var raw: Variant = states.get(instance_id, {})
	return raw if raw is Dictionary else {}


func _in_range(inst: FacilityInstance, group: Dictionary, range: int) -> bool:
	var pen := _pen_cell(String(group.get("species", "")))
	if pen.x < 0:
		return false
	return absi(pen.x - inst.cell.x) + absi(pen.y - inst.cell.y) <= range


## 每种畜舍当前只有一间；按物种找最近的一间，后续多间再按地块细分。
func _pen_cell(species_id: String) -> Vector2i:
	var hb := String(AnimalManager.get_def(species_id).get("housing_building", ""))
	if hb == "":
		return Vector2i(-9999, -9999)
	var best := Vector2i(-9999, -9999)
	for raw in BuildingManager.instances:
		if not (raw is FacilityInstance):
			continue
		var inst: FacilityInstance = raw
		if inst.definition_id == hb:
			best = inst.cell
			break
	return best
