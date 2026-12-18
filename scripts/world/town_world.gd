extends Node2D
const LOGISTICS_FX := preload("res://scripts/world/logistics_fx.gd")
## TownWorld —— Alderbrook 村镇室外地图（首期 blockout；64×48 格，32px/格）
##
## 设计依据：《世界地图与区域扩建总规划》§13/§15 分区与入口接驳、
## 《Alderbrook 02》建筑与交互点规范、《Alderbrook 03》服务落点。
##
## 分层与农场一致：Terrain(地形/道路) / Decor(灌木花草) / Entities(y-sort: 建筑、NPC、玩家)
## 与 FarmWorld 的关键差别：
##   - 这里的建筑是「世界资产」，不进 BuildingManager 的玩家资产序列化；
##   - 建筑只提供外观 + 墙体碰撞 + 门口交互锚点，不承担室内逻辑（室内复用 InteriorWorld）；
##   - 所有坐标在本地格坐标系，跨地图只认 map_id + entry_id（由 MapRouter 负责）。
##
## 地图不是「画满的贴图」：地形按规则生成（主街/广场/商业街/工匠街/住宅街），
## 固定 seed 保证同版本同地图可复现，测试可以按坐标断言。

const T := 32
const W := 64
const H := 48
const GEN_SEED := 20261215

# terrain.png 图集坐标（与 FarmWorld 对齐，避免同一项目出现两套地表语言）
const T_GRASS_A := Vector2i(0, 0)
const T_GRASS_B := Vector2i(1, 0)
const T_GRASS_C := Vector2i(2, 0)
const T_DIRT := Vector2i(3, 0)
const T_PATH := Vector2i(4, 0)
const T_FOREST_A := Vector2i(1, 1)
const T_FOREST_B := Vector2i(2, 1)
const T_FLOWER := Vector2i(4, 1)
const T_GRASS_BRIGHT := Vector2i(0, 3)
const T_GRASS_MID := Vector2i(1, 3)
const T_GRASS_SOFT := Vector2i(2, 3)
const T_GRASS_SPARSE := Vector2i(5, 3)

const SEASON_TERRAIN := [
	"res://art/terrain_spring.png",
	"res://art/terrain_summer.png",
	"res://art/terrain_autumn.png",
	"res://art/terrain_winter.png",
]

const FARM_WORLD_SCRIPT := preload("res://scripts/world/farm_world.gd")
const SCENE_DECOR := preload("res://scripts/world/scene_decor.gd")
const TOWN_SHOP_CROWD := preload("res://scripts/world/town_shop_crowd.gd")

