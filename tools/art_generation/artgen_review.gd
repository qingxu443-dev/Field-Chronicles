extends Control
## ARTGEN 作物评审板：左列当前正式图集，右列 ARTGEN 预览图集，仅看不改。
## 运行：godot --path . res://tools/art_generation/artgen_review.tscn
## 截图：加 `-- --shot`，写到 res://artgen_preview/review_crops.png

const PROD_PATH := "res://art/crops.png"
const PREVIEW_PATH := "res://artgen_preview/crops/crops_preview.png"
const MANIFEST_PATH := "res://artgen_preview/crops/atlas_manifest.json"
const SCALE := 2
const INK := Color("#2f2b24")
const MUTED := Color("#766d5e")
const WARN := Color("#a64c45")

var _left_rect := Rect2(40, 96, 576, 384)
var _right_rect := Rect2(672, 96, 768, 320)
var _crop_names: Array = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.color = Color("#d8d0bd")
	add_child(bg)
	_label("FIELD CHRONICLES / ARTGEN 作物预览评审板", Vector2(40, 26), 22, INK)
	_label("左：当前正式 art/crops.png（9×6，已提升）　右：ARTGEN 预览（12 品种 × 5 阶段）　只读展示",
		Vector2(42, 60), 12, MUTED)
	_load_crop_names()
	_panel(_left_rect, "当前正式图集")
	_panel(_right_rect, "ARTGEN 预览")
	_draw_checker(_left_rect)
	_draw_checker(_right_rect)
	_show_image(PROD_PATH, _left_rect)
	_show_image(PREVIEW_PATH, _right_rect)
	_draw_grid(_left_rect, 9, 6)
	_draw_grid(_right_rect, 12, 5)
	_draw_crop_labels()
	_draw_footer()
	if OS.get_cmdline_user_args().has("--shot"):
		await _shot()


func _label(text: String, at: Vector2, size: int, color: Color) -> void:
	var l := Label.new()
	l.text = text
	l.position = at
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	add_child(l)


func _panel(rect: Rect2, heading: String) -> void:
	var bgp := ColorRect.new()
	bgp.position = rect.position
	bgp.size = rect.size
	bgp.color = Color("#f3ead8")
	bgp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bgp)
	var edge := ColorRect.new()
	edge.position = rect.position
	edge.size = Vector2(rect.size.x, 2)
	edge.color = Color("#c9b995")
	add_child(edge)
	_label(heading, rect.position + Vector2(10, -22), 14, INK)


func _draw_checker(rect: Rect2) -> void:
	var board := Control.new()
	board.position = rect.position
	board.size = rect.size
	board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board.draw.connect(_paint_checker.bind(board, rect))
	add_child(board)


func _paint_checker(board: Control, rect: Rect2) -> void:
	var step := 16
	for y in range(0, int(rect.size.y), step):
		for x in range(0, int(rect.size.x), step):
			var c := Color("#e7dfcd") if ((x / step) + (y / step)) % 2 == 0 else Color("#d5cbb6")
			board.draw_rect(Rect2(x, y, step, step), c, true)


func _show_image(path: String, rect: Rect2) -> void:
	var tex: Texture2D = load(path) if ResourceLoader.exists(path) else null
	if tex == null:
		_label("缺少：%s" % path, rect.position + Vector2(14, 28), 12, WARN)
		return
	var tr := TextureRect.new()
	tr.texture = tex
	tr.position = rect.position
	tr.size = Vector2(tex.get_width() * SCALE, tex.get_height() * SCALE)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tr)


func _draw_grid(rect: Rect2, cols: int, rows: int) -> void:
	var grid := Control.new()
	grid.position = rect.position
	grid.size = Vector2(cols * 32 * SCALE, rows * 32 * SCALE)
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grid.draw.connect(_paint_grid.bind(grid, cols, rows))
	add_child(grid)


func _paint_grid(grid: Control, cols: int, rows: int) -> void:
	for c in range(cols + 1):
		grid.draw_line(Vector2(c * 32 * SCALE, 0), Vector2(c * 32 * SCALE, grid.size.y),
			Color(0, 0, 0, 0.16), 1.0)
	for r in range(rows + 1):
		grid.draw_line(Vector2(0, r * 32 * SCALE), Vector2(grid.size.x, r * 32 * SCALE),
			Color(0, 0, 0, 0.16), 1.0)


func _load_crop_names() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/crops.json"))
	if typeof(parsed) != TYPE_ARRAY:
		return
	for c in parsed:
		_crop_names.append(String((c as Dictionary).get("name", "")))


func _draw_crop_labels() -> void:
	if _crop_names.is_empty():
		return
	for i in _crop_names.size():
		var name := String(_crop_names[i])
		_label(name, Vector2(_right_rect.position.x + i * 64 + 4, _right_rect.position.y - 4), 10, MUTED)
	for s in 5:
		_label("阶段 %d" % s, Vector2(_right_rect.position.x - 38, _right_rect.position.y + s * 64 + 22), 9, MUTED)


func _draw_footer() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST_PATH))
	var frame_count := 0
	var seed_text := "?"
	if typeof(parsed) == TYPE_DICTIONARY:
		var atlas: Array = (parsed as Dictionary).get("atlases", [])
		if not atlas.is_empty():
			frame_count = int(((atlas[0] as Dictionary).get("frames", []) as Array).size())
		seed_text = str(int((parsed as Dictionary).get("seed", -1)))
	if frame_count == 0:
		_label("还没有预览：先运行 crops_preview_default 配方", _right_rect.position + Vector2(14, 28), 12, WARN)
	else:
		_label("帧表：%d 帧 · seed %s · 输入 %s" % [frame_count, seed_text,
			String((parsed as Dictionary).get("inputs", [{}])[0].get("path", ""))],
			Vector2(672, 488), 11, MUTED)
	_label("评审要点：轮廓是否像对应作物、5 个阶段是否看得出变化、同科作物是否撞脸、透明边缘是否干净。",
		Vector2(40, 548), 12, INK)
	_label("这张板只读；正式 art/crops.png 已由 ARTGEN 的 9×6 验收版替换，旧图留档在 docs/development/backups。",
		Vector2(40, 574), 11, MUTED)


func _shot() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://artgen_preview"))
	img.save_png(ProjectSettings.globalize_path("res://artgen_preview/review_crops.png"))
	print("[artgen] review screenshot written")
	get_tree().quit()
