extends SceneTree
## 正式素材打包器 v2：把 assets/packs 下的 16×16 素材合成游戏使用的图集
## 输出到 res://art/，布局与 tools/gen_assets.gd 保持一致（32px 网格），
## farm_world.gd / ui_manager.gd / player.gd 的图集坐标无需改动。
##
## 素材来源（本地放置，不入库：授权禁止再分发素材文件本身）：
##   assets/packs/core      农场核心（Farm Tileset）
##   assets/packs/seasons   四季环境（Seasons Vol2，每个季节一份地形）
##   assets/packs/orchard   果园与农场建筑（Orchard Vol2）
##   assets/packs/forest    森林与村庄（Forest & Village）
##   assets/packs/house     温馨住宅室内（Cozy House）
##
## 运行：godot --headless --path <project> -s tools/pack_assets.gd

const PACK := "res://assets/packs/"
const OUT := "res://art/"

const S := 2      # 16px 素材默认放大倍数（TILE=32）
const U := 16     # 素材基础格
const T := 32     # 输出格
const OBJ := 64   # 场景物件大格：树/道具单独占 2×2 瓦片，才不会像灌木

var _missing: Array = []


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_pack_terrain()
	_pack_soil()
	_pack_crops()
	_pack_objects()
	_pack_player()
	_pack_icons()
	_pack_item_icons()
	_pack_buildings()
	_pack_shadows()
	_pack_interior()
	_pack_ui()
	if _missing.is_empty():
		print("[pack] 完成：四季地形 4 张 + 土壤/作物/物件/角色/图标/物品图标 + 3 张建筑图 + 室内图集已写入 res://art")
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
	return upn(im, S, tint)


func upn(im: Image, f: int, tint: Color = Color(1, 1, 1, 1)) -> Image:
	var o := im.duplicate() as Image
	o.resize(o.get_width() * f, o.get_height() * f, Image.INTERPOLATE_NEAREST)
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


## 按「瓦片」平铺填充一块区域（tile = 32px，素材 16px 会放大 2 倍）
func fill(dst: Image, rel: String, tx: int, ty: int, tw: int, th: int, tint: Color = Color(1, 1, 1, 1)) -> void:
	var im := load_png(rel)
	if im == null:
		return
	var big := up(im, tint)
	for j in th:
		for i in tw:
			place(dst, big, (tx + i) * T, (ty + j) * T)


func put(dst: Image, rel: String, tx: int, ty: int, tint: Color = Color(1, 1, 1, 1)) -> void:
	var im := load_png(rel)
	if im == null:
		return
	place(dst, up(im, tint), tx * T, ty * T)


## 底图 + 透明贴花叠合成一块不透明瓦片（草皮上开小花这类地表变体）
func overlay_tile(dst: Image, base_rel: String, over_rel: String, tx: int, ty: int, tint: Color = Color(1, 1, 1, 1)) -> void:
	var base := load_png(base_rel)
	if base == null:
		return
	var tile := up(base, tint)
	var over := load_png(over_rel)
	if over != null:
		var big := up(over)
		tile.blend_rect(big, Rect2i(Vector2i.ZERO, big.get_size()), Vector2i.ZERO)
	place(dst, tile, tx * T, ty * T)


func blend(a: Image, b: Image, t: float) -> Image:
	var o := a.duplicate() as Image
	for y in o.get_height():
		for x in o.get_width():
			o.set_pixel(x, y, a.get_pixel(x, y).lerp(b.get_pixel(x, y), t))
	return o


## 在区域上叠一层颜色（alpha 混合，保留原 alpha）：做暗部/亮部/边缘压暗
func shade(im: Image, rect: Rect2i, c: Color, a: float, vertical: bool = false) -> void:
	for y in range(rect.position.y, rect.position.y + rect.size.y):
		if y < 0 or y >= im.get_height():
			continue
		var k := 1.0
		if vertical and rect.size.y > 1:
			k = float(y - rect.position.y) / float(rect.size.y - 1) * 2.0
			k = clampf(k, 0.0, 1.0) * 2.0 if k <= 0.5 else 1.0
		for x in range(rect.position.x, rect.position.x + rect.size.x):
			if x < 0 or x >= im.get_width():
				continue
			var p := im.get_pixel(x, y)
			if p.a <= 0.01:
				continue
			var aa := a * (k if vertical else 1.0)
			im.set_pixel(x, y, Color(
				lerpf(p.r, c.r, aa), lerpf(p.g, c.g, aa), lerpf(p.b, c.b, aa), p.a))


func vgrad(im: Image, rect: Rect2i, c: Color, a_top: float, a_bottom: float) -> void:
	for y in range(rect.position.y, rect.position.y + rect.size.y):
		if y < 0 or y >= im.get_height():
			continue
		var t := 0.0 if rect.size.y <= 1 else float(y - rect.position.y) / float(rect.size.y - 1)
		var a := lerpf(a_top, a_bottom, t)
		for x in range(rect.position.x, rect.position.x + rect.size.x):
			if x < 0 or x >= im.get_width():
				continue
			var p := im.get_pixel(x, y)
			if p.a <= 0.01:
				continue
			im.set_pixel(x, y, Color(
				lerpf(p.r, c.r, a), lerpf(p.g, c.g, a), lerpf(p.b, c.b, a), p.a))


func save(im: Image, name: String) -> void:
	if im.save_png(OUT + name) != OK:
		printerr("[pack] 写入失败: ", name)


func ellipse(dst: Image, cx: float, cy: float, rx: float, ry: float, c: Color, a: float) -> void:
	for y in range(int(cy - ry), int(cy + ry) + 1):
		if y < 0 or y >= dst.get_height():
			continue
		for x in range(int(cx - rx), int(cx + rx) + 1):
			if x < 0 or x >= dst.get_width():
				continue
			var dx := (x - cx) / maxf(rx, 0.001)
			var dy := (y - cy) / maxf(ry, 0.001)
			var d := dx * dx + dy * dy
			if d > 1.0:
				continue
			var p := dst.get_pixel(x, y)
			var k := a * (1.0 - sqrt(d) * 0.55)
			if c.a >= 0.99:
				dst.set_pixel(x, y, Color(lerpf(p.r, c.r, k), lerpf(p.g, c.g, k), lerpf(p.b, c.b, k), p.a))
			else:
				var src := Color(c.r, c.g, c.b, k)
				var out_a := p.a + src.a * (1.0 - p.a)
				if out_a <= 0.001:
					dst.set_pixel(x, y, Color(0, 0, 0, 0))
				else:
					dst.set_pixel(x, y, Color(
						(p.r * p.a + src.r * src.a * (1.0 - p.a)) / out_a,
						(p.g * p.a + src.g * src.a * (1.0 - p.a)) / out_a,
						(p.b * p.a + src.b * src.a * (1.0 - p.a)) / out_a,
						out_a))


# ---------------------------------------------------------------- 1 地形 8×4
## 每个季节一张图集：terrain_spring / summer / autumn / winter.png
## 四张布局完全一致（行 0-1 地块、行 2 河岸过渡），farm_world 换季只换纹理，坐标不变。
const SEASON_KEYS := ["spring", "summer", "autumn", "winter"]
## 草地亮度统一到同一基准，避免拼出「花花绿绿的补丁」
const GRASS_TINT := [Color(1.0, 1.0, 1.0), Color(1.01, 1.005, 0.99), Color(0.99, 1.0, 1.0)]
const TALL_TINT := Color(0.96, 0.985, 0.97)
## 四季草地整体色差：素材包四份草皮本身差别很小（春夏平均色只差 8/255），
## 只靠换素材，玩家在田里几乎分不出季节。这里只压草地（不动水面/石头/路面），
## 春偏嫩、夏偏深、秋偏金、冬偏冷，强度控制在 ±6% 以内，不破坏原画。
const SEASON_GRASS_GRADE := {
	"spring": Color(1.06, 1.05, 0.96),
	"summer": Color(0.95, 1.00, 0.90),
	"autumn": Color(1.06, 1.00, 0.90),
	"winter": Color(1.00, 1.02, 1.06),
}


func _pack_terrain() -> void:
	for key in SEASON_KEYS:
		_pack_terrain_season(String(key), "terrain_%s.png" % key)
	# 兼容旧引用：terrain.png 固定用春季
	_pack_terrain_season("spring", "terrain.png")


func _grade(c: Color, g: Color) -> Color:
	return Color(c.r * g.r, c.g * g.g, c.b * g.b, c.a)


