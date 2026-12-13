extends SceneTree

const ConfigLoader = preload("res://tools/art_generation/core/artgen_config_loader.gd")
const TerrainGenerator = preload("res://tools/art_generation/generators/terrain_atlas_generator.gd")
const BuildingGenerator = preload("res://tools/art_generation/generators/building_sprite_generator.gd")
const Registry = preload("res://tools/art_generation/core/artgen_generator_registry.gd")
const OutputValidator = preload("res://tools/art_generation/core/artgen_output_validator.gd")
const RunReport = preload("res://tools/art_generation/core/artgen_run_report.gd")

const PROFILE_PATH := "res://tools/art_generation/profiles/cozy_farm.json"
const RECIPE_PATH := "res://tools/art_generation/recipes/terrain_preview_default.json"

var _passed := 0
var _failed := 0


func _initialize() -> void:
	_test_default_recipe_generates_all_seasons()
	_test_generation_is_deterministic()
	_test_style_profile_changes_output()
	_test_output_stays_in_preview_root()
	_test_building_recipes_generate_transparent_previews()
	_test_registry_and_output_validation()
	_test_machine_readable_run_report()
	_test_crop_atlas_preview()
	_test_water_facility_previews()
	print("======== ARTGEN runner tests: %d passed / %d failed ========" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)


func _load_inputs() -> Dictionary:
	var profile_result: Dictionary = ConfigLoader.load_profile(PROFILE_PATH)
	var recipe_result: Dictionary = ConfigLoader.load_recipe(RECIPE_PATH)
	if not profile_result.get("ok", false) or not recipe_result.get("ok", false):
		return {"ok": false, "errors": [profile_result.get("errors", []), recipe_result.get("errors", [])]}
	return {"ok": true, "profile": profile_result["data"], "recipe": recipe_result["data"]}


func _test_default_recipe_generates_all_seasons() -> void:
	var inputs := _load_inputs()
	_check("profile and recipe validate", inputs["ok"], str(inputs.get("errors", [])))
	if not inputs["ok"]:
		return
	var result: Dictionary = TerrainGenerator.generate(inputs["profile"], inputs["recipe"])
	_check("terrain generation succeeds", result.get("ok", false), str(result.get("errors", [])))
	if not result.get("ok", false):
		return
	var outputs: Array = result.get("outputs", [])
	_check("four seasonal atlases are generated", outputs.size() == 4)
	for output in outputs:
		var absolute_path := ProjectSettings.globalize_path(String(output["path"]))
		var image := Image.new()
		var load_error := image.load(absolute_path)
		_check("generated PNG loads: " + String(output["filename"]), load_error == OK)
		if load_error == OK:
			_check("atlas dimensions are 256×128: " + String(output["filename"]), image.get_width() == 256 and image.get_height() == 128)
		_check("output has checksum: " + String(output["filename"]), not String(output.get("md5", "")).is_empty())
	_check("manifest is written", FileAccess.file_exists(ProjectSettings.globalize_path(String(result.get("manifest_path", "")))))


func _test_generation_is_deterministic() -> void:
	var inputs := _load_inputs()
	if not inputs["ok"]:
		_check("determinism inputs validate", false, str(inputs.get("errors", [])))
		return
	var first: Dictionary = TerrainGenerator.generate(inputs["profile"], inputs["recipe"])
	var second: Dictionary = TerrainGenerator.generate(inputs["profile"], inputs["recipe"])
	if not first.get("ok", false) or not second.get("ok", false):
		_check("repeat generation succeeds", false)
		return
	var first_outputs: Array = first["outputs"]
	var second_outputs: Array = second["outputs"]
	var hashes_match := first_outputs.size() == second_outputs.size()
	for index in mini(first_outputs.size(), second_outputs.size()):
		if first_outputs[index]["md5"] != second_outputs[index]["md5"]:
			hashes_match = false
	_check("same profile and seed produce identical output hashes", hashes_match)


