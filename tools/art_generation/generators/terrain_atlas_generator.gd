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
		var image := _build_atlas(colors, seed_value + index * 100003, profile)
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
		"style": {
			"outline_mode": profile.get("outline_mode", "soft_dark"),
			"contrast": profile.get("contrast", "medium"),
			"shading_steps": profile.get("shading_steps", 3),
			"texture_density": profile.get("texture_density", 0.35),
			"pixel_cluster_scale": profile.get("pixel_cluster_scale", 2)
		},
		"outputs": outputs
	}
	var manifest_path := output_dir.path_join("artgen_manifest.json")
	var manifest_file := FileAccess.open(manifest_path, FileAccess.WRITE)
	if manifest_file == null:
		return {"ok": false, "errors": ["Could not write artgen_manifest.json."]}
	manifest_file.store_string(JSON.stringify(manifest, "  ") + "\n")
	manifest_file.close()
	return {"ok": true, "outputs": outputs, "manifest_path": output_root.path_join("artgen_manifest.json")}


static func _build_atlas(colors: Dictionary, seed_value: int, profile: Dictionary) -> Image:
	var outline_mode := String(profile.get("outline_mode", "soft_dark"))
	var contrast := String(profile.get("contrast", "medium"))
	var shading_steps := clampi(int(profile.get("shading_steps", 3)), 2, 4)
	var texture_density := clampf(float(profile.get("texture_density", 0.35)), 0.0, 1.0)
	var cluster_scale := clampi(int(profile.get("pixel_cluster_scale", 2)), 1, 4)
	var variation_strength := 0.012 if contrast == "low" else (0.045 if contrast == "high" else 0.025)
	var highlight_strength := 0.10 if shading_steps == 2 else (0.22 if shading_steps == 3 else 0.32)
	var shadow_strength := 0.10 if shading_steps == 2 else (0.20 if shading_steps == 3 else 0.30)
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
		"tall_grass": grass.darkened(0.04),
		"grass_light": grass.lightened(0.13),
		"grass_soft": grass.lightened(0.05),
		"flower_grass": grass,
		"sparse_grass": grass.lightened(0.08),
		"forest": leaf.darkened(0.22),
		"soil": soil,
		"tilled": soil.darkened(0.08),
		"path": soil.lightened(0.28),
		"path_edge": soil.lightened(0.2),
		"water": water,
		"deep_water": water.darkened(0.22),
		"sand": soil.lightened(0.52),
		"stone": stone,
		"stone_path": stone.darkened(0.08),
		"bridge": wood,
		"flower": grass.lightened(0.04),
		"shore": soil.lightened(0.36)
	}
	for row in 4:
		for column in 8:
			var kind: String = kinds[row][column]
			var base: Color = bases.get(kind, grass)
			var rng := RandomNumberGenerator.new()
			rng.seed = absi(seed_value + row * 97 + column * 7919)
			_paint_tile(image, column * TILE_PX, row * TILE_PX, kind, base, highlight, shadow, rng, outline_mode, texture_density, cluster_scale, variation_strength, highlight_strength, shadow_strength)
	return image


static func _paint_tile(image: Image, ox: int, oy: int, kind: String, base: Color, highlight: Color, shadow: Color, rng: RandomNumberGenerator, outline_mode: String, texture_density: float, cluster_scale: int, variation_strength: float, highlight_strength: float, shadow_strength: float) -> void:
	for y in TILE_PX:
		for x in TILE_PX:
			var variation := rng.randf_range(-variation_strength, variation_strength)
			var color := Color(
				clampf(base.r + variation, 0.0, 1.0),
				clampf(base.g + variation, 0.0, 1.0),
				clampf(base.b + variation, 0.0, 1.0),
				1.0
			)
			image.set_pixel(ox + x, oy + y, color)

	if kind in ["grass", "tall_grass", "grass_light", "grass_soft", "flower_grass", "sparse_grass", "forest"]:
		var base_tuft_count := 10 if kind == "tall_grass" else (3 if kind == "sparse_grass" else 6)
		var tuft_count := int(round(float(base_tuft_count) * texture_density / 0.35)) if texture_density > 0.0 else 0
		tuft_count = clampi(tuft_count, 0, 24)
		for i in tuft_count:
			var x := clampi(int(round(float(rng.randi_range(2, 29)) / cluster_scale)) * cluster_scale, 2, 29)
			var y := clampi(int(round(float(rng.randi_range(3, 28)) / cluster_scale)) * cluster_scale, 3, 28)
			image.set_pixel(ox + x, oy + y, base.lightened(highlight_strength) if i % 3 == 0 else base.darkened(shadow_strength))
			if kind == "tall_grass":
				image.set_pixel(ox + x, oy + maxi(1, y - 1), highlight)
		if kind in ["flower_grass", "flower"]:
			for point in [Vector2i(8, 9), Vector2i(23, 20), Vector2i(17, 6)]:
				image.set_pixel(ox + point.x, oy + point.y, highlight)
				image.set_pixel(ox + point.x + 1, oy + point.y, highlight.lightened(0.1))
	elif kind in ["water", "deep_water"]:
		for y in [7, 18, 26]:
			var start := rng.randi_range(2, 12)
			for x in range(start, mini(start + 8, 30)):
				image.set_pixel(ox + x, oy + y, base.lightened(highlight_strength * 0.55))
	elif kind in ["soil", "tilled", "path", "path_edge", "shore", "sand"]:
		for y in range(5, 30, 7):
			for x in range(4, 30, 9):
				image.set_pixel(ox + x + rng.randi_range(-1, 1), oy + y, base.darkened(shadow_strength * 0.65))
	elif kind in ["stone", "stone_path"]:
		for y in [10, 22]:
			for x in range(3, 30, 10):
				image.set_pixel(ox + x, oy + y, base.lightened(highlight_strength))
				image.set_pixel(ox + x + 1, oy + y, base.darkened(shadow_strength))
	elif kind == "bridge":
		for y in range(4, 32, 7):
			for x in range(32):
				image.set_pixel(ox + x, oy + y, shadow)
	elif kind == "flower":
		for point in [Vector2i(8, 9), Vector2i(23, 20), Vector2i(16, 26)]:
			image.set_pixel(ox + point.x, oy + point.y, highlight)

	# Optional tile-edge treatment is controlled by the selected profile.
	if outline_mode == "soft_dark":
		var edge_color := base.darkened(0.16)
		for x in TILE_PX:
			image.set_pixel(ox + x, oy, edge_color)
			image.set_pixel(ox + x, oy + TILE_PX - 1, edge_color)
		for y in TILE_PX:
			image.set_pixel(ox, oy + y, edge_color)
			image.set_pixel(ox + TILE_PX - 1, oy + y, edge_color)
	elif outline_mode == "selective":
		var edge_color := base.darkened(0.08)
		for x in range(4, TILE_PX - 4):
			image.set_pixel(ox + x, oy + TILE_PX - 1, edge_color)
		for y in range(4, TILE_PX - 4):
			image.set_pixel(ox, oy + y, edge_color)
