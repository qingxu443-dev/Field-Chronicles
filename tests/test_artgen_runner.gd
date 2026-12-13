extends SceneTree

const ConfigLoader = preload("res://tools/art_generation/core/artgen_config_loader.gd")
const TerrainGenerator = preload("res://tools/art_generation/generators/terrain_atlas_generator.gd")
const BuildingGenerator = preload("res://tools/art_generation/generators/building_sprite_generator.gd")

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
