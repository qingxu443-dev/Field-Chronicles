extends SceneTree

const Validator = preload("res://tools/art_generation/core/artgen_ai_import_validator.gd")
const ROOT := "res://artgen_preview/ai_import/validator_test/"


func _initialize() -> void:
	var absolute_root := ProjectSettings.globalize_path(ROOT)
	DirAccess.make_dir_recursive_absolute(absolute_root)
	var image := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for y in range(8, 24):
		for x in range(8, 24):
			image.set_pixel(x, y, Color(0.45, 0.28, 0.16, 1.0))
	var png_path := absolute_root.path_join("floor_wood.png")
	var save_error := image.save_png(png_path)
	_check("test PNG is written", save_error == OK)
	var hash := _sha256(png_path)
	var request := {
		"request_id": "validator_test",
		"deliverables": [{"id": "floor_wood", "width": 32, "height": 32}],
		"output_policy": {"production_root_forbidden": true}
	}
	var manifest := {
		"request_id": "validator_test",
		"files": [{
			"deliverable_id": "floor_wood",
			"filename": "floor_wood.png",
			"provider": "test",
			"model": "fixture",
			"model_version": "1",
			"prompt": "test fixture",
			"generated_at": "2026-12-13T00:00:00Z",
			"source": "local test fixture",
			"license": "test-only",
			"usage_rights": "test-only",
			"sha256": hash
		}]
	}
	var valid := Validator.validate(request, manifest, ROOT)
	_check("valid transparent PNG import passes", valid.get("ok", false), str(valid.get("errors", [])))
	_check("validator returns one validated file", valid.get("validated_files", []).size() == 1)
	var bad_hash: Dictionary = manifest.duplicate(true)
	bad_hash["files"][0]["sha256"] = "0".repeat(64)
	_check("SHA-256 mismatch is rejected", not Validator.validate(request, bad_hash, ROOT).get("ok", false))
	var bad_size: Dictionary = request.duplicate(true)
	bad_size["deliverables"][0]["width"] = 64
	_check("dimension mismatch is rejected", not Validator.validate(bad_size, manifest, ROOT).get("ok", false))
	var bad_path := Validator.validate(request, manifest, "res://art/final/")
	_check("production asset path is rejected", not bad_path.get("ok", false))
	var bad_manifest: Dictionary = manifest.duplicate(true)
	bad_manifest["files"][0]["license"] = ""
	_check("missing license metadata is rejected", not Validator.validate(request, bad_manifest, ROOT).get("ok", false))
	var bad_name: Dictionary = manifest.duplicate(true)
	bad_name["files"][0]["filename"] = "../floor_wood.png"
	_check("path traversal filename is rejected", not Validator.validate(request, bad_name, ROOT).get("ok", false))
	print("======== ARTGEN AI import validator: tests completed ========")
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
