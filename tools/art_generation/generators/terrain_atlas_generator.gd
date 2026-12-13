extends RefCounted
## Deterministic terrain atlas generator used by ARTGEN's allowlisted runner.
## Writes only beneath the recipe's validated artgen_preview output root.

const TILE_PX := 32
const GENERATOR_ID := "terrain_atlas"
const GENERATOR_VERSION := "1.0.0"

static func generate(profile: Dictionary, recipe: Dictionary) -> Dictionary:
	var parameters: Dictionary = recipe.get("parameters", {})
	var columns := int(parameters.get("atlas_columns", 8))
	var rows := int(parameters.get("atlas_rows", 4))
	var season_count := int(parameters.get("season_count", 4))
	if columns != 8 or rows != 4 or season_count != 4:
		return {"ok": false, "errors": ["terrain_atlas v1.0.0 requires an 8×4 atlas and four seasons."]}

	var output_root := String(recipe.get("output_root", ""))
	if not output_root.begins_with("res://artgen_preview/"):
		return {"ok": false, "errors": ["Generator output must remain under res://artgen_preview/."]}

	var output_dir := ProjectSettings.globalize_path(output_root)
	var mkdir_error := DirAccess.make_dir_recursive_absolute(output_dir)
	if mkdir_error != OK and mkdir_error != ERR_ALREADY_EXISTS:
		return {"ok": false, "errors": ["Could not create preview directory: %s" % error_string(mkdir_error)]}

	var palette: Dictionary = profile.get("palette", {})
	var seasonal: Dictionary = profile.get("seasonal_palette_overrides", {})
	var seed_value := int(recipe.get("seed", 0))
	var texture_density := float(profile.get("texture_density", 0.35))
	var cluster_scale := int(profile.get("pixel_cluster_scale", 2))
	var outputs: Array[Dictionary] = []
	var names: Array = recipe.get("outputs", [])
	var seasons := ["spring", "summer", "autumn", "winter"]
	if names.size() != seasons.size():
		return {"ok": false, "errors": ["Recipe must declare exactly four seasonal output filenames."]}

	for index in seasons.size():
		var season: String = String(seasons[index])
		var colors := palette.duplicate(true)
		var overrides: Dictionary = seasonal.get(season, {})
		for key in overrides:
			colors[key] = overrides[key]
		var image := _build_atlas(colors, seed_value + index * 100003, texture_density, cluster_scale)
		var filename := String(names[index])
		var absolute_path := output_dir.path_join(filename)
		var save_error := image.save_png(absolute_path)
		if save_error != OK:
			return {"ok": false, "errors": ["Failed to save %s: %s" % [filename, error_string(save_error)]]}
		outputs.append({
			"filename": filename,
			"path": output_root.path_join(filename),
			"width": image.get_width(),
			"height": image.get_height(),
			"md5": FileAccess.get_md5(absolute_path)
		})

	var manifest := {
		"manifest_schema_version": 1,
		"generator_id": GENERATOR_ID,
		"generator_version": GENERATOR_VERSION,
		"recipe_id": recipe.get("recipe_id", ""),
		"recipe_version": recipe.get("recipe_version", 0),
		"profile_id": profile.get("profile_id", ""),
		"profile_version": profile.get("profile_version", 0),
		"seed": seed_value,
		"tile_px": TILE_PX,
		"atlas_columns": columns,
		"atlas_rows": rows,
		"texture_density": texture_density,
		"pixel_cluster_scale": cluster_scale,
		"tile_layout": [
			["grass", "grass", "grass", "soil", "path", "water", "water", "sand"],
			["tall_grass", "forest", "forest", "stone", "flower", "soil", "bridge", "tilled"],
			["shore_east", "shore_north", "shore_south", "shore_west", "deep_water", "water", "water", "path_edge"],
			["grass_light", "grass", "grass_soft", "forest", "flower_grass", "sparse_grass", "forest", "stone_path"]
		],
		"outputs": outputs
	}
	var manifest_path := output_dir.path_join("artgen_manifest.json")
	var manifest_file := FileAccess.open(manifest_path, FileAccess.WRITE)
	if manifest_file == null:
		return {"ok": false, "errors": ["Could not write artgen_manifest.json."]}
	manifest_file.store_string(JSON.stringify(manifest, "  ") + "\n")
	manifest_file.close()
	return {"ok": true, "outputs": outputs, "manifest_path": output_root.path_join("artgen_manifest.json")}


