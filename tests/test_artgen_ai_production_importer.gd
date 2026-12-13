extends SceneTree

const Importer = preload("res://tools/art_generation/core/artgen_ai_production_importer.gd")
const ROOT := "res://artgen_preview/ai_import/importer_test/"
const PRODUCTION_ROOT := "res://art/ai_imported/test_family/importer_batch"


func _initialize() -> void:
	var absolute_root := ProjectSettings.globalize_path(ROOT)
	DirAccess.make_dir_recursive_absolute(absolute_root)
	var image := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for y in range(8, 24):
		for x in range(8, 24):
			image.set_pixel(x, y, Color(0.4, 0.25, 0.1, 1.0))
	var png_path := absolute_root.path_join("floor_wood.png")
	_check("fixture PNG saves", image.save_png(png_path) == OK)
	var hash := _sha256(png_path)
	var request := {
		"request_id": "importer_test",
		"asset_family": "test_family",
		"deliverables": [{"id": "floor_wood", "width": 32, "height": 32}],
		"output_policy": {"production_root_forbidden": true}
	}
	var manifest := {
		"request_id": "importer_test",
		"files": [{
			"deliverable_id": "floor_wood",
			"filename": "floor_wood.png",
			"provider": "test",
			"model": "fixture",
			"model_version": "1",
			"prompt": "test fixture",
			"generated_at": "2026-12-13T00:00:00Z",
			"source": "local fixture",
			"license": "test-only",
			"usage_rights": "test-only",
			"sha256": hash
		}]
	}
	var batch := {
		"schema_version": 1,
		"batch_id": "importer_batch",
		"request_id": "importer_test",
		"jobs": [{
			"deliverable_id": "floor_wood",
			"status": "approved",
			"source_sha256": hash,
			"review_note": "approved in test"
		}]
	}
	var plan: Dictionary = Importer.build_plan(batch, request, manifest, ROOT)
	_check("fully approved unchanged asset produces dry-run plan", plan.get("approved_for_commit", false), str(plan.get("errors", [])))
	_check("plan never writes production assets", not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(PRODUCTION_ROOT)))
	_check("plan declares no production write", not plan.get("production_write_performed", true))
	var pending: Dictionary = batch.duplicate(true)
	pending["jobs"][0]["status"] = "awaiting_review"
	_check("unapproved batch is blocked", not Importer.build_plan(pending, request, manifest, ROOT).get("approved_for_commit", true))
	var changed: Dictionary = batch.duplicate(true)
	changed["jobs"][0]["source_sha256"] = "0".repeat(64)
	_check("hash changed after approval is blocked", not Importer.build_plan(changed, request, manifest, ROOT).get("approved_for_commit", true))
	var extra: Dictionary = batch.duplicate(true)
	extra["jobs"].append({"deliverable_id": "unexpected", "status": "approved", "source_sha256": hash})
	_check("extra batch deliverable is blocked", not Importer.build_plan(extra, request, manifest, ROOT).get("approved_for_commit", true))
	var destination := ProjectSettings.globalize_path(PRODUCTION_ROOT)
	DirAccess.make_dir_recursive_absolute(destination)
	_check("existing production destination is blocked", not Importer.build_plan(batch, request, manifest, ROOT).get("approved_for_commit", true))
	DirAccess.remove_absolute(destination)
	print("======== ARTGEN AI production importer: tests completed ========")
	quit(0)


func _sha256(path: String) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	var file := FileAccess.open(path, FileAccess.READ)
	while not file.eof_reached():
		var chunk := file.get_buffer(65536)
		if chunk.is_empty():
			break
		context.update(chunk)
	file.close()
	return context.finish().hex_encode()


func _check(label: String, condition: bool, detail: String = "") -> void:
	if condition:
		print("[PASS] ", label)
	else:
		printerr("[FAIL] ", label, " ", detail)
		quit(1)
