extends RefCounted
## building_atlas 1.0.0 —— 读取 data/buildings.json，生成 9 个主建筑预览图集。
## 每个建筑一格 160×128；只输出预览，不写正式 art/。
## 轮廓按建筑用途区分：农舍红顶烟囱、仓库大双门、商店条纹遮阳篷、
## 工坊齿轮招牌与木料、储藏室板条箱、工作间工作台；
## 鸡舍/牛棚/腌渍缸使用各自的墙顶配色。

const GENERATOR_ID := "building_atlas"
const GENERATOR_VERSION := "1.0.0"
const BUILDINGS_PATH := "res://data/buildings.json"
const CELL_W := 160
const CELL_H := 128
const COLS := 3
## 这些设施/装备有专门产物，不进入 9 座主建筑的预览图集。
const SKIP_IDS := ["sheep_pen", "pig_pen", "auto_care_station", "compost_bin",
		"windmill", "water_wheel", "slaughterhouse", "tannery", "loom", "beehive"]

const PALETTES := {
	"house": {"wall": "#d8c39b", "roof": "#a34b3e", "trim": "#efe3c8", "accent": "#e2b95c"},
	"warehouse": {"wall": "#b89a74", "roof": "#6f4430", "trim": "#e0d3b8", "accent": "#c9a35c"},
	"shop": {"wall": "#d9c49b", "roof": "#4d6b8f", "trim": "#f2e6c8", "accent": "#c1503f"},
	"workshop": {"wall": "#c2a987", "roof": "#5d5147", "trim": "#e6d6b8", "accent": "#8a6a48"},
	"storage": {"wall": "#cbb086", "roof": "#6d7a4a", "trim": "#ece0c4", "accent": "#9a6c3e"},
	"workroom": {"wall": "#c9b28f", "roof": "#5b6b8a", "trim": "#ece0c4", "accent": "#7a9a5a"},
	"chicken_coop": {"wall": "#d8c39b", "roof": "#b85a45", "trim": "#f4ead1", "accent": "#e0bd63"},
	"cow_barn": {"wall": "#b86a52", "roof": "#5f5147", "trim": "#efe2c8", "accent": "#c9a35c"},
	"pickling_crocks": {"wall": "#cfb48a", "roof": "#7b5638", "trim": "#efe3c8", "accent": "#9a6c3e"},
}


static func version() -> String:
	return GENERATOR_VERSION


static func generate(recipe: Dictionary, profile_data: Dictionary) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(BUILDINGS_PATH))
	if typeof(parsed) != TYPE_ARRAY:
		return {"ok": false, "images": {}, "errors": ["data/buildings.json 无法解析"]}
	var picked: Array = []
	for entry in parsed:
		var b: Dictionary = entry
		var sprite := String(b.get("sprite", ""))
		if sprite.begins_with("res://art/building_"):
			# P1 畜牧设施、P3b 自动照料台与 P3c 堆肥箱使用专用精灵，由专门产物覆盖；
			# 这里保持 9 格主建筑预览合同，不把专用设施塞进 3×3 预览。
			if String(b.get("id", "")) in SKIP_IDS:
				continue
			picked.append(b)
	if picked.is_empty():
		return {"ok": false, "images": {}, "errors": ["没有可生成的主建筑"]}
	# 固定顺序，保证输出稳定
	picked.sort_custom(func(a, b): return String(a.get("id", "")) < String(b.get("id", "")))
	var cols := COLS
	var rows := int(ceil(float(picked.size()) / float(cols)))
	var image := Image.create(cols * CELL_W, rows * CELL_H, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var frames: Array = []
	var total := cols * rows
	for i in range(picked.size()):
		var b: Dictionary = picked[i]
		var bid := String(b.get("id", ""))
		var col := i % cols
		var row := i / cols
		_draw_building(image, col * CELL_W, row * CELL_H, bid, String(b.get("name", bid)))
		frames.append({
			"id": "building:%s" % bid,
			"col": col,
			"row": row,
			"building_id": bid,
			"name": String(b.get("name", bid)),
			"size": b.get("size", []),
		})
	# 最后一行不满时补空位帧，保证「每格一帧」的图集合同恒成立。
	for i in range(picked.size(), total):
		var col := i % cols
		var row := i / cols
		_draw_empty_slot(image, col * CELL_W, row * CELL_H)
		frames.append({"id": "building:empty:%d" % i, "col": col, "row": row,
			"kind": "empty"})
	var output := String((recipe.get("outputs", ["buildings_preview.png"]) as Array)[0])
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
			"width": cols * CELL_W,
			"height": rows * CELL_H,
			"cell": {"w": CELL_W, "h": CELL_H},
			"columns": cols,
			"rows": rows,
			"frames": frames,
		}],
	}
	return {"ok": true, "images": {output: image}, "manifest": manifest,
		"width": cols * CELL_W, "height": rows * CELL_H, "errors": []}