## 建筑与公共设施：cell 为左上角格，size 为占地格数，door 为门前站立格（玩家站在这里按 E）
const BUILDINGS := [
	{"id": "bennetts_general_store", "name": "Bennett 杂货铺", "sprite": "res://art/building_shop.png",
		"cell": [46, 16], "size": [4, 3], "door": [47, 19], "interact": "town_enter_shop",
		"building": "shop", "prompt": "进 Bennett 杂货铺（买卖·库存）", "tint": "#ffffff"},
	{"id": "bennetts_annex", "name": "杂货铺货仓", "sprite": "res://art/building_storage.png",
		"cell": [50, 16], "size": [4, 3], "door": [51, 19], "interact": "town_locked",
		"prompt": "货仓门闩着，老板说里面太乱", "tint": "#efe6d8"},
	{"id": "artisan_workshop", "name": "工匠作坊", "sprite": "res://art/building_workshop.png",
		"cell": [8, 28], "size": [5, 4], "door": [10, 32], "interact": "town_enter_workshop",
		"building": "workshop", "prompt": "进工匠作坊（Thomas Cooper）", "tint": "#ffffff"},
	{"id": "briar_and_loaf_bakery", "name": "Briar & Loaf 面包坊", "sprite": "res://art/building_workroom.png",
		"cell": [53, 12], "size": [4, 3], "door": [54, 15], "interact": "town_enter_bakery",
		"prompt": "面包坊还在装修，明天再来看看", "tint": "#f6ddb8"},
	{"id": "fox_and_thistle_inn", "name": "狐狸与蓟旅店", "sprite": "res://art/building_house.png",
		"cell": [55, 18], "size": [5, 4], "door": [57, 22], "interact": "town_enter_inn",
		"prompt": "旅店还没开门（后续版本开放）", "tint": "#dfe6ea"},
	{"id": "community_hall", "name": "社区会堂", "sprite": "res://art/building_warehouse.png",
		"cell": [24, 7], "size": [5, 4], "door": [26, 11], "interact": "town_enter_hall",
		"prompt": "看看会堂门口的公告", "tint": "#e9e2d2"},
	{"id": "community_hall_east_wing", "name": "会堂东翼", "sprite": "res://art/building_house.png",
		"cell": [29, 7], "size": [5, 4], "door": [31, 11], "interact": "town_locked",
		"prompt": "会堂侧门锁着，活动日才开", "tint": "#e9e2d2"},
	{"id": "cottage_north_west", "name": "住宅·北西", "sprite": "res://art/building_house.png",
		"cell": [13, 7], "size": [5, 4], "door": [15, 11], "interact": "town_house_door",
		"prompt": "敲门问问（屋里没人应）", "tint": "#f0e7da"},
	{"id": "cottage_north_east", "name": "住宅·北东", "sprite": "res://art/building_house.png",
		"cell": [38, 7], "size": [5, 4], "door": [40, 11], "interact": "town_house_door",
		"prompt": "敲门问问（屋里没人应）", "tint": "#eae8de"},
	{"id": "cottage_west", "name": "住宅·西街", "sprite": "res://art/building_house.png",
		"cell": [6, 19], "size": [5, 4], "door": [8, 23], "interact": "town_house_door",
		"prompt": "敲门问问（屋里没人应）", "tint": "#f2ece0"},
	{"id": "hearth_and_ladle", "name": "Hearth & Ladle 炉边小馆", "sprite": "res://art/building_town_shop_for_sale.png",
		"cell": [33, 31], "size": [5, 4], "door": [35, 35], "interact": "town_shop_door",
		"prompt": "看看待售的炉边小馆（28,000 金）", "tint": "#ffffff"},
	{"id": "the_cork_and_cask", "name": "橡木塞酒馆 The Cork & Cask", "sprite": "res://art/building_tavern_for_sale.png",
		"cell": [39, 30], "size": [5, 4], "door": [41, 34], "interact": "tavern_door",
		"prompt": "看看炉边巷尽头的旧屋（32,000 金）", "tint": "#ffffff"},
	{"id": "market_service_desk", "name": "市场服务台", "sprite": "res://art/building_storage.png",
		"cell": [30, 14], "size": [4, 3], "door": [31, 17], "interact": "town_service_desk",
		"prompt": "走到市场服务台前（公告·行情·商户）", "tint": "#d9cfae"},
	{"id": "book_stall", "name": "旧书摊 · 麦穗与墨", "sprite": "res://art/building_book_stall.png",
		"cell": [24, 19], "size": [2, 2], "door": [24, 21], "interact": "recipe_books",
		"prompt": "翻翻旧书摊的配方书", "tint": "#ffffff"},
	{"id": "notice_board", "name": "村镇公告栏", "sprite": "res://art/building_orchard_sign.png",
		"cell": [22, 17], "size": [1, 1], "door": [22, 18], "interact": "town_notice_board",
		"prompt": "看公告栏", "tint": "#ffffff"},
	{"id": "market_board", "name": "行情牌", "sprite": "res://art/building_orchard_sign.png",
		"cell": [42, 17], "size": [1, 1], "door": [42, 18], "interact": "town_market_board",
		"prompt": "看行情牌", "tint": "#cfe3f2"},
	{"id": "east_barrier", "name": "东侧路障", "sprite": "res://art/building_land_post.png",
		"cell": [61, 24], "size": [1, 1], "door": [61, 25], "interact": "town_road_closed",
		"prompt": "东边的路还没修通", "tint": "#d8c9a8"},
]

