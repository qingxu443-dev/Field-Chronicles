extends Control
## Read-only ARTGEN comparison board.
## Production textures are loaded for inspection only; generated files remain isolated
## under res://artgen_preview/. Review notes are stored in user://, never in the repo.

const SEASONS := ["spring", "summer", "autumn", "winter"]
const SEASON_NAMES := ["Spring / 春", "Summer / 夏", "Autumn / 秋", "Winter / 冬"]
const TILE_PX := 32
const REVIEW_PATH := "user://artgen_review.json"
const AI_REVIEW_PATH := "user://artgen_ai_import_review.json"
const AI_REQUEST_PATH := "res://tools/art_generation/ai_requests/house_interior_set_v1.json"
const AI_STAGING_ROOT := "res://artgen_preview/ai_import/house_interior_set_v1/"
const AI_VALIDATOR = preload("res://tools/art_generation/core/artgen_ai_import_validator.gd")
const AI_JOB_BUILDER = preload("res://tools/art_generation/core/artgen_ai_job_builder.gd")
const AI_BATCH_MANAGER = preload("res://tools/art_generation/core/artgen_ai_batch_manager.gd")
const AI_PRODUCTION_IMPORTER = preload("res://tools/art_generation/core/artgen_ai_production_importer.gd")
const AI_ACTIVE_BATCH_PATH := "user://artgen_ai_active_batch.txt"
const PANEL_BG := Color("#f3ead8")
const INK := Color("#3f392f")
const MUTED := Color("#766d5e")
const WARN := Color("#a64c45")
const OK := Color("#47724d")

var _season := "spring"
var _tile_col := 0
var _tile_row := 0
var _review_by_season: Dictionary = {}
var _generated_view: TextureRect
var _production_view: TextureRect
var _generated_zoom: TextureRect
var _production_zoom: TextureRect
var _generated_status: Label
var _production_status: Label
var _review_option: OptionButton
var _tile_col_spin: SpinBox
var _tile_row_spin: SpinBox
var _ai_review_status: Dictionary = {}
var _ai_import_grid: GridContainer
var _ai_import_summary: Label
var _active_ai_batch_id := ""


func _ready() -> void:
	_load_reviews()
	_load_ai_reviews()
	_load_active_ai_batch()
	_build_interface()
	_refresh()


