extends Node
## BuildingManager —— 数据驱动的建筑放置、碰撞与交互点
##
## 放置策略：
## - 只有 default_enabled 不为 false 的建筑会在开局按 default_cell 摆上地图；
## - 工坊/储藏室/工作间这类「施工产物」默认不在图上，等施工订单完工后由
##   place_building() 落位，落位前用 can_place_building() 做占用校验。

signal buildings_changed

const BUILDINGS_PATH := "res://data/buildings.json"
const BUILDING_SCENE := preload("res://scripts/world/building.gd")

## 与 FarmWorld 保持一致的私用判定（这里独立算一份，测试与无场景环境也能校验）
const FARM_MARGIN := 1
const SPAWN_CLEAR := 3.0

var defs: Dictionary = {}
var placements: Array = []      # [{id: String, cell: [x, y]}]
var nodes: Array = []
var container: Node2D = null


func _ready() -> void:
	_load_defs()


func _load_defs() -> void:
	var f := FileAccess.open(BUILDINGS_PATH, FileAccess.READ)
	if f == null:
		push_error("无法读取 buildings.json")
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_ARRAY:
		return
	for d in data:
		defs[String(d["id"])] = d


func spawn_all(parent: Node2D) -> void:
	container = parent
	if placements.is_empty():
		_default_placements()
	_rebuild()


func _default_placements() -> void:
	placements.clear()
	for id in defs.keys():
		var def: Dictionary = defs[id]
		if not bool(def.get("default_enabled", true)):
			continue
		var c: Array = def.get("default_cell", [0, 0])
		placements.append({"id": id, "cell": [int(c[0]), int(c[1])]})


func _rebuild() -> void:
	for n in nodes:
		if is_instance_valid(n):
			n.queue_free()
	nodes.clear()
	if container == null:
		return
	for p in placements:
		_spawn(String(p["id"]), Vector2i(int(p["cell"][0]), int(p["cell"][1])))
	buildings_changed.emit()


func _spawn(id: String, cell: Vector2i) -> void:
	if not defs.has(id):
		return
	var node: StaticBody2D = BUILDING_SCENE.new()
	node.name = "Building_%s" % id
	node.setup(defs[id], cell)
	container.add_child(node)
	nodes.append(node)


func get_nearest_interactable(pos: Vector2, max_dist: float = 64.0) -> Dictionary:
	var best: Dictionary = {}
	var best_d := max_dist
	for n in nodes:
		if not is_instance_valid(n):
			continue
		var d: float = n.distance_to_point(pos)
		if d < best_d:
			best_d = d
			best = {"id": n.building_id, "interact": n.interact, "prompt": n.prompt, "node": n}
	return best


# ---------------------------------------------------------------- 放置查询
func has_def(id: String) -> bool:
	return defs.has(id)


func is_placed(id: String) -> bool:
	for p in placements:
		if String(p["id"]) == id:
			return true
	return false


func placed_cell(id: String) -> Vector2i:
	for p in placements:
		if String(p["id"]) == id:
			return Vector2i(int(p["cell"][0]), int(p["cell"][1]))
	return Vector2i(-1, -1)


func size_of(id: String) -> Vector2i:
	var s: Array = (defs.get(id, {}) as Dictionary).get("size", [1, 1])
	return Vector2i(int(s[0]), int(s[1]))


func footprint_at(id: String, cell: Vector2i) -> Rect2i:
	return Rect2i(cell, size_of(id))


## 未放置的建筑返回空矩形，避免原点矩形误伤其他系统
func footprint_of(id: String) -> Rect2i:
	if not is_placed(id):
		return Rect2i()
	return footprint_at(id, placed_cell(id))


func all_footprints() -> Array:
	var out: Array = []
	for p in placements:
		var id := String(p["id"])
		out.append(footprint_at(id, Vector2i(int(p["cell"][0]), int(p["cell"][1]))))
	return out


func placed_ids() -> Array:
	var out: Array = []
	for p in placements:
		out.append(String(p["id"]))
	return out


# ---------------------------------------------------------------- 放置校验
## 返回 {ok, reason, cells}：cells 是被占住的格子（调试/画提示用）
func can_place_building(id: String, cell: Vector2i) -> Dictionary:
	if not defs.has(id):
		return {"ok": false, "reason": "没有这种建筑：%s" % id}
	var fp := footprint_at(id, cell)
	# 地图边界
	if fp.position.x < 0 or fp.position.y < 0 \
			or fp.end.x > WorldManager.MAP_W or fp.end.y > WorldManager.MAP_H:
		return {"ok": false, "reason": "超出地图范围"}
	# 耕地（外扩一格，留出田埂）
	var farm := Rect2i(WorldManager.FARM_RECT.position - Vector2i(FARM_MARGIN, FARM_MARGIN),
		WorldManager.FARM_RECT.size + Vector2i(FARM_MARGIN * 2, FARM_MARGIN * 2))
	if fp.intersects(farm):
		return {"ok": false, "reason": "不能占耕地"}
	# 出生点周围
	var spawn := Vector2(WorldManager.SPAWN_CELL)
	var near := Vector2(clampf(spawn.x, fp.position.x, fp.end.x - 1), clampf(spawn.y, fp.position.y, fp.end.y - 1))
	if near.distance_to(spawn) < SPAWN_CLEAR:
		return {"ok": false, "reason": "离出生点太近"}
	# 地形
	for x in range(fp.position.x, fp.end.x):
		for y in range(fp.position.y, fp.end.y):
			var c := Vector2i(x, y)
			if _is_water(c):
				return {"ok": false, "reason": "这里有水面"}
			if _is_bank(c):
				return {"ok": false, "reason": "河岸太软，打不了地基"}
			if _is_path(c):
				return {"ok": false, "reason": "不能压在道路上"}
			if _is_forest(c):
				return {"ok": false, "reason": "林子太密，先清一片地"}
	# 已有建筑（留一格间距）
	for p in placements:
		if String(p["id"]) == id:
			continue
		var other := footprint_at(String(p["id"]), Vector2i(int(p["cell"][0]), int(p["cell"][1])))
		if fp.grow(1).intersects(other):
			return {"ok": false, "reason": "和%s挨得太近" % String((defs.get(String(p["id"]), {}) as Dictionary).get("name", p["id"]))}
	# 树木/石头等世界物件（留一格缓冲）
	for o in _world_objects():
		var oc := Vector2i(int((o as Dictionary).get("cell", Vector2i.ZERO).x), int((o as Dictionary).get("cell", Vector2i.ZERO).y))
		if fp.grow(1).has_point(oc):
			return {"ok": false, "reason": "得先清掉这里的树石"}
	return {"ok": true, "reason": "", "cells": _cells_of(fp)}


