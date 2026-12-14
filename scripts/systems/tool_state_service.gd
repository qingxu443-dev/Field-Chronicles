extends Node
## ToolStateService —— 工具耐久 / 水壶水量的唯一权威状态层（规格 I-2）
## 只保存玩家运行时状态；最大耐久、容量等静态值来自 data/tools.json。
## UI 与 Player 只能通过本服务读取或请求扣减，禁止自己维护第二份数值。

signal tool_state_changed(tool_id: String)
signal tool_broken(tool_id: String)
signal tool_repaired(tool_id: String, durability_current: int)
signal resource_changed(tool_id: String, resource_id: String, current: int, maximum: int)
signal registry_changed()
signal tool_upgraded(tool_id: String, tier: int)

const TOOLS_PATH := "res://data/tools.json"
const SCHEMA_VERSION := 1
const CORE_TOOLS := ["tool_hoe", "tool_watering_can", "tool_sickle", "tool_seed_bag"]
const WATER := "resource_water"

var definitions: Dictionary = {}     # tool_id -> 静态定义
var order: Array = []                # 按 hotbar.order 排序的核心工具
var states: Dictionary = {}          # tool_id -> {durability_current, resources:{rid:current}}
var loaded := false


func _ready() -> void:
	load_definitions()
	reset_to_defaults()


# ---------------------------------------------------------------- 定义
func load_definitions() -> void:
	definitions.clear()
	order.clear()
	var f := FileAccess.open(TOOLS_PATH, FileAccess.READ)
	if f == null:
		push_error("[ToolStateService] 缺少工具定义 %s" % TOOLS_PATH)
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_error("[ToolStateService] 工具定义不是合法 JSON 对象")
		return
	var report := {"registered": 0, "invalid": 0}
	for raw in data.get("tools", []):
		if typeof(raw) != TYPE_DICTIONARY:
			report["invalid"] += 1
			continue
		var d: Dictionary = raw
		var tid := String(d.get("tool_id", ""))
		if tid == "" or definitions.has(tid):
			push_error("[ToolStateService] 工具 ID 为空或重复：%s" % tid)
			report["invalid"] += 1
			continue
		var dur: Dictionary = d.get("durability", {})
		if String(dur.get("mode", "none")) == "per_successful_action" and int(dur.get("max", 0)) <= 0:
			push_error("[ToolStateService] %s 的耐久上限必须大于 0" % tid)
			report["invalid"] += 1
			continue
		for r in d.get("resources", []):
			if int(r.get("max", 0)) <= 0:
				push_error("[ToolStateService] %s 的资源 %s 上限非法" % [tid, String(r.get("resource_id", ""))])
				report["invalid"] += 1
		definitions[tid] = d
		report["registered"] += 1
	order.clear()
	for tid in definitions.keys():
		order.append(tid)
	order.sort_custom(func(a, b):
		var oa := int(definitions[a].get("hotbar", {}).get("order", 99))
		var ob := int(definitions[b].get("hotbar", {}).get("order", 99))
		if oa == ob:
			return String(a) < String(b)
		return oa < ob)
	loaded = true
	print("[ToolStateService] 注册 %d 件工具，非法 %d 条" % [report["registered"], report["invalid"]])
	registry_changed.emit()


func has_definition(tool_id: String) -> bool:
	return definitions.has(tool_id)


func get_definition(tool_id: String) -> Dictionary:
	return definitions.get(tool_id, {})


func display_name(tool_id: String) -> String:
	var base := String(get_definition(tool_id).get("name", tool_id))
	var td := tier_def(tool_id)
	var prefix := String(td.get("name", "")) if not td.is_empty() else ""
	return base if prefix == "" else prefix + base


func icon_index(tool_id: String) -> int:
	return int(get_definition(tool_id).get("icon", 0))


func tool_id_for_index(index: int) -> String:
	if index < 0 or index >= order.size():
		return ""
	return String(order[index])


func index_for_tool(tool_id: String) -> int:
	return order.find(tool_id)