static func _draw_empty_slot(img: Image, ox: int, oy: int) -> void:
	var frame := Color("#8b8378")
	var fill := Color("#c9c2b4")
	_rect(img, ox + 14, oy + 10, CELL_W - 28, CELL_H - 20, fill)
	for x in range(ox + 18, ox + CELL_W - 18, 12):
		_rect(img, x, oy + 14, 6, 3, frame)
		_rect(img, x, oy + CELL_H - 17, 6, 3, frame)
	for y in range(oy + 18, oy + CELL_H - 18, 12):
		_rect(img, ox + 18, y, 3, 6, frame)
		_rect(img, ox + CELL_W - 21, y, 3, 6, frame)
	_line(img, ox + 24, oy + 26, ox + CELL_W - 24, oy + CELL_H - 26, frame)
	_line(img, ox + CELL_W - 24, oy + 26, ox + 24, oy + CELL_H - 26, frame)


static func _draw_building(img: Image, ox: int, oy: int, bid: String, _name: String) -> void:
	var p: Dictionary = PALETTES.get(bid, PALETTES["house"])
	var wall := Color(String(p["wall"]))
	var roof := Color(String(p["roof"]))
	var trim := Color(String(p["trim"]))
	var accent := Color(String(p["accent"]))
	var cx := ox + CELL_W / 2
	var base := oy + CELL_H - 8
	_ellipse(img, cx, base + 2, 62, 7, Color(0, 0, 0, 0.16))
	# 墙体
	_rect(img, ox + 20, oy + 50, 120, 72, wall)
	_rect(img, ox + 20, oy + 50, 120, 4, wall.lightened(0.08))
	for y in range(oy + 58, oy + 118, 9):
		_line(img, ox + 20, y, ox + 139, y, wall.darkened(0.06))
	for x in range(ox + 34, ox + 139, 22):
		_line(img, x, oy + 54, x, oy + 121, wall.darkened(0.05))
	# 石基
	_rect(img, ox + 18, oy + 116, 124, 7, Color("#8b8378"))
	for x in range(ox + 22, ox + 138, 13):
		_rect(img, x, oy + 117, 9, 5, Color("#9c9486"))
	# 屋顶
	_roof(img, cx, oy + 18, oy + 52, 74, 12, roof)
	_rect(img, ox + 12, oy + 50, 136, 5, roof.darkened(0.28))
	# 烟囱
	if bid in ["house", "workshop"]:
		_rect(img, ox + 113, oy + 8, 12, 24, Color("#8a6a55"))
		_rect(img, ox + 111, oy + 6, 16, 5, Color("#5f4737"))
		for k in range(3):
			_disc(img, ox + 123 + k * 3, oy + 4 - k * 4, 3.0 - k * 0.5, Color(0.75, 0.75, 0.72, 0.45 - k * 0.1))
	# 门窗
	_window(img, ox + 33, oy + 64, 20, 16, trim)
	_window(img, ox + 107, oy + 64, 20, 16, trim)
	if bid == "warehouse":
		_door(img, cx - 28, oy + 72, 56, 44, Color("#7a5233"), trim)
		_line(img, cx - 26, oy + 74, cx + 26, oy + 114, Color("#5d3c22"))
		_line(img, cx + 26, oy + 74, cx - 26, oy + 114, Color("#5d3c22"))
		_crate(img, ox + 12, oy + 94, 22, accent)
		_crate(img, ox + 126, oy + 90, 24, accent.darkened(0.1))
	elif bid == "storage":
		_door(img, cx - 14, oy + 78, 28, 38, Color("#7a5233"), trim)
		_crate(img, ox + 24, oy + 88, 28, accent)
		_crate(img, ox + 54, oy + 94, 24, accent.lightened(0.08))
		_barrel(img, ox + 118, oy + 100, accent.darkened(0.2))
	else:
		_door(img, cx - 12, oy + 78, 24, 38, Color("#7a5233"), trim)
	# 各建筑识别物
	match bid:
		"house":
			_rect(img, ox + 30, oy + 84, 26, 5, Color("#7a5233"))
			for k in range(5):
				_disc(img, ox + 34 + k * 5, oy + 83, 2.4, Color("#c1503f"))
			_rect(img, cx - 8, oy + 57, 16, 6, trim)
		"shop":
			for k in range(10):
				_rect(img, ox + 24 + k * 12, oy + 56, 12, 10,
					Color("#c1503f") if k % 2 == 0 else Color("#f0e2bd"))
			_rect(img, ox + 24, oy + 66, 120, 2, Color("#8a6a48"))
			_sign(img, cx, oy + 40, accent, trim)
		"workshop":
			_gear(img, ox + 124, oy + 68, 10, accent)
			for k in range(4):
				_rect(img, ox + 8, oy + 102 + k * 5, 26, 4, Color("#9a7448").lightened(0.06 * k))
				_line(img, ox + 8, oy + 102 + k * 5, ox + 34, oy + 102 + k * 5, Color("#6d4a2a"))
		"workroom":
			_bench(img, ox + 118, oy + 96, accent)
			_rect(img, cx - 6, oy + 38, 12, 9, trim)
		"warehouse":
			_rect(img, cx - 10, oy + 56, 20, 8, trim)
		"storage":
			_rect(img, cx - 10, oy + 56, 20, 8, trim)