func _pack_terrain_season(season: String, out_name: String) -> void:
	var sd := "seasons/native/%s/" % season
	var grade: Color = SEASON_GRASS_GRADE.get(season, Color(1, 1, 1))
	var im := canvas(8 * T, 4 * T)
	# 第一行：草地 ×3 / 泥土 / 土路 / 水面 ×2 / 河滩
	put(im, sd + "grass_1.png", 0, 0, _grade(GRASS_TINT[0], grade))
	put(im, sd + "grass_2.png", 1, 0, _grade(GRASS_TINT[1], grade))
	put(im, sd + "grass_3.png", 2, 0, _grade(GRASS_TINT[2], grade))
	put(im, "orchard/native/floors/dirt.png", 3, 0)
	put(im, sd + "dirt_path.png", 4, 0)
	put(im, "forest/native/terrain/water_1.png", 5, 0)
	put(im, "forest/native/terrain/water_2.png", 6, 0)
	put(im, "forest/native/terrain/sand.png", 7, 0)
	# 第二行：高草 / 草地 / 铺石 / 草花 / 深土 / 木桥 / 耕地预览
	put(im, sd + "grass_tall.png", 0, 1, _grade(TALL_TINT, grade))
	put(im, sd + "grass_tall.png", 1, 1, _grade(TALL_TINT, grade))
	put(im, "forest/native/terrain/stone_floor.png", 2, 1)
	put(im, "forest/native/terrain/cobble.png", 3, 1)
	put(im, sd + "flower_a.png", 4, 1)
	put(im, "forest/native/terrain/dirt_2.png", 5, 1)
	put(im, "forest/native/terrain/bridge_h.png", 6, 1)
	put(im, "orchard/native/floors/tilled_soil.png", 7, 1)
	# 第三行：河岸过渡（东/北/南/西）+ 第三种水面 + 路缘
	put(im, "forest/native/terrain/water_shore_e.png", 0, 2)
	put(im, "forest/native/terrain/water_shore_n.png", 1, 2)
	put(im, "forest/native/terrain/water_shore_s.png", 2, 2)
	put(im, "forest/native/terrain/water_shore_w.png", 3, 2)
	put(im, "forest/native/terrain/water_3.png", 4, 2)
	put(im, "forest/native/terrain/water_1.png", 5, 2)
	put(im, "forest/native/terrain/water_2.png", 6, 2)
	put(im, "forest/native/terrain/path_edge_s.png", 7, 2)
	# 第四行：扩展草地变体，亮度控制在同一档，只让纹理不同
	put(im, sd + "grass_1.png", 0, 3, _grade(Color(1.02, 1.015, 1.0), grade))
	put(im, sd + "grass_2.png", 1, 3, grade)
	put(im, sd + "grass_3.png", 2, 3, grade)
	put(im, sd + "grass_tall.png", 3, 3, _grade(Color(0.94, 0.97, 0.95), grade))
	overlay_tile(im, sd + "grass_2.png", sd + "flower_a.png", 4, 3, grade)
	put(im, sd + "grass_3.png", 5, 3, _grade(Color(0.985, 0.995, 1.0), grade))
	put(im, sd + "grass_1.png", 6, 3, _grade(Color(0.995, 1.005, 1.0), grade))
	put(im, sd + "grass_tall.png", 7, 3, _grade(Color(0.96, 0.98, 0.97), grade))
	save(im, out_name)


# ---------------------------------------------------------------- 2 土壤 6×3
## 列 0-3：已开垦，湿度由干到湿；列 4-5：未开垦（干/湿）
## 行 0-2：砂土 / 黏土 / 壤土（同族素材做色偏区分）
func _furrows(src: Image, wet: float) -> Image:
	var o := src.duplicate() as Image
	for y in o.get_height():
		var m := y % 8
		var k := 0.0
		if m <= 1:
			k = 0.26
		elif m == 2:
			k = 0.12
		elif m == 6:
			k = -0.07
		for x in o.get_width():
			# 断续：约每 5 个像素打断一次，避免整条直线像木板缝
			var brk := 0.45 if ((x * 7 + y * 13) % 5 == 0) else 1.0
			var p := o.get_pixel(x, y)
			var a := k * brk
			if a > 0.0:
				p = Color(p.r * (1.0 - a), p.g * (1.0 - a * 1.05), p.b * (1.0 - a * 1.1), p.a)
			elif a < 0.0:
				p = Color(minf(1, p.r - a * 0.6), minf(1, p.g - a * 0.6), minf(1, p.b - a * 0.5), p.a)
			if wet > 0.0:
				p = Color(p.r * (1.0 - 0.18 * wet), p.g * (1.0 - 0.14 * wet), p.b * (1.0 - 0.1 * wet), p.a)
			o.set_pixel(x, y, p)
	return o


func _pack_soil() -> void:
	var im := canvas(6 * T, 3 * T)
	var dry := load_png("core/native/soil/soil_tilled_dry.png")
	var wet := load_png("core/native/soil/soil_tilled_wet.png")
	var plain_dry := load_png("core/native/soil/soil_plain_dry.png")
	var plain_wet := load_png("core/native/soil/soil_plain_wet.png")
	# 素材自带的「犁沟」是整幅横条纹，放大后很像木板；这里用细土做底，
	# 自己压出断续的犁沟暗线与垄背高光，翻耕状态一眼能分辨。
	var tints := [Color(0.9, 0.78, 0.62), Color(0.8, 0.68, 0.58), Color(0.72, 0.6, 0.5)]
	var soft_dry: Image = _furrows(plain_dry if plain_dry != null else dry, 0.0)
	var soft_wet: Image = _furrows(plain_wet if plain_wet != null else wet, 0.3)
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


# ---------------------------------------------------------------- 3 作物 8×6
## 列 = data/crops.json 的 art 值；行 0-5 = 表现阶段
## 素材只有 4 段，第 5/6 段复用成熟图并加一点熟色，避免「第 6 阶段突然空白」
const CROP_SRC := [
	"core/native/crops/wheat_stage%d.png",
	"core/native/crops/corn_stage%d.png",
	"gen:potato:%d",                            # 马铃薯：素材包没有，按同一套 16px 像素语言补画
	"core/native/crops/carrot_stage%d.png",
	"core/native/crops/tomato_stage%d.png",
	"core/native/crops/strawberry_stage%d.png",
	"core/native/crops/pumpkin_stage%d.png",
	"gen:lettuce:%d",                           # 生菜：素材包没有，补画成结球莴苣
]
const CROP_TINT := [
	Color(1, 1, 1, 1),
	Color(1, 1, 1, 1),
	Color(1, 1, 1, 1),
	Color(1, 1, 1, 1),
	Color(1, 1, 1, 1),
	Color(1, 1, 1, 1),
	Color(1, 1, 1, 1),
	Color(1, 1, 1, 1),
]
## 阶段 → 素材阶段号（素材 1-4）；索引 4/5 用成熟图加暖色
const STAGE_ROW := [1, 2, 3, 4, 4, 4]
const CROP_ROWS := 6
const RIPE_TINT := Color(1.05, 1.0, 0.92, 1)


func _pack_crops() -> void:
	var im := canvas(8 * T, CROP_ROWS * T)
	for art in 8:
		var tpl: String = CROP_SRC[art]
		var tint: Color = CROP_TINT[art]
		for row in CROP_ROWS:
			var src_stage: int = STAGE_ROW[row]
			var rel: String = tpl % src_stage
			var src := _art_source(rel)
			if src == null:
				continue
			var t := tint
			if row >= 4:
				t = Color(tint.r * RIPE_TINT.r, tint.g * RIPE_TINT.g, tint.b * RIPE_TINT.b, 1)
			place(im, up(src, t), art * T, row * T)
	save(im, "crops.png")


## 素材来源可以是素材包里的文件，也可以是本文件补画的 "gen:<名字>:<阶段>"
func _art_source(rel: String) -> Image:
	if rel.begins_with("gen:"):
		var parts := rel.split(":")
		return _gen_stage(String(parts[1]), int(parts[2]))
	return load_png(rel)


# ---------------------------------------------------------------- 4 场景物件 6×3（每格 64×64）
## 0-11 保持原有语义（大树/小树/灌木/大石/小石/树桩 + 随机变体），
## 12-17 是农场道具（水井/稻草人/木桶/木箱/干草堆/木牌），用于建筑与路边点缀。
const OBJ_SRC := [
	"forest/native/trees/tree_oak.png",        # 0 大树
	"core/native/nature/tree_apple.png",       # 1 小树（果树）
	"forest/native/plants/bush_green.png",     # 2 灌木
	"forest/native/nature/boulder.png",        # 3 大石
	"core/native/nature/rock.png",             # 4 碎石
	"core/native/nature/stump.png",            # 5 树桩
	"forest/native/trees/tree_pine.png",       # 6 松树
	"forest/native/trees/tree_birch.png",      # 7 白桦
	"forest/native/plants/bush_berry_red.png", # 8 浆果灌木
	"forest/native/nature/rock_mossy.png",     # 9 苔石
	"forest/native/plants/bush_flowering.png", # 10 开花灌木
	"forest/native/nature/log_pile.png",       # 11 原木堆
	"core/native/props/well.png",              # 12 水井
	"core/native/props/scarecrow.png",         # 13 稻草人
	"core/native/props/barrel.png",            # 14 木桶
	"core/native/props/crate.png",             # 15 木箱
	"core/native/props/haystack.png",          # 16 干草堆
	"core/native/props/signpost.png",          # 17 路牌
	"forest/native/plants/flower_blue.png",    # 18 蓝花
	"forest/native/plants/flower_pink.png",    # 19 粉花
	"forest/native/plants/flower_yellow.png",  # 20 黄花
	"forest/native/plants/sunflower.png",      # 21 向日葵
	"forest/native/plants/mushroom_red.png",   # 22 蘑菇
	"forest/native/plants/reeds.png",          # 23 芦苇
]
## 每个物件的放大倍数：树用 4 倍（64px，两格高），石头/道具用 2-3 倍
const OBJ_SCALE := [4, 4, 2, 3, 2, 2, 4, 4, 2, 2, 2, 2, 3, 3, 2, 2, 3, 2, 2, 2, 2, 3, 2, 2]
const OBJ_COLS := 6
const OBJ_ROWS := 4