## 村镇常驻 NPC：站位 + 上班时段（世界分钟）。NPC 身份本身仍由 NpcManager 管理。
const TOWN_NPCS := [
	{"npc": "eleanor_whitaker", "cell": [32, 18], "from": 480, "to": 1140},
	{"npc": "miles_harper", "cell": [41, 18], "from": 480, "to": 1140},
	{"npc": "thomas_bennett", "cell": [48, 20], "from": 480, "to": 1140},
]

var terrain: TileMapLayer
var decor: TileMapLayer
var entities: Node2D
var logistics_fx: Node = null
var light: CanvasModulate
var _terrain_tex: Texture2D = null
var _interact_points: Array = []
var _npc_nodes: Array = []
var _stall_node: Node2D = null
var _stall_hour: int = -1
var _solid_rects: Array = []     # 用于测试与备用出生点判定：建筑/边界的占用矩形（格）
var _built := false
var scene_decor: Node = null
var _shop_sprite: Sprite2D = null
var _tavern_sprite: Sprite2D = null
var _shop_crowd: Node = null


func _ready() -> void:
	if not _built:
		build()
	refresh_festival_stall()
	if not TimeManager.day_started.is_connected(_on_day_for_stall):
		TimeManager.day_started.connect(_on_day_for_stall)
	if not TimeManager.minute_advanced.is_connected(_on_minute_for_stall):
		TimeManager.minute_advanced.connect(_on_minute_for_stall)
	if TownShopManager != null and not TownShopManager.shop_changed.is_connected(_on_shop_changed):
		TownShopManager.shop_changed.connect(_on_shop_changed)
	refresh_town_shop_visual()
	if TavernManager != null and not TavernManager.tavern_changed.is_connected(_on_tavern_changed):
		TavernManager.tavern_changed.connect(_on_tavern_changed)
	refresh_tavern_visual()


## 换天必定重算（节庆可能就在今天）
func _on_day_for_stall(_day_index: int) -> void:
	_stall_hour = -1
	refresh_festival_stall()


## 只在整点变化时重算，避免每分钟翻一次交互点
func _on_minute_for_stall(_total: int) -> void:
	var hour := int(TimeManager.total_minutes) / 60
	if hour == _stall_hour:
		return
	_stall_hour = hour
	refresh_festival_stall()


## 节庆摊位：只在节庆当天、开放时段内出现在广场上。
## 收摊后交互点与摊位一起撤掉——"错过了等明年"这件事必须在场景里看得见。
func refresh_festival_stall() -> void:
	var kept: Array = []
	for it in _interact_points:
		if String((it as Dictionary).get("id", "")) != "festival_stall":
			kept.append(it)
	_interact_points = kept
	if is_instance_valid(_stall_node):
		_stall_node.queue_free()
		_stall_node = null
	if not FestivalManager.has_stall_today():
		return
	var d := FestivalManager.today()
	if d.is_empty() or entities == null:
		return
	var cell: Array = d.get("cell", [30, 20])
	var cpos := Vector2i(int(cell[0]), int(cell[1]))
	var pos := WorldManager.cell_to_world(cpos)
	var spr := Node2D.new()
	spr.name = "FestivalStall"
	var tex := load("res://art/building_orchard_sign.png") as Texture2D
	if tex != null:
		var sp := Sprite2D.new()
		sp.texture = tex
		sp.scale = Vector2(2.0, 2.0)
		sp.modulate = Color("#f2cf7a")
		spr.add_child(sp)
	var lb := Label.new()
	lb.text = String(d.get("name", "节庆"))
	lb.position = Vector2(-26, -46)
	lb.add_theme_font_size_override("font_size", 14)
	lb.add_theme_color_override("font_color", Color("#7a4a12"))
	spr.add_child(lb)
	spr.position = pos
	entities.add_child(spr)
	_stall_node = spr
	_interact_points.append({
		"id": "festival_stall",
		"interact": "festival_stall",
		"prompt": "看看%s的长桌" % String(d.get("name", "节庆")),
		"cell": cpos,
		"name": String(d.get("name", "节庆")),
		"building": "",
	})


