extends RefCounted
## crop_atlas 1.0.0 —— 读取 data/crops.json，按当前作物数量与配方阶段生成作物预览图集。
## 只写 ARTGEN 预览目录；输出附 atlas manifest（帧 id=crop_<id>:<stage>）。

const GENERATOR_ID := "crop_atlas"
const GENERATOR_VERSION := "1.0.0"
const CROPS_PATH := "res://data/crops.json"
const STAGE_COUNT := 5

const STYLES := {
	"wheat": ["wheat", "#a39a4b", "#dcc061"],
	"wheat_durum": ["wheat", "#b0a04a", "#e2c25c"],
	"corn": ["corn", "#5d8f3a", "#e0b94f"],
	"potato": ["root", "#4f7f38", "#c9a76a"],
	"carrot": ["root", "#5b934a", "#d9732f"],
	"tomato": ["tomato", "#3f7a38", "#cf4a3a"],
	"tomato_cherry": ["tomato", "#39703a", "#d94a3a"],
	"strawberry": ["strawberry", "#4a8a42", "#cf3f46"],
	"pumpkin": ["vine", "#4f7a34", "#d97a2b"],
	"lettuce": ["lettuce", "#7ab85c", "#a8d67a"],
	"lettuce_ice": ["iceberg", "#6fae56", "#c9e6b0"],
	"soybean": ["soybean", "#4b8740", "#d9e89b"],
}
const FAMILY_FORMS := {
	"cereal": "wheat", "solanaceous": "tomato", "root": "root",
	"rosaceous": "strawberry", "cucurbit": "vine", "leafy": "lettuce", "legume": "soybean",
}


static func version() -> String:
	return GENERATOR_VERSION


