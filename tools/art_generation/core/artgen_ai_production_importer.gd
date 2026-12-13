extends RefCounted
## Builds auditable dry-run plans for approved AI assets.
## This first-stage importer is read-only with respect to res://art/.

const VALIDATOR = preload("res://tools/art_generation/core/artgen_ai_import_validator.gd")
const PLAN_ROOT := "user://artgen_ai_import_plans/"
const PRODUCTION_PREFIX := "res://art/ai_imported/"


static func build_plan(batch: Dictionary, request: Dictionary, source_manifest: Dictionary, staging_root: String) -> Dictionary:
	var errors: Array[String] = []
	var batch_id := str(batch.get("batch_id", ""))
	var request_id := str(request.get("request_id", ""))
	var asset_family := str(request.get("asset_family", ""))
	if int(batch.get("schema_version", 0)) != 1:
		errors.append("Unsupported batch schema_version.")
	if batch_id.is_empty() or not batch_id.is_valid_identifier():
		errors.append("Invalid batch_id.")
	if str(batch.get("request_id", "")) != request_id:
		errors.append("Batch request_id does not match request template.")
	if asset_family.is_empty() or not asset_family.is_valid_identifier():
		errors.append("Invalid asset_family.")
	if request_id.is_empty() or not request_id.is_valid_identifier():
		errors.append("Invalid request_id.")
	var expected_root := "res://artgen_preview/ai_import/%s/" % request_id
	if staging_root.trim_suffix("/") + "/" != expected_root:
		errors.append("Staging root does not match request ID.")
	var request_items: Array = request.get("deliverables", [])
	var batch_jobs: Array = batch.get("jobs", [])
	var expected_ids: Dictionary = {}
	for item in request_items:
		if typeof(item) != TYPE_DICTIONARY:
			errors.append("Request contains a non-object deliverable.")
			continue
		var asset_id := str(item.get("id", ""))
		if asset_id.is_empty() or expected_ids.has(asset_id):
			errors.append("Request contains an empty or duplicate deliverable ID.")
		expected_ids[asset_id] = true
	var batch_by_id: Dictionary = {}
	for job in batch_jobs:
		if typeof(job) != TYPE_DICTIONARY:
			errors.append("Batch contains a non-object job.")
			continue
		var asset_id := str(job.get("deliverable_id", ""))
		if asset_id.is_empty() or batch_by_id.has(asset_id):
			errors.append("Batch contains an empty or duplicate deliverable ID.")
			continue
		batch_by_id[asset_id] = job
		if str(job.get("status", "")) != "approved":
			errors.append("%s is not approved." % asset_id)
	for asset_id in expected_ids:
		if not batch_by_id.has(asset_id):
			errors.append("Batch is missing requested deliverable: %s" % asset_id)
	for asset_id in batch_by_id:
		if not expected_ids.has(asset_id):
			errors.append("Batch contains undeclared deliverable: %s" % asset_id)
	var validation: Dictionary = VALIDATOR.validate(request, source_manifest, staging_root)
	for validation_error in validation.get("errors", []):
		errors.append(str(validation_error))
	var validated_by_id: Dictionary = {}
	for item in validation.get("validated_files", []):
		validated_by_id[str(item.get("deliverable_id", ""))] = item
	var entries: Array[Dictionary] = []
	for item in request_items:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var asset_id := str(item.get("id", ""))
		if not batch_by_id.has(asset_id) or not validated_by_id.has(asset_id):
			continue
		var job: Dictionary = batch_by_id[asset_id]
		var validated: Dictionary = validated_by_id[asset_id]
		var approved_hash := str(job.get("source_sha256", "")).to_lower()
		var current_hash := str(validated.get("sha256", "")).to_lower()
		if approved_hash.is_empty() or approved_hash != current_hash:
			errors.append("%s source hash differs from the hash recorded at review approval." % asset_id)
		entries.append({
			"deliverable_id": asset_id,
			"source_path": str(validated.get("path", "")),
			"source_sha256": current_hash,
			"width": int(validated.get("width", 0)),
			"height": int(validated.get("height", 0)),
			"review_status": str(job.get("status", "")),
			"review_note": str(job.get("review_note", "")),
			"target_path": "%s%s/%s/%s.png" % [PRODUCTION_PREFIX, asset_family, batch_id, asset_id]
		})
	var production_root := "%s%s/%s" % [PRODUCTION_PREFIX, asset_family, batch_id]
	if not production_root.begins_with(PRODUCTION_PREFIX) or production_root.contains("..") or production_root.contains("\\"):
		errors.append("Unsafe production destination.")
	elif DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(production_root)):
		errors.append("Production batch destination already exists; overwrite is forbidden.")
	var approved := errors.is_empty() and validation.get("ok", false) and entries.size() == request_items.size()
	return {
		"schema_version": 1,
		"plan_type": "dry_run_only",
		"batch_id": batch_id,
		"request_id": request_id,
		"asset_family": asset_family,
		"created_at": Time.get_datetime_string_from_system(true, true),
		"source_staging_root": staging_root,
		"production_root": production_root,
		"approved_for_commit": approved,
		"production_write_performed": false,
		"entries": entries,
		"errors": errors
	}


static func write_plan(plan: Dictionary) -> Dictionary:
	var batch_id := str(plan.get("batch_id", ""))
	if batch_id.is_empty() or not batch_id.is_valid_identifier():
		return {"ok": false, "errors": ["Plan has an invalid batch_id."]}
	var error := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(PLAN_ROOT))
	if error != OK and error != ERR_ALREADY_EXISTS:
		return {"ok": false, "errors": ["Could not create local import-plan directory."]}
	var path := PLAN_ROOT.path_join(batch_id + ".json")
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "errors": ["Could not write dry-run plan."]}
	file.store_string(JSON.stringify(plan, "  ") + "\n")
	file.close()
	return {"ok": true, "path": path, "errors": []}