func _pack_objects() -> void:
	var im := canvas(OBJ_COLS * OBJ, OBJ_ROWS * OBJ)
	for k in OBJ_SRC.size():
		var src := load_png(String(OBJ_SRC[k]))
		if src == null:
			continue
		var f: int = OBJ_SCALE[k]
		var big := upn(src, f)
		var col := k % OBJ_COLS
		var row := int(floor(float(k) / float(OBJ_COLS)))
		var ox := col * OBJ + int((OBJ - big.get_width()) / 2)
		var oy := row * OBJ + OBJ - big.get_height()
		# 落地阴影：贴在物件底部，让树石不是「飘」在地上
		var sw := float(big.get_width()) * 0.42
		ellipse(im, float(col * OBJ + OBJ / 2), float(row * OBJ + OBJ - 6),
			sw, maxf(3.0, sw * 0.22), Color(0.05, 0.08, 0.04), 0.26)
		place(im, big, ox, oy)
	save(im, "objects.png")


# ---------------------------------------------------------------- 5 角色 4×4
## 行 = 朝向（0 下 / 1 左 / 2 右 / 3 上），列 = 4 帧行走循环（与 player.gd 的
## `frame = facing * 4 + idx` 和 FRAME_SEQ [0,1,0,3] 对齐）。
## 素材只有一张正面立绘，这里做三件事把它变成可用的四向：
##   背面：把脸部肤色换成头发色、抹掉眼睛，帽子保留 → 看起来是背对镜头
##   左右：镜像并用侧边暗部压出体积，避免三个方向一模一样
##   行走：下半身 4 行按帧左右错 1px，走路有迈步感
const SKIN := Color8(240, 200, 160)
const HAIR := Color8(74, 48, 32)
const EYE := Color8(25, 18, 47)
const LEG_ROW := 12


func _pack_player() -> void:
	var im := canvas(4 * T, 4 * T)
	var src := load_png("orchard/native/characters/farmer_man.png")
	if src == null:
		src = load_png("forest/native/characters/villager_farmer.png")
	if src == null:
		save(im, "player.png")
		return

	var down := src
	var left := _side(src, false)
	var right := _side(src, true)
	var up := _back_view(src)

	var dirs := [down, left, right, up]
	for row in 4:
		for col in 4:
			var f: Image = (dirs[row] as Image).duplicate()
			match col:
				1: f = _legs(f, -1)
				3: f = _legs(f, 1)
			place(im, up(f), col * T, row * T)
	save(im, "player.png")


## 侧面：只留朝向那一半脸颊（另一半换成头发），再把背侧两列压暗，
## 读起来是"侧脸 + 体积"，而不是把正脸原样贴上去
func _side(src: Image, face_right: bool) -> Image:
	var o := src.duplicate() as Image
	var cx := src.get_width() / 2
	for y in o.get_height():
		for x in o.get_width():
			var p := o.get_pixel(x, y)
			if p.a <= 0.01:
				continue
			if _near(p, SKIN, 26) and ((x < cx) if face_right else (x >= cx)):
				o.set_pixel(x, y, Color(HAIR.r, HAIR.g, HAIR.b, p.a))
	var shade_from := o.get_width() - 3 if face_right else 1
	for y in o.get_height():
		for x in range(shade_from, shade_from + 2):
			var p := o.get_pixel(x, y)
			if p.a <= 0.01:
				continue
			o.set_pixel(x, y, Color(p.r * 0.82, p.g * 0.82, p.b * 0.86, p.a))
	return o


## 背面：脸部肤色与眼睛换成头发色
func _back_view(src: Image) -> Image:
	var o := src.duplicate() as Image
	for y in o.get_height():
		for x in o.get_width():
			var p := o.get_pixel(x, y)
			if p.a <= 0.01:
				continue
			if _near(p, SKIN, 26) or _near(p, EYE, 30):
				o.set_pixel(x, y, Color(HAIR.r, HAIR.g, HAIR.b, p.a))
	return o


func _near(a: Color, b: Color, tol: float) -> bool:
	return absf(a.r * 255.0 - b.r * 255.0) <= tol and absf(a.g * 255.0 - b.g * 255.0) <= tol \
		and absf(a.b * 255.0 - b.b * 255.0) <= tol


## 把下半身整体横移 dx 像素，做出迈步
func _legs(src: Image, dx: int) -> Image:
	var o := src.duplicate() as Image
	for y in range(LEG_ROW, src.get_height()):
		for x in src.get_width():
			o.set_pixel(x, y, Color(0, 0, 0, 0))
	for y in range(LEG_ROW, src.get_height()):
		for x in src.get_width():
			var p := src.get_pixel(x, y)
			if p.a <= 0.01:
				continue
			var nx := x + dx
			if nx < 0 or nx >= src.get_width():
				continue
			o.set_pixel(nx, y, p)
	return o


# ---------------------------------------------------------------- 6 工具栏图标 6×1
func _pack_icons() -> void:
	var im := canvas(6 * T, T)
	put(im, "core/native/tools/hoe.png", 0, 0)
	put(im, "core/native/tools/watering_can.png", 1, 0)
	put(im, "core/native/tools/scythe.png", 2, 0)
	put(im, "core/native/items/seeds_wheat.png", 3, 0)
	_coin(im, 4)
	put(im, "core/native/props/crate.png", 5, 0)
	save(im, "icons.png")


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


# ---------------------------------------------------------------- 7 物品图标 8×4
## 背包/商店/快捷栏用的统一缩略图：每个 id 一张 32px 图，写进 art/item_icons.json
## 业务层只按 item_id 取图，不关心素材包路径；缺图时 UI 回退到作物/工具图标。
const ITEM_COLS := 8
const ITEM_ROWS := 5
const ITEM_ICONS := [
	# [item_id, 素材路径, 缩放, 色调]
	["hoe", "core/native/tools/hoe.png", 2, Color(1, 1, 1)],
	["watering_can", "core/native/tools/watering_can.png", 2, Color(1, 1, 1)],
	["sickle", "core/native/tools/scythe.png", 2, Color(1, 1, 1)],
	["crate", "core/native/props/crate.png", 2, Color(1, 1, 1)],
	["timber", "forest/native/nature/log_pile.png", 2, Color(1, 1, 1)],
	["furniture_stool", "house/native/furniture/stool.png", 2, Color(1, 1, 1)],
	["furniture_lamp", "house/native/furniture/floor_lamp_top.png", 2, Color(1, 1, 1)],
	["seed_bag", "core/native/items/seeds_wheat.png", 2, Color(1, 1, 1)],
	["crop_wheat", "core/native/items/harvest_wheat.png", 2, Color(1, 1, 1)],
	["crop_corn", "core/native/items/harvest_corn.png", 2, Color(1, 1, 1)],
	["crop_carrot", "core/native/items/harvest_carrot.png", 2, Color(1, 1, 1)],
	["crop_potato", "gen:crop_potato", 2, Color(1, 1, 1)],
	["crop_pumpkin", "core/native/items/harvest_pumpkin.png", 2, Color(1, 1, 1)],
	["crop_strawberry", "core/native/items/harvest_strawberry.png", 2, Color(1, 1, 1)],
	["crop_tomato", "core/native/items/harvest_tomato.png", 2, Color(1, 1, 1)],
	["crop_lettuce", "gen:crop_lettuce", 2, Color(1, 1, 1)],
	["seed_wheat", "core/native/items/seeds_wheat.png", 2, Color(1, 1, 1)],
	["seed_corn", "core/native/items/seeds_corn.png", 2, Color(1, 1, 1)],
	["seed_carrot", "core/native/items/seeds_carrot.png", 2, Color(1, 1, 1)],
	["seed_potato", "gen:seed_potato", 2, Color(1, 1, 1)],
	["seed_pumpkin", "core/native/items/seeds_pumpkin.png", 2, Color(1, 1, 1)],
	["seed_strawberry", "core/native/items/seeds_strawberry.png", 2, Color(1, 1, 1)],
	["seed_tomato", "core/native/items/seeds_tomato.png", 2, Color(1, 1, 1)],
	["seed_lettuce", "gen:seed_lettuce", 2, Color(1, 1, 1)],
	["flour", "gen:flour", 2, Color(1, 1, 1)],
	["bread", "gen:bread", 2, Color(1, 1, 1)],
	["jam", "gen:jam", 2, Color(1, 1, 1)],
	# 变种作物：共用同族素材，用色偏区分（硬粒小麦偏金、樱桃番茄偏红、冰生菜偏青）
	["crop_wheat_durum", "core/native/items/harvest_wheat.png", 2, Color(1.08, 1.02, 0.78)],
	["crop_tomato_cherry", "core/native/items/harvest_tomato.png", 2, Color(1.1, 0.84, 0.84)],
	["crop_lettuce_ice", "core/native/items/harvest_strawberry.png", 2, Color(0.88, 1.08, 0.96)],
	["seed_wheat_durum", "core/native/items/seeds_wheat.png", 2, Color(1.08, 1.02, 0.78)],
	["seed_tomato_cherry", "core/native/items/seeds_tomato.png", 2, Color(1.1, 0.86, 0.86)],
	["seed_lettuce_ice", "core/native/items/seeds_strawberry.png", 2, Color(0.88, 1.08, 0.96)],
	["stone", "gen:stone", 2, Color(1, 1, 1)],
	["plank", "gen:plank", 2, Color(1, 1, 1)],
]


