extends RefCounted
## item_icon_atlas 1.1.0 —— 读取 art/item_icons.json 的正式格子映射，
## 生成 8×7、32px 的物品图标预览。作物产物直接复用 art/crops.png 的成熟帧，
## 种子/工具/食材/建材/家具按类别绘制；未占用的格子补通用包裹，保证整幅非空。

const GENERATOR_ID := "item_icon_atlas"
const GENERATOR_VERSION := "1.0.0"
const MAPPING_PATH := "res://art/item_icons.json"
const ITEMS_PATH := "res://data/items.json"
const CROPS_PATH := "res://data/crops.json"
const CROP_ATLAS := "res://art/crops.png"
const COLS := 8
const ROWS := 7   # 最少 7 行；映射里出现更低的行时按实际最大行自动加高
const CELL := 32

const CROP_COLORS := {
	"wheat": "#dcc061", "wheat_durum": "#e2c25c", "corn": "#e0b94f",
	"potato": "#c9a76a", "carrot": "#d9732f", "tomato": "#cf4a3a",
	"tomato_cherry": "#d94a3a", "strawberry": "#cf3f46", "pumpkin": "#d97a2b",
	"lettuce": "#7ab85c", "lettuce_ice": "#9fcf86", "soybean": "#a9cf62",
}


static func version() -> String:
	return GENERATOR_VERSION