func build() -> void:
	_built = true
	_terrain_tex = _season_terrain(TimeManager.season)
	_make_layers()
	_build_terrain()
	_build_decor()
	_build_buildings()
	_build_scene_decor()
	_build_crowd()
	_build_bounds()
	_build_interact_points()
	refresh_npcs()
	light = CanvasModulate.new()
	light.name = "DayNight"
	add_child(light)
	_apply_light()
	WorldManager.farm_world = self
	GameManager.world = self
	set_process(true)


func _season_terrain(season: int) -> Texture2D:
	var idx := clampi(season, 0, SEASON_TERRAIN.size() - 1)
	var tex := load(SEASON_TERRAIN[idx]) as Texture2D
	if tex == null:
		tex = load("res://art/terrain.png") as Texture2D
	return tex


# ---------------------------------------------------------------- 图层
func _make_layers() -> void:
	terrain = TileMapLayer.new()
	terrain.name = "Terrain"
	terrain.tile_set = _make_tile_set(_terrain_tex, 8, 4)
	add_child(terrain)

	decor = TileMapLayer.new()
	decor.name = "Decor"
	decor.tile_set = _make_tile_set(_terrain_tex, 8, 4)
	decor.z_index = 1
	add_child(decor)

	entities = Node2D.new()
	entities.name = "Entities"
	entities.y_sort_enabled = true
	add_child(entities)

	# v1.46.0：村镇路段的物流表现——沿炉边巷来回跑的马车 + 村镇侧仓库的等待角标
	logistics_fx = LOGISTICS_FX.new()
	logistics_fx.name = "LogisticsFx"
	logistics_fx.call("configure", "town", 39.2, 16.0, 46.0)
	# 村镇世界层会被路面/装饰 tilemap 压住，这里改挂到独立 CanvasLayer 上用屏幕坐标画
	var fx_layer := CanvasLayer.new()
	fx_layer.name = "LogisticsFxLayer"
	fx_layer.layer = 2
	add_child(fx_layer)
	logistics_fx.set("screen_space", true)
	fx_layer.add_child(logistics_fx)


func _make_tile_set(tex: Texture2D, cols: int, rows: int) -> TileSet:
	var ts := TileSet.new()
	ts.tile_size = Vector2i(T, T)
	var src := TileSetAtlasSource.new()
	src.texture = tex
	src.texture_region_size = Vector2i(T, T)
	for y in rows:
		for x in cols:
			src.create_tile(Vector2i(x, y))
	ts.add_source(src, 0)
	return ts


# ---------------------------------------------------------------- 地形规则
func in_main_street(c: Vector2i) -> bool:
	return c.y >= 23 and c.y <= 25 and c.x >= 0 and c.x <= 60


func in_west_lane(c: Vector2i) -> bool:
	return c.x <= 2 and c.y >= 23 and c.y <= 25


func in_square(c: Vector2i) -> bool:
	return c.x >= 20 and c.x <= 44 and c.y >= 13 and c.y <= 22


func in_commercial(c: Vector2i) -> bool:
	return c.x >= 45 and c.x <= 60 and c.y >= 15 and c.y <= 22


func in_artisan_lane(c: Vector2i) -> bool:
	return c.x >= 5 and c.x <= 17 and c.y >= 32 and c.y <= 37


func in_artisan_link(c: Vector2i) -> bool:
	return c.x >= 11 and c.x <= 12 and c.y >= 26 and c.y <= 37


