extends Control
## ARTGEN-P0 visual baseline. This scene is an inspection board only;
## it does not modify gameplay data or replace runtime assets.

const TILE := 32
const PANEL := Color("#f3ead8")
const PANEL_EDGE := Color("#c9b995")
const INK := Color("#3f392f")
const MUTED := Color("#766d5e")
const WARN := Color("#a64c45")

var _texture_cache: Dictionary = {}
var _missing: Array[String] = []

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := ColorRect.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.color = Color("#d8d0bd")
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	_label("FIELD CHRONICLES  /  ARTGEN P0 VISUAL BASELINE", Vector2(22, 16), 20, INK)
	_label("Generated atlas inspection • 1280×720 • preview only", Vector2(24, 43), 11, MUTED)
	_draw_terrain()
	_draw_soil()
	_draw_crops()
	_draw_facilities()
	_draw_buildings()
	_draw_footer()

func _panel(rect: Rect2, heading: String) -> void:
	var bg := ColorRect.new()
	bg.position = rect.position
	bg.size = rect.size
	bg.color = PANEL
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	var border := ColorRect.new()
	border.position = rect.position
	border.size = Vector2(rect.size.x, 2)
	border.color = PANEL_EDGE
	border.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(border)
	_label(heading, rect.position + Vector2(12, 7), 14, INK)

func _label(value: String, at: Vector2, font_size: int, color: Color) -> Label:
	var node := Label.new()
	node.text = value
	node.position = at
	node.add_theme_font_size_override("font_size", font_size)
	node.add_theme_color_override("font_color", color)
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(node)
	return node

func _texture(path: String) -> Texture2D:
	if _texture_cache.has(path):
		return _texture_cache[path] as Texture2D
	if not ResourceLoader.exists(path):
		_missing.append(path)
		_texture_cache[path] = null
		return null
	var value := load(path) as Texture2D
	if value == null:
		_missing.append(path + " (load failed)")
	_texture_cache[path] = value
	return value

func _add_texture(tex: Texture2D, rect: Rect2, caption: String = "") -> void:
	if tex == null:
		return
	var view := TextureRect.new()
	view.texture = tex
	view.position = rect.position
	view.size = rect.size
	view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(view)
	if not caption.is_empty():
		_label(caption, Vector2(rect.position.x, rect.position.y + rect.size.y + 1), 10, MUTED)

func _add_atlas(path: String, col: int, row: int, cell_size: int, rect: Rect2, caption: String = "") -> void:
	var source := _texture(path)
	if source == null:
		return
	var atlas := AtlasTexture.new()
	atlas.atlas = source
	atlas.region = Rect2(col * cell_size, row * cell_size, cell_size, cell_size)
	_add_texture(atlas, rect, caption)

func _draw_terrain() -> void:
	_panel(Rect2(20, 72, 390, 206), "01  TERRAIN / SEASONS")
	var seasons := ["spring", "summer", "autumn", "winter"]
	var cols := [Vector2i(0, 0), Vector2i(3, 0), Vector2i(4, 0), Vector2i(5, 0)]
	var names := ["Grass", "Soil", "Path", "Water"]
	for c in names.size():
		_label(names[c], Vector2(92 + c * 72, 96), 9, MUTED)
	for r in seasons.size():
		var y := 119.0 + float(r) * 38.0
		_label(seasons[r].capitalize(), Vector2(30, y + 9), 10, INK)
		for c in cols.size():
			_add_atlas("res://art/terrain_%s.png" % seasons[r], cols[c].x, cols[c].y, TILE,
				Rect2(91 + c * 72, y, 34, 34))

func _draw_soil() -> void:
	_panel(Rect2(424, 72, 300, 206), "02  SOIL / MOISTURE")
	var soil_names := ["Sand", "Clay", "Loam"]
	for c in 4:
		_label(["Dry", "Low", "Mid", "Wet"][c], Vector2(503 + c * 48, 99), 9, MUTED)
	for r in 3:
		var y := 128.0 + float(r) * 44.0
		_label(soil_names[r], Vector2(435, y + 9), 10, INK)
		for c in 4:
			_add_atlas("res://art/soil.png", c, r, TILE, Rect2(493 + c * 48, y, 34, 34))

func _draw_crops() -> void:
	_panel(Rect2(738, 72, 522, 206), "03  CROPS / GROWTH STAGES")
	var crops := _texture("res://art/crops.png")
	if crops == null:
		return
	var rows := int(crops.get_height() / TILE)
	var mature_row := maxi(rows - 1, 0)
	_label("Mature varieties", Vector2(750, 98), 10, MUTED)
	for c in 8:
		_add_atlas("res://art/crops.png", c, mature_row, TILE, Rect2(750 + c * 61, 116, 36, 36), "Crop %d" % (c + 1))
	_label("Wheat stage progression", Vector2(750, 178), 10, MUTED)
	for stage in mini(rows, 6):
		_add_atlas("res://art/crops.png", 0, stage, TILE, Rect2(750 + stage * 61, 194, 36, 36), "Stage %d" % (stage + 1))

func _draw_facilities() -> void:
	_panel(Rect2(20, 292, 500, 190), "04  WATER FACILITIES / PLACEHOLDERS")
	var entries := [
		["Pump", "res://art/water_placeholders/water_pump_placeholder.png"],
		["Tank", "res://art/water_placeholders/water_tank_placeholder.png"],
		["Sprinkler", "res://art/water_placeholders/water_sprinkler_placeholder.png"],
		["Pipe", "res://art/water_placeholders/water_pipe_placeholder.png"],
	]
	for i in entries.size():
		var x := 43.0 + float(i) * 119.0
		var tex := _texture(String(entries[i][1]))
		if tex != null:
			_add_texture(tex, Rect2(x, 337, 62, 62))
		_label(String(entries[i][0]), Vector2(x, 410), 11, INK)
	_label("Magenta corner marker = explicitly temporary art", Vector2(34, 452), 10, MUTED)

func _draw_buildings() -> void:
	_panel(Rect2(530, 292, 730, 190), "05  BUILDING FORMS / CURRENT GENERATED OUTPUT")
	var entries := [
		["Farmhouse", "res://art/building_house.png"],
		["Warehouse", "res://art/building_warehouse.png"],
		["Shop", "res://art/building_shop.png"],
	]
	for i in entries.size():
		var x := 566.0 + float(i) * 225.0
		var tex := _texture(String(entries[i][1]))
		if tex != null:
			_add_texture(tex, Rect2(x, 330, 170, 112))
		_label(String(entries[i][0]), Vector2(x, 448), 11, INK)

func _draw_footer() -> void:
	_panel(Rect2(20, 496, 1240, 190), "P0 REVIEW NOTES")
	_label("Compare silhouette, material, palette, pixel density, repetition, edge seams and in-game readability.", Vector2(36, 529), 12, INK)
	_label("This board displays the currently bootstrapped art/ output; it does not certify final art quality.", Vector2(36, 554), 11, MUTED)
	if _missing.is_empty():
		_label("Asset loading: all requested samples loaded.", Vector2(36, 590), 11, Color("#47724d"))
	else:
		_label("Missing or unloadable assets (%d):" % _missing.size(), Vector2(36, 590), 11, WARN)
		var shown := mini(_missing.size(), 4)
		for i in shown:
			_label("• " + _missing[i], Vector2(52, 612 + i * 15), 9, WARN)
	_label("Run tools/bootstrap.ps1 (Windows) or tools/bootstrap.sh (Linux/macOS) before opening this scene.", Vector2(36, 668), 10, MUTED)
