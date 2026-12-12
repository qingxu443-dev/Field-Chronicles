extends Node2D
## InteriorWorld —— 室内房间：按 data/interiors.json 搭地板 / 墙 / 家具，并提供交互查询
## 房间坐标与室外一致（1 格 = 32px），原点在房间左上角；进入时由 Main 把玩家挂到 entities 下。

signal exit_requested

const DATA_PATH := "res://data/interiors.json"
const ATLAS_PATH := "res://art/interior.png"
const MANIFEST_PATH := "res://art/interior.json"
const T := 32

var building_id: String = ""
var room: Dictionary = {}
var size_cells := Vector2i(20, 11)
var door_cell := Vector2i(9, 10)
var entities: Node2D = null

var _defs: Dictionary = {}
var _atlas: Texture2D = null
var _rects: Dictionary = {}
var _tile_set: TileSet = null
var _interactables: Array = []


func _ensure_entities() -> void:
	if entities != null and is_instance_valid(entities):
		return
	entities = Node2D.new()
	entities.name = "Entities"
	entities.y_sort_enabled = true
	add_child(entities)


func load_defs() -> Dictionary:
	if not _defs.is_empty():
		return _defs
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		push_error("无法读取 data/interiors.json")
		return _defs
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) == TYPE_DICTIONARY:
		_defs = data
	return _defs


func has_room(id: String) -> bool:
	return load_defs().has(id)


func room_name(id: String) -> String:
	var d: Dictionary = load_defs().get(id, {})
	return String(d.get("name", id))


func build(id: String) -> bool:
	clear()
	load_defs()
	if not _defs.has(id):
		push_error("interiors.json 里没有房间：%s" % id)
		return false
	building_id = id
	room = _defs[id]

	var sz: Array = room.get("size", [20, 11])
	size_cells = Vector2i(int(sz[0]), int(sz[1]))
	var d: Array = room.get("door", [int(size_cells.x / 2) - 1, size_cells.y - 1])
	door_cell = Vector2i(int(d[0]), int(d[1]))

	if not _load_atlas():
		return false
	_ensure_entities()
	_tile_set = _make_tile_set()
	_build_floor()
	_build_walls()
	_build_props()
	_build_door()
	_build_bounds()
	if entities.get_index() != get_child_count() - 1:
		move_child(entities, get_child_count() - 1)
	return true


func clear() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	entities = null
	_interactables.clear()
	room = {}
	building_id = ""


func size_px() -> Vector2:
	return Vector2(size_cells.x * T, size_cells.y * T)


func spawn_position() -> Vector2:
	# 进门时站在门内一格（第 H-2 行）中央，避免顶到门框，也不至于被底部界面挡住
	return Vector2(door_cell.x * T + T, float(door_cell.y - 1) * T + T * 0.5)


# ---------------------------------------------------------------- 素材
func _load_atlas() -> bool:
	_atlas = load(ATLAS_PATH)
	if _atlas == null:
		push_error("缺少 art/interior.png，请先运行 tools/pack_assets.gd")
		return false
	var f := FileAccess.open(MANIFEST_PATH, FileAccess.READ)
	if f == null:
		push_error("缺少 art/interior.json，请先运行 tools/pack_assets.gd")
		return false
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		return false
	_rects.clear()
	for k in data.keys():
		var p: Array = data[k]
		_rects[String(k)] = Rect2(int(p[0]), int(p[1]), T, T)
	return true


func _coords(name: String) -> Vector2i:
	if not _rects.has(name):
		push_warning("室内素材缺失：%s" % name)
		return Vector2i.ZERO
	var r: Rect2 = _rects[name]
	return Vector2i(int(r.position.x) / T, int(r.position.y) / T)


func _region(name: String) -> Rect2:
	return _rects.get(name, Rect2(0, 0, T, T))


func _make_tile_set() -> TileSet:
	var ts := TileSet.new()
	ts.tile_size = Vector2i(T, T)
	var src := TileSetAtlasSource.new()
	src.texture = _atlas
	src.texture_region_size = Vector2i(T, T)
	for name in _rects.keys():
		var c := _coords(String(name))
		if not src.has_tile(c):
			src.create_tile(c)
	ts.add_source(src, 0)
	return ts


# ---------------------------------------------------------------- 构建
func _build_floor() -> void:
	var layer := TileMapLayer.new()
	layer.name = "Floor"
	layer.tile_set = _tile_set
	add_child(layer)
	var c := _coords(String(room.get("floor", "floor_oak")))
	for y in size_cells.y:
		for x in size_cells.x:
			layer.set_cell(Vector2i(x, y), 0, c)


func _build_walls() -> void:
	var layer := TileMapLayer.new()
	layer.name = "Walls"
	layer.tile_set = _tile_set
	add_child(layer)
	var top := _coords(String(room.get("wall_top", "wall_top_light")))
	var face := _coords(String(room.get("wall_face", "wall_face_cream")))
	for x in size_cells.x:
		layer.set_cell(Vector2i(x, 0), 0, top)
		layer.set_cell(Vector2i(x, 1), 0, face)
	for y in range(2, size_cells.y):
		layer.set_cell(Vector2i(0, y), 0, face)
		layer.set_cell(Vector2i(size_cells.x - 1, y), 0, face)
	for x in size_cells.x:
		if x == door_cell.x or x == door_cell.x + 1:
			continue
		layer.set_cell(Vector2i(x, size_cells.y - 1), 0, face)


