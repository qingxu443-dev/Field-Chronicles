extends RefCounted
## Writes a machine-readable summary for every recipe execution attempt.

const REPORT_ROOT := "res://artgen_preview/reports"


static func write_report(recipe: Dictionary, profile: Dictionary, result: Dictionary, validation_errors: Array[String], duration_msec: int) -> Dictionary:
	var recipe_id := String(recipe.get("recipe_id", "unknown_recipe"))
	var generator_id := String(recipe.get("generator_id", "unknown_generator"))
	var success := bool(result.get("ok", false)) and validation_errors.is_empty()
	var report := {
		"report_schema_version": 1,
		"status": "success" if success else "failed",
		"recipe": {
			"id": recipe_id,
			"version": recipe.get("recipe_version", 0)
		},
		"generator": {
			"id": generator_id,
			"version": recipe.get("generator_version", "")
		},
		"profile": {
			"id": profile.get("profile_id", ""),
			"version": profile.get("profile_version", 0),
			"schema_version": profile.get("schema_version", 0)
		},
		"seed": recipe.get("seed", 0),
		"duration_msec": maxi(0, duration_msec),
		"errors": validation_errors.duplicate(),
		"generator_errors": result.get("errors", []).duplicate() if result.get("errors", []) is Array else [],
		"outputs": result.get("outputs", []).duplicate(true) if result.get("outputs", []) is Array else [],
		"manifest_path": result.get("manifest_path", "")
	}
	var absolute_dir := ProjectSettings.globalize_path(REPORT_ROOT)
	var mkdir_error := DirAccess.make_dir_recursive_absolute(absolute_dir)
	if mkdir_error != OK and mkdir_error != ERR_ALREADY_EXISTS:
		return {"ok": false, "errors": ["Could not create report directory: %s" % error_string(mkdir_error)]}
	var report_path := REPORT_ROOT.path_join(recipe_id + "_report.json")
	var file := FileAccess.open(ProjectSettings.globalize_path(report_path), FileAccess.WRITE)
	if file == null:
		return {"ok": false, "errors": ["Could not write machine-readable report: %s" % report_path]}
	file.store_string(JSON.stringify(report, "  ") + "\n")
	file.close()
	return {"ok": true, "path": report_path, "data": report}
