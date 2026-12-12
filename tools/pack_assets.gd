extends SceneTree
## 正式素材打包器：把 assets/packs 下的 16×16 素材合成游戏使用的图集
## 输出到 res://art/ 的布局与 tools/gen_assets.gd 完全一致（32px 网格），
## 因此 farm_world.gd / ui_manager.gd / player.gd 的图集坐标无需改动。
##
## 素材来源（本地放置，不入库：授权禁止再分发素材文件本身）：
##   assets/packs/core      农场核心素材
##   assets/packs/seasons   农场季节（四季地形各出一张图集）
##   assets/packs/orchard   农场果园扩展素材
##   assets/packs/forest    森林乡村
##   assets/packs/house     房屋室内素材（合成 interior.png + interior.json，房间数据见 data/interiors.json）
##
## 运行：godot --headless --path <project> -s tools/pack_assets.gd

const PACK := "res://assets/packs/"
const OUT := "res://art/"

const S := 2      # 16px 素材放大倍数（TILE=32）
const U := 16     # 素材基础格
const T := 32     # 输出格

var _missing: Array = []


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_pack_terrain()
	_pack_soil()
	_pack_crops()
	_pack_objects()
	_pack_player()
	_pack_icons()
	_pack_buildings()
	_pack_interior()
	if _missing.is_empty():
		print("[pack] 完成：四季地形 4 张 + 土壤/作物/物件/角色/图标 + 3 张建筑图 + 室内图集已写入 res://art")
	else:
		printerr("[pack] 完成但有 %d 个素材缺失，跳过项已留空：" % _missing.size())
		for m in _missing:
			printerr("    - ", m)
	quit()


# ---------------------------------------------------------------- 基础工具
func load_png(rel: String) -> Image:
	var path := PACK + rel
	if not FileAccess.file_exists(path):
		_missing.append(rel)
		return null
	var im := Image.new()
	if im.load(ProjectSettings.globalize_path(path)) != OK:
		_missing.append(rel + "（读取失败）")
		return null
	if im.get_format() != Image.FORMAT_RGBA8:
		im.convert(Image.FORMAT_RGBA8)
	return im


func canvas(w: int, h: int) -> Image:
	var im := Image.create(w, h, false, Image.FORMAT_RGBA8)
	im.fill(Color(0, 0, 0, 0))
	return im


func up(im: Image, tint: Color = Color(1, 1, 1, 1)) -> Image:
	var o := im.duplicate() as Image
	if o.get_width() != U * S:
		o.resize(o.get_width() * S, o.get_height() * S, Image.INTERPOLATE_NEAREST)
	if tint != Color(1, 1, 1, 1):
		_tint(o, tint)
	return o


func _tint(im: Image, t: Color) -> void:
	for y in im.get_height():
		for x in im.get_width():
			var c := im.get_pixel(x, y)
			if c.a <= 0.01:
				continue
			im.set_pixel(x, y, Color(clampf(c.r * t.r, 0, 1), clampf(c.g * t.g, 0, 1), clampf(c.b * t.b, 0, 1), c.a))


func place(dst: Image, im: Image, x: int, y: int) -> void:
	if im == null:
		return
	dst.blend_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(x, y))


## 按「素材单位」平铺填充一块区域：ux,uy,uw,uh 单位是 16px 素材格
func fill(dst: Image, rel: String, ux: int, uy: int, uw: int, uh: int, tint: Color = Color(1, 1, 1, 1)) -> void:
	var im := load_png(rel)
	if im == null:
		return
	var big := up(im, tint)
	for j in uh:
		for i in uw:
			place(dst, big, (ux + i) * U * S, (uy + j) * U * S)


func put(dst: Image, rel: String, ux: int, uy: int, tint: Color = Color(1, 1, 1, 1)) -> void:
	var im := load_png(rel)
	if im == null:
		return
	place(dst, up(im, tint), ux * U * S, uy * U * S)


## 底图 + 透明贴花叠合成一块不透明瓦片（用于「草皮上开小花」这类地表变体）
func overlay_tile(dst: Image, base_rel: String, over_rel: String, ux: int, uy: int, tint: Color = Color(1, 1, 1, 1)) -> void:
	var base := load_png(base_rel)
	if base == null:
		return
	var tile := up(base, tint)
	var over := load_png(over_rel)
	if over != null:
		var big := up(over)
		tile.blend_rect(big, Rect2i(Vector2i.ZERO, big.get_size()), Vector2i.ZERO)
	place(dst, tile, ux * T, uy * T)


