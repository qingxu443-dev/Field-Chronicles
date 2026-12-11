extends Node2D
## FarmWorld —— 地图构建与表现层
## 分层：Terrain(地形/水面/道路) / Soil(农田土垄) / Decor(花草装饰) / Entities(y-sort: 树、石头、建筑、作物、玩家)

const T := 32

# terrain.png 图集坐标
const T_GRASS_A := Vector2i(0, 0)
const T_GRASS_B := Vector2i(1, 0)
const T_GRASS_C := Vector2i(2, 0)
const T_DIRT := Vector2i(3, 0)
const T_PATH := Vector2i(4, 0)
const T_WATER_A := Vector2i(5, 0)
const T_WATER_B := Vector2i(6, 0)
const T_SAND := Vector2i(7, 0)
const T_FOREST_A := Vector2i(1, 1)
const T_FOREST_B := Vector2i(2, 1)
const T_WOOD := Vector2i(6, 1)
const T_FLOWER := Vector2i(4, 1)
# 第三行：河岸过渡瓦片（水面与陆地相接的那一格）
const T_SHORE_E := Vector2i(0, 2)
const T_SHORE_N := Vector2i(1, 2)
const T_SHORE_S := Vector2i(2, 2)
const T_SHORE_W := Vector2i(3, 2)
const T_WATER_C := Vector2i(4, 2)
const TERRAIN_SOLID := [Vector2i(5, 0), Vector2i(6, 0), Vector2i(4, 2), T_SHORE_E, T_SHORE_N, T_SHORE_S, T_SHORE_W]

var terrain: TileMapLayer
var soil_layer: TileMapLayer
var decor: TileMapLayer
var entities: Node2D
var light: CanvasModulate

var _crop_sprites: Dictionary = {}
var _terrain_tex: Texture2D = null
const SEASON_TERRAIN := [
	"res://art/terrain_spring.png",
	"res://art/terrain_summer.png",
	"res://art/terrain_autumn.png",
	"res://art/terrain_winter.png",
]
var _soil_tex: Texture2D = preload("res://art/soil.png")
var _crops_tex: Texture2D = preload("res://art/crops.png")
var _objs_tex: Texture2D = preload("res://art/objects.png")


func _ready() -> void:
	if SoilManager.cells.is_empty():
		SoilManager.build_farm(WorldManager.FARM_RECT)
	_terrain_tex = _season_terrain(TimeManager.season)
	_make_layers()
	_build_terrain()
	_build_decor()
	BuildingManager.spawn_all(entities)
	_build_objects()
	_build_crop_sprites()

	SoilManager.cell_changed.connect(_on_cell_changed)
	CropManager.crop_stage_changed.connect(_on_crop_stage_changed)
	TimeManager.season_started.connect(_on_season_started)
	light = CanvasModulate.new()
	light.name = "DayNight"
	add_child(light)
	WorldManager.farm_world = self
	GameManager.world = self
	set_process(true)


func _process(_delta: float) -> void:
	if light == null:
		return
	var h := TimeManager.get_hour_float()
	var t := 0.0
	if h < 5.0:
		t = 0.0
	elif h < 8.0:
		t = (h - 5.0) / 3.0
	elif h < 18.0:
		t = 1.0
	elif h < 21.0:
		t = 1.0 - (h - 18.0) / 3.0
	var c := Color(0.40, 0.45, 0.62).lerp(Color(1, 1, 1), t)
	if WeatherManager.is_raining():
		c = c.darkened(0.14)
	light.color = c


# ---------------------------------------------------------------- 构建
func _make_layers() -> void:
	terrain = TileMapLayer.new()
	terrain.name = "Terrain"
	terrain.tile_set = _make_tile_set(_terrain_tex, 8, 3, TERRAIN_SOLID)
	add_child(terrain)

	soil_layer = TileMapLayer.new()
	soil_layer.name = "Soil"
	soil_layer.tile_set = _make_tile_set(_soil_tex, 6, 3)
	add_child(soil_layer)

	decor = TileMapLayer.new()
	decor.name = "Decor"
	decor.tile_set = _make_tile_set(_terrain_tex, 8, 3)
	decor.z_index = 1
	add_child(decor)

	entities = Node2D.new()
	entities.name = "Entities"
	entities.y_sort_enabled = true
	add_child(entities)


