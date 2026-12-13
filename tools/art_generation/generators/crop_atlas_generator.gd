extends RefCounted
## Deterministic 8x6 crop growth atlas preview. Never writes to production art/.
const ProfileModel = preload("res://tools/art_generation/core/artgen_profile.gd")
const GENERATOR_ID := "crop_atlas"
const GENERATOR_VERSION := "1.0.0"
const TILE := 32
const CROP_IDS := ["wheat", "corn", "potato", "carrot", "tomato", "strawberry", "pumpkin", "lettuce"]

static func generate(profile: Dictionary, recipe: Dictionary) -> Dictionary:
	var loaded := ProfileModel.create(profile)
	if not loaded.get("ok", false):
		return {"ok": false, "errors": loaded.get("errors", [])}
	var model = loaded["profile"]
	var params: Dictionary = recipe.get("parameters", {})
	if int(params.get("atlas_columns", 8)) != 8 or int(params.get("atlas_rows", 6)) != 6:
		return {"ok": false, "errors": ["crop_atlas v1.0.0 requires an 8×6 atlas."]}
	var output_root := String(recipe.get("output_root", ""))
	if not output_root.begins_with("res://artgen_preview/"):
		return {"ok": false, "errors": ["Generator output must remain under res://artgen_preview/."]}
	var dir := ProjectSettings.globalize_path(output_root)
	var err := DirAccess.make_dir_recursive_absolute(dir)
	if err != OK and err != ERR_ALREADY_EXISTS:
		return {"ok": false, "errors": ["Could not create preview directory: %s" % error_string(err)]}
	var image := Image.create(8 * TILE, 6 * TILE, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var palette: Dictionary = model.get_palette("spring")
	var leaf := Color(String(palette.get("leaf", "#4F8F3A")))
	var stem := leaf.darkened(0.24)
	var colors := [
		Color("#D5B84F"), Color("#D0A33C"), Color("#6F9B4C"), Color("#E18A38"),
		Color("#C94E3F"), Color("#D94F67"), Color("#E88B35"), Color("#78A94D")
	]
	var seed_value := int(recipe.get("seed", 0))
	for col in 8:
		for row in 6:
			var rng := RandomNumberGenerator.new()
			rng.seed = absi(seed_value + col * 7919 + row * 104729)
			_paint_crop(image, col, row, CROP_IDS[col], colors[col], leaf, stem, rng)
	var filename := String((recipe.get("outputs", ["crops_preview.png"]) as Array)[0])
	var path := output_root.path_join(filename)
	var absolute := dir.path_join(filename)
	err = image.save_png(absolute)
	if err != OK:
		return {"ok": false, "errors": ["Failed to save crop atlas: %s" % error_string(err)]}
	var output := {"filename": filename, "path": path, "width": image.get_width(), "height": image.get_height(), "md5": FileAccess.get_md5(absolute)}
	var manifest := {"manifest_schema_version": 1, "generator_id": GENERATOR_ID, "generator_version": GENERATOR_VERSION, "recipe_id": recipe.get("recipe_id", ""), "recipe_version": recipe.get("recipe_version", 0), "profile_id": model.get_profile_id(), "profile_version": model.get_profile_version(), "profile_schema_version": model.get_schema_version(), "seed": seed_value, "tile_px": TILE, "atlas_columns": 8, "atlas_rows": 6, "column_crop_ids": CROP_IDS, "outputs": [output], "notice": "Preview only. Does not replace art/crops.png."}
	var mf := FileAccess.open(dir.path_join("artgen_manifest.json"), FileAccess.WRITE)
	if mf == null:
		return {"ok": false, "errors": ["Could not write crop manifest."]}
	mf.store_string(JSON.stringify(manifest, "  ") + "\n")
	mf.close()
	return {"ok": true, "outputs": [output], "manifest_path": output_root.path_join("artgen_manifest.json")}

static func _paint_crop(image: Image, col: int, row: int, kind: String, fruit: Color, leaf: Color, stem: Color, rng: RandomNumberGenerator) -> void:
	var ox := col * TILE
	var oy := row * TILE
	if row == 0:
		return
	var scale := 0.42 + float(row) * 0.105
	var center := 16
	match kind:
		"wheat":
			for i in range(3):
				var x := 9 + i * 7
				_line(image, Vector2i(16, 29), Vector2i(x, 7 + i % 2 * 3), stem, ox, oy)
				for j in range(3):
					_fill(image, Rect2i(ox + x - 3 + j * 2, oy + 8 + i % 2 * 3 + j, 3, 5), fruit.lightened(0.12))
		"corn":
			_line(image, Vector2i(16, 29), Vector2i(16, 7), stem, ox, oy)
			_fill(image, Rect2i(ox + 12, oy + 10, 8, maxi(4, int(13 * scale))), fruit)
			_fill(image, Rect2i(ox + 8, oy + 14, 5, 11), leaf)
			_fill(image, Rect2i(ox + 19, oy + 13, 5, 12), leaf.darkened(0.08))
		"potato":
			_fill(image, Rect2i(ox + 9, oy + 23 - int(row * 0.8), 14, 6), Color("#A77A4E"))
			for x in [10, 16, 22]:
				_line(image, Vector2i(x, 25), Vector2i(x - 2, 16 - int(row * 1.5)), stem, ox, oy)
				_fill(image, Rect2i(ox + x - 5, oy + 13 - int(row * 1.5), 6, 4), leaf)
		"carrot":
			_fill(image, Rect2i(ox + 12, oy + 16, 8, 12), fruit)
			_fill(image, Rect2i(ox + 13, oy + 24, 6, 5), fruit.darkened(0.18))
			for x in [12, 16, 20]:
				_line(image, Vector2i(16, 17), Vector2i(x, 6 + (x % 3)), leaf, ox, oy)
		"tomato", "strawberry":
			for x in [10, 16, 22]:
				_line(image, Vector2i(16, 27), Vector2i(x, 9), stem, ox, oy)
				_fill(image, Rect2i(ox + x - 3, oy + 8, 7, 4), leaf)
			var radius := 3 + row
			_fill(image, Rect2i(ox + 16 - radius, oy + 18 - radius, radius * 2, radius * 2), fruit)
			if kind == "strawberry":
				for i in range(3):
					image.set_pixel(ox + 14 + i * 2, oy + 19 + i % 2 * 2, Color("#F5D7A0"))
		"pumpkin":
			_line(image, Vector2i(16, 27), Vector2i(16, 8), stem, ox, oy)
			var r := 4 + row
			_fill(image, Rect2i(ox + 16 - r, oy + 18 - r / 2, r * 2, r + 4), fruit)
			for dx in [-2, 2]:
				_line(image, Vector2i(16 + dx, 17), Vector2i(16 + dx, 24), fruit.darkened(0.2), ox, oy)
			_fill(image, Rect2i(ox + 15, oy + 10, 3, 5), stem)
		"lettuce":
			for i in range(5):
				var angle := float(i) * 1.256
				var px := 16 + int(cos(angle) * (3 + row * 1.2))
				var py := 20 + int(sin(angle) * (3 + row * 1.0))
				_fill(image, Rect2i(ox + px - 4, oy + py - 5, 8, 9), leaf.lightened(float(i) * 0.025))
			_fill(image, Rect2i(ox + 14, oy + 15, 4, 9), Color("#B9C982"))

static func _fill(image: Image, rect: Rect2i, color: Color) -> void:
	image.fill_rect(rect, color)
static func _line(image: Image, a: Vector2i, b: Vector2i, color: Color, ox: int, oy: int) -> void:
	var dx := absi(b.x-a.x); var sx := 1 if a.x < b.x else -1
	var dy := -absi(b.y-a.y); var sy := 1 if a.y < b.y else -1
	var e := dx + dy; var x := a.x; var y := a.y
	while true:
		if x >= 0 and y >= 0 and x < TILE and y < TILE:
			image.set_pixel(ox+x, oy+y, color)
		if x == b.x and y == b.y: break
		var twice := 2 * e
		if twice >= dy: e += dy; x += sx
		if twice <= dx: e += dx; y += sy
