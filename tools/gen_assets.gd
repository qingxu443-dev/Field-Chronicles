extends SceneTree
## 程序化像素美术生成器（临时原创素材，风格统一，后续可替换为正式美术）
## 运行: godot --headless --path <project> --script res://tools/gen_assets.gd

const T := 32

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://art"))
	_gen_terrain()
	_gen_soil()
	_gen_crops()
	_gen_objects()
	_gen_buildings()
	_gen_player()
	_gen_icons()
	_gen_ui()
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

func _gen_terrain() -> void:
	var im := new_img(T * 8, T * 2)
	_tile_grass(im, 0, 0, 1)
	_tile_grass(im, 1, 0, 2)
	_tile_grass(im, 2, 0, 3)
	_tile_dirt(im, 3, 0)
	_tile_path(im, 4, 0)
	_tile_water(im, 5, 0)
	_tile_water(im, 6, 0)
	_tile_sand(im, 7, 0)
	_tile_sand(im, 0, 1)
	_tile_forest(im, 1, 1)
	_tile_forest(im, 2, 1)
	_tile_stone(im, 3, 1)
	_tile_grass(im, 4, 1, 4)
	_tile_dirt(im, 5, 1)
	_tile_wood(im, 6, 1)
	_tile_tilled_preview(im, 7, 1)
	save(im, "terrain.png")

func _grass_base(im: Image, ox: int, oy: int, rng: RandomNumberGenerator) -> void:
	for y in T:
		for x in T:
			var c := C_GRASS
			var n := float(sin(x * 0.7) * cos(y * 0.5))
			if n > 0.6:
				c = C_GRASS_L
			elif n < -0.6:
				c = C_GRASS_D
			px(im, ox + x, oy + y, jitter(c, rng, 0.035))

func _tile_grass(im: Image, cx: int, cy: int, variant: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1000 + variant
	var ox := cx * T
	var oy := cy * T
	_grass_base(im, ox, oy, rng)
	speckle(im, ox, oy, T, T, C_GRASS_D, 26, rng, 0.05)
	# grass blades
	for i in 10 + variant * 3:
		var bx := ox + rng.randi_range(0, T - 2)
		var by := oy + rng.randi_range(2, T - 1)
		px(im, bx, by, C_GRASS_D)
		px(im, bx + 1, by - 1, C_GRASS_L)
		px(im, bx + 1, by, C_GRASS_L)
	if variant == 4:
		for i in 2:
			var fx := ox + rng.randi_range(4, T - 6)
			var fy := oy + rng.randi_range(4, T - 6)
			px(im, fx, fy + 1, C_GRASS_D.darkened(0.2))
			px(im, fx, fy, Color("#f2d55e"))
			px(im, fx + 1, fy, Color("#f7e98a"))
			px(im, fx, fy - 1, Color("#f2d55e"))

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

func _tile_water(im: Image, cx: int, cy: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4001 + cx
	var ox := cx * T
	var oy := cy * T
	for y in T:
		for x in T:
			var t := float(y) / float(T)
			var c := C_WATER.lerp(C_WATER.darkened(0.18), t)
			px(im, ox + x, oy + y, jitter(c, rng, 0.03))
	# ripples
	for i in 5:
		var ry := oy + rng.randi_range(3, T - 4)
		var rx := ox + rng.randi_range(1, T - 12)
		var w := rng.randi_range(4, 9)
		for k in w:
			px(im, rx + k, ry, C_WATER_L)
		px(im, rx, ry + 1, C_WATER_L.darkened(0.15))

func _tile_sand(im: Image, cx: int, cy: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5001 + cx * 3 + cy
	var ox := cx * T
	var oy := cy * T
	for y in T:
		for x in T:
			px(im, ox + x, oy + y, jitter(C_SAND, rng, 0.035))
	speckle(im, ox, oy, T, T, Color("#b09a70"), 30, rng, 0.04)

func _tile_forest(im: Image, cx: int, cy: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 6001 + cx
	var ox := cx * T
	var oy := cy * T
	for y in T:
		for x in T:
			px(im, ox + x, oy + y, jitter(C_FOREST, rng, 0.05))
	speckle(im, ox, oy, T, T, Color("#3c5c2c"), 35, rng, 0.05)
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
		# 田城：柔和的城沟 + 土块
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