## items.json 里的工具物品 ID（hoe / watering_can / sickle / seed_bag）与 tool_id 的显式映射。
## 不靠裁剪字符串推导，避免以后加工具时误判。
const ITEM_TOOL_MAP := {
	"hoe": "tool_hoe",
	"watering_can": "tool_watering_can",
	"sickle": "tool_sickle",
	"seed_bag": "tool_seed_bag",
	"shears": "tool_shears",
}


func tool_id_for_item(item_id: String) -> String:
	return String(ITEM_TOOL_MAP.get(item_id, item_id))


func item_id_for_tool(tool_id: String) -> String:
	for k in ITEM_TOOL_MAP.keys():
		if String(ITEM_TOOL_MAP[k]) == tool_id:
			return String(k)
	return tool_id


# ---------------------------------------------------------------- 状态
func reset_to_defaults() -> void:
	states.clear()
	for tid in order:
		states[tid] = _fresh_state(String(tid))
	_emit_all()


func _fresh_state(tool_id: String) -> Dictionary:
	var d := get_definition(tool_id)
	var dur: Dictionary = d.get("durability", {})
	var out := {
		"durability_current": int(dur.get("max", 0)) if String(dur.get("mode", "none")) == "per_successful_action" else 0,
		"resources": {},
		"tier": 0,
	}
	for r in d.get("resources", []):
		out["resources"][String(r.get("resource_id", ""))] = int(r.get("initial", r.get("max", 0)))
	return out


func _ensure_state(tool_id: String) -> void:
	if not states.has(tool_id):
		states[tool_id] = _fresh_state(tool_id)


## 档位定义：没有 tiers 的工具视为只有一档，返回空字典
func tier_defs(tool_id: String) -> Array:
	var t: Array = get_definition(tool_id).get("tiers", [])
	return t


func tier(tool_id: String) -> int:
	_ensure_state(tool_id)
	return clampi(int(states[tool_id].get("tier", 0)), 0, maxi(tier_defs(tool_id).size() - 1, 0))


func tier_def(tool_id: String) -> Dictionary:
	var defs := tier_defs(tool_id)
	if defs.is_empty():
		return {}
	return defs[clampi(tier(tool_id), 0, defs.size() - 1)]


func max_tier(tool_id: String) -> int:
	return maxi(tier_defs(tool_id).size() - 1, 0)


func is_upgradable(tool_id: String) -> bool:
	return tier_defs(tool_id).size() > 1 and tier(tool_id) < max_tier(tool_id)


func max_durability(tool_id: String) -> int:
	var td := tier_def(tool_id)
	if not td.is_empty() and td.has("durability_max"):
		return int(td.get("durability_max", 0))
	var dur: Dictionary = get_definition(tool_id).get("durability", {})
	return int(dur.get("max", 0))


func durability(tool_id: String) -> int:
	_ensure_state(tool_id)
	return clampi(int(states[tool_id].get("durability_current", 0)), 0, max_durability(tool_id))


func is_broken(tool_id: String) -> bool:
	return max_durability(tool_id) > 0 and durability(tool_id) <= 0


func resource_max(tool_id: String, resource_id: String = WATER) -> int:
	for r in get_definition(tool_id).get("resources", []):
		if String(r.get("resource_id", "")) == resource_id:
			return int(r.get("max", 0))
	return 0


func resource_current(tool_id: String, resource_id: String = WATER) -> int:
	if resource_max(tool_id, resource_id) <= 0:
		return 0
	_ensure_state(tool_id)
	var res: Dictionary = states[tool_id].get("resources", {})
	return clampi(int(res.get(resource_id, 0)), 0, resource_max(tool_id, resource_id))


func has_resource(tool_id: String, resource_id: String = WATER) -> bool:
	return resource_max(tool_id, resource_id) > 0


func _resource_cost(tool_id: String, resource_id: String) -> int:
	for r in get_definition(tool_id).get("resources", []):
		if String(r.get("resource_id", "")) == resource_id:
			return int(r.get("cost_per_success", 0))
	return 0