static func generate(recipe: Dictionary, profile_data: Dictionary) -> Dictionary:
	var mapping_res: Variant = JSON.parse_string(FileAccess.get_file_as_string(MAPPING_PATH))
	if typeof(mapping_res) != TYPE_DICTIONARY:
		return {"ok": false, "images": {}, "errors": ["art/item_icons.json 无法解析"]}
	var mapping: Dictionary = mapping_res
	var crops: Array = []
	var crops_res: Variant = JSON.parse_string(FileAccess.get_file_as_string(CROPS_PATH))
	if typeof(crops_res) == TYPE_ARRAY:
		crops = crops_res
	var art_by_id := {}
	for c in crops:
		art_by_id[String((c as Dictionary).get("id", ""))] = int((c as Dictionary).get("art", -1))
	var atlas_img: Image = null
	if FileAccess.file_exists(CROP_ATLAS):
		atlas_img = Image.new()
		if atlas_img.load_png_from_buffer(FileAccess.get_file_as_bytes(CROP_ATLAS)) != OK:
			atlas_img = null
	var rows := ROWS
	for raw_coord in mapping.values():
		rows = maxi(rows, int((raw_coord as Array)[1]) / CELL + 1)
	var cells: Dictionary = {}
	for raw_id in mapping.keys():
		var item_id := String(raw_id)
		var coord: Array = mapping[raw_id]
		var x := int(coord[0]) / CELL
		var y := int(coord[1]) / CELL
		if x < 0 or y < 0 or x >= COLS or y >= rows:
			return {"ok": false, "images": {}, "errors": ["图标坐标越界：%s" % item_id]}
		var key := y * COLS + x
		if not cells.has(key):
			cells[key] = []
		(cells[key] as Array).append(item_id)
	var image := Image.create(COLS * CELL, rows * CELL, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var frames: Array = []
	var covered := {}
	for row in range(rows):
		for col in range(COLS):
			var key := row * COLS + col
			var ids: Array = (cells.get(key, []) as Array).duplicate()
			ids.sort()
			var ox := col * CELL
			var oy := row * CELL
			if ids.is_empty():
				var empty_id := "empty:%d" % key
				_draw_empty_slot(image, ox, oy)
				frames.append({"id": empty_id, "col": col, "row": row, "kind": "empty", "aliases": []})
				continue
			var primary := String(ids[0])
			_draw_item(image, ox, oy, primary, art_by_id, atlas_img)
			covered[primary] = true
			for alias in ids:
				covered[String(alias)] = true
			frames.append({"id": "item:%s" % primary, "col": col, "row": row,
				"kind": _kind_of(primary), "aliases": ids})
	var missing: Array = []
	for id in mapping.keys():
		if not covered.has(String(id)):
			missing.append(String(id))
	if not missing.is_empty():
		return {"ok": false, "images": {}, "errors": ["图标未覆盖：%s" % ", ".join(missing)]}
	var output := String((recipe.get("outputs", ["item_icons_preview.png"]) as Array)[0])
	var manifest := {
		"schema_version": 1,
		"recipe_id": String(recipe.get("recipe_id", "")),
		"recipe_version": int(recipe.get("recipe_version", 1)),
		"generator_id": GENERATOR_ID,
		"generator_version": GENERATOR_VERSION,
		"profile_id": String(profile_data.get("profile_id", "")),
		"seed": int(recipe.get("seed", -1)),
		"inputs": [
			{"path": MAPPING_PATH, "sha256": FileAccess.get_sha256(MAPPING_PATH)},
			{"path": ITEMS_PATH, "sha256": FileAccess.get_sha256(ITEMS_PATH)},
			{"path": CROPS_PATH, "sha256": FileAccess.get_sha256(CROPS_PATH)},
			{"path": CROP_ATLAS, "sha256": FileAccess.get_sha256(CROP_ATLAS)},
		],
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


static func _kind_of(id: String) -> String:
	if id.begins_with("crop_"):
		return "produce"
	if id.begins_with("seed_"):
		return "seed"
	if id.begins_with("food_") or id.begins_with("dried_") or id in ["bread", "jam", "flour", "cornmeal"]:
		return "food"
	if id in ["hoe", "sickle", "watering_can", "seed_bag"]:
		return "tool"
	if id in ["timber", "plank", "stone", "crate"]:
		return "material"
	if id.begins_with("furniture_"):
		return "furniture"
	return "item"


static func _draw_item(img: Image, ox: int, oy: int, id: String, art_by_id: Dictionary, atlas_img: Image) -> void:
	var cx := ox + 16
	var bottom := oy + 27
	_ellipse(img, cx, bottom + 2, 9, 3, Color(0, 0, 0, 0.14))
	# —— 水产（P7）：鱼苗 / 成鱼 / 鱼片 / 鱼饲料 / 鱼料理
	if id.begins_with("fish_fry_"):
		_icon_fry(img, ox, oy, Color("#cbb072") if id.ends_with("carp") else Color("#b4b6ac"))
		return
	if id == "fish_carp" or id == "fish_crucian":
		_icon_fish(img, ox, oy, Color("#d39150") if id == "fish_carp" else Color("#9aa6ae"), id == "fish_carp")
		return
	if id == "fish_fillet":
		_icon_fillet(img, ox, oy)
		return
	if id == "fish_feed":
		_sack(img, ox, oy, Color("#b9a374"), Color("#6f5a34"))
		for k in range(4):
			_disc(img, ox + 12 + (k % 2) * 8, oy + 16 + (k / 2) * 5, 1.8, Color("#7a5a2a"))
		return
	if id == "food_grilled_fish":
		_icon_grilled_fish(img, ox, oy)
		return
	if id == "food_fish_soup":
		_icon_fish_soup(img, ox, oy)
		return
	if id.begins_with("crop_"):
		var cid := id.substr(5)
		if cid == "potato":
			_icon_potato(img, ox, oy)
			return
		if cid == "carrot":
			_icon_carrot(img, ox, oy)
			return
		var art := int(art_by_id.get(cid, -1))
		if atlas_img != null and art >= 0 and art * CELL < atlas_img.get_width():
			var region := atlas_img.get_region(Rect2i(art * CELL, 4 * CELL, CELL, CELL))
			img.blit_rect(region, Rect2i(0, 0, CELL, CELL), Vector2i(ox, oy))
			return
		_produce(img, ox, oy, String(CROP_COLORS.get(cid, "#8fbf5a")), cid)
		return
	if id.begins_with("seed_"):
		_seed_packet(img, ox, oy, String(CROP_COLORS.get(id.substr(5), "#8fbf5a")))
		return
	if id == "hoe":
		_tool_hoe(img, ox, oy)
		return
	if id == "sickle":
		_tool_sickle(img, ox, oy)
		return
	if id == "watering_can":
		_tool_can(img, ox, oy)
		return
	if id == "seed_bag":
		_sack(img, ox, oy, Color("#b89a64"), Color("#7a5a34"))
		return
	if id == "coin":
		_disc(img, cx, oy + 16, 10, Color("#d9a83c"))
		_disc(img, cx, oy + 16, 8, Color("#f0cc66"))
		_rect(img, cx - 3, oy + 11, 6, 10, Color("#d9a83c"))
		return
	if id == "crate":
		_crate(img, ox + 5, oy + 7, 22, Color("#b58a56"))
		return
	if id == "timber":
		for k in range(3):
			_rect(img, ox + 4, oy + 9 + k * 5, 24, 4, Color("#8a5f36").lightened(0.05 * k))
			_px(img, ox + 6, oy + 10 + k * 5, Color("#c9a06a"))
		return
	if id == "plank":
		for k in range(3):
			_rect(img, ox + 4, oy + 7 + k * 6, 24, 5, Color("#c9a06a").darkened(0.05 * k))
			_line(img, ox + 4, oy + 7 + k * 6, ox + 27, oy + 7 + k * 6, Color("#8a5f36"))
		return
	if id == "stone":
		_disc(img, cx - 3, oy + 19, 6, Color("#8a8a82"))
		_disc(img, cx + 5, oy + 21, 5, Color("#9a9a90"))
		_px(img, cx - 4, oy + 16, Color("#b0b0a6"))
		return
	if id == "compost":
		_sack(img, ox, oy, Color("#6f7a42"), Color("#4b542b"))
		_disc(img, ox + 16, oy + 17, 4, Color("#9ac05a"))
		return
	if id == "lime":
		# 石灰：灰白纸袋，袋口压一道，旁边落几粒碎块
		_sack(img, ox, oy, Color("#e2ded4"), Color("#a8a49a"))
		_rect(img, ox + 9, oy + 13, 14, 3, Color("#cfcabd"))
		_disc(img, ox + 11, oy + 24, 2, Color("#f4f1e8"))
		_disc(img, ox + 20, oy + 25, 1.6, Color("#f4f1e8"))
		return
	if id == "sulfur":
		# 硫磺：亮黄粉末袋，颜色故意比别的袋子跳
		_sack(img, ox, oy, Color("#e8c53c"), Color("#a8871c"))
		_rect(img, ox + 9, oy + 13, 14, 3, Color("#f6dc72"))
		_px(img, ox + 13, oy + 20, Color("#fff2a8"))
		return
	if id == "wood_ash":
		# 草木灰：灰黑袋子，上面留两点没烧透的火星
		_sack(img, ox, oy, Color("#6c6a66"), Color("#3f3e3b"))
		_disc(img, ox + 14, oy + 20, 2, Color("#8f8d88"))
		_px(img, ox + 19, oy + 23, Color("#c9743c"))
		return
	if id == "feed_grain":
		_sack(img, ox, oy, Color("#c9a06a"), Color("#7a5a34"))
		for k in range(4):
			_disc(img, ox + 11 + (k % 2) * 9, oy + 16 + (k / 2) * 6, 2.2, Color("#e0b94f"))
		return
	if id == "egg":
		_ellipse(img, ox + 16, oy + 17, 7, 9, Color("#efe3c8"))
		_ellipse(img, ox + 15, oy + 16, 5, 7, Color("#fbf4e4"))
		_px(img, ox + 13, oy + 12, Color("#ffffff"))
		return
	if id == "pickled_carrot" or id == "pickled_tomato":
		_rect(img, ox + 8, oy + 8, 16, 20, Color("#eee2c6"))
		_rect(img, ox + 10, oy + 4, 12, 5, Color("#c44e3e") if id == "pickled_carrot" else Color("#466e3a"))
		if id == "pickled_carrot":
			for k in range(3):
				_rect(img, ox + 11 + k * 5, oy + 12, 3, 14, Color("#e07a2c"))
		else:
			for k in range(2):
				_disc(img, ox + 16, oy + 15 + k * 6, 5, Color("#ce3a30"))
		return
	if id == "bran":
		_sack(img, ox, oy, Color("#d6ba8c"), Color("#7a5e38"))
		_disc(img, ox + 16, oy + 20, 3, Color("#ae8a52"))
		return
	if id == "salt":
		_sack(img, ox, oy, Color("#e8e8e4"), Color("#9a9a94"))
		return
	if id == "wild_mushroom":
		_rect(img, ox + 13, oy + 17, 6, 10, Color("#f0e2c4"))
		_ellipse(img, ox + 16, oy + 14, 9, 7, Color("#be4a36"))
		_px(img, ox + 12, oy + 11, Color("#f6e2c8"))
		_px(img, ox + 19, oy + 13, Color("#f6e2c8"))
		return
	if id == "wild_berries":
		for k in range(4):
			_disc(img, ox + 11 + (k % 2) * 7, oy + 17 + (k / 2) * 6, 4, Color("#92305a"))
		_disc(img, ox + 19, oy + 10, 4, Color("#568c3e"))
		return
	if id == "wild_herb":
		_line(img, ox + 16, oy + 10, ox + 16, oy + 28, Color("#466e36"))
		for k in range(4):
			_ellipse(img, ox + 10 + (k % 2) * 10, oy + 13 + (k / 2) * 7, 5, 3, Color("#70a44c"))
		return
	if id == "milk":
		_rect(img, ox + 10, oy + 9, 12, 18, Color("#e8eef0"))
		_rect(img, ox + 11, oy + 10, 10, 15, Color("#fbfdfd"))
		_rect(img, ox + 12, oy + 5, 8, 5, Color("#7fa4b0"))
		_rect(img, ox + 14, oy + 15, 4, 5, Color("#6f9aa8"))
		return
	if id in ["flour", "cornmeal"]:
		_sack(img, ox, oy, Color("#efe3c8"), Color("#c9b995"))
		_rect(img, ox + 8, oy + 12, 16, 6, Color("#d9b45c") if id == "cornmeal" else Color("#e8d7b0"))
		return
	if id == "bread":
		_ellipse(img, cx, oy + 16, 9, 7, Color("#c98a46"))
		_disc(img, cx - 3, oy + 14, 4, Color("#e0b06a"))
		_line(img, cx - 7, oy + 12, cx + 1, oy + 9, Color("#8a5a2a"))
		return
	if id == "jam" or id.begins_with("food_"):
		var content := Color("#d9822f") if id.contains("pumpkin") else Color("#a83f45")
		_jar(img, ox, oy, content)
		return
	if id.begins_with("dried_"):
		for k in range(3):
			_ellipse(img, ox + 9 + k * 7, oy + 15 + (k % 2) * 4, 5, 4, Color("#b8563f"))
			_px(img, ox + 8 + k * 7, oy + 14 + (k % 2) * 4, Color("#d98a6a"))
		return
	if id == "furniture_stool":
		_rect(img, ox + 6, oy + 10, 20, 4, Color("#a97a4a"))
		_rect(img, ox + 8, oy + 14, 3, 12, Color("#7a5233"))
		_rect(img, ox + 21, oy + 14, 3, 12, Color("#7a5233"))
		return
	if id == "furniture_lamp":
		_disc(img, cx, oy + 9, 6, Color("#f0d078"))
		_rect(img, cx - 1, oy + 13, 2, 12, Color("#6d5a45"))
		_rect(img, cx - 5, oy + 25, 10, 2, Color("#6d5a45"))
		return
	_draw_parcel(img, ox, oy, Color("#b9a37e"))


static func _produce(img: Image, ox: int, oy: int, color: String, cid: String) -> void:
	var c := Color(color)
	var cx := ox + 16
	if cid in ["wheat", "wheat_durum", "corn"]:
		for k in range(3):
			_rect(img, cx - 6 + k * 4, oy + 8, 3, 17, c.darkened(0.08))
			_rect(img, cx - 6 + k * 4, oy + 7, 3, 7, c.lightened(0.15))
	elif cid in ["potato", "carrot"]:
		_ellipse(img, cx, oy + 17, 7, 9, c)
		_px(img, cx - 2, oy + 12, c.lightened(0.3))
		if cid == "carrot":
			for k in range(3):
				_line(img, cx - 2 + k * 3, oy + 7, cx - 4 + k * 4, oy + 4, Color("#4f7f38"))
	elif cid in ["lettuce", "lettuce_ice"]:
		_disc(img, cx, oy + 17, 9, c.darkened(0.12))
		_disc(img, cx - 1, oy + 16, 6, c)
		_disc(img, cx, oy + 15, 3, c.lightened(0.18))
	else:
		_disc(img, cx, oy + 17, 8, c)
		_disc(img, cx - 2, oy + 15, 3, c.lightened(0.25))
		if cid in ["tomato", "tomato_cherry", "strawberry", "pumpkin", "soybean"]:
			_px(img, cx, oy + 8, Color("#4f7f38"))
			_px(img, cx - 1, oy + 8, Color("#4f7f38"))


static func _icon_potato(img: Image, ox: int, oy: int) -> void:
	var c := Color("#b98a54")
	_ellipse(img, ox + 13, oy + 17, 7, 8, c.darkened(0.12))
	_ellipse(img, ox + 13, oy + 17, 6, 7, c)
	_ellipse(img, ox + 21, oy + 19, 5, 6, c.darkened(0.2))
	_ellipse(img, ox + 21, oy + 19, 4, 5, c.lightened(0.06))
	for p in [Vector2i(10, 15), Vector2i(15, 20), Vector2i(19, 16), Vector2i(23, 21)]:
		_px(img, ox + p.x, oy + p.y, c.darkened(0.35))
	_px(img, ox + 11, oy + 13, c.lightened(0.3))


static func _icon_carrot(img: Image, ox: int, oy: int) -> void:
	var orange := Color("#d9732f")
	for k in range(3):
		_line(img, ox + 14 + k * 2, oy + 8, ox + 12 + k * 3, oy + 2, Color("#4f7f38"))
	_ellipse(img, ox + 16, oy + 17, 5, 9, orange.darkened(0.12))
	_ellipse(img, ox + 16, oy + 17, 4, 8, orange)
	_ellipse(img, ox + 16, oy + 24, 2, 5, orange.darkened(0.08))
	_px(img, ox + 16, oy + 25, orange.darkened(0.2))
	for k in range(3):
		_line(img, ox + 12, oy + 12 + k * 3, ox + 19, oy + 11 + k * 3, orange.lightened(0.22))


static func _seed_packet(img: Image, ox: int, oy: int, color: String) -> void:
	var c := Color(color)
	_rect(img, ox + 7, oy + 4, 18, 23, Color("#efe3c8"))
	_rect(img, ox + 6, oy + 4, 20, 5, Color("#d9c9a8"))
	_rect(img, ox + 7, oy + 10, 18, 8, c.darkened(0.08))
	for k in range(3):
		_disc(img, ox + 12 + k * 4, oy + 18, 1.6, Color("#5d4734"))
	_line(img, ox + 7, oy + 26, ox + 25, oy + 26, Color("#b9a37e"))


static func _tool_hoe(img: Image, ox: int, oy: int) -> void:
	_line(img, ox + 7, oy + 24, ox + 20, oy + 7, Color("#8a5f36"))
	_rect(img, ox + 19, oy + 5, 8, 3, Color("#8a8a82"))
	_rect(img, ox + 25, oy + 7, 3, 7, Color("#9a9a90"))


static func _tool_sickle(img: Image, ox: int, oy: int) -> void:
	for k in range(9):
		var a := -0.9 + float(k) * 0.25
		_disc(img, ox + 16 + int(cos(a) * 8), oy + 16 + int(sin(a) * 8), 1.5, Color("#c9c2b0"))
	_line(img, ox + 17, oy + 8, ox + 24, oy + 22, Color("#6d4a2a"))


static func _tool_can(img: Image, ox: int, oy: int) -> void:
	_rect(img, ox + 8, oy + 11, 17, 13, Color("#5d8f9a"))
	_rect(img, ox + 9, oy + 12, 15, 3, Color("#7fb0ba"))
	_line(img, ox + 24, oy + 13, ox + 28, oy + 8, Color("#5d8f9a"))
	_px(img, ox + 28, oy + 7, Color("#9ac0c8"))
	for k in range(5):
		_line(img, ox + 17 + k, oy + 5, ox + 15 + k * 2, oy + 1, Color("#82a9bf"))


static func _sack(img: Image, ox: int, oy: int, body: Color, tie: Color) -> void:
	_rect(img, ox + 6, oy + 9, 20, 18, body.darkened(0.1))
	_rect(img, ox + 7, oy + 10, 18, 16, body)
	_rect(img, ox + 9, oy + 5, 14, 5, body.lightened(0.08))
	_rect(img, ox + 11, oy + 6, 10, 2, tie)
	_rect(img, ox + 6, oy + 26, 20, 2, body.darkened(0.3))


static func _jar(img: Image, ox: int, oy: int, content: Color) -> void:
	_rect(img, ox + 8, oy + 8, 16, 18, Color(0.7, 0.8, 0.8, 0.35))
	_rect(img, ox + 9, oy + 12, 14, 13, content)
	_rect(img, ox + 7, oy + 5, 18, 4, Color("#c9b995"))
	_rect(img, ox + 10, oy + 13, 4, 8, content.lightened(0.25))


static func _crate(img: Image, x: int, y: int, s: int, c: Color) -> void:
	_rect(img, x, y, s, s - 1, c.darkened(0.25))
	_rect(img, x + 2, y + 2, s - 4, s - 5, c)
	_line(img, x + 2, y + 2, x + s - 3, y + s - 4, c.darkened(0.35))
	_line(img, x + s - 3, y + 2, x + 2, y + s - 4, c.darkened(0.35))


static func _draw_empty_slot(img: Image, ox: int, oy: int) -> void:
	# 正式图集的空槽：四角短标记，既表明空位，也满足帧表非空校验。
	var c := Color(0.45, 0.42, 0.34, 0.35)
	for p in [Vector2i(6, 6), Vector2i(22, 6), Vector2i(6, 22), Vector2i(22, 22)]:
		_rect(img, ox + p.x, oy + p.y, 3, 3, c)


static func _draw_parcel(img: Image, ox: int, oy: int, c: Color) -> void:
	_rect(img, ox + 7, oy + 9, 18, 15, c.darkened(0.12))
	_rect(img, ox + 8, oy + 10, 16, 13, c)
	_rect(img, ox + 15, oy + 10, 2, 13, c.darkened(0.28))
	_line(img, ox + 12, oy + 6, ox + 16, oy + 10, Color("#8a6a48"))
	_line(img, ox + 20, oy + 6, ox + 16, oy + 10, Color("#8a6a48"))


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

# ---------------------------------------------------------------- 水产图标
static func _icon_fish(img: Image, ox: int, oy: int, body: Color, big: bool) -> void:
	var cx := ox + 15
	var cy := oy + 18
	var rx := 10 if big else 8
	var ry := 6 if big else 5
	_ellipse(img, cx + rx + 1, cy, 3, 4, body.darkened(0.25))
	_ellipse(img, cx, cy + 1, rx, ry, body.darkened(0.3))
	_ellipse(img, cx, cy, rx - 1, ry - 1, body)
	for k in range(4):
		_px(img, cx + rx - 1 + k, cy - 5 + k, body.darkened(0.18))
		_px(img, cx + rx - 1 + k, cy + 5 - k, body.darkened(0.18))
	for k in range(4):
		_px(img, cx - 3 + k, cy - ry, body.darkened(0.12))
	_line(img, cx - rx + 5, cy - 3, cx - rx + 5, cy + 3, body.darkened(0.35))
	_px(img, cx - rx + 3, cy - 1, Color("#f6f2e6"))
	_px(img, cx - rx + 3, cy, Color("#2a2622"))
	for k in range(3):
		_line(img, cx - 1 + k * 3, cy - 2, cx - 1 + k * 3, cy + 2, body.darkened(0.22))


static func _icon_fry(img: Image, ox: int, oy: int, body: Color) -> void:
	_rect(img, ox + 3, oy + 22, 26, 1, Color("#8fb4c8"))
	_ellipse(img, ox + 14, oy + 17, 7, 3, body.darkened(0.25))
	_ellipse(img, ox + 14, oy + 16, 6, 2, body)
	_ellipse(img, ox + 20, oy + 16, 2, 2, body.darkened(0.2))
	_px(img, ox + 10, oy + 15, Color("#2a2622"))
	for k in range(3):
		_px(img, ox + 15 + k * 3, oy + 18, body.darkened(0.15))


static func _icon_fillet(img: Image, ox: int, oy: int) -> void:
	_ellipse(img, ox + 16, oy + 20, 10, 3, Color(0, 0, 0, 0.12))
	for k in range(2):
		var cx := ox + 12 + k * 8
		var cy := oy + 15 + k * 3
		_ellipse(img, cx, cy, 7, 5, Color("#d8b8a8"))
		_ellipse(img, cx, cy - 1, 6, 4, Color("#f2e2d8"))
		for t in range(3):
			_line(img, cx - 3 + t * 3, cy - 2, cx - 3 + t * 3, cy + 2, Color("#e2c4b8"))
		_px(img, cx - 4, cy - 2, Color("#fbf6ef"))


static func _icon_grilled_fish(img: Image, ox: int, oy: int) -> void:
	_ellipse(img, ox + 16, oy + 21, 12, 6, Color("#d8d2c6"))
	_ellipse(img, ox + 16, oy + 20, 10, 5, Color("#efe9dd"))
	_ellipse(img, ox + 15, oy + 15, 9, 4, Color("#b4703a"))
	_ellipse(img, ox + 15, oy + 14, 8, 3, Color("#d98a46"))
	for k in range(3):
		_line(img, ox + 11 + k * 3, oy + 12, ox + 13 + k * 3, oy + 17, Color("#8a4a22"))
	_disc(img, ox + 20, oy + 11, 3, Color("#6f9a46"))
	_px(img, ox + 22, oy + 9, Color("#8fbf5a"))


static func _icon_fish_soup(img: Image, ox: int, oy: int) -> void:
	_ellipse(img, ox + 16, oy + 22, 11, 5, Color("#c8c0b2"))
	_rect(img, ox + 6, oy + 14, 20, 8, Color("#efe6d4"))
	_ellipse(img, ox + 16, oy + 14, 10, 4, Color("#f8f2e2"))
	_ellipse(img, ox + 16, oy + 14, 8, 3, Color("#fdfaf0"))
	_ellipse(img, ox + 14, oy + 14, 4, 2, Color("#e8d6c0"))
	_ellipse(img, ox + 20, oy + 15, 3, 1, Color("#cfd8a8"))
	for k in range(2):
		_line(img, ox + 12 + k * 7, oy + 9, ox + 11 + k * 7, oy + 5, Color(0.9, 0.9, 0.9, 0.6))