static func _build_atlas(colors: Dictionary, seed_value: int, texture_density: float, cluster_scale: int) -> Image:
	var image := Image.create(TILE_PX * 8, TILE_PX * 4, false, Image.FORMAT_RGBA8)
	var grass := Color(String(colors.get("grass", "#6D9C48")))
	var soil := Color(String(colors.get("soil", "#7D5C3E")))
	var wood := Color(String(colors.get("wood", "#9A6B42")))
	var stone := Color(String(colors.get("stone", "#8B8B83")))
	var water := Color(String(colors.get("water", "#3D7EA6")))
	var highlight := Color(String(colors.get("highlight", "#E8CC72")))
	var shadow := Color(String(colors.get("shadow", "#3B3329")))
	var leaf := Color(String(colors.get("leaf", "#4F8F3A")))
	var kinds := [
		["grass", "grass", "grass", "soil", "path", "water", "water", "sand"],
		["tall_grass", "forest", "forest", "stone", "flower", "soil", "bridge", "tilled"],
		["shore", "shore", "shore", "shore", "deep_water", "water", "water", "path_edge"],
		["grass_light", "grass", "grass_soft", "forest", "flower_grass", "sparse_grass", "forest", "stone_path"]
	]
	var bases := {
		"grass": grass,
		"tall_grass": grass.darkened(0.035),
		"grass_light": grass.lightened(0.12),
		"grass_soft": grass.lightened(0.045),
		"flower_grass": grass,
		"sparse_grass": grass.lightened(0.07),
		"forest": leaf.darkened(0.2),
		"soil": soil,
		"tilled": soil.darkened(0.06),
		"path": soil.lightened(0.27),
		"path_edge": soil.lightened(0.2),
		"water": water,
		"deep_water": water.darkened(0.2),
		"sand": soil.lightened(0.48),
		"stone": stone,
		"stone_path": stone.darkened(0.04),
		"bridge": wood,
		"flower": grass.lightened(0.025),
		"shore": soil.lightened(0.39)
	}
	for row in 4:
		for column in 8:
			var kind: String = kinds[row][column]
			var base: Color = bases.get(kind, grass)
			var rng := RandomNumberGenerator.new()
			rng.seed = absi(seed_value + row * 97 + column * 7919)
			_paint_tile(image, column * TILE_PX, row * TILE_PX, kind, base, grass, water, highlight, shadow, rng, texture_density, cluster_scale, column)
	return image


static func _paint_tile(image: Image, ox: int, oy: int, kind: String, base: Color, grass: Color, water: Color, highlight: Color, shadow: Color, rng: RandomNumberGenerator, density: float, cluster_scale: int, variant: int) -> void:
	# Keep tile edges free of outlines so neighboring cells can tile without visible seams.
	for y in TILE_PX:
		for x in TILE_PX:
			var variation := rng.randf_range(-0.018, 0.018) * density
			image.set_pixel(ox + x, oy + y, Color(
				clampf(base.r + variation, 0.0, 1.0),
				clampf(base.g + variation, 0.0, 1.0),
				clampf(base.b + variation, 0.0, 1.0),
				1.0
			))

	match kind:
		"grass", "tall_grass", "grass_light", "grass_soft", "flower_grass", "sparse_grass":
			_draw_grass(image, ox, oy, base, highlight, shadow, rng, density, cluster_scale, kind)
			if kind == "flower_grass":
				_draw_flower_cluster(image, ox, oy, rng, highlight, grass.darkened(0.12))
		"forest":
			_draw_forest(image, ox, oy, base, highlight, shadow, rng, density, cluster_scale)
		"water", "deep_water":
			_draw_water(image, ox, oy, base, highlight, shadow, rng, density)
		"soil":
			_draw_soil(image, ox, oy, base, highlight, shadow, rng, density, false)
		"tilled":
			_draw_soil(image, ox, oy, base, highlight, shadow, rng, density, true)
		"path", "path_edge", "sand":
			_draw_path_or_sand(image, ox, oy, base, highlight, shadow, rng, density, kind)
		"stone", "stone_path":
			_draw_stone(image, ox, oy, base, highlight, shadow, rng, kind == "stone_path")
		"bridge":
			_draw_bridge(image, ox, oy, base, highlight, shadow, rng)
		"flower":
			_draw_flower_cluster(image, ox, oy, rng, highlight, grass.darkened(0.12))
		"shore":
			_draw_shore(image, ox, oy, base, water, highlight, shadow, rng, variant)


