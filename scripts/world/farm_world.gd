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
# 第四行：扩展草地变体（明亮/基础/草花/林下/稀疏），共 9 种草地可混用
const T_GRASS_BRIGHT := Vector2i(0, 3)
const T_GRASS_MID := Vector2i(1, 3)
const T_GRASS_SOFT := Vector2i(2, 3)
const T_GRASS_FOREST_FLOOR := Vector2i(3, 3)
const T_GRASS_FLOWERFIELD := Vector2i(4, 3)
const T_GRASS_SPARSE := Vector2i(5, 3)
const GRASS_MIX := [
	T_GRASS_A, T_GRASS_B, T_GRASS_C,
	T_GRASS_BRIGHT, T_GRASS_MID, T_GRASS_SOFT,
	T_GRASS_FOREST_FLOOR, T_GRASS_FLOWERFIELD, T_GRASS_SPARSE,
]
# 开阔草地用的变体（只用相邻色差小的几种，避免拼成花花的棋盘格）
const GRASS_OPEN := [
	T_GRASS_A, T_GRASS_B, T_GRASS_C, T_GRASS_BRIGHT,
	T_GRASS_MID, T_GRASS_FLOWERFIELD,
]
# 农田内部（未开垦）专用：只用明亮低对比草皮，翻耕后的土垄才一眼可分
const GRASS_FIELD := [
	T_GRASS_A, T_GRASS_B, T_GRASS_BRIGHT, T_GRASS_MID,
]
const TERRAIN_ROWS := 4
# 地图布局用固定 seed，保证同版本同地图可复现（generation_version = 1）
const GENERATION_VERSION := 1
const DECOR_SEED := 771
const OBJ_SEED := 20261211
const DECOR_MIN_GAP := 2
const OBJ_MIN_GAP := 3
const DECOR_TARGET := 54
const OBJ_CELL := 64      # objects.png 大格尺寸（2×2 瓦片）
const OBJ_COLS := 6
const CROP_ROWS := 6      # crops.png 阶段行数（0-5）

const WEATHER_VISUAL := preload("res://scripts/world/weather_visual.gd")
const LAND_OVERLAY := preload("res://scripts/world/land_overlay.gd")
const GREENHOUSE_OVERLAY := preload("res://scripts/world/greenhouse_overlay.gd")
const SCENE_DECOR := preload("res://scripts/world/scene_decor.gd")
const BEE_FX := preload("res://scripts/world/bee_hive_fx.gd")
const LOGISTICS_FX := preload("res://scripts/world/logistics_fx.gd")
const VINEYARD_FX := preload("res://scripts/world/vineyard_fx.gd")

var terrain: TileMapLayer
var soil_layer: TileMapLayer
var decor: TileMapLayer
var entities: Node2D
var light: CanvasModulate
## 天气表现层（只读天气，画在世界层，自然被 UI 盖住）
var weather_visual: Node2D
## P6 B7 场景细节：围栏/路灯/夜光/收获装饰
var scene_decor: Node = null
var bee_fx: Node = null
var logistics_fx: Node = null

