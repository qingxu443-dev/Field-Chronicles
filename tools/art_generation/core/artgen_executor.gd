extends RefCounted
## ARTGEN P1.2-P1.4 执行器：加载校验 → 解析白名单生成器 → 固定 Seed 生成
## → 原子写入 res://artgen_preview/ → 验证 PNG → 写 GenerationReport。
## 永不写 res://art/，不替换运行时贴图，不执行配置中的任意脚本。

const ConfigLoader = preload("res://tools/art_generation/core/artgen_config_loader.gd")
const Registry = preload("res://tools/art_generation/core/generator_registry.gd")
const AtlasManifest = preload("res://tools/art_generation/core/atlas_manifest.gd")
const PROFILE_DIR := "res://tools/art_generation/profiles"
const REPORT_NAME := "generation_report.json"
const MANIFEST_NAME := "atlas_manifest.json"
const SCHEMA_VERSION := 1


static func execute(recipe_path: String, profile_path: String = "") -> Dictionary:
	var errors: Array = []
	var recipe_res := ConfigLoader.load_recipe(recipe_path)
	if not bool(recipe_res.get("ok", false)):
		return _fail("recipe_invalid", recipe_res.get("errors", []), recipe_path)
	var recipe: Dictionary = recipe_res.get("data", {}) as Dictionary
	var pid := String(recipe.get("profile_id", ""))
	var ppath := profile_path
	if ppath == "":
		ppath = "%s/%s.json" % [PROFILE_DIR, pid]
	var profile_res := ConfigLoader.load_profile(ppath)
	if not bool(profile_res.get("ok", false)):
		return _fail("profile_invalid", profile_res.get("errors", []), ppath)
	var profile: Dictionary = profile_res.get("data", {}) as Dictionary
	if String(profile.get("profile_id", "")) != pid:
		errors.append("Recipe profile_id %s does not match loaded profile %s." % [pid, String(profile.get("profile_id", ""))])
	var gen := Registry.resolve(String(recipe.get("generator_id", "")),
		String(recipe.get("generator_version", "")))
	if not bool(gen.get("ok", false)):
		errors.append(String(gen.get("message", "generator resolve failed")))
	if not errors.is_empty():
		return _fail("cross_reference_invalid", errors, recipe_path)

	var output_root := String(recipe.get("output_root", ""))
	var global_root := ProjectSettings.globalize_path(output_root)
	if not _ensure_dir(global_root):
		return _fail("output_root_unwritable", ["无法创建预览目录：%s" % output_root], recipe_path)

	var gen_script: GDScript = gen.get("script") as GDScript
	var gen_result: Dictionary = gen_script.new().generate(recipe, profile)
	if not bool(gen_result.get("ok", false)):
		return _fail("generation_failed", gen_result.get("errors", []), recipe_path)
	var images: Dictionary = gen_result.get("images", {}) as Dictionary
	var outputs: Array = recipe.get("outputs", []) as Array
	if images.size() != outputs.size():
		return _fail("output_count_mismatch",
			["生成器返回 %d 张图，配置要求 %d 张" % [images.size(), outputs.size()]], recipe_path)

	var expected_w := int(gen_result.get("width", 0))
	var expected_h := int(gen_result.get("height", 0))
	var report_outputs: Array = []
	for raw_name in outputs:
		var name := String(raw_name)
		var image: Image = images.get(name)
		if image == null:
			errors.append("缺少生成图像：%s" % name)
			continue
		if expected_w > 0 and (image.get_width() != expected_w or image.get_height() != expected_h):
			errors.append("%s 尺寸 %dx%d，预期 %dx%d" % [name, image.get_width(), image.get_height(), expected_w, expected_h])
			continue
		var global_path := global_root.path_join(name)
		var ok := _write_atomic(image, global_path)
		if not ok:
			errors.append("写入失败：%s" % global_path)
			continue
		var check := validate_png(global_path, expected_w, expected_h)
		if not bool(check.get("ok", false)):
			errors.append("%s 校验失败：%s" % [name, check.get("message", "")])
			continue
		report_outputs.append({
			"file": name,
			"path": output_root.path_join(name),
			"width": image.get_width(),
			"height": image.get_height(),
			"bytes": int(check.get("bytes", 0)),
			"sha256": String(check.get("sha256", "")),
		})
	if not errors.is_empty():
		return _fail("output_invalid", errors, recipe_path)

	var manifest: Dictionary = gen_result.get("manifest", {}) as Dictionary
	var manifest_info: Dictionary = {}
	if not manifest.is_empty():
		var manifest_errors := AtlasManifest.validate(manifest, images)
		if not manifest_errors.is_empty():
			return _fail("manifest_invalid", manifest_errors, recipe_path)
		for raw_atlas in manifest.get("atlases", []):
			if typeof(raw_atlas) == TYPE_DICTIONARY:
				var atlas: Dictionary = raw_atlas
				var f := String(atlas.get("file", ""))
				atlas["sha256"] = FileAccess.get_sha256(global_root.path_join(f))
		manifest["generated_at_unix"] = int(Time.get_unix_time_from_system())
		var manifest_path := global_root.path_join(MANIFEST_NAME)
		if not _write_text_atomic(manifest_path, JSON.stringify(manifest, "  ")):
			return _fail("manifest_write_failed", ["无法写入 %s" % manifest_path], recipe_path)
		manifest_info = {
			"path": output_root.path_join(MANIFEST_NAME),
			"sha256": FileAccess.get_sha256(manifest_path),
			"frame_count": AtlasManifest.frame_count(manifest),
		}

	var report := {
		"schema_version": SCHEMA_VERSION,
		"status": "ok",
		"recipe_id": String(recipe.get("recipe_id", "")),
		"recipe_version": int(recipe.get("recipe_version", 0)),
		"generator_id": String(recipe.get("generator_id", "")),
		"generator_version": String(recipe.get("generator_version", "")),
		"profile_id": pid,
		"profile_version": int(profile.get("profile_version", 0)),
		"seed": int(recipe.get("seed", -1)),
		"output_root": output_root,
		"outputs": report_outputs,
		"generated_at_unix": int(Time.get_unix_time_from_system()),
		"note": "预览生成报告，不代表正式美术验收；未写入 res://art/。",
	}
	if not manifest_info.is_empty():
		report["manifest"] = manifest_info
	var report_path := global_root.path_join(REPORT_NAME)
	var report_text := JSON.stringify(report, "  ")
	var tmp := report_path + ".tmp"
	if not _write_text(tmp, report_text):
		return _fail("report_write_failed", ["无法写入临时报告：%s" % tmp], recipe_path)
	if FileAccess.file_exists(report_path):
		DirAccess.remove_absolute(report_path)
	var err := DirAccess.rename_absolute(tmp, report_path)
	if err != OK:
		return _fail("report_write_failed", ["报告重命名失败：%s" % error_string(err)], recipe_path)
	report["report_path"] = output_root.path_join(REPORT_NAME)
	return {"ok": true, "report": report, "errors": []}