static func _draw_grass(image: Image, ox: int, oy: int, base: Color, light: Color, dark: Color, rng: RandomNumberGenerator, density: float, scale: int, kind: String) -> void:
	var blade_count := int(round(5.0 + density * 20.0))
	if kind == "sparse_grass":
		blade_count = maxi(2, int(blade_count * 0.35))
	elif kind == "tall_grass":
		blade_count = int(blade_count * 1.35)
	for i in blade_count:
		var x := rng.randi_range(3, 28)
		var y := rng.randi_range(4, 28)
		var shade := light if i % 3 == 0 else dark.lightened(0.12)
		var height := rng.randi_range(2, 4) if kind == "tall_grass" else rng.randi_range(1, 2)
		for step in height:
			var px := clampi(x + (step % 2), 1, 30)
			var py := clampi(y - step, 1, 30)
			image.set_pixel(ox + px, oy + py, shade)
		if scale >= 2 and i % 4 == 0:
			image.set_pixel(ox + clampi(x + 1, 1, 30), oy + y, base.lightened(0.12))


static func _draw_forest(image: Image, ox: int, oy: int, base: Color, light: Color, dark: Color, rng: RandomNumberGenerator, density: float, scale: int) -> void:
	var patches := int(5 + density * 10.0)
	for i in patches:
		var x := rng.randi_range(4, 27)
		var y := rng.randi_range(4, 27)
		var size := maxi(2, scale + rng.randi_range(0, 2))
		_fill_cluster(image, ox, oy, x, y, size, maxi(1, size - 1), light if i % 3 == 0 else dark.darkened(0.08))
		if i % 2 == 0:
			image.set_pixel(ox + x, oy + y, light.lightened(0.08))


static func _draw_water(image: Image, ox: int, oy: int, base: Color, light: Color, dark: Color, rng: RandomNumberGenerator, density: float) -> void:
	for band in 4:
		var y := 4 + band * 7 + rng.randi_range(-1, 1)
		var x := rng.randi_range(1, 17)
		var length := rng.randi_range(5, 12)
		for offset in length:
			var px := x + offset
			if px < 31:
				image.set_pixel(ox + px, oy + y, dark.lightened(0.1))
				if band % 2 == 0 and y + 1 < 31:
					image.set_pixel(ox + px, oy + y + 1, light.darkened(0.18))
		if density > 0.25:
			var shine_x := clampi(x + 2, 1, 29)
			image.set_pixel(ox + shine_x, oy + y - 1, light)


static func _draw_soil(image: Image, ox: int, oy: int, base: Color, light: Color, dark: Color, rng: RandomNumberGenerator, density: float, furrows: bool) -> void:
	if furrows:
		for row in [6, 14, 22, 29]:
			for x in range(3, 30):
				image.set_pixel(ox + x, oy + row, dark.lightened(0.08))
				if row > 6:
					image.set_pixel(ox + x, oy + row - 1, light.darkened(0.15))
	else:
		for i in int(14 + density * 24.0):
			var x := rng.randi_range(2, 29)
			var y := rng.randi_range(2, 29)
			image.set_pixel(ox + x, oy + y, light if i % 3 == 0 else dark.lightened(0.1))
			if i % 4 == 0 and x < 30:
				image.set_pixel(ox + x + 1, oy + y, light.darkened(0.08))


static func _draw_path_or_sand(image: Image, ox: int, oy: int, base: Color, light: Color, dark: Color, rng: RandomNumberGenerator, density: float, kind: String) -> void:
	var count := int(10 + density * 24.0)
	for i in count:
		var x := rng.randi_range(2, 29)
		var y := rng.randi_range(2, 29)
		var pebble := light if i % 4 == 0 else dark.lightened(0.15)
		image.set_pixel(ox + x, oy + y, pebble)
		if kind != "sand" and i % 3 == 0 and x < 29 and y < 29:
			image.set_pixel(ox + x + 1, oy + y, pebble.darkened(0.08))
			image.set_pixel(ox + x, oy + y + 1, pebble.lightened(0.06))