var _crop_sprites: Dictionary = {}
var _wind_accum: float = 0.0
var _wind_phase: float = 0.0
## 已长出来的树石：[{cell, kind, node}]，采集/清障时就地删除并记入 WorldObjectManager
var _object_nodes: Array = []
var _terrain_tex: Texture2D = null
const SEASON_TERRAIN := [
	"res://art/terrain_spring.png",
	"res://art/terrain_summer.png",
	"res://art/terrain_autumn.png",
	"res://art/terrain_winter.png",
]
var _soil_tex: Texture2D = preload("res://art/soil.png")
var _orchard_nodes: Dictionary = {}   # "x,y" -> Sprite2D，果园里的果树/灌木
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
	_build_scene_props()
	_build_crop_sprites()
	_build_scene_decor()
	var land_layer := LAND_OVERLAY.new()
	land_layer.name = "LandOverlay"
	add_child(land_layer)
	move_child(land_layer, entities.get_index())
	# 温室玻璃罩：只读 SoilManager.greenhouse_rect，建好/读档后自动重绘
	var greenhouse_layer := GREENHOUSE_OVERLAY.new()
	greenhouse_layer.name = "GreenhouseOverlay"
	add_child(greenhouse_layer)
	move_child(greenhouse_layer, entities.get_index())
	_debug_map_dump()

	SoilManager.cell_changed.connect(_on_cell_changed)
	# 买下新的农田地块时土壤格是成片加进来的，逐格信号不够用，要整体重绘一次
	SoilManager.farm_built.connect(refresh_all_visuals)
	# 果园：种下/采完/清株都只影响一格，按格增量刷新，不整屏重绘
	OrchardManager.orchard_changed.connect(_on_orchard_changed)
	TimeManager.day_started.connect(func(_d: int) -> void: sync_orchard())
	sync_orchard()
	CropManager.crop_stage_changed.connect(_on_crop_stage_changed)
	TimeManager.season_started.connect(_on_season_started)
	if not LandService.land_changed.is_connected(_on_land_changed):
		LandService.land_changed.connect(_on_land_changed)
	light = CanvasModulate.new()
	light.name = "DayNight"
	add_child(light)
	weather_visual = WEATHER_VISUAL.new()
	weather_visual.name = "WeatherVisual"
	add_child(weather_visual)
	WorldManager.farm_world = self
	GameManager.world = self
	set_process(true)


## 室外环境光：纯函数，便于测试与调参。
## 白天保持纯白（不再叠灰蓝，避免整屏发闷）；清晨/傍晚用暖色过渡，夜里才偏冷蓝。
## weather 传 -1 时退回旧行为（只看 raining），传具体天气则按阴/雨/雷分层压暗。
static func ambient_light_color(hour: float, raining: bool, weather: int = -1) -> Color:
	var day := Color(1, 1, 1)
	var warm := Color(1.0, 0.86, 0.72)   # 晨昏暖光
	var night := Color(0.46, 0.52, 0.74)
	var c := day
	if hour < 4.5:
		c = night
	elif hour < 5.5:
		c = night.lerp(warm, hour - 4.5)
	elif hour < 7.0:
		c = warm.lerp(day, (hour - 5.5) / 1.5)
	elif hour < 18.5:
		c = day
	elif hour < 20.0:
		c = day.lerp(warm, (hour - 18.5) / 1.5)
	elif hour < 22.0:
		c = warm.lerp(night, (hour - 20.0) / 2.0)
	else:
		c = night
	if weather < 0:
		if raining:
			c = c.darkened(0.05)
		return c
	match int(weather):
		WeatherManager.Kind.CLOUDY:
			c = c.darkened(0.06)
		WeatherManager.Kind.RAIN:
			c = c.darkened(0.08)
		WeatherManager.Kind.STORM:
			c = c.darkened(0.14)
	return c


func _process(_delta: float) -> void:
	if light == null:
		return
	var hour := TimeManager.get_hour_float()
	light.color = ambient_light_color(hour, WeatherManager.is_raining(),
		int(WeatherManager.weather))
	if scene_decor != null:
		scene_decor.call("update_night", hour)
	_apply_wind_visual(_delta)


## 风：只动装饰与作物贴图的偏移，不动碰撞、不动逻辑坐标。
## 每 0.12 秒更新一次，避免亚像素抖动把像素边缘搅糊。
func _apply_wind_visual(delta: float) -> void:
	if weather_visual == null:
		return
	var strength := float(weather_visual.call("wind_strength_now"))
	_wind_accum += delta
	if _wind_accum < 0.12:
		return
	_wind_accum = 0.0
	_wind_phase += 0.35
	var conf: Dictionary = weather_visual.get("cfg")
	var sway_px: float = float((conf.get("wind", {}) as Dictionary).get("sway_px", 1.0))
	var amp: float = 0.0 if strength < 0.02 else sway_px * clampf(strength * 1.4, 0.0, 1.0)
	var shift: float = roundf(sin(_wind_phase) * amp)
	if decor != null:
		decor.position = Vector2(shift, 0)
	for cell in _crop_sprites.keys():
		var s: Sprite2D = _crop_sprites[cell]
		if s == null or not is_instance_valid(s):
			continue
		var c: Vector2i = cell as Vector2i
		s.offset = Vector2(roundf(sin(_wind_phase + float(c.x) * 0.6) * amp), 0)


