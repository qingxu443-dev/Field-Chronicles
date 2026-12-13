extends SceneTree

const ConfigLoader = preload("res://tools/art_generation/core/artgen_config_loader.gd")

var _passed := 0
var _failed := 0


func _initialize() -> void:
	_test_valid_profile_and_recipe()
	_test_profile_rejects_unknown_fields()
	_test_profile_rejects_invalid_palette()
	_test_recipe_rejects_unsafe_output_root()
	_test_recipe_rejects_duplicate_outputs()
	_test_recipe_rejects_unfixed_seed()
	_test_json_numbers_accept_integers()
	_test_json_numbers_reject_fractions()
	_test_preview_root_accepts_res_protocol()
	_test_preview_root_rejects_unsafe_variants()
	print("======== ARTGEN config tests: %d passed / %d failed ========" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)


func _test_valid_profile_and_recipe() -> void:
	var profile := ConfigLoader.load_profile("res://tools/art_generation/profiles/cozy_farm.json")
	_check("valid profile loads", profile["ok"], str(profile["errors"]))
	var recipe := ConfigLoader.load_recipe("res://tools/art_generation/recipes/terrain_preview_default.json")
	_check("valid recipe loads", recipe["ok"], str(recipe["errors"]))
	if profile["ok"] and recipe["ok"]:
		_check("recipe references the loaded profile", recipe["data"]["profile_id"] == profile["data"]["profile_id"])


func _test_profile_rejects_unknown_fields() -> void:
	var result := ConfigLoader.load_profile("res://tools/art_generation/profiles/cozy_farm.json")
	var data: Dictionary = result["data"].duplicate(true)
	data["unexpected_override"] = true
	_check("profile rejects unknown fields", not ConfigLoader.validate_profile(data).is_empty())


func _test_profile_rejects_invalid_palette() -> void:
	var result := ConfigLoader.load_profile("res://tools/art_generation/profiles/cozy_farm.json")
	var data: Dictionary = result["data"].duplicate(true)
	data["palette"]["grass"] = "green"
	_check("profile rejects invalid HEX colors", not ConfigLoader.validate_profile(data).is_empty())


func _test_recipe_rejects_unsafe_output_root() -> void:
	var result := ConfigLoader.load_recipe("res://tools/art_generation/recipes/terrain_preview_default.json")
	var data: Dictionary = result["data"].duplicate(true)
	data["output_root"] = "res://art/terrain"
	_check("recipe cannot target production art directory", not ConfigLoader.validate_recipe(data).is_empty())
	data["output_root"] = "res://artgen_preview/../../art"
	_check("recipe cannot escape preview directory", not ConfigLoader.validate_recipe(data).is_empty())


func _test_recipe_rejects_duplicate_outputs() -> void:
	var result := ConfigLoader.load_recipe("res://tools/art_generation/recipes/terrain_preview_default.json")
	var data: Dictionary = result["data"].duplicate(true)
	data["outputs"].append(data["outputs"][0])
	_check("recipe rejects duplicate output filenames", not ConfigLoader.validate_recipe(data).is_empty())


func _test_recipe_rejects_unfixed_seed() -> void:
	var result := ConfigLoader.load_recipe("res://tools/art_generation/recipes/terrain_preview_default.json")
	var data: Dictionary = result["data"].duplicate(true)
	data["seed"] = -1
	_check("recipe rejects negative seed", not ConfigLoader.validate_recipe(data).is_empty())


func _test_json_numbers_accept_integers() -> void:
	# JSON.parse_string() 把 1 解析成 1.0；这不是配置类型错误。
	var data := {"schema_version": 1.0, "profile_version": 3.0, "base_tile_px": 16.0,
		"large_object_cell_px": 32.0, "shading_steps": 3.0, "pixel_cluster_scale": 1.0,
		"texture_density": 0.35, "profile_id": "cozy_farm", "palette": {},
		"outline_mode": "soft_dark", "contrast": "medium",
		"seasonal_palette_overrides": {}, "deterministic_seed_policy": "fixed_required"}
	var errors := ConfigLoader.validate_profile(data)
	var has_integer_error := false
	for e in errors:
		if String(e).contains("must be an integer"):
			has_integer_error = true
	_check("JSON 整数不被误判为类型错误", not has_integer_error, str(errors))


func _test_json_numbers_reject_fractions() -> void:
	var data := {"schema_version": 1.5}
	var errors := ConfigLoader.validate_recipe(data)
	var rejected := false
	for e in errors:
		if String(e).contains("schema_version must be an integer"):
			rejected = true
	_check("JSON 小数仍被整数校验拒绝", rejected, str(errors))


func _test_preview_root_accepts_res_protocol() -> void:
	var result := ConfigLoader.load_recipe("res://tools/art_generation/recipes/terrain_preview_default.json")
	_check("合法 res://artgen_preview 路径通过", result["ok"], str(result["errors"]))
	var nested := {"output_root": "res://artgen_preview/terrain"}
	var errors := ConfigLoader.validate_recipe(_minimal_recipe(nested))
	_check("预览子目录通过", errors.is_empty(), str(errors))


func _test_preview_root_rejects_unsafe_variants() -> void:
	for root in ["res://art", "res://artgen_preview/../art", "res://artgen_preview//x",
			"res://artgen_preview\\x", "user://artgen_preview"]:
		var errors := ConfigLoader.validate_recipe(_minimal_recipe({"output_root": root}))
		_check("拒绝危险输出根：%s" % root, not errors.is_empty(), str(errors))


func _minimal_recipe(overrides: Dictionary) -> Dictionary:
	var data := {
		"schema_version": 1,
		"recipe_id": "terrain_preview_default",
		"recipe_version": 1,
		"generator_id": "terrain_swatch",
		"generator_version": "1.0.0",
		"profile_id": "cozy_farm",
		"seed": 12345,
		"output_root": "res://artgen_preview",
		"parameters": {},
		"outputs": ["preview.png"],
	}
	for k in overrides.keys():
		data[k] = overrides[k]
	return data


func _check(label: String, condition: bool, detail: String = "") -> void:
	if condition:
		_passed += 1
		print("[PASS] ", label)
	else:
		_failed += 1
		printerr("[FAIL] ", label, " ", detail)
