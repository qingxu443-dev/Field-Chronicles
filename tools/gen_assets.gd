extends SceneTree
## 程序化像素美术生成器（临时原创素材，风格统一，后续可替换为正式美术）
## 运行: godot --headless --path <project> --script res://tools/gen_assets.gd

const T := 32

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://art"))
	_gen_terrain()
	_gen_soil()
	_gen_crops()
	_gen_item_icons()
	_gen_shadows()
	_gen_objects()
	_gen_buildings()
	_gen_player()
	_gen_icons()
	_gen_ui()
	_gen_interior()
	print("[gen] all assets written to res://art")
	quit()

# ---------------------------------------------------------------- primitives
func new_img(w: int, h: int) -> Image:
	var im := Image.create(w, h, false, Image.FORMAT_RGBA8)
	im.fill(Color(0, 0, 0, 0))
	return im

func px(im: Image, x: int, y: int, c: Color) -> void:
	if x >= 0 and y >= 0 and x < im.get_width() and y < im.get_height():
		im.set_pixel(x, y, c)

func rect(im: Image, x: int, y: int, w: int, h: int, c: Color) -> void:
	for yy in range(y, y + h):
		for xx in range(x, x + w):
			px(im, xx, yy, c)

func disc(im: Image, cx: int, cy: int, r: float, c: Color) -> void:
	var ri := int(ceil(r))
	for yy in range(cy - ri, cy + ri + 1):
		for xx in range(cx - ri, cx + ri + 1):
			var dx := float(xx - cx)
			var dy := float(yy - cy)
			if dx * dx + dy * dy <= r * r:
				px(im, xx, yy, c)

func line(im: Image, x0: int, y0: int, x1: int, y1: int, c: Color) -> void:
	var dx := absi(x1 - x0)
	var dy := absi(y1 - y0)
	var sx := 1 if x0 < x1 else -1
	var sy := 1 if y0 < y1 else -1
	var err := dx - dy
	var x := x0
	var y := y0
	while true:
		px(im, x, y, c)
		if x == x1 and y == y1:
			break
		var e2 := err * 2
		if e2 > -dy:
			err -= dy
			x += sx
		if e2 < dx:
			err += dx
			y += sy

func jitter(c: Color, rng: RandomNumberGenerator, amt: float) -> Color:
	var d := rng.randf_range(-amt, amt)
	return Color(clampf(c.r + d, 0.0, 1.0), clampf(c.g + d, 0.0, 1.0), clampf(c.b + d, 0.0, 1.0), c.a)

func speckle(im: Image, x: int, y: int, w: int, h: int, c: Color, count: int, rng: RandomNumberGenerator, amt: float = 0.06) -> void:
	for i in count:
		var sx := x + rng.randi_range(0, w - 1)
		var sy := y + rng.randi_range(0, h - 1)
		px(im, sx, sy, jitter(c, rng, amt))

func save(im: Image, name: String) -> void:
	var err := im.save_png("res://art/%s" % name)
	if err != OK:
		printerr("[gen] failed to save ", name, " err=", err)

# ---------------------------------------------------------------- terrain
const C_GRASS := Color("#6d9c48")
const C_GRASS_L := Color("#83b158")
const C_GRASS_D := Color("#5b8840")
const C_DIRT := Color("#7d5c3e")
const C_PATH := Color("#a98e63")
const C_WATER := Color("#3d7ea6")
const C_WATER_L := Color("#69aed0")
const C_SAND := Color("#c9b184")
const C_FOREST := Color("#4a6f36")
const C_STONE := Color("#8b8b83")
const C_WOOD := Color("#9a6b42")

const TERRAIN_ROWS := 4

## 四季调色：只改草地与林地；水面 / 土路 / 砂石不随季节变化（避免冬季整图发黑）
const SEASON_PALETTES := [
	{"key": "spring", "grass": "#6d9c48", "grass_l": "#83b158", "grass_d": "#5b8840", "forest": "#4a6f36"},
	{"key": "summer", "grass": "#5f9440", "grass_l": "#7cae4d", "grass_d": "#4f7c37", "forest": "#3d6630"},
	{"key": "autumn", "grass": "#8e9a4b", "grass_l": "#a9ae60", "grass_d": "#767d3a", "forest": "#6b6a34"},
	{"key": "winter", "grass": "#a7b4a6", "grass_l": "#c8d2c6", "grass_d": "#8c9a8b", "forest": "#88937f"},
]

## 四季各出一张 8×4 图集，四张布局完全一致（换季只换纹理，坐标不变）
func _gen_terrain() -> void:
	for pal in SEASON_PALETTES:
		_gen_terrain_season(pal, "terrain_%s.png" % String(pal["key"]))
	_gen_terrain_season(SEASON_PALETTES[0], "terrain.png")

func _gen_terrain_season(pal: Dictionary, out_name: String) -> void:
	var im := new_img(T * 8, T * TERRAIN_ROWS)
	# 行 0：草地 ×3 / 泥土 / 土路 / 水面 ×2 / 河滩
	_tile_grass(im, 0, 0, 1, pal)
	_tile_grass(im, 1, 0, 2, pal)
	_tile_grass(im, 2, 0, 3, pal)
	_tile_dirt(im, 3, 0)
	_tile_path(im, 4, 0)
	_tile_water(im, 5, 0)
	_tile_water(im, 6, 0)
	_tile_sand(im, 7, 0)
	# 行 1：高草 / 林下 ×2 / 铺石 / 花地 / 泥土 2 / 木桥 / 耕地预览
	_tile_grass(im, 0, 1, 5, pal)
	_tile_forest(im, 1, 1, pal)
	_tile_forest(im, 2, 1, pal)
	_tile_stone(im, 3, 1)
	_tile_grass(im, 4, 1, 4, pal)
	_tile_dirt(im, 5, 1)
	_tile_wood(im, 6, 1)
	_tile_tilled_preview(im, 7, 1)
	# 行 2：河岸过渡 东/北/南/西 + 深水 + 水面 ×2 + 路缘
	_tile_shore(im, 0, 2, 0)
	_tile_shore(im, 1, 2, 1)
	_tile_shore(im, 2, 2, 2)
	_tile_shore(im, 3, 2, 3)
	_tile_water(im, 4, 2, C_WATER.darkened(0.12))
	_tile_water(im, 5, 2)
	_tile_water(im, 6, 2)
	_tile_path(im, 7, 2)
	# 行 3：扩展草地变体 明亮 / 基础 / 柔和 / 林下 / 草花 / 稀疏
	_tile_grass(im, 0, 3, 6, pal, 0.16)
	_tile_grass(im, 1, 3, 7, pal)
	_tile_grass(im, 2, 3, 2, pal, 0.05)
	_tile_forest(im, 3, 3, pal)
	_tile_grass(im, 4, 3, 4, pal, 0.05)
	_tile_grass(im, 5, 3, 3, pal, -0.08)
	_tile_dirt(im, 6, 3)
	_tile_stone(im, 7, 3)
	save(im, out_name)

func _pal(pal: Dictionary, key: String, fallback: Color) -> Color:
	if pal.has(key):
		return Color(String(pal[key]))
	return fallback