func _build_interface() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var background := ColorRect.new()
	background.color = Color("#d8d0bd")
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.offset_left = 16
	scroll.offset_top = 14
	scroll.offset_right = -16
	scroll.offset_bottom = -14
	add_child(scroll)

	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 12)
	scroll.add_child(root)

	_add_label(root, "ARTGEN  /  VISUAL REVIEW BOARD", 24, INK)
	_add_label(root, "正式地形图集 vs 生成预览 · 只读对比 · 32 px tile · 不会覆盖 res://art/", 12, MUTED)

	var season_row := HBoxContainer.new()
	season_row.add_theme_constant_override("separation", 8)
	root.add_child(season_row)
	for i in SEASONS.size():
		var season_button := Button.new()
		season_button.text = SEASON_NAMES[i]
		season_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		season_button.pressed.connect(_on_season_pressed.bind(SEASONS[i]))
		season_row.add_child(season_button)

	var compare_row := VBoxContainer.new()
	compare_row.add_theme_constant_override("separation", 12)
	root.add_child(compare_row)
	_generated_view = _make_image_panel(compare_row, "ARTGEN OUTPUT / 生成图")
	_production_view = _make_image_panel(compare_row, "PRODUCTION / 当前正式素材")

	var status_row := HBoxContainer.new()
	status_row.add_theme_constant_override("separation", 12)
	root.add_child(status_row)
	_generated_status = _add_label(status_row, "生成素材：等待检查", 11, MUTED)
	_generated_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_production_status = _add_label(status_row, "正式素材：等待检查", 11, MUTED)
	_production_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	_add_label(root, "PIXEL INSPECTOR  /  单格像素放大", 18, INK)
	var tile_controls := HBoxContainer.new()
	tile_controls.add_theme_constant_override("separation", 8)
	root.add_child(tile_controls)
	_add_label(tile_controls, "列 (0–7)", 11, INK)
	_tile_col_spin = _make_spin(tile_controls, 0, 7, _tile_col)
	_tile_col_spin.value_changed.connect(_on_tile_col_changed)
	_add_label(tile_controls, "行 (0–3)", 11, INK)
	_tile_row_spin = _make_spin(tile_controls, 0, 3, _tile_row)
	_tile_row_spin.value_changed.connect(_on_tile_row_changed)

	var zoom_row := VBoxContainer.new()
	zoom_row.add_theme_constant_override("separation", 12)
	root.add_child(zoom_row)
	_generated_zoom = _make_image_panel(zoom_row, "生成图 · 当前 tile")
	_production_zoom = _make_image_panel(zoom_row, "正式图 · 当前 tile")

	_add_label(root, "HUMAN REVIEW  /  人工审查记录", 18, INK)
	var review_row := HBoxContainer.new()
	review_row.add_theme_constant_override("separation", 8)
	root.add_child(review_row)
	_add_label(review_row, "当前季节审查状态", 11, INK)
	_review_option = OptionButton.new()
	_review_option.add_item("未审查", 0)
	_review_option.add_item("通过", 1)
	_review_option.add_item("需要返工", 2)
	_review_option.item_selected.connect(_on_review_selected)
	review_row.add_child(_review_option)
	var save_note := _add_label(review_row, "记录保存在本机 user://artgen_review.json", 10, MUTED)
	save_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	_add_label(root, "BUILDING CONCEPTS  /  建筑概念预览", 18, INK)
	var building_grid := GridContainer.new()
	building_grid.columns = 3
	building_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	building_grid.add_theme_constant_override("h_separation", 12)
	root.add_child(building_grid)
	for item in [
		{"id": "greenhouse", "name": "Greenhouse / 温室"},
		{"id": "cellar_hatch", "name": "Cellar Hatch / 地窖盖板"},
		{"id": "porch", "name": "Porch / 门廊与阳台"}
	]:
		var panel := PanelContainer.new()
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		panel.add_theme_stylebox_override("panel", _panel_style())
		building_grid.add_child(panel)
		var column := VBoxContainer.new()
		panel.add_child(column)
		_add_label(column, String(item["name"]), 13, INK)
		var preview := TextureRect.new()
		preview.custom_minimum_size = Vector2(160, 120)
		preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		preview.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var building_path := "res://artgen_preview/buildings/%s/%s_preview.png" % [item["id"], item["id"]]
		if ResourceLoader.exists(building_path):
			preview.texture = load(building_path) as Texture2D
		else:
			_add_label(column, "尚未生成", 10, WARN)
		column.add_child(preview)


	_add_label(root, "WATER INFRASTRUCTURE  /  水利设施概念预览", 18, INK)
	var water_grid := GridContainer.new()
	water_grid.columns = 2
	water_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	water_grid.add_theme_constant_override("h_separation", 12)
	water_grid.add_theme_constant_override("v_separation", 12)
	root.add_child(water_grid)
	for item in [
		{"id": "water_pump", "name": "Water Pump / 手动水泵", "size": "32 × 32 px"},
		{"id": "water_tank", "name": "Water Tank / 水箱", "size": "64 × 64 px · 2×2"},
		{"id": "water_sprinkler", "name": "Sprinkler / 方向洒水器", "size": "32 × 32 px"},
		{"id": "water_pipe", "name": "Pipe / 水管", "size": "32 × 32 px"},
		{"id": "water_valve", "name": "Valve / 水阀", "size": "32 × 32 px"}
	]:
		var panel := PanelContainer.new()
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		panel.add_theme_stylebox_override("panel", _panel_style())
		water_grid.add_child(panel)
		var column := VBoxContainer.new()
		panel.add_child(column)
		_add_label(column, String(item["name"]), 12, INK)
		_add_label(column, String(item["size"]), 10, MUTED)
		var preview := TextureRect.new()
		preview.custom_minimum_size = Vector2(128, 128)
		preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		preview.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var water_path := "res://artgen_preview/water_facilities/%s_preview.png" % item["id"]
		if ResourceLoader.exists(water_path):
			preview.texture = load(water_path) as Texture2D
		else:
			_add_label(column, "尚未生成，请运行 water_facility_preview Recipe", 10, WARN)
		column.add_child(preview)


	_add_label(root, "AI IMAGE IMPORT  /  AI 美术导入审核", 18, INK)
	_add_label(root, "外部模型生成的图片先进入隔离暂存区。这里负责查看、验证和记录人工审核；不会自动替换正式素材。", 11, MUTED)
	var ai_actions := HBoxContainer.new()
	ai_actions.add_theme_constant_override("separation", 8)
	root.add_child(ai_actions)
	var validate_button := Button.new()
	validate_button.text = "验证导入文件 / Validate"
	validate_button.pressed.connect(_validate_ai_import)
	ai_actions.add_child(validate_button)
	var dry_run_button := Button.new()
	dry_run_button.text = "生成正式接入计划 / Dry-run"
	dry_run_button.pressed.connect(_build_ai_production_dry_run)
	ai_actions.add_child(dry_run_button)
	var export_jobs_button := Button.new()
	export_jobs_button.text = "导出模型任务包 / Export Jobs"
	export_jobs_button.pressed.connect(_export_ai_jobs)
	ai_actions.add_child(export_jobs_button)
	_ai_import_summary = _add_label(ai_actions, "尚未执行导入验证", 11, MUTED)
	_ai_import_summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ai_import_grid = GridContainer.new()
	_ai_import_grid.columns = 2
	_ai_import_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ai_import_grid.add_theme_constant_override("h_separation", 12)
	_ai_import_grid.add_theme_constant_override("v_separation", 12)
	root.add_child(_ai_import_grid)
	_build_ai_import_cards()


