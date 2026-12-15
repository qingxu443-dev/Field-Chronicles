extends Node
## MapRegistry —— 室外地图注册表（Alderbrook 05 §2 MapDefinition）
##
## 只做「静态配置的权威来源」：地图身份、尺寸、入口坐标、出口链接。
## 不持有任何运行时节点，不修改游戏状态；场景构建由 MapRouter + Main 负责。
##
## 注册表是唯一可信来源：地图 id 唯一、出口目标必须指向已注册地图的已声明入口，
## 否则 validate() 会给出问题清单，测试直接失败，而不是运行时静默传送失败。

const PATH := "res://data/maps.json"

const CODE_MAP_NOT_FOUND := "MAP_NOT_FOUND"
const CODE_MAP_LOCKED := "MAP_LOCKED"
const CODE_ENTRY_NOT_FOUND := "ENTRY_NOT_FOUND"

var defs: Dictionary = {}
var load_error: String = ""
var _loaded := false


func _ready() -> void:
	ensure_loaded()


func ensure_loaded() -> void:
	if _loaded:
		return
	load_defs()


func load_defs() -> bool:
	defs.clear()
	load_error = ""
	var f := FileAccess.open(PATH, FileAccess.READ)
	if f == null:
		load_error = "缺少 %s" % PATH
		_loaded = false
		return false
	var text := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		load_error = "maps.json 不是合法对象"
		_loaded = false
		return false
	var raw: Dictionary = (parsed as Dictionary).get("maps", {})
	for key in raw.keys():
		var mk := String(key)
		var d: Dictionary = (raw[key] as Dictionary).duplicate(true)
		d["map_id"] = mk
		defs[mk] = d
	_loaded = true
	return true


func map_ids() -> Array:
	ensure_loaded()
	return defs.keys()


func has_map(map_id: String) -> bool:
	ensure_loaded()
	return defs.has(map_id)


func def_of(map_id: String) -> Dictionary:
	ensure_loaded()
	return defs.get(map_id, {})


func display_name(map_id: String) -> String:
	var d := def_of(map_id)
	return String(d.get("name", map_id))


func builder_of(map_id: String) -> String:
	return String(def_of(map_id).get("builder", ""))


func is_enabled(map_id: String) -> bool:
	var d := def_of(map_id)
	if d.is_empty():
		return false
	return bool(d.get("enabled", true))


func size_of(map_id: String) -> Vector2i:
	var d := def_of(map_id)
	return Vector2i(int(d.get("width", 0)), int(d.get("height", 0)))


func ambient_of(map_id: String) -> String:
	return String(def_of(map_id).get("ambient", "farm"))


## 入口坐标：找不到返回 (-1,-1)，调用方必须自己判断
func entry_cell(map_id: String, entry_id: String) -> Vector2i:
	var d := def_of(map_id)
	var entries: Dictionary = d.get("entries", {})
	if entries.has(entry_id):
		var a: Array = entries[entry_id]
		if a.size() >= 2:
			return Vector2i(int(a[0]), int(a[1]))
	# 缺省入口兜底：只在没指定 entry 时使用，显式写错的 entry 不静默替换
	return Vector2i(-1, -1)


func has_entry(map_id: String, entry_id: String) -> bool:
	var d := def_of(map_id)
	var entries: Dictionary = d.get("entries", {})
	return entries.has(entry_id)


func default_entry(map_id: String) -> String:
	var d := def_of(map_id)
	var e := String(d.get("default_entry", ""))
	if e != "" and has_entry(map_id, e):
		return e
	# 没有显式缺省时取第一个入口，保证「新游戏/旧档」总有落点
	var entries: Dictionary = d.get("entries", {})
	if not entries.is_empty():
		return String(entries.keys()[0])
	return ""


func exits_of(map_id: String) -> Dictionary:
	return def_of(map_id).get("exits", {})


## 某格是否踩在出口触发区上；返回出口定义（空字典表示没有）
func exit_at(map_id: String, cell: Vector2i) -> Dictionary:
	var exits := exits_of(map_id)
	for key in exits.keys():
		var ex: Dictionary = (exits[key] as Dictionary).duplicate(true)
		ex["exit_id"] = String(key)
		ex["from_map"] = map_id
		var cells: Array = ex.get("cells", [])
		for c in cells:
			var arr: Array = c
			if arr.size() >= 2 and int(arr[0]) == cell.x and int(arr[1]) == cell.y:
				return ex
	return {}