func blend(a: Image, b: Image, t: float) -> Image:
	var o := a.duplicate() as Image
	for y in o.get_height():
		for x in o.get_width():
			o.set_pixel(x, y, a.get_pixel(x, y).lerp(b.get_pixel(x, y), t))
	return o


func save(im: Image, name: String) -> void:
	if im.save_png(OUT + name) != OK:
		printerr("[pack] 写入失败: ", name)


# ---------------------------------------------------------------- 1 地形 8×3
## 每个季节一张图集：terrain_spring / summer / autumn / winter.png
## 四张布局完全一致（行 0-1 地块、行 2 河岸过渡），farm_world 换季只换纹理，坐标不变。
const SEASON_KEYS := ["spring", "summer", "autumn", "winter"]


func _pack_terrain() -> void:
	for key in SEASON_KEYS:
		_pack_terrain_season(String(key), "terrain_%s.png" % key)
	# 兼容旧引用：terrain.png 固定用春季
	_pack_terrain_season("spring", "terrain.png")


func _pack_terrain_season(season: String, out_name: String) -> void:
	var sd := "seasons/native/%s/" % season
	var im := canvas(8 * T, 4 * T)
	# 第一行：草地 ×3 / 泥土 / 土路 / 水面 ×2 / 河滩（草地整体提亮，1.0-A 要「明亮鲜活」）
	put(im, sd + "grass_1.png", 0, 0, Color(1.08, 1.07, 1.0))
	put(im, sd + "grass_2.png", 1, 0, Color(1.04, 1.05, 0.99))
	put(im, sd + "grass_3.png", 2, 0, Color(0.99, 1.0, 0.97))
	put(im, "orchard/native/floors/dirt.png", 3, 0)
	put(im, sd + "dirt_path.png", 4, 0)
	put(im, "forest/native/terrain/water_1.png", 5, 0)
	put(im, "forest/native/terrain/water_2.png", 6, 0)
	put(im, "forest/native/terrain/sand.png", 7, 0)
	# 第二行：森林地表 / 草地 / 铺石 / 花地 / 土 / 木桥 / 耕地预览
	put(im, sd + "grass_tall.png", 0, 1)
	put(im, sd + "grass_tall.png", 1, 1)
	put(im, sd + "grass_3.png", 2, 1)
	put(im, "forest/native/terrain/cobble.png", 3, 1)
	put(im, sd + "flower_a.png", 4, 1)
	put(im, "forest/native/terrain/dirt_2.png", 5, 1)
	put(im, "forest/native/terrain/bridge_h.png", 6, 1)
	put(im, "orchard/native/floors/tilled_soil.png", 7, 1)
	# 第三行：河岸过渡（东/北/南/西）+ 第三种水面
	put(im, "forest/native/terrain/water_shore_e.png", 0, 2)
	put(im, "forest/native/terrain/water_shore_n.png", 1, 2)
	put(im, "forest/native/terrain/water_shore_s.png", 2, 2)
	put(im, "forest/native/terrain/water_shore_w.png", 3, 2)
	put(im, "forest/native/terrain/water_3.png", 4, 2)
	put(im, "forest/native/terrain/water_1.png", 5, 2)
	put(im, "forest/native/terrain/water_2.png", 6, 2)
	put(im, "forest/native/terrain/path_edge_s.png", 7, 2)
	# 第四行：扩展草地变体（明亮 / 基础 / 柔和 / 林下 / 草花 / 稀疏），同一区域可混搭 3 种以上
	# 全部为不透明整块草皮（草花是「草皮上叠花」，不能留透明底，否则地表会出现空洞）
	put(im, sd + "grass_1.png", 0, 3, Color(1.08, 1.06, 1.02))
	put(im, sd + "grass_2.png", 1, 3)
	put(im, sd + "grass_3.png", 2, 3)
	put(im, sd + "grass_tall.png", 3, 3, Color(0.82, 0.9, 0.8))
	overlay_tile(im, sd + "grass_2.png", sd + "flower_a.png", 4, 3)
	put(im, sd + "grass_3.png", 5, 3, Color(0.96, 0.98, 1.0))
	put(im, sd + "grass_1.png", 6, 3, Color(0.94, 0.98, 0.96))
	put(im, sd + "grass_tall.png", 7, 3, Color(0.9, 0.94, 0.92))
	save(im, out_name)