func _make_tile_set(tex: Texture2D, cols: int, rows: int, solid: Array = []) -> TileSet:
	var ts := TileSet.new()
	ts.tile_size = Vector2i(T, T)
	var src := TileSetAtlasSource.new()
	src.texture = tex
	src.texture_region_size = Vector2i(T, T)
	for y in rows:
		for x in cols:
			src.create_tile(Vector2i(x, y))
	ts.add_source(src, 0)
	if not solid.is_empty():
		ts.add_physics_layer()
		ts.set_physics_layer_collision_layer(0, 1)
		ts.set_physics_layer_collision_mask(0, 0)
		var half := Vector2(T * 0.5, T * 0.5)
		for coords in solid:
			var td := src.get_tile_data(coords, 0)
			if td == null:
				continue
			td.add_collision_polygon(0)
			td.set_collision_polygon_points(0, 0, PackedVector2Array([
				Vector2(-half.x, -half.y), Vector2(half.x, -half.y),
				Vector2(half.x, half.y), Vector2(-half.x, half.y)
			]))
	return ts


func _build_terrain() -> void:
	for y in WorldManager.MAP_H:
		for x in WorldManager.MAP_W:
			var cell := Vector2i(x, y)
			terrain.set_cell(cell, 0, _terrain_coords(cell))


func _terrain_coords(cell: Vector2i) -> Vector2i:
	if _is_bridge(cell):
		return T_WOOD
	if _is_water(cell):
		# 靠岸的那一格用带浅滩的水面瓦片，河道两侧才有过渡
		if not _is_water(cell + Vector2i(1, 0)):
			return T_SHORE_E
		if not _is_water(cell + Vector2i(-1, 0)):
			return T_SHORE_W
		if not _is_water(cell + Vector2i(0, -1)):
			return T_SHORE_N
		if not _is_water(cell + Vector2i(0, 1)):
			return T_SHORE_S
		return T_WATER_C if (cell.x + cell.y * 3) % 11 == 0 else (T_WATER_B if (cell.x + cell.y * 3) % 7 == 0 else T_WATER_A)
	if _is_path(cell):
		return T_PATH
	if _is_bank(cell):
		return T_SAND
	if WorldManager.FARM_RECT.has_point(cell):
		return T_DIRT
	var border := Rect2i(WorldManager.FARM_RECT.position - Vector2i(1, 1), WorldManager.FARM_RECT.size + Vector2i(2, 2))
	if border.has_point(cell):
		return T_PATH
	if _is_forest(cell):
		return T_FOREST_A if (cell.x * 5 + cell.y * 3) % 2 == 0 else T_FOREST_B
	var h := absi(cell.x * 7 + cell.y * 13) % 17
	if h == 0:
		return T_GRASS_C
	if h == 3:
		return T_GRASS_B
	return T_GRASS_A


func _river_center(y: int) -> int:
	return 46 + int(round(2.6 * sin(float(y) * 0.21)))


func _is_water(cell: Vector2i) -> bool:
	var cx := _river_center(cell.y)
	return cell.x >= cx and cell.x <= cx + 3


func _is_bridge(cell: Vector2i) -> bool:
	return _is_water(cell) and cell.y >= 24 and cell.y <= 25


func _is_bank(cell: Vector2i) -> bool:
	if _is_water(cell):
		return false
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if _is_water(Vector2i(cell.x + dx, cell.y + dy)):
				return true
	return false


func _is_path(cell: Vector2i) -> bool:
	var vertical := cell.x >= 4 and cell.x <= 5 and cell.y >= 7 and cell.y <= 26
	var horizontal := cell.y >= 24 and cell.y <= 25 and cell.x >= 4 and cell.x <= 58
	return vertical or horizontal