# ---------------------------------------------------------------- 构建
func _debug_map_dump() -> void:
	if not OS.get_cmdline_user_args().has("--debug-map"):
		return
	var in_farm := 0
	var cells_seen: Array = []
	for child in entities.get_children():
		if child is StaticBody2D and child.get_child_count() > 0 and child.get_child(0) is Sprite2D:
			var sp: Sprite2D = child.get_child(0)
			if sp.texture == _objs_tex:
				var cell := Vector2i(floor(child.position.x / T), floor(child.position.y / T))
				cells_seen.append(cell)
				if WorldManager.FARM_RECT.has_point(cell):
					in_farm += 1
	print("[map] objects=%d in_farm=%d decor=%d crops=%d soil=%d" % [
		cells_seen.size(), in_farm, decor.get_used_cells().size(),
		_crop_sprites.size(), soil_layer.get_used_cells().size()])
	var kinds := {}
	for cell in cells_seen:
		var k := "farm" if WorldManager.FARM_RECT.has_point(cell) else ("path" if _is_path(cell) else "ok")
		kinds[k] = int(kinds.get(k, 0)) + 1
	print("[map] kinds=%s" % str(kinds))
	var crop_sprites := 0
	for child in entities.get_children():
		if child is Sprite2D and child.texture == _crops_tex:
			crop_sprites += 1
		elif child is Sprite2D and child.texture is AtlasTexture and (child.texture as AtlasTexture).atlas == _crops_tex:
			crop_sprites += 1
	print("[map] crop_sprite_nodes=%d" % crop_sprites)
	var tex_stats := {}
	for child in entities.get_children():
		var key := child.get_class()
		if child is Sprite2D:
			var t: Texture2D = child.texture
			key = "sprite:" + (t.resource_path if t != null else "null")
		elif child is StaticBody2D and child.get_child_count() > 0 and child.get_child(0) is Sprite2D:
			var t2: Texture2D = child.get_child(0).texture
			key = "body:" + (t2.resource_path if t2 != null else "null")
		tex_stats[key] = int(tex_stats.get(key, 0)) + 1
	print("[map] entities=%d stats=%s" % [entities.get_child_count(), str(tex_stats)])
	var holes: Array = []
	for y in range(WorldManager.MAP_H):
		for x in range(WorldManager.MAP_W):
			if terrain.get_cell_source_id(Vector2i(x, y)) == -1:
				holes.append(Vector2i(x, y))
	print("[map] terrain_holes=%d first=%s" % [holes.size(), str(holes.slice(0, 12))])
	var world_root := get_parent()
	for node in world_root.get_children():
		var extra := ""
		if node is Node2D:
			extra = " children=%d" % node.get_child_count()
		print("[map] root_child %s (%s)%s" % [node.name, node.get_class(), extra])
	for lyr in world_root.get_children():
		if lyr is TileMapLayer:
			print("[map] layer %s used=%d tex=%s" % [lyr.name, lyr.get_used_cells().size(),
				lyr.tile_set.get_source(0).texture.resource_path if lyr.tile_set != null and lyr.tile_set.get_source(0) != null else "?"])
	for lyr in [terrain, soil_layer, decor]:
		var src := lyr.tile_set.get_source(0) as TileSetAtlasSource
		var tex: Texture2D = src.texture if src != null else null
		print("[map] layer %s tex=%s size=%s" % [lyr.name, tex.resource_path if tex != null else "null", str(tex.get_size()) if tex != null else "-"])
	for probe in [Vector2i(10, 12), Vector2i(10, 21), Vector2i(10, 22), Vector2i(1, 20), Vector2i(45, 40)]:
		print("[map] %s terrain=%s src=%d soil=%s decor=%s" % [
			str(probe), str(terrain.get_cell_atlas_coords(probe)), terrain.get_cell_source_id(probe),
			str(soil_layer.get_cell_atlas_coords(probe)), str(decor.get_cell_atlas_coords(probe))])
	var c22 := SoilManager.get_cell(Vector2i(10, 22))
	if c22 != null:
		print("[map] soil(10,22) tilled=%s wet=%d crop=%s growth=%.2f" % [
			str(c22.tilled), SoilManager.get_wetness_level(c22), c22.crop_id, c22.growth])


