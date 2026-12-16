extends Node
## FacilityDurability —— 设施耐久、日磨损、故障与检修。
## 参数集中在 data/facility_maintenance.json，全部为待平衡参数。
## 耐久写入 FacilityInstance.configuration，随建筑存档持久化。

const CONFIG_PATH := "res://data/facility_maintenance.json"

var _config: Dictionary = {}
var _loaded := false


func _ready() -> void:
	ensure_loaded()
	if not TimeManager.day_started.is_connected(_on_day_started):
		TimeManager.day_started.connect(_on_day_started)


func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var f := FileAccess.open(CONFIG_PATH, FileAccess.READ)
	if f == null:
		push_warning("[durability] 读不到 %s" % CONFIG_PATH)
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("[durability] 配置解析失败")
		return
	_config = data


func _def_cfg(definition_id: String) -> Dictionary:
	ensure_loaded()
	var base: Dictionary = (_config.get("default", {}) as Dictionary).duplicate(true)
	var by: Variant = _config.get("by_definition", {})
	if by is Dictionary and (by as Dictionary).has(definition_id):
		var over: Dictionary = (by as Dictionary)[definition_id]
		for k in over.keys():
			base[k] = over[k]
	return base


func _inst(instance_id: String) -> FacilityInstance:
	return BuildingManager.get_instance(instance_id)


func _category(inst: FacilityInstance) -> String:
	var def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
	return String(def.get("category", "other"))


func ensure(instance_id: String) -> Dictionary:
	var inst := _inst(instance_id)
	if inst == null:
		return {}
	var cfg := _def_cfg(inst.definition_id)
	if not inst.configuration.has("durability_max"):
		# 建造时用的材料成色决定上限：好料盖的房子更禁得住用
		var mult := InventoryManager.quality_durability_factor(String(inst.configuration.get("build_quality", "")))
		inst.configuration["durability_max"] = int(round(float(cfg.get("max", 100)) * mult))
	if not inst.configuration.has("durability"):
		inst.configuration["durability"] = int(inst.configuration["durability_max"])
	return {
		"current": int(inst.configuration.get("durability", 0)),
		"max": int(inst.configuration.get("durability_max", 1)),
		"wear_per_day": int(cfg.get("wear_per_day", 0)),
		"repair_amount": int(cfg.get("repair_amount", 0)),
		"repair_warn_ratio": float(cfg.get("repair_warn_ratio", 0.6)),
		"repair_materials": (cfg.get("repair_materials", {}) as Dictionary).duplicate(true),
	}


func current(instance_id: String) -> int:
	var st := ensure(instance_id)
	return int(st.get("current", 0))


func maximum(instance_id: String) -> int:
	var st := ensure(instance_id)
	return maxi(1, int(st.get("max", 1)))


func ratio(instance_id: String) -> float:
	return clampf(float(current(instance_id)) / float(maximum(instance_id)), 0.0, 1.0)


func is_operational(instance_id: String) -> bool:
	var inst := _inst(instance_id)
	if inst == null:
		return false
	if String(inst.state) == FacilityInstance.STATE_FAULTED or String(inst.state) == FacilityInstance.STATE_UNAVAILABLE:
		return false
	if String(inst.state) == FacilityInstance.STATE_DISABLED:
		return false
	return current(instance_id) > 0


func building_instance_id(definition_id: String) -> String:
	for raw in BuildingManager.instances:
		if raw is FacilityInstance and String((raw as FacilityInstance).definition_id) == definition_id:
			return (raw as FacilityInstance).instance_id
	return ""


func is_building_operational(definition_id: String) -> bool:
	var iid := building_instance_id(definition_id)
	return iid != "" and is_operational(iid)


## 扣耐久；到 0 自动故障，并停掉正在运行的水泵。
func apply_wear(instance_id: String, amount: int, reason: String = "") -> Dictionary:
	var inst := _inst(instance_id)
	if inst == null:
		return {"ok": false, "message": "设施不存在"}
	ensure(instance_id)
	if amount <= 0:
		return {"ok": true, "current": current(instance_id), "faulted": false}
	var before := current(instance_id)
	var after := maxi(0, before - amount)
	inst.configuration["durability"] = after
	inst.configuration["last_wear_day"] = int(TimeManager.day_index)
	if after <= 0:
		if String(inst.state) != FacilityInstance.STATE_FAULTED:
			BuildingManager.set_instance_state(instance_id, FacilityInstance.STATE_FAULTED)
		if WaterNetwork.device_role(inst) == "pump":
			WaterNetwork.command_device(instance_id, "set_pump_active", {"active": false})
		GameManager.notify("%s 耐久耗尽，已故障停机，请到工坊管理站检修" % _name_of(inst))
		return {"ok": true, "current": 0, "faulted": true, "before": before, "reason": reason}
	return {"ok": true, "current": after, "faulted": false, "before": before, "reason": reason}