func _is_forest(cell: Vector2i) -> bool:
	var top_right := cell.x >= 34 and cell.y <= 8
	var bottom_left := cell.x <= 8 and cell.y >= 31
	var bottom_right := cell.x >= 54 and cell.y >= 29
	return top_right or bottom_left or bottom_right


func _build_decor() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 771
	for i in 42:
		var cell := Vector2i(rng.randi_range(0, WorldManager.MAP_W - 1), rng.randi_range(0, WorldManager.MAP_H - 1))
		if _is_water(cell) or _is_path(cell) or WorldManager.FARM_RECT.has_point(cell):
			continue
		if _is_forest(cell):
			continue
		decor.set_cell(cell, 0, T_FLOWER)


func _build_objects() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261211
	var used: Dictionary = {}

	# 右上森林
	for i in 55:
		_try_place(Vector2i(rng.randi_range(35, 61), rng.randi_range(0, 7)), 0, rng, used)
	# 左下林带
	for i in 40:
		_try_place(Vector2i(rng.randi_range(0, 7), rng.randi_range(31, 45)), 0, rng, used)
	# 右下林带
	for i in 22:
		_try_place(Vector2i(rng.randi_range(55, 62), rng.randi_range(30, 44)), 1, rng, used)
	# 零散树木
	for i in 16:
		_try_place(Vector2i(rng.randi_range(10, 40), rng.randi_range(28, 44)), 1, rng, used)
	for i in 10:
		_try_place(Vector2i(rng.randi_range(10, 33), rng.randi_range(1, 9)), 1, rng, used)
	# 石块与灌木
	for i in 26:
		_try_place(Vector2i(rng.randi_range(8, 44), rng.randi_range(9, 46)), 3 if i % 3 == 0 else 4, rng, used)
	for i in 30:
		_try_place(Vector2i(rng.randi_range(6, 44), rng.randi_range(8, 46)), 2, rng, used)
	for i in 8:
		_try_place(Vector2i(rng.randi_range(10, 33), rng.randi_range(8, 22)), 5, rng, used)


func _try_place(cell: Vector2i, kind: int, rng: RandomNumberGenerator, used: Dictionary) -> void:
	if not _can_place(cell, used):
		return
	_add_object(cell, kind, rng)
	used[cell] = true


func _can_place(cell: Vector2i, used: Dictionary) -> bool:
	if not WorldManager.is_inside_map(cell):
		return false
	if used.has(cell):
		return false
	if _is_water(cell) or _is_path(cell) or _is_bridge(cell):
		return false
	var farm_expanded := Rect2i(WorldManager.FARM_RECT.position - Vector2i(1, 1), WorldManager.FARM_RECT.size + Vector2i(2, 2))
	if farm_expanded.has_point(cell):
		return false
	for fp in BuildingManager.all_footprints():
		var fp2 := Rect2i(fp.position - Vector2i(1, 1), fp.size + Vector2i(2, 2))
		if fp2.has_point(cell):
			return false
	if cell.distance_to(WorldManager.SPAWN_CELL) < 3.0:
		return false
	return true


## objects.png 变体表：同一语义随机挑一款，避免满地图同一种树
const OBJ_VARIANTS := {
	0: [0, 6, 7],      # 大树：栋树 / 松树 / 白桦
	1: [1],            # 小树：苹果树
	2: [2, 8, 10],     # 灌木：普通 / 浆果 / 开花
	3: [3, 9],         # 大石：巨石 / 苔石
	4: [4],            # 碎石
	5: [5, 11],        # 树桩 / 原木堆
}