func _build_ai_import_cards() -> void:
	for child in _ai_import_grid.get_children():
		child.queue_free()
	var parsed: Variant = _read_json(AI_REQUEST_PATH)
	if typeof(parsed) != TYPE_DICTIONARY:
		_add_label(_ai_import_grid, "AI 请求模板无法读取。", 11, WARN)
		return
	var deliverables: Array = parsed.get("deliverables", [])
	for item in deliverables:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var asset_id := str(item.get("id", ""))
		var panel := PanelContainer.new()
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		panel.add_theme_stylebox_override("panel", _panel_style())
		_ai_import_grid.add_child(panel)
		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", 5)
		panel.add_child(column)
		_add_label(column, asset_id, 13, INK)
		_add_label(column, "%d × %d px · %s" % [int(item.get("width", 0)), int(item.get("height", 0)), str(item.get("usage", ""))], 10, MUTED)
		var preview := TextureRect.new()
		preview.custom_minimum_size = Vector2(128, 112)
		preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		preview.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var image_path := AI_STAGING_ROOT.path_join(asset_id + ".png")
		if ResourceLoader.exists(image_path):
			preview.texture = load(image_path) as Texture2D
		else:
			preview.custom_minimum_size = Vector2(128, 112)
		column.add_child(preview)
		_add_label(column, "已放入暂存区" if preview.texture != null else "等待生成 / 尚无 PNG", 10, OK if preview.texture != null else WARN)
		var review := OptionButton.new()
		review.add_item("未审查", 0)
		review.add_item("人工通过", 1)
		review.add_item("需要返工", 2)
		review.select(clampi(int(_ai_review_status.get(asset_id, 0)), 0, 2))
		review.item_selected.connect(_on_ai_review_selected.bind(asset_id))
		column.add_child(review)