static func _draw_stone(image: Image, ox: int, oy: int, base: Color, light: Color, dark: Color, rng: RandomNumberGenerator, path_variant: bool) -> void:
	var block_rows := [0, 11, 22, 32]
	for row_index in 3:
		var y: int = int(block_rows[row_index])
		var offset := 0 if row_index % 2 == 0 else 7
		for block in 3:
			var x := offset + block * 11
			if x >= 32:
				continue
			var width := mini(10, 32 - x)
			_fill_cluster(image, ox, oy, x, y, width, 9, dark.darkened(0.04))
			_fill_cluster(image, ox, oy, x + 1, y + 1, maxi(1, width - 2), 7, base)
			for px in range(x + 2, mini(x + width - 1, 31), 4):
				image.set_pixel(ox + px, oy + y + 2, light)
	if path_variant:
		for i in 8:
			var x := rng.randi_range(2, 29)
			var y := rng.randi_range(2, 29)
			image.set_pixel(ox + x, oy + y, light)


static func _draw_bridge(image: Image, ox: int, oy: int, base: Color, light: Color, dark: Color, rng: RandomNumberGenerator) -> void:
	for y in range(2, 32, 6):
		for x in range(1, 31):
			image.set_pixel(ox + x, oy + y, dark)
			if y + 1 < 32:
				image.set_pixel(ox + x, oy + y + 1, light.darkened(0.22))
		for x in [5, 15, 25]:
			image.set_pixel(ox + x, oy + y + 2, dark.darkened(0.1))
	for x in range(0, 32, 8):
		image.set_pixel(ox + x, oy + 3, light)


static func _draw_flower_cluster(image: Image, ox: int, oy: int, rng: RandomNumberGenerator, petal: Color, stem: Color) -> void:
	for center in [Vector2i(7, 12), Vector2i(22, 20), Vector2i(17, 7)]:
		var sway := rng.randi_range(-1, 1)
		for step in 4:
			var x := clampi(center.x + sway, 1, 30)
			var y := clampi(center.y + step, 1, 30)
			image.set_pixel(ox + x, oy + y, stem)
		image.set_pixel(ox + center.x, oy + center.y, petal)
		image.set_pixel(ox + center.x - 1, oy + center.y, petal.lightened(0.12))
		image.set_pixel(ox + center.x + 1, oy + center.y, petal.lightened(0.12))
		image.set_pixel(ox + center.x, oy + center.y - 1, petal.lightened(0.12))
		image.set_pixel(ox + center.x, oy + center.y + 1, petal.darkened(0.08))


static func _draw_shore(image: Image, ox: int, oy: int, base: Color, water: Color, light: Color, dark: Color, rng: RandomNumberGenerator, direction: int) -> void:
	for step in 10:
		var wobble := rng.randi_range(-1, 1)
		if direction == 0:
			_fill_cluster(image, ox, oy, 23 + wobble, step * 3, 9, 3, water.darkened(0.08))
		elif direction == 1:
			_fill_cluster(image, ox, oy, step * 3, wobble, 3, 9, water.darkened(0.08))
		elif direction == 2:
			_fill_cluster(image, ox, oy, step * 3, 23 + wobble, 3, 9, water.darkened(0.08))
		else:
			_fill_cluster(image, ox, oy, wobble, step * 3, 9, 3, water.darkened(0.08))
	for i in 12:
		var x := rng.randi_range(2, 29)
		var y := rng.randi_range(2, 29)
		image.set_pixel(ox + x, oy + y, light if i % 3 == 0 else dark.lightened(0.12))


static func _fill_cluster(image: Image, ox: int, oy: int, x: int, y: int, width: int, height: int, color: Color) -> void:
	for py in range(maxi(0, y), mini(TILE_PX, y + height)):
		for px in range(maxi(0, x), mini(TILE_PX, x + width)):
			image.set_pixel(ox + px, oy + py, color)
