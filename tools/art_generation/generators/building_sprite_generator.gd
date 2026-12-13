extends RefCounted
## Deterministic, transparent single-sprite generator for ARTGEN building previews.
## Outputs are concept previews, not production atlas entries.

const ProfileModel = preload("res://tools/art_generation/core/artgen_profile.gd")
const GENERATOR_ID := "building_sprite"
const GENERATOR_VERSION := "1.0.0"
const SUPPORTED_TYPES := ["greenhouse", "cellar_hatch", "porch"]

static func generate(profile: Dictionary, recipe: Dictionary) -> Dictionary:
	var profile_result: Dictionary = ProfileModel.create(profile)
	if not profile_result.get("ok", false):
		return {"ok": false, "errors": profile_result.get("errors", [])}
	var profile_model = profile_result["profile"]
	var parameters: Dictionary = recipe.get("parameters", {})
	var asset_type := String(parameters.get("asset_type", ""))
	var width := int(parameters.get("width", 128))
	var height := int(parameters.get("height", 96))
	if not SUPPORTED_TYPES.has(asset_type):
		return {"ok": false, "errors": ["Unsupported building asset_type: %s" % asset_type]}
	if width < 64 or width > 256 or height < 64 or height > 256:
		return {"ok": false, "errors": ["Building preview dimensions must be 64..256 pixels."]}
	var output_root := String(recipe.get("output_root", ""))
	if not output_root.begins_with("res://artgen_preview/"):
		return {"ok": false, "errors": ["Generator output must remain under res://artgen_preview/."]}
	var output_dir := ProjectSettings.globalize_path(output_root)
	var mkdir_error := DirAccess.make_dir_recursive_absolute(output_dir)
	if mkdir_error != OK and mkdir_error != ERR_ALREADY_EXISTS:
		return {"ok": false, "errors": ["Could not create preview directory: %s" % error_string(mkdir_error)]}

	var wood: Color = profile_model.get_palette_color("wood", Color("#9A6B42"))
	var stone: Color = profile_model.get_palette_color("stone", Color("#8B8B83"))
	var leaf: Color = profile_model.get_palette_color("leaf", Color("#4F8F3A"))
	var glass := Color("#A9D8D0")
	var highlight: Color = profile_model.get_palette_color("highlight", Color("#E8CC72"))
	var shadow: Color = profile_model.get_palette_color("shadow", Color("#3B3329"))
	var style: Dictionary = profile_model.get_style()
	var outline_mode := String(style["outline_mode"])
	var contrast := String(style["contrast"])
	var shading_steps := clampi(int(style["shading_steps"]), 2, 4)
	if outline_mode == "none":
		shadow = shadow.lerp(wood, 0.58)
	elif outline_mode == "selective":
		shadow = shadow.lerp(wood, 0.24)
	var contrast_shift := 0.035 if contrast == "low" else (0.12 if contrast == "high" else 0.07)
	wood = wood.darkened(contrast_shift * 0.35)
	stone = stone.darkened(contrast_shift * 0.2)
	glass = glass.lightened(contrast_shift * 0.25)
	highlight = highlight.lightened(0.04 * float(shading_steps - 2))
	var image := Image.create(width, height, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	match asset_type:
		"greenhouse":
			_draw_greenhouse(image, wood, glass, leaf, highlight, shadow)
		"cellar_hatch":
			_draw_hatch(image, wood, stone, highlight, shadow)
		"porch":
			_draw_porch(image, wood, stone, highlight, shadow)

	var filename := String((recipe.get("outputs", ["building_preview.png"]) as Array)[0])
	var absolute_path := output_dir.path_join(filename)
	var save_error := image.save_png(absolute_path)
	if save_error != OK:
		return {"ok": false, "errors": ["Failed to save %s: %s" % [filename, error_string(save_error)]]}
	var output := {
		"filename": filename, "path": output_root.path_join(filename),
		"width": width, "height": height, "md5": FileAccess.get_md5(absolute_path),
		"asset_type": asset_type, "transparent_pixels": _count_transparent(image)
	}
	var manifest := {
		"manifest_schema_version": 1, "generator_id": GENERATOR_ID,
		"generator_version": GENERATOR_VERSION, "recipe_id": recipe.get("recipe_id", ""),
		"recipe_version": recipe.get("recipe_version", 0), "profile_id": profile_model.get_profile_id(),
		"profile_version": profile_model.get_profile_version(),
		"profile_schema_version": profile_model.get_schema_version(), "seed": int(recipe.get("seed", 0)),
		"style": style,
		"parameters": parameters, "outputs": [output],
		"notice": "Concept preview only; not approved for production integration."
	}
	var manifest_path := output_dir.path_join("artgen_manifest.json")
	var manifest_file := FileAccess.open(manifest_path, FileAccess.WRITE)
	if manifest_file == null:
		return {"ok": false, "errors": ["Could not write artgen_manifest.json."]}
	manifest_file.store_string(JSON.stringify(manifest, "  ") + "\n")
	manifest_file.close()
	return {"ok": true, "outputs": [output], "manifest_path": output_root.path_join("artgen_manifest.json")}


static func _draw_greenhouse(image: Image, wood: Color, glass: Color, leaf: Color, highlight: Color, shadow: Color) -> void:
	_fill(image, Rect2i(17, 47, 94, 34), shadow)
	_fill(image, Rect2i(21, 43, 86, 34), wood)
	_fill(image, Rect2i(25, 25, 78, 49), glass)
	_fill_triangle(image, Vector2i(17, 47), Vector2i(64, 10), Vector2i(111, 47), glass.darkened(0.04))
	_line(image, Vector2i(17, 47), Vector2i(64, 10), shadow)
	_line(image, Vector2i(64, 10), Vector2i(111, 47), shadow)
	_line(image, Vector2i(21, 44), Vector2i(64, 15), wood.lightened(0.22))
	_line(image, Vector2i(64, 15), Vector2i(107, 44), wood.lightened(0.22))
	_line(image, Vector2i(25, 25), Vector2i(25, 75), wood)
	_line(image, Vector2i(64, 14), Vector2i(64, 77), wood)
	_line(image, Vector2i(103, 25), Vector2i(103, 75), wood)
	_line(image, Vector2i(25, 49), Vector2i(103, 49), wood)
	_line(image, Vector2i(25, 75), Vector2i(103, 75), wood)
	_fill(image, Rect2i(34, 59, 10, 12), leaf.darkened(0.1))
	_fill(image, Rect2i(82, 58, 11, 13), leaf)
	_fill(image, Rect2i(48, 68, 8, 5), highlight)
	_fill(image, Rect2i(72, 68, 8, 5), highlight)


static func _draw_hatch(image: Image, wood: Color, stone: Color, highlight: Color, shadow: Color) -> void:
	_fill(image, Rect2i(25, 20, 78, 58), shadow)
	_fill(image, Rect2i(29, 17, 70, 56), stone.darkened(0.12))
	_fill(image, Rect2i(33, 21, 62, 48), wood)
	for y in range(25, 66, 10):
		_line(image, Vector2i(34, y), Vector2i(94, y), shadow)
	_line(image, Vector2i(64, 22), Vector2i(64, 68), wood.lightened(0.18))
	_fill(image, Rect2i(58, 42, 12, 8), highlight)
	_fill(image, Rect2i(61, 44, 6, 4), shadow)
	_line(image, Vector2i(29, 17), Vector2i(99, 17), highlight)


static func _draw_porch(image: Image, wood: Color, stone: Color, highlight: Color, shadow: Color) -> void:
	_fill(image, Rect2i(14, 54, 100, 27), shadow)
	_fill(image, Rect2i(17, 49, 94, 27), wood)
	_fill(image, Rect2i(10, 43, 108, 8), stone)
	_fill_triangle(image, Vector2i(10, 43), Vector2i(64, 20), Vector2i(118, 43), wood.darkened(0.18))
	_line(image, Vector2i(10, 43), Vector2i(64, 20), highlight)
	_line(image, Vector2i(64, 20), Vector2i(118, 43), highlight)
	_line(image, Vector2i(17, 43), Vector2i(17, 75), shadow)
	_line(image, Vector2i(111, 43), Vector2i(111, 75), shadow)
	for x in [24, 101]:
		_fill(image, Rect2i(x, 29, 5, 34), wood.lightened(0.12))
		_fill(image, Rect2i(x - 2, 27, 9, 4), highlight)
	for x in range(24, 108, 14):
		_line(image, Vector2i(x, 53), Vector2i(x, 74), shadow)
	_fill(image, Rect2i(52, 54, 24, 22), wood.darkened(0.12))



static func _fill_triangle(image: Image, a: Vector2i, b: Vector2i, c: Vector2i, color: Color) -> void:
	var min_x := maxi(0, mini(a.x, mini(b.x, c.x)))
	var max_x := mini(image.get_width() - 1, maxi(a.x, maxi(b.x, c.x)))
	var min_y := maxi(0, mini(a.y, mini(b.y, c.y)))
	var max_y := mini(image.get_height() - 1, maxi(a.y, maxi(b.y, c.y)))
	var area := float((b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y))
	if is_zero_approx(area):
		return
	for y in range(min_y, max_y + 1):
		for x in range(min_x, max_x + 1):
			var point := Vector2i(x, y)
			var w0 := float((b.x - point.x) * (c.y - point.y) - (c.x - point.x) * (b.y - point.y)) / area
			var w1 := float((c.x - point.x) * (a.y - point.y) - (a.x - point.x) * (c.y - point.y)) / area
			var w2 := 1.0 - w0 - w1
			if w0 >= 0.0 and w1 >= 0.0 and w2 >= 0.0:
				image.set_pixel(x, y, color)


static func _fill(image: Image, rect: Rect2i, color: Color) -> void:
	image.fill_rect(rect, color)


static func _line(image: Image, start: Vector2i, finish: Vector2i, color: Color) -> void:
	var x0 := start.x
	var y0 := start.y
	var x1 := finish.x
	var y1 := finish.y
	var dx := absi(x1 - x0)
	var sx := 1 if x0 < x1 else -1
	var dy := -absi(y1 - y0)
	var sy := 1 if y0 < y1 else -1
	var error := dx + dy
	while true:
		if x0 >= 0 and y0 >= 0 and x0 < image.get_width() and y0 < image.get_height():
			image.set_pixel(x0, y0, color)
		if x0 == x1 and y0 == y1:
			break
		var twice := 2 * error
		if twice >= dy:
			error += dy
			x0 += sx
		if twice <= dx:
			error += dx
			y0 += sy


static func _count_transparent(image: Image) -> int:
	var count := 0
	for y in image.get_height():
		for x in image.get_width():
			if image.get_pixel(x, y).a < 0.01:
				count += 1
	return count
