extends Node2D
## StreamWorld —— 512×512「南境荒野」区块流式世界（64×64 格 / Chunk，8×8 共 64 块）
##
## 设计要点（对应 04 号规格「512×512 只作容量目标，先做可玩垂直切片」）：
##   - 地图逻辑数据由 ChunkGenerator 按 seed 纯计算，不依赖任何视觉节点；
##   - 任意时刻只保留玩家所在 Chunk 及周围 1 圈（最多 3×3=9 块，36864 格），
##     离开即卸载地形层/装饰层/树石节点，整个地图的 64 块不会被一次性搭出来；
##   - 玩家采集过的树石记录在 StreamWorldState（随存档），Chunk 重载时跳过已清理格，
##     未改动的树石按同一 seed 原样恢复；
##   - 切离地图时整图卸载（loaded=0），再回来按同一状态重建。

const GENERATOR := preload("res://scripts/world/chunk_generator.gd")
const T := 32
const CHUNK_SIZE := 64
const MAP_SIZE := 512
const TOTAL_CHUNKS := 64
const LOAD_RADIUS := 1
const OBJ_CELL := 64
const OBJ_COLS := 6
const SEASON_TERRAIN := [
	"res://art/terrain_spring.png",
	"res://art/terrain_summer.png",
	"res://art/terrain_autumn.png",
	"res://art/terrain_winter.png",
]
const SOLID_COORDS := [Vector2i(5, 0), Vector2i(6, 0), Vector2i(4, 2)]
const TRUNK_RADIUS := {0: 10.0, 1: 8.0, 3: 12.0, 5: 8.0}

signal chunk_loaded(chunk: Vector2i)
signal chunk_unloaded(chunk: Vector2i)

var generator: RefCounted = null
var terrain_root: Node2D = null
var entities: Node2D = null
var active := false
var total_chunk_loads := 0
var total_chunk_unloads := 0

var _terrain_tex: Texture2D = null
var _terrain_tileset: TileSet = null
var _decor_tileset: TileSet = null
var _objects_tex: Texture2D = null
var _chunk_nodes: Dictionary = {}       # chunk -> Node2D（含 Terrain/Decor 两个 TileMapLayer）
var _chunk_terrain: Dictionary = {}     # chunk -> TileMapLayer
var _chunk_decor: Dictionary = {}       # chunk -> TileMapLayer
var _chunk_entities: Dictionary = {}    # chunk -> Array（树石 StaticBody2D 条目）
var _object_nodes: Dictionary = {}      # "x,y" -> 条目
var _center_chunk := Vector2i(-999, -999)
var _built := false


func _ready() -> void:
	_ensure_built()


func _ensure_built() -> void:
	if _built:
		return
	_built = true
	generator = GENERATOR.new()
	_terrain_tex = _season_terrain(TimeManager.season)
	_objects_tex = load("res://art/objects.png") as Texture2D
	_terrain_tileset = _make_tileset(_terrain_tex, true)
	_decor_tileset = _make_tileset(_terrain_tex, false)

	terrain_root = Node2D.new()
	terrain_root.name = "Chunks"
	add_child(terrain_root)

	entities = Node2D.new()
	entities.name = "Entities"
	entities.y_sort_enabled = true
	add_child(entities)

	_build_bounds()
	# 默认不启动流式加载：由 Main._activate_map 调 activate(cell) 再开始
	set_process(false)


func _season_terrain(season: int) -> Texture2D:
	var idx := clampi(season, 0, SEASON_TERRAIN.size() - 1)
	var tex := load(SEASON_TERRAIN[idx]) as Texture2D
	if tex == null:
		tex = load("res://art/terrain.png") as Texture2D
	return tex


func _make_tileset(tex: Texture2D, solid: bool) -> TileSet:
	var ts := TileSet.new()
	ts.tile_size = Vector2i(T, T)
	var src := TileSetAtlasSource.new()
	src.texture = tex
	src.texture_region_size = Vector2i(T, T)
	for y in 4:
		for x in 8:
			src.create_tile(Vector2i(x, y))
	ts.add_source(src, 0)
	if solid:
		ts.add_physics_layer()
		ts.set_physics_layer_collision_layer(0, 1)
		ts.set_physics_layer_collision_mask(0, 0)
		var half := Vector2(T * 0.5, T * 0.5)
		for coords in SOLID_COORDS:
			var td := src.get_tile_data(coords, 0)
			if td == null:
				continue
			td.add_collision_polygon(0)
			td.set_collision_polygon_points(0, 0, PackedVector2Array([
				Vector2(-half.x, -half.y), Vector2(half.x, -half.y),
				Vector2(half.x, half.y), Vector2(-half.x, half.y)
			]))
	return ts


