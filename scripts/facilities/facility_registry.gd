extends Node
## FacilityRegistry —— 设施定义注册表
## 只描述静态规则：占地、旋转、端口、能力、放置条件、调度/存档策略。
## 动态状态（位置、朝向、开关、储量）属于 FacilityInstance 或专业模块。

const BUILDINGS_PATH := "res://data/buildings.json"
const ROTATION_POLICIES := ["none", "free", "mirror_forbidden"]
const DIRECTIONS := ["input", "output", "bidirectional"]

var definitions: Dictionary = {}
var _loaded: bool = false


func _ready() -> void:
	ensure_loaded()


func ensure_loaded(path: String = BUILDINGS_PATH) -> void:
	if _loaded:
		return
	load_from(path)


func load_from(path: String = BUILDINGS_PATH) -> bool:
	definitions.clear()
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("无法读取设施定义：%s" % path)
		return false
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_ARRAY:
		push_error("设施定义必须是数组：%s" % path)
		return false
	for raw in data:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var res := register_definition(raw, true)
		if not bool(res.get("ok", false)):
			push_warning("设施定义被跳过：%s" % String(res.get("message", "")))
	_loaded = true
	return true


func has(id: String) -> bool:
	return definitions.has(id)


func definition(id: String) -> Dictionary:
	return definitions.get(id, {})


func ids() -> Array:
	return definitions.keys()


func ids_in_category(category: String) -> Array:
	var out: Array = []
	for id in definitions.keys():
		if String((definitions[id] as Dictionary).get("category", "")) == category:
			out.append(String(id))
	return out


func footprint(id: String) -> Vector2i:
	var d := definition(id)
	var fp: Array = d.get("footprint", [1, 1])
	return Vector2i(maxi(int(fp[0]), 1), maxi(int(fp[1]), 1))


func can_rotate(id: String) -> bool:
	return String(definition(id).get("rotation_policy", "free")) != "none"


func max_instances(id: String) -> int:
	return maxi(int(definition(id).get("max_instances", 0)), 0)


## 运行时注册（测试、模组、后续数据包）。默认不允许覆盖同名定义。
func register_definition(raw: Dictionary, replace: bool = false) -> Dictionary:
	var normalized := _normalize(raw)
	var id := String(normalized.get("id", ""))
	if id == "":
		return {"ok": false, "message": "设施定义缺少 id"}
	if definitions.has(id) and not replace:
		return {"ok": false, "message": "设施定义重复：%s" % id}
	var errors: Array = normalized.get("_errors", [])
	if not errors.is_empty():
		return {"ok": false, "message": "；".join(errors)}
	normalized.erase("_errors")
	definitions[id] = normalized
	return {"ok": true, "message": "已注册设施定义：%s" % id, "definition": normalized}


func remove_definition(id: String) -> bool:
	if not definitions.has(id):
		return false
	definitions.erase(id)
	return true