func _test_style_profile_changes_output() -> void:
	var inputs := _load_inputs()
	if not inputs["ok"]:
		_check("style inputs validate", false, str(inputs.get("errors", [])))
		return
	var profile: Dictionary = inputs["profile"].duplicate(true)
	var recipe: Dictionary = inputs["recipe"].duplicate(true)
	var baseline: Dictionary = TerrainGenerator.generate(profile, recipe)
	profile["texture_density"] = 0.0
	profile["outline_mode"] = "none"
	var altered: Dictionary = TerrainGenerator.generate(profile, recipe)
	if not baseline.get("ok", false) or not altered.get("ok", false):
		_check("style variants generate successfully", false)
		return
	var baseline_outputs: Array = baseline["outputs"]
	var altered_outputs: Array = altered["outputs"]
	var changed := baseline_outputs.size() == altered_outputs.size()
	for index in mini(baseline_outputs.size(), altered_outputs.size()):
		if baseline_outputs[index]["md5"] == altered_outputs[index]["md5"]:
			changed = false
	_check("texture density and outline settings change generated pixels", changed)
	var manifest_path := ProjectSettings.globalize_path(String(altered["manifest_path"]))
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	_check("manifest records effective style settings", typeof(manifest) == TYPE_DICTIONARY and manifest.get("style", {}).get("texture_density", -1.0) == 0.0)


func _test_output_stays_in_preview_root() -> void:
	var inputs := _load_inputs()
	if not inputs["ok"]:
		return
	var result: Dictionary = TerrainGenerator.generate(inputs["profile"], inputs["recipe"])
	if not result.get("ok", false):
		_check("preview output generation succeeds", false, str(result.get("errors", [])))
		return
	for output in result.get("outputs", []):
		_check("output path remains in preview root", String(output["path"]).begins_with("res://artgen_preview/"))


func _check(label: String, condition: bool, detail: String = "") -> void:
	if condition:
		_passed += 1
		print("[PASS] ", label)
	else:
		_failed += 1
		printerr("[FAIL] ", label, " ", detail)


func _test_building_recipes_generate_transparent_previews() -> void:
	var recipe_paths := [
		"res://tools/art_generation/recipes/greenhouse_preview.json",
		"res://tools/art_generation/recipes/cellar_hatch_preview.json",
		"res://tools/art_generation/recipes/porch_preview.json"
	]
	var profile_result: Dictionary = ConfigLoader.load_profile(PROFILE_PATH)
	_check("building profile validates", profile_result.get("ok", false), str(profile_result.get("errors", [])))
	if not profile_result.get("ok", false):
		return
	var profile: Dictionary = profile_result["data"]
	for recipe_path in recipe_paths:
		var recipe_result: Dictionary = ConfigLoader.load_recipe(recipe_path)
		_check("building recipe validates: " + recipe_path.get_file(), recipe_result.get("ok", false), str(recipe_result.get("errors", [])))
		if not recipe_result.get("ok", false):
			continue
		var recipe: Dictionary = recipe_result["data"]
		var first: Dictionary = BuildingGenerator.generate(profile, recipe)
		var second: Dictionary = BuildingGenerator.generate(profile, recipe)
		_check("building generation succeeds: " + recipe_path.get_file(), first.get("ok", false), str(first.get("errors", [])))
		if not first.get("ok", false) or not second.get("ok", false):
			continue
		var output: Dictionary = first["outputs"][0]
		var repeat_output: Dictionary = second["outputs"][0]
		_check("building preview is 128×96: " + recipe_path.get_file(), output["width"] == 128 and output["height"] == 96)
		_check("building preview retains transparent background: " + recipe_path.get_file(), int(output.get("transparent_pixels", 0)) > 0)
		_check("building output is deterministic: " + recipe_path.get_file(), output["md5"] == repeat_output["md5"])
		var styled_profile: Dictionary = profile.duplicate(true)
		styled_profile["outline_mode"] = "none"
		styled_profile["contrast"] = "high"
		var styled: Dictionary = BuildingGenerator.generate(styled_profile, recipe)
		_check("building style variant generates: " + recipe_path.get_file(), styled.get("ok", false), str(styled.get("errors", [])))
		if styled.get("ok", false):
			_check("building profile style changes pixels: " + recipe_path.get_file(), styled["outputs"][0]["md5"] != output["md5"])
		_check("building preview remains isolated: " + recipe_path.get_file(), String(output["path"]).begins_with("res://artgen_preview/"))
		var absolute_path := ProjectSettings.globalize_path(String(output["path"]))
		var image := Image.new()
		var load_error := image.load(absolute_path)
		_check("building PNG loads: " + recipe_path.get_file(), load_error == OK)
		var manifest_path := ProjectSettings.globalize_path(String(first.get("manifest_path", "")))
		_check("building manifest exists: " + recipe_path.get_file(), FileAccess.file_exists(manifest_path))