## 返回 {"ok", "images", "manifest", "width", "height", "errors"}
static func generate(recipe: Dictionary, profile_data: Dictionary) -> Dictionary:
	var raw := FileAccess.get_file_as_string(CROPS_PATH)
	var parsed: Variant = JSON.parse_string(raw)
	if typeof(parsed) != TYPE_ARRAY:
		return {"ok": false, "images": {}, "errors": ["data/crops.json 无法解析"]}
	var crops: Array = parsed
	if crops.is_empty():
		return {"ok": false, "images": {}, "errors": ["data/crops.json 没有作物"]}
	var params: Dictionary = recipe.get("parameters", {})
	var stage_count := clampi(int(params.get("stage_count", STAGE_COUNT)), 1, STAGE_COUNT)
	var profile_script = preload("res://tools/art_generation/core/visual_profile.gd")
	var profile = profile_script.new(profile_data)
	var tile := profile.tile_px()
	var layout := String(params.get("layout", "all"))
	var art_slots := layout == "art_slots"
	var slots: Array = []
	var cols := 0
	var rows := stage_count
	if art_slots:
		# 正式图集按 data/crops.json 的 art 列号合并变种；列数由最大 art 列号决定，额外行用于收割后状态。
		var by_art: Dictionary = {}
		var max_art := -1
		for crop in crops:
			var art := int((crop as Dictionary).get("art", -1))
			if art < 0:
				continue
			if not by_art.has(art):
				by_art[art] = crop
			max_art = maxi(max_art, art)
		if max_art < 0:
			return {"ok": false, "images": {}, "errors": ["crops.json 没有 art 列号"]}
		cols = max_art + 1
		for i in range(cols):
			if not by_art.has(i):
				return {"ok": false, "images": {}, "errors": ["art 列号缺档：%d" % i]}
			slots.append(by_art[i])
		rows = clampi(int(params.get("rows", stage_count + 1)), stage_count, 8)
	else:
		slots = crops
		cols = crops.size()
	var image := Image.create(cols * tile, rows * tile, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var frames: Array = []
	for ci in range(cols):
		var crop: Dictionary = slots[ci]
		var cid := String(crop.get("id", ""))
		var stages: Array = crop.get("stages", [])
		var style: Array = _style_for(cid, String(crop.get("family", "")))
		for stage in range(rows):
			var ox := ci * tile
			var oy := stage * tile
			# 每格先画在独立画布，避免高株/影子跨格污染相邻帧
			var cell := Image.create(tile, tile, false, Image.FORMAT_RGBA8)
			cell.fill(Color(0, 0, 0, 0))
			if stage < stage_count:
				_draw_crop(cell, 0, 0, tile, style, stage, cid)
			else:
				_draw_stubble(cell, 0, 0, tile, style)
			image.blit_rect(cell, Rect2i(0, 0, tile, tile), Vector2i(ox, oy))
			frames.append({
				"id": "crop_%s:%s" % [cid, str(stage) if stage < stage_count else "harvested"],
				"col": ci,
				"row": stage,
				"crop_id": cid,
				"stage": mini(stage, stage_count - 1),
				"stage_name": String((stages[stage] as Dictionary).get("name", "")) if stage < stages.size() else "收割后",
			})
	var output := String((recipe.get("outputs", ["crops_preview.png"]) as Array)[0])
	var manifest := {
		"schema_version": 1,
		"recipe_id": String(recipe.get("recipe_id", "")),
		"recipe_version": int(recipe.get("recipe_version", 1)),
		"generator_id": GENERATOR_ID,
		"generator_version": GENERATOR_VERSION,
		"profile_id": String(profile_data.get("profile_id", "")),
		"seed": int(recipe.get("seed", -1)),
		"inputs": [{"path": CROPS_PATH, "sha256": FileAccess.get_sha256(CROPS_PATH)}],
		"atlases": [{
			"file": output,
			"width": cols * tile,
			"height": rows * tile,
			"cell": {"w": tile, "h": tile},
			"columns": cols,
			"rows": rows,
			"frames": frames,
		}],
	}
	return {"ok": true, "images": {output: image}, "manifest": manifest,
		"width": cols * tile, "height": rows * tile, "errors": []}


static func _style_for(cid: String, family: String) -> Array:
	if STYLES.has(cid):
		return STYLES[cid]
	return [String(FAMILY_FORMS.get(family, "bush")), "#4f8a3f", "#cfb45a"]


static func _draw_crop(img: Image, ox: int, oy: int, tile: int, style: Array, stage: int, cid: String) -> void:
	var form := String(style[0])
	var leaf := Color(String(style[1]))
	var accent := Color(String(style[2]))
	var cx := ox + tile / 2
	var bottom := oy + tile - 4
	var heights := [3, 9, 15, 20, 25]
	var h: int = heights[clampi(stage, 0, 4)]
	_disc(img, cx, bottom, 3.0, Color(0, 0, 0, 0.10))
	if stage == 0:
		_seed_row(img, cx, bottom, leaf, accent)
		return
	match form:
		"tall":
			_tall(img, cx, bottom, h, stage, leaf, accent, cid)
		"wheat":
			_wheat(img, cx, bottom, h, stage, leaf, accent)
		"corn":
			_corn(img, cx, bottom, h, stage, leaf, accent)
		"tomato":
			_tomato(img, cx, bottom, h, stage, leaf, accent)
		"strawberry":
			_strawberry(img, cx, bottom, h, stage, leaf, accent)
		"lettuce":
			_lettuce(img, cx, bottom, stage, leaf, accent)
		"iceberg":
			_iceberg(img, cx, bottom, stage, leaf, accent)
		"soybean":
			_soybean(img, cx, bottom, h, stage, leaf, accent)
		"root":
			_root(img, cx, bottom, h, stage, leaf, accent)
		"bush":
			_bush(img, cx, bottom, h, stage, leaf, accent, cid)
		"low":
			_low(img, cx, bottom, h, stage, leaf, accent)
		"vine":
			_vine(img, cx, bottom, h, stage, leaf, accent)
		"rosette":
			_rosette(img, cx, bottom, h, stage, leaf, accent)
		_:
			_bush(img, cx, bottom, h, stage, leaf, accent, cid)


static func _seed_row(img: Image, cx: int, bottom: int, leaf: Color, accent: Color) -> void:
	for i in range(3):
		var x := cx - 9 + i * 7
		var y := bottom - 7 + (i % 2) * 3
		_ellipse(img, x, y, 3, 4, accent.darkened(0.08))
		_ellipse(img, x, y, 2, 2, accent.lightened(0.18))
	_px(img, cx, bottom - 13, leaf)
	_px(img, cx, bottom - 14, leaf.lightened(0.15))


static func _tall(img: Image, cx: int, bottom: int, h: int, stage: int, leaf: Color, accent: Color, cid: String) -> void:
	for k in range(2):
		var sx := cx - 2 + k * 4
		_line(img, sx, bottom - 1, sx, bottom - h, leaf.darkened(0.18))
		for i in range(2, h - 2, 3):
			var side := -1 if i % 2 == 0 else 1
			var lw := 2 + int(float(i) / float(maxi(h, 1)) * 3.0)
			for j in range(lw):
				_px(img, sx + side * (1 + j), bottom - i, leaf.lightened(0.06))
	if stage >= 3:
		if cid == "corn":
			_ellipse(img, cx + 2, bottom - h + 4, 2, 5, accent)
			_px(img, cx + 2, bottom - h + 3, accent.lightened(0.2))
		else:
			for e in range(2 if stage == 3 else 4):
				var ey := bottom - h + e * 4 + 2
				_rect(img, cx - 1 + (e % 2) * 4, ey, 2, 4, accent)
				_px(img, cx - 1 + (e % 2) * 4, ey - 1, accent.lightened(0.18))


## 麦类：三根细秆、窄叶、顶部小穗，整体窄而高
static func _wheat(img: Image, cx: int, bottom: int, h: int, stage: int, leaf: Color, accent: Color) -> void:
	for k in range(3):
		var sx := cx - 3 + k * 3
		_thick_line(img, sx, bottom - 1, sx + (k - 1), bottom - h, leaf.darkened(0.2), 1)
		for i in range(3, h - 3, 4):
			var side := -1 if i % 2 == 0 else 1
			var tip_x := sx + side * (2 + int(float(i) / float(maxi(h, 1)) * 3.0))
			_line(img, sx, bottom - i, tip_x, bottom - i - 1, leaf)
			_px(img, tip_x, bottom - i - 1, leaf.lightened(0.1))
	if stage >= 2:
		var spike := 5 if stage < 4 else 8
		for k in range(3):
			var sx := cx - 3 + k * 3
			for j in range(spike):
				var yy := bottom - h + j
				var half := 2 if j < spike - 2 else 1
				_rect(img, sx - half, yy, half * 2 + 1, 1, accent)
				_px(img, sx - half, yy, accent.darkened(0.14))
				_px(img, sx + half, yy, accent.lightened(0.14))
			_px(img, sx, bottom - h - 1, accent.lightened(0.2))
		if stage == 4:
			for k in range(3):
				_line(img, cx - 3 + k * 3, bottom - h - 2, cx - 4 + k * 3, bottom - h - 6,
					accent.lightened(0.25))
				_line(img, cx - 3 + k * 3, bottom - h - 2, cx - 2 + k * 3, bottom - h - 6,
					accent.lightened(0.25))


## 玉米：单根粗秆、宽叶外展、右侧大穗、顶部雄穗
static func _corn(img: Image, cx: int, bottom: int, h: int, stage: int, leaf: Color, accent: Color) -> void:
	_rect(img, cx - 1, bottom - h, 2, h, leaf.darkened(0.18))
	for i in range(3):
		var y0 := bottom - 8 - i * 5
		var side := -1 if i % 2 == 0 else 1
		var x1 := cx + side * (7 + stage)
		_thick_line(img, cx, y0, x1, y0 - 4, leaf.darkened(0.05), 2)
		_line(img, x1, y0 - 4, x1 + side * 2, y0 - 2, leaf.lightened(0.1))
	if stage >= 2:
		_leaf_blade(img, cx - 4, bottom - h * 0.62, -2.4, 8.0 + stage, 2.2, leaf)
		_leaf_blade(img, cx + 4, bottom - h * 0.72, -0.7, 8.0 + stage, 2.2, leaf.darkened(0.04))
	if stage >= 3:
		var cob_y := bottom - h + 7
		_ellipse(img, cx + 5, cob_y, 2, 5, accent)
		_rect(img, cx + 4, cob_y - 2, 1, 5, leaf.lightened(0.05))
		_rect(img, cx + 7, cob_y - 2, 1, 5, leaf.darkened(0.08))
		for j in range(3):
			_px(img, cx + 5, cob_y - 3 + j * 2, accent.lightened(0.2))
		if stage == 4:
			for k in range(3):
				_line(img, cx, bottom - h, cx - 3 + k * 3, bottom - h - 4, accent.lightened(0.25))


## 番茄：直立主茎、侧枝、叶片层，果实挂在枝上
static func _tomato(img: Image, cx: int, bottom: int, h: int, stage: int, leaf: Color, accent: Color) -> void:
	_thick_line(img, cx, bottom - 1, cx, bottom - h, leaf.darkened(0.22), 2)
	var nodes := 3 if stage < 4 else 4
	for i in range(nodes):
		var y := bottom - 5 - i * 4
		var side := -1 if i % 2 == 0 else 1
		var bx := cx + side * (5 + i % 2)
		_line(img, cx, y, bx, y - 2, leaf.darkened(0.15))
		_disc(img, bx, y - 3, 2.4, leaf)
		_disc(img, bx, y - 4, 1.5, leaf.lightened(0.12))
		if stage >= 3 and i < (2 if stage == 3 else 3):
			var fy := y + 1
			var fx := bx + side * 1
			_disc(img, fx, fy, 2.2, accent)
			_px(img, fx - 1, fy - 1, accent.lightened(0.28))
			_px(img, fx - 1, fy - 2, leaf.lightened(0.1))
			_px(img, fx, fy - 2, leaf.lightened(0.1))
			_px(img, fx + 1, fy - 2, leaf.lightened(0.1))
	if stage == 4:
		_line(img, cx, bottom - h, cx - 4, bottom - h - 3, leaf.darkened(0.1))
		_line(img, cx, bottom - h, cx + 4, bottom - h - 3, leaf.darkened(0.1))


## 草莓：贴地叶丛、矮冠、果实卧在地面
static func _strawberry(img: Image, cx: int, bottom: int, h: int, stage: int, leaf: Color, accent: Color) -> void:
	var r := 4.0 + stage * 1.1
	_disc(img, cx, bottom - 2, r, leaf.darkened(0.16))
	for i in range(5):
		var ang := -2.6 + float(i) * 0.65
		_leaf_blade(img, cx, bottom - 3, ang, 4.0 + stage * 1.4, 2.6, leaf if i % 2 == 0 else leaf.lightened(0.08))
	if stage >= 2:
		_disc(img, cx - 1, bottom - 5, r * 0.55, leaf.lightened(0.1))
	if stage >= 3:
		var berries := 3 if stage == 3 else 5
		for b in range(berries):
			var bx := cx - 7 + b * 3
			var by := bottom - 1 + (b % 2)
			_disc(img, bx, by, 1.8, accent)
			_px(img, bx, by - 2, leaf.lightened(0.2))
			_px(img, bx - 1, by, accent.lightened(0.25))
			_px(img, bx + 1, by + 1, accent.darkened(0.12))


## 生菜：松散外叶呈放射状，叶尖有波浪，中心开着
static func _lettuce(img: Image, cx: int, bottom: int, stage: int, leaf: Color, accent: Color) -> void:
	var blades := 11 + stage
	var length := 4.5 + stage * 1.9
	for i in range(blades):
		var ang := -PI + float(i) * (2.0 * PI / float(blades))
		var c := leaf.darkened(0.12) if i % 2 == 0 else leaf.lightened(0.10)
		_leaf_blade(img, cx, bottom - 4, ang, length, 3.4, c)
	for i in range(7):
		var ang := -PI + 0.28 + float(i) * (2.0 * PI / 7.0)
		_leaf_blade(img, cx, bottom - 5, ang, length * 0.66, 2.8, leaf.lightened(0.18))
	_disc(img, cx, bottom - 5, 2.4, accent)
	_disc(img, cx - 1, bottom - 6, 1.4, accent.lightened(0.25))


## 冰生菜：紧实球体，外叶包心，内部有清楚的分层环
static func _iceberg(img: Image, cx: int, bottom: int, stage: int, leaf: Color, accent: Color) -> void:
	var r := 4.0 + stage * 1.6
	_disc(img, cx, bottom - r - 1, r, leaf.darkened(0.2))
	_disc(img, cx - 1, bottom - r - 2, r * 0.82, leaf)
	_ring(img, cx - 1, bottom - r - 2, r * 0.68, leaf.darkened(0.12))
	_disc(img, cx - 2, bottom - r - 3, r * 0.5, leaf.lightened(0.18))
	_ring(img, cx - 2, bottom - r - 3, r * 0.38, leaf.lightened(0.28))
	_disc(img, cx - 2, bottom - r - 3, r * 0.18, accent)
	_leaf_blade(img, cx - 4, bottom - 2, -2.7, 6.0, 2.6, leaf.darkened(0.14))
	_leaf_blade(img, cx + 4, bottom - 2, -0.45, 6.0, 2.6, leaf.darkened(0.14))


## 大豆：直立茎、三出复叶、成串豆荚
static func _soybean(img: Image, cx: int, bottom: int, h: int, stage: int, leaf: Color, accent: Color) -> void:
	_thick_line(img, cx, bottom - 1, cx, bottom - h, leaf.darkened(0.24), 2)
	# 顶部冠层
	_disc(img, cx, bottom - h + 3, 2.8, leaf.lightened(0.1))
	_disc(img, cx - 2, bottom - h + 4, 2.2, leaf)
	_disc(img, cx + 2, bottom - h + 4, 2.2, leaf.darkened(0.05))
	# 三出复叶：每个节点一根侧枝 + 三片小叶
	for i in range(2):
		var y := bottom - 14 + i * 5
		var side := -1 if i % 2 == 0 else 1
		var bx := cx + side * 5
		_line(img, cx, y, bx, y - 3, leaf.darkened(0.16))
		for k in range(3):
			var ang := -1.35 + float(k) * 1.1
			var lx := bx + int(cos(ang) * 3.4)
			var ly := y - 4 + int(sin(ang) * 2.6)
			_disc(img, lx, ly, 2.4, leaf)
			_px(img, lx, ly - 1, leaf.lightened(0.14))
	# 豆荚：成串挂在茎两侧，浅色荚壳 + 豆粒凸起
	if stage >= 3:
		var pods := 3 if stage == 3 else 5
		for p in range(pods):
			var side := -1 if p % 2 == 0 else 1
			var px := cx + side * (3 + (p / 2) * 3)
			var py := bottom - 17 + (p / 2) * 4 + (p % 2) * 2
			_line(img, cx + side * 1, py - 3, px, py - 2, leaf.darkened(0.1))
			_ellipse(img, px, py, 2, 4, accent.darkened(0.22))
			_ellipse(img, px, py, 1, 3, accent)
			for b in range(3):
				_px(img, px, py - 2 + b * 2, accent.darkened(0.38))
			_px(img, px, py - 4, leaf.lightened(0.12))


## 正式图集第 6 行：收割后的残茬，保证每格非空且语义明确。
static func _draw_stubble(img: Image, ox: int, oy: int, tile: int, style: Array) -> void:
	var leaf := Color(String(style[1]))
	var accent := Color(String(style[2]))
	var cx := ox + tile / 2
	var bottom := oy + tile - 4
	_disc(img, cx, bottom, 4.0, Color(0.45, 0.33, 0.20, 0.16))
	for i in range(3):
		var x := cx - 5 + i * 5
		_rect(img, x, bottom - 4 - (i % 2), 1, 4 + (i % 2), Color("#8a6a3f"))
		_px(img, x, bottom - 5 - (i % 2), accent.darkened(0.2))
	for i in range(4):
		_px(img, cx - 6 + i * 4, bottom - 2 + (i % 2), leaf.darkened(0.15))
	_px(img, cx + 6, bottom - 3, leaf.darkened(0.2))


static func _root(img: Image, cx: int, bottom: int, h: int, stage: int, leaf: Color, accent: Color) -> void:
	for i in range(5):
		var a := -1.1 + float(i) * 0.55
		var lx := cx + int(sin(a) * (4.0 + stage))
		var ly := bottom - 6 - int(float(i % 3) * 2.0) - stage
		_line(img, cx, bottom - 2, lx, ly, leaf.darkened(0.15))
		_px(img, lx, ly - 1, leaf)
		if stage >= 3:
			_px(img, lx + 1, ly, leaf.lightened(0.12))
	if stage >= 3:
		var rr := 2.0 + (stage - 3) * 2.2
		_disc(img, cx, bottom - 2, rr, accent)
		_px(img, cx - 1, bottom - 2 - int(rr), accent.lightened(0.3))
		_px(img, cx, bottom - 1, accent.darkened(0.18))


static func _bush(img: Image, cx: int, bottom: int, h: int, stage: int, leaf: Color, accent: Color, cid: String) -> void:
	var r := 4.0 + stage * 1.5
	_disc(img, cx, bottom - h * 0.55, r, leaf.darkened(0.12))
	_disc(img, cx - 1, bottom - h * 0.62, r * 0.78, leaf)
	_disc(img, cx - 2, bottom - h * 0.70, r * 0.5, leaf.lightened(0.14))
	if stage >= 3:
		if cid == "soybean":
			for p in range(3 if stage == 3 else 6):
				var px := cx - int(r) + 3 + p * 4
				var py := bottom - h * 0.5 + (p % 2) * 4
				_ellipse(img, px, py, 1, 3, accent)
				_px(img, px, py, accent.lightened(0.28))
		else:
			for f in range(2 if stage == 3 else 5):
				var fx := cx - int(r) + 3 + (f * 5) % maxi(1, int(r) * 2 - 3)
				var fy := bottom - h * 0.5 + (f % 3) * 4 - 2
				_disc(img, fx, fy, 1.6, accent)
				_px(img, fx - 1, fy - 1, accent.lightened(0.3))


static func _low(img: Image, cx: int, bottom: int, h: int, stage: int, leaf: Color, accent: Color) -> void:
	var r := 3.0 + stage * 1.3
	_disc(img, cx, bottom - 3, r, leaf.darkened(0.15))
	_disc(img, cx - 1, bottom - 4, r * 0.7, leaf)
	if stage >= 3:
		for f in range(3 if stage == 3 else 6):
			var fx := cx - int(r) + 2 + (f * 4) % maxi(1, int(r) * 2 - 2)
			var fy := bottom - 2 + (f % 2) * 3
			_disc(img, fx, fy, 1.5, accent)
			_px(img, fx, fy - 1, accent.lightened(0.35))


static func _vine(img: Image, cx: int, bottom: int, h: int, stage: int, leaf: Color, accent: Color) -> void:
	for i in range(5):
		var vx := cx - 9 + i * 4
		_line(img, cx, bottom - 2, vx, bottom - 5, leaf.darkened(0.2))
		_disc(img, vx, bottom - 6, 2.0 + stage * 0.5, leaf)
	if stage >= 3:
		var rr := 3.0 + (stage - 3) * 3.0
		_disc(img, cx, bottom - int(rr * 0.5) - 2, rr, accent)
		_disc(img, cx - 1, bottom - int(rr * 0.5) - 3, rr * 0.5, accent.lightened(0.16))
		_px(img, cx, bottom - int(rr * 0.5) - 3 - int(rr), leaf.darkened(0.2))


static func _rosette(img: Image, cx: int, bottom: int, h: int, stage: int, leaf: Color, accent: Color) -> void:
	var r := 3.0 + stage * 1.7
	_disc(img, cx, bottom - r - 1, r, leaf.darkened(0.18))
	_disc(img, cx, bottom - r - 2, r * 0.75, leaf)
	_disc(img, cx - 1, bottom - r - 3, r * 0.45, leaf.lightened(0.18))
	if stage == 4:
		_disc(img, cx, bottom - r - 3, r * 0.28, accent)


static func _leaf_blade(img: Image, cx: int, cy: int, ang: float, length: float, width: float, c: Color) -> void:
	var steps := maxi(2, int(length))
	for t in range(steps + 1):
		var f := float(t) / float(steps)
		var x := cx + int(cos(ang) * length * f)
		var y := cy + int(sin(ang) * length * f)
		var w := maxf(0.6, width * (1.0 - f * 0.55))
		_disc(img, x, y, w, c)
		if t % 2 == 0:
			_px(img, x, y, c.lightened(0.12))


static func _ring(img: Image, cx: float, cy: float, r: float, c: Color) -> void:
	var ri := int(ceil(r))
	for y in range(int(cy) - ri, int(cy) + ri + 1):
		for x in range(int(cx) - ri, int(cx) + ri + 1):
			var d := sqrt(pow(float(x) - cx, 2.0) + pow(float(y) - cy, 2.0))
			if abs(d - r) < 0.85:
				_px(img, x, y, c)


# ---------------------------------------------------------------- 像素原语
static func _px(img: Image, x: int, y: int, c: Color) -> void:
	if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
		img.set_pixel(x, y, c)


static func _rect(img: Image, x: int, y: int, w: int, h: int, c: Color) -> void:
	for yy in range(maxi(0, y), mini(img.get_height(), y + h)):
		for xx in range(maxi(0, x), mini(img.get_width(), x + w)):
			img.set_pixel(xx, yy, c)


static func _line(img: Image, x0: int, y0: int, x1: int, y1: int, c: Color) -> void:
	var dx := absi(x1 - x0)
	var sx := 1 if x0 < x1 else -1
	var dy := -absi(y1 - y0)
	var sy := 1 if y0 < y1 else -1
	var err := dx + dy
	while true:
		_px(img, x0, y0, c)
		if x0 == x1 and y0 == y1:
			break
		var e2 := 2 * err
		if e2 >= dy:
			err += dy
			x0 += sx
		if e2 <= dx:
			err += dx
			y0 += sy


static func _thick_line(img: Image, x0: int, y0: int, x1: int, y1: int, c: Color, width: int) -> void:
	for ox in range(-(width - 1), width):
		for oy in range(-(width - 1), width):
			_line(img, x0 + ox, y0 + oy, x1 + ox, y1 + oy, c)


static func _disc(img: Image, cx: float, cy: float, r: float, c: Color) -> void:
	var ri := int(ceil(r))
	for y in range(int(cy) - ri, int(cy) + ri + 1):
		for x in range(int(cx) - ri, int(cx) + ri + 1):
			var dx := float(x) - cx
			var dy := float(y) - cy
			if dx * dx + dy * dy <= r * r:
				_px(img, x, y, c)


static func _ellipse(img: Image, x: int, y: int, rx: int, ry: int, c: Color) -> void:
	for yy in range(y - ry, y + ry + 1):
		for xx in range(x - rx, x + rx + 1):
			var nx := float(xx - x) / float(maxi(1, rx))
			var ny := float(yy - y) / float(maxi(1, ry))
			if nx * nx + ny * ny <= 1.0:
				_px(img, xx, yy, c)