# ---------------------------------------------------------------- 2 土壤 6×3
## 列 0-3：已开垦，湿度由干到湿；列 4-5：未开垦（干/湿）
## 行 0-2：砂土 / 黏土 / 壤土（用同族素材做色偏区分）
func _pack_soil() -> void:
	var im := canvas(6 * T, 3 * T)
	var dry := load_png("core/native/soil/soil_tilled_dry.png")
	var wet := load_png("core/native/soil/soil_tilled_wet.png")
	var plain_dry := load_png("core/native/soil/soil_plain_dry.png")
	var plain_wet := load_png("core/native/soil/soil_plain_wet.png")
	var tints := [Color(1.08, 1.0, 0.84), Color(1.0, 0.9, 0.84), Color(1, 1, 1)]
	# 把「犁沟」纹理与细土各混一半：保留耕作感，又不至于像木板拼的地台
	var soft_dry: Image = blend(dry, plain_dry, 0.45) if dry != null and plain_dry != null else dry
	var soft_wet: Image = blend(wet, plain_wet, 0.35) if wet != null and plain_wet != null else wet
	for row in 3:
		var t: Color = tints[row]
		for col in 6:
			var src: Image = null
			match col:
				0: src = soft_dry
				1: src = blend(soft_dry, soft_wet, 0.4) if soft_dry != null and soft_wet != null else soft_dry
				2: src = blend(soft_dry, soft_wet, 0.75) if soft_dry != null and soft_wet != null else soft_wet
				3: src = soft_wet
				4: src = plain_dry
				5: src = plain_wet
			if src != null:
				place(im, up(src, t), col * T, row * T)
	save(im, "soil.png")


# ---------------------------------------------------------------- 3 作物 8×5
## 列 = data/crops.json 的 art 值；行 0-4 = 表现阶段（素材只有 4 段，做 5 行映射）
const CROP_SRC := [
	"core/native/crops/wheat_stage%d.png",
	"core/native/crops/corn_stage%d.png",
	"core/native/crops/carrot_stage%d.png",     # 马铃薯：借胡萝卜株型，做土黄色偏
	"core/native/crops/carrot_stage%d.png",
	"core/native/crops/tomato_stage%d.png",
	"core/native/crops/strawberry_stage%d.png",
	"core/native/crops/pumpkin_stage%d.png",
	"core/native/crops/strawberry_stage%d.png", # 生菜：借草莓株型，做偏绿
]
const CROP_TINT := [
	Color(1, 1, 1, 1),
	Color(1, 1, 1, 1),
	Color(1.02, 0.92, 0.74, 1),
	Color(1, 1, 1, 1),
	Color(1, 1, 1, 1),
	Color(1, 1, 1, 1),
	Color(1, 1, 1, 1),
	Color(0.86, 1.06, 0.84, 1),
]
const STAGE_ROW := [1, 1, 2, 3, 4]

func _pack_crops() -> void:
	var im := canvas(8 * T, 5 * T)
	for art in 8:
		var tpl: String = CROP_SRC[art]
		var tint: Color = CROP_TINT[art]
		for row in 5:
			var src_stage: int = STAGE_ROW[row]
			var rel: String = tpl % src_stage
			var src := load_png(rel)
			if src == null:
				continue
			place(im, up(src, tint), art * T, row * T)
	save(im, "crops.png")


# ---------------------------------------------------------------- 4 场景物件 12×1
## 0-5 保持原有语义（大树/小树/灌木/大石/小石/树桩），6-11 是随机变体
const OBJ_SRC := [
	"forest/native/trees/tree_oak.png",
	"core/native/nature/tree_apple.png",
	"core/native/nature/bush.png",
	"forest/native/nature/boulder.png",
	"core/native/nature/rock.png",
	"core/native/nature/stump.png",
	"forest/native/trees/tree_pine.png",
	"forest/native/trees/tree_birch.png",
	"forest/native/plants/bush_berry_red.png",
	"forest/native/nature/rock_mossy.png",
	"forest/native/plants/bush_flowering.png",
	"forest/native/nature/log_pile.png",
]

func _pack_objects() -> void:
	var im := canvas(12 * T, T)
	for k in 12:
		var src := load_png(OBJ_SRC[k])
		if src == null:
			continue
		place(im, up(src), k * T, 0)
	save(im, "objects.png")


# ---------------------------------------------------------------- 5 角色 4×4
## 素材是单帧 16×16 角色，这里做 4 方向 × 4 帧的轻微位移，保留行走节奏
const BOB := [Vector2i(0, 0), Vector2i(0, -2), Vector2i(0, 0), Vector2i(1, -1)]