func _build_bounds() -> void:
	var walls := [
		Rect2i(-1, -1, MAP_SIZE + 2, 1),
		Rect2i(-1, MAP_SIZE, MAP_SIZE + 2, 1),
		Rect2i(-1, -1, 1, MAP_SIZE + 2),
		Rect2i(MAP_SIZE, -1, 1, MAP_SIZE + 2),
	]
	for r in walls:
		var rect: Rect2i = r
		var body := StaticBody2D.new()
		body.name = "Bound"
		body.collision_layer = 1
		body.collision_mask = 0
		var shape := CollisionShape2D.new()
		var sh := RectangleShape2D.new()
		sh.size = Vector2(rect.size.x * T, rect.size.y * T)
		shape.shape = sh
		shape.position = Vector2(rect.position.x * T + rect.size.x * T * 0.5,
			rect.position.y * T + rect.size.y * T * 0.5)
		body.add_child(shape)
		add_child(body)


# ---------------------------------------------------------------- 生命周期（由 Main 调用）
func activate(cell: Vector2i) -> void:
	_ensure_built()
	active = true
	visible = true
	set_process(true)
	sync_to_cell(cell, true)


func deactivate() -> void:
	active = false
	set_process(false)
	unload_all()


func _process(_delta: float) -> void:
	if not active:
		return
	if GameManager.player == null or not is_instance_valid(GameManager.player):
		return
	var cell := WorldManager.world_to_cell(GameManager.player.position)
	sync_to_cell(cell)


func refresh_all_visuals() -> void:
	if not active:
		return
	var cell := _center_chunk * CHUNK_SIZE
	if GameManager.player != null and is_instance_valid(GameManager.player):
		cell = WorldManager.world_to_cell(GameManager.player.position)
	unload_all()
	sync_to_cell(cell, true)


# ---------------------------------------------------------------- 流式核心
func desired_chunks_for_cell(cell: Vector2i) -> Array:
	var out: Array = []
	var center: Vector2i = generator.chunk_of(cell)
	for dy in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
		for dx in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
			var ch: Vector2i = center + Vector2i(dx, dy)
			if generator.chunk_in_bounds(ch):
				out.append(ch)
	return out


## 把以 cell 为中心的载入窗口对齐到「半径 1」：窗口外的块卸载，窗口内缺的块加载。
func sync_to_cell(cell: Vector2i, force: bool = false) -> Dictionary:
	_ensure_built()
	if not generator.in_bounds(cell):
		return stats()
	var center: Vector2i = generator.chunk_of(cell)
	if not force and center == _center_chunk:
		return stats()
	_center_chunk = center
	var desired := desired_chunks_for_cell(cell)
	var desired_set := {}
	for c in desired:
		desired_set[c] = true
	var loaded_now: Array = _chunk_nodes.keys()
	var unloaded: Array = []
	var loaded: Array = []
	for ch in loaded_now:
		if not desired_set.has(ch):
			_unload_chunk(ch)
			unloaded.append(ch)
	for ch in desired:
		if not _chunk_nodes.has(ch):
			_load_chunk(ch)
			loaded.append(ch)
	return {"center": center, "loaded": loaded, "unloaded": unloaded}


func _load_chunk(chunk: Vector2i) -> void:
	if _chunk_nodes.has(chunk) or not generator.chunk_in_bounds(chunk):
		return
	var origin: Vector2i = generator.chunk_origin(chunk)
	var chunk_node := Node2D.new()
	chunk_node.name = "Chunk_%d_%d" % [chunk.x, chunk.y]
	terrain_root.add_child(chunk_node)

	var terrain := TileMapLayer.new()
	terrain.name = "Terrain"
	terrain.tile_set = _terrain_tileset
	chunk_node.add_child(terrain)

	var decor := TileMapLayer.new()
	decor.name = "Decor"
	decor.tile_set = _decor_tileset
	decor.z_index = 1
	chunk_node.add_child(decor)

	# 只铺这一块的 64×64 格；视觉坐标直接用世界格坐标，便于测试按格断言。
	# 纯数据数组由生成器一次算好，这里只做 TileMap 落格，避免 4096 格重复查生成器。
	var data: Dictionary = generator.chunk_data(chunk)
	var terrain_codes: PackedInt32Array = data["terrain"]
	var decor_codes: PackedInt32Array = data["decor"]
	for ly in CHUNK_SIZE:
		var y := origin.y + ly
		var row_off := ly * CHUNK_SIZE
		for lx in CHUNK_SIZE:
			var cell := Vector2i(origin.x + lx, y)
			var tcode := int(terrain_codes[row_off + lx])
			terrain.set_cell(cell, 0, Vector2i(tcode % 8, int(floor(float(tcode) / 8.0))))
			var dcode := int(decor_codes[row_off + lx])
			if dcode >= 0:
				decor.set_cell(cell, 0, Vector2i(dcode % 8, int(floor(float(dcode) / 8.0))))

	_chunk_nodes[chunk] = chunk_node
	_chunk_terrain[chunk] = terrain
	_chunk_decor[chunk] = decor
	var ents: Array = []
	_chunk_entities[chunk] = ents
	for raw in data["objects"]:
		var item: Dictionary = raw
		var cell: Vector2i = item["cell"]
		# 数据与表现分离：已清理的格只跳过视觉节点，不改变生成器输出
		if StreamWorldState.is_cleared(cell):
			continue
		ents.append(_add_object_entry(item, chunk))

	total_chunk_loads += 1
	StreamWorldState.mark_visited(chunk)
	chunk_loaded.emit(chunk)


