extends RefCounted
## Builds deterministic, provider-neutral per-image job envelopes from an ARTGEN request.
## It does not send network requests or access credentials.


static func build_jobs(request: Dictionary) -> Dictionary:
	var errors: Array[String] = []
	if int(request.get("schema_version", 0)) != 1:
		errors.append("Unsupported AI request schema_version.")
	var request_id := str(request.get("request_id", ""))
	if request_id.is_empty() or not request_id.is_valid_identifier():
		errors.append("request_id must be a valid identifier.")
	var deliverables: Variant = request.get("deliverables", null)
	if typeof(deliverables) != TYPE_ARRAY or deliverables.is_empty():
		errors.append("deliverables must be a non-empty array.")
		return {"ok": false, "errors": errors, "jobs": []}
	var constraints: Array = request.get("constraints", [])
	var canvas: Dictionary = request.get("canvas", {})
	var jobs: Array[Dictionary] = []
	var seen: Dictionary = {}
	for item in deliverables:
		if typeof(item) != TYPE_DICTIONARY:
			errors.append("Each deliverable must be an object.")
			continue
		var asset_id := str(item.get("id", ""))
		var width := int(item.get("width", 0))
		var height := int(item.get("height", 0))
		if asset_id.is_empty() or not asset_id.is_valid_identifier() or seen.has(asset_id):
			errors.append("Deliverable ID is empty, invalid or duplicated: %s" % asset_id)
			continue
		seen[asset_id] = true
		if width <= 0 or height <= 0:
			errors.append("%s has invalid output dimensions." % asset_id)
			continue
		var prompt_parts: Array[String] = [
			"Create one production-quality game asset as a crisp pixel-art sprite.",
			"Asset: %s." % asset_id.replace("_", " "),
			"Intended use: %s." % str(item.get("usage", "game asset")),
			"Canvas: exactly %d by %d pixels." % [width, height],
			"Style profile: %s." % str(request.get("style_profile", "unspecified")),
			"View: top-down orthographic, not isometric.",
			"Background: transparent PNG with useful visible pixels and clean alpha edges.",
			"Do not include labels, text, UI, frames, watermarks, mockup scenes or multiple assets."
		]
		for constraint in constraints:
			prompt_parts.append(str(constraint))
		var prompt := " ".join(prompt_parts)
		jobs.append({
			"job_id": "%s__%s" % [request_id, asset_id],
			"request_id": request_id,
			"deliverable_id": asset_id,
			"asset_family": str(request.get("asset_family", "")),
			"style_profile": str(request.get("style_profile", "")),
			"width": width,
			"height": height,
			"format": "png",
			"background": str(canvas.get("background", "transparent")),
			"pixel_art": bool(canvas.get("pixel_art", true)),
			"prompt": prompt,
			"constraints": constraints.duplicate(),
			"output_path": "res://artgen_preview/ai_import/%s/%s.png" % [request_id, asset_id],
			"production_write_allowed": false
		})
	if jobs.size() != deliverables.size():
		errors.append("Not every requested deliverable produced a job.")
	return {"ok": errors.is_empty(), "errors": errors, "jobs": jobs}


static func write_job_package(request: Dictionary, output_directory: String) -> Dictionary:
	var result := build_jobs(request)
	if not result.get("ok", false):
		return result
	if not output_directory.begins_with("res://artgen_preview/ai_jobs/") or output_directory.contains("..") or output_directory.contains("\\"):
		return {"ok": false, "errors": ["Job package output must stay under res://artgen_preview/ai_jobs/."], "jobs": []}
	var absolute_directory := ProjectSettings.globalize_path(output_directory)
	var error := DirAccess.make_dir_recursive_absolute(absolute_directory)
	if error != OK and error != ERR_ALREADY_EXISTS:
		return {"ok": false, "errors": ["Could not create job package directory."], "jobs": []}
	var index := {
		"request_id": request.get("request_id", ""),
		"provider_mode": "manual_export",
		"network_submitted": false,
		"jobs": []
	}
	for job in result["jobs"]:
		var file_path := output_directory.path_join(str(job["deliverable_id"]) + ".json")
		var file := FileAccess.open(file_path, FileAccess.WRITE)
		if file == null:
			return {"ok": false, "errors": ["Could not write job file: %s" % file_path], "jobs": result["jobs"]}
		file.store_string(JSON.stringify(job, "  ") + "\n")
		file.close()
		index["jobs"].append({"job_id": job["job_id"], "path": file_path})
	var index_file := FileAccess.open(output_directory.path_join("job_index.json"), FileAccess.WRITE)
	if index_file == null:
		return {"ok": false, "errors": ["Could not write job index."], "jobs": result["jobs"]}
	index_file.store_string(JSON.stringify(index, "  ") + "\n")
	index_file.close()
	return {"ok": true, "errors": [], "jobs": result["jobs"], "index_path": output_directory.path_join("job_index.json")}