func _export_ai_jobs() -> void:
	var request: Variant = _read_json(AI_REQUEST_PATH)
	if typeof(request) != TYPE_DICTIONARY:
		_ai_import_summary.text = "失败：AI 请求模板无法读取"
		_ai_import_summary.add_theme_color_override("font_color", WARN)
		return
	var output_dir := "res://artgen_preview/ai_jobs/%s" % str(request.get("request_id", "invalid"))
	var result: Dictionary = AI_JOB_BUILDER.write_job_package(request, output_dir)
	if result.get("ok", false):
		var batch_id := "%s_%d" % [str(request.get("request_id", "ai_batch")), Time.get_ticks_usec()]
		var batch_result: Dictionary = AI_BATCH_MANAGER.create_batch(request, result.get("jobs", []), batch_id)
		if not batch_result.get("ok", false):
			_ai_import_summary.text = "任务包已导出，但批次登记失败：%s" % "; ".join(batch_result.get("errors", []))
			_ai_import_summary.add_theme_color_override("font_color", WARN)
			return
		_active_ai_batch_id = batch_id
		_save_active_ai_batch()
		_ai_import_summary.text = "批次 %s：%d 项待生成；任务包已导出，尚未向模型提交" % [batch_id, result.get("jobs", []).size()]
		_ai_import_summary.add_theme_color_override("font_color", OK)
	else:
		_ai_import_summary.text = "任务导出失败：%s" % "; ".join(result.get("errors", []))
		_ai_import_summary.add_theme_color_override("font_color", WARN)


func _build_ai_production_dry_run() -> void:
	if _active_ai_batch_id.is_empty():
		_ai_import_summary.text = "请先导出任务包并创建批次"
		_ai_import_summary.add_theme_color_override("font_color", WARN)
		return
	var request: Variant = _read_json(AI_REQUEST_PATH)
	var manifest: Variant = _read_json(AI_STAGING_ROOT.path_join("source_manifest.json"))
	var loaded: Dictionary = AI_BATCH_MANAGER.load_batch(_active_ai_batch_id)
	if typeof(request) != TYPE_DICTIONARY or typeof(manifest) != TYPE_DICTIONARY or not loaded.get("ok", false):
		_ai_import_summary.text = "无法读取请求、来源清单或当前批次"
		_ai_import_summary.add_theme_color_override("font_color", WARN)
		return
	var plan: Dictionary = AI_PRODUCTION_IMPORTER.build_plan(loaded.get("batch", {}), request, manifest, AI_STAGING_ROOT)
	var saved: Dictionary = AI_PRODUCTION_IMPORTER.write_plan(plan)
	if not saved.get("ok", false):
		_ai_import_summary.text = "接入计划保存失败：%s" % "; ".join(saved.get("errors", []))
		_ai_import_summary.add_theme_color_override("font_color", WARN)
		return
	if plan.get("approved_for_commit", false):
		_ai_import_summary.text = "Dry-run 通过：%d 项；计划已保存，尚未写入正式素材" % plan.get("entries", []).size()
		_ai_import_summary.add_theme_color_override("font_color", OK)
	else:
		_ai_import_summary.text = "Dry-run 被阻断：%d 项问题；计划已保存供检查" % plan.get("errors", []).size()
		_ai_import_summary.add_theme_color_override("font_color", WARN)


func _validate_ai_import() -> void:
	var request: Variant = _read_json(AI_REQUEST_PATH)
	var manifest: Variant = _read_json(AI_STAGING_ROOT.path_join("source_manifest.json"))
	if typeof(request) != TYPE_DICTIONARY:
		_ai_import_summary.text = "失败：AI 请求模板无法读取"
		_ai_import_summary.add_theme_color_override("font_color", WARN)
		return
	if typeof(manifest) != TYPE_DICTIONARY:
		_ai_import_summary.text = "未找到 source_manifest.json；请先导入图片及来源记录"
		_ai_import_summary.add_theme_color_override("font_color", WARN)
		return
	var result: Dictionary = AI_VALIDATOR.validate(request, manifest, AI_STAGING_ROOT)
	var validated_count: int = result.get("validated_files", []).size()
	if not _active_ai_batch_id.is_empty():
		_sync_ai_batch_validation(result)
	if result.get("ok", false):
		_ai_import_summary.text = "机器验证通过：%d 张；仍需逐张人工审核" % validated_count
		_ai_import_summary.add_theme_color_override("font_color", OK)
	else:
		_ai_import_summary.text = "机器验证失败：%d 项问题" % result.get("errors", []).size()
		_ai_import_summary.add_theme_color_override("font_color", WARN)
	var report := {
		"request_id": request.get("request_id", ""),
		"status": "passed" if result.get("ok", false) else "failed",
		"validated_files": result.get("validated_files", []),
		"errors": result.get("errors", [])
	}
	var report_file := FileAccess.open("user://artgen_ai_import_validation.json", FileAccess.WRITE)
	if report_file != null:
		report_file.store_string(JSON.stringify(report, "  ") + "\\n")
		report_file.close()


