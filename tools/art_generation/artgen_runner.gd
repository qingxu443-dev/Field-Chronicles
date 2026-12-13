extends SceneTree
## Executes validated ARTGEN recipes. Only registered generator IDs are callable.
## Usage: godot --headless --path . -s tools/art_generation/artgen_runner.gd
##        godot --headless --path . -s tools/art_generation/artgen_runner.gd -- --recipe res://path/to/recipe.json

const ConfigLoader = preload("res://tools/art_generation/core/artgen_config_loader.gd")
const TerrainGenerator = preload("res://tools/art_generation/generators/terrain_atlas_generator.gd")
const Registry = preload("res://tools/art_generation/core/artgen_generator_registry.gd")
const OutputValidator = preload("res://tools/art_generation/core/artgen_output_validator.gd")
const RunReport = preload("res://tools/art_generation/core/artgen_run_report.gd")
const DEFAULT_RECIPE := "res://tools/art_generation/recipes/terrain_preview_default.json"
const DEFAULT_PROFILE := "res://tools/art_generation/profiles/cozy_farm.json"


func _initialize() -> void:
	var user_args := OS.get_cmdline_user_args()
	if user_args.has("--help"):
		_print_help()
		quit(0)
		return
	var recipe_path := _argument_value("--recipe", DEFAULT_RECIPE)
	if recipe_path == "--help":
		_print_help()
		quit(0)
		return

	var recipe_result: Dictionary = ConfigLoader.load_recipe(recipe_path)
	if not recipe_result.get("ok", false):
		_report_errors("Recipe validation failed", recipe_result.get("errors", []))
		quit(1)
		return
	var recipe: Dictionary = recipe_result["data"]

	var profile_path := String(recipe.get("profile_path", DEFAULT_PROFILE))
	var profile_result: Dictionary = ConfigLoader.load_profile(profile_path)
	if not profile_result.get("ok", false):
		_report_errors("Profile validation failed", profile_result.get("errors", []))
		quit(1)
		return
	var profile: Dictionary = profile_result["data"]
	if String(recipe.get("profile_id", "")) != String(profile.get("profile_id", "")):
		printerr("[ARTGEN] Recipe profile_id does not match the loaded Profile.")
		printerr("[ARTGEN] Recipe expects: ", recipe.get("profile_id", ""))
		printerr("[ARTGEN] Loaded profile: ", profile.get("profile_id", ""))
		quit(1)
		return

	var generator_id := String(recipe.get("generator_id", ""))
	if not ALLOWED_GENERATORS.has(generator_id):
		printerr("[ARTGEN] Generator is not registered: ", generator_id)
		printerr("[ARTGEN] Allowed generators: ", ", ".join(ALLOWED_GENERATORS))
		quit(1)
		return

	var started_msec := Time.get_ticks_msec()
	var result: Dictionary = Registry.generate(profile, recipe)
	var validation_errors: Array[String] = []
	if result.get("ok", false):
		validation_errors = OutputValidator.validate(result, recipe)
	var duration_msec := Time.get_ticks_msec() - started_msec
	var report_result: Dictionary = RunReport.write_report(recipe, profile, result, validation_errors, duration_msec)
	if not report_result.get("ok", false):
		_report_errors("Run report failed", report_result.get("errors", []))
		quit(1)
		return
	if not result.get("ok", false):
		_report_errors("Generation failed", result.get("errors", []))
		print("[ARTGEN] Report: ", report_result.get("path", ""))
		quit(1)
		return
	if not validation_errors.is_empty():
		_report_errors("Output validation failed", validation_errors)
		print("[ARTGEN] Report: ", report_result.get("path", ""))
		quit(1)
		return

	print("[ARTGEN] Generation completed.")
	print("[ARTGEN] Recipe: ", recipe.get("recipe_id", ""))
	print("[ARTGEN] Profile: ", profile.get("profile_id", ""))
	print("[ARTGEN] Outputs: ", result.get("outputs", []).size())
	for output in result.get("outputs", []):
		print("[ARTGEN] ", output.get("path", ""), "  ", output.get("width", 0), "×", output.get("height", 0), "  md5=", output.get("md5", ""))
	print("[ARTGEN] Manifest: ", result.get("manifest_path", ""))
	print("[ARTGEN] Report: ", report_result.get("path", ""))
	quit(0)


func _argument_value(flag: String, fallback: String) -> String:
	var args := OS.get_cmdline_user_args()
	for index in args.size():
		if args[index] == flag and index + 1 < args.size():
			return String(args[index + 1])
		if String(args[index]).begins_with(flag + "="):
			return String(args[index]).trim_prefix(flag + "=")
	return fallback


func _report_errors(title: String, errors: Array) -> void:
	printerr("[ARTGEN] ", title)
	for error_value in errors:
		printerr("[ARTGEN] - ", error_value)


func _print_help() -> void:
	print("ARTGEN recipe runner")
	print("  --recipe <res://...json>   Select a validated recipe.")
	print("  --help                     Show this help.")
	print("Registered generators: ", ", ".join(Registry.get_generator_ids()))
	print("All generator output is restricted to res://artgen_preview/.")