func _make_layers() -> void:
	terrain = TileMapLayer.new()
	terrain.name = "Terrain"
	terrain.tile_set = _make_tile_set(_terrain_tex, 8, TERRAIN_ROWS, TERRAIN_SOLID)
	add_child(terrain)

	soil_layer = TileMapLayer.new()
	soil_layer.name = "Soil"
	soil_layer.tile_set = _make_tile_set(_soil_tex, 6, 3)
	add_child(soil_layer)

	decor = TileMapLayer.new()
	decor.name = "Decor"
	decor.tile_set = _make_tile_set(_terrain_tex, 8, TERRAIN_ROWS)
	decor.z_index = 1
	add_child(decor)

	entities = Node2D.new()
	entities.name = "Entities"
	entities.y_sort_enabled = true
	add_child(entities)
	# v1.42.0：蜂箱上空的蜜蜂。纯表现节点，没有蜂箱时自己不画东西
	bee_fx = BEE_FX.new()
	bee_fx.name = "BeeFx"
	entities.add_child(bee_fx)
	logistics_fx = LOGISTICS_FX.new()
	logistics_fx.name = "LogisticsFx"
	entities.add_child(logistics_fx)
	# v1.47.0：葡萄架与藤蔓。纯表现节点，没有葡萄园时自己不画东西
	var vfx := VINEYARD_FX.new()
	vfx.name = "VineyardFx"
	entities.add_child(vfx)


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
	var border := Rect2i(WorldManager.FARM_RECT.position - Vector2i(1, 1), WorldManager.FARM_RECT.size + Vector2i(2, 2))
	# 只铺农田外沿一圈土路，田内保持草皮（未开垦 = 完整草地，翻耕后才有土垄）
	if border.has_point(cell) and not WorldManager.FARM_RECT.has_point(cell):
		return T_PATH
	return _grass_tile(cell)


func _near_water(cell: Vector2i, r: int) -> bool:
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			if _is_water(Vector2i(cell.x + dx, cell.y + dy)):
				return true
	return false


## 草地变体：按区域（林地内部 / 水岸 / 农田周边 / 开阔地）叠加平滑噪声选瓦片
## 目的：块状过渡而不是棋盘格，同一区域有 3 种以上变体，避免重复贴图
func _grass_tile(cell: Vector2i) -> Vector2i:
	var t := 0.5
	if WorldManager.FARM_RECT.has_point(cell):
		# 农田未开垦处保持干净草皮：平滑噪声在明亮草皮间过渡，不出现棋盘格
		t = _grass_noise(cell, 0.9)
		return GRASS_FIELD[int(t * float(GRASS_FIELD.size()))]
	if _is_forest(cell):
		var f := absi(cell.x * 5 + cell.y * 7) % 3
		if f == 0:
			return T_GRASS_FOREST_FLOOR
		return T_FOREST_A if f == 1 else T_FOREST_B
	if _near_water(cell, 2):
		return T_GRASS_BRIGHT
	t = _grass_noise(cell, 1.0)
	return GRASS_OPEN[int(t * float(GRASS_OPEN.size()))]


