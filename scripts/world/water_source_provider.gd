class_name WaterSourceProvider
extends RefCounted
## 水源点（规格 I-5）：source_id 由 data/water_sources.json 显式声明，
## 不靠贴图颜色或节点名字推断。首期一次交互补满，不花金币、不耗游戏时间、不修耐久。

const PATH := "res://data/water_sources.json"

static var _sources: Array = []
static var _loaded := false


static func sources() -> Array:
	if _loaded:
		return _sources
	_loaded = true
	_sources = []
	var f := FileAccess.open(PATH, FileAccess.READ)
	if f == null:
		push_warning("[WaterSourceProvider] 缺少水源数据 %s" % PATH)
		return _sources
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		return _sources
	for raw in data.get("sources", []):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var s: Dictionary = raw
		if String(s.get("source_id", "")) == "":
			push_warning("[WaterSourceProvider] 水源缺少 source_id，已跳过")
			continue
		_sources.append(s)
	return _sources


static func get_source(source_id: String) -> Dictionary:
	for s in sources():
		if String(s.get("source_id", "")) == source_id:
			return s
	return {}


static func is_source_cell(cell: Vector2i) -> bool:
	for s in sources():
		var c: Array = s.get("cell", [])
		if c.size() == 2 and int(c[0]) == cell.x and int(c[1]) == cell.y:
			return true
	return false


## 玩家附近的可用水源（按格子中心算距离，范围来自数据 interaction_range）
static func nearest_source(world_pos: Vector2) -> Dictionary:
	var best := {}
	var best_d := INF
	for s in sources():
		if not bool(s.get("enabled", true)):
			continue
		var c: Array = s.get("cell", [])
		if c.size() != 2:
			continue
		var center := WorldManager.cell_to_world(Vector2i(int(c[0]), int(c[1])))
		var d := center.distance_to(world_pos)
		var limit := float(s.get("interaction_range", 1)) * 32.0 + 8.0
		if d <= limit and d < best_d:
			best = s
			best_d = d
	return best


static func can_refill(tool_id: String, source: Dictionary) -> Dictionary:
	if source.is_empty():
		return {"ok": false, "reason": "INVALID_SOURCE", "text": "这里没有可取水的地方"}
	var ok_res: Array = source.get("accepted_resource_ids", [])
	if not ok_res.has(ToolStateService.WATER):
		return {"ok": false, "reason": "INVALID_SOURCE", "text": "这里的水不能装进水壶"}
	if not ToolStateService.has_resource(tool_id, ToolStateService.WATER):
		return {"ok": false, "reason": "INVALID_TOOL", "text": "当前工具不能装水"}
	if ToolStateService.resource_current(tool_id, ToolStateService.WATER) >= ToolStateService.resource_max(tool_id, ToolStateService.WATER):
		return {"ok": false, "reason": "RESOURCE_ALREADY_FULL", "text": "水壶里的水已经满了"}
	return {"ok": true, "reason": "OK", "text": "给水壶装满水"}


## 补水统一走 ToolStateService，水源只提供 source_id
static func refill(tool_id: String, source: Dictionary) -> Dictionary:
	var can := can_refill(tool_id, source)
	if not bool(can.get("ok", false)):
		return can
	return ToolStateService.refill(tool_id, ToolStateService.WATER)