func _pack_item_icons() -> void:
	var im := canvas(ITEM_COLS * T, ITEM_ROWS * T)
	var manifest: Dictionary = {}
	var coin_at := -1
	for i in ITEM_ICONS.size():
		var e: Array = ITEM_ICONS[i]
		var key := String(e[1])
		var src: Image = null
		if key.begins_with("gen:"):
			var gname := key.trim_prefix("gen:")
			if GEN_ICONS.has(gname):
				src = _pixel_art(GEN_ICONS[gname])
		else:
			src = load_png(key)
		if src == null:
			continue
		var f: int = int(e[2])
		var tint: Color = e[3]
		var big := upn(src, f, tint)
		var col := i % ITEM_COLS
		var row := int(floor(float(i) / float(ITEM_COLS)))
		var ox := col * T + int((T - big.get_width()) / 2)
		var oy := row * T + T - big.get_height()
		place(im, big, ox, oy)
		manifest[String(e[0])] = [col * T, row * T]
		if String(e[0]) == "coin":
			coin_at = i
	# 金币没有素材包来源，按同风格画一枚，补在最后一个空格
	if coin_at < 0:
		var idx := ITEM_ICONS.size()
		var col2 := idx % ITEM_COLS
		var row2 := int(floor(float(idx) / float(ITEM_COLS)))
		if row2 < ITEM_ROWS:
			_coin(im, col2)
			manifest["coin"] = [col2 * T, row2 * T]
	save(im, "item_icons.png")
	var f2 := FileAccess.open(OUT + "item_icons.json", FileAccess.WRITE)
	if f2 != null:
		f2.store_string(JSON.stringify(manifest, " "))
		f2.close()


# ---------------------------------------------------------------- 8 建筑立面
## 建筑尺寸由 buildings.json 的格数决定（1 格 = 32px）。这里按「屋顶两行 + 墙面两行 + 基座」
## 组合出有屋檐、有窗、有门的立面，而不是把墙纸平铺成一张网格。
func _pack_buildings() -> void:
	_house()
	_warehouse()
	_shop()
	_workshop()
	_storage()
	_workroom()


## 贴着底边铺一条基座石带（只露 h 像素，不覆盖整个底行）
func _foundation(im: Image, rel: String, y: int, h: int) -> void:
	var tile := load_png(rel)
	if tile == null:
		return
	var big := up(tile)
	var part := big.get_region(Rect2i(0, T - h, T, h))
	for x in range(0, im.get_width(), T):
		im.blend_rect(part, Rect2i(Vector2i.ZERO, part.get_size()), Vector2i(x, y))
	shade(im, Rect2i(0, y, im.get_width(), 3), Color(0.1, 0.08, 0.06), 0.3)


func _house() -> void:
	var w := 5 * T
	var im := canvas(w, 4 * T)
	fill(im, "orchard/native/walls/roof_thatch.png", 0, 0, 5, 2)
	shade(im, Rect2i(0, 0, w, 4), Color(1, 1, 0.92), 0.12)
	shade(im, Rect2i(0, 10, w, 4), Color(1, 0.97, 0.84), 0.10)
	vgrad(im, Rect2i(0, 2 * T - 12, w, 12), Color(0.18, 0.12, 0.06), 0.0, 0.38)
	# 墙面：64..120
	fill(im, "orchard/native/walls/farmhouse_wall_cream.png", 0, 2, 5, 2)
	vgrad(im, Rect2i(0, 2 * T, w, 8), Color(0.26, 0.2, 0.14), 0.3, 0.0)
	vgrad(im, Rect2i(0, 100, w, 20), Color(0.2, 0.15, 0.1), 0.0, 0.14)
	# 门窗
	put(im, "forest/native/village/window.png", 0, 2)
	put(im, "forest/native/village/window.png", 4, 2)
	put(im, "orchard/native/walls/door_wood.png", 2, 2)
	shade(im, Rect2i(2 * T, 116, T, 4), Color(0.1, 0.08, 0.05), 0.3)
	# 烟囱 + 基座
	put(im, "forest/native/village/chimney.png", 4, 0)
	_foundation(im, "orchard/native/walls/stone_foundation.png", 4 * T - 8, 8)
	save(im, "building_house.png")


func _warehouse() -> void:
	var w := 5 * T
	var im := canvas(w, 4 * T)
	fill(im, "orchard/native/walls/roof_grey.png", 0, 0, 5, 2)
	shade(im, Rect2i(0, 0, w, 6), Color(1, 1, 1), 0.12)
	vgrad(im, Rect2i(0, 2 * T - 12, w, 12), Color(0.12, 0.14, 0.16), 0.0, 0.4)
	fill(im, "orchard/native/walls/barn_wall_red.png", 0, 2, 5, 2)
	shade(im, Rect2i(0, 2 * T, w, 4), Color(1, 0.92, 0.88), 0.08)
	vgrad(im, Rect2i(0, 2 * T, w, 8), Color(0.24, 0.08, 0.06), 0.26, 0.0)
	# 白色门楣板 + 双开仓门
	var trim := load_png("orchard/native/walls/barn_wall_white_trim.png")
	if trim != null:
		var tpart := up(trim).get_region(Rect2i(0, 0, T, 8))
		for x in range(0, w, T):
			im.blend_rect(tpart, Rect2i(Vector2i.ZERO, tpart.get_size()), Vector2i(x, 2 * T))
	put(im, "orchard/native/walls/barn_door.png", 1, 2)
	put(im, "orchard/native/walls/barn_door.png", 2, 2)
	put(im, "forest/native/village/window.png", 0, 2)
	put(im, "forest/native/village/window.png", 4, 2)
	_foundation(im, "orchard/native/walls/stone_foundation.png", 4 * T - 8, 8)
	save(im, "building_warehouse.png")


func _workshop() -> void:
	var w := 5 * T
	var im := canvas(w, 4 * T)
	# 石板顶 + 原木墙：作坊比住屋更“硬”，与农舍的茅草/仓库的红漆拉开
	fill(im, "forest/native/village/roof_slate.png", 0, 0, 5, 2)
	shade(im, Rect2i(0, 0, w, 5), Color(1, 1, 1), 0.12)
	vgrad(im, Rect2i(0, 2 * T - 12, w, 12), Color(0.1, 0.11, 0.14), 0.0, 0.4)
	fill(im, "forest/native/village/wall_log.png", 0, 2, 5, 2)
	vgrad(im, Rect2i(0, 2 * T, w, 8), Color(0.2, 0.14, 0.08), 0.28, 0.0)
	put(im, "forest/native/village/window_shutters.png", 0, 2)
	put(im, "forest/native/village/window_shutters.png", 4, 2)
	put(im, "orchard/native/walls/barn_door.png", 1, 2)
	put(im, "orchard/native/walls/barn_door.png", 2, 2)
	# 门楣木牌：一把锯子的剪影，远远就能认出是工坊
	var sign := canvas(52, 12)
	sign.fill(Color(0.34, 0.22, 0.12))
	sign.fill_rect(Rect2i(2, 2, 48, 1), Color(0.62, 0.46, 0.28))
	sign.fill_rect(Rect2i(2, 9, 48, 1), Color(0.2, 0.12, 0.06))
	for i in 16:
		sign.set_pixel(26 + i, 5, Color(0.86, 0.86, 0.8))
	for i in 5:
		sign.set_pixel(26 + i, 6, Color(0.72, 0.72, 0.66))
	sign.fill_rect(Rect2i(18, 4, 6, 1), Color(0.42, 0.3, 0.18))
	sign.fill_rect(Rect2i(18, 5, 8, 3), Color(0.5, 0.36, 0.22))
	place(im, sign, 38, T + 8)
	_foundation(im, "orchard/native/walls/stone_foundation.png", 4 * T - 8, 8)
	save(im, "building_workshop.png")


