extends SceneTree

const Manager = preload("res://tools/art_generation/core/artgen_ai_batch_manager.gd")


func _initialize() -> void:
	print("[BATCH TEST] start")
	var batch_id := "batch_manager_test"
	var request := {"request_id": "house_interior_set_v1", "asset_family": "house_interior"}
	var jobs: Array = [
		{"job_id": "house_interior_set_v1__floor_wood", "deliverable_id": "floor_wood", "output_path": "res://artgen_preview/ai_import/house_interior_set_v1/floor_wood.png"},
		{"job_id": "house_interior_set_v1__wall_wood", "deliverable_id": "wall_wood", "output_path": "res://artgen_preview/ai_import/house_interior_set_v1/wall_wood.png"}
	]
	print("[BATCH TEST] create")
	var created := Manager.create_batch(request, jobs, batch_id)
	_check("batch creation succeeds", created.get("ok", false), str(created.get("errors", [])))
	_check("new batch starts pending", created.get("batch", {}).get("status", "") == "pending_generation")
	_check("batch is saved locally", Manager.load_batch(batch_id).get("ok", false))
	print("[BATCH TEST] update generated")
	var generated := Manager.update_job(batch_id, "floor_wood", "generated")
	_check("pending job can become generated", generated.get("ok", false), str(generated.get("errors", [])))
	_check("batch aggregate becomes in progress", generated.get("batch", {}).get("status", "") == "in_progress")
	print("[BATCH TEST] update awaiting review")
	var awaiting := Manager.update_job(batch_id, "floor_wood", "awaiting_review")
	_check("generated job can await review", awaiting.get("ok", false))
	print("[BATCH TEST] approve")
	var approved := Manager.update_job(batch_id, "floor_wood", "approved", "Looks good")
	_check("review can approve awaiting job", approved.get("ok", false))
	_check("partial approval remains awaiting review", approved.get("batch", {}).get("status", "") == "awaiting_review")
	print("[BATCH TEST] summarize")
	var summary: Dictionary = Manager.summarize(approved.get("batch", {}))
	_check("summary counts total jobs", summary.get("total", 0) == 2)
	_check("illegal transition is rejected", not Manager.update_job(batch_id, "wall_wood", "approved").get("ok", false))
	_check("unknown deliverable is rejected", not Manager.update_job(batch_id, "missing", "generated").get("ok", false))
	_check("duplicate batch ID is rejected", not Manager.create_batch(request, jobs, batch_id).get("ok", false))
	print("======== ARTGEN AI batch manager: tests completed ========")
	quit(0)


func _check(label: String, condition: bool, detail: String = "") -> void:
	if condition:
		print("[PASS] ", label)
	else:
		printerr("[FAIL] ", label, " ", detail)
		quit(1)
