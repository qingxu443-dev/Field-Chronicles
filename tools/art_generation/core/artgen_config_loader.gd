extends RefCounted
## Strict JSON configuration loader for ARTGEN-P1.
## This stage validates configuration only; it does not execute generators.

const PROFILE_SCHEMA_VERSION := 1
const RECIPE_SCHEMA_VERSION := 1
const PREVIEW_ROOT := "res://artgen_preview"

const PROFILE_KEYS := [
	"profile_id", "schema_version", "profile_version",
	"base_tile_px", "large_object_cell_px", "palette",
	"outline_mode", "contrast", "shading_steps",
	"texture_density", "pixel_cluster_scale",
	"seasonal_palette_overrides", "deterministic_seed_policy"
]
const RECIPE_KEYS := [
	"schema_version", "recipe_id", "recipe_version",
	"generator_id", "generator_version", "profile_id",
	"seed", "output_root", "parameters", "outputs"
]
const PALETTE_KEYS := [
	"grass", "leaf", "soil", "wood", "stone",
	"water", "highlight", "shadow"
]
const SEASONS := ["spring", "summer", "autumn", "winter"]


static func load_profile(path: String) -> Dictionary:
	var parsed := _read_json(path)
	if not parsed["ok"]:
		return parsed
	var errors := validate_profile(parsed["data"])
	return {"ok": errors.is_empty(), "data": parsed["data"], "errors": errors}


static func load_recipe(path: String) -> Dictionary:
	var parsed := _read_json(path)
	if not parsed["ok"]:
		return parsed
	var errors := validate_recipe(parsed["data"])
	return {"ok": errors.is_empty(), "data": parsed["data"], "errors": errors}


static func validate_profile(value: Variant) -> Array[String]:
	var errors: Array[String] = []
	if typeof(value) != TYPE_DICTIONARY:
		errors.append("Profile root must be a JSON object.")
		return errors

	var profile: Dictionary = value
	_check_exact_keys(profile, PROFILE_KEYS, "profile", errors)
	_check_id(profile.get("profile_id"), "profile_id", errors)
	_check_int_range(profile.get("schema_version"), PROFILE_SCHEMA_VERSION, PROFILE_SCHEMA_VERSION, "schema_version", errors)
	_check_int_range(profile.get("profile_version"), 1, 999999, "profile_version", errors)
	_check_int_range(profile.get("base_tile_px"), 8, 128, "base_tile_px", errors)
	_check_int_range(profile.get("large_object_cell_px"), 8, 256, "large_object_cell_px", errors)

	if typeof(profile.get("base_tile_px")) == TYPE_INT or typeof(profile.get("base_tile_px")) == TYPE_FLOAT:
		if _is_json_int(profile.get("base_tile_px")) and _is_json_int(profile.get("large_object_cell_px")):
			var tile_px: int = int(profile["base_tile_px"])
			var object_px: int = int(profile["large_object_cell_px"])
			if tile_px > 0 and object_px % tile_px != 0:
				errors.append("large_object_cell_px must be a multiple of base_tile_px.")

	var palette: Variant = profile.get("palette")
	if typeof(palette) != TYPE_DICTIONARY:
		errors.append("palette must be a JSON object.")
	else:
		_check_exact_keys(palette, PALETTE_KEYS, "palette", errors)
		for key in PALETTE_KEYS:
			if not palette.has(key):
				continue
			if not _is_hex_color(palette[key]):
				errors.append("palette.%s must be #RRGGBB or #RRGGBBAA." % key)

	var outline_mode := String(profile.get("outline_mode", ""))
	if not ["none", "soft_dark", "selective"].has(outline_mode):
		errors.append("outline_mode must be none, soft_dark, or selective.")
	var contrast := String(profile.get("contrast", ""))
	if not ["low", "medium", "high"].has(contrast):
		errors.append("contrast must be low, medium, or high.")
	_check_int_range(profile.get("shading_steps"), 2, 4, "shading_steps", errors)
	_check_float_range(profile.get("texture_density"), 0.0, 1.0, "texture_density", errors)
	_check_int_range(profile.get("pixel_cluster_scale"), 1, 4, "pixel_cluster_scale", errors)

	var seasonal: Variant = profile.get("seasonal_palette_overrides")
	if typeof(seasonal) != TYPE_DICTIONARY:
		errors.append("seasonal_palette_overrides must be a JSON object.")
	else:
		_check_exact_keys(seasonal, SEASONS, "seasonal_palette_overrides", errors)
		for season in SEASONS:
			if not seasonal.has(season):
				continue
			var overrides: Variant = seasonal[season]
			if typeof(overrides) != TYPE_DICTIONARY:
				errors.append("seasonal_palette_overrides.%s must be an object." % season)
				continue
			for key in overrides.keys():
				if not PALETTE_KEYS.has(String(key)):
					errors.append("Unknown seasonal palette key: %s.%s." % [season, key])
				elif not _is_hex_color(overrides[key]):
					errors.append("seasonal_palette_overrides.%s.%s must be a HEX color." % [season, key])

	if String(profile.get("deterministic_seed_policy", "")) != "fixed_required":
		errors.append("deterministic_seed_policy must be fixed_required.")
	return errors