# ---------------------------------------------------------------- 使用校验与结算
## 返回 {ok:bool, reason:reason_code, text:中文提示}
func can_use(tool_id: String) -> Dictionary:
	if not has_definition(tool_id):
		return {"ok": false, "reason": "INVALID_TOOL", "text": "当前工具不可用"}
	if not bool(get_definition(tool_id).get("enabled", true)):
		return {"ok": false, "reason": "TOOL_LOCKED", "text": "这件工具尚未解锁"}
	if is_broken(tool_id):
		return {"ok": false, "reason": "TOOL_BROKEN", "text": "%s已损坏，需要维修" % display_name(tool_id)}
	for r in get_definition(tool_id).get("resources", []):
		var rid := String(r.get("resource_id", ""))
		var need := int(r.get("cost_per_success", 0))
		if need > 0 and resource_current(tool_id, rid) < need:
			return {"ok": false, "reason": "INSUFFICIENT_RESOURCE", "text": "%s不够了" % _resource_text(rid)}
	return {"ok": true, "reason": "OK", "text": ""}


func _resource_text(resource_id: String) -> String:
	if resource_id == WATER:
		return "水壶里的水"
	return resource_id


## 只在业务动作确认成功后调用：扣耐久与资源。返回本次实际消耗。
func apply_success(tool_id: String) -> Dictionary:
	_ensure_state(tool_id)
	var dur_def: Dictionary = get_definition(tool_id).get("durability", {})
	var out := {"durability": 0, "resources": {}}
	# 衣服磨损记账 + 皮围裙"每 N 次省一次工具磨损"：每个成功动作只记一次
	var tool_wear_free := false
	if is_instance_valid(EquipmentManager):
		tool_wear_free = EquipmentManager.note_success()
	if String(dur_def.get("mode", "none")) == "per_successful_action":
		var cost := int(dur_def.get("cost", 1))
		if tool_wear_free:
			cost = 0
		var before := durability(tool_id)
		var after := clampi(before - cost, 0, max_durability(tool_id))
		states[tool_id]["durability_current"] = after
		out["durability"] = before - after
		tool_state_changed.emit(tool_id)
		if before > 0 and after == 0:
			tool_broken.emit(tool_id)
	for r in get_definition(tool_id).get("resources", []):
		var rid := String(r.get("resource_id", ""))
		var need := int(r.get("cost_per_success", 0))
		if need <= 0:
			continue
		var b := resource_current(tool_id, rid)
		var a := clampi(b - need, 0, resource_max(tool_id, rid))
		states[tool_id]["resources"][rid] = a
		out["resources"][rid] = b - a
		resource_changed.emit(tool_id, rid, a, resource_max(tool_id, rid))
	return out


func set_durability(tool_id: String, value: int) -> void:
	_ensure_state(tool_id)
	states[tool_id]["durability_current"] = clampi(value, 0, max_durability(tool_id))
	tool_state_changed.emit(tool_id)


func set_resource(tool_id: String, resource_id: String, value: int) -> void:
	if resource_max(tool_id, resource_id) <= 0:
		return
	_ensure_state(tool_id)
	states[tool_id]["resources"][resource_id] = clampi(value, 0, resource_max(tool_id, resource_id))
	resource_changed.emit(tool_id, resource_id, resource_current(tool_id, resource_id), resource_max(tool_id, resource_id))


## 水源交互：一次补满，不花金币、不修耐久
func refill(tool_id: String, resource_id: String = WATER) -> Dictionary:
	if not has_resource(tool_id, resource_id):
		return {"ok": false, "reason": "INVALID_SOURCE", "text": "这件工具不需要补水"}
	if resource_current(tool_id, resource_id) >= resource_max(tool_id, resource_id):
		return {"ok": false, "reason": "RESOURCE_ALREADY_FULL", "text": "水壶里的水已经满了"}
	set_resource(tool_id, resource_id, resource_max(tool_id, resource_id))
	return {"ok": true, "reason": "OK", "text": "水壶已装满 %d/%d" % [resource_max(tool_id, resource_id), resource_max(tool_id, resource_id)]}