## 平滑噪声（三次不同频率的正弦叠加）：保证同类草皮连片，而不是逐格随机
func _grass_noise(cell: Vector2i, scale: float) -> float:
	var v := (sin(float(cell.x) * 0.31 * scale) + cos(float(cell.y) * 0.27 * scale)
		+ sin(float(cell.x + cell.y) * 0.13 * scale)) / 3.0
	return clampf(v * 0.5 + 0.5, 0.0, 0.999)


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
	# 主路：西侧南北向 + 中间东西向；P1 扩图后分别接到南坡与东岸地块。
	var vertical := cell.x >= 4 and cell.x <= 5 and cell.y >= 7 and cell.y <= 58
	var horizontal := cell.y >= 24 and cell.y <= 25 and cell.x >= 4 and cell.x <= 53
	var east_link := cell.x == 53 and cell.y >= 10 and cell.y <= 40
	# v1.65.0：过桥后向东的村道。以前路到 53 就断，54 格草皮一踩就传送，
	# 入口很突兀；现在把路铺到地图边缘 58，玩家沿路走完这段才进村镇。
	var town_approach := cell.x >= 54 and cell.x <= 58 and cell.y >= 24 and cell.y <= 25
	return vertical or horizontal or east_link or town_approach


func _is_forest(cell: Vector2i) -> bool:
	var top_right := cell.x >= 34 and cell.y <= 8
	var bottom_left := cell.x <= 8 and cell.y >= 31
	var bottom_right := cell.x >= 54 and cell.y >= 29
	return top_right or bottom_left or bottom_right


## 花草装饰不再贴在地表瓦片上（那样像贴纸），改为 y-sort 的独立精灵
const DECOR_VARIANTS := [18, 18, 19, 20, 18, 19, 21]


func _build_decor() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = DECOR_SEED
	for cell in plan_decor():
		var spr := Sprite2D.new()
		spr.texture = _objs_tex
		spr.region_enabled = true
		spr.region_rect = obj_region(int(DECOR_VARIANTS[rng.randi() % DECOR_VARIANTS.size()]))
		spr.centered = true
		spr.position = WorldManager.cell_bottom_center(cell) + Vector2(0, -OBJ_CELL * 0.5)
		entities.add_child(spr)


## 装饰布局：区域中心 + 距离衰减成簇 + 最小间距，避开农田/道路/水系/建筑与出生点
## 纯计算函数，布局测试直接调用它，不依赖节点
func plan_decor() -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = DECOR_SEED
	var out: Array = []
	for center in _decor_centers(rng):
		var n := rng.randi_range(2, 4)
		for i in n:
			if out.size() >= DECOR_TARGET:
				return out
			var r := rng.randf_range(1.0, 3.0)
			var ang := rng.randf() * TAU
			var cell := Vector2i(center.x + int(round(cos(ang) * r)), center.y + int(round(sin(ang) * r)))
			if not _decor_ok(cell, out):
				continue
			out.append(cell)
	return out


