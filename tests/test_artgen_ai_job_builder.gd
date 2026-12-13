extends SceneTree

const Builder = preload("res://tools/art_generation/core/artgen_ai_job_builder.gd")


func _initialize() -> void:
	var request_file := FileAccess.open("res://tools/art_generation/ai_requests/house_interior_set_v1.json", FileAccess.READ)
	_check("request template exists", request_file != null)
	var request: Variant = JSON.parse_string(request_file.get_as_text())
	request_file.close()
	_check("request template parses", typeof(request) == TYPE_DICTIONARY)
	var result: Dictionary = Builder.build_jobs(request)
	_check("all eight jobs build", result.get("ok", false) and result.get("jobs", []).size() == 8, str(result.get("errors", [])))
	var first: Dictionary = result.get("jobs", [])[0]
	_check("job includes exact output dimensions", first.get("width", 0) == 32 and first.get("height", 0) == 32)
	_check("job forbids production writes", first.get("production_write_allowed", true) == false)
	_check("job output stays in staging", str(first.get("output_path", "")).begins_with("res://artgen_preview/ai_import/"))
	_check("prompt includes asset purpose", str(first.get("prompt", "")).contains("seamless floor tile"))
	var invalid: Dictionary = request.duplicate(true)
	invalid["deliverables"][0]["width"] = 0
	_check("invalid dimensions are rejected", not Builder.build_jobs(invalid).get("ok", false))
	var duplicate: Dictionary = request.duplicate(true)
	duplicate["deliverables"][1]["id"] = duplicate["deliverables"][0]["id"]
	_check("duplicate IDs are rejected", not Builder.build_jobs(duplicate).get("ok", false))
	print("======== ARTGEN AI job builder: tests completed ========")
	quit(0)


func _check(label: String, condition: bool, detail: String = "") -> void:
	if condition:
		print("[PASS] ", label)
	else:
		printerr("[FAIL] ", label, " ", detail)
		quit(1)