## 校验 PNG：文件存在、非空、PNG 签名、可解码、尺寸匹配。
static func validate_png(global_path: String, expected_w: int = 0, expected_h: int = 0) -> Dictionary:
	if not FileAccess.file_exists(global_path):
		return {"ok": false, "message": "文件不存在"}
	var f := FileAccess.open(global_path, FileAccess.READ)
	if f == null:
		return {"ok": false, "message": "文件打不开"}
	var bytes := f.get_buffer(8)
	var size := f.get_length()
	f.close()
	if bytes.size() != 8 or bytes[0] != 0x89 or bytes[1] != 0x50 or bytes[2] != 0x4E or bytes[3] != 0x47:
		return {"ok": false, "message": "PNG 签名错误"}
	var img := Image.new()
	if img.load(global_path) != OK:
		return {"ok": false, "message": "PNG 解码失败"}
	if expected_w > 0 and img.get_width() != expected_w:
		return {"ok": false, "message": "宽度 %d != %d" % [img.get_width(), expected_w]}
	if expected_h > 0 and img.get_height() != expected_h:
		return {"ok": false, "message": "高度 %d != %d" % [img.get_height(), expected_h]}
	return {"ok": true, "bytes": size, "width": img.get_width(), "height": img.get_height(),
		"sha256": FileAccess.get_sha256(global_path)}


static func _ensure_dir(path: String) -> bool:
	if DirAccess.dir_exists_absolute(path):
		return true
	return DirAccess.make_dir_recursive_absolute(path) == OK


static func _write_atomic(image: Image, global_path: String) -> bool:
	var tmp := global_path + ".tmp.png"
	var err := image.save_png(tmp)
	if err != OK:
		return false
	if FileAccess.file_exists(global_path):
		DirAccess.remove_absolute(global_path)
	return DirAccess.rename_absolute(tmp, global_path) == OK


static func _write_text_atomic(path: String, text: String) -> bool:
	var tmp := path + ".tmp"
	if not _write_text(tmp, text):
		return false
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	return DirAccess.rename_absolute(tmp, path) == OK


static func _write_text(path: String, text: String) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	return true


static func _fail(code: String, errors: Variant, path: String) -> Dictionary:
	var out: Array = []
	if errors is Array:
		out.assign(errors)
	elif typeof(errors) == TYPE_STRING:
		out.append(String(errors))
	return {"ok": false, "error": code, "errors": out, "recipe_path": path}