## 装饰簇中心：河岸草花 / 农田外围 / 林缘与开阔地
func _decor_centers(rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	for y in range(4, WorldManager.MAP_H - 2, 5):
		out.append(Vector2i(_river_center(y) - rng.randi_range(2, 4), y))
	var fr := WorldManager.FARM_RECT
	for x in range(fr.position.x - 2, fr.position.x + fr.size.x + 3, 7):
		out.append(Vector2i(x, fr.position.y - 3))
		out.append(Vector2i(x, fr.position.y + fr.size.y + 2))
	for i in 12:
		out.append(Vector2i(rng.randi_range(9, 44), rng.randi_range(9, 44)))
	return out


func _decor_ok(cell: Vector2i, used: Array) -> bool:
	if not WorldManager.is_inside_map(cell):
		return false
	if _is_water(cell) or _is_path(cell) or _is_bank(cell) or _is_bridge(cell):
		return false
	if WorldManager.FARM_RECT.has_point(cell):
		return false
	for fp in BuildingManager.all_footprints():
		var fp2 := Rect2i(fp.position - Vector2i(1, 1), fp.size + Vector2i(2, 2))
		if fp2.has_point(cell):
			return false
	if cell.distance_to(WorldManager.SPAWN_CELL) < 2.0:
		return false
	for other in used:
		if cell.distance_to(other) < float(DECOR_MIN_GAP):
			return false
	return true


func _build_objects() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = OBJ_SEED
	_object_nodes.clear()
	for item in plan_objects():
		var cell: Vector2i = item["cell"]
		# 上辈子已经清掉的树石不再长回来
		if WorldObjectManager.is_cleared(cell):
			continue
		_add_object(cell, int(item["kind"]), rng)


## 当前地图上还活着的树石（供施工占用校验与清障使用）
func live_objects() -> Array:
	var out: Array = []
	for e in _object_nodes:
		var d: Dictionary = e
		out.append({"cell": d["cell"], "kind": int(d["kind"])})
	return out


## 玩家附近最近的可交互树石；没有就返回空字典
func nearest_object(pos: Vector2, max_dist: float = 56.0) -> Dictionary:
	var best: Dictionary = {}
	var best_d := max_dist
	for e in _object_nodes:
		var d: Dictionary = e
		var node: Node2D = d["node"]
		if not is_instance_valid(node):
			continue
		var dist: float = node.global_position.distance_to(pos)
		if dist < best_d:
			best_d = dist
			best = d
	if best.is_empty():
		return {}
	var harvestable := WorldObjectManager.is_harvestable(int(best["kind"]))
	return {
		"cell": best["cell"],
		"kind": int(best["kind"]),
		"node": best["node"],
		"distance": best_d,
		"prompt": WorldObjectManager.prompt_for(int(best["kind"])) if harvestable else "",
		"harvestable": harvestable,
	}


## 采集一处树石：返回 {ok, item, n, message}，实际入包由调用方负责
func harvest_object(entry: Dictionary) -> Dictionary:
	var cell: Vector2i = entry.get("cell", Vector2i(-1, -1))
	var kind := int(entry.get("kind", -1))
	var loot := WorldObjectManager.loot_for(kind)
	if loot.is_empty():
		if kind == 0 or kind == 1:
			return {"ok": false, "message": "树太大，得在扩建面板里请人清理工地"}
		return {"ok": false, "message": "这东西没什么好收的"}
	var actual := _entry_at(cell)
	if actual.is_empty():
		return {"ok": false, "message": "这里已经清过了"}
	_remove_object_entry(actual)
	WorldObjectManager.mark_cleared(cell)
	return {
		"ok": true,
		"item": String(loot.get("item", "")),
		"n": int(loot.get("n", 1)),
		"message": String(loot.get("verb", "收走")),
	}


## 清障：把矩形内（含外扩一格）的树石一次性清掉，返回清掉的处数
func remove_objects_in(rect: Rect2i) -> int:
	var removed := 0
	var doomed: Array = []
	for e in _object_nodes:
		var d: Dictionary = e
		var cell: Vector2i = d["cell"]
		if rect.has_point(cell):
			doomed.append(d)
	for d in doomed:
		_remove_object_entry(d)
		WorldObjectManager.mark_cleared(d["cell"])
		removed += 1
	return removed


func _entry_at(cell: Vector2i) -> Dictionary:
	for e in _object_nodes:
		var d: Dictionary = e
		if d["cell"] == cell:
			return d
	return {}


func _remove_object_entry(entry: Dictionary) -> void:
	var node: Node = entry.get("node", null)
	if node != null and is_instance_valid(node):
		node.queue_free()
	_object_nodes.erase(entry)


## 物体布局：区域配额 + 最小间距 + 可通行约束，固定 seed 可复现
func plan_objects() -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = OBJ_SEED
	var out: Array = []
	var used: Dictionary = {}
	for spec in OBJECT_REGIONS:
		var region: Rect2i = spec[0]
		var kind := int(spec[1])
		var want := int(spec[2])
		var placed := 0
		var guard := 0
		while placed < want and guard < want * 30:
			guard += 1
			var cell := Vector2i(
				rng.randi_range(region.position.x, region.end.x - 1),
				rng.randi_range(region.position.y, region.end.y - 1))
			if not _can_place(cell, used):
				continue
			out.append({"cell": cell, "kind": kind})
			used[cell] = true
			placed += 1
	return out


## 区域配额：[区域, 物件类型（0大树/1小树/2灌木/3大石/4碎石/5树桩）, 数量]
const OBJECT_REGIONS := [
	[Rect2i(35, 0, 27, 8), 0, 40],
	[Rect2i(0, 31, 8, 15), 0, 28],
	[Rect2i(55, 30, 8, 15), 1, 14],
	[Rect2i(10, 28, 31, 17), 1, 10],
	[Rect2i(10, 1, 24, 9), 1, 7],
	[Rect2i(8, 9, 37, 38), 3, 7],
	[Rect2i(6, 8, 39, 39), 4, 16],
	[Rect2i(6, 8, 39, 39), 2, 22],
	[Rect2i(10, 8, 24, 15), 5, 6],
]


func _try_place(cell: Vector2i, kind: int, rng: RandomNumberGenerator, used: Dictionary) -> bool:
	if not _can_place(cell, used):
		return false
	_add_object(cell, kind, rng)
	used[cell] = true
	return true


func _can_place(cell: Vector2i, used: Dictionary) -> bool:
	if not WorldManager.is_inside_map(cell):
		return false
	if used.has(cell):
		return false
	if _is_water(cell) or _is_path(cell) or _is_bridge(cell) or _is_bank(cell):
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
	for other in used.keys():
		if cell.distance_to(other) < float(OBJ_MIN_GAP):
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
	var base := WorldManager.cell_bottom_center(cell)
	body.position = base

	var variants: Array = OBJ_VARIANTS.get(kind, [kind])
	var v := int(variants[rng.randi() % variants.size()])

	var spr := Sprite2D.new()
	spr.texture = _objs_tex
	spr.region_enabled = true
	spr.region_rect = obj_region(v)
	spr.position = Vector2(0, -OBJ_CELL * 0.5)
	spr.flip_h = rng.randi() % 2 == 0
	body.add_child(spr)

	# 碰撞只按树干/石体，不套整块树冠；灌木与纯装饰不挡路
	var radius := float(OBJ_TRUNK_RADIUS.get(kind, 0.0))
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
	_object_nodes.append({"cell": cell, "kind": kind, "node": body})


# ---------------------------------------------------------------- 果园
## 把 OrchardManager 里的植株画到地图上。
## 果树与灌木都用 objects.png 的现成贴图（1 苹果树 / 8·10 灌木），
## 用缩放和色调区分"小苗 / 结果 / 歇枝"，不额外要美术资源也能一眼看出状态。
func sync_orchard() -> void:
	var live: Dictionary = {}
	for k in OrchardManager.plants.keys():
		var key := String(k)
		live[key] = true
		var cell := _cell_of_key(key)
		var node: Sprite2D = _orchard_nodes.get(key, null)
		if node == null:
			node = Sprite2D.new()
			node.texture = _objs_tex
			node.region_enabled = true
			entities.add_child(node)
			_orchard_nodes[key] = node
		var stage := OrchardManager.stage_of(cell)
		var d := OrchardManager.plant_def(String(OrchardManager.plant_at(cell).get("id", "")))
		node.region_rect = obj_region(int(d.get("variant", 1)))
		node.position = WorldManager.cell_bottom_center(cell) + Vector2(0, -OBJ_CELL * 0.5)
		match stage:
			"young":
				node.scale = Vector2(0.66, 0.66)
				node.modulate = Color(0.74, 0.9, 0.68)
			"fruit":
				node.scale = Vector2.ONE
				node.modulate = Color(1.0, 1.0, 1.0)
			"resting":
				node.scale = Vector2.ONE
				node.modulate = Color(0.88, 0.9, 0.84)
			_:
				node.scale = Vector2.ONE
				node.modulate = Color.WHITE
	# 清掉已经不存在的株
	for key in _orchard_nodes.keys().duplicate():
		if live.has(String(key)):
			continue
		var n = _orchard_nodes[key]
		if n != null and is_instance_valid(n):
			n.queue_free()
		_orchard_nodes.erase(key)


func _on_orchard_changed(_key: String) -> void:
	sync_orchard()


func _cell_of_key(key: String) -> Vector2i:
	var parts := key.split(",")
	if parts.size() != 2:
		return Vector2i(-1, -1)
	return Vector2i(int(parts[0]), int(parts[1]))


## 这格现在站着什么物件（-1 = 空的）。果园种树前要问这一句，
## 否则会把苹果树种进老橡树树冠底下。
func object_kind_at(cell: Vector2i) -> int:
	for e in _object_nodes:
		if (e as Dictionary).get("cell", Vector2i(-1, -1)) == cell:
			return int((e as Dictionary).get("kind", -1))
	return -1


## objects.png 是 6×4 的 64px 大格：树/道具占两格宽，才不会像灌木
func obj_region(variant: int) -> Rect2:
	var col := variant % OBJ_COLS
	var row := int(floor(float(variant) / float(OBJ_COLS)))
	return Rect2(col * OBJ_CELL, row * OBJ_CELL, OBJ_CELL, OBJ_CELL)


## 固定道具：水井、稻草人、木桶、木箱、干草堆、路牌。纯装饰，不参与碰撞与交互。
const PROP_PLACEMENTS := [
	[Vector2i(2, 9), 12],
	[Vector2i(8, 12), 13],
	[Vector2i(6, 23), 17],
	[Vector2i(10, 26), 14],
	[Vector2i(10, 27), 15],
	[Vector2i(34, 10), 15],
	[Vector2i(34, 11), 14],
	[Vector2i(35, 7), 16],
]


## P6 B7：场景细节（果园围栏 / 路灯与夜光 / 畜牧标牌 / 收获装饰）。
## 只挂表现节点，不写存档；换季与买下果园时重算一次。
func _build_scene_decor() -> void:
	if scene_decor == null or not is_instance_valid(scene_decor):
		scene_decor = SCENE_DECOR.new()
		scene_decor.name = "SceneDecor"
		add_child(scene_decor)
	_refresh_scene_decor()


func _orchard_owned() -> bool:
	return bool(LandService.parcel("parcel_east_b").get("owned", false))


func _refresh_scene_decor() -> void:
	if scene_decor == null or entities == null:
		return
	scene_decor.call("build_farm", entities, self, TimeManager.season, _orchard_owned())


func _on_land_changed(_parcel_id: String) -> void:
	_refresh_scene_decor()


func _build_scene_props() -> void:
	for item in PROP_PLACEMENTS:
		var cell: Vector2i = item[0]
		var v := int(item[1])
		if _is_water(cell) or _is_path(cell):
			continue
		var spr := Sprite2D.new()
		spr.texture = _objs_tex
		spr.region_enabled = true
		spr.region_rect = obj_region(v)
		spr.centered = true
		spr.position = WorldManager.cell_bottom_center(cell) + Vector2(0, -OBJ_CELL * 0.5)
		entities.add_child(spr)


## 各类物件的碰撞半径：大树/树桩按树干，大石按石体，小石/灌木/纯装饰不阻挡
const OBJ_TRUNK_RADIUS := {
	0: 5.0,
	1: 4.0,
	3: 7.0,
	4: 4.0,
	5: 5.0,
}


## 供测试/调试查询：该类物件的碰撞半径，0 表示不阻挡
func obj_radius(kind: int) -> float:
	return float(OBJ_TRUNK_RADIUS.get(kind, 0.0))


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
		terrain.tile_set = _make_tile_set(_terrain_tex, 8, TERRAIN_ROWS, TERRAIN_SOLID)
	if decor != null:
		decor.tile_set = _make_tile_set(_terrain_tex, 8, TERRAIN_ROWS)
	_build_terrain()
	_build_decor()
	# 作物跟着季节换色：秋枯黄、冬覆霜
	for cell in _crop_sprites.keys():
		_update_crop_sprite(cell)
	_refresh_scene_decor()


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
	# 未开垦：不铺土垄，直接露出下层草皮（1.0-A：未开垦 = 完整绿色草皮）
	if not c.tilled:
		soil_layer.erase_cell(cell)
		return
	var row := 2
	match c.soil_type:
		"sand": row = 0
		"clay": row = 1
		_: row = 2
	soil_layer.set_cell(cell, 0, Vector2i(SoilManager.get_wetness_level(c), row))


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
	var stage := clampi(CropManager.stage_index(c.growth, def), 0, CROP_ROWS - 1)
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