func _sync_ai_batch_validation(result: Dictionary) -> void:
	var loaded: Dictionary = AI_BATCH_MANAGER.load_batch(_active_ai_batch_id)
	if not loaded.get("ok", false):
		push_warning("Active AI batch could not be loaded.")
		return
	for item in result.get("validated_files", []):
		var asset_id := str(item.get("deliverable_id", ""))
		var refreshed: Dictionary = AI_BATCH_MANAGER.load_batch(_active_ai_batch_id)
		if not refreshed.get("ok", false):
			continue
		var current_status := ""
		for job in refreshed.get("batch", {}).get("jobs", []):
			if str(job.get("deliverable_id", "")) == asset_id:
				current_status = str(job.get("status", ""))
				break
		if current_status in ["pending_generation", "validation_failed", "rework"]:
			var generated: Dictionary = AI_BATCH_MANAGER.update_job(_active_ai_batch_id, asset_id, "generated", "", [], str(item.get("sha256", "")))
			if not generated.get("ok", false):
				push_warning("Validated asset could not be marked generated: %s" % asset_id)
				continue
			current_status = "generated"
		if current_status == "generated":
			AI_BATCH_MANAGER.update_job(_active_ai_batch_id, asset_id, "awaiting_review", "", [], str(item.get("sha256", "")))
	if not result.get("ok", false):
		var failed_batch: Dictionary = AI_BATCH_MANAGER.load_batch(_active_ai_batch_id)
		for error_text in result.get("errors", []):
			for job in failed_batch.get("batch", {}).get("jobs", []):
				var asset_id := str(job.get("deliverable_id", ""))
				var current_status := str(job.get("status", ""))
				if str(error_text).contains(asset_id) and current_status in ["pending_generation", "generated"]:
					AI_BATCH_MANAGER.update_job(_active_ai_batch_id, asset_id, "validation_failed", str(error_text), [str(error_text)])


func _load_active_ai_batch() -> void:
	if not FileAccess.file_exists(AI_ACTIVE_BATCH_PATH):
		return
	var file := FileAccess.open(AI_ACTIVE_BATCH_PATH, FileAccess.READ)
	if file == null:
		return
	_active_ai_batch_id = file.get_as_text().strip_edges()
	file.close()
	if not AI_BATCH_MANAGER.load_batch(_active_ai_batch_id).get("ok", false):
		_active_ai_batch_id = ""