func _tile_grass(im: Image, cx: int, cy: int, variant: int, pal: Dictionary = {}, lift: float = 0.0) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1000 + variant + cx * 11 + cy * 7
	var ox := cx * T
	var oy := cy * T
	var base := _pal(pal, "grass", C_GRASS)
	var light := _pal(pal, "grass_l", C_GRASS_L)
	var dark := _pal(pal, "grass_d", C_GRASS_D)
	if lift > 0.0:
		base = base.lightened(lift)
		light = light.lightened(lift)
		dark = dark.lightened(lift * 0.5)
	elif lift < 0.0:
		base = base.darkened(-lift)
		light = light.darkened(-lift * 0.5)
		dark = dark.darkened(-lift)
	for y in T:
		for x in T:
			var c := base
			var n := float(sin(x * 0.7) * cos(y * 0.5))
			if n > 0.6:
				c = light
			elif n < -0.6:
				c = dark
			px(im, ox + x, oy + y, jitter(c, rng, 0.035))
	var blades := 10 + variant * 3
	if variant == 5:
		blades = 26
	elif variant == 7:
		blades = 6
	speckle(im, ox, oy, T, T, dark, 20 + variant, rng, 0.05)
	for i in blades:
		var bx := ox + rng.randi_range(0, T - 2)
		var by := oy + rng.randi_range(2, T - 1)
		px(im, bx, by, dark)
		px(im, bx + 1, by - 1, light)
		px(im, bx + 1, by, light)
	if variant == 4:
		for i in 5:
			var fx := ox + rng.randi_range(4, T - 6)
			var fy := oy + rng.randi_range(4, T - 6)
			px(im, fx, fy + 1, dark.darkened(0.2))
			var petal := Color("#f2d55e") if i % 2 == 0 else Color("#e69ab8")
			px(im, fx, fy, petal)
			px(im, fx + 1, fy, petal.lightened(0.2))
			px(im, fx, fy - 1, petal)
	if variant == 7:
		# 稀疏草地：露出小块裸土，边缘不整齐
		for i in 4:
			var sx := ox + rng.randi_range(2, T - 6)
			var sy := oy + rng.randi_range(2, T - 6)
			for yy in rng.randi_range(1, 3):
				for xx in rng.randi_range(2, 5):
					if rng.randf() > 0.25:
						px(im, sx + xx, sy + yy, jitter(C_DIRT, rng, 0.04))

