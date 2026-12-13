extends RefCounted
class_name FacilityAdmin
## 工坊管理站的数据层：统一读取设施实例、状态、位置、网络、水/产能与统计。
## 只做查询与状态切换；耐久、故障生成、维护成本在后续模块接入，这里不伪造。

const STATE_LABELS := {
	"uninitialized": "未初始化",
	"standby": "待机",
	"active": "运行",
	"disabled": "停用",
	"faulted": "故障",
	"sleeping": "休眠",
	"unavailable": "不可用",
}

const CATEGORY_LABELS := {
	"building": "建筑",
	"infrastructure": "水利与基础设施",
	"production": "生产设施",
	"storage": "仓储",
	"other": "其他",
}


static func state_label(state: String) -> String:
	return String(STATE_LABELS.get(state, state))


static func category_label(category: String) -> String:
	return String(CATEGORY_LABELS.get(category, category))


static func _network_id(inst: FacilityInstance) -> String:
	if not is_instance_valid(FacilityNetwork):
		return ""
	var role := WaterNetwork.device_role(inst)
	if role == "":
		return ""
	return FacilityNetwork.network_id("water", inst.instance_id)


static func _water_detail(inst: FacilityInstance) -> String:
	var role := WaterNetwork.device_role(inst)
	match role:
		"pump":
			var mode := "自动" if WaterNetwork.pump_auto(inst.instance_id) else "手动"
			var running := "运行中" if WaterNetwork.pump_active(inst.instance_id) else "未运行"
			var reason := WaterNetwork.pump_auto_reason(inst.instance_id)
			var power := WaterNetwork.pump_power_ratio(inst.instance_id)
			var power_text := "" if power >= 0.999 else " · 动力 %.0f%%" % (power * 100.0)
			if mode == "自动" and reason != "":
				return "%s泵 · %s · %s%s" % [mode, running, reason, power_text]
			return "%s泵 · %s%s" % [mode, running, power_text]
		"tank":
			var st := WaterNetwork.get_device_connection_state(inst.instance_id)
			return "储水 %.2f / %.2f WU · 进水%s · 出水%s" % [
				float(st.get("stored_mwu", 0)) / 1000.0,
				float(st.get("capacity_mwu", 0)) / 1000.0,
				"开" if bool(st.get("inlet_open", true)) else "关",
				"开" if bool(st.get("outlet_open", true)) else "关"]
		"sprinkler":
			return "覆盖 %d 格 · 朝向 %d" % [WaterNetwork.coverage_cells(inst).size(), inst.orientation]
		"valve":
			return "水阀 · %s" % ("开启" if WaterNetwork.valve_open(inst.instance_id) else "关闭")
		"pipe":
			return "管道 · 只负责连通"
	if role == "":
		var farm: Variant = BuildingManager.defs.get(inst.definition_id, {}).get("farm_automation", {})
		if farm is Dictionary and not (farm as Dictionary).is_empty():
			var status := SeedDrillService.status(inst.instance_id)
			return "播种机 · %s · 背包种子 %d · 上次 %d 格" % [
				String(CropManager.get_def(String(status.get("crop_id", ""))).get("name", "未设置")),
				int(status.get("seeds", 0)), int(status.get("planted_last_tick", 0))]
	return ""


static func _flow_detail(def: Dictionary) -> String:
	var parts: Array = []
	if def.has("capacity"):
		parts.append("容量 %s" % str(def.get("capacity")))
	if def.has("power_use"):
		parts.append("耗电 %s" % str(def.get("power_use")))
	if def.has("water_use"):
		parts.append("耗水 %s" % str(def.get("water_use")))
	if def.has("inputs"):
		parts.append("输入 %s" % str(def.get("inputs")))
	if def.has("outputs"):
		parts.append("输出 %s" % str(def.get("outputs")))
	return " · ".join(parts)


