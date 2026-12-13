extends RefCounted
## Deterministic water-infrastructure concept sprites.
## Generates five isolated previews; never edits production sprites or facility definitions.

const ProfileModel = preload("res://tools/art_generation/core/artgen_profile.gd")
const GENERATOR_ID := "water_facility"
const GENERATOR_VERSION := "1.0.0"
const FACILITIES := ["water_pump", "water_tank", "water_sprinkler", "water_pipe", "water_valve"]
const BASE_TILE := 32
const FACILITY_META := {
	"water_pump": {"footprint": Vector2i(1, 1), "rotation_policy": "free", "visual_direction": "east-facing reference; runtime rotation controls direction"},
	"water_tank": {"footprint": Vector2i(2, 2), "rotation_policy": "free", "visual_direction": "symmetric top-down tank"},
	"water_sprinkler": {"footprint": Vector2i(1, 1), "rotation_policy": "free", "visual_direction": "south-facing reference; runtime rotation controls spray"},
	"water_pipe": {"footprint": Vector2i(1, 1), "rotation_policy": "free", "visual_direction": "four-way cross concept; not adjacency-aware"},
	"water_valve": {"footprint": Vector2i(1, 1), "rotation_policy": "none", "visual_direction": "fixed top-down valve handle"}
}

static func generate(profile: Dictionary, recipe: Dictionary) -> Dictionary:
	var loaded: Dictionary = ProfileModel.create(profile)
	if not loaded.get("ok", false):
		return {"ok": false, "errors": loaded.get("errors", [])}
	var model = loaded["profile"]
	var output_root := String(recipe.get("output_root", ""))
	if not output_root.begins_with("res://artgen_preview/"):
		return {"ok": false, "errors": ["Water facility previews must remain under res://artgen_preview/."]}
	var parameters: Dictionary = recipe.get("parameters", {})
	if int(parameters.get("base_tile_px", BASE_TILE)) != BASE_TILE:
		return {"ok": false, "errors": ["water_facility v1.0.0 requires a 32 px base tile."]}
	var outputs_declared: Array = recipe.get("outputs", [])
	if outputs_declared.size() != FACILITIES.size():
		return {"ok": false, "errors": ["water_facility v1.0.0 requires exactly five declared PNG outputs."]}
	for index in FACILITIES.size():
		var expected_filename := String(FACILITIES[index]) + "_preview.png"
		if String(outputs_declared[index]) != expected_filename:
			return {"ok": false, "errors": ["Unexpected output filename for %s; expected %s." % [FACILITIES[index], expected_filename]]}
	var absolute_dir := ProjectSettings.globalize_path(output_root)
	var mkdir_error := DirAccess.make_dir_recursive_absolute(absolute_dir)
	if mkdir_error != OK and mkdir_error != ERR_ALREADY_EXISTS:
		return {"ok": false, "errors": ["Could not create preview directory: %s" % error_string(mkdir_error)]}

	var palette: Dictionary = model.get_palette("spring")
	var wood: Color = model.get_palette_color("wood", Color("#9A6B42"))
	var stone: Color = model.get_palette_color("stone", Color("#8B8B83"))
	var water: Color = model.get_palette_color("water", Color("#3D7EA6"))
	var leaf: Color = model.get_palette_color("leaf", Color("#4F8F3A"))
	var highlight: Color = model.get_palette_color("highlight", Color("#E8CC72"))
	var shadow: Color = model.get_palette_color("shadow", Color("#3B3329"))
	var style: Dictionary = model.get_style()
	var outline_mode := String(style.get("outline_mode", "soft_dark"))
	var contrast := String(style.get("contrast", "medium"))
	var shading_steps := clampi(int(style.get("shading_steps", 3)), 2, 4)
	var contrast_shift := 0.035 if contrast == "low" else (0.12 if contrast == "high" else 0.07)
	wood = wood.darkened(contrast_shift * 0.3)
	stone = stone.darkened(contrast_shift * 0.2)
	water = water.lightened(contrast_shift * 0.15)
	highlight = highlight.lightened(0.025 * float(shading_steps - 2))
	if outline_mode == "none":
		shadow = shadow.lerp(wood, 0.55)
	elif outline_mode == "selective":
		shadow = shadow.lerp(wood, 0.22)

	var output_records: Array[Dictionary] = []
	for index in FACILITIES.size():
		var facility_id: String = FACILITIES[index]
		var filename := String(outputs_declared[index])
		var metadata: Dictionary = FACILITY_META[facility_id]
		var footprint: Vector2i = metadata["footprint"]
		var dimensions := footprint * BASE_TILE
		var image := Image.create(dimensions.x, dimensions.y, false, Image.FORMAT_RGBA8)
		image.fill(Color(0, 0, 0, 0))
		match facility_id:
			"water_pump":
				_draw_pump(image, wood, stone, water, highlight, shadow)
			"water_tank":
				_draw_tank(image, wood, stone, water, highlight, shadow)
			"water_sprinkler":
				_draw_sprinkler(image, wood, stone, water, highlight, shadow)
			"water_pipe":
				_draw_pipe(image, stone, water, highlight, shadow)
			"water_valve":
				_draw_valve(image, wood, stone, water, highlight, shadow)
		var absolute_path := absolute_dir.path_join(filename)
		var save_error := image.save_png(absolute_path)
		if save_error != OK:
			return {"ok": false, "errors": ["Failed to save %s: %s" % [filename, error_string(save_error)]]}
		output_records.append({
			"filename": filename,
			"path": output_root.path_join(filename),
			"width": dimensions.x,
			"height": dimensions.y,
			"md5": FileAccess.get_md5(absolute_path),
			"facility_id": facility_id,
			"definition_id": facility_id,
			"footprint": {"width": footprint.x, "height": footprint.y},
			"rotation_policy": metadata["rotation_policy"],
			"visual_direction": metadata["visual_direction"],
			"transparent_pixels": _count_transparent(image)
		})

	var manifest := {
		"manifest_schema_version": 1,
		"generator_id": GENERATOR_ID,
		"generator_version": GENERATOR_VERSION,
		"recipe_id": recipe.get("recipe_id", ""),
		"recipe_version": recipe.get("recipe_version", 0),
		"profile_id": model.get_profile_id(),
		"profile_version": model.get_profile_version(),
		"profile_schema_version": model.get_schema_version(),
		"seed": int(recipe.get("seed", 0)),
		"base_tile_px": BASE_TILE,
		"facility_contract_version": 1,
		"style": style,
		"parameters": parameters,
		"facility_ids": FACILITIES,
		"facility_metadata": FACILITY_META,
		"outputs": output_records,
		"notice": "Concept previews only. Runtime port anchors, collision, rotation and production sprite integration are not validated by these images."
	}
	var manifest_path := absolute_dir.path_join("artgen_manifest.json")
	var manifest_file := FileAccess.open(manifest_path, FileAccess.WRITE)
	if manifest_file == null:
		return {"ok": false, "errors": ["Could not write water facility manifest."]}
	manifest_file.store_string(JSON.stringify(manifest, "  ") + "\n")
	manifest_file.close()
	return {"ok": true, "outputs": output_records, "manifest_path": output_root.path_join("artgen_manifest.json")}