func _tile_dirt(im: Image, cx: int, cy: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2001 + cx * 7 + cy * 13
	var ox := cx * T
	var oy := cy * T
	for y in T:
		for x in T:
			px(im, ox + x, oy + y, jitter(C_DIRT, rng, 0.04))
	speckle(im, ox, oy, T, T, C_DIRT.darkened(0.12), 40, rng, 0.05)
	speckle(im, ox, oy, T, T, C_DIRT.lightened(0.1), 18, rng, 0.05)

func _tile_path(im: Image, cx: int, cy: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3001
	var ox := cx * T
	var oy := cy * T
	for y in T:
		for x in T:
			px(im, ox + x, oy + y, jitter(C_PATH, rng, 0.045))
	for i in 22:
		var sx := ox + rng.randi_range(0, T - 3)
		var sy := oy + rng.randi_range(0, T - 3)
		var c := Color("#8f7752") if rng.randf() > 0.5 else Color("#c0a97c")
		px(im, sx, sy, c)
		px(im, sx + 1, sy, c)
		px(im, sx, sy + 1, c.darkened(0.1))

func _tile_water(im: Image, cx: int, cy: int, base: Color = C_WATER) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4001 + cx
	var ox := cx * T
	var oy := cy * T
	for y in T:
		for x in T:
			var t := float(y) / float(T)
			var c := base.lerp(base.darkened(0.18), t)
			px(im, ox + x, oy + y, jitter(c, rng, 0.03))
	# ripples
	for i in 5:
		var ry := oy + rng.randi_range(3, T - 4)
		var rx := ox + rng.randi_range(1, T - 12)
		var w := rng.randi_range(4, 9)
		for k in w:
			px(im, rx + k, ry, C_WATER_L)
		px(im, rx, ry + 1, C_WATER_L.darkened(0.15))


## 河岸过渡瓦片：side 0=东 1=北 2=南 3=西，靠岸一侧铺浅滩
func _tile_shore(im: Image, cx: int, cy: int, side: int) -> void:
	_tile_water(im, cx, cy, C_WATER)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4200 + side + cx
	var ox := cx * T
	var oy := cy * T
	var depth := 6
	for i in depth:
		for k in T:
			var x := ox + k
			var y := oy + k
			match side:
				0:
					x = ox + T - 1 - i
					y = oy + k
				1:
					x = ox + k
					y = oy + i
				2:
					x = ox + k
					y = oy + T - 1 - i
				_:
					x = ox + i
					y = oy + k
			var t := float(i) / float(depth)
			if rng.randf() < 0.82 - t * 0.35:
				px(im, x, y, jitter(C_SAND.lerp(C_WATER_L, t * 0.4), rng, 0.05))

func _tile_sand(im: Image, cx: int, cy: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5001 + cx * 3 + cy
	var ox := cx * T
	var oy := cy * T
	for y in T:
		for x in T:
			px(im, ox + x, oy + y, jitter(C_SAND, rng, 0.035))
	speckle(im, ox, oy, T, T, Color("#b09a70"), 30, rng, 0.04)

func _tile_forest(im: Image, cx: int, cy: int, pal: Dictionary = {}) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 6001 + cx + cy * 3
	var ox := cx * T
	var oy := cy * T
	var base := _pal(pal, "forest", C_FOREST)
	for y in T:
		for x in T:
			px(im, ox + x, oy + y, jitter(base, rng, 0.05))
	speckle(im, ox, oy, T, T, base.darkened(0.16), 35, rng, 0.05)
	# fallen leaves
	for i in 9:
		var lx := ox + rng.randi_range(0, T - 2)
		var ly := oy + rng.randi_range(0, T - 2)
		px(im, lx, ly, Color("#7a6a34"))
		px(im, lx + 1, ly, Color("#8a7a3c"))

func _tile_stone(im: Image, cx: int, cy: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7001
	var ox := cx * T
	var oy := cy * T
	for y in T:
		for x in T:
			px(im, ox + x, oy + y, jitter(C_STONE, rng, 0.035))
	for gy in range(0, T, 16):
		for gx in range(0, T, 16):
			rect(im, ox + gx, oy + gy, 15, 15, Color(0, 0, 0, 0))
			for yy in range(0, 15):
				for xx in range(0, 15):
					px(im, ox + gx + xx, oy + gy + yy, jitter(C_STONE, rng, 0.03))
			line(im, ox + gx, oy + gy + 15, ox + gx + 15, oy + gy + 15, Color("#5f5f5a"))
			line(im, ox + gx + 15, oy + gy, ox + gx + 15, oy + gy + 15, Color("#5f5f5a"))

func _tile_wood(im: Image, cx: int, cy: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 8001
	var ox := cx * T
	var oy := cy * T
	for y in T:
		for x in T:
			px(im, ox + x, oy + y, jitter(C_WOOD, rng, 0.04))
	for y in range(4, T, 8):
		line(im, ox, oy + y, ox + T - 1, oy + y, C_WOOD.darkened(0.22))

func _tile_tilled_preview(im: Image, cx: int, cy: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 9001
	var ox := cx * T
	var oy := cy * T
	for y in T:
		for x in T:
			px(im, ox + x, oy + y, jitter(Color("#6b4f33"), rng, 0.04))
	for y in range(2, T, 6):
		rect(im, ox, oy + y, T, 2, Color("#584029"))
		rect(im, ox, oy + y + 2, T, 1, Color("#7d5c3e"))

# ---------------------------------------------------------------- soil
func _gen_soil() -> void:
	var im := new_img(T * 6, T * 3)
	var bases := [Color("#bda075"), Color("#9d6f55"), Color("#6f5334")]
	for row in 3:
		for col in 6:
			_soil_tile(im, col, row, bases[row], col, row)
	save(im, "soil.png")

func _soil_tile(im: Image, cx: int, cy: int, base: Color, col: int, row: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11000 + row * 17 + col
	var ox := cx * T
	var oy := cy * T
	var wet := 0.0
	if col < 4:
		wet = [0.0, 0.28, 0.52, 0.75][col]
	var c := base.lerp(base.darkened(0.34), wet)
	for y in T:
		for x in T:
			px(im, ox + x, oy + y, jitter(c, rng, 0.035))
	if col < 4:
		# 田垄：柔和的垄沟 + 土块
		for y in range(2, T, 8):
			rect(im, ox, oy + y, T, 3, c.darkened(0.12))
			line(im, ox, oy + y + 3, ox + T - 1, oy + y + 3, c.lightened(0.09))
			for k in 5:
				var lx := ox + rng.randi_range(0, T - 2)
				px(im, lx, oy + y + rng.randi_range(0, 2), c.lightened(0.16))
		for i in 14:
			var bx := ox + rng.randi_range(0, T - 3)
			var by := oy + rng.randi_range(0, T - 2)
			rect(im, bx, by, rng.randi_range(2, 3), 1, c.darkened(0.13))
		if wet > 0.3:
			speckle(im, ox, oy, T, T, c.darkened(0.2), int(18 * wet) + 5, rng, 0.05)
			for i in 3:
				var dx := ox + rng.randi_range(1, T - 6)
				var dy := oy + rng.randi_range(1, T - 3)
				rect(im, dx, dy, rng.randi_range(3, 5), 1, c.lightened(0.2))
	else:
		# 未开垦：粗糙土块 + 碎石 + 草根，避免规则纹理
		for i in 10:
			var bx2 := ox + rng.randi_range(0, T - 6)
			var by2 := oy + rng.randi_range(0, T - 4)
			var w2 := rng.randi_range(3, 6)
			var h2 := rng.randi_range(2, 3)
			for yy in range(h2):
				for xx in range(w2):
					if rng.randf() > 0.18:
						px(im, bx2 + xx, by2 + yy, c.darkened(0.1))
			px(im, bx2, by2, c.lightened(0.16))
			px(im, bx2 + 1, by2, c.lightened(0.1))
		for i in 3:
			var sx := ox + rng.randi_range(1, T - 3)
			var sy := oy + rng.randi_range(1, T - 3)
			px(im, sx, sy, Color("#8f8a80"))
			px(im, sx + 1, sy, Color("#7d786f"))
		for i in 4:
			var gx := ox + rng.randi_range(0, T - 1)
			var gy := oy + rng.randi_range(0, T - 3)
			px(im, gx, gy, C_GRASS_D)
			px(im, gx, gy + 1, C_GRASS_D.darkened(0.12))
			px(im, gx + 1, gy + 1, C_GRASS_D)

# ---------------------------------------------------------------- crops
const CROP_ART := [
	{"form": "tall", "leaf": "#b5a04a", "accent": "#e8cc72"},   # 0 小麦
	{"form": "tall", "leaf": "#4f8f3a", "accent": "#e8c65a"},   # 1 玉米
	{"form": "root", "leaf": "#4a7f38", "accent": "#c9a76a"},   # 2 马铃薯
	{"form": "root", "leaf": "#58934a", "accent": "#d9732f"},   # 3 胡萝卜
	{"form": "bush", "leaf": "#417a3a", "accent": "#cf4a3a"},   # 4 番茄
	{"form": "low", "leaf": "#4a8a42", "accent": "#cf3f46"},    # 5 草莓
	{"form": "vine", "leaf": "#4f7a34", "accent": "#d97a2b"},   # 6 南瓜
	{"form": "rosette", "leaf": "#7ab85c", "accent": "#a8d67a"},# 7 生菜
]

func _gen_crops() -> void:
	# Six rows are the shared crop-stage contract used by the runtime and art tests.
	var im := new_img(T * 8, T * 6)
	for c in 8:
		var info: Dictionary = CROP_ART[c]
		for s in 6:
			_crop_cell(im, c * T, s * T, c, s, info)
	save(im, "crops.png")

## Fallback inventory icons: deliberately simple, but every item/crop/seed ID
## receives a stable atlas coordinate so clean clones remain fully navigable.
func _gen_item_icons() -> void:
	var ids: Array[String] = []
	var items: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/items.json"))
	if typeof(items) == TYPE_DICTIONARY:
		for group in items.values():
			for item in group:
				var item_id := String(item.get("id", ""))
				if not item_id.is_empty() and not ids.has(item_id):
					ids.append(item_id)
	var crops: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/crops.json"))
	if typeof(crops) == TYPE_ARRAY:
		for crop in crops:
			var crop_id := String(crop.get("id", ""))
			for prefix in ["crop_", "seed_"]:
				var key: String = String(prefix) + crop_id
				if not crop_id.is_empty() and not ids.has(key):
					ids.append(key)
	var im := new_img(T * 8, T * 5)
	var manifest: Dictionary = {}
	for i in ids.size():
		var col := i % 8
		var row := int(i / 8)
		_draw_fallback_item_icon(im, col * T, row * T, ids[i], i)
		manifest[ids[i]] = [col * T, row * T]
	save(im, "item_icons.png")
	var file := FileAccess.open("res://art/item_icons.json", FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(manifest, " "))
		file.close()
	else:
		printerr("[gen] failed to write item_icons.json")

func _draw_fallback_item_icon(im: Image, ox: int, oy: int, key: String, index: int) -> void:
	var palette: Array[Color] = [
		Color("#c98d4c"), Color("#d7b65e"), Color("#719b56"), Color("#b95d4e"),
		Color("#8b765c"), Color("#7c9eaa"), Color("#a77b9b"), Color("#c7a77c")
	]
	var main: Color = palette[index % palette.size()]
	var shade := main.darkened(0.28)
	var light := main.lightened(0.24)
	# Small ground shadow gives even the fallback icons a consistent baseline.
	disc(im, ox + 16, oy + 27, 8, Color(0.08, 0.07, 0.05, 0.18))
	if key.begins_with("seed_"):
		for n in 5:
			var sx := ox + 10 + (n % 3) * 5
			var sy := oy + 13 + int(n / 3) * 6
			disc(im, sx, sy, 2.0, main)
			px(im, sx - 1, sy - 1, light)
	elif key.begins_with("crop_"):
		var crop_id := key.trim_prefix("crop_")
		if crop_id.contains("lettuce"):
			disc(im, ox + 16, oy + 16, 9, shade)
			disc(im, ox + 15, oy + 14, 7, main)
			disc(im, ox + 12, oy + 12, 3, light)
		elif crop_id.contains("strawberry"):
			for n in 3:
				disc(im, ox + 10 + n * 6, oy + 17, 4, main)
				px(im, ox + 10 + n * 6, oy + 12, Color("#5d8c45"))
		elif crop_id.contains("tomato"):
			disc(im, ox + 16, oy + 17, 8, main)
			line(im, ox + 16, oy + 10, ox + 16, oy + 7, Color("#5d8c45"))
			line(im, ox + 16, oy + 11, ox + 11, oy + 9, Color("#5d8c45"))
		elif crop_id.contains("carrot"):
			line(im, ox + 16, oy + 14, ox + 11, oy + 8, Color("#5d8c45"))
			line(im, ox + 16, oy + 14, ox + 20, oy + 7, Color("#6e9c4f"))
			line(im, ox + 16, oy + 14, ox + 16, oy + 6, Color("#5d8c45"))
			for n in 10:
				var width := maxi(1, 6 - int(n / 2))
				rect(im, ox + 16 - int(width / 2), oy + 14 + n, width, 1, main.darkened(float(n) * 0.012))
		elif crop_id.contains("potato"):
			disc(im, ox + 11, oy + 19, 5, Color("#9a754d"))
			disc(im, ox + 19, oy + 19, 5, main)
			disc(im, ox + 15, oy + 13, 4, main.lightened(0.08))
			px(im, ox + 10, oy + 18, shade)
			px(im, ox + 18, oy + 17, shade)
			line(im, ox + 15, oy + 10, ox + 12, oy + 7, Color("#5d8c45"))
			line(im, ox + 16, oy + 10, ox + 19, oy + 7, Color("#5d8c45"))
		else:
			disc(im, ox + 16, oy + 17, 7, main)
			disc(im, ox + 13, oy + 14, 3, light)
			line(im, ox + 16, oy + 10, ox + 18, oy + 7, Color("#5d8c45"))
	else:
		match key:
			"coin":
				disc(im, ox + 16, oy + 16, 9, Color("#b78127"))
				disc(im, ox + 16, oy + 15, 7, Color("#edc65d"))
				rect(im, ox + 15, oy + 10, 2, 11, Color("#b78127"))
			"hoe", "sickle", "watering_can":
				line(im, ox + 12, oy + 25, ox + 19, oy + 8, Color("#805333"))
				line(im, ox + 13, oy + 25, ox + 20, oy + 8, Color("#b17a45"))
				rect(im, ox + 17, oy + 7, 9, 3, Color("#aeb8bb"))
			"crate":
				rect(im, ox + 7, oy + 10, 18, 16, main)
				rect(im, ox + 7, oy + 10, 18, 3, light)
				line(im, ox + 8, oy + 12, ox + 24, oy + 25, shade)
				line(im, ox + 8, oy + 25, ox + 24, oy + 12, shade)
			"timber", "plank":
				rect(im, ox + 6, oy + 12, 20, 10, main)
				rect(im, ox + 7, oy + 13, 18, 2, light)
				line(im, ox + 9, oy + 20, ox + 22, oy + 20, shade)
			"stone":
				disc(im, ox + 16, oy + 17, 9, shade)
				disc(im, ox + 14, oy + 14, 6, main)
				px(im, ox + 12, oy + 12, light)
			"flour", "seed_bag":
				rect(im, ox + 9, oy + 11, 14, 15, Color("#d9c69f"))
				rect(im, ox + 11, oy + 9, 10, 3, Color("#a8895f"))
				rect(im, ox + 12, oy + 16, 8, 2, main)
			"bread":
				disc(im, ox + 16, oy + 18, 9, Color("#b97a3d"))
				disc(im, ox + 15, oy + 15, 7, Color("#e3b56c"))
			"jam":
				rect(im, ox + 10, oy + 12, 12, 14, Color("#a84c55"))
				rect(im, ox + 9, oy + 10, 14, 4, Color("#d8c6a1"))
				rect(im, ox + 13, oy + 16, 6, 5, Color("#d98783"))
			_:
				rect(im, ox + 9, oy + 10, 14, 15, main)
				rect(im, ox + 10, oy + 11, 12, 3, light)
				rect(im, ox + 13, oy + 16, 6, 5, shade)

func _gen_shadows() -> void:
	var building := new_img(128, 48)
	_draw_soft_ellipse(building, 64, 24, 62, 22, Color(0.05, 0.07, 0.04, 0.42))
	save(building, "shadow_building.png")
	var prop := new_img(32, 16)
	_draw_soft_ellipse(prop, 16, 8, 15, 7, Color(0.05, 0.07, 0.04, 0.34))
	save(prop, "shadow_prop.png")

func _draw_soft_ellipse(im: Image, cx: int, cy: int, rx: int, ry: int, color: Color) -> void:
	for y in range(cy - ry, cy + ry + 1):
		for x in range(cx - rx, cx + rx + 1):
			var nx := float(x - cx) / float(maxi(rx, 1))
			var ny := float(y - cy) / float(maxi(ry, 1))
			var d := nx * nx + ny * ny
			if d <= 1.0:
				var edge_fade := 1.0 - smoothstep(0.55, 1.0, d)
				px(im, x, y, Color(color.r, color.g, color.b, color.a * edge_fade))

func _crop_cell(im: Image, ox: int, oy: int, crop: int, stage: int, info: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 200 + crop * 13 + stage
	var leaf := Color(info["leaf"])
	var accent := Color(info["accent"])
	var form := String(info["form"])
	var cx := 16
	var bottom := 30
	# Stage 5 is the fully mature/harvest-ready silhouette; keep all six atlas rows populated.
	var h: int = [3, 8, 14, 19, 24, 27][stage]
	# 根影
	disc(im, ox + cx, oy + bottom, 5, Color(0, 0, 0, 0.10))
	if stage == 0:
		# 种子/芽
		px(im, ox + cx, oy + bottom - 2, leaf.darkened(0.2))
		px(im, ox + cx, oy + bottom - 3, leaf)
		px(im, ox + cx - 1, oy + bottom - 3, leaf.lightened(0.12))
		px(im, ox + cx, oy + bottom - 1, Color("#7a5a3c"))
		return
	match form:
		"tall":
			for k in 2:
				var sx := cx - 1 + k * 2
				line(im, ox + sx, oy + bottom, ox + sx, oy + bottom - h, leaf.darkened(0.18))
			for i in range(1, h - 2, 3):
				var side := -1 if i % 2 == 0 else 1
				var lw := 2 + int(float(i) / float(h) * 3.0)
				for k in lw:
					px(im, ox + cx + side * (1 + k), oy + bottom - i, leaf.lightened(0.06))
			if stage >= 3:
				var ears: int = 2 if stage == 3 else 4
				for e in ears:
					var ey: int = oy + bottom - h + e * 3 + 1
					var ex := ox + cx + (e % 2) * 3 - 1
					rect(im, ex, ey, 2, 3, accent)
					px(im, ex, ey - 1, accent.lightened(0.18))
			if stage == 4:
				rect(im, ox + cx - 1, oy + bottom - h - 1, 3, 2, accent.lightened(0.1))
		"bush":
			var r := 4.0 + stage * 1.6
			disc(im, ox + cx, oy + bottom - h * 0.55, r, leaf.darkened(0.12))
			disc(im, ox + cx - 1, oy + bottom - h * 0.62, r * 0.78, leaf)
			disc(im, ox + cx - 2, oy + bottom - h * 0.70, r * 0.5, leaf.lightened(0.14))
			if stage >= 3:
				var n := 2 if stage == 3 else 5
				for f in n:
					var fx := ox + cx + rng.randi_range(int(-r), int(r))
					var fy := oy + bottom - h * 0.5 + rng.randi_range(int(-r * 0.6), int(r * 0.6))
					disc(im, fx, fy, 1.6, accent)
					px(im, fx - 1, fy - 1, accent.lightened(0.3))
		"root":
			for i in h:
				var a := -1.2 + float(i) / float(max(h - 1, 1)) * 2.4
				var lx := cx + int(sin(a) * (4.0 + stage))
				var ly := bottom - 2 - int(float(i) * 0.55) - stage
				if ly > 1:
					line(im, ox + cx, oy + bottom - 1, ox + lx, oy + ly, leaf.darkened(0.15))
					px(im, ox + lx, oy + ly - 1, leaf)
					px(im, ox + lx + (1 if a > 0 else -1), oy + ly, leaf.lightened(0.12))
			if stage >= 3:
				var rr := 2.0 + (stage - 3) * 2.0
				disc(im, ox + cx, oy + bottom, rr, accent)
				px(im, ox + cx, oy + bottom - int(rr), accent.lightened(0.3))
		"vine":
			for i in 5:
				var vx := cx - 8 + i * 4
				line(im, ox + cx, oy + bottom - 1, ox + vx, oy + bottom - 3, leaf.darkened(0.2))
				disc(im, ox + vx, oy + bottom - 4, 2.0 + stage * 0.5, leaf)
			if stage >= 3:
				var rr := 3.0 + (stage - 3) * 3.0
				disc(im, ox + cx, oy + bottom - int(rr * 0.5), rr, accent)
				disc(im, ox + cx - 1, oy + bottom - int(rr * 0.5) - 1, rr * 0.5, accent.lightened(0.16))
				px(im, ox + cx, oy + bottom - int(rr * 0.5) - int(rr), leaf.darkened(0.2))
		"rosette":
			var r2 := 3.0 + stage * 1.8
			disc(im, ox + cx, oy + bottom - r2, r2, leaf.darkened(0.18))
			disc(im, ox + cx, oy + bottom - r2 - 1, r2 * 0.75, leaf)
			disc(im, ox + cx - 1, oy + bottom - r2 - 2, r2 * 0.45, leaf.lightened(0.18))
			if stage == 4:
				disc(im, ox + cx, oy + bottom - r2 - 2, r2 * 0.28, accent)
		"low":
			var r3 := 3.0 + stage * 1.4
			disc(im, ox + cx, oy + bottom - 2, r3, leaf.darkened(0.15))
			disc(im, ox + cx - 1, oy + bottom - 3, r3 * 0.7, leaf)
			if stage >= 3:
				var n2 := 3 if stage == 3 else 6
				for f in n2:
					var fx := ox + cx + rng.randi_range(int(-r3), int(r3))
					var fy := oy + bottom - 2 + rng.randi_range(-2, 2)
					disc(im, fx, fy, 1.5, accent)
					px(im, fx, fy - 1, accent.lightened(0.35))

# ---------------------------------------------------------------- objects
func _gen_objects() -> void:
	# Runtime/test contract: 6 columns × 4 rows, each cell is a 64px object slot.
	var im := new_img(64 * 6, 64 * 4)
	for row in 4:
		for col in 6:
			match (row * 6 + col) % 6:
				0:
					_tree(im, col, row, 3, 2)
				1:
					_tree(im, col, row, 2, 2)
				2:
					_bush(im, col, row)
				3:
					_rock(im, col, row, 2)
				4:
					_rock(im, col, row, 1)
				5:
					_stump(im, col, row)
	save(im, "objects.png")

func _tree(im: Image, cx: int, cy: int, size: int, _sub: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 300 + cx + cy * 17
	var ox := cx * 64
	var oy := cy * 64
	var cxs := ox + 32
	var trunk_top := oy + 26
	if size >= 3:
		# 树影
		disc(im, cxs + 4, oy + 52, 18, Color(0, 0, 0, 0.12))
		rect(im, cxs - 4, trunk_top, 8, 60 - 26, Color("#63442b"))
		rect(im, cxs - 4, trunk_top, 3, 60 - 26, Color("#7a5636"))
		line(im, cxs + 4, trunk_top, cxs + 4, oy + 59, Color("#4d331f"))
	for k in 7:
		var r := rng.randf_range(9.0, 15.0)
		var rx := cxs + rng.randi_range(-14, 14)
		var ry := oy + rng.randi_range(14, 34)
		disc(im, rx, ry, r, Color("#2f5a30"))
	for k in 6:
		var r := rng.randf_range(7.0, 12.0)
		var rx := cxs + rng.randi_range(-13, 13) - 2
		var ry := oy + rng.randi_range(12, 32) - 2
		disc(im, rx, ry, r, Color("#3d7238"))
	for k in 5:
		var r := rng.randf_range(4.0, 8.0)
		var rx := cxs + rng.randi_range(-11, 11) - 3
		var ry := oy + rng.randi_range(10, 26) - 3
		disc(im, rx, ry, r, Color("#4f8b41"))
	for k in 12:
		var rx := cxs + rng.randi_range(-16, 16)
		var ry := oy + rng.randi_range(6, 40)
		if im.get_pixel(rx, ry).a > 0.1:
			px(im, rx, ry, Color("#63a24f"))
	if size == 2:
		rect(im, cxs - 3, trunk_top + 6, 6, 30, Color("#63442b"))

func _bush(im: Image, cx: int, cy: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 777 + cx * 11 + cy * 7
	var ox := cx * 64
	var oy := cy * 64
	disc(im, ox + 32, oy + 46, 14, Color(0, 0, 0, 0.10))
	disc(im, ox + 24, oy + 40, 10, Color("#356430"))
	disc(im, ox + 40, oy + 40, 11, Color("#356430"))
	disc(im, ox + 32, oy + 34, 12, Color("#3d7238"))
	disc(im, ox + 30, oy + 31, 8, Color("#4f8b41"))
	for i in 14:
		var bx := ox + rng.randi_range(18, 46)
		var by := oy + rng.randi_range(24, 48)
		if im.get_pixel(bx, by).a > 0.1:
			px(im, bx, by, Color("#63a24f"))
	# 小浆果
	for i in 5:
		var bx := ox + rng.randi_range(20, 44)
		var by := oy + rng.randi_range(28, 44)
		if im.get_pixel(bx, by).a > 0.1:
			px(im, bx, by, Color("#b4404a"))

func _rock(im: Image, cx: int, cy: int, size: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 555 + cx + cy * 13
	var ox := cx * 64
	var oy := cy * 64
	var base := Color("#8a8a82")
	if size >= 2:
		disc(im, ox + 34, oy + 52, 16, Color(0, 0, 0, 0.12))
		for k in 4:
			disc(im, ox + 30 + rng.randi_range(-8, 8), oy + 42 + rng.randi_range(-6, 6), rng.randf_range(7, 12), base.darkened(0.15))
		for k in 3:
			disc(im, ox + 28 + rng.randi_range(-6, 6), oy + 38 + rng.randi_range(-6, 4), rng.randf_range(6, 10), base.lightened(0.06))
		for k in 8:
			var rx := ox + rng.randi_range(14, 50)
			var ry := oy + rng.randi_range(26, 54)
			if im.get_pixel(rx, ry).a > 0.4:
				px(im, rx, ry, base.lightened(0.2))
		disc(im, ox + 26, oy + 33, 5, Color("#a5a59c"))
	else:
		disc(im, ox + 32, oy + 50, 8, Color(0, 0, 0, 0.10))
		disc(im, ox + 32, oy + 44, 8, base.darkened(0.1))
		disc(im, ox + 30, oy + 41, 5, base.lightened(0.1))
		px(im, ox + 29, oy + 39, Color("#b0b0a6"))

func _stump(im: Image, cx: int, cy: int) -> void:
	var ox := cx * 64
	var oy := cy * 64
	disc(im, ox + 32, oy + 50, 12, Color(0, 0, 0, 0.10))
	rect(im, ox + 22, oy + 38, 20, 16, Color("#63442b"))
	rect(im, ox + 22, oy + 38, 20, 4, Color("#8a6a48"))
	rect(im, ox + 26, oy + 34, 12, 5, Color("#a98a63"))
	for i in 4:
		px(im, ox + 27 + i * 3, oy + 36, Color("#7a5636"))

# ---------------------------------------------------------------- buildings
func _gen_buildings() -> void:
	# Match data/buildings.json footprints exactly; these are functional fallback silhouettes.
	var house := new_img(160, 128)
	_building_box(house, 160, 128, Color("#cbb18c"), Color("#9b4a3f"), true)
	save(house, "building_house.png")

	var warehouse := new_img(160, 128)
	_building_box(warehouse, 160, 128, Color("#b89a74"), Color("#7a4a32"), false)
	rect(warehouse, 54, 78, 52, 42, Color("#8a5b36"))
	rect(warehouse, 54, 78, 52, 3, Color("#5f3a22"))
	for x in range(60, 104, 9):
		line(warehouse, x, 81, x, 119, Color("#6d4527"))
	rect(warehouse, 78, 78, 3, 42, Color("#5f3a22"))
	rect(warehouse, 74, 88, 11, 3, Color("#c9c2b0"))
	save(warehouse, "building_warehouse.png")

	var shop := new_img(128, 96)
	_building_box(shop, 128, 96, Color("#d5bd93"), Color("#4e6b8c"), false)
	for i in 8:
		var stripe := Color("#c1503f") if i % 2 == 0 else Color("#e8dfc8")
		rect(shop, 12 + i * 13, 46, 13, 12, stripe)
	rect(shop, 10, 58, 108, 2, Color("#8a6a48"))
	rect(shop, 22, 66, 20, 16, Color("#7fa8c4"))
	rect(shop, 54, 66, 20, 16, Color("#7fa8c4"))
	rect(shop, 22, 66, 20, 2, Color("#5c7f99"))
	rect(shop, 54, 66, 20, 2, Color("#5c7f99"))
	rect(shop, 30, 30, 68, 12, Color("#f0e2bd"))
	rect(shop, 30, 30, 68, 1, Color("#9b4a3f"))
	save(shop, "building_shop.png")

	var workshop := new_img(160, 128)
	_building_box(workshop, 160, 128, Color("#b5a58a"), Color("#657b67"), false)
	rect(workshop, 48, 76, 64, 42, Color("#795b3d"))
	rect(workshop, 50, 78, 60, 4, Color("#b38a58"))
	rect(workshop, 24, 62, 28, 20, Color("#7899a4"))
	save(workshop, "building_workshop.png")

	var storage := new_img(128, 96)
	_building_box(storage, 128, 96, Color("#bba17a"), Color("#8a6844"), false)
	rect(storage, 48, 60, 32, 30, Color("#805c3b"))
	rect(storage, 48, 60, 32, 4, Color("#c39b63"))
	save(storage, "building_storage.png")

	var workroom := new_img(128, 96)
	_building_box(workroom, 128, 96, Color("#c6b99c"), Color("#7b7661"), false)
	rect(workroom, 48, 60, 32, 30, Color("#7d9b91"))
	rect(workroom, 48, 60, 32, 4, Color("#d5c49b"))
	save(workroom, "building_workroom.png")

func _building_box(im: Image, w: int, h: int, wall: Color, roof: Color, _chimney: bool) -> void:
	# 地面阴影
	rect(im, 4, h - 8, w - 8, 6, Color(0, 0, 0, 0.16))
	# 墙体
	rect(im, 10, 40, w - 20, h - 46, wall)
	for y in range(41, h - 6, 8):
		line(im, 10, y, w - 11, y, wall.darkened(0.07))
	for x in range(10, w - 9, 16):
		line(im, x, 40, x, h - 7, wall.darkened(0.05))
	# 屋檐投影
	rect(im, 8, 38, w - 16, 4, Color(0, 0, 0, 0.14))
	# 屋顶
	for i in 16:
		var yy := 6 + i * 2
		var inset := int((16 - i) * 1.9)
		var c := roof.lerp(roof.lightened(0.12), float(i) / 16.0)
		rect(im, 6 + inset, yy, w - 12 - inset * 2, 2, c)
	rect(im, 4, 36, w - 8, 5, roof.darkened(0.25))
	# 屋脊高光
	rect(im, w / 2 - 20, 6, 40, 1, roof.lightened(0.3))
	# 门窗
	rect(im, w / 2 - 9, h - 30, 18, 24, Color("#7a5233"))
	rect(im, w / 2 - 9, h - 30, 18, 2, Color("#59391f"))
	px(im, w / 2 + 5, h - 18, Color("#e0c26a"))
	rect(im, 22, 56, 18, 16, Color("#82a9bf"))
	rect(im, w - 40, 56, 18, 16, Color("#82a9bf"))
	rect(im, 22, 56, 18, 1, Color("#5c7f99"))
	rect(im, w - 40, 56, 18, 1, Color("#5c7f99"))
	# 门框
	rect(im, w / 2 - 11, h - 32, 22, 2, Color("#59391f"))
	# 石基
	rect(im, 10, h - 8, w - 20, 4, Color("#8b8378"))

# ---------------------------------------------------------------- player
func _gen_player() -> void:
	var im := new_img(T * 4, T * 4)
	# rows: 0 down, 1 left, 2 right, 3 up
	for dir in 4:
		for f in 4:
			_player_frame(im, f * T, dir * T, dir, f)
	save(im, "player.png")

func _player_frame(im: Image, ox: int, oy: int, dir: int, frame: int) -> void:
	var skin := Color8(240, 200, 160)
	var shirt := Color("#3f6f9c")
	var shirt_d := Color("#345b80")
	var pants := Color("#4e4034")
	var hat := Color("#e2c873")
	var hat_d := Color("#c0a552")
	var bob := 0
	var leg := 0
	if frame == 1:
		leg = 1
	elif frame == 3:
		leg = -1
	# 阴影
	disc(im, ox + 16, oy + 30, 7, Color(0, 0, 0, 0.18))
	if leg != 0:
		bob = 1
	# 腿
	rect(im, ox + 12, oy + 25 - bob, 3, 5, pants)
	rect(im, ox + 17, oy + 25 - bob, 3, 5, pants)
	if leg > 0:
		rect(im, ox + 11, oy + 24 - bob, 3, 5, pants)
	elif leg < 0:
		rect(im, ox + 18, oy + 24 - bob, 3, 5, pants)
	# 鞋
	rect(im, ox + 12, oy + 29 - bob, 3, 2, Color("#2f2823"))
	rect(im, ox + 17, oy + 29 - bob, 3, 2, Color("#2f2823"))
	# 身体
	rect(im, ox + 11, oy + 16 - bob, 10, 10, shirt)
	rect(im, ox + 11, oy + 16 - bob, 10, 3, shirt.lightened(0.08))
	rect(im, ox + 19, oy + 16 - bob, 2, 10, shirt_d)
	# 手
	if dir == 1:
		rect(im, ox + 9, oy + 18 - bob, 3, 6, shirt)
		rect(im, ox + 9, oy + 23 - bob, 3, 2, skin)
	elif dir == 2:
		rect(im, ox + 20, oy + 18 - bob, 3, 6, shirt)
		rect(im, ox + 20, oy + 23 - bob, 3, 2, skin)
	else:
		rect(im, ox + 8, oy + 18 - bob, 3, 6, shirt)
		rect(im, ox + 21, oy + 18 - bob, 3, 6, shirt)
		if dir == 0:
			rect(im, ox + 8, oy + 23 - bob, 3, 2, skin)
			rect(im, ox + 21, oy + 23 - bob, 3, 2, skin)
	# 头
	rect(im, ox + 12, oy + 9 - bob, 8, 8, skin)
	if dir == 0:
		px(im, ox + 14, oy + 12 - bob, Color("#3a2f28"))
		px(im, ox + 17, oy + 12 - bob, Color("#3a2f28"))
		rect(im, ox + 15, oy + 14 - bob, 2, 1, Color("#c98d6a"))
	elif dir == 1:
		px(im, ox + 13, oy + 12 - bob, Color("#3a2f28"))
		rect(im, ox + 12, oy + 9 - bob, 3, 8, Color("#6b4a2f"))
	elif dir == 2:
		px(im, ox + 18, oy + 12 - bob, Color("#3a2f28"))
		rect(im, ox + 17, oy + 9 - bob, 3, 8, Color("#6b4a2f"))
	else:
		rect(im, ox + 12, oy + 9 - bob, 8, 8, Color("#6b4a2f"))
	# 草帽
	rect(im, ox + 9, oy + 8 - bob, 14, 2, hat_d)
	rect(im, ox + 11, oy + 5 - bob, 10, 4, hat)
	rect(im, ox + 11, oy + 5 - bob, 10, 1, hat.lightened(0.15))
	rect(im, ox + 9, oy + 7 - bob, 14, 1, Color("#b08d3e"))

# ---------------------------------------------------------------- icons
func _gen_icons() -> void:
	var im := new_img(T * 6, T)
	_icon_hoe(im, 0)
	_icon_can(im, 1)
	_icon_sickle(im, 2)
	_icon_bag(im, 3)
	_icon_coin(im, 4)
	_icon_crate(im, 5)
	save(im, "icons.png")

func _icon_hoe(im: Image, cx: int) -> void:
	var ox := cx * T
	line(im, ox + 9, ox * 0 + 24, ox + 22, 8, Color("#8a5b36"))
	line(im, ox + 10, 24, ox + 23, 8, Color("#a97944"))
	rect(im, ox + 19, 6, 9, 5, Color("#b9bcc0"))
	rect(im, ox + 19, 6, 9, 2, Color("#d8dade"))
	rect(im, ox + 9, 23, 4, 4, Color("#6b4527"))

func _icon_can(im: Image, cx: int) -> void:
	var ox := cx * T
	rect(im, ox + 8, 14, 13, 12, Color("#6f8fa6"))
	rect(im, ox + 8, 14, 13, 3, Color("#8aadc4"))
	rect(im, ox + 19, 16, 4, 4, Color("#6f8fa6"))
	line(im, ox + 22, 16, ox + 27, 10, Color("#6f8fa6"))
	line(im, ox + 23, 17, ox + 28, 11, Color("#8aadc4"))
	rect(im, ox + 11, 10, 7, 3, Color("#c9cdd2"))
	px(im, ox + 12, 25, Color("#5f7c90"))

func _icon_sickle(im: Image, cx: int) -> void:
	var ox := cx * T
	line(im, ox + 16, 26, ox + 16, 14, Color("#8a5b36"))
	line(im, ox + 17, 26, ox + 17, 14, Color("#a97944"))
	for i in 10:
		var ang := PI * (0.15 + float(i) / 12.0)
		var x := int(ox + 16 + cos(ang) * 9)
		var y := int(12 - sin(ang) * 8 + 4)
		px(im, x, y, Color("#c9ced4"))
		px(im, x, y + 1, Color("#9aa0a8"))
	rect(im, ox + 14, 27, 5, 3, Color("#6b4527"))

func _icon_bag(im: Image, cx: int) -> void:
	var ox := cx * T
	for y in 12:
		for x in 18:
			if (x - 9) * (x - 9) + (y - 8) * (y - 8) < 90:
				px(im, ox + 7 + x, 8 + y, Color("#c9b287"))
			if (x - 9) * (x - 9) + (y - 8) * (y - 8) < 70:
				px(im, ox + 7 + x, 8 + y, Color("#ddc79b"))
	rect(im, ox + 12, 6, 8, 3, Color("#a98a5e"))
	rect(im, ox + 13, 15, 10, 2, Color("#8a6a48"))
	px(im, ox + 17, 18, Color("#b8975f"))

func _icon_coin(im: Image, cx: int) -> void:
	var ox := cx * T
	disc(im, ox + 16, 16, 9, Color("#d8a93a"))
	disc(im, ox + 16, 16, 7, Color("#f0cb63"))
	disc(im, ox + 15, 14, 4, Color("#f8e090"))
	rect(im, ox + 15, 11, 2, 10, Color("#c9952c"))
	rect(im, ox + 13, 13, 6, 2, Color("#c9952c"))

func _icon_crate(im: Image, cx: int) -> void:
	var ox := cx * T
	rect(im, ox + 6, 11, 20, 15, Color("#a97944"))
	rect(im, ox + 6, 11, 20, 2, Color("#c08f57"))
	rect(im, ox + 6, 24, 20, 2, Color("#7a5330"))
	line(im, ox + 6, 11, ox + 26, 26, Color("#8a5b36"))
	line(im, ox + 6, 26, ox + 26, 11, Color("#8a5b36"))
	rect(im, ox + 6, 18, 20, 2, Color("#8a5b36"))

# ---------------------------------------------------------------- interior（回退占位）
## 没有素材包时，按 data/interiors.json 里出现过的素材名生成一张占位室内图集，
## 保证干净克隆也能进房间、跑室内测试；正式外观仍以 tools/pack_assets.gd 为准。
const INTERIOR_COLS := 12

func _gen_interior() -> void:
	var names := _interior_names()
	if names.is_empty():
		return
	var regular_rows := maxi(int(ceil(float(names.size()) / float(INTERIOR_COLS))), 1)
	var wide_names := [
		"bed_red", "bed_blue", "sofa_red", "sofa_blue", "rug_red", "rug_blue",
		"table_wood", "kitchen_counter", "dining_table_set", "piano"
	]
	var wide_rows := int(ceil(float(wide_names.size()) / 6.0))
	# Keep the same 12×9 atlas footprint as the pack pipeline.
	var atlas_rows := maxi(9, regular_rows + wide_rows)
	var im := new_img(INTERIOR_COLS * T, atlas_rows * T)
	var manifest: Dictionary = {}
	for i in names.size():
		var nm := String(names[i])
		var px_x := (i % INTERIOR_COLS) * T
		var py_y := int(floor(float(i) / float(INTERIOR_COLS))) * T
		_interior_tile(im, px_x, py_y, nm)
		manifest[nm] = [px_x, py_y]
	for i in wide_names.size():
		var nm: String = wide_names[i]
		var col := (i % 6) * 2
		var row := regular_rows + int(i / 6)
		if row >= atlas_rows:
			printerr("[gen] wide interior item exceeds atlas: ", nm)
			continue
		for half in 2:
			_interior_tile(im, (col + half) * T, row * T, "%s_wide_%d" % [nm, half])
		manifest[nm + "#wide"] = [col * T, row * T]
	save(im, "interior.png")
	manifest["_meta"] = {"atlas_md5": FileAccess.get_md5("res://art/interior.png"), "version": 3}
	var f := FileAccess.open("res://art/interior.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(manifest, " "))
		f.close()

## Collect every room asset name from both interior tiers; the fallback atlas
## must remain usable even when no licensed packs are installed.
func _interior_names() -> Array:
	var out: Dictionary = {}
	for path in ["res://data/interiors.json", "res://data/interiors_l2.json"]:
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			continue
		var data: Variant = JSON.parse_string(f.get_as_text())
		if typeof(data) != TYPE_DICTIONARY:
			continue
		for room_value in (data as Dictionary).values():
			if typeof(room_value) != TYPE_DICTIONARY:
				continue
			var room: Dictionary = room_value
			for key in ["floor", "wall_top", "wall_face", "door_sprite"]:
				if room.has(key):
					out[String(room[key])] = true
			for prop_value in room.get("props", []):
				if typeof(prop_value) == TYPE_DICTIONARY:
					out[String(prop_value.get("name", ""))] = true
	out.erase("")
	var list: Array = out.keys()
	list.sort()
	return list

func _interior_tile(im: Image, ox: int, oy: int, name: String) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = absi(hash(name)) % 100000
	var base := Color.from_hsv(float(rng.randi_range(0, 360)) / 360.0, 0.28, 0.72)
	var is_floor := name.begins_with("floor")
	var is_wall := name.begins_with("wall")
	if is_floor:
		base = Color("#b08356") if name.contains("wood") or name.contains("oak") else Color("#a9a49a")
	if is_wall:
		base = Color("#e2d3b4")
	for y in T:
		for x in T:
			px(im, ox + x, oy + y, jitter(base, rng, 0.03))
	if is_floor:
		for y in range(0, T, 8):
			for x in T:
				px(im, ox + x, oy + y, base.darkened(0.18))
		for x in range(0, T, 16):
			for y in T:
				px(im, ox + x, oy + y, base.darkened(0.1))
	elif is_wall:
		for x in T:
			px(im, ox + x, oy + 24, base.darkened(0.16))
			px(im, ox + x, oy + 25, base.darkened(0.24))
	else:
		# 家具/角色/宠物：中心色块 + 描边，保证能看出占位体块
		rect(im, ox + 4, oy + 6, T - 8, T - 8, base.darkened(0.12))
		rect(im, ox + 6, oy + 8, T - 12, T - 16, base)
		rect(im, ox + 8, oy + 10, T - 16, 3, base.lightened(0.2))


# ---------------------------------------------------------------- ui
func _gen_ui() -> void:
	var panel := new_img(48, 48)
	rect(panel, 0, 0, 48, 48, Color("#49392b"))
	rect(panel, 2, 2, 44, 44, Color("#9a7548"))
	rect(panel, 3, 3, 42, 42, Color("#b58b58"))
	rect(panel, 4, 4, 40, 40, Color("#f7eedb"))
	rect(panel, 4, 4, 40, 1, Color("#fffcf2"))
	rect(panel, 4, 43, 40, 1, Color("#ddc9a4"))
	save(panel, "ui_panel.png")

	var slot := new_img(48, 48)
	rect(slot, 0, 0, 48, 48, Color("#8d7452"))
	rect(slot, 2, 2, 44, 44, Color("#3a3128"))
	rect(slot, 3, 3, 42, 42, Color("#4a3f33"))
	rect(slot, 3, 3, 42, 1, Color("#5c4f40"))
	rect(slot, 2, 2, 44, 2, Color("#6b5540"))
	save(slot, "ui_slot.png")

	var btn := new_img(48, 48)
	rect(btn, 0, 0, 48, 48, Color("#7a5b33"))
	rect(btn, 1, 1, 46, 46, Color("#b08a52"))
	rect(btn, 1, 1, 46, 4, Color("#c9a065"))
	rect(btn, 1, 42, 46, 5, Color("#8f6a3c"))
	save(btn, "ui_button.png")

	var cur := new_img(32, 32)
	for i in 32:
		px(cur, i, 0, Color("#ffe9a3"))
		px(cur, i, 31, Color("#ffe9a3"))
		px(cur, 0, i, Color("#ffe9a3"))
		px(cur, 31, i, Color("#ffe9a3"))
	rect(cur, 1, 1, 30, 1, Color(1, 0.92, 0.64, 0.45))
	rect(cur, 1, 30, 30, 1, Color(1, 0.92, 0.64, 0.45))
	rect(cur, 1, 1, 1, 30, Color(1, 0.92, 0.64, 0.45))
	rect(cur, 30, 1, 1, 30, Color(1, 0.92, 0.64, 0.45))
	save(cur, "cursor.png")