func _unload_chunk(chunk: Vector2i) -> void:
	if not _chunk_nodes.has(chunk):
		return
	for raw in _chunk_entities.get(chunk, []):
		var e: Dictionary = raw
		var key := StreamWorldState.key_of(e["cell"])
		if _object_nodes.get(key, null) == e:
			_object_nodes.erase(key)
		_free_node(e.get("node", null))
	_chunk_entities.erase(chunk)
	var cnode: Node = _chunk_nodes.get(chunk, null)
	_chunk_nodes.erase(chunk)
	_chunk_terrain.erase(chunk)
	_chunk_decor.erase(chunk)
	if cnode != null and is_instance_valid(cnode):
		if cnode.get_parent() != null:
			cnode.get_parent().remove_child(cnode)
		cnode.queue_free()
	total_chunk_unloads += 1
	chunk_unloaded.emit(chunk)


func unload_all() -> void:
	for ch in _chunk_nodes.keys():
		_unload_chunk(ch)
	_center_chunk = Vector2i(-999, -999)


func _free_node(node: Variant) -> void:
	if node == null or not is_instance_valid(node):
		return
	var n: Node = node
	if n.get_parent() != null:
		n.get_parent().remove_child(n)
	n.queue_free()


# ---------------------------------------------------------------- 树石实体
func _add_object_entry(item: Dictionary, chunk: Vector2i) -> Dictionary:
	var cell: Vector2i = item["cell"]
	var kind := int(item["kind"])
	var body := StaticBody2D.new()
	body.name = "Wild_%d_%d" % [cell.x, cell.y]
	body.collision_layer = 1
	body.collision_mask = 0
	body.position = Vector2(cell.x * T + T * 0.5, (cell.y + 1) * T)
	body.set_meta("stream_chunk", chunk)
	body.set_meta("stream_cell", cell)
	body.set_meta("stream_kind", kind)

	var spr := Sprite2D.new()
	spr.texture = _objects_tex
	spr.region_enabled = true
	spr.region_rect = _obj_region(int(item["variant"]))
	spr.position = Vector2(0, -OBJ_CELL * 0.5)
	spr.flip_h = bool(item.get("flip", false))
	body.add_child(spr)

	var radius := float(TRUNK_RADIUS.get(kind, 0.0))
	if radius > 0.0:
		var shape := CollisionShape2D.new()
		var circle := CircleShape2D.new()
		circle.radius = radius
		shape.shape = circle
		shape.position = Vector2(0, -6)
		body.add_child(shape)
	else:
		body.collision_layer = 0
	entities.add_child(body)

	var entry := {
		"cell": cell,
		"kind": kind,
		"node": body,
		"chunk": chunk,
		"harvestable": WorldObjectManager.is_harvestable(kind),
	}
	_object_nodes[StreamWorldState.key_of(cell)] = entry
	return entry


func _obj_region(variant: int) -> Rect2:
	var col := variant % OBJ_COLS
	var row := int(floor(float(variant) / float(OBJ_COLS)))
	return Rect2(col * OBJ_CELL, row * OBJ_CELL, OBJ_CELL, OBJ_CELL)


func nearest_object(pos: Vector2, max_dist: float = 56.0) -> Dictionary:
	var best: Dictionary = {}
	var best_d := max_dist
	for raw in _object_nodes.values():
		var e: Dictionary = raw
		var node: Node2D = e.get("node", null)
		if node == null or not is_instance_valid(node):
			continue
		var dist: float = node.global_position.distance_to(pos)
		if dist < best_d:
			best_d = dist
			best = e
	if best.is_empty():
		return {}
	var harvestable := bool(best.get("harvestable", false))
	return {
		"cell": best["cell"],
		"kind": int(best["kind"]),
		"node": best["node"],
		"chunk": best["chunk"],
		"distance": best_d,
		"prompt": WorldObjectManager.prompt_for(int(best["kind"])) if harvestable else "",
		"harvestable": harvestable,
	}