func _save_active_ai_batch() -> void:
	var file := FileAccess.open(AI_ACTIVE_BATCH_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("Could not save active ARTGEN AI batch ID.")
		return
	file.store_string(_active_ai_batch_id + "\\n")
	file.close()


func _on_ai_review_selected(index: int, asset_id: String) -> void:
	_ai_review_status[asset_id] = index
	_save_ai_reviews()
	if not _active_ai_batch_id.is_empty() and index > 0:
		var next_status := "approved" if index == 1 else "rework"
		var update_result: Dictionary = AI_BATCH_MANAGER.update_job(_active_ai_batch_id, asset_id, next_status, "Updated from ARTGEN preview board review.")
		if not update_result.get("ok", false):
			push_warning("AI batch review status was not updated: %s" % "; ".join(update_result.get("errors", [])))


func _load_ai_reviews() -> void:
	var parsed: Variant = _read_json(AI_REVIEW_PATH)
	if typeof(parsed) == TYPE_DICTIONARY:
		_ai_review_status = parsed


func _save_ai_reviews() -> void:
	var file := FileAccess.open(AI_REVIEW_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("ARTGEN AI review status could not be saved.")
		return
	file.store_string(JSON.stringify(_ai_review_status, "  ") + "\\n")
	file.close()


func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	return parsed


func _make_image_panel(parent: Container, heading: String) -> TextureRect:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.custom_minimum_size = Vector2(340, 0)
	panel.add_theme_stylebox_override("panel", _panel_style())
	parent.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	panel.add_child(column)
	_add_label(column, heading, 13, INK)
	var preview := TextureRect.new()
	preview.custom_minimum_size = Vector2(320, 180)
	preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	column.add_child(preview)
	return preview


func _make_spin(parent: Container, minimum: float, maximum: float, initial: float) -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = minimum
	spin.max_value = maximum
	spin.step = 1
	spin.value = initial
	spin.custom_minimum_size.x = 76
	parent.add_child(spin)
	return spin


func _add_label(parent: Container, value: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = value
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	parent.add_child(label)
	return label


func _refresh() -> void:
	var generated_path := "res://artgen_preview/terrain/terrain_%s.png" % _season
	var production_path := "res://art/terrain_%s.png" % _season
	var generated := _load_texture(generated_path)
	var production := _load_texture(production_path)
	_generated_view.texture = generated
	_production_view.texture = production
	_generated_status.text = "生成素材：%s" % ("已加载 · %s" % generated_path if generated != null else "未生成，请先运行 ARTGEN Runner")
	_generated_status.add_theme_color_override("font_color", OK if generated != null else WARN)
	_production_status.text = "正式素材：%s" % ("已加载 · %s" % production_path if production != null else "未找到正式图集")
	_production_status.add_theme_color_override("font_color", OK if production != null else WARN)
	_update_zoom(generated, production)
	var review_index := int(_review_by_season.get(_season, 0))
	_review_option.select(clampi(review_index, 0, 2))


func _update_zoom(generated: Texture2D, production: Texture2D) -> void:
	_generated_zoom.texture = _make_tile_texture(generated)
	_production_zoom.texture = _make_tile_texture(production)
	_generated_zoom.custom_minimum_size = Vector2(192, 192)
	_production_zoom.custom_minimum_size = Vector2(192, 192)


func _make_tile_texture(source: Texture2D) -> Texture2D:
	if source == null:
		return null
	var atlas := AtlasTexture.new()
	atlas.atlas = source
	atlas.region = Rect2(_tile_col * TILE_PX, _tile_row * TILE_PX, TILE_PX, TILE_PX)
	return atlas


func _load_texture(path: String) -> Texture2D:
	if not ResourceLoader.exists(path):
		return null
	return load(path) as Texture2D


func _on_season_pressed(season: String) -> void:
	_season = season
	_refresh()


func _on_tile_col_changed(value: float) -> void:
	_tile_col = int(value)
	_refresh_zoom_only()


func _on_tile_row_changed(value: float) -> void:
	_tile_row = int(value)
	_refresh_zoom_only()


func _refresh_zoom_only() -> void:
	var generated := _load_texture("res://artgen_preview/terrain/terrain_%s.png" % _season)
	var production := _load_texture("res://art/terrain_%s.png" % _season)
	_update_zoom(generated, production)


func _on_review_selected(index: int) -> void:
	_review_by_season[_season] = index
	_save_reviews()


func _load_reviews() -> void:
	if not FileAccess.file_exists(REVIEW_PATH):
		return
	var file := FileAccess.open(REVIEW_PATH, FileAccess.READ)
	if file == null:
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if parsed is Dictionary:
		_review_by_season = parsed


func _save_reviews() -> void:
	var file := FileAccess.open(REVIEW_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("ARTGEN review status could not be saved.")
		return
	file.store_string(JSON.stringify(_review_by_season, "  ") + "\n")
	file.close()


func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL_BG
	style.border_color = Color("#c9b995")
	style.set_border_width_all(2)
	style.set_corner_radius_all(4)
	style.content_margin_left = 10
	style.content_margin_top = 8
	style.content_margin_right = 10
	style.content_margin_bottom = 8
	return style