func _test_registry_and_output_validation() -> void:
	var ids := Registry.get_generator_ids()
	_check("registry exposes all allowlisted generators", ids == ["building_sprite", "crop_atlas", "terrain_atlas", "water_facility"])
	var inputs := _load_inputs()
	if not inputs.get("ok", false):
		_check("registry validation inputs load", false, str(inputs.get("errors", [])))
		return
	var generated: Dictionary = Registry.generate(inputs["profile"], inputs["recipe"])
	_check("registry dispatches registered generator", generated.get("ok", false), str(generated.get("errors", [])))
	if not generated.get("ok", false):
		return
	var errors: Array[String] = OutputValidator.validate(generated, inputs["recipe"])
	_check("shared output validator accepts valid generated PNGs", errors.is_empty(), str(errors))
	var tampered: Dictionary = generated.duplicate(true)
	tampered["outputs"][0]["md5"] = "invalid-checksum"
	var tampered_errors: Array[String] = OutputValidator.validate(tampered, inputs["recipe"])
	_check("shared output validator rejects checksum mismatch", not tampered_errors.is_empty())
	var unknown_recipe: Dictionary = inputs["recipe"].duplicate(true)
	unknown_recipe["generator_id"] = "unknown_generator"
	var rejected: Dictionary = Registry.generate(inputs["profile"], unknown_recipe)
	_check("registry rejects unknown generator IDs", not rejected.get("ok", false))
	var version_recipe: Dictionary = inputs["recipe"].duplicate(true)
	version_recipe["generator_version"] = "99.0.0"
	var version_rejected: Dictionary = Registry.generate(inputs["profile"], version_recipe)
	_check("registry rejects incompatible generator versions", not version_rejected.get("ok", false))


func _test_machine_readable_run_report() -> void:
	var inputs := _load_inputs()
	if not inputs.get("ok", false):
		_check("report inputs load", false, str(inputs.get("errors", [])))
		return
	var generated: Dictionary = Registry.generate(inputs["profile"], inputs["recipe"])
	if not generated.get("ok", false):
		_check("report generation succeeds", false, str(generated.get("errors", [])))
		return
	var validation_errors: Array[String] = OutputValidator.validate(generated, inputs["recipe"])
	var report_result: Dictionary = RunReport.write_report(inputs["recipe"], inputs["profile"], generated, validation_errors, 17)
	_check("machine-readable report writes", report_result.get("ok", false), str(report_result.get("errors", [])))
	if not report_result.get("ok", false):
		return
	var report_path := ProjectSettings.globalize_path(String(report_result["path"]))
	_check("machine-readable report exists", FileAccess.file_exists(report_path))
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(report_path))
	_check("machine-readable report is valid JSON", typeof(parsed) == TYPE_DICTIONARY)
	if typeof(parsed) == TYPE_DICTIONARY:
		_check("report records successful status and seed", parsed.get("status") == "success" and parsed.get("seed") == inputs["recipe"]["seed"])
		_check("report records output checksums", parsed.get("outputs", []).size() == 4 and not String(parsed["outputs"][0].get("md5", "")).is_empty())

func _test_crop_atlas_preview() -> void:
	var profile_result: Dictionary = ConfigLoader.load_profile(PROFILE_PATH)
	var recipe_result: Dictionary = ConfigLoader.load_recipe("res://tools/art_generation/recipes/crop_preview_default.json")
	_check("crop profile and recipe validate", profile_result.get("ok", false) and recipe_result.get("ok", false))
	if not profile_result.get("ok", false) or not recipe_result.get("ok", false):
		return
	var profile: Dictionary = profile_result["data"]
	var recipe: Dictionary = recipe_result["data"]
	var generated: Dictionary = Registry.generate(profile, recipe)
	_check("crop atlas generator succeeds", generated.get("ok", false), str(generated.get("errors", [])))
	if not generated.get("ok", false):
		return
	var errors: Array[String] = OutputValidator.validate(generated, recipe)
	_check("crop atlas passes shared output validation", errors.is_empty(), str(errors))
	var output: Dictionary = generated["outputs"][0]
	_check("crop atlas dimensions are 256×192", output["width"] == 256 and output["height"] == 192)
	var absolute := ProjectSettings.globalize_path(String(output["path"]))
	var image := Image.new()
	var load_error := image.load(absolute)
	_check("crop atlas PNG loads", load_error == OK)
	if load_error == OK:
		_check("crop atlas uses transparent sowing row", image.get_pixel(16, 16).a < 0.01)
	var repeat: Dictionary = Registry.generate(profile, recipe)
	_check("crop atlas is deterministic", repeat.get("ok", false) and repeat["outputs"][0]["md5"] == output["md5"])
	var production := "res://art/crops.png"
	_check("crop preview remains isolated from production path", String(output["path"]).begins_with("res://artgen_preview/") and String(output["path"]) != "res://art/crops.png")


