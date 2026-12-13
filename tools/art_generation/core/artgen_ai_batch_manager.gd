extends RefCounted
## Persists AI generation batches and per-deliverable lifecycle state under user://.
## Batch records are local workflow metadata; this manager never moves or promotes assets.

const BATCH_ROOT := "user://artgen_ai_batches/"
const JOB_STATUSES := [
	"pending_generation",
	"generated",
	"validation_failed",
	"awaiting_review",
	"approved",
	"rework"
]
const TRANSITIONS := {
	"pending_generation": ["generated", "validation_failed", "rework"],
	"generated": ["validation_failed", "awaiting_review", "rework"],
	"validation_failed": ["generated", "rework"],
	"awaiting_review": ["approved", "rework"],
	"approved": ["rework"],
	"rework": ["pending_generation", "generated"]
}


static func create_batch(request: Dictionary, jobs: Array, batch_id: String) -> Dictionary:
	if batch_id.is_empty() or not batch_id.is_valid_identifier():
		return {"ok": false, "errors": ["batch_id must be a valid identifier."]}
	if jobs.is_empty():
		return {"ok": false, "errors": ["Cannot create an empty batch."]}
	var batch_path := _batch_path(batch_id)
	if FileAccess.file_exists(batch_path):
		return {"ok": false, "errors": ["Batch already exists: %s" % batch_id]}
	var seen: Dictionary = {}
	var job_records: Array[Dictionary] = []
	for job_value in jobs:
		if typeof(job_value) != TYPE_DICTIONARY:
			return {"ok": false, "errors": ["Every batch job must be an object."]}
		var job: Dictionary = job_value
		var asset_id := str(job.get("deliverable_id", ""))
		if asset_id.is_empty() or seen.has(asset_id):
			return {"ok": false, "errors": ["Batch contains an empty or duplicate deliverable ID."]}
		seen[asset_id] = true
		job_records.append({
			"job_id": str(job.get("job_id", "")),
			"deliverable_id": asset_id,
			"output_path": str(job.get("output_path", "")),
			"status": "pending_generation",
			"validation_errors": [],
			"review_note": "",
			"updated_at": Time.get_datetime_string_from_system(true, true)
		})
	var batch := {
		"schema_version": 1,
		"batch_id": batch_id,
		"request_id": str(request.get("request_id", "")),
		"asset_family": str(request.get("asset_family", "")),
		"created_at": Time.get_datetime_string_from_system(true, true),
		"updated_at": Time.get_datetime_string_from_system(true, true),
		"status": "pending_generation",
		"network_submitted": false,
		"jobs": job_records
	}
	var save_result := _write_batch(batch)
	if not save_result.get("ok", false):
		return save_result
	return {"ok": true, "batch": batch, "path": batch_path, "errors": []}


static func load_batch(batch_id: String) -> Dictionary:
	if batch_id.is_empty() or not batch_id.is_valid_identifier():
		return {"ok": false, "errors": ["Invalid batch_id."]}
	var path := _batch_path(batch_id)
	if not FileAccess.file_exists(path):
		return {"ok": false, "errors": ["Batch not found: %s" % batch_id]}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false, "errors": ["Could not read batch file."]}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if typeof(parsed) != TYPE_DICTIONARY or str(parsed.get("batch_id", "")) != batch_id:
		return {"ok": false, "errors": ["Batch file is invalid or mismatched."]}
	return {"ok": true, "batch": parsed, "errors": []}


static func update_job(batch_id: String, deliverable_id: String, next_status: String, note: String = "", validation_errors: Array = [], source_sha256: String = "") -> Dictionary:
	if not JOB_STATUSES.has(next_status):
		return {"ok": false, "errors": ["Unknown job status: %s" % next_status]}
	var loaded := load_batch(batch_id)
	if not loaded.get("ok", false):
		return loaded
	var batch: Dictionary = loaded["batch"]
	var found := false
	for index in batch["jobs"].size():
		var job: Dictionary = batch["jobs"][index]
		if str(job.get("deliverable_id", "")) != deliverable_id:
			continue
		found = true
		var current := str(job.get("status", ""))
		if not TRANSITIONS.get(current, []).has(next_status):
			return {"ok": false, "errors": ["Illegal status transition: %s -> %s" % [current, next_status]]}
		job["status"] = next_status
		job["review_note"] = note
		job["validation_errors"] = validation_errors.duplicate()
		if not source_sha256.is_empty():
			job["source_sha256"] = source_sha256.to_lower()
		job["updated_at"] = Time.get_datetime_string_from_system(true, true)
		batch["jobs"][index] = job
		break
	if not found:
		return {"ok": false, "errors": ["Deliverable not found in batch: %s" % deliverable_id]}
	batch["updated_at"] = Time.get_datetime_string_from_system(true, true)
	batch["status"] = _aggregate_status(batch["jobs"])
	var saved := _write_batch(batch)
	if not saved.get("ok", false):
		return saved
	return {"ok": true, "batch": batch, "errors": []}


static func summarize(batch: Dictionary) -> Dictionary:
	var counts: Dictionary = {}
	for status in JOB_STATUSES:
		counts[status] = 0
	for job in batch.get("jobs", []):
		var status := str(job.get("status", ""))
		counts[status] = int(counts.get(status, 0)) + 1
	return {"batch_id": str(batch.get("batch_id", "")), "status": str(batch.get("status", "")), "total": batch.get("jobs", []).size(), "counts": counts}


static func _aggregate_status(jobs: Array) -> String:
	if jobs.is_empty():
		return "empty"
	var counts: Dictionary = summarize({"jobs": jobs}).get("counts", {})
	if int(counts["rework"]) > 0:
		return "needs_rework"
	if int(counts["validation_failed"]) > 0:
		return "validation_failed"
	if int(counts["approved"]) == jobs.size():
		return "approved"
	if int(counts["awaiting_review"]) > 0 or int(counts["approved"]) > 0:
		return "awaiting_review"
	if int(counts["generated"]) > 0:
		return "in_progress"
	return "pending_generation"


static func _write_batch(batch: Dictionary) -> Dictionary:
	var error := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(BATCH_ROOT))
	if error != OK and error != ERR_ALREADY_EXISTS:
		return {"ok": false, "errors": ["Could not create local batch directory."]}
	var file := FileAccess.open(_batch_path(str(batch.get("batch_id", ""))), FileAccess.WRITE)
	if file == null:
		return {"ok": false, "errors": ["Could not write local batch record."]}
	file.store_string(JSON.stringify(batch, "  ") + "\n")
	file.close()
	return {"ok": true, "errors": []}


static func _batch_path(batch_id: String) -> String:
	return BATCH_ROOT.path_join(batch_id + ".json")