func _storage() -> void:
	var w := 4 * T
	var im := canvas(w, 3 * T)
	fill(im, "orchard/native/walls/roof_thatch.png", 0, 0, 4, 1)
	shade(im, Rect2i(0, 0, w, 4), Color(1, 1, 0.94), 0.14)
	vgrad(im, Rect2i(0, T - 10, w, 10), Color(0.2, 0.14, 0.06), 0.0, 0.36)
	# 石墙小仓：防潮，和住屋的木/灰泥墙区分开
	fill(im, "orchard/native/walls/farmhouse_wall_stone.png", 0, 1, 4, 2)
	vgrad(im, Rect2i(0, T, w, 6), Color(0.22, 0.2, 0.16), 0.26, 0.0)
	put(im, "orchard/native/walls/window_brown.png", 0, 1)
	put(im, "forest/native/village/door_wood.png", 1, 1)
	put(im, "orchard/native/walls/window_brown.png", 3, 1)
	_foundation(im, "orchard/native/walls/stone_foundation.png", 3 * T - 8, 8)
	save(im, "building_storage.png")


func _workroom() -> void:
	var w := 4 * T
	var im := canvas(w, 3 * T)
	fill(im, "orchard/native/walls/roof_brown.png", 0, 0, 4, 1)
	shade(im, Rect2i(0, 0, w, 4), Color(1, 0.98, 0.92), 0.12)
	vgrad(im, Rect2i(0, T - 10, w, 10), Color(0.22, 0.12, 0.06), 0.0, 0.34)
	# 木筋墙（timber frame）：像从农舍接出来的一间偏房
	fill(im, "forest/native/village/wall_timber_frame.png", 0, 1, 4, 2)
	vgrad(im, Rect2i(0, T, w, 6), Color(0.24, 0.16, 0.1), 0.24, 0.0)
	put(im, "orchard/native/walls/door_wood.png", 1, 1)
	put(im, "forest/native/village/window.png", 3, 1)
	put(im, "forest/native/village/window.png", 0, 1)
	_foundation(im, "orchard/native/walls/stone_foundation.png", 3 * T - 8, 8)
	save(im, "building_workroom.png")


func _shop() -> void:
	var w := 4 * T
	var im := canvas(w, 3 * T)
	fill(im, "orchard/native/walls/roof_red.png", 0, 0, 4, 1)
	shade(im, Rect2i(0, 0, w, 4), Color(1, 0.95, 0.9), 0.16)
	vgrad(im, Rect2i(0, T - 10, w, 10), Color(0.25, 0.1, 0.08), 0.0, 0.36)
	fill(im, "forest/native/village/wall_plaster_white.png", 0, 1, 4, 2)
	vgrad(im, Rect2i(0, T, w, 6), Color(0.3, 0.26, 0.2), 0.24, 0.0)
	# 门窗（先贴墙，再压雨棚）
	put(im, "orchard/native/walls/door_red.png", 1, 1)
	put(im, "orchard/native/walls/window_white.png", 3, 1)
	put(im, "orchard/native/walls/window_white.png", 0, 1)
	# 条纹雨棚：只露 10 像素，不盖住门窗
	for i in 8:
		var c := Color(0.86, 0.36, 0.3) if i % 2 == 0 else Color(0.96, 0.9, 0.76)
		var strip := canvas(16, 16)
		strip.fill(c)
		im.blend_rect(upn(strip, 2).get_region(Rect2i(0, 0, T, 10)),
			Rect2i(0, 0, T, 10), Vector2i(i * T, T))
	vgrad(im, Rect2i(0, T + 10, w, 4), Color(0.2, 0.12, 0.1), 0.28, 0.0)
	_foundation(im, "orchard/native/walls/stone_foundation.png", 3 * T - 8, 8)
	# 门楣上的小招牌
	var sign := canvas(40, 10)
	sign.fill(Color(0.36, 0.24, 0.14))
	for x in range(2, 38):
		sign.set_pixel(x, 1, Color(0.6, 0.45, 0.28))
		sign.set_pixel(x, 8, Color(0.22, 0.14, 0.08))
	place(im, sign, 44, T + 12)
	save(im, "building_shop.png")


# ---------------------------------------------------------------- 9 阴影贴图
## 建筑与家具的落影用一张软阴影图，代码里按尺寸缩放，不改素材本身
func _pack_shadows() -> void:
	var b := canvas(128, 48)
	ellipse(b, 64, 24, 62, 22, Color(0.05, 0.07, 0.04), 0.42)
	save(b, "shadow_building.png")
	var p := canvas(32, 16)
	ellipse(p, 16, 8, 15, 7, Color(0.05, 0.07, 0.04), 0.34)
	save(p, "shadow_prop.png")


# ---------------------------------------------------------------- 10 室内素材
## 房屋包里的地板 / 墙面 / 家具 / 门 / 人物都是 16×16 单图块，
## 这里合成一张 interior.png，并写 art/interior.json 清单（名称 → 图集坐标）。
## 房间数据 data/interiors.json 只写名称，不写死序号，加家具不用重排。
const INTERIOR_DIR := "house/native/"
const INTERIOR_COLS := 12
const INTERIOR_ITEMS := {
	"floor_oak": "floors/wood_floor_oak_1.png",
	"floor_oak_b": "floors/wood_floor_oak_2.png",
	"floor_parquet": "floors/parquet.png",
	"floor_stone": "floors/stone_flagstone.png",
	"floor_checker": "floors/tile_checker_bw.png",
	"floor_checker_red": "floors/tile_checker_red.png",
	"floor_carpet_red": "floors/carpet_red.png",
	"floor_carpet_green": "floors/carpet_green.png",
	"floor_dark": "floors/wood_floor_dark_1.png",
	"floor_tile_green": "floors/tile_kitchen_green.png",
	"floor_tile_blue": "floors/tile_bath_blue.png",
	"wall_top_light": "walls/wall_top_light.png",
	"wall_top_dark": "walls/wall_top_dark.png",
	"wall_top_brick": "walls/wall_top_brick.png",
	"wall_face_cream": "walls/wall_face_cream.png",
	"wall_face_brick": "walls/wall_face_brick.png",
	"wall_face_blue": "walls/wall_face_blue.png",
	"wall_face_pink": "walls/wall_face_pink.png",
	"wall_face_wood_panel": "walls/wall_face_wood_panel.png",
	"wall_shelf": "wall_decor/wall_shelf.png",
	"wall_clock": "wall_decor/wall_clock.png",
	"painting_landscape": "wall_decor/painting_landscape.png",
	"painting_sunset": "wall_decor/painting_sunset.png",
	"mirror": "wall_decor/mirror.png",
	"wall_sconce": "wall_decor/wall_sconce.png",
	"door_wood": "doors/door_wood.png",
	"door_red": "doors/door_red.png",
	"door_blue": "doors/door_blue.png",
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
	"npc_artisan": "characters/merchant.png",
	"npc_shop_clerk_xuhe": "characters/villager_woman.png",
	"cat_orange": "furniture/cat_orange.png",
	"dog_brown": "furniture/dog_brown.png",
}




## 商店店员许禾：16×16 手工像素（深栗色低马尾 + 鼠尾草绿上衣 + 米白围裙 + 深棕长裤）
func _draw_shop_clerk() -> Image:
	var im := canvas(16, 16)
	var hair := Color("#4a2f22")
	var hair_hi := Color("#6b4630")
	var skin := Color("#e8bd93")
	var green := Color("#7d9464")
	var green_dk := Color("#5f7349")
	var apron := Color("#e6ddc4")
	var pants := Color("#54402f")
	var shoe := Color("#2f241b")
	var ink := Color("#3a2a22")
	# 后面的头发 + 低马尾（轮廓与母亲的短卷发区分）
	for x in range(3, 13):
		for y in range(2, 9):
			im.set_pixel(x, y, hair)
	for y in range(7, 14):
		im.set_pixel(12, y, hair)
		im.set_pixel(13, y, hair if y < 12 else hair_hi)
	# 脸
	for x in range(5, 11):
		for y in range(4, 9):
			im.set_pixel(x, y, skin)
	# 刘海压住额头，两侧留出发丝
	for x in range(4, 12):
		im.set_pixel(x, 3, hair)
	for x in range(4, 7):
		im.set_pixel(x, 4, hair)
	for x in range(9, 12):
		im.set_pixel(x, 4, hair)
	im.set_pixel(4, 5, hair)
	im.set_pixel(11, 5, hair)
	im.set_pixel(5, 2, hair_hi)
	# 眉眼与嘴
	im.set_pixel(6, 6, ink)
	im.set_pixel(9, 6, ink)
	im.set_pixel(7, 8, Color("#c98f6a"))
	im.set_pixel(8, 8, Color("#c98f6a"))
	# 上衣
	for x in range(4, 12):
		for y in range(9, 14):
			im.set_pixel(x, y, green)
	for x in [4, 5, 10, 11]:
		im.set_pixel(x, 13, green_dk)
	# 手臂
	for y in range(10, 13):
		im.set_pixel(3, y, skin)
		im.set_pixel(12, y, skin)
	# 围裙（胸兜 + 裙摆 + 口袋）
	for x in range(6, 10):
		im.set_pixel(x, 9, apron)
		for y in range(10, 15):
			im.set_pixel(x, y, apron)
	im.set_pixel(6, 9, green_dk)
	im.set_pixel(9, 9, green_dk)
	im.set_pixel(7, 12, apron.darkened(0.18))
	im.set_pixel(8, 12, apron.darkened(0.18))
	im.set_pixel(6, 14, Color("#cfc3a3"))
	im.set_pixel(9, 14, Color("#cfc3a3"))
	# 长裤与鞋
	for x in range(5, 11):
		im.set_pixel(x, 14, pants)
		im.set_pixel(x, 15, pants)
	im.set_pixel(5, 15, shoe)
	im.set_pixel(10, 15, shoe)
	return im


