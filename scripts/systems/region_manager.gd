extends Node
## RegionManager —— P5 农场外探索与区域解锁。
##
## 规则：
## - 农场是默认区域，永远已发现；
## - 林地走进即发现；河岸要在发现林地后才解锁；山坡要在发现河岸后才解锁；
## - 区域不切场景，都在同一张地图的边缘，走进去就算探索过；采集点由 ForageManager 提供。

signal region_discovered(region_id: String)

const DATA_PATH := "res://data/regions.json"

var defs: Dictionary = {}
var order: Array = []
var discovered: Dictionary = {"farm": true}
var _loaded := false
var _notice_day: Dictionary = {}


func _ready() -> void:
	ensure_loaded()


func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("regions.json 无法解析")
		return
	for raw in (parsed as Dictionary).get("regions", []):
		var r: Dictionary = raw
		var id := String(r.get("id", ""))
		if id == "":
			continue
		r["rect"] = Rect2i(int(r["rect"][0]), int(r["rect"][1]), int(r["rect"][2]), int(r["rect"][3]))
		defs[id] = r
		order.append(id)


func get_region(region_id: String) -> Dictionary:
	ensure_loaded()
	return defs.get(region_id, {})


func is_discovered(region_id: String) -> bool:
	return bool(discovered.get(region_id, false))


func region_at(cell: Vector2i) -> String:
	ensure_loaded()
	# 特色区域优先，农场只做兜底，避免农场矩形把河岸/林地吞掉
	for id in order:
		if String(id) == "farm":
			continue
		var r: Dictionary = defs[id]
		if (r["rect"] as Rect2i).has_point(cell):
			return String(id)
	return "farm"


## 玩家跨格时调用：踏进未发现区域时检查前置，满足就解锁并提示
func note_position(pos: Vector2) -> Dictionary:
	ensure_loaded()
	if GameManager != null and GameManager.is_inside():
		return {}
	var cell := WorldManager.world_to_cell(pos)
	if not WorldManager.is_inside_map(cell):
		return {}
	var rid := region_at(cell)
	if rid == "" or is_discovered(rid):
		return {}
	var r := get_region(rid)
	for req in r.get("requires", []):
		if not is_discovered(String(req)):
			var key := "%s:%d" % [rid, TimeManager.day_index]
			if not _notice_day.has(key):
				_notice_day[key] = true
				var req_name := String(get_region(String(req)).get("name", req))
				GameManager.notify("前面是%s，得先探索%s" % [String(r.get("name", rid)), req_name])
			return {"ok": false, "region": rid, "reason": "locked"}
	return unlock(rid, "walk")


func unlock(region_id: String, source: String = "walk") -> Dictionary:
	var r := get_region(region_id)
	if r.is_empty():
		return {"ok": false, "reason": "unknown_region"}
	if is_discovered(region_id):
		return {"ok": true, "region": region_id, "already": true}
	discovered[region_id] = true
	JournalManager.log_event("explore", "region_discovered", {"region": String(r.get("name", region_id))}, "", true,
		"explore:%s" % region_id)
	region_discovered.emit(region_id)
	GameManager.notify("发现新区域：%s —— %s" % [String(r.get("name", region_id)), String(r.get("desc", ""))])
	AudioManager.play_ui("ui.open")
	return {"ok": true, "region": region_id, "first": true, "source": source}


func discovered_regions() -> Array:
	var out: Array = []
	for id in order:
		if is_discovered(String(id)):
			out.append(String(id))
	return out


func region_report() -> Array:
	var out: Array = []
	for id in order:
		var r: Dictionary = get_region(String(id))
		var reqs: Array = []
		for req in r.get("requires", []):
			reqs.append({"id": String(req), "name": String(get_region(String(req)).get("name", req)),
				"done": is_discovered(String(req))})
		out.append({
			"id": String(id), "name": String(r.get("name", id)), "desc": String(r.get("desc", "")),
			"kind": String(r.get("kind", "")), "discovered": is_discovered(String(id)),
			"requires": reqs, "forage": String(r.get("forage", "")),
		})
	return out


func reset_new_game() -> void:
	discovered = {"farm": true}


func serialize() -> Dictionary:
	return {"version": 1, "discovered": discovered.duplicate()}


func deserialize(d: Dictionary) -> void:
	discovered = {"farm": true}
	var arr: Dictionary = d.get("discovered", {})
	for k in arr.keys():
		if bool(arr[k]) and defs.has(String(k)):
			discovered[String(k)] = true