func _normalize(raw: Dictionary) -> Dictionary:
	var out := raw.duplicate(true)
	var errors: Array = []
	var id := String(out.get("id", "")).strip_edges()
	out["id"] = id
	if id == "":
		errors.append("id 不能为空")
	out["facility_definition_id"] = String(out.get("facility_definition_id", id))
	out["schema_version"] = maxi(int(out.get("schema_version", 1)), 1)
	out["definition_version"] = maxi(int(out.get("definition_version", out.get("schema_version", 1))), 1)
	out["name"] = String(out.get("name", id))
	out["category"] = String(out.get("category", "building"))
	out["tags"] = (out.get("tags", []) as Array).duplicate() if out.get("tags", []) is Array else []

	var fp_raw: Variant = out.get("footprint", out.get("size", [1, 1]))
	var fp := Vector2i(1, 1)
	if fp_raw is Array and (fp_raw as Array).size() >= 2:
		fp = Vector2i(int(fp_raw[0]), int(fp_raw[1]))
	elif fp_raw is Vector2i:
		fp = fp_raw
	if fp.x <= 0 or fp.y <= 0:
		errors.append("footprint 必须为正整数")
		fp = Vector2i(1, 1)
	out["footprint"] = [fp.x, fp.y]
	out["size"] = [fp.x, fp.y]

	var policy := String(out.get("rotation_policy", "free"))
	if not ROTATION_POLICIES.has(policy):
		errors.append("不支持 rotation_policy：%s" % policy)
		policy = "none"
	out["rotation_policy"] = policy
	out["max_instances"] = maxi(int(out.get("max_instances", 0)), 0)
	out["item_id"] = String(out.get("item_id", ""))
	out["recipe_ref"] = String(out.get("recipe_ref", ""))
	out["save_policy"] = String(out.get("save_policy", "instance"))
	out["performance_class"] = String(out.get("performance_class", "event"))

	var caps: Array = []
	if out.get("capabilities", []) is Array:
		for c in out.get("capabilities", []):
			caps.append(String(c))
	if policy != "none" and not caps.has("can_rotate"):
		caps.append("can_rotate")
	out["capabilities"] = caps

	out["ports"] = _normalize_ports(out.get("ports", []), fp, errors)
	out["placement_rules"] = out.get("placement_rules", {}) if out.get("placement_rules", {}) is Dictionary else {}
	out["simulation_profile"] = out.get("simulation_profile", {}) if out.get("simulation_profile", {}) is Dictionary else {}
	if (out["simulation_profile"] as Dictionary).is_empty():
		out["simulation_profile"] = {
			"module": "none", "update": "event", "priority": 3,
			"sleepable": true, "batch": true,
		}
	out["_errors"] = errors
	return out


func _normalize_ports(raw_ports: Variant, fp: Vector2i, errors: Array) -> Array:
	var out: Array = []
	if not (raw_ports is Array):
		errors.append("ports 必须是数组")
		return out
	var seen: Dictionary = {}
	for raw in raw_ports:
		if typeof(raw) != TYPE_DICTIONARY:
			errors.append("端口必须是对象")
			continue
		var p: Dictionary = (raw as Dictionary).duplicate(true)
		var pid := String(p.get("port_id", "")).strip_edges()
		if pid == "":
			errors.append("端口缺少 port_id")
			continue
		if seen.has(pid):
			errors.append("端口重复：%s" % pid)
			continue
		seen[pid] = true
		p["port_id"] = pid
		p["resource_type"] = String(p.get("resource_type", "generic"))
		var direction := String(p.get("direction", "bidirectional"))
		if not DIRECTIONS.has(direction):
			errors.append("端口方向非法：%s" % direction)
			direction = "bidirectional"
		p["direction"] = direction
		var anchor_raw: Variant = p.get("local_anchor", [0, 0])
		var anchor := Vector2i(0, 0)
		if anchor_raw is Array and (anchor_raw as Array).size() >= 2:
			anchor = Vector2i(int(anchor_raw[0]), int(anchor_raw[1]))
		elif anchor_raw is Vector2i:
			anchor = anchor_raw
		if anchor.x < 0 or anchor.y < 0 or anchor.x >= fp.x or anchor.y >= fp.y:
			errors.append("端口 %s 的 local_anchor 超出占地" % pid)
			anchor = Vector2i.ZERO
		p["local_anchor"] = [anchor.x, anchor.y]
		p["facing"] = int(p.get("facing", 0)) % 4
		p["capacity"] = float(p.get("capacity", 0.0))
		p["rate_limit"] = float(p.get("rate_limit", 0.0))
		p["connection_range"] = maxi(int(p.get("connection_range", 1)), 1)
		p["compatibility_tags"] = (p.get("compatibility_tags", []) as Array).duplicate() \
			if p.get("compatibility_tags", []) is Array else []
		p["enabled_by_default"] = bool(p.get("enabled_by_default", true))
		out.append(p)
	return out