func _pack_interior() -> void:
	var names: Array = INTERIOR_ITEMS.keys()
	names.sort()
	var rows := int(ceil(float(names.size()) / float(INTERIOR_COLS)))
	var im := canvas(INTERIOR_COLS * T, rows * T)
	var manifest: Dictionary = {}
	for i in names.size():
		var item_name := String(names[i])
		var rel := String(INTERIOR_ITEMS[item_name])
		# 工匠用森林包的行商贴图：围裙 + 工具袋，比父亲更像手艺人
		var big: Image = null
		if item_name == "npc_shop_clerk_xuhe":
			# 许禾：独立立绘，不复用母亲/路人换色（深栗色低马尾、鼠尾草绿上衣、米白围裙）
			big = up(_draw_shop_clerk())
		else:
			var src := load_png("forest/native/" + rel) if item_name == "npc_artisan" else load_png(INTERIOR_DIR + rel)
			if src == null:
				continue
			big = up(src)
		var px: int = (i % INTERIOR_COLS) * T
		var py: int = int(floor(float(i) / float(INTERIOR_COLS))) * T
		# 家具底部给一点接触阴影，避免整屋东西像贴纸一样浮在地板上
		if item_name.begins_with("bed") or item_name.begins_with("sofa") or item_name.begins_with("table") \
				or item_name.begins_with("kitchen") or item_name.begins_with("stove") \
				or item_name.begins_with("fridge") or item_name.begins_with("dresser") \
				or item_name.begins_with("wardrobe") or item_name.begins_with("bookshelf") \
				or item_name == "piano" or item_name == "fireplace":
			ellipse(im, float(px + T / 2), float(py + T - 4), 13.0, 3.0, Color(0.08, 0.06, 0.04), 0.3)
		place(im, big, px, py)
		manifest[item_name] = [px, py]
	# 宽版大件家具：床/沙发/地毯/长桌/操作台做成 2 格宽的一整块，
	# 左右两格各画这块图的一半，拼起来没有中缝（清单键名 "<name>#wide"）。
	var wide_start_row := rows
	var wide_i := 0
	for item in WIDE_ITEMS:
		var block := _wide_art(String(item[0]), String(item[1]), item[2], item[3])
		if block == null:
			continue
		var col := (wide_i % 6) * 2
		var row := wide_start_row + int(floor(float(wide_i) / 6.0))
		if (row + 1) * T > im.get_height():
			var grown := canvas(im.get_width(), (row + 1) * T)
			grown.blit_rect(im, Rect2i(0, 0, im.get_width(), im.get_height()), Vector2i.ZERO)
			im = grown
		place(im, block, col * T, row * T)
		manifest[String(item[0]) + "#wide"] = [col * T, row * T]
		wide_i += 1
	save(im, "interior.png")
	# 给清单盖一个图集指纹：以后图集和清单被拆开替换（比如只手拷了 json 或 png），
	# 游戏里能立刻报「素材版本不一致」，而不是把钢琴画成花盆
	manifest["_meta"] = {"atlas_md5": FileAccess.get_md5(OUT + "interior.png"), "version": 3}
	var f := FileAccess.open(OUT + "interior.json", FileAccess.WRITE)
	if f == null:
		printerr("[pack] 无法写入 art/interior.json")
		return
	f.store_string(JSON.stringify(manifest, " "))
	f.close()


# ---------------------------------------------------------------- 11 宽版家具
## [名称, 类型, 主色, 暗色]。这些家具在数据里占横向两格，拼一块 32×16（16px 基准）的整图。
const WIDE_ITEMS := [
	["bed_red", "bed", Color8(192, 68, 60), Color8(95, 18, 41)],
	["bed_blue", "bed", Color8(74, 104, 176), Color8(41, 52, 110)],
	["sofa_red", "sofa", Color8(184, 64, 60), Color8(154, 48, 46)],
	["sofa_blue", "sofa", Color8(74, 104, 176), Color8(56, 76, 138)],
	["rug_red", "rug", Color8(184, 64, 60), Color8(232, 216, 176)],
	["rug_blue", "rug", Color8(74, 104, 176), Color8(232, 216, 176)],
	["table_wood", "table", Color8(168, 118, 74), Color8(117, 61, 42)],
	["kitchen_counter", "counter", Color8(241, 237, 222), Color8(149, 124, 107)],
	["dining_table_set", "dining", Color8(209, 177, 117), Color8(117, 61, 42)],
	["piano", "piano", Color8(240, 238, 228), Color8(34, 32, 40)],
]

const INK := Color8(38, 20, 26)
const PILLOW := Color8(252, 252, 252)
const PILLOW_SH := Color8(214, 208, 198)
const WOOD := Color8(179, 145, 86)


## 钢琴俯视：整块深色琴身 + 下沿一排白键与黑键，不再是一格 32×32 的小键盘
func _draw_piano(im: Image, main: Color, dark: Color) -> void:
	var w := im.get_width()
	var h := im.get_height()
	# 琴身
	for y in range(2, h - 5):
		for x in range(2, w - 2):
			_px(im, x, y, dark)
	# 掀开的琴盖高光
	for x in range(3, w - 3):
		_px(im, x, 3, dark.lightened(0.22))
	# 谱架
	for x in range(6, w - 6):
		_px(im, x, 6, Color8(96, 92, 104))
		_px(im, x, 7, Color8(58, 54, 66))
	# 键盘：白键铺底，黑键按 2-3 的节奏落在上半截
	for x in range(3, w - 3):
		for y in range(h - 5, h - 2):
			_px(im, x, y, main)
	# 白键之间露一道缝，读起来才是琴键而不是栅栏
	for x in range(3, w - 3):
		_px(im, x, h - 2, Color8(196, 192, 182))
	var key_x := 5
	while key_x < w - 4:
		for y in range(h - 5, h - 3):
			_px(im, key_x, y, dark)
		key_x += 3
	# 两侧琴腿
	for y in range(h - 2, h):
		for x in [3, 4, w - 5, w - 4]:
			_px(im, x, y, dark)


func _wide_art(_name: String, kind: String, main: Color, dark: Color) -> Image:
	var w := 32
	var h := 16
	var im := canvas(w, h)
	if kind == "dining":
		_draw_dining(im, main, dark)
		return up(im)
	match kind:
		"bed": _draw_bed(im, main, dark)
		"sofa": _draw_sofa(im, main, dark)
		"rug": _draw_rug(im, main, dark)
		"table": _draw_table(im, main, dark)
		"counter": _draw_counter(im, main, dark)
		"dining": _draw_dining(im, main, dark)
		"piano": _draw_piano(im, main, dark)
		_:
			return null
	# 外描边：整块共用一圈，拼起来不会有中缝
	for x in w:
		_px(im, x, 0, INK)
		_px(im, x, h - 1, INK)
	for y in h:
		_px(im, 0, y, INK)
		_px(im, w - 1, y, INK)
	return up(im)


func _px(im: Image, x: int, y: int, c: Color) -> void:
	if x >= 0 and y >= 0 and x < im.get_width() and y < im.get_height():
		im.set_pixel(x, y, c)


func _rect(im: Image, x0: int, y0: int, x1: int, y1: int, c: Color) -> void:
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			_px(im, x, y, c)


func _draw_bed(im: Image, main: Color, dark: Color) -> void:
	_rect(im, 1, 1, 30, 14, main)
	# 床架两端
	_rect(im, 1, 1, 2, 14, WOOD)
	_rect(im, 29, 1, 30, 14, WOOD)
	# 两只枕头
	_rect(im, 3, 2, 14, 5, PILLOW)
	_rect(im, 3, 5, 14, 5, PILLOW_SH)
	_rect(im, 17, 2, 28, 5, PILLOW)
	_rect(im, 17, 5, 28, 5, PILLOW_SH)
	# 被子：上沿一条深色压边，底部两行收暗，再补一道斜褶
	_rect(im, 3, 6, 28, 13, main)
	_rect(im, 3, 6, 28, 6, dark.lightened(0.2))
	_rect(im, 3, 12, 28, 13, main.darkened(0.12))
	for t in 6:
		_px(im, 7 + t, 11 - t, dark.lightened(0.12))
		_px(im, 21 + t, 11 - t, dark.lightened(0.12))