## 出口链路校验：目标地图存在、已开放、目标入口存在
## 返回 {ok, code, message}；测试与运行时共用同一份判定，避免两套规则
func check_link(map_id: String, exit_id: String) -> Dictionary:
	var exits := exits_of(map_id)
	if not exits.has(exit_id):
		return {"ok": false, "code": CODE_ENTRY_NOT_FOUND, "message": "地图 %s 没有出口 %s" % [map_id, exit_id]}
	var ex: Dictionary = exits[exit_id]
	var target := String(ex.get("to_map", ""))
	var entry := String(ex.get("to_entry", ""))
	if target == "" or not has_map(target):
		return {"ok": false, "code": CODE_MAP_NOT_FOUND, "message": "出口 %s 指向未注册地图 %s" % [exit_id, target]}
	if not is_enabled(target):
		return {"ok": false, "code": CODE_MAP_LOCKED, "message": "地图 %s 尚未开放" % target}
	if not has_entry(target, entry):
		return {"ok": false, "code": CODE_ENTRY_NOT_FOUND, "message": "地图 %s 没有入口 %s" % [target, entry]}
	return {"ok": true, "code": "OK", "message": "", "to_map": target, "to_entry": entry}


## 备用落点候选序列（纯数据，主循环与测试共用同一份顺序）：
## 入口格 → 四邻 → 同图默认入口 → 入口周围 3×3
func fallback_cells(map_id: String, entry_cell: Vector2i, entry_id: String = "") -> Array:
	var out: Array = []
	if entry_cell.x >= 0:
		out.append(entry_cell)
		for d in [Vector2i(0, 1), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, -1)]:
			out.append(entry_cell + d)
	var def_entry := default_entry(map_id)
	if def_entry != "" and def_entry != entry_id:
		var dc := entry_cell(map_id, def_entry)
		if dc.x >= 0:
			out.append(dc)
	if entry_cell.x >= 0:
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var c := entry_cell + Vector2i(dx, dy)
				if not out.has(c):
					out.append(c)
	return out


## 全表自检：重复 id（JSON 层不会重复）、尺寸非法、出口悬空、入口落在边界外
func validate() -> Array:
	ensure_loaded()
	var problems: Array = []
	if defs.is_empty():
		problems.append("注册表为空：%s 未加载（%s）" % [PATH, load_error])
		return problems
	for map_id in defs.keys():
		var d: Dictionary = defs[map_id]
		var w := int(d.get("width", 0))
		var h := int(d.get("height", 0))
		if w <= 0 or h <= 0:
			problems.append("%s 尺寸非法 %dx%d" % [map_id, w, h])
		if String(d.get("builder", "")) == "":
			problems.append("%s 缺少 builder" % map_id)
		var entries: Dictionary = d.get("entries", {})
		if entries.is_empty():
			problems.append("%s 没有任何入口" % map_id)
		for eid in entries.keys():
			var a: Array = entries[eid]
			if a.size() < 2:
				problems.append("%s 入口 %s 坐标不完整" % [map_id, eid])
				continue
			var c := Vector2i(int(a[0]), int(a[1]))
			if c.x < 0 or c.y < 0 or c.x >= w or c.y >= h:
				problems.append("%s 入口 %s 越界 (%d,%d)" % [map_id, eid, c.x, c.y])
		var exits: Dictionary = d.get("exits", {})
		for xid in exits.keys():
			var r := check_link(String(map_id), String(xid))
			if not bool(r.get("ok", false)):
				problems.append(String(r.get("message", "出口校验失败")))
			var cells: Array = (exits[xid] as Dictionary).get("cells", [])
			if cells.is_empty():
				problems.append("%s 出口 %s 没有触发格" % [map_id, xid])
			for cc in cells:
				var arr2: Array = cc
				if arr2.size() < 2:
					problems.append("%s 出口 %s 触发格格式错误" % [map_id, xid])
					continue
				var c2 := Vector2i(int(arr2[0]), int(arr2[1]))
				if c2.x < 0 or c2.y < 0 or c2.x >= w or c2.y >= h:
					problems.append("%s 出口 %s 触发格越界 (%d,%d)" % [map_id, xid, c2.x, c2.y])
	return problems