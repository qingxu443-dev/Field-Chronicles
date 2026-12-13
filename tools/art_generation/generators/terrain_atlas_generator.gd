extends RefCounted
## terrain_atlas 1.0.0 —— 确定性季节地形预览图集生成器。
## 输出是 ARTGEN 预览资产，不写入 res://art/，不替换玩家运行时贴图。

const GENERATOR_ID := "terrain_atlas"
const GENERATOR_VERSION := "1.0.0"


static func version() -> String:
	return GENERATOR_VERSION


## 返回 {"ok": bool, "images": {filename: Image}, "errors": []}
static func generate(recipe: Dictionary, profile_data: Dictionary) -> Dictionary:
	var profile_script = preload("res://tools/art_generation/core/visual_profile.gd")
	var profile = profile_script.new(profile_data)
	var params: Dictionary = recipe.get("parameters", {}) as Dictionary
	var cols := maxi(1, int(params.get("atlas_columns", 8)))
	var rows := maxi(1, int(params.get("atlas_rows", 4)))
	var outputs: Array = recipe.get("outputs", []) as Array
	var seasons := ["spring", "summer", "autumn", "winter"]
	var errors: Array = []
	if outputs.size() != seasons.size():
		errors.append("terrain_atlas expects exactly 4 seasonal outputs, got %d." % outputs.size())
	if int(params.get("season_count", seasons.size())) != seasons.size():
		errors.append("terrain_atlas season_count must be 4.")
	if not errors.is_empty():
		return {"ok": false, "images": {}, "errors": errors}
	var images: Dictionary = {}
	var tile := profile.tile_px()
	var w := cols * tile
	var h := rows * tile
	for i in range(seasons.size()):
		var season := String(seasons[i])
		var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
		img.fill(Color.html("#00000000"))
		var rng := RandomNumberGenerator.new()
		rng.seed = int(recipe.get("seed", 0)) + i * 7919
		for row in range(rows):
			for col in range(cols):
				_paint_tile(img, Rect2i(col * tile, row * tile, tile, tile), profile, season, row, col, rng)
		images[String(outputs[i])] = img
	return {"ok": true, "images": images, "errors": [], "width": w, "height": h}


static func _paint_tile(img: Image, rect: Rect2i, profile, season: String,
		row: int, col: int, rng: RandomNumberGenerator) -> void:
	var kind := _kind_for(col, row)
	var base: Color = profile.color_value(_base_key(kind), season)
	img.fill_rect(rect, base)
	# 顶部高光与底部阴影，形成 3 阶明暗；不使用任意贴图路径。
	var top := rect.grow_individual(0, 0, 0, -rect.size.y + maxi(1, rect.size.y / 6))
	img.fill_rect(top, base.lightened(0.12))
	var bottom := Rect2i(rect.position.x, rect.position.y + rect.size.y - maxi(1, rect.size.y / 7),
		rect.size.x, maxi(1, rect.size.y / 7))
	img.fill_rect(bottom, base.darkened(0.16))
	# 像素簇纹理：按 profile 的 cluster scale 画确定性小方块。
	var step: int = profile.pixel_cluster_scale()
	var density: float = profile.texture_density()
	var cluster := maxi(1, step)
	var count := int(round(float(rect.size.x * rect.size.y) * density / float(cluster * cluster * 18)))
	for i in range(count):
		var x := rect.position.x + (rng.randi() % maxi(1, rect.size.x / cluster)) * cluster
		var y := rect.position.y + (rng.randi() % maxi(1, rect.size.y / cluster)) * cluster
		var shade: Color = base.lightened(0.08) if (i % 2 == 0) else base.darkened(0.10)
		img.fill_rect(Rect2i(x, y, cluster, cluster), shade)
	if kind == "water":
		var ripples := maxi(1, rect.size.y / 8)
		for r in range(ripples):
			var y2 := rect.position.y + 2 + r * 8
			var x2 := rect.position.x + (2 + (row + r) * 3) % maxi(1, rect.size.x - 6)
			img.fill_rect(Rect2i(x2, y2, maxi(2, rect.size.x / 5), 1),
				profile.color_value("highlight", season).darkened(0.05))
	if profile.outline_mode() != "none" and (col == 0 or row == 0 or col == 7 or row == 3):
		_outline(img, rect, profile.color_value("shadow", season).darkened(0.25))


static func _kind_for(col: int, row: int) -> String:
	if row == 0:
		return "stone" if col % 4 == 3 else "grass"
	if row == 1:
		return "soil"
	if row == 2:
		return "water" if col >= 4 else "grass"
	return "wood" if col % 3 == 0 else "stone"


static func _base_key(kind: String) -> String:
	match kind:
		"water":
			return "water"
		"soil":
			return "soil"
		"stone":
			return "stone"
		"wood":
			return "wood"
		_:
			return "grass"


static func _outline(img: Image, rect: Rect2i, color: Color) -> void:
	img.fill_rect(Rect2i(rect.position.x, rect.position.y, rect.size.x, 1), color)
	img.fill_rect(Rect2i(rect.position.x, rect.end.y - 1, rect.size.x, 1), color)
	img.fill_rect(Rect2i(rect.position.x, rect.position.y, 1, rect.size.y), color)
	img.fill_rect(Rect2i(rect.end.x - 1, rect.position.y, 1, rect.size.y), color)
