extends RefCounted
## infrastructure_atlas 1.0.0 —— 读取 data/buildings.json 中使用
## art/water_placeholders/ 的设施，生成 12 个候选设施的 4×3 预览图集。
## 每格 64×64；只输出预览，不替换正式占位图。
## 水泵/水箱/洒水器/管道/水阀/风车/水轮/播种机/收割机/磨坊/果酱作坊/干燥机各自独立轮廓。

const GENERATOR_ID := "infrastructure_atlas"
const GENERATOR_VERSION := "1.0.0"
const BUILDINGS_PATH := "res://data/buildings.json"
const CELL := 64
const COLS := 4

## 显式 12 个设施：不再靠 sprite 路径前缀筛选，避免正式美术替换占位图后
## 预览图集突然少格（P3c 换风车/水轮正式图时踩过一次）。
const INFRA_IDS := [
	"water_pump", "water_tank", "water_sprinkler", "water_pipe", "water_valve",
	"windmill", "water_wheel", "seed_drill", "harvester", "mill", "jam_workshop", "dryer",
]

const PALETTES := {
	"water_pump": ["#5d8f9a", "#8a8a82", "#7fb0ba"],
	"water_tank": ["#6f9aa8", "#8a8a82", "#82c4d4"],
	"water_sprinkler": ["#6f9a5a", "#8a8a82", "#82c4d4"],
	"water_pipe": ["#8a8a82", "#6d6d66", "#82c4d4"],
	"water_valve": ["#b84a3f", "#8a8a82", "#82c4d4"],
	"windmill": ["#d9c9a8", "#a34b3e", "#e2c873"],
	"water_wheel": ["#8a5f36", "#6d6d66", "#6f9aa8"],
	"seed_drill": ["#c1503f", "#6d6d66", "#e0b94f"],
	"harvester": ["#5d8f3a", "#6d6d66", "#e0b94f"],
	"mill": ["#cbb18c", "#8a5a3a", "#e0b94f"],
	"jam_workshop": ["#c9a06a", "#a34b3e", "#cf4a3a"],
	"dryer": ["#c9a06a", "#8a6a48", "#d9822f"],
}


static func version() -> String:
	return GENERATOR_VERSION


