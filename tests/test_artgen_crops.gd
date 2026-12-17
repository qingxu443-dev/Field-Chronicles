extends SceneTree
## ARTGEN 作物图集 + Manifest 集成测试。
## 覆盖：配方校验、白名单、按当前作物数据动态计算图集布局、输入哈希、确定性、生产目录隔离、
## manifest 篡改检测、评审/基线场景可加载。
## 运行：godot --headless --path . -s tests/test_artgen_crops.gd

const Executor = preload("res://tools/art_generation/core/artgen_executor.gd")
const Registry = preload("res://tools/art_generation/core/generator_registry.gd")
const ConfigLoader = preload("res://tools/art_generation/core/artgen_config_loader.gd")
const AtlasManifest = preload("res://tools/art_generation/core/atlas_manifest.gd")
const RECIPE := "res://tools/art_generation/recipes/crops_preview_default.json"
const OUTPUT := "res://artgen_preview/crops/crops_preview.png"
const MANIFEST := "res://artgen_preview/crops/atlas_manifest.json"
const OFFICIAL_RECIPE := "res://tools/art_generation/recipes/crops_official_default.json"
const OFFICIAL_OUTPUT := "res://artgen_preview/crops_official/crops_official.png"
const OFFICIAL_MANIFEST := "res://artgen_preview/crops_official/atlas_manifest.json"

var passed := 0
var failed := 0


func _initialize() -> void:
	_test_config()
	_test_registry()
	_test_execute()
	_test_manifest()
	_test_official_layout()
	_test_input_hash()
	_test_deterministic()
	_test_manifest_tamper()
	_test_production_untouched()
	_test_scenes()
	print("======== ARTGEN crop tests: %d passed / %d failed ========" % [passed, failed])
	quit(1 if failed > 0 else 0)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		print("[PASS] ", name)
	else:
		failed += 1
		printerr("[FAIL] ", name, " ", extra)


func _test_config() -> void:
	var res := ConfigLoader.load_recipe(RECIPE)
	_check("crop 配方通过严格校验", bool(res.get("ok", false)), str(res.get("errors", [])))
	if bool(res.get("ok", false)):
		_check("crop 配方引用 crop_atlas", String((res["data"] as Dictionary).get("generator_id", "")) == "crop_atlas")


func _test_registry() -> void:
	var ids := Registry.ids()
	_check("白名单已含 crop_atlas", ids.has("crop_atlas"), str(ids))
	_check("crop_atlas 版本 1.0.0", Registry.version_of("crop_atlas") == "1.0.0")
	var bad := Registry.resolve("crop_atlas", "9.9.9")
	_check("crop_atlas 版本不匹配被拒绝", not bool(bad.get("ok", true)))


func _load_crop_data() -> Array:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/crops.json"))
	return parsed if parsed is Array else []


func _recipe_parameters(path: String) -> Dictionary:
	var loaded := ConfigLoader.load_recipe(path)
	if not bool(loaded.get("ok", false)):
		return {}
	var raw: Variant = (loaded.get("data", {}) as Dictionary).get("parameters", {})
	return raw if raw is Dictionary else {}


func _test_execute() -> void:
	var crops := _load_crop_data()
	var params := _recipe_parameters(RECIPE)
	var stage_count := clampi(int(params.get("stage_count", 5)), 1, 5)
	var expected_frames := crops.size() * stage_count
	var result := Executor.execute(RECIPE)
	_check("crop 预览执行成功", bool(result.get("ok", false)), str(result.get("errors", [])))
	if not bool(result.get("ok", false)):
		return
	var report: Dictionary = result.get("report", {})
	_check("报告含 manifest", report.has("manifest"), str(report.keys()))
	var mi: Dictionary = report.get("manifest", {})
	_check("报告帧数覆盖当前全部作物阶段", int(mi.get("frame_count", 0)) == expected_frames, "%s vs %s" % [str(mi.get("frame_count", 0)), str(expected_frames)])
	_check("预览图存在", FileAccess.file_exists(OUTPUT))
	_check("manifest 文件存在", FileAccess.file_exists(MANIFEST))


