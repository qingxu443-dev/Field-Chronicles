extends SceneTree
## ARTGEN 建筑与物品图标生成器集成测试。
## 运行：godot --headless --path . -s tests/test_artgen_generators.gd

const Executor = preload("res://tools/art_generation/core/artgen_executor.gd")
const Registry = preload("res://tools/art_generation/core/generator_registry.gd")
const ConfigLoader = preload("res://tools/art_generation/core/artgen_config_loader.gd")
const AtlasManifest = preload("res://tools/art_generation/core/atlas_manifest.gd")
const BRECIPE := "res://tools/art_generation/recipes/buildings_preview_default.json"
const BOUTPUT := "res://artgen_preview/buildings/buildings_preview.png"
const BMANIFEST := "res://artgen_preview/buildings/atlas_manifest.json"
const IRECIPE := "res://tools/art_generation/recipes/item_icons_preview_default.json"
const IOUTPUT := "res://artgen_preview/items/item_icons_preview.png"
const IMANIFEST := "res://artgen_preview/items/atlas_manifest.json"

var passed := 0
var failed := 0


func _initialize() -> void:
	_test_registry()
	_test_buildings()
	_test_item_icons()
	_test_production_untouched()
	print("======== ARTGEN generator tests: %d passed / %d failed ========" % [passed, failed])
	quit(1 if failed > 0 else 0)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		print("[PASS] ", name)
	else:
		failed += 1
		printerr("[FAIL] ", name, " ", extra)


func _test_registry() -> void:
	var ids := Registry.ids()
	_check("白名单含 building_atlas", ids.has("building_atlas"), str(ids))
	_check("白名单含 item_icon_atlas", ids.has("item_icon_atlas"), str(ids))
	_check("building_atlas 版本 1.0.0", Registry.version_of("building_atlas") == "1.0.0")
	_check("item_icon_atlas 版本 1.0.0", Registry.version_of("item_icon_atlas") == "1.0.0")


func _test_buildings() -> void:
	var cfg := ConfigLoader.load_recipe(BRECIPE)
	_check("建筑配方通过校验", bool(cfg.get("ok", false)), str(cfg.get("errors", [])))
	var result := Executor.execute(BRECIPE)
	_check("建筑图集执行成功", bool(result.get("ok", false)), str(result.get("errors", [])))
	if not bool(result.get("ok", false)):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(BMANIFEST))
	if typeof(parsed) != TYPE_DICTIONARY:
		_check("建筑 manifest 可解析", false)
		return
	var man: Dictionary = parsed
	var atlas: Dictionary = (man.get("atlases", [{}]) as Array)[0]
	_check("建筑图集 3 列 2 行", int(atlas.get("columns", 0)) == 3 and int(atlas.get("rows", 0)) == 2)
	_check("建筑图集 480×256", int(atlas.get("width", 0)) == 480 and int(atlas.get("height", 0)) == 256)
	var frames: Array = atlas.get("frames", [])
	_check("建筑帧数 6", frames.size() == 6, str(frames.size()))
	var ids := {}
	for f in frames:
		ids[String((f as Dictionary).get("id", ""))] = true
	_check("建筑帧 id 唯一", ids.size() == 6, str(ids.size()))
	_check("覆盖农舍/仓库/商店/工坊/储藏室/工作间",
		ids.has("building:house") and ids.has("building:warehouse") and ids.has("building:shop")
		and ids.has("building:workshop") and ids.has("building:storage") and ids.has("building:workroom"))
	var image := Image.new()
	_check("建筑图集可解码", image.load_png_from_buffer(FileAccess.get_file_as_bytes(BOUTPUT)) == OK)
	if image.get_width() > 0:
		var errors := AtlasManifest.validate(man, {String(atlas.get("file", "")): image})
		_check("建筑 manifest 校验通过", errors.is_empty(), str(errors))
	var sha := FileAccess.get_sha256(BOUTPUT)
	Executor.execute(BRECIPE)
	_check("建筑固定 seed 输出一致", FileAccess.get_sha256(BOUTPUT) == sha)
	_check("建筑输入哈希指向 buildings.json",
		String(((man.get("inputs", [{}]) as Array)[0] as Dictionary).get("path", "")) == "res://data/buildings.json")


func _test_item_icons() -> void:
	var cfg := ConfigLoader.load_recipe(IRECIPE)
	_check("物品图标配方通过校验", bool(cfg.get("ok", false)), str(cfg.get("errors", [])))
	var result := Executor.execute(IRECIPE)
	_check("物品图标执行成功", bool(result.get("ok", false)), str(result.get("errors", [])))
	if not bool(result.get("ok", false)):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(IMANIFEST))
	if typeof(parsed) != TYPE_DICTIONARY:
		_check("物品图标 manifest 可解析", false)
		return
	var man: Dictionary = parsed
	var atlas: Dictionary = (man.get("atlases", [{}]) as Array)[0]
	_check("物品图标 8 列 6 行", int(atlas.get("columns", 0)) == 8 and int(atlas.get("rows", 0)) == 6)
	_check("物品图标 256×192", int(atlas.get("width", 0)) == 256 and int(atlas.get("height", 0)) == 192)
	var frames: Array = atlas.get("frames", [])
	_check("物品图标 48 帧", frames.size() == 48, str(frames.size()))
	var frame_ids := {}
	var aliases := {}
	for f in frames:
		frame_ids[String((f as Dictionary).get("id", ""))] = true
		for a in (f as Dictionary).get("aliases", []):
			aliases[String(a)] = true
	_check("48 个格子帧 id 唯一", frame_ids.size() == 48, str(frame_ids.size()))
	var map_parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://art/item_icons.json"))
	var need := (map_parsed as Dictionary).keys() if typeof(map_parsed) == TYPE_DICTIONARY else []
	var missing := []
	for id in need:
		if not aliases.has(String(id)):
			missing.append(String(id))
	_check("44 个正式映射全部覆盖", missing.is_empty(), str(missing))
	var image := Image.new()
	_check("物品图标可解码", image.load_png_from_buffer(FileAccess.get_file_as_bytes(IOUTPUT)) == OK)
	if image.get_width() > 0:
		var errors := AtlasManifest.validate(man, {String(atlas.get("file", "")): image})
		_check("物品图标 manifest 校验通过", errors.is_empty(), str(errors))
	var sha := FileAccess.get_sha256(IOUTPUT)
	Executor.execute(IRECIPE)
	_check("物品图标固定 seed 输出一致", FileAccess.get_sha256(IOUTPUT) == sha)
	var paths := []
	for raw in man.get("inputs", []):
		paths.append(String((raw as Dictionary).get("path", "")))
	_check("图标输入含映射与正式作物图集",
		paths.has("res://art/item_icons.json") and paths.has("res://art/crops.png"), str(paths))


func _test_production_untouched() -> void:
	var before := FileAccess.get_sha256("res://art/crops.png")
	var before_icon := FileAccess.get_sha256("res://art/item_icons.png")
	Executor.execute(BRECIPE)
	Executor.execute(IRECIPE)
	_check("生成建筑/图标不改正式 crops", FileAccess.get_sha256("res://art/crops.png") == before)
	_check("生成建筑/图标不改正式 item_icons", FileAccess.get_sha256("res://art/item_icons.png") == before_icon)