func in_res_vertical(c: Vector2i) -> bool:
	return c.x >= 18 and c.x <= 19 and c.y >= 6 and c.y <= 23


func in_res_horizontal(c: Vector2i) -> bool:
	return c.x >= 6 and c.x <= 43 and c.y >= 11 and c.y <= 12


## v1.35.0：炉边巷——从工匠街东延到炉边小馆门前，让小馆临街营业。
func in_hearth_lane(c: Vector2i) -> bool:
	return c.x >= 11 and c.x <= 44 and c.y >= 36 and c.y <= 37


func is_plaza(c: Vector2i) -> bool:
	return in_square(c) or in_commercial(c)


func is_road(c: Vector2i) -> bool:
	return in_main_street(c) or in_artisan_lane(c) or in_artisan_link(c) \
		or in_res_vertical(c) or in_res_horizontal(c) or in_hearth_lane(c)


## 是否可通行（供备用出生点与测试使用；建筑另算）
func is_walkable(c: Vector2i) -> bool:
	if c.x < 0 or c.y < 0 or c.x >= W or c.y >= H:
		return false
	if building_at(c) != "":
		return false
	return true


func building_at(c: Vector2i) -> String:
	for b in BUILDINGS:
		var cell: Array = (b as Dictionary)["cell"]
		var sz: Array = (b as Dictionary)["size"]
		var x0 := int(cell[0])
		var y0 := int(cell[1])
		var w := int(sz[0])
		var h := int(sz[1])
		if c.x >= x0 and c.x < x0 + w and c.y >= y0 and c.y < y0 + h:
			return String((b as Dictionary)["id"])
	return ""


func _build_terrain() -> void:
	for y in H:
		for x in W:
			var c := Vector2i(x, y)
			terrain.set_cell(c, 0, _terrain_coords(c))


func _terrain_coords(c: Vector2i) -> Vector2i:
	if is_plaza(c):
		# 广场用鹅卵石质感：土色与路面交替，避免整片死板
		var h := _hash(c)
		return T_DIRT if h % 3 == 0 else T_PATH
	if is_road(c):
		return T_PATH
	# 草地：三档色差按固定 hash 混合，同版本可复现
	var h2 := _hash(c)
	if h2 % 11 == 0:
		return T_FLOWER
	if h2 % 7 == 0:
		return T_GRASS_BRIGHT
	if h2 % 5 == 0:
		return T_GRASS_MID
	if h2 % 13 == 0:
		return T_GRASS_SPARSE
	return T_GRASS_A if h2 % 2 == 0 else T_GRASS_B


func _hash(c: Vector2i) -> int:
	var n := (c.x * 73856093) ^ (c.y * 19349663) ^ GEN_SEED
	return absi(n)


func _build_decor() -> void:
	# 只在「不挡路」的外围与广场角落摆灌木：道路与门前 2 格保持空
	var rng := RandomNumberGenerator.new()
	rng.seed = GEN_SEED
	var placed := 0
	for y in H:
		for x in W:
			var c := Vector2i(x, y)
			if is_road(c) or is_plaza(c):
				continue
			if building_at(c) != "":
				continue
			if _near_walkway(c, 2):
				continue
			if rng.randf() > 0.055:
				continue
			decor.set_cell(c, 0, T_FOREST_A if placed % 2 == 0 else T_FOREST_B)
			placed += 1
	# 广场四角固定摆两丛，给中心留出活动空地
	for c in [Vector2i(21, 14), Vector2i(43, 21), Vector2i(21, 21), Vector2i(43, 14)]:
		if building_at(c) == "":
			decor.set_cell(c, 0, T_FOREST_B)


func _near_walkway(c: Vector2i, r: int) -> bool:
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var n := c + Vector2i(dx, dy)
			if is_road(n) or is_plaza(n):
				return true
	return false


