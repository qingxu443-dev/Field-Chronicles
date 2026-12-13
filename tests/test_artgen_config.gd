extends SceneTree

const ConfigLoader = preload("res://tools/art_generation/core/artgen_config_loader.gd")

var _passed := 0
var _failed := 0


func _initialize() -> void:
	_test_valid_profile_and_recipe()
	_test_profile_rejects_unknown_fields()
	_test_profile_rejects_invalid_palette()
	_test_integer_validation_accepts_integral_json_numbers()
	_test_recipe_rejects_unsafe_output_root()
	_test_recipe_rejects_duplicate_outputs()
	_test_recipe_rejects_unfixed_seed()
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


func _test_integer_validation_accepts_integral_json_numbers() -> void:
	var profile := ConfigLoader.load_profile("res://tools/art_generation/profiles/cozy_farm.json")
	var data: Dictionary = profile["data"].duplicate(true)
	for key in ["schema_version", "profile_version", "base_tile_px", "large_object_cell_px", "shading_steps", "pixel_cluster_scale"]:
		data[key] = float(data[key])
	_check("integral JSON numbers are accepted", ConfigLoader.validate_profile(data).is_empty())
	data["base_tile_px"] = 32.5
	_check("fractional numbers are rejected for integer fields", not ConfigLoader.validate_profile(data).is_empty())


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


func _check(label: String, condition: bool, detail: String = "") -> void:
	if condition:
		_passed += 1
		print("[PASS] ", label)
	else:
		_failed += 1
		printerr("[FAIL] ", label, " ", detail)
