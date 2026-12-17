extends SceneTree
## ARTGEN 作物图集 + Manifest 集成测试。
## 覆盖：配方校验、白名单、作物数×阶段输出、全帧覆盖、输入哈希、确定性、生产目录隔离、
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


func _crop_list() -> Array:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/crops.json"))
	return parsed if parsed is Array else []


func _test_execute() -> void:
	var result := Executor.execute(RECIPE)
	_check("crop 预览执行成功", bool(result.get("ok", false)), str(result.get("errors", [])))
	if not bool(result.get("ok", false)):
		return
	var report: Dictionary = result.get("report", {})
	_check("报告含 manifest", report.has("manifest"), str(report.keys()))
	var mi: Dictionary = report.get("manifest", {})
	_check("报告 manifest 帧数与当前作物数一致", int(mi.get("frame_count", 0)) == _crop_list().size() * 5, str(mi))
	_check("预览图存在", FileAccess.file_exists(OUTPUT))
	_check("manifest 文件存在", FileAccess.file_exists(MANIFEST))


func _test_manifest() -> void:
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
	var raw := _crop_list()
	var crop_ids: Array = []
	for c in raw:
		crop_ids.append(String((c as Dictionary).get("id", "")))
	_check("图集列数等于作物数、5 个阶段行", int(atlas.get("columns", 0)) == crop_ids.size() and int(atlas.get("rows", 0)) == 5)
	_check("图集尺寸 = 列数×32 × 行数×32", int(atlas.get("width", 0)) == crop_ids.size() * 32 and int(atlas.get("height", 0)) == 5 * 32)
	var frames: Array = atlas.get("frames", [])
	_check("帧数 = 作物数×5", frames.size() == crop_ids.size() * 5, str(frames.size()))
	if frames.is_empty():
		return
	_check("第一帧 id 为 crop_wheat:0", String((frames[0] as Dictionary).get("id", "")) == "crop_wheat:0")
	var last_id := "crop_%s:4" % String(crop_ids[crop_ids.size() - 1])
	_check("最后一帧 id 为最后一个作物第 4 阶段",
		String((frames[frames.size() - 1] as Dictionary).get("id", "")) == last_id, last_id)
	var ids := {}
	var crops := {}
	for f in frames:
		ids[String((f as Dictionary).get("id", ""))] = true
		crops[String((f as Dictionary).get("crop_id", ""))] = true
	_check("全部帧 id 唯一", ids.size() == crop_ids.size() * 5, str(ids.size()))
	_check("帧表覆盖全部作物", crops.size() == crop_ids.size(), str(crops.size()))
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
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(OFFICIAL_MANIFEST))
	_check("正式 manifest 可解析", typeof(parsed) == TYPE_DICTIONARY)
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var man: Dictionary = parsed
	var atlas: Dictionary = (man.get("atlases", [{}]) as Array)[0]
	var raw := _crop_list()
	var max_art := -1
	var art_first := {}
	for c in raw:
		var art := int((c as Dictionary).get("art", -1))
		if art >= 0:
			max_art = maxi(max_art, art)
			if not art_first.has(art):
				art_first[art] = String((c as Dictionary).get("id", ""))
	var cols := max_art + 1
	var rows := int(atlas.get("rows", 0))
	_check("正式图集列数=art 列数、行数=6", int(atlas.get("columns", 0)) == cols and rows == 6)
	_check("正式图集尺寸 = 列数×32 × 6×32", int(atlas.get("width", 0)) == cols * 32 and int(atlas.get("height", 0)) == 6 * 32)
	var frames: Array = atlas.get("frames", [])
	_check("正式图集帧数 = 列数×6", frames.size() == cols * 6, str(frames.size()))
	var last_art_crop := String(art_first.get(max_art, ""))
	_check("最后一帧为末列作物收割后",
		String((frames[frames.size() - 1] as Dictionary).get("id", "")) == "crop_%s:harvested" % last_art_crop)
	var ids := {}
	for f in frames:
		ids[String((f as Dictionary).get("id", ""))] = true
	_check("正式帧 id 唯一", ids.size() == cols * 6, str(ids.size()))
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