# ---------------------------------------------------------------- 建筑外观 + 碰撞
## P6 B7：村镇场景细节（路灯与夜窗暖光、收获装饰、畜牧标牌）。
func _build_scene_decor() -> void:
	if scene_decor == null or not is_instance_valid(scene_decor):
		scene_decor = SCENE_DECOR.new()
		scene_decor.name = "SceneDecor"
		add_child(scene_decor)
	scene_decor.call("build_town", entities, self, BUILDINGS)


## v1.39.0：小馆客流表现。节点挂在世界根下，顾客 Sprite 直接挂 Entities 参与 y-sort。
func _build_crowd() -> void:
	if _shop_crowd == null or not is_instance_valid(_shop_crowd):
		_shop_crowd = TOWN_SHOP_CROWD.new()
		_shop_crowd.name = "ShopCrowd"
		_shop_crowd.call("attach_to", entities)
		add_child(_shop_crowd)


func shop_crowd() -> Node:
	return _shop_crowd


func _build_buildings() -> void:
	for raw in BUILDINGS:
		var b: Dictionary = raw
		var cell: Array = b["cell"]
		var sz: Array = b["size"]
		var w := int(sz[0])
		var h := int(sz[1])
		var px := Vector2(int(cell[0]) * T + w * T * 0.5, int(cell[1]) * T + h * T)
		var node := Node2D.new()
		node.name = "B_%s" % String(b["id"])
		node.position = px
		if bool(b.has("building")):
			node.set_meta("building", String(b["building"]))
		entities.add_child(node)

		# 落影压住立面底部，避免建筑像贴纸
		var shadow := Sprite2D.new()
		var stex := load("res://art/shadow_building.png") as Texture2D
		if stex != null:
			shadow.texture = stex
			shadow.position = Vector2(0, -6)
			shadow.scale = Vector2(float(w * T) / 128.0 * 1.1, float(h * T) / 48.0 * 0.55)
			shadow.modulate = Color(1, 1, 1, 0.75)
			node.add_child(shadow)

		var spr := Sprite2D.new()
		var tex := load(String(b["sprite"])) as Texture2D
		spr.texture = tex
		spr.centered = true
		spr.position = Vector2(0, -h * T * 0.5)
		var tint := Color(String(b.get("tint", "#ffffff")))
		spr.modulate = tint
		node.add_child(spr)
		if String(b["id"]) == "hearth_and_ladle":
			_shop_sprite = spr
		if String(b["id"]) == "the_cork_and_cask":
			_tavern_sprite = spr

		# 墙体碰撞：只覆盖建筑主体（上 70%），门口一格留空，避免「贴着墙进不去」
		var body := StaticBody2D.new()
		body.name = "Solid"
		body.collision_layer = 1
		body.collision_mask = 0
		var shape := CollisionShape2D.new()
		var rect := RectangleShape2D.new()
		var solid_h := float(h * T) * 0.72
		rect.size = Vector2(float(w * T) - 6.0, solid_h)
		shape.shape = rect
		shape.position = Vector2(0, -solid_h * 0.5 - float(h * T) * 0.04)
		body.add_child(shape)
		node.add_child(body)

		_solid_rects.append({"id": String(b["id"]), "rect": Rect2i(int(cell[0]), int(cell[1]), w, h)})


