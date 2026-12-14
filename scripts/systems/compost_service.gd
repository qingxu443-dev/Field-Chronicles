extends Node
## CompostService —— P3c 堆肥箱
##
## 边界：
## - 不另建计时器；由 FacilitySimulationService 按 simulation_profile 的 120 分钟间隔调度。
## - 只做“仓库厩肥 → 堆肥”的定期转化，不改动物状态；清粪仍由 AnimalManager 负责。
## - 不吃电力：靠自然发酵，和风车/水轮无关。
## - 厩肥或堆肥任一放不进仓库时整批不做，绝不吃掉一半材料。

signal compost_made(instance_id: String, batches: int, compost: int)

const MODULE_ID := "compost"
const DEFAULT_MANURE_PER_BATCH := 3
const DEFAULT_COMPOST_PER_BATCH := 1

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


func status(instance_id: String) -> Dictionary:
	var st: Dictionary = states.get(instance_id, {})
	return {
		"batches_last_tick": int(st.get("batches_last_tick", 0)),
		"total_batches": int(st.get("total_batches", 0)),
		"total_compost": int(st.get("total_compost", 0)),
		"reason": String(st.get("reason", "")),
	}


func simulate_batch(_context: Dictionary, entities: Array) -> void:
	for raw in entities:
		var entity: Dictionary = raw
		var inst: FacilityInstance = entity.get("instance", null)
		if inst == null:
			continue
		run_once(inst)


## 单台堆肥箱跑一次；测试可直接调用，不依赖调度器。
func run_once(inst: FacilityInstance) -> Dictionary:
	if inst == null:
		return {"ok": false, "reason": "没有设施"}
	var st := _state(inst.instance_id)
	st["batches_last_tick"] = 0
	if inst.state != FacilityInstance.STATE_ACTIVE and inst.state != FacilityInstance.STATE_STANDBY:
		return _done(inst, st, "设施已停用")
	if not FacilityDurability.is_operational(inst.instance_id):
		return _done(inst, st, "耐久不足，等待检修")

	var cfg := _cfg(inst)
	var container := String(cfg.get("container", "warehouse"))
	var manure_per := maxi(int(cfg.get("manure_per_batch", DEFAULT_MANURE_PER_BATCH)), 1)
	var compost_per := maxi(int(cfg.get("compost_per_batch", DEFAULT_COMPOST_PER_BATCH)), 1)

	if InventoryManager.get_container(container) == null:
		return _done(inst, st, "仓库不可用")
	var have := InventoryManager.count_in(container, "manure")
	if have < manure_per:
		return _done(inst, st, "厩肥不足：%d/%d 份" % [have, manure_per])
	if not InventoryManager.can_add_to(container, "compost", compost_per):
		return _done(inst, st, "堆肥放不进仓库")
	var removed := InventoryManager.remove_from(container, "manure", manure_per)
	if removed < manure_per:
		if removed > 0:
			InventoryManager.add_to(container, "manure", removed)
		return _done(inst, st, "厩肥不足：%d/%d 份" % [removed, manure_per])
	var added := InventoryManager.add_to(container, "compost", compost_per)
	if added < compost_per:
		InventoryManager.add_to(container, "manure", removed)
		return _done(inst, st, "堆肥放不进仓库")

	st["batches_last_tick"] = 1
	st["total_batches"] = int(st.get("total_batches", 0)) + 1
	st["total_compost"] = int(st.get("total_compost", 0)) + added
	compost_made.emit(inst.instance_id, 1, added)
	return _done(inst, st, "沤成堆肥 ×%d（用掉厩肥 %d 份）" % [added, removed])


func _cfg(inst: FacilityInstance) -> Dictionary:
	if inst == null or not is_instance_valid(BuildingManager):
		return {}
	var def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
	var raw: Variant = def.get("compost_cfg", {})
	return raw if raw is Dictionary else {}


func _done(inst: FacilityInstance, st: Dictionary, reason: String) -> Dictionary:
	st["reason"] = reason
	states[inst.instance_id] = st
	return status(inst.instance_id).duplicate(true)


func _state(instance_id: String) -> Dictionary:
	var raw: Variant = states.get(instance_id, {})
	return raw if raw is Dictionary else {}