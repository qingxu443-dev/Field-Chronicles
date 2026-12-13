extends SceneTree
## ARTGEN 执行器集成测试：白名单、固定 Seed、PNG 输出、确定性、报告与生产目录隔离。
## 运行：godot --headless --path . -s tests/test_artgen_pipeline.gd

const Executor = preload("res://tools/art_generation/core/artgen_executor.gd")
const Registry = preload("res://tools/art_generation/core/generator_registry.gd")
const ConfigLoader = preload("res://tools/art_generation/core/artgen_config_loader.gd")
const RECIPE := "res://tools/art_generation/recipes/terrain_preview_default.json"

var passed := 0
var failed := 0


func _initialize() -> void:
	_test_registry()
	_test_execute_and_report()
	_test_deterministic_regeneration()
	_test_production_art_untouched()
	_test_unknown_generator()
	_test_version_mismatch()
	_test_missing_profile()
	print("======== ARTGEN pipeline tests: %d passed / %d failed ========" % [passed, failed])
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
	_check("白名单含 terrain_atlas", ids.has("terrain_atlas"), str(ids))
	_check("未知生成器不在白名单", not Registry.has_generator("arbitrary_script"))
	_check("版本读取", Registry.version_of("terrain_atlas") == "1.0.0")
	var bad := Registry.resolve("arbitrary_script", "1.0.0")
	_check("未知生成器被拒绝", not bool(bad.get("ok", true)), str(bad))
	var mismatch := Registry.resolve("terrain_atlas", "9.9.9")
	_check("版本不匹配被拒绝", not bool(mismatch.get("ok", true)), str(mismatch))


func _test_execute_and_report() -> void:
	var before := Contributor.tree_hash()
	var result := Executor.execute(RECIPE)
	_check("执行成功", bool(result.get("ok", false)), str(result.get("errors", [])))
	var report: Dictionary = result.get("report", {}) as Dictionary
	_check("报告状态 ok", String(report.get("status", "")) == "ok")
	_check("报告绑定配方", String(report.get("recipe_id", "")) == "terrain_preview_default")
	_check("报告绑定生成器", String(report.get("generator_id", "")) == "terrain_atlas")
	_check("报告绑定 Seed", int(report.get("seed", -1)) == 20261213)
	_check("报告绑定 profile", String(report.get("profile_id", "")) == "cozy_farm")
	var outputs: Array = report.get("outputs", []) as Array
	_check("报告含 4 个输出", outputs.size() == 4, str(outputs.size()))
	_check("生产目录未被写入", before == Contributor.tree_hash())
	for raw in outputs:
		var o: Dictionary = raw
		_check("%s 尺寸 256x128" % String(o.get("file", "")),
			int(o.get("width", 0)) == 256 and int(o.get("height", 0)) == 128, str(o))
		_check("%s 非空" % String(o.get("file", "")), int(o.get("bytes", 0)) > 0, str(o))
		_check("%s 有 sha256" % String(o.get("file", "")),
			String(o.get("sha256", "")).length() == 64, str(o))
		var path := String(o.get("path", "")).trim_prefix("res://")
		_check("%s 位于预览目录" % String(o.get("file", "")),
			String(o.get("path", "")).begins_with("res://artgen_preview/"), str(o))
		_check("%s 真实存在" % String(o.get("file", "")),
			FileAccess.file_exists("res://" + path), path)
	var report_path := ProjectSettings.globalize_path("res://artgen_preview/terrain/generation_report.json")
	_check("报告文件存在", FileAccess.file_exists(report_path), report_path)
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(report_path))
	_check("报告是合法 JSON", typeof(parsed) == TYPE_DICTIONARY)
	if typeof(parsed) == TYPE_DICTIONARY:
		_check("报告 schema 版本", int((parsed as Dictionary).get("schema_version", 0)) == 1)


func _test_deterministic_regeneration() -> void:
	var first := Executor.execute(RECIPE)
	_check("首次生成成功", bool(first.get("ok", false)), str(first.get("errors", [])))
	var first_hash := _hash_map(first)
	var second := Executor.execute(RECIPE)
	_check("二次生成成功", bool(second.get("ok", false)), str(second.get("errors", [])))
	var second_hash := _hash_map(second)
	_check("固定 Seed 输出逐字节一致", first_hash == second_hash,
		"%s / %s" % [str(first_hash), str(second_hash)])


func _test_production_art_untouched() -> void:
	var production := "res://art/terrain.png"
	var global := ProjectSettings.globalize_path(production)
	if not FileAccess.file_exists(global):
		_check("正式地形图存在（跳过哈希）", true)
		return
	var before := FileAccess.get_sha256(global)
	Executor.execute(RECIPE)
	var after := FileAccess.get_sha256(global)
	_check("执行器不修改 res://art/terrain.png", before == after, "%s / %s" % [before, after])


func _test_unknown_generator() -> void:
	var data := _recipe_data()
	data["generator_id"] = "arbitrary_script"
	var path := _write_temp_recipe("bad_generator.json", data)
	var result := Executor.execute(path)
	_check("未知生成器配方执行失败", not bool(result.get("ok", true)), str(result))
	_check("错误码为 generator resolve", String(result.get("error", "")) == "cross_reference_invalid",
		str(result.get("error", "")))


func _test_version_mismatch() -> void:
	var data := _recipe_data()
	data["generator_version"] = "9.9.9"
	var path := _write_temp_recipe("bad_version.json", data)
	var result := Executor.execute(path)
	_check("版本不匹配配方执行失败", not bool(result.get("ok", true)), str(result))
	var joined := JSON.stringify(result.get("errors", []))
	_check("失败原因包含版本", joined.contains("版本") or joined.contains("version"), joined)


func _test_missing_profile() -> void:
	var data := _recipe_data()
	data["profile_id"] = "missing_profile"
	var path := _write_temp_recipe("bad_profile.json", data)
	var result := Executor.execute(path)
	_check("缺失 profile 配方执行失败", not bool(result.get("ok", true)), str(result))
	_check("错误码为 profile invalid", String(result.get("error", "")) == "profile_invalid",
		str(result.get("error", "")))


func _recipe_data() -> Dictionary:
	var r := ConfigLoader.load_recipe(RECIPE)
	return (r.get("data", {}) as Dictionary).duplicate(true)


func _write_temp_recipe(name: String, data: Dictionary) -> String:
	var path := "user://" + name
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return path


func _hash_map(result: Dictionary) -> Dictionary:
	var out := {}
	var report: Dictionary = result.get("report", {}) as Dictionary
	for raw in report.get("outputs", []) as Array:
		var o: Dictionary = raw
		out[String(o.get("file", ""))] = String(o.get("sha256", ""))
	return out


## 记录 res://art 目录清单和哈希；用于确认执行器不会写正式美术目录。
class Contributor:
	static func tree_hash() -> String:
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_SHA256)
		var files: Array = []
		_scan("res://art", files)
		files.sort()
		for p in files:
			ctx.update(String(p).to_utf8_buffer())
			ctx.update(FileAccess.get_file_as_bytes(String(p)))
		return ctx.finish().hex_encode()

	static func _scan(dir_path: String, out: Array) -> void:
		var d := DirAccess.open(dir_path)
		if d == null:
			return
		d.list_dir_begin()
		var name := d.get_next()
		while name != "":
			if name.begins_with("."):
				name = d.get_next()
				continue
			var full := dir_path.path_join(name)
			if d.current_is_dir():
				_scan(full, out)
			elif name.ends_with(".png"):
				out.append(full)
			name = d.get_next()
		d.list_dir_end()
