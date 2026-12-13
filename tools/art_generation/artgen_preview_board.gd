extends Control
## Read-only preview board for ARTGEN recipe output.
## It never edits or imports production assets.

const SEASONS := ["spring", "summer", "autumn", "winter"]
const DISPLAY_NAMES := ["Spring / 春", "Summer / 夏", "Autumn / 秋", "Winter / 冬"]

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var background := ColorRect.new()
	background.color = Color("#d8d0bd")
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 12)
	root.offset_left = 24
	root.offset_top = 18
	root.offset_right = -24
	root.offset_bottom = -18
	add_child(root)

	var heading := Label.new()
	heading.text = "ARTGEN  /  TERRAIN RECIPE PREVIEW"
	heading.add_theme_font_size_override("font_size", 24)
	heading.add_theme_color_override("font_color", Color("#3f392f"))
	root.add_child(heading)

	var note := Label.new()
	note.text = "Read-only preview • 32 px tiles • Generated files in res://artgen_preview/terrain/ • Not production assets"
	note.add_theme_font_size_override("font_size", 12)
	note.add_theme_color_override("font_color", Color("#766d5e"))
	root.add_child(note)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 12)
	root.add_child(grid)

	for index in SEASONS.size():
		var season: String = String(SEASONS[index])
		var panel := PanelContainer.new()
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
		panel.add_theme_stylebox_override("panel", _panel_style())
		grid.add_child(panel)

		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", 4)
		panel.add_child(column)

		var label := Label.new()
		label.text = DISPLAY_NAMES[index]
		label.add_theme_font_size_override("font_size", 15)
		label.add_theme_color_override("font_color", Color("#3f392f"))
		column.add_child(label)

		var image_path := "res://artgen_preview/terrain/terrain_%s.png" % season
		var preview := TextureRect.new()
		preview.custom_minimum_size = Vector2(512, 256)
		preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
		preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		preview.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		if ResourceLoader.exists(image_path):
			preview.texture = load(image_path) as Texture2D
		else:
			label.text += "  /  尚未生成"
		column.add_child(preview)


func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color("#f3ead8")
	style.border_color = Color("#c9b995")
	style.set_border_width_all(2)
	style.set_corner_radius_all(4)
	style.content_margin_left = 12
	style.content_margin_top = 10
	style.content_margin_right = 12
	style.content_margin_bottom = 10
	return style