func _add_object(cell: Vector2i, kind: int, rng: RandomNumberGenerator) -> void:
	var body := StaticBody2D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var big := kind == 0 or kind == 3
	var base := WorldManager.cell_bottom_center(cell)
	body.position = base

	var variants: Array = OBJ_VARIANTS.get(kind, [kind])
	var v := int(variants[rng.randi() % variants.size()])

	var spr := Sprite2D.new()
	spr.texture = _objs_tex
	spr.region_enabled = true
	spr.region_rect = Rect2(v * T, 0, T, T)
	spr.position = Vector2(0, -16)
	spr.flip_h = rng.randi() % 2 == 0
	body.add_child(spr)

	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 8.0 if big else 6.0
	shape.shape = circle
	shape.position = Vector2(0, -6)
	body.add_child(shape)
	entities.add_child(body)


func _build_crop_sprites() -> void:
	for cell in SoilManager.cells.keys():
		_update_crop_sprite(cell)


# ---------------------------------------------------------------- 换季
func _season_terrain(season: int) -> Texture2D:
	var t := load(SEASON_TERRAIN[clampi(season, 0, 3)]) as Texture2D
	if t == null:
		t = load("res://art/terrain.png") as Texture2D
	return t


## 换季：换地形图集并重绘地表与装饰，其它图集与坐标不变
func _on_season_started(season: int) -> void:
	_terrain_tex = _season_terrain(season)
	if _terrain_tex == null:
		return
	if terrain != null:
		terrain.tile_set = _make_tile_set(_terrain_tex, 8, 3, TERRAIN_SOLID)
	if decor != null:
		decor.tile_set = _make_tile_set(_terrain_tex, 8, 3)
	_build_terrain()
	_build_decor()
	# 作物跟着季节换色：秋枯黄、冬覆霜
	for cell in _crop_sprites.keys():
		_update_crop_sprite(cell)


## 作物按季染色：夏略暖、秋枯黄、冬偏冷带霜
func _crop_tint(season: int) -> Color:
	match clampi(season, 0, 3):
		1:
			return Color(1.06, 1.0, 0.95)
		2:
			return Color(1.2, 0.86, 0.5)
		3:
			return Color(1.4, 1.46, 1.58)
		_:
			return Color(1, 1, 1)


func refresh_all_visuals() -> void:
	for cell in SoilManager.cells.keys():
		_update_soil_tile(cell)
		_update_crop_sprite(cell)
	if BuildingManager.container == null:
		BuildingManager.spawn_all(entities)


func _on_cell_changed(cell: Vector2i) -> void:
	_update_soil_tile(cell)
	_update_crop_sprite(cell)


func _on_crop_stage_changed(cell: Vector2i, _stage: int) -> void:
	_update_crop_sprite(cell)


func _update_soil_tile(cell: Vector2i) -> void:
	var c := SoilManager.get_cell(cell)
	if c == null:
		return
	var row := 2
	match c.soil_type:
		"sand": row = 0
		"clay": row = 1
		_: row = 2
	var col := 4
	if c.tilled:
		col = SoilManager.get_wetness_level(c)
	soil_layer.set_cell(cell, 0, Vector2i(col, row))


func _update_crop_sprite(cell: Vector2i) -> void:
	var c := SoilManager.get_cell(cell)
	var existing: Sprite2D = _crop_sprites.get(cell, null)
	if c == null or c.crop_id == "":
		if existing != null and is_instance_valid(existing):
			existing.queue_free()
		_crop_sprites.erase(cell)
		return
	var def := CropManager.get_def(c.crop_id)
	if def.is_empty():
		return
	var stage := CropManager.stage_index(c.growth, def)
	var art := int(def.get("art", 0))
	var at := AtlasTexture.new()
	at.atlas = _crops_tex
	at.region = Rect2(art * T, stage * T, T, T)
	if existing == null or not is_instance_valid(existing):
		var s := Sprite2D.new()
		s.centered = true
		s.texture = at
		s.scale = Vector2(1.05, 1.05)
		s.modulate = _crop_tint(TimeManager.season)
		s.position = WorldManager.cell_bottom_center(cell) + Vector2(0, -10)
		entities.add_child(s)
		_crop_sprites[cell] = s
	else:
		existing.texture = at
		existing.modulate = _crop_tint(TimeManager.season)
		existing.position = WorldManager.cell_bottom_center(cell) + Vector2(0, -10)