func _test_manifest() -> void:
	var crops := _load_crop_data()
	var params := _recipe_parameters(RECIPE)
	var stage_count := clampi(int(params.get("stage_count", 5)), 1, 5)
	var expected_columns := crops.size()
	var expected_rows := stage_count
	var expected_frames := expected_columns * expected_rows
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	_check("manifest 可解析", typeof(parsed) == TYPE_DICTIONARY)
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var man: Dictionary = parsed
	var atlases: Array = man.get("atlases", [])
	_check("只有一张作物图集", atlases.size() == 1, str(atlases.size()))
	if atlases.is_empty():
		return
	var atlas: Dictionary = atlases[0]
	var cell: Dictionary = atlas.get("cell", {})
	var cell_w := maxi(int(cell.get("w", 0)), 1)
	var cell_h := maxi(int(cell.get("h", 0)), 1)
	_check("图集列数覆盖当前全部作物", int(atlas.get("columns", 0)) == expected_columns, str(atlas.get("columns", 0)))
	_check("图集行数与配方阶段数一致", int(atlas.get("rows", 0)) == expected_rows, str(atlas.get("rows", 0)))
	_check("图集尺寸与行列及单格尺寸一致", int(atlas.get("width", 0)) == expected_columns * cell_w and int(atlas.get("height", 0)) == expected_rows * cell_h)
	var frames: Array = atlas.get("frames", [])
	_check("帧数覆盖当前全部作物阶段", frames.size() == expected_frames, str(frames.size()))
	if frames.is_empty() or crops.is_empty():
		return
	var first_crop: Dictionary = crops[0]
	var last_crop: Dictionary = crops[crops.size() - 1]
	_check("第一帧对应首个作物", String((frames[0] as Dictionary).get("id", "")) == "crop_%s:0" % String(first_crop.get("id", "")))
	_check("最后一帧对应末个作物最后阶段", String((frames[frames.size() - 1] as Dictionary).get("id", "")) == "crop_%s:%d" % [String(last_crop.get("id", "")), stage_count - 1])
	var ids := {}
	var crop_ids := {}
	for f in frames:
		ids[String((f as Dictionary).get("id", ""))] = true
		crop_ids[String((f as Dictionary).get("crop_id", ""))] = true
	_check("所有帧 id 唯一", ids.size() == expected_frames, str(ids.size()))
	_check("帧表覆盖当前全部作物", crop_ids.size() == expected_columns, str(crop_ids.keys()))
	_check("manifest 记录 seed", int(man.get("seed", -1)) == 20261214, str(man.get("seed", -1)))
	var image := Image.new()
	_check("预览图可解码", image.load_png_from_buffer(FileAccess.get_file_as_bytes(OUTPUT)) == OK)
	if image.get_width() > 0:
		var errors := AtlasManifest.validate(man, {String(atlas.get("file", "")): image})
		_check("manifest 校验通过（无空白帧）", errors.is_empty(), str(errors))


func _test_official_layout() -> void:
	var cfg := ConfigLoader.load_recipe(OFFICIAL_RECIPE)
	_check("正式作物配方通过校验", bool(cfg.get("ok", false)), str(cfg.get("errors", [])))
	var result := Executor.execute(OFFICIAL_RECIPE)
	_check("正式作物图集执行成功", bool(result.get("ok", false)), str(result.get("errors", [])))
	if not bool(result.get("ok", false)):
		return
	var crops := _load_crop_data()
	var params := _recipe_parameters(OFFICIAL_RECIPE)
	var stage_count := clampi(int(params.get("stage_count", 5)), 1, 5)
	var expected_rows := clampi(int(params.get("rows", stage_count + 1)), stage_count, 8)
	var by_art: Dictionary = {}
	var max_art := -1
	for raw in crops:
		var crop: Dictionary = raw
		var art := int(crop.get("art", -1))
		if art < 0:
			continue
		if not by_art.has(art):
			by_art[art] = crop
		max_art = maxi(max_art, art)
	var expected_columns := max_art + 1
	var expected_frames := expected_columns * expected_rows
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(OFFICIAL_MANIFEST))
	_check("正式 manifest 可解析", typeof(parsed) == TYPE_DICTIONARY)
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var man: Dictionary = parsed
	var atlas: Dictionary = (man.get("atlases", [{}]) as Array)[0]
	var cell: Dictionary = atlas.get("cell", {})
	var cell_w := maxi(int(cell.get("w", 0)), 1)
	var cell_h := maxi(int(cell.get("h", 0)), 1)
	_check("正式图集列数覆盖 art 槽位", int(atlas.get("columns", 0)) == expected_columns, str(atlas.get("columns", 0)))
	_check("正式图集行数符合配方", int(atlas.get("rows", 0)) == expected_rows, str(atlas.get("rows", 0)))
	_check("正式图集尺寸与行列及单格尺寸一致", int(atlas.get("width", 0)) == expected_columns * cell_w and int(atlas.get("height", 0)) == expected_rows * cell_h)
	var frames: Array = atlas.get("frames", [])
	_check("正式图集帧数覆盖全部 art 槽位", frames.size() == expected_frames, str(frames.size()))
	if frames.is_empty() or max_art < 0:
		return
	var last_crop: Dictionary = by_art[max_art]
	var last_suffix := "harvested" if expected_rows > stage_count else str(expected_rows - 1)
	_check("最后一帧对应末个 art 槽位", String((frames[frames.size() - 1] as Dictionary).get("id", "")) == "crop_%s:%s" % [String(last_crop.get("id", "")), last_suffix])
	var ids := {}
	for f in frames:
		ids[String((f as Dictionary).get("id", ""))] = true
	_check("正式图集所有帧 id 唯一", ids.size() == expected_frames, str(ids.size()))
	var image := Image.new()
	_check("正式图集可解码", image.load_png_from_buffer(FileAccess.get_file_as_bytes(OFFICIAL_OUTPUT)) == OK)
	if image.get_width() > 0:
		var errors := AtlasManifest.validate(man, {String(atlas.get("file", "")): image})
		_check("正式 manifest 校验通过", errors.is_empty(), str(errors))

