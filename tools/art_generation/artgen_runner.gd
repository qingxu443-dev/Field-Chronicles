extends SceneTree
## Executes validated ARTGEN recipes. Only registered generator IDs are callable.
## Usage: godot --headless --path . -s tools/art_generation/artgen_runner.gd
##        godot --headless --path . -s tools/art_generation/artgen_runner.gd -- --recipe res://path/to/recipe.json

const ConfigLoader = preload("res://tools/art_generation/core/artgen_config_loader.gd")
const TerrainGenerator = preload("res://tools/art_generation/generators/terrain_atlas_generator.gd")
const DEFAULT_RECIPE := "res://tools/art_generation/recipes/terrain_preview_default.json"
const ALLOWED_GENERATORS := ["terrain_atlas"]
const TERRAIN_GENERATOR_VERSION := "1.0.0"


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

	var profile_id := String(recipe.get("profile_id", ""))
	var profile_path := "res://tools/art_generation/profiles/%s.json" % profile_id
	var profile_result: Dictionary = ConfigLoader.load_profile(profile_path)
	if not profile_result.get("ok", false):
		_report_errors("Profile validation failed", profile_result.get("errors", []))
		quit(1)
		return
	var profile: Dictionary = profile_result["data"]

	if String(profile.get("profile_id", "")) != profile_id:
		printerr("[ARTGEN] Recipe profile_id does not match the loaded profile.")
		quit(1)
		return

	var generator_id := String(recipe.get("generator_id", ""))
	if not ALLOWED_GENERATORS.has(generator_id):
		printerr("[ARTGEN] Generator is not registered: ", generator_id)
		printerr("[ARTGEN] Allowed generators: ", ", ".join(ALLOWED_GENERATORS))
		quit(1)
		return
	if generator_id == "terrain_atlas" and String(recipe.get("generator_version", "")) != TERRAIN_GENERATOR_VERSION:
		printerr("[ARTGEN] Unsupported terrain_atlas generator version: ", recipe.get("generator_version", ""))
		quit(1)
		return

	var result: Dictionary = TerrainGenerator.generate(profile, recipe)
	if not result.get("ok", false):
		_report_errors("Generation failed", result.get("errors", []))
		quit(1)
		return

	print("[ARTGEN] Generation completed.")
	print("[ARTGEN] Recipe: ", recipe.get("recipe_id", ""))
	print("[ARTGEN] Profile: ", profile.get("profile_id", ""))
	print("[ARTGEN] Outputs: ", result.get("outputs", []).size())
	for output in result.get("outputs", []):
		print("[ARTGEN] ", output.get("path", ""), "  ", output.get("width", 0), "×", output.get("height", 0), "  md5=", output.get("md5", ""))
	print("[ARTGEN] Manifest: ", result.get("manifest_path", ""))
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
	print("All generator output is restricted to res://artgen_preview/.")