func apply_wear_building(definition_id: String, amount: int, reason: String = "") -> Dictionary:
	var iid := building_instance_id(definition_id)
	if iid == "":
		return {"ok": false, "message": "没有这座建筑"}
	return apply_wear(iid, amount, reason)


## 日磨损：只磨基础设施、生产设施与工坊；普通住宅/仓库不因时间掉耐久。
func apply_daily_wear() -> Array:
	var out: Array = []
	for raw in BuildingManager.instances:
		if not (raw is FacilityInstance):
			continue
		var inst: FacilityInstance = raw
		var cat := _category(inst)
		if cat != "infrastructure" and cat != "production" and inst.definition_id != "workshop":
			continue
		if String(inst.state) == FacilityInstance.STATE_DISABLED or String(inst.state) == FacilityInstance.STATE_FAULTED:
			continue
		var st := ensure(inst.instance_id)
		var wear := int(st.get("wear_per_day", 0))
		if wear <= 0:
			continue
		out.append(apply_wear(inst.instance_id, wear, "daily"))
	return out


func _on_day_started(_day_index: int) -> void:
	apply_daily_wear()


func _name_of(inst: FacilityInstance) -> String:
	var def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
	return String(def.get("name", inst.definition_id))


## 检修：检查并一次性扣除材料，再恢复耐久与运行状态；材料不足则整笔失败。
func repair(instance_id: String) -> Dictionary:
	var inst := _inst(instance_id)
	if inst == null:
		return {"ok": false, "message": "设施不存在"}
	var st := ensure(instance_id)
	var cur := int(st.get("current", 0))
	var mx := maxi(1, int(st.get("max", 1)))
	if cur >= mx and String(inst.state) == FacilityInstance.STATE_ACTIVE:
		return {"ok": false, "message": "设施耐久已满，不需要检修"}
	var mats: Dictionary = st.get("repair_materials", {})
	for raw_id in mats.keys():
		var have := InventoryManager.count_in("bag", String(raw_id))
		var need := int(mats[raw_id])
		if have < need:
			return {"ok": false, "message": "检修材料不足：%s 需要 %d，背包只有 %d" % [
				InventoryManager.item_name(String(raw_id)), need, have]}
	for raw_id2 in mats.keys():
		InventoryManager.remove_from("bag", String(raw_id2), int(mats[raw_id2]))
	var add := maxi(1, int(st.get("repair_amount", 0)))
	inst.configuration["durability"] = mini(mx, cur + add)
	inst.configuration["maintenance_count"] = int(inst.configuration.get("maintenance_count", 0)) + 1
	inst.configuration["last_maintenance_day"] = int(TimeManager.day_index)
	if String(inst.state) == FacilityInstance.STATE_FAULTED or String(inst.state) == FacilityInstance.STATE_UNAVAILABLE:
		BuildingManager.set_instance_state(instance_id, FacilityInstance.STATE_ACTIVE)
	BuildingManager.facility_changed.emit(instance_id)
	GameManager.notify("%s 检修完成，耐久 %d/%d" % [_name_of(inst), int(inst.configuration["durability"]), mx])
	return {"ok": true, "message": "检修完成", "current": int(inst.configuration["durability"]),
		"max": mx, "maintenance_count": int(inst.configuration["maintenance_count"])}


## 待检修：故障/不可用，或耐久低于预警比例；用于列表高亮与统计。
func needs_repair(instance_id: String) -> bool:
	var inst := _inst(instance_id)
	if inst == null:
		return false
	if String(inst.state) == FacilityInstance.STATE_FAULTED or String(inst.state) == FacilityInstance.STATE_UNAVAILABLE:
		return true
	var st := ensure(instance_id)
	return ratio(instance_id) < float(st.get("repair_warn_ratio", 0.6))


## 可检修：只要未满耐久或处于故障/不可用，就允许花材料维护。
func can_repair(instance_id: String) -> bool:
	var inst := _inst(instance_id)
	if inst == null:
		return false
	if String(inst.state) == FacilityInstance.STATE_FAULTED or String(inst.state) == FacilityInstance.STATE_UNAVAILABLE:
		return true
	return current(instance_id) < maximum(instance_id)


func report(instance_id: String) -> Dictionary:
	var st := ensure(instance_id)
	var inst := _inst(instance_id)
	return {
		"durability": int(st.get("current", 0)),
		"durability_max": int(st.get("max", 1)),
		"ratio": ratio(instance_id),
		"faulted": inst != null and String(inst.state) == FacilityInstance.STATE_FAULTED,
		"needs_repair": needs_repair(instance_id),
		"can_repair": can_repair(instance_id),
		"repair_materials": st.get("repair_materials", {}),
	}
