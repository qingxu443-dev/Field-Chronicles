extends SceneTree

const ConfigLoader = preload("res://tools/art_generation/core/artgen_config_loader.gd")
const ProfileModel = preload("res://tools/art_generation/core/artgen_profile.gd")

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
	_test_typed_profile_accessors_and_seasonal_palette()
	_test_profile_schema_migration_policy()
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



func _test_typed_profile_accessors_and_seasonal_palette() -> void:
	var loaded := ConfigLoader.load_profile("res://tools/art_generation/profiles/cozy_farm.json")
	if not loaded.get("ok", false):
		_check("typed profile fixture loads", false, str(loaded.get("errors", [])))
		return
	var result: Dictionary = ProfileModel.create(loaded["data"])
	_check("typed profile model creates from validated data", result.get("ok", false), str(result.get("errors", [])))
	if not result.get("ok", false):
		return
	var profile = result["profile"]
	_check("typed profile exposes stable identity", profile.get_profile_id() == "cozy_farm" and profile.get_profile_version() == 1)
	_check("typed profile exposes tile dimensions", profile.get_base_tile_px() == 32 and profile.get_large_object_cell_px() == 64)
	_check("typed profile resolves seasonal palette overrides", profile.get_palette_color("grass", Color.WHITE, "winter").to_html(false) == Color("#A7B4A6").to_html(false))
	_check("typed profile exposes shared style settings", profile.get_style().get("outline_mode") == "soft_dark" and profile.get_style().get("texture_density") == 0.35)
	_check("typed profile manifest data includes schema", profile.to_manifest_data().get("schema_version") == 1)


func _test_profile_schema_migration_policy() -> void:
	var policy: Dictionary = ProfileModel.migration_policy()
	_check("profile schema v1 is explicitly supported", policy.get("supported_schema_versions", []) == [1])
	_check("profile schema migration is never silent", policy.get("automatic_migration") == false)
	var loaded := ConfigLoader.load_profile("res://tools/art_generation/profiles/cozy_farm.json")
	var data: Dictionary = loaded["data"].duplicate(true)
	data["schema_version"] = 2
	_check("unsupported future profile schema is rejected", not ConfigLoader.validate_profile(data).is_empty())