func harvest_object(entry: Dictionary) -> Dictionary:
	var cell: Vector2i = entry.get("cell", Vector2i(-1, -1))
	var kind := int(entry.get("kind", -1))
	var loot := WorldObjectManager.loot_for(kind)
	if loot.is_empty():
		if kind == 0 or kind == 1:
			return {"ok": false, "message": "树太大，得在扩建面板里请人清理工地"}
		return {"ok": false, "message": "这东西没什么好收的"}
	var key := StreamWorldState.key_of(cell)
	var actual: Dictionary = _object_nodes.get(key, {})
	if actual.is_empty():
		return {"ok": false, "message": "这里已经清过了"}
	_detach_entry(actual)
	StreamWorldState.mark_cleared(cell)
	return {
		"ok": true,
		"item": String(loot.get("item", "")),
		"n": int(loot.get("n", 1)),
		"message": String(loot.get("verb", "收走")),
	}


func remove_objects_in(rect: Rect2i) -> int:
	var removed := 0
	var doomed: Array = []
	for raw in _object_nodes.values():
		var e: Dictionary = raw
		var cell: Vector2i = e["cell"]
		if rect.has_point(cell):
			doomed.append(e)
	for raw in doomed:
		var e: Dictionary = raw
		var cell: Vector2i = e["cell"]
		_detach_entry(e)
		StreamWorldState.mark_cleared(cell)
		removed += 1
	return removed


func _detach_entry(entry: Dictionary) -> void:
	var cell: Vector2i = entry["cell"]
	var key := StreamWorldState.key_of(cell)
	if _object_nodes.get(key, null) == entry:
		_object_nodes.erase(key)
	var chunk: Vector2i = entry.get("chunk", Vector2i(-1, -1))
	var list: Array = _chunk_entities.get(chunk, [])
	list.erase(entry)
	_free_node(entry.get("node", null))


## 玩家交互：荒野没有建筑门/NPC，统一返回空（采集走 nearest_object）
func get_nearest_interactable(_pos: Vector2) -> Dictionary:
	return {}


func is_walkable(cell: Vector2i) -> bool:
	if generator == null:
		generator = GENERATOR.new()
	return not generator.is_solid(cell)


func is_water_cell(cell: Vector2i) -> bool:
	if generator == null:
		generator = GENERATOR.new()
	return generator.is_water(cell)


func interact_points() -> Array:
	return []


func solid_rects() -> Array:
	return []


# ---------------------------------------------------------------- 查询 / 统计（测试与冒烟共用）
func loaded_chunks() -> Array:
	return _chunk_nodes.keys()


func loaded_chunk_count() -> int:
	return _chunk_nodes.size()


func is_chunk_loaded(chunk: Vector2i) -> bool:
	return _chunk_nodes.has(chunk)


func terrain_layer_of(chunk: Vector2i) -> TileMapLayer:
	return _chunk_terrain.get(chunk, null)


func decor_layer_of(chunk: Vector2i) -> TileMapLayer:
	return _chunk_decor.get(chunk, null)


func entity_count() -> int:
	return _object_nodes.size()


func loaded_cell_count() -> int:
	var total := 0
	for raw in _chunk_terrain.values():
		var layer: TileMapLayer = raw
		if layer != null and is_instance_valid(layer):
			total += layer.get_used_cells().size()
	return total


func live_objects() -> Array:
	var out: Array = []
	for raw in _object_nodes.values():
		var e: Dictionary = raw
		out.append({"cell": e["cell"], "kind": int(e["kind"]), "chunk": e["chunk"]})
	return out


func stats() -> Dictionary:
	return {
		"map_size": MAP_SIZE,
		"chunk_size": CHUNK_SIZE,
		"total_chunks": TOTAL_CHUNKS,
		"load_radius": LOAD_RADIUS,
		"loaded_chunks": loaded_chunk_count(),
		"loaded_chunk_ids": loaded_chunks(),
		"loaded_cells": loaded_cell_count(),
		"loaded_objects": entity_count(),
		"total_loads": total_chunk_loads,
		"total_unloads": total_chunk_unloads,
		"visited_chunks": StreamWorldState.visited_count(),
		"cleared_cells": StreamWorldState.cleared_count(),
	}