## 统一设施行：id、定义、类别、状态、位置、朝向、网络、详情。
static func rows() -> Array:
	var out: Array = []
	for raw in BuildingManager.instances:
		if not (raw is FacilityInstance):
			continue
		var inst: FacilityInstance = raw
		var def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
		var cat := String(def.get("category", "other"))
		var nid := _network_id(inst)
		var detail := _water_detail(inst)
		if detail == "":
			detail = _flow_detail(def)
		var dur := FacilityDurability.report(inst.instance_id)
		out.append({
			"instance_id": inst.instance_id,
			"definition_id": inst.definition_id,
			"name": String(def.get("name", inst.definition_id)),
			"category": cat,
			"category_label": category_label(cat),
			"state": inst.state,
			"state_label": state_label(inst.state),
			"cell": [inst.cell.x, inst.cell.y],
			"orientation": inst.orientation,
			"network_id": nid,
			"detail": detail,
			"maintenance_count": int(inst.configuration.get("maintenance_count", 0)),
			"last_maintenance_day": int(inst.configuration.get("last_maintenance_day", -1)),
			"durability": int(dur.get("durability", 0)),
			"durability_max": int(dur.get("durability_max", 1)),
			"durability_ratio": float(dur.get("ratio", 1.0)),
			"needs_repair": bool(dur.get("needs_repair", false)),
			"can_repair": bool(dur.get("can_repair", false)),
			"repair_materials": dur.get("repair_materials", {}),
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if String(a.get("category", "")) != String(b.get("category", "")):
			return String(a.get("category", "")) < String(b.get("category", ""))
		return String(a.get("instance_id", "")) < String(b.get("instance_id", "")))
	return out


static func stats() -> Dictionary:
	var total := 0
	var by_state: Dictionary = {}
	var by_category: Dictionary = {}
	var stored := 0
	var capacity := 0
	var durability_sum := 0.0
	var need_repair := 0
	for raw in rows():
		var r: Dictionary = raw
		total += 1
		var st := String(r.get("state", ""))
		by_state[st] = int(by_state.get(st, 0)) + 1
		var cat := String(r.get("category", "other"))
		by_category[cat] = int(by_category.get(cat, 0)) + 1
		durability_sum += float(r.get("durability_ratio", 1.0))
		if bool(r.get("needs_repair", false)):
			need_repair += 1
		if String(r.get("definition_id", "")) == "water_tank":
			var inst := BuildingManager.get_instance(String(r.get("instance_id", "")))
			if inst != null:
				var ws := WaterNetwork.get_device_connection_state(inst.instance_id)
				stored += int(ws.get("stored_mwu", 0))
				capacity += int(ws.get("capacity_mwu", 0))
	var networks: Array = WaterNetwork.network_ids() if WaterNetwork.has_method("network_ids") else []
	return {
		"total": total,
		"by_state": by_state,
		"by_category": by_category,
		"networks": networks.size(),
		"water_stored_mwu": stored,
		"water_capacity_mwu": capacity,
		"crafting_busy": CraftingManager.is_busy() if CraftingManager.has_method("is_busy") else false,
		"crafting_queue": CraftingManager.queue_size() if CraftingManager.has_method("queue_size") else 0,
		"market_open_shops": _open_market_shops(),
		"avg_durability": durability_sum / float(maxi(total, 1)),
		"need_repair": need_repair,
	}


static func _open_market_shops() -> int:
	var n := 0
	if MarketManager == null:
		return n
	for sid in MarketManager.shop_ids():
		if bool(MarketManager.shop_status(String(sid)).get("open", false)):
			n += 1
	return n


static func set_enabled(instance_id: String, enabled: bool) -> Dictionary:
	var inst := BuildingManager.get_instance(instance_id)
	if inst == null:
		return {"ok": false, "message": "设施不存在"}
	if String(inst.state) == "faulted":
		return {"ok": false, "message": "故障设施先检修，不能直接启用"}
	var next := "active" if enabled else "disabled"
	if not BuildingManager.set_instance_state(instance_id, next):
		return {"ok": false, "message": "状态切换失败"}
	return {"ok": true, "message": "%s已%s" % [instance_id, "启用" if enabled else "停用"], "state": next}


## 检修委托给 FacilityDurability：检查材料、扣材料、恢复耐久与运行状态。
static func repair(instance_id: String) -> Dictionary:
	return FacilityDurability.repair(instance_id)