static func _draw_pump(image: Image, wood: Color, stone: Color, water: Color, highlight: Color, shadow: Color) -> void:
	_fill(image, Rect2i(7, 17, 19, 12), shadow)
	_fill(image, Rect2i(8, 15, 17, 12), stone)
	_fill(image, Rect2i(11, 17, 11, 8), wood)
	_fill(image, Rect2i(13, 8, 7, 10), stone.darkened(0.12))
	_fill(image, Rect2i(14, 6, 5, 4), highlight)
	_fill(image, Rect2i(17, 10, 12, 4), wood)
	_fill(image, Rect2i(25, 9, 4, 6), shadow)
	_fill(image, Rect2i(5, 26, 22, 3), shadow)
	_fill(image, Rect2i(21, 19, 8, 3), water)
	_fill(image, Rect2i(27, 18, 3, 5), water.lightened(0.18))
	_line(image, Vector2i(9, 16), Vector2i(23, 16), highlight)


static func _draw_tank(image: Image, wood: Color, stone: Color, water: Color, highlight: Color, shadow: Color) -> void:
	_fill(image, Rect2i(5, 7, 54, 52), shadow)
	_fill(image, Rect2i(7, 5, 50, 52), stone)
	_fill(image, Rect2i(11, 9, 42, 43), wood)
	_fill(image, Rect2i(15, 13, 34, 34), water.darkened(0.08))
	_fill(image, Rect2i(17, 15, 30, 8), water.lightened(0.16))
	_fill(image, Rect2i(17, 26, 30, 21), water.darkened(0.12))
	_line(image, Vector2i(12, 11), Vector2i(51, 11), highlight)
	_line(image, Vector2i(12, 50), Vector2i(51, 50), shadow)
	_fill(image, Rect2i(28, 26, 8, 8), stone)
	_fill(image, Rect2i(30, 28, 4, 4), highlight)
	_fill(image, Rect2i(0, 27, 7, 10), stone)
	_fill(image, Rect2i(57, 27, 7, 10), stone)
	_fill(image, Rect2i(27, 0, 10, 7), stone)
	_fill(image, Rect2i(27, 57, 10, 7), stone)
	_line(image, Vector2i(8, 6), Vector2i(56, 6), highlight)