static func generate(recipe: Dictionary, profile_data: Dictionary) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(BUILDINGS_PATH))
	if typeof(parsed) != TYPE_ARRAY:
		return {"ok": false, "images": {}, "errors": ["data/buildings.json 无法解析"]}
	var by_id := {}
	for entry in parsed:
		var b: Dictionary = entry
		by_id[String(b.get("id", ""))] = b
	var picked: Array = []
	for id in INFRA_IDS:
		if by_id.has(id):
			picked.append(by_id[id])
	if picked.is_empty():
		return {"ok": false, "images": {}, "errors": ["没有基础设施占位条目"]}
	picked.sort_custom(func(a, b): return String(a.get("id", "")) < String(b.get("id", "")))
	var rows := int(ceil(float(picked.size()) / float(COLS)))
	var image := Image.create(COLS * CELL, rows * CELL, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var frames: Array = []
	for i in range(picked.size()):
		var b: Dictionary = picked[i]
		var bid := String(b.get("id", ""))
		var col := i % COLS
		var row := i / COLS
		var cell := Image.create(CELL, CELL, false, Image.FORMAT_RGBA8)
		cell.fill(Color(0, 0, 0, 0))
		_draw_facility(cell, bid)
		image.blit_rect(cell, Rect2i(0, 0, CELL, CELL), Vector2i(col * CELL, row * CELL))
		frames.append({
			"id": "facility:%s" % bid,
			"col": col,
			"row": row,
			"building_id": bid,
			"name": String(b.get("name", bid)),
			"category": String(b.get("category", "")),
			"size": b.get("size", []),
		})
	var output := String((recipe.get("outputs", ["infrastructure_preview.png"]) as Array)[0])
	var manifest := {
		"schema_version": 1,
		"recipe_id": String(recipe.get("recipe_id", "")),
		"recipe_version": int(recipe.get("recipe_version", 1)),
		"generator_id": GENERATOR_ID,
		"generator_version": GENERATOR_VERSION,
		"profile_id": String(profile_data.get("profile_id", "")),
		"seed": int(recipe.get("seed", -1)),
		"inputs": [{"path": BUILDINGS_PATH, "sha256": FileAccess.get_sha256(BUILDINGS_PATH)}],
		"atlases": [{
			"file": output,
			"width": COLS * CELL,
			"height": rows * CELL,
			"cell": {"w": CELL, "h": CELL},
			"columns": COLS,
			"rows": rows,
			"frames": frames,
		}],
	}
	return {"ok": true, "images": {output: image}, "manifest": manifest,
		"width": COLS * CELL, "height": rows * CELL, "errors": []}


static func _draw_facility(img: Image, bid: String) -> void:
	var p: Array = PALETTES.get(bid, PALETTES["water_pipe"])
	var main := Color(String(p[0]))
	var metal := Color(String(p[1]))
	var water := Color(String(p[2]))
	_ellipse(img, 32, 58, 22, 5, Color(0, 0, 0, 0.15))
	match bid:
		"water_pump":
			_pump(img, main, metal, water)
		"water_tank":
			_tank(img, main, metal, water)
		"water_sprinkler":
			_sprinkler(img, main, metal, water)
		"water_pipe":
			_pipe(img, metal, water, false)
		"water_valve":
			_pipe(img, metal, water, true)
		"windmill":
			_windmill(img, main, metal, p[2])
		"water_wheel":
			_wheel(img, main, metal, water)
		"seed_drill":
			_seed_drill(img, main, metal, Color(String(p[2])))
		"harvester":
			_harvester(img, main, metal, p[2])
		"mill":
			_mill(img, main, metal)
		"jam_workshop":
			_workshop(img, main, metal, Color(String(p[2])))
		"dryer":
			_dryer(img, main, metal, Color(String(p[2])))


static func _pump(img: Image, main: Color, metal: Color, water: Color) -> void:
	_rect(img, 20, 40, 18, 18, main.darkened(0.15))
	_rect(img, 21, 41, 16, 16, main)
	_rect(img, 18, 39, 22, 3, metal)
	_line(img, 24, 40, 18, 22, metal)
	for k in range(5):
		_px(img, 18 - int(k / 2), 20 + k, metal.lightened(0.15))
	_line(img, 38, 44, 50, 47, main.darkened(0.2))
	_rect(img, 48, 46, 4, 3, metal)
	for k in range(3):
		_px(img, 52, 50 + k * 2, water)
	_rect(img, 26, 46, 6, 6, main.lightened(0.15))
	_disc(img, 29, 49, 1.5, metal)


static func _tank(img: Image, main: Color, metal: Color, water: Color) -> void:
	_rect(img, 17, 19, 30, 28, main.darkened(0.15))
	_rect(img, 18, 20, 28, 26, main)
	_ellipse(img, 32, 20, 14, 5, main.lightened(0.18))
	_ellipse(img, 32, 47, 14, 4, main.darkened(0.2))
	for y in range(28, 45, 6):
		_rect(img, 17, y, 30, 2, metal)
	_rect(img, 22, 39, 20, 5, water)
	_rect(img, 21, 46, 4, 10, metal)
	_rect(img, 39, 46, 4, 10, metal)
	_line(img, 44, 40, 52, 42, metal)
	_px(img, 52, 44, water)


static func _sprinkler(img: Image, main: Color, metal: Color, water: Color) -> void:
	_line(img, 32, 36, 20, 56, metal)
	_line(img, 32, 36, 44, 56, metal)
	_line(img, 32, 36, 32, 56, metal.darkened(0.15))
	_rect(img, 28, 30, 8, 6, main.darkened(0.2))
	_disc(img, 32, 29, 4, main)
	_disc(img, 32, 29, 2, metal.lightened(0.4))
	for k in range(6):
		var a := -PI + 0.2 + k * 0.55
		for t in range(2, 12, 3):
			_px(img, 32 + int(cos(a) * t), 29 + int(sin(a) * t), water)
		_px(img, 32 + int(cos(a) * 12), 32 + int(sin(a) * 12), water)


static func _pipe(img: Image, metal: Color, water: Color, valve: bool) -> void:
	_rect(img, 8, 38, 48, 9, metal.darkened(0.2))
	_rect(img, 8, 39, 48, 7, metal)
	for x in range(12, 52, 10):
		_rect(img, x, 36, 2, 13, metal.darkened(0.3))
	if valve:
		_disc(img, 32, 42, 9, Color("#b84a3f"))
		_disc(img, 32, 42, 6, Color("#d96a5a"))
		_disc(img, 32, 42, 2, metal)
		for k in range(4):
			var a := float(k) * PI / 4.0
			_line(img, 32, 42, 32 + int(cos(a) * 8), 42 + int(sin(a) * 8), Color("#f0c8b8"))
	else:
		_rect(img, 16, 46, 3, 3, water)
		_rect(img, 30, 46, 3, 3, water)
		_rect(img, 44, 46, 3, 3, water)


static func _windmill(img: Image, wall: Color, metal: Color, blade: String) -> void:
	var b := Color(blade)
	for i in range(10):
		var half := 11 - i
		_rect(img, 32 - half, 20 + i * 2, half * 2, 2, wall.darkened(0.03 * (i % 3)))
	_rect(img, 22, 40, 20, 14, wall.darkened(0.08))
	_rect(img, 29, 48, 7, 10, Color("#6d4a2a"))
	_disc(img, 32, 20, 3, metal.darkened(0.2))
	for k in range(4):
		var a := float(k) * PI / 2.0 + 0.5
		var ex := 32 + int(cos(a) * 14)
		var ey := 20 + int(sin(a) * 14)
		_line(img, 32, 20, ex, ey, metal.darkened(0.15))
		_rect(img, ex - 5, ey - 1, 10, 3, b)
		_line(img, ex - 4, ey - 2, ex + 4, ey - 2, b.lightened(0.15))


static func _wheel(img: Image, wood: Color, metal: Color, water: Color) -> void:
	_disc(img, 32, 30, 18, wood.darkened(0.25))
	_disc(img, 32, 30, 15, Color("#b89a74"))
	_disc(img, 32, 30, 4, wood.darkened(0.2))
	for k in range(8):
		var a := float(k) * PI / 4.0
		_line(img, 32, 30, 32 + int(cos(a) * 15), 30 + int(sin(a) * 15), wood.darkened(0.1))
	for k in range(8):
		var a := float(k) * PI / 4.0
		_rect(img, 32 + int(cos(a) * 18) - 2, 30 + int(sin(a) * 18) - 2, 5, 5, wood)
	_rect(img, 8, 46, 48, 6, water.darkened(0.2))
	_rect(img, 10, 47, 44, 3, water)


static func _seed_drill(img: Image, body: Color, metal: Color, seed: Color) -> void:
	var s := seed
	_rect(img, 12, 36, 36, 12, body.darkened(0.15))
	_rect(img, 13, 37, 34, 10, body)
	_rect(img, 16, 28, 22, 10, metal)
	for k in range(4):
		_line(img, 18 + k * 5, 29, 18 + k * 5, 36, seed.darkened(0.15))
	_disc(img, 20, 49, 6, metal.darkened(0.2))
	_disc(img, 20, 49, 3, metal.lightened(0.2))
	_disc(img, 44, 49, 6, metal.darkened(0.2))
	_disc(img, 44, 49, 3, metal.lightened(0.2))
	for k in range(3):
		_line(img, 8, 40 + k * 4, 2, 40 + k * 4, s)
	_rect(img, 48, 34, 3, 14, metal)


static func _harvester(img: Image, body: Color, metal: Color, accent: String) -> void:
	var a := Color(accent)
	_rect(img, 18, 30, 26, 16, body.darkened(0.12))
	_rect(img, 19, 31, 24, 14, body)
	_rect(img, 20, 22, 14, 9, body.lightened(0.1))
	_rect(img, 20, 22, 14, 3, a.darkened(0.1))
	_disc(img, 26, 50, 8, metal.darkened(0.2))
	_disc(img, 26, 50, 4, metal.lightened(0.15))
	_disc(img, 44, 50, 7, metal.darkened(0.2))
	_disc(img, 44, 50, 3, metal.lightened(0.15))
	# 前部收割台
	_rect(img, 6, 40, 14, 5, a.darkened(0.15))
	for k in range(5):
		_line(img, 6 + k * 3, 40, 5 + k * 3, 34, a)
	_rect(img, 44, 34, 4, 8, a.lightened(0.1))


static func _mill(img: Image, wall: Color, roof: Color) -> void:
	_rect(img, 16, 32, 34, 24, wall)
	_rect(img, 16, 32, 34, 3, wall.lightened(0.08))
	for i in range(6):
		var half := 9 + i * 4
		_rect(img, 33 - half, 23 + i, half * 2, 2, roof.lerp(roof.lightened(0.12), float(i) / 6.0))
	_rect(img, 11, 28, 44, 4, roof.darkened(0.2))
	_rect(img, 30, 42, 7, 14, Color("#6d4a2a"))
	_disc(img, 32, 42, 2, Color("#e0c26a"))
	# 侧挂磨盘
	_disc(img, 50, 42, 7, Color("#9a9a90"))
	_disc(img, 50, 42, 4, Color("#b8b8ae"))
	_line(img, 50, 35, 50, 49, Color("#6d6d66"))
	_rect(img, 42, 36, 3, 12, roof.darkened(0.15))
	_rect(img, 14, 52, 38, 4, Color("#8b8378"))


static func _workshop(img: Image, wall: Color, roof: Color, fruit: Color) -> void:
	_rect(img, 14, 34, 36, 22, wall)
	_rect(img, 14, 34, 36, 3, wall.lightened(0.08))
	for i in range(6):
		var half := 7 + i * 4
		_rect(img, 32 - half, 24 + i, half * 2, 2, roof.lerp(roof.lightened(0.15), float(i) / 6.0))
	_rect(img, 28, 44, 8, 12, Color("#6d4a2a"))
	_rect(img, 16, 54, 32, 3, Color("#8b8378"))
	# 果酱罐招牌
	_rect(img, 42, 30, 9, 11, Color("#efe3c8"))
	_rect(img, 43, 33, 7, 7, fruit)
	_rect(img, 43, 31, 7, 2, Color("#c9b995"))
	# 门口果筐
	_rect(img, 8, 46, 7, 8, Color("#9a6c3e"))
	_disc(img, 10, 46, 2, fruit)
	_disc(img, 13, 45, 2, fruit.lightened(0.15))


static func _dryer(img: Image, wall: Color, roof: Color, heat: Color) -> void:
	_rect(img, 12, 34, 38, 22, wall)
	_rect(img, 12, 34, 38, 3, wall.lightened(0.08))
	for i in range(7):
		var half := 8 + i * 3
		_rect(img, 31 - half, 22 + i, half * 2, 2, roof.darkened(0.05 * (i % 2)))
	_rect(img, 26, 44, 9, 12, Color("#6d4a2a"))
	# 侧面晾晒架
	_rect(img, 50, 34, 8, 2, Color("#6d4a2a"))
	_rect(img, 52, 36, 2, 18, Color("#8a6a48"))
	for k in range(2):
		_rect(img, 48, 42 + k * 7, 11, 2, Color("#b89a74"))
		_disc(img, 52, 41 + k * 7, 1.5, heat)
	# 太阳
	_disc(img, 12, 16, 5, Color("#f0cc66"))
	for k in range(8):
		var a := float(k) * PI / 4.0
		_px(img, 12 + int(cos(a) * 8), 16 + int(sin(a) * 8), heat.lightened(0.2))
	_rect(img, 10, 54, 42, 3, Color("#8b8378"))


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