static func _roof(img: Image, cx: int, top: int, bottom: int, half_bottom: int, half_top: int, roof: Color) -> void:
	for y in range(top, bottom):
		var t := float(y - top) / float(bottom - top)
		var half := int(lerpf(float(half_top), float(half_bottom), t))
		var c := roof.lerp(roof.lightened(0.12), t)
		_rect(img, cx - half, y, half * 2, 1, c)
	for y in range(top + 4, bottom, 6):
		var t2 := float(y - top) / float(bottom - top)
		var half2 := int(lerpf(float(half_top), float(half_bottom), t2))
		_line(img, cx - half2, y, cx + half2, y, roof.darkened(0.10))


static func _window(img: Image, x: int, y: int, w: int, h: int, trim: Color) -> void:
	_rect(img, x - 2, y - 2, w + 4, h + 4, trim)
	_rect(img, x, y, w, h, Color("#82a9bf"))
	_rect(img, x, y, w, 2, Color("#b8d6e4"))
	_rect(img, x + w / 2 - 1, y, 2, h, trim)
	_rect(img, x, y + h / 2 - 1, w, 2, trim)


static func _door(img: Image, x: int, y: int, w: int, h: int, wood: Color, trim: Color) -> void:
	_rect(img, x - 2, y - 2, w + 4, h + 2, trim)
	_rect(img, x, y, w, h, wood)
	for yy in range(y + 4, y + h, 6):
		_line(img, x + 2, yy, x + w - 3, yy, wood.darkened(0.12))
	_rect(img, x + w - 5, y + h / 2 - 1, 2, 2, Color("#e0c26a"))


static func _sign(img: Image, cx: int, y: int, accent: Color, trim: Color) -> void:
	_rect(img, cx - 18, y, 36, 13, trim)
	_rect(img, cx - 18, y, 36, 2, accent.darkened(0.2))
	_disc(img, cx - 7, y + 7, 3.0, accent)
	_px(img, cx - 8, y + 6, accent.lightened(0.25))
	_line(img, cx + 1, y + 4, cx + 12, y + 4, accent.darkened(0.15))
	_line(img, cx + 1, y + 9, cx + 10, y + 9, accent.darkened(0.15))


static func _gear(img: Image, cx: int, cy: int, r: int, c: Color) -> void:
	_disc(img, cx, cy, r, c.darkened(0.15))
	_disc(img, cx, cy, r - 3, c.lightened(0.12))
	_disc(img, cx, cy, 2.0, c.darkened(0.3))
	for k in range(8):
		var a := float(k) * PI / 4.0
		_rect(img, cx + int(cos(a) * r) - 1, cy + int(sin(a) * r) - 1, 3, 3, c.darkened(0.15))


static func _crate(img: Image, x: int, y: int, s: int, c: Color) -> void:
	_rect(img, x, y, s, s - 2, c.darkened(0.18))
	_rect(img, x + 2, y + 2, s - 4, s - 6, c)
	_line(img, x + 2, y + 2, x + s - 3, y + s - 5, c.darkened(0.3))
	_line(img, x + s - 3, y + 2, x + 2, y + s - 5, c.darkened(0.3))
	_rect(img, x + 2, y + 2, s - 4, 2, c.lightened(0.15))


static func _barrel(img: Image, x: int, y: int, c: Color) -> void:
	_rect(img, x, y, 18, 24, c.darkened(0.15))
	_rect(img, x + 2, y + 1, 14, 22, c)
	_rect(img, x, y + 4, 18, 2, Color("#5d4734"))
	_rect(img, x, y + 17, 18, 2, Color("#5d4734"))


static func _bench(img: Image, x: int, y: int, c: Color) -> void:
	_rect(img, x, y, 34, 5, c.darkened(0.1))
	_rect(img, x + 2, y + 5, 3, 18, c.darkened(0.25))
	_rect(img, x + 29, y + 5, 3, 18, c.darkened(0.25))
	_rect(img, x + 7, y - 8, 8, 8, Color("#9a7448"))
	_line(img, x + 10, y - 14, x + 13, y - 8, Color("#5d4734"))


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