func _test_water_facility_previews() -> void:
	var profile_result: Dictionary = ConfigLoader.load_profile(PROFILE_PATH)
	var recipe_result: Dictionary = ConfigLoader.load_recipe("res://tools/art_generation/recipes/water_facility_preview.json")
	_check("water facility profile and recipe validate", profile_result.get("ok", false) and recipe_result.get("ok", false), str([profile_result.get("errors", []), recipe_result.get("errors", [])]))
	if not profile_result.get("ok", false) or not recipe_result.get("ok", false):
		return
	var profile: Dictionary = profile_result["data"]
	var recipe: Dictionary = recipe_result["data"]
	var first: Dictionary = Registry.generate(profile, recipe)
	_check("water facility generator succeeds", first.get("ok", false), str(first.get("errors", [])))
	if not first.get("ok", false):
		return
	var second: Dictionary = Registry.generate(profile, recipe)
	_check("water facility output passes shared validation", OutputValidator.validate(first, recipe).is_empty())
	var expected_ids := ["water_pump", "water_tank", "water_sprinkler", "water_pipe", "water_valve"]
	var outputs: Array = first.get("outputs", [])
	_check("five water facility previews are generated", outputs.size() == 5)
	if outputs.size() != 5:
		return
	var repeat_outputs: Array = second.get("outputs", [])
	for index in outputs.size():
		var output: Dictionary = outputs[index]
		var expected_size := 64 if expected_ids[index] == "water_tank" else 32
		_check("water facility identity is correct: " + expected_ids[index], output.get("facility_id") == expected_ids[index] and output.get("definition_id") == expected_ids[index])
		_check("water facility dimensions match footprint: " + expected_ids[index], output.get("width") == expected_size and output.get("height") == expected_size)
		var expected_footprint := 2 if expected_ids[index] == "water_tank" else 1
		var footprint: Dictionary = output.get("footprint", {})
		_check("water facility manifest records footprint: " + expected_ids[index], footprint.get("width") == expected_footprint and footprint.get("height") == expected_footprint)
		_check("water facility manifest records rotation policy: " + expected_ids[index], String(output.get("rotation_policy", "")) in ["free", "none"])
		_check("water facility retains transparent pixels: " + expected_ids[index], int(output.get("transparent_pixels", 0)) > 0)
		_check("water facility output is isolated: " + expected_ids[index], String(output.get("path", "")).begins_with("res://artgen_preview/"))
		var absolute_path := ProjectSettings.globalize_path(String(output.get("path", "")))
		var image := Image.new()
		_check("water facility PNG loads: " + expected_ids[index], image.load(absolute_path) == OK)
		if index < repeat_outputs.size():
			_check("water facility output is deterministic: " + expected_ids[index], output.get("md5") == repeat_outputs[index].get("md5"))
	var manifest_path := ProjectSettings.globalize_path(String(first.get("manifest_path", "")))
	_check("water facility manifest exists", FileAccess.file_exists(manifest_path))
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(manifest_path)) if FileAccess.file_exists(manifest_path) else null
	_check("water facility manifest records all five facilities", typeof(manifest) == TYPE_DICTIONARY and manifest.get("facility_ids", []).size() == 5)
	_check("water facility manifest records footprint metadata", typeof(manifest) == TYPE_DICTIONARY and manifest.get("facility_metadata", {}).size() == 5)
	var unsafe_filename_recipe: Dictionary = recipe.duplicate(true)
	var unsafe_outputs: Array = unsafe_filename_recipe.get("outputs", []).duplicate()
	unsafe_outputs[0] = "../water_pump.png"
	unsafe_filename_recipe["outputs"] = unsafe_outputs
	var unsafe_filename_result: Dictionary = Registry.generate(profile, unsafe_filename_recipe)
	_check("water facility generator rejects unsafe output filename", not unsafe_filename_result.get("ok", false))
	var unsafe_recipe: Dictionary = recipe.duplicate(true)
	unsafe_recipe["output_root"] = "res://art/"
	var unsafe_result: Dictionary = Registry.generate(profile, unsafe_recipe)
	_check("water facility generator rejects production output path", not unsafe_result.get("ok", false))
