extends Node
## BuildingManager —— 数据驱动的建筑放置、碰撞与交互点

signal buildings_changed

const BUILDINGS_PATH := "res://data/buildings.json"
const BUILDING_SCENE := preload("res://scripts/world/building.gd")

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


func footprint_of(id: String) -> Rect2i:
	var def: Dictionary = defs.get(id, {})
	if def.is_empty():
		return Rect2i()
	var cell: Vector2i = Vector2i.ZERO
	for p in placements:
		if String(p["id"]) == id:
			cell = Vector2i(int(p["cell"][0]), int(p["cell"][1]))
	var s: Array = def.get("size", [1, 1])
	return Rect2i(cell, Vector2i(int(s[0]), int(s[1])))


func all_footprints() -> Array:
	var out: Array = []
	for id in defs.keys():
		out.append(footprint_of(id))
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