func _test_input_hash() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var inputs: Array = (parsed as Dictionary).get("inputs", [])
	_check("manifest 记录输入文件", not inputs.is_empty())
	if inputs.is_empty():
		return
	var entry: Dictionary = inputs[0]
	_check("输入指向 data/crops.json", String(entry.get("path", "")) == "res://data/crops.json")
	_check("输入哈希与当前数据一致",
		String(entry.get("sha256", "")) == FileAccess.get_sha256("res://data/crops.json"))


func _test_deterministic() -> void:
	var first := FileAccess.get_sha256(OUTPUT)
	var again := Executor.execute(RECIPE)
	_check("二次生成成功", bool(again.get("ok", false)))
	_check("固定 seed 输出逐字节一致", FileAccess.get_sha256(OUTPUT) == first)


func _test_manifest_tamper() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var man: Dictionary = (parsed as Dictionary).duplicate(true)
	var frames: Array = ((man["atlases"] as Array)[0] as Dictionary)["frames"]
	(frames[1] as Dictionary)["id"] = String((frames[0] as Dictionary)["id"])
	var image := Image.new()
	image.load_png_from_buffer(FileAccess.get_file_as_bytes(OUTPUT))
	var errors := AtlasManifest.validate(man, {String(((man["atlases"] as Array)[0] as Dictionary)["file"]): image})
	_check("重复帧 id 被拒绝", not errors.is_empty(), str(errors))
	var man2: Dictionary = (parsed as Dictionary).duplicate(true)
	var frames2: Array = ((man2["atlases"] as Array)[0] as Dictionary)["frames"]
	(frames2[0] as Dictionary)["col"] = 99
	var errors2 := AtlasManifest.validate(man2, {String(((man2["atlases"] as Array)[0] as Dictionary)["file"]): image})
	_check("越界帧坐标被拒绝", not errors2.is_empty())


func _test_production_untouched() -> void:
	var before_crops := FileAccess.get_sha256("res://art/crops.png")
	var before_terrain := FileAccess.get_sha256("res://art/terrain.png")
	Executor.execute(RECIPE)
	_check("正式 crops 图集未被改写", FileAccess.get_sha256("res://art/crops.png") == before_crops)
	_check("正式 terrain 图集未被改写", FileAccess.get_sha256("res://art/terrain.png") == before_terrain)


func _test_scenes() -> void:
	for path in ["res://tools/art_generation/artgen_baseline.tscn",
			"res://tools/art_generation/artgen_review.tscn"]:
		var packed: PackedScene = load(path)
		_check("%s 可加载" % path.get_file(), packed != null)
		if packed != null:
			var node := packed.instantiate()
			_check("%s 可实例化" % path.get_file(), node != null)
			if node != null:
				node.free()