func _build_props() -> void:
	var props: Array = room.get("props", [])
	for p in props:
		var item: Dictionary = p
		var name := String(item.get("name", ""))
		var cell_arr: Array = item.get("cell", [0, 0])
		var cell := Vector2i(int(cell_arr[0]), int(cell_arr[1]))
		var pos := Vector2(cell.x * T + T * 0.5, cell.y * T + T * 0.5)
		_spawn_sprite(name, pos)
		if bool(item.get("solid", true)):
			_add_circle_body(pos + Vector2(0, 6), 11.0)
		if item.has("action_type") or item.has("action"):
			var atype := String(item.get("action_type", item.get("action", "")))
			_interactables.append({
				"cell": cell,
				"action": atype,
				"action_type": atype,
				"action_id": String(item.get("action_id", "")),
				"facility": String(item.get("facility", "")),
				"name": name,
				"prompt": String(item.get("prompt", "")),
				"text": String(item.get("text", "")),
			})


func _build_door() -> void:
	var door_sprite := String(room.get("door_sprite", "door_wood"))
	for i in 2:
		var cell := door_cell + Vector2i(i, 0)
		_spawn_sprite(door_sprite, Vector2(cell.x * T + T * 0.5, cell.y * T + T * 0.6))
	_interactables.append({
		"cell": door_cell,
		"action": "exit",
		"action_type": "exit",
		"action_id": "%s_door" % building_id,
		"name": "door",
		"prompt": "离开（回到农场）",
		"text": "",
	})


func _spawn_sprite(name: String, pos: Vector2) -> void:
	if _atlas == null or not _rects.has(name):
		return
	var spr := Sprite2D.new()
	spr.name = "Prop_%s" % name
	spr.texture = _atlas
	spr.region_enabled = true
	spr.region_rect = _region(name)
	spr.position = pos
	entities.add_child(spr)


func _add_circle_body(pos: Vector2, radius: float) -> void:
	var b := StaticBody2D.new()
	b.position = pos
	b.collision_layer = 1
	b.collision_mask = 0
	var cs := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = radius
	cs.shape = circle
	b.add_child(cs)
	entities.add_child(b)


func _build_bounds() -> void:
	var w := float(size_cells.x * T)
	var h := float(size_cells.y * T)
	var door_left := float(door_cell.x * T)
	var door_right := float((door_cell.x + 2) * T)
	_add_rect_body(Rect2(0, 0, w, 2.0 * T))
	_add_rect_body(Rect2(0, h - T, door_left, T))
	_add_rect_body(Rect2(door_right, h - T, w - door_right, T))
	_add_rect_body(Rect2(0, 2.0 * T, T, h - 3.0 * T))
	_add_rect_body(Rect2(w - T, 2.0 * T, T, h - 3.0 * T))


func _add_rect_body(rect: Rect2) -> void:
	if rect.size.x <= 0.5 or rect.size.y <= 0.5:
		return
	var b := StaticBody2D.new()
	b.position = rect.position + rect.size * 0.5
	b.collision_layer = 1
	b.collision_mask = 0
	var cs := CollisionShape2D.new()
	var shape := RectangleShape2D.new()
	shape.size = rect.size
	cs.shape = shape
	b.add_child(cs)
	add_child(b)


# ---------------------------------------------------------------- 交互
## 交互类型白名单：action_type 只负责指向业务，业务规则不写在房间场景里
const KNOWN_ACTION_TYPES := [
	"say", "container", "sleep", "wardrobe", "fireplace", "knowledge", "music",
	"journal", "kitchen", "pet", "dialogue", "ledger", "grain_storage",
	"deed_archive", "shop", "seed_bin", "fertilizer_catalog", "market_board",
	"variety_showcase", "exit",
]


func known_action_types() -> Array:
	return KNOWN_ACTION_TYPES.duplicate()


## 当前房间全部交互点（测试与调试用）
func interactables() -> Array:
	return _interactables.duplicate()


func get_nearest_interactable(pos: Vector2, max_dist: float = 60.0) -> Dictionary:
	var best: Dictionary = {}
	var best_d := max_dist
	for it in _interactables:
		var cell: Vector2i = it["cell"]
		var c := Vector2(cell.x * T + T * 0.5, cell.y * T + T * 0.5)
		var d := c.distance_to(pos)
		if d <= best_d:
			best_d = d
			best = it
	return best


func _open_panel(mode: String) -> void:
	if GameManager.hud != null and GameManager.hud.has_method("open_panel"):
		GameManager.hud.call("open_panel", mode)
	else:
		GameManager.notify("（调试环境）这里会打开「%s」面板" % mode)


## 返回 true 表示这次交互确实走了业务，false 表示条件不满足或未实现
func activate(action: String, text: String = "", facility_id: String = "") -> bool:
	match action:
		"exit":
			exit_requested.emit()
			return true
		"kitchen":
			# 料理台 / 炉灶共用一块厨房面板；能做什么由设施决定，不写在 UI 里
			KitchenManager.set_facility(facility_id if facility_id != "" else "counter")
			KitchenManager.collect_pending()
			_open_panel("kitchen")
			return true
		"shop", "seed_bin", "fertilizer_catalog":
			_open_panel("shop")
			return true
		"warehouse", "ledger", "container", "grain_storage":
			_open_panel("warehouse")
			return true
		"knowledge":
			_open_panel("codex")
			return true
		"sleep":
			# 作息限制：只有农舍的床能睡，仓库商店里只能歇脚
			if building_id != "house":
				GameManager.notify("这里没有床，得回农舍睡")
				return false
			TimeManager.sleep_until_morning()
			SaveManager.save_game(0, true)
			GameManager.notify("一觉睡到第二天早上 6:00")
			return true
		"say", "wardrobe", "fireplace", "music", "journal", "pet", "dialogue", "deed_archive", "market_board", "variety_showcase":
			GameManager.notify(text if text != "" else "看了一会儿，没什么特别的。")
			return true
		_:
			GameManager.notify("这个还用不了：%s" % action)
			return false