func _pack_player() -> void:
	var im := canvas(4 * T, 4 * T)
	var src := load_png("orchard/native/characters/farmer_man.png")
	if src == null:
		src = load_png("forest/native/characters/villager_farmer.png")
	if src == null:
		save(im, "player.png")
		return
	var big := up(src)
	for row in 4:
		for col in 4:
			var off: Vector2i = BOB[col]
			place(im, big, col * T + off.x, row * T + off.y)
	save(im, "player.png")


# ---------------------------------------------------------------- 6 图标 6×1
func _pack_icons() -> void:
	var im := canvas(6 * T, T)
	put(im, "core/native/tools/hoe.png", 0, 0)
	put(im, "core/native/tools/watering_can.png", 1, 0)
	put(im, "core/native/tools/scythe.png", 2, 0)
	put(im, "core/native/items/seeds_wheat.png", 3, 0)
	_coin(im, 4)
	put(im, "core/native/props/crate.png", 5, 0)
	save(im, "icons.png")


## 素材包没有金币，这里按同风格画一枚（16×16 再放大）
func _coin(im: Image, cx: int) -> void:
	var c := canvas(U, U)
	var gold := Color("#e0b24a")
	var light := Color("#f7dd8e")
	var dark := Color("#b07f2e")
	for y in U:
		for x in U:
			var dx := float(x) - 7.5
			var dy := float(y) - 7.5
			var d := sqrt(dx * dx + dy * dy)
			if d <= 5.6:
				c.set_pixel(x, y, light if dx + dy < -2.0 else gold)
			elif d <= 6.3:
				c.set_pixel(x, y, dark)
	c.set_pixel(7, 4, light)
	place(im, up(c), cx * T, 0)


# ---------------------------------------------------------------- 7 建筑
## 建筑尺寸由 buildings.json 的格数决定（1 格 = 32px = 一个 16px 素材单位放大 2 倍）
func _pack_buildings() -> void:
	# 农舍 5×4 格：两层茅草顶 + 木构墙 + 砖砧烟囡 + 木门
	var house := canvas(5 * T, 4 * T)
	fill(house, "orchard/native/walls/roof_thatch.png", 0, 0, 5, 2)
	fill(house, "forest/native/village/wall_timber_frame.png", 0, 2, 5, 2)
	put(house, "forest/native/village/chimney.png", 4, 0)
	put(house, "orchard/native/walls/window_shutters.png", 0, 2)
	put(house, "orchard/native/walls/window_shutters.png", 4, 2)
	put(house, "orchard/native/walls/door_wood.png", 2, 3)
	save(house, "building_house.png")

	# 仓库 5×4 格：两层灰瓦顶 + 红木板仓墙 + 双仓门
	var wh := canvas(5 * T, 4 * T)
	fill(wh, "orchard/native/walls/roof_grey.png", 0, 0, 5, 2)
	fill(wh, "orchard/native/walls/barn_wall_red.png", 0, 2, 5, 2)
	put(wh, "orchard/native/walls/barn_door.png", 1, 3)
	put(wh, "orchard/native/walls/barn_door.png", 2, 3)
	save(wh, "building_warehouse.png")

	# 商店 4×3 格：红瓦顶 + 白墙 + 红门 + 橱窗
	var shop := canvas(4 * T, 3 * T)
	fill(shop, "orchard/native/walls/roof_red.png", 0, 0, 4, 1)
	fill(shop, "forest/native/village/wall_plaster_white.png", 0, 1, 4, 2)
	put(shop, "orchard/native/walls/window_white.png", 0, 1)
	put(shop, "orchard/native/walls/window_white.png", 3, 1)
	put(shop, "orchard/native/walls/door_red.png", 1, 2)
	save(shop, "building_shop.png")