func _draw_sofa(im: Image, main: Color, dark: Color) -> void:
	_rect(im, 1, 1, 30, 13, main)
	# 靠背
	_rect(im, 1, 1, 30, 4, dark)
	_rect(im, 2, 1, 29, 1, dark.lightened(0.15))
	# 扶手
	_rect(im, 1, 1, 3, 12, dark.darkened(0.1))
	_rect(im, 28, 1, 30, 12, dark.darkened(0.1))
	# 坐垫（正中留一条缝，是「一张双人沙发」的沟，不是两张）
	_rect(im, 4, 5, 27, 11, main)
	_rect(im, 15, 5, 16, 11, dark)
	_rect(im, 5, 5, 14, 5, main.lightened(0.12))
	_rect(im, 17, 5, 26, 5, main.lightened(0.12))
	_rect(im, 4, 12, 27, 12, dark)
	_rect(im, 1, 13, 30, 14, dark.darkened(0.15))


func _draw_rug(im: Image, main: Color, trim: Color) -> void:
	_rect(im, 1, 1, 30, 14, main)
	_rect(im, 1, 1, 30, 1, trim)
	_rect(im, 1, 14, 30, 14, trim)
	_rect(im, 1, 1, 1, 14, trim)
	_rect(im, 30, 1, 30, 14, trim)
	# 中央菱形纹样（描边菱形，不是十字）
	for dy in range(-4, 5):
		var span: int = 4 - absi(dy)
		_px(im, 16 - span, 8 + dy, trim)
		_px(im, 16 + span, 8 + dy, trim)
	# 两端的短花饰
	for dy in range(-2, 3):
		_px(im, 6, 8 + dy, trim)
		_px(im, 25, 8 - dy, trim)


func _draw_table(im: Image, main: Color, dark: Color) -> void:
	_rect(im, 1, 1, 30, 14, main)
	for y in range(4, 15, 5):
		_rect(im, 1, y, 30, y, dark)
	_rect(im, 1, 1, 30, 1, main.lightened(0.18))
	_rect(im, 1, 14, 30, 14, dark.darkened(0.15))
	# 桌角
	_rect(im, 1, 1, 2, 2, dark)
	_rect(im, 29, 1, 30, 2, dark)
	_rect(im, 1, 13, 2, 14, dark)
	_rect(im, 29, 13, 30, 14, dark)


func _draw_counter(im: Image, main: Color, dark: Color) -> void:
	_rect(im, 1, 1, 30, 14, main)
	for y in range(2, 12):
		for x in range(2, 30):
			if (x * 5 + y * 7) % 23 == 0:
				_px(im, x, y, Color8(200, 184, 160))
	_rect(im, 1, 12, 30, 14, dark)
	_rect(im, 1, 12, 30, 12, dark.lightened(0.2))


func _draw_dining(im: Image, main: Color, dark: Color) -> void:
	# 两侧方凳：凳面 + 两条腿，比圆斑更清楚
	for cx in [5, 26]:
		_rect(im, cx - 3, 6, cx + 3, 9, main)
		_rect(im, cx - 3, 6, cx + 3, 6, main.lightened(0.2))
		_rect(im, cx - 3, 9, cx + 3, 9, dark)
		_rect(im, cx - 3, 10, cx - 2, 12, dark)
		_rect(im, cx + 2, 10, cx + 3, 12, dark)
	# 中间长桌
	_rect(im, 10, 3, 21, 13, main)
	_rect(im, 10, 3, 21, 3, main.lightened(0.2))
	_rect(im, 10, 12, 21, 13, dark)


# ---------------------------------------------------------------- 12 补画素材
## 马铃薯 / 生菜在五个素材包里都没有对应株型。之前借用胡萝卜和草莓的图，只做色偏，
## 结果田里四种作物看起来是同一株。这里按素材包同一套语言（16×16、深色描边、三档明暗）
## 补画两套四阶段株型和四个图标，像素数据直接写在代码里，换机器重打包结果一致。

const GEN_PALETTE := {
	".": Color(0, 0, 0, 0),
	"o": Color8(34, 22, 16),
	"g": Color8(74, 132, 58),
	"G": Color8(118, 176, 84),
	"l": Color8(156, 202, 110),
	"d": Color8(44, 92, 44),
	"b": Color8(140, 96, 52),
	"B": Color8(186, 140, 84),
	"n": Color8(110, 72, 40),
	"p": Color8(240, 232, 208),
	"P": Color8(208, 192, 158),
	"w": Color8(246, 246, 230),
	"h": Color8(214, 216, 220),
	"s": Color8(176, 178, 182),
	"S": Color8(132, 134, 140),
	"t": Color8(88, 90, 96),
	"r": Color8(168, 44, 56),
	"R": Color8(216, 96, 84),
}

const GEN_CROPS := {
	"potato": {
		1: [
			"................", "................", "................", "................",
			"................", "................", "................", "................",
			".......oo.......", "......oGgo......", ".....oGggdo.....", ".....ogggdo.....",
			"......oooo......", ".......bb.......", "......obbo......", "................",
		],
		2: [
			"................", "................", "................", "................",
			"................", "......oo.oo.....", ".....oGgoGgo....", "....oGggggggo...",
			"....ogggggggo...", "....oGgggggdo...", ".....oggggdo....", "......oddo......",
			"......obbo......", ".....oBBbbo.....", "......oooo......", "................",
		],
		3: [
			"................", "................", ".....oo..oo.....", "....oGGooGGo....",
			"...oGggggggdo...", "..oGggogggggdo..", "..ogggggogggdo..", "..oGggggggggdo..",
			"...oGgggggggo...", "....oGggggdo....", "...o.oddddo.o...", "..oBboobbooBbo..",
			"..oBBboobboBBo..", "...obbboobbbo...", "....ooo..ooo....", "................",
		],
		4: [
			"................", ".....oo..oo.....", "....oGGooGGo....", "...oGgggggggo...",
			"..oGgogggggggo..", "..ogggggogggggo.", "..oGggggggggggo.", "..oGgglggggggdo.",
			"...oGgglggggdo..", "....oGggggggdo..", "...o.oddddo.o...", "..oBBboobboBBo..",
			".oBBBboobboBBBo.", "..obbbboobbbbo..", "...oooo..oooo...", "................",
		],
	},
	"lettuce": {
		1: [
			"................", "................", "................", "................",
			"................", "................", "................", "................",
			"......oo.oo.....", ".....oGGoGGo....", "....olGGGGggo...", "...olGGllGGggo..",
			"...oGGlGGGggdo..", "....oGggggggdo..", ".....oGggggdo...", "......oooooo....",
		],
		2: [
			"................", "................", "................", "................",
			"................", "................", "......oooo......", ".....olGGgo.....",
			"....olGGggdo....", "....oGggggdo....", ".....oGggdo.....", "......oddo......",
			".......oo.......", "................", "................", "................",
		],
		3: [
			"................", "................", "................", "................",
			"................", ".....oooooo.....", "...oolGGGGloo...", "..olGGllGGggdo..",
			"..oGGlGGGggggo..", "..oGggggggggdo..", "...oGggggggdo...", "....oGggggdo....",
			".....oddddo.....", "......oooo......", "................", "................",
		],
		4: [
			"................", "................", "....oooooooo....", "..oolllllllloo..",
			".olGGllllllGGgo.", ".olGGlGGGGlGGgo.", ".oGGlGGllGGlGgo.", ".oGGlGGllGGlGgo.",
			".oGGlGGGGGGlGgo.", ".oGgglGGGGlggdo.", "..oGggllllggdo..", "..oGggggggggdo..",
			"...oGggggggdo...", "....oooooooo....", "................", "................",
		],
	},
}