## 维修报价：按缺失耐久计价，最低 40 金币；满耐久不报价（经济数值待平衡确认）
func repair_quote(tool_id: String) -> Dictionary:
	var mx := max_durability(tool_id)
	var cur := durability(tool_id)
	if mx <= 0:
		return {"ok": false, "reason": "INVALID_TOOL", "text": "这件工具不需要维修"}
	if cur >= mx:
		return {"ok": false, "reason": "ALREADY_IN_REPAIR_STATE", "text": "%s耐久已满" % display_name(tool_id)}
	var missing := mx - cur
	var cost := maxi(40, missing * 2)
	return {"ok": true, "reason": "OK", "cost": cost, "missing": missing, "current": cur, "max": mx}


## 维修事务：先校验报价与金币，再扣费并恢复满耐久；失败不扣钱
func repair(tool_id: String) -> Dictionary:
	var q := repair_quote(tool_id)
	if not bool(q.get("ok", false)):
		return q
	var cost := int(q.get("cost", 0))
	if not EconomyManager.can_afford(cost):
		return {"ok": false, "reason": "INSUFFICIENT_REPAIR_COST", "text": "资金不足，维修需要 %s" % EconomyManager.format_money(cost)}
	if not EconomyManager.spend(cost):
		return {"ok": false, "reason": "INSUFFICIENT_REPAIR_COST", "text": "资金不足，维修需要 %s" % EconomyManager.format_money(cost)}
	var mx := max_durability(tool_id)
	set_durability(tool_id, mx)
	tool_repaired.emit(tool_id, mx)
	return {"ok": true, "reason": "OK", "cost": cost, "durability": mx,
		"text": "%s修好了（耐久 %d/%d，花费 %s）" % [display_name(tool_id), mx, mx, EconomyManager.format_money(cost)]}


# ---------------------------------------------------------------- 档位升级
## 升级报价：返回 {ok, cost, materials:[{item,need,have}], current_tier, next_tier, desc, ...}
## 所有拦截点都在这里给中文原因，UI 直接显示，不做二次判断。
func upgrade_quote(tool_id: String) -> Dictionary:
	if not has_definition(tool_id):
		return {"ok": false, "reason": "INVALID_TOOL", "text": "没有这件工具"}
	if not is_upgradable(tool_id):
		return {"ok": false, "reason": "NO_MORE_TIER", "text": "%s已经是最好的了" % display_name(tool_id)}
	var next_idx := tier(tool_id) + 1
	var next_def: Dictionary = tier_defs(tool_id)[next_idx]
	var up: Dictionary = next_def.get("upgrade", {})
	if up.is_empty():
		return {"ok": false, "reason": "NO_UPGRADE_RECIPE", "text": "%s暂时升不了" % display_name(tool_id)}
	var need_building := String(up.get("requires_building", ""))
	if need_building != "" and not BuildingManager.is_placed(need_building):
		return {"ok": false, "reason": "NEED_WORKSHOP", "text": "得先盖好工坊"}
	var need_level := int(up.get("requires_level", 0))
	if WorkshopManager != null and WorkshopManager.level < need_level:
		return {"ok": false, "reason": "NEED_WORKSHOP_LEVEL",
			"text": "得先把工坊升到 %s" % WorkshopManager.level_name(need_level)}
	var mats: Array = []
	var short := ""
	for m in up.get("materials", []):
		var item := String((m as Dictionary).get("item", ""))
		var need := int((m as Dictionary).get("need", 0))
		var have := InventoryManager.count_in("bag", item) + InventoryManager.count_in("warehouse", item)
		mats.append({"item": item, "need": need, "have": have, "ok": have >= need})
		if have < need and short == "":
			short = "%s %d/%d" % [InventoryManager.item_name(item), have, need]
	if short != "":
		return {"ok": false, "reason": "INSUFFICIENT_MATERIALS",
			"text": "材料不够：%s" % short,
			"cost": int(up.get("money", 0)), "materials": mats}
	var cost := int(up.get("money", 0))
	if not EconomyManager.can_afford(cost):
		return {"ok": false, "reason": "INSUFFICIENT_MONEY",
			"text": "资金不足：需要 %s" % EconomyManager.format_money(cost),
			"cost": cost, "materials": mats}
	return {"ok": true, "reason": "OK", "cost": cost, "materials": mats,
		"current_tier": tier(tool_id), "next_tier": next_idx,
		"next_name": String(next_def.get("name", "")),
		"next_durability": int(next_def.get("durability_max", max_durability(tool_id))),
		"desc": String(up.get("desc", "")), "text": "可以升级"}