static func _draw_sprinkler(image: Image, wood: Color, stone: Color, water: Color, highlight: Color, shadow: Color) -> void:
	_fill(image, Rect2i(10, 9, 12, 16), shadow)
	_fill(image, Rect2i(11, 8, 10, 15), stone)
	_fill(image, Rect2i(13, 10, 6, 10), wood)
	_fill(image, Rect2i(14, 4, 4, 7), highlight)
	_fill(image, Rect2i(12, 22, 8, 5), shadow)
	_fill(image, Rect2i(13, 24, 6, 4), water)
	_line(image, Vector2i(8, 3), Vector2i(8, 8), water)
	_line(image, Vector2i(23, 3), Vector2i(23, 8), water)
	_line(image, Vector2i(5, 1), Vector2i(5, 5), water.lightened(0.18))
	_line(image, Vector2i(26, 1), Vector2i(26, 5), water.lightened(0.18))
	_fill(image, Rect2i(13, 28, 6, 3), shadow)


static func _draw_pipe(image: Image, stone: Color, water: Color, highlight: Color, shadow: Color) -> void:
	_fill(image, Rect2i(12, 0, 8, 32), shadow)
	_fill(image, Rect2i(0, 12, 32, 8), shadow)
	_fill(image, Rect2i(14, 0, 4, 32), stone)
	_fill(image, Rect2i(0, 14, 32, 4), stone)
	_fill(image, Rect2i(13, 13, 6, 6), water)
	_fill(image, Rect2i(14, 1, 2, 10), highlight)
	_fill(image, Rect2i(1, 14, 10, 2), highlight)
	_fill(image, Rect2i(13, 0, 6, 3), stone.lightened(0.12))
	_fill(image, Rect2i(13, 29, 6, 3), stone.darkened(0.16))
	_fill(image, Rect2i(0, 13, 3, 6), stone.lightened(0.12))
	_fill(image, Rect2i(29, 13, 3, 6), stone.darkened(0.16))


static func _draw_valve(image: Image, wood: Color, stone: Color, water: Color, highlight: Color, shadow: Color) -> void:
	_draw_pipe(image, stone, water, highlight, shadow)
	_fill(image, Rect2i(12, 12, 8, 8), shadow)
	_fill(image, Rect2i(13, 13, 6, 6), wood)
	_fill(image, Rect2i(14, 4, 4, 10), shadow)
	_fill(image, Rect2i(10, 4, 12, 4), shadow)
	_fill(image, Rect2i(11, 5, 10, 2), highlight)
	_fill(image, Rect2i(14, 14, 4, 4), stone.lightened(0.22))


static func _fill(image: Image, rect: Rect2i, color: Color) -> void:
	image.fill_rect(rect, color)


static func _line(image: Image, start: Vector2i, finish: Vector2i, color: Color) -> void:
	var x := start.x
	var y := start.y
	var dx := absi(finish.x - start.x)
	var sx := 1 if start.x < finish.x else -1
	var dy := -absi(finish.y - start.y)
	var sy := 1 if start.y < finish.y else -1
	var error := dx + dy
	while true:
		if x >= 0 and y >= 0 and x < image.get_width() and y < image.get_height():
			image.set_pixel(x, y, color)
		if x == finish.x and y == finish.y:
			break
		var twice := 2 * error
		if twice >= dy:
			error += dy
			x += sx
		if twice <= dx:
			error += dx
			y += sy


static func _count_transparent(image: Image) -> int:
	var count := 0
	for y in image.get_height():
		for x in image.get_width():
			if image.get_pixel(x, y).a < 0.01:
				count += 1
	return count