func _build_bounds() -> void:
	# 四周边界：厚度 1 格，画在实体层内但不可见。没有它玩家能一路走出地图看到虚空。
	var walls := [
		Rect2i(-1, -1, W + 2, 1),
		Rect2i(-1, H, W + 2, 1),
		Rect2i(-1, -1, 1, H + 2),
		Rect2i(W, -1, 1, H + 2),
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


# ---------------------------------------------------------------- 交互点
func _build_interact_points() -> void:
	_interact_points.clear()
	for raw in BUILDINGS:
		var b: Dictionary = raw
		var door: Array = b["door"]
		_interact_points.append({
			"id": String(b["id"]),
			"interact": String(b["interact"]),
			"prompt": String(b["prompt"]),
			"cell": Vector2i(int(door[0]), int(door[1])),
			"name": String(b["name"]),
			"building": String(b.get("building", "")),
		})
	# 公告栏/行情牌并排的「读板」点，服务台再补一个总入口
	_interact_points.append({
		"id": "town_entry_sign", "interact": "town_entry_sign", "prompt": "看村口路牌",
		"cell": Vector2i(3, 22), "name": "村口路牌", "building": "",
	})


## 最近的可交互目标：门口格距玩家 1.2 格内即为可交互（与农场建筑同一口径）
func get_nearest_interactable(pos: Vector2) -> Dictionary:
	var cell := Vector2i(int(floor(pos.x / float(T))), int(floor(pos.y / float(T))))
	var best: Dictionary = {}
	var best_d := 1.6
	for it in _interact_points:
		var p: Dictionary = it
		var cc: Vector2i = p["cell"]
		var d := Vector2(cc).distance_to(Vector2(cell))
		if d <= best_d:
			best_d = d
			best = p.duplicate(true)
	if best.is_empty():
		return {}
	best["distance"] = best_d
	best["position"] = WorldManager.cell_to_world(Vector2i(best["cell"]))
	return best


## 玩家会调用 world.nearest_object()：村镇首期没有可采集树石，返回空让逻辑跳过
func nearest_object(_pos: Vector2) -> Dictionary:
	return {}


func interact_points() -> Array:
	return _interact_points.duplicate(true)


func solid_rects() -> Array:
	return _solid_rects.duplicate(true)


# ---------------------------------------------------------------- NPC
func refresh_npcs() -> void:
	# 先摘掉上一轮的全部 NPC 交互点，避免同一 NPC 在反复刷新后堆出多个可点目标
	var kept: Array = []
	for it in _interact_points:
		if String((it as Dictionary).get("interact", "")) != "town_npc":
			kept.append(it)
	_interact_points = kept
	for n in _npc_nodes:
		if is_instance_valid(n):
			n.queue_free()
	_npc_nodes.clear()
	if entities == null:
		return
	for raw in TOWN_NPCS:
		var t: Dictionary = raw
		var npc_id := String(t["npc"])
		if not NpcManager.town_present(npc_id):
			continue
		var cell: Array = t["cell"]
		var pos := WorldManager.cell_to_world(Vector2i(int(cell[0]), int(cell[1])))
		var spr := _make_npc_sprite(npc_id, pos)
		if spr != null:
			_npc_nodes.append(spr)
			entities.add_child(spr)
			# NPC 站位不生成碰撞：村镇街道窄，挡路比可穿过更糟
			_interact_points.append({
				"id": "%s_talk" % npc_id,
				"interact": "town_npc",
				"npc": npc_id,
				"prompt": "和%s说话" % NpcManager.display_name(npc_id),
				"cell": Vector2i(int(cell[0]), int(cell[1])),
				"name": NpcManager.display_name(npc_id),
				"building": "",
			})


func _make_npc_sprite(npc_id: String, pos: Vector2) -> Node2D:
	var key := String(NpcManager.sprite_of(npc_id))
	if key != "":
		# P6：三名常驻 NPC 已有专属 32×32 独立贴图（art/<key>.png），直接整张画，不走图集
		var direct := "res://art/%s.png" % key
		if ResourceLoader.exists(direct):
			var tex := load(direct) as Texture2D
			if tex != null:
				var own := Sprite2D.new()
				own.name = "NPC_%s" % npc_id
				own.texture = tex
				own.position = pos + Vector2(0, -6)
				own.set_meta("npc_id", npc_id)
				return own
	# 回退：农场 NPC 的帧还在 art/interior.png 图集里，坐标是像素坐标（interior.json: name -> [x, y]），
	# 以前这里误乘了 T，region 跑到 384×288 图集之外，NPC 实际取不到图。
	var atlas := load("res://art/interior.png") as Texture2D
	var frames: Dictionary = {}
	var f := FileAccess.open("res://art/interior.json", FileAccess.READ)
	if f != null:
		var parsed: Variant = JSON.parse_string(f.get_as_text())
		f.close()
		if parsed is Dictionary:
			frames = parsed
	if not frames.has(key):
		var fallback := {"eleanor_whitaker": "npc_shop_clerk_xuhe",
			"miles_harper": "npc_dad", "thomas_bennett": "npc_artisan"}
		key = String(fallback.get(npc_id, "npc_dad"))
	if not frames.has(key):
		return null
	var spr := Sprite2D.new()
	spr.name = "NPC_%s" % npc_id
	spr.texture = atlas
	spr.region_enabled = true
	var rc: Array = frames[key]
	spr.region_rect = Rect2(float(int(rc[0])), float(int(rc[1])), float(T), float(T))
	spr.position = pos + Vector2(0, -6)
	spr.set_meta("npc_id", npc_id)
	return spr

func npc_nodes() -> Array:
	return _npc_nodes.duplicate()


# ---------------------------------------------------------------- 环境光
## v1.35.0：炉边小馆随购买状态切换外观与门口提示（未购=挂着待售牌子的旧屋，已购=亮灯营业小馆）
func refresh_town_shop_visual() -> void:
	if TownShopManager == null:
		return
	var is_owned := TownShopManager.is_owned()
	if _shop_sprite != null and is_instance_valid(_shop_sprite):
		var path := "res://art/building_town_shop_open.png" if is_owned else "res://art/building_town_shop_for_sale.png"
		var tex := load(path) as Texture2D
		if tex != null:
			_shop_sprite.texture = tex
		_shop_sprite.modulate = Color("#ffffff") if is_owned else Color(0.95, 0.95, 0.95, 1.0)
	for it in _interact_points:
		var p: Dictionary = it
		if String(p.get("id", "")) == "hearth_and_ladle":
			p["prompt"] = "进 Hearth & Ladle 炉边小馆" if is_owned else "看看待售的炉边小馆（28,000 金）"
			p["name"] = String(p.get("name", "Hearth & Ladle 炉边小馆"))


func _on_shop_changed() -> void:
	refresh_town_shop_visual()


## v1.51.0：酒馆随买屋/装修状态换外观与门口提示（未购=钉窗待售旧屋，装修后=亮灯开业）
func refresh_tavern_visual() -> void:
	if TavernManager == null:
		return
	var opened := TavernManager.can_open()
	var bought := TavernManager.is_owned()
	if _tavern_sprite != null and is_instance_valid(_tavern_sprite):
		var path := "res://art/building_tavern_open.png" if opened else "res://art/building_tavern_for_sale.png"
		var tex := load(path) as Texture2D
		if tex != null:
			_tavern_sprite.texture = tex
		_tavern_sprite.modulate = Color("#ffffff") if opened else Color(0.95, 0.95, 0.95, 1.0)
	for it in _interact_points:
		var p: Dictionary = it
		if String(p.get("id", "")) != "the_cork_and_cask":
			continue
		if opened:
			p["prompt"] = "进橡木塞酒馆（开门营业）"
		elif bought:
			p["prompt"] = "装修酒馆（6,000 金）"
		else:
			p["prompt"] = "看看炉边巷尽头的旧屋（32,000 金）"


func _on_tavern_changed() -> void:
	refresh_tavern_visual()


func _apply_light() -> void:
	if light == null:
		return
	var hour := TimeManager.get_hour_float()
	light.color = FARM_WORLD_SCRIPT.ambient_light_color(hour,
		WeatherManager.is_raining(), int(WeatherManager.weather))
	if scene_decor != null:
		scene_decor.call("update_night", hour)


func _process(_delta: float) -> void:
	_apply_light()


## 读档/切季后的整体刷新（SaveManager 读档会 call_deferred 这个方法名）
func refresh_all_visuals() -> void:
	refresh_npcs()
	_apply_light()


func size_px() -> Vector2:
	return Vector2(W * T, H * T)