const GEN_ICONS := {
	"crop_potato": [
		"................", "................", "................", ".....oooooo.....",
		"...ooBBBBBBoo...", "..oBBBBBBBBBBo..", ".oBBoBBBBBoBBBo.", ".oBBBBBBBBBBBBo.",
		".oBoBBBBBBBoBBo.", ".oBBBBBBBBBBBBo.", ".oBBBoBBBBBBBBo.", "..oBBBBBBBBBBo..",
		"...ooBBBBBBoo...", ".....oooooo.....", "................", "................",
	],
	"crop_lettuce": [
		"................", "................", ".....oooooo.....", "...oolllllGoo...",
		"..olllGGGllGgo..", ".olllGGGGGGlGgo.", ".olGGGGGGGGGlgo.", ".oGGGGGllGGGGgo.",
		".oGGGGlGGGlGGgo.", ".oGGGGGGGGGGgdo.", "..oGGGGGGGGgdo..", "..oGGGGGGGGgdo..",
		"...oGGGGGggdo...", "....oooooooo....", "................", "................",
	],
	"seed_potato": [
		"................", "......oooo......", ".....oPPPPo.....", "....oooooooo....",
		"....opppppppo...", "....opBBBBBBo...", "....opBoBBBBo...", "....opBBBBBBo...",
		"....opBBBBBBo...", "....opBBBBBBo...", "....oooooooo....", "....oPPPPPPo....",
		"................", "................", "................", "................",
	],
	"seed_lettuce": [
		"................", "......oooo......", ".....oPPPPo.....", "....oooooooo....",
		"....opppppppo...", "....opGGGGGGo...", "....opGlGGGGo...", "....opGGGGGGo...",
		"....opGGGGGGo...", "....opGGGGGGo...", "....oooooooo....", "....oPPPPPPo....",
		"................", "................", "................", "................",
	],
	"stone": [
		"................", "................", ".....oooooo.....", "...oohhhhssso...",
		"..ohhhhhssssSo..", ".ohhhsssssssSSo.", ".ohhssssssssSSo.", ".osssssssssStSo.",
		".ossssssssSttSo.", "..oSSssssSttSo..", "..oSSSsssSttSo..", "...oSSSStttSo...",
		"....oooooooo....", "................", "................", "................",
	],
	"flour": [
		"................", "................", "....oooooooo....", "...opPPPPPPpo...",
		"..opPPPPPPPPpo..", "..oPppppppppPo..", "..oPppppppppPo..", "..oPppppppppPo..",
		"..oPppppppppPo..", "..oPppppppppPo..", "..oPppppppppPo..", "..oPppppppppPo..",
		"..oPppppppppPo..", "...oPPPPPPPPo...", "....oooooooo....", "................",
	],
	"bread": [
		"................", "................", "....oooooooo....", "..ooBBBBBBBBoo..",
		".oBBBBBBBBBBBBo.", "oBBnBBBBBBnBBBBo", "oBBBBBBBBBBBBBBo", "oBnBBBBBBBBBnBBo",
		"oBBBBBBBBBBBBBBo", "oBnBBBBBBBBBnBBo", ".oBBBBBBBBBBBBo.", "..oBBBBBBBBBBo..",
		"...oooooooooo...", "................", "................", "................",
	],
	"jam": [
		"................", "................", ".....oooooo.....", "....oRRRRRRo....",
		"...oRRRRRRRRo...", "...oooooooooo...", "..orrrrrrrrrro..", "..orrrrrrrrrro..",
		"..orrrrrrrrrro..", "..orrrrrrrrrro..", "..orrrrrrrrrro..", "..orrrrrrrrrro..",
		"..orrrrrrrrrro..", "..oooooooooooo..", "................", "................",
	],
	"plank": [
		"................", "................", "..oooooooooooo..", "..oBBBBBBBBBBo..",
		"..oBbnBBBBBBBo..", "..oBbnBBBBBBBo..", "..oBBBBBBBBBBo..", "..oooooooooooo..",
		"..oBBBBBBBBBBo..", "..oBBBBBBnBBBo..", "..oBBBBBBnBBBo..", "..oBBBBBBBBBBo..",
		"..oooooooooooo..", "................", "................", "................",
	],
}


func _pixel_art(rows: Array) -> Image:
	var im := canvas(16, 16)
	for y in rows.size():
		var line := String(rows[y])
		for x in mini(line.length(), 16):
			var ch := line[x]
			if ch == ".":
				continue
			if not GEN_PALETTE.has(ch):
				continue
			im.set_pixel(x, y, GEN_PALETTE[ch])
	return im


func _gen_stage(crop: String, stage: int) -> Image:
	if not GEN_CROPS.has(crop):
		_missing.append("gen:%s" % crop)
		return null
	var table: Dictionary = GEN_CROPS[crop]
	var s: int = clampi(stage, 1, 4)
	return _pixel_art(table[s])


# ---------------------------------------------------------------- 13 UI 九宫格
## 面板/格子/按钮都是 48×48、留 12px 边距的九宫格：木框 + 纸面 + 内凹高光。
## 颜色直接画进贴图，主题里不再用 modulate 染色，避免木框被染成一片米色。
const UI_INK := Color8(58, 44, 28)
const UI_WOOD := Color8(146, 108, 70)
const UI_WOOD_L := Color8(188, 146, 100)
const UI_WOOD_D := Color8(96, 70, 44)
const UI_PAPER := Color8(243, 232, 205)
const UI_PAPER_D := Color8(235, 219, 186)
const UI_PAPER_S := Color8(206, 182, 144)
const UI_CREAM := Color8(253, 248, 232)


func _ui_rect(im: Image, x0: int, y0: int, x1: int, y1: int, c: Color) -> void:
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			_px(im, x, y, c)


func _ui_bevel(im: Image, r: Rect2i, light: Color, dark: Color) -> void:
	var x0 := r.position.x
	var y0 := r.position.y
	var x1 := x0 + r.size.x - 1
	var y1 := y0 + r.size.y - 1
	for x in range(x0, x1 + 1):
		_px(im, x, y0, light)
		_px(im, x, y1, dark)
	for y in range(y0, y1 + 1):
		_px(im, x0, y, light)
		_px(im, x1, y, dark)


func _pack_ui() -> void:
	# 面板：木框 + 纸面 + 四角铆钉
	var panel := canvas(48, 48)
	_ui_rect(panel, 0, 0, 47, 47, UI_PAPER)
	_ui_rect(panel, 2, 2, 45, 45, UI_WOOD)
	_ui_rect(panel, 6, 6, 41, 41, UI_PAPER)
	for x in range(8, 40, 7):
		_px(panel, x, 3, UI_WOOD_D)
		_px(panel, x + 2, 4, UI_WOOD_D)
		_px(panel, x, 44, UI_WOOD_L)
	_ui_bevel(panel, Rect2i(2, 2, 44, 44), UI_WOOD_L, UI_WOOD_D)
	_ui_bevel(panel, Rect2i(6, 6, 36, 36), UI_CREAM, UI_PAPER_S)
	for c in [Vector2i(4, 4), Vector2i(43, 4), Vector2i(4, 43), Vector2i(43, 43)]:
		_ui_rect(panel, c.x - 1, c.y - 1, c.x + 1, c.y + 1, UI_WOOD_D)
		_px(panel, c.x, c.y, UI_WOOD_L)
	_ui_bevel(panel, Rect2i(0, 0, 48, 48), UI_INK, UI_INK)
	save(panel, "ui_panel.png")

	# 格子：内凹 —— 上左压暗、下右提亮，东西放进去才像"摆在格子里"
	var slot := canvas(48, 48)
	_ui_rect(slot, 0, 0, 47, 47, UI_PAPER_D)
	_ui_bevel(slot, Rect2i(2, 2, 44, 44), Color8(196, 174, 138), UI_PAPER_D)
	_ui_bevel(slot, Rect2i(3, 3, 42, 42), UI_PAPER_S, UI_CREAM)
	_ui_bevel(slot, Rect2i(0, 0, 48, 48), UI_INK, UI_INK)
	save(slot, "ui_slot.png")

	# 按钮：纸面木边 —— 深色文字压在米色纸上才读得清
	var btn := canvas(48, 48)
	_ui_rect(btn, 0, 0, 47, 47, UI_PAPER)
	_ui_rect(btn, 2, 2, 45, 45, UI_WOOD)
	_ui_rect(btn, 6, 6, 41, 41, UI_PAPER)
	_ui_bevel(btn, Rect2i(6, 6, 36, 36), UI_CREAM, UI_PAPER_S)
	_ui_rect(btn, 4, 42, 43, 43, UI_WOOD_D)
	_ui_bevel(btn, Rect2i(0, 0, 48, 48), UI_INK, UI_INK)
	save(btn, "ui_button.png")

	# 交互光标：清单登记为正式资源，pack 路径也必须生成；
	# 否则干净克隆 + assets/packs 的机器会缺 art/cursor.png（Windows 首验曾因此 59/1）。
	var cur := canvas(32, 32)
	for i in 32:
		_px(cur, i, 0, Color("#ffe9a3"))
		_px(cur, i, 31, Color("#ffe9a3"))
		_px(cur, 0, i, Color("#ffe9a3"))
		_px(cur, 31, i, Color("#ffe9a3"))
	_ui_rect(cur, 1, 1, 30, 1, Color(1, 0.92, 0.64, 0.45))
	_ui_rect(cur, 1, 30, 30, 1, Color(1, 0.92, 0.64, 0.45))
	_ui_rect(cur, 1, 1, 1, 30, Color(1, 0.92, 0.64, 0.45))
	_ui_rect(cur, 30, 1, 1, 30, Color(1, 0.92, 0.64, 0.45))
	save(cur, "cursor.png")