static func validate_recipe(value: Variant) -> Array[String]:
	var errors: Array[String] = []
	if typeof(value) != TYPE_DICTIONARY:
		errors.append("Recipe root must be a JSON object.")
		return errors

	var recipe: Dictionary = value
	_check_exact_keys(recipe, RECIPE_KEYS, "recipe", errors)
	_check_int_range(recipe.get("schema_version"), RECIPE_SCHEMA_VERSION, RECIPE_SCHEMA_VERSION, "schema_version", errors)
	_check_id(recipe.get("recipe_id"), "recipe_id", errors)
	_check_int_range(recipe.get("recipe_version"), 1, 999999, "recipe_version", errors)
	_check_id(recipe.get("generator_id"), "generator_id", errors)
	_check_semver(recipe.get("generator_version"), "generator_version", errors)
	_check_id(recipe.get("profile_id"), "profile_id", errors)
	_check_int_range(recipe.get("seed"), 0, 2147483647, "seed", errors)

	var output_root := String(recipe.get("output_root", ""))
	if not _is_safe_preview_root(output_root):
		errors.append("output_root must stay inside res://artgen_preview/; writing to res://art/ is not allowed in P1 preview recipes.")

	if typeof(recipe.get("parameters")) != TYPE_DICTIONARY:
		errors.append("parameters must be a JSON object.")

	var outputs: Variant = recipe.get("outputs")
	if typeof(outputs) != TYPE_ARRAY or outputs.is_empty():
		errors.append("outputs must be a non-empty array of PNG filenames.")
	else:
		var seen: Dictionary = {}
		for output in outputs:
			if typeof(output) != TYPE_STRING or not _is_safe_output_name(String(output)):
				errors.append("Each output must be a safe lowercase PNG filename.")
				continue
			if seen.has(output):
				errors.append("Duplicate output filename: %s." % output)
			seen[output] = true
	return errors


static func _read_json(path: String) -> Dictionary:
	if path.strip_edges().is_empty():
		return {"ok": false, "data": {}, "errors": ["Configuration path is empty."]}
	if not FileAccess.file_exists(path):
		return {"ok": false, "data": {}, "errors": ["Configuration file does not exist: %s" % path]}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false, "data": {}, "errors": ["Could not open configuration file: %s" % path]}
	var source := file.get_as_text()
	file.close()
	var parsed: Variant = JSON.parse_string(source)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {"ok": false, "data": {}, "errors": ["Configuration must contain a valid JSON object: %s" % path]}
	return {"ok": true, "data": parsed, "errors": []}


static func _check_exact_keys(value: Dictionary, expected: Array, label: String, errors: Array[String]) -> void:
	for key in expected:
		if not value.has(key):
			errors.append("%s is missing required field: %s." % [label, key])
	for key in value.keys():
		if not expected.has(String(key)):
			errors.append("%s contains unknown field: %s." % [label, key])


static func _check_id(value: Variant, label: String, errors: Array[String]) -> void:
	if typeof(value) != TYPE_STRING or not _matches(String(value), "^[a-z][a-z0-9_]*$"):
		errors.append("%s must use lowercase snake_case and start with a letter." % label)


static func _check_semver(value: Variant, label: String, errors: Array[String]) -> void:
	if typeof(value) != TYPE_STRING or not _matches(String(value), "^[0-9]+\\.[0-9]+\\.[0-9]+$"):
		errors.append("%s must use semantic version format (for example 1.0.0)." % label)


static func _check_int_range(value: Variant, minimum: int, maximum: int, label: String, errors: Array[String]) -> void:
	# Godot 的 JSON.parse_string() 会把所有数字解析为 float；配置校验必须
	# 接受“没有小数部分的数字”，同时拒绝 1.5、字符串和布尔值。
	if not _is_json_int(value) or int(value) < minimum or int(value) > maximum:
		errors.append("%s must be an integer from %d to %d." % [label, minimum, maximum])


static func _is_json_int(value: Variant) -> bool:
	if typeof(value) == TYPE_INT:
		return true
	if typeof(value) == TYPE_FLOAT:
		return is_finite(float(value)) and is_equal_approx(float(value), floor(float(value)))
	return false


static func _check_float_range(value: Variant, minimum: float, maximum: float, label: String, errors: Array[String]) -> void:
	if typeof(value) != TYPE_FLOAT and typeof(value) != TYPE_INT:
		errors.append("%s must be a number from %.2f to %.2f." % [label, minimum, maximum])
	elif float(value) < minimum or float(value) > maximum:
		errors.append("%s must be a number from %.2f to %.2f." % [label, minimum, maximum])


static func _is_hex_color(value: Variant) -> bool:
	return typeof(value) == TYPE_STRING and _matches(String(value), "^#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?$")


static func _is_safe_preview_root(path: String) -> bool:
	# 只允许 res://artgen_preview 及其子目录。res:// 协议本身含双斜杠，
	# 不能因此把合法路径判成目录穿越；检查范围只放在协议后面的相对路径。
	if not path.begins_with("res://"):
		return false
	var rest := path.trim_prefix("res://")
	if rest.is_empty() or rest.contains("\\") or rest.contains("//"):
		return false
	if rest == "artgen_preview":
		return true
	if not rest.begins_with("artgen_preview/"):
		return false
	for segment in rest.trim_prefix("artgen_preview/").split("/", false):
		if segment == "." or segment == "..":
			return false
	return true


static func _is_safe_output_name(name: String) -> bool:
	return _matches(name, "^[a-z0-9_]+\\.png$")


static func _matches(value: String, pattern: String) -> bool:
	var regex := RegEx.new()
	if regex.compile(pattern) != OK:
		return false
	return regex.search(value) != null