# ---------------------------------------------------------------- 8 室内素材
## 房屋包里的地板 / 墙面 / 家具 / 门 / 人物都是 16×16 单图块，
## 这里合成一张 interior.png，并写 art/interior.json 清单（名称 → 图集坐标）。
## 房间数据 data/interiors.json 只写名称，不写死序号，加家具不用重排。
const INTERIOR_DIR := "house/native/"
const INTERIOR_COLS := 12
const INTERIOR_ITEMS := {
	"floor_oak": "floors/wood_floor_oak_1.png",
	"floor_parquet": "floors/parquet.png",
	"floor_stone": "floors/stone_flagstone.png",
	"floor_checker": "floors/tile_checker_bw.png",
	"floor_carpet_red": "floors/carpet_red.png",
	"floor_dark": "floors/wood_floor_dark_1.png",
	"floor_tile_green": "floors/tile_kitchen_green.png",
	"wall_top_light": "walls/wall_top_light.png",
	"wall_top_dark": "walls/wall_top_dark.png",
	"wall_face_cream": "walls/wall_face_cream.png",
	"wall_face_brick": "walls/wall_face_brick.png",
	"wall_face_wood_panel": "walls/wall_face_wood_panel.png",
	"wall_shelf": "wall_decor/wall_shelf.png",
	"wall_clock": "wall_decor/wall_clock.png",
	"painting_landscape": "wall_decor/painting_landscape.png",
	"painting_sunset": "wall_decor/painting_sunset.png",
	"mirror": "wall_decor/mirror.png",
	"wall_sconce": "wall_decor/wall_sconce.png",
	"door_wood": "doors/door_wood.png",
	"door_red": "doors/door_red.png",
	"window_curtains": "doors/window_curtains.png",
	"window": "doors/window.png",
	"doormat": "outdoor/doormat.png",
	"stairs_down": "doors/stairs_down.png",
	"bed_red": "furniture/bed_red.png",
	"bed_blue": "furniture/bed_blue.png",
	"bed_single_orange": "furniture/bed_single_orange.png",
	"nightstand_lamp": "furniture/nightstand_lamp.png",
	"wardrobe": "furniture/wardrobe.png",
	"dresser": "furniture/dresser.png",
	"fireplace": "furniture/fireplace.png",
	"bookshelf": "furniture/bookshelf.png",
	"table_wood": "furniture/table_wood.png",
	"chair_wood": "furniture/chair_wood.png",
	"stool": "furniture/stool.png",
	"armchair_brown": "furniture/armchair_brown.png",
	"sofa_red": "furniture/sofa_red.png",
	"sofa_blue": "furniture/sofa_blue.png",
	"rug_red": "furniture/rug_red.png",
	"rug_blue": "furniture/rug_blue.png",
	"rug_round_purple": "furniture/rug_round_purple.png",
	"kitchen_counter": "furniture/kitchen_counter.png",
	"kitchen_sink": "furniture/kitchen_sink.png",
	"stove": "furniture/stove.png",
	"fridge": "furniture/fridge.png",
	"dining_table_set": "furniture/dining_table_set.png",
	"potted_plant": "furniture/potted_plant.png",
	"potted_plant_dark": "furniture/potted_plant_dark.png",
	"cactus_pot": "furniture/cactus_pot.png",
	"flower_vase": "furniture/flower_vase.png",
	"floor_lamp_top": "furniture/floor_lamp_top.png",
	"tv_stand": "furniture/tv_stand.png",
	"piano": "furniture/piano.png",
	"barrel": "furniture/barrel.png",
	"box_wood": "furniture/box_wood.png",
	"chest_toy": "furniture/chest_toy.png",
	"pet_bowl": "furniture/pet_bowl.png",
	"desk_computer": "furniture/desk_computer.png",
	"washbasin": "furniture/washbasin.png",
	"toilet": "furniture/toilet.png",
	"bathtub": "furniture/bathtub.png",
	"npc_dad": "characters/dad.png",
	"npc_mom": "characters/mom.png",
	"npc_grandma": "characters/grandma.png",
	"cat_orange": "furniture/cat_orange.png",
	"dog_brown": "furniture/dog_brown.png",
}


func _pack_interior() -> void:
	var names: Array = INTERIOR_ITEMS.keys()
	names.sort()
	var rows := int(ceil(float(names.size()) / float(INTERIOR_COLS)))
	var im := canvas(INTERIOR_COLS * T, rows * T)
	var manifest: Dictionary = {}
	for i in names.size():
		var item_name := String(names[i])
		var src := load_png(INTERIOR_DIR + String(INTERIOR_ITEMS[item_name]))
		if src == null:
			continue
		var px: int = (i % INTERIOR_COLS) * T
		var py: int = int(floor(float(i) / float(INTERIOR_COLS))) * T
		place(im, up(src), px, py)
		manifest[item_name] = [px, py]
	save(im, "interior.png")
	var f := FileAccess.open(OUT + "interior.json", FileAccess.WRITE)
	if f == null:
		printerr("[pack] 无法写入 art/interior.json")
		return
	f.store_string(JSON.stringify(manifest, " "))
	f.close()