## 落位：成功返回 ok，失败不改任何状态
func place_building(id: String, cell: Vector2i) -> Dictionary:
	if is_placed(id):
		return {"ok": false, "message": "%s已经建好了" % String((defs[id] as Dictionary).get("name", id))}
	var chk := can_place_building(id, cell)
	if not bool(chk.get("ok", false)):
		return {"ok": false, "message": String(chk.get("reason", "放不下"))}
	placements.append({"id": id, "cell": [cell.x, cell.y]})
	if container != null:
		_spawn(id, cell)
	buildings_changed.emit()
	return {"ok": true, "message": "已放置%s" % String((defs[id] as Dictionary).get("name", id))}


## 供测试/迁移使用：直接落位不做校验
func force_place(id: String, cell: Vector2i) -> void:
	if is_placed(id):
		return
	placements.append({"id": id, "cell": [cell.x, cell.y]})
	if container != null:
		_spawn(id, cell)
	buildings_changed.emit()


func remove_building(id: String) -> bool:
	for i in placements.size():
		if String(placements[i]["id"]) == id:
			placements.remove_at(i)
			_rebuild()
			return true
	return false


# ---------------------------------------------------------------- 地形判定（与 FarmWorld 同公式）
func _river_center(y: int) -> int:
	return 46 + int(round(2.6 * sin(float(y) * 0.21)))


func _is_water(c: Vector2i) -> bool:
	var cx := _river_center(c.y)
	return c.x >= cx and c.x <= cx + 3


func _is_bank(c: Vector2i) -> bool:
	if _is_water(c):
		return false
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if _is_water(Vector2i(c.x + dx, c.y + dy)):
				return true
	return false


func _is_path(c: Vector2i) -> bool:
	var vertical := c.x >= 4 and c.x <= 5 and c.y >= 7 and c.y <= 26
	var horizontal := c.y >= 24 and c.y <= 25 and c.x >= 4 and c.x <= 58
	return vertical or horizontal


func _is_forest(c: Vector2i) -> bool:
	var top_right := c.x >= 34 and c.y <= 8
	var bottom_left := c.x <= 8 and c.y >= 31
	var bottom_right := c.x >= 54 and c.y >= 29
	return top_right or bottom_left or bottom_right


## 当前场景里 FarmWorld 计划的树石位置；没有场景（单测）时为空
func _world_objects() -> Array:
	var tree := get_tree()
	if tree == null:
		return []
	var root := tree.current_scene
	if root == null:
		return []
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		# 优先问场景里真实的树石（已采集/清障的不会算占位）
		if n.has_method("live_objects"):
			var live: Variant = n.call("live_objects")
			if live is Array:
				return live
		if n.has_method("plan_objects"):
			var planned: Variant = n.call("plan_objects")
			if planned is Array:
				var out: Array = []
				for item in planned:
					var cell: Vector2i = item.get("cell", Vector2i(-1, -1))
					if not WorldObjectManager.is_cleared(cell):
						out.append(item)
				return out
		for ch in n.get_children():
			stack.append(ch)
	return []


## 矩形内的树石格子（施工清障用）
func world_objects_in(rect: Rect2i) -> Array:
	var out: Array = []
	for o in _world_objects():
		var raw: Variant = (o as Dictionary).get("cell", null)
		var cell := Vector2i(-1, -1)
		if raw is Vector2i:
			cell = raw
		elif raw is Array and (raw as Array).size() >= 2:
			cell = Vector2i(int(raw[0]), int(raw[1]))
		if cell.x >= 0 and rect.has_point(cell):
			out.append(cell)
	return out


func _cells_of(fp: Rect2i) -> Array:
	var out: Array = []
	for x in range(fp.position.x, fp.end.x):
		for y in range(fp.position.y, fp.end.y):
			out.append(Vector2i(x, y))
	return out


func serialize() -> Dictionary:
	return {"placements": placements.duplicate(true)}


func deserialize(d: Dictionary) -> void:
	var p: Array = d.get("placements", [])
	if p.is_empty():
		_default_placements()
	else:
		placements = p.duplicate(true)
	_rebuild()