## 升级事务：先报价、再扣料扣钱、最后换档；任何一步失败都不改状态。
func upgrade(tool_id: String) -> Dictionary:
	var q := upgrade_quote(tool_id)
	if not bool(q.get("ok", false)):
		return q
	var cost := int(q.get("cost", 0))
	for m in q.get("materials", []):
		var item := String((m as Dictionary).get("item", ""))
		var need := int((m as Dictionary).get("need", 0))
		var left := need
		var from_bag := mini(left, InventoryManager.count_in("bag", item))
		if from_bag > 0:
			left -= InventoryManager.remove_from("bag", item, from_bag)
		if left > 0:
			InventoryManager.remove_from("warehouse", item, mini(left, InventoryManager.count_in("warehouse", item)))
	if cost > 0 and not EconomyManager.spend(cost):
		return {"ok": false, "reason": "INSUFFICIENT_MONEY", "text": "资金不足"}
	var old_max := max_durability(tool_id)
	var old_cur := durability(tool_id)
	_ensure_state(tool_id)
	states[tool_id]["tier"] = int(q.get("next_tier", tier(tool_id) + 1))
	var new_max := max_durability(tool_id)
	# 耐久按比例继承，至少保留 1 点，避免升级后直接变废铁
	var carried := 1 if old_max > 0 else 0
	if old_max > 0:
		carried = clampi(int(round(float(old_cur) / float(old_max) * float(new_max))), 1, new_max)
	states[tool_id]["durability_current"] = carried
	tool_state_changed.emit(tool_id)
	tool_upgraded.emit(tool_id, tier(tool_id))
	var nm := display_name(tool_id)
	return {"ok": true, "reason": "OK", "cost": cost, "tier": tier(tool_id),
		"durability": carried, "max": new_max,
		"text": "%s 换好了（耐久 %d/%d，花费 %s）" % [nm, carried, new_max, EconomyManager.format_money(cost)]}


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	var out := {"schema_version": SCHEMA_VERSION, "states": {}}
	for tid in order:
		_ensure_state(String(tid))
		var s: Dictionary = states[String(tid)]
		out["states"][String(tid)] = {
			"durability_current": durability(String(tid)),
			"resources": (s.get("resources", {}) as Dictionary).duplicate(true),
			"tier": tier(String(tid)),
		}
	return out


## 容错反序列化：越界裁剪、未知 ID 忽略并记录、缺失工具按满耐久初始化（迁移幂等）
func deserialize(data: Dictionary) -> void:
	var incoming: Dictionary = data.get("states", {})
	for tid in order:
		var key := String(tid)
		if not incoming.has(key):
			states[key] = _fresh_state(key)
			continue
		var raw: Dictionary = incoming[key]
		states[key] = _fresh_state(key)
		states[key]["tier"] = clampi(int(raw.get("tier", 0)), 0, max_tier(key))
		states[key]["durability_current"] = clampi(int(raw.get("durability_current", durability(key))), 0, max_durability(key))
		var res: Dictionary = raw.get("resources", {})
		for r in get_definition(key).get("resources", []):
			var rid := String(r.get("resource_id", ""))
			if res.has(rid):
				states[key]["resources"][rid] = clampi(int(res[rid]), 0, int(r.get("max", 0)))
	for unknown in incoming.keys():
		if not definitions.has(String(unknown)):
			push_warning("[ToolStateService] 存档里有未知工具 %s，已忽略（不映射到其他工具）" % String(unknown))
	_emit_all()


func _emit_all() -> void:
	for tid in states.keys():
		tool_state_changed.emit(String(tid))
		for r in get_definition(String(tid)).get("resources", []):
			var rid := String(r.get("resource_id", ""))
			resource_changed.emit(String(tid), rid, resource_current(String(tid), rid), resource_max(String(tid), rid))
