extends RefCounted
## Validates externally generated PNGs against an ARTGEN AI request and source manifest.
## This validator never copies files into production paths.

const STAGING_PREFIX := "res://artgen_preview/ai_import/"
const REQUIRED_SOURCE_FIELDS := [
	"provider", "model", "model_version", "prompt", "generated_at",
	"source", "license", "usage_rights"
]


static func validate(request: Dictionary, source_manifest: Dictionary, staging_root: String) -> Dictionary:
	var errors: Array[String] = []
	var request_id := String(request.get("request_id", ""))
	if request_id.is_empty() or not request_id.is_valid_identifier():
		errors.append("Request ID must be a non-empty identifier.")
	if not staging_root.begins_with(STAGING_PREFIX) or staging_root.contains("..") or staging_root.contains("\\"):
		errors.append("Import staging root must remain inside %s." % STAGING_PREFIX)
	if String(request.get("output_policy", {}).get("production_root_forbidden", false)) != "true":
		errors.append("Request must forbid writing to production asset roots.")
	var expected_root := STAGING_PREFIX.path_join(request_id)
	if staging_root.trim_suffix("/") != expected_root:
		errors.append("Staging root must match request ID: %s" % expected_root)
	var deliverables: Array = request.get("deliverables", [])
	if deliverables.is_empty():
		errors.append("Request has no deliverables.")
	var manifest_id := String(source_manifest.get("request_id", ""))
	if manifest_id != request_id:
		errors.append("Source manifest request_id does not match request.")
	var manifest_items: Variant = source_manifest.get("files", null)
	if typeof(manifest_items) != TYPE_ARRAY:
		errors.append("Source manifest must contain a files array.")
		manifest_items = []
	var manifest_by_id: Dictionary = {}
	for item in manifest_items:
		if typeof(item) != TYPE_DICTIONARY:
			errors.append("Every source manifest file entry must be an object.")
			continue
		var item_id := String(item.get("deliverable_id", ""))
		if item_id.is_empty() or manifest_by_id.has(item_id):
			errors.append("Source manifest has an empty or duplicate deliverable_id: %s" % item_id)
			continue
		manifest_by_id[item_id] = item
	var seen_ids: Dictionary = {}
	var validated: Array[Dictionary] = []
	for deliverable in deliverables:
		if typeof(deliverable) != TYPE_DICTIONARY:
			errors.append("Every deliverable must be an object.")
			continue
		var asset_id := String(deliverable.get("id", ""))
		if asset_id.is_empty() or seen_ids.has(asset_id):
			errors.append("Request has an empty or duplicate deliverable ID: %s" % asset_id)
			continue
		seen_ids[asset_id] = true
		if not manifest_by_id.has(asset_id):
			errors.append("Missing source manifest entry: %s" % asset_id)
			continue
		var record: Dictionary = manifest_by_id[asset_id]
		for field in REQUIRED_SOURCE_FIELDS:
			if String(record.get(field, "")).strip_edges().is_empty():
				errors.append("%s is missing source field: %s" % [asset_id, field])
		var filename := String(record.get("filename", asset_id + ".png"))
		if filename != asset_id + ".png" or filename.contains("/") or filename.contains("\\"):
			errors.append("%s has an unsafe or unexpected filename." % asset_id)
			continue
		var virtual_path := staging_root.path_join(filename)
		var absolute_path := ProjectSettings.globalize_path(virtual_path)
		var normalized_path := absolute_path.simplify_path()
		var normalized_root := ProjectSettings.globalize_path(staging_root).simplify_path().trim_suffix("/") + "/"
		if not normalized_path.begins_with(normalized_root):
			errors.append("%s resolves outside the staging directory." % asset_id)
			continue
		if not FileAccess.file_exists(normalized_path):
			errors.append("Missing PNG file: %s" % virtual_path)
			continue
		var image := Image.new()
		if image.load(normalized_path) != OK:
			errors.append("Cannot decode PNG: %s" % virtual_path)
			continue
		var expected_width := int(deliverable.get("width", 0))
		var expected_height := int(deliverable.get("height", 0))
		if image.get_width() != expected_width or image.get_height() != expected_height:
			errors.append("%s dimensions are %dx%d; expected %dx%d." % [asset_id, image.get_width(), image.get_height(), expected_width, expected_height])
		if not image.has_alpha():
			errors.append("%s PNG has no alpha channel." % asset_id)
		else:
			var transparent_pixels := 0
			var nontransparent_pixels := 0
			for y in image.get_height():
				for x in image.get_width():
					if image.get_pixel(x, y).a < 0.01:
						transparent_pixels += 1
					else:
						nontransparent_pixels += 1
			if transparent_pixels == 0:
				errors.append("%s has an alpha channel but no transparent pixels." % asset_id)
			if nontransparent_pixels == 0:
				errors.append("%s is fully transparent." % asset_id)
		var expected_hash := String(record.get("sha256", "")).to_lower()
		var actual_hash := _sha256(normalized_path)
		if expected_hash.length() != 64 or actual_hash != expected_hash:
			errors.append("%s SHA-256 does not match source manifest." % asset_id)
		validated.append({
			"deliverable_id": asset_id,
			"path": virtual_path,
			"width": image.get_width(),
			"height": image.get_height(),
			"sha256": actual_hash
		})
	for manifest_id_value in manifest_by_id.keys():
		if not seen_ids.has(manifest_id_value):
			errors.append("Source manifest contains undeclared deliverable: %s" % manifest_id_value)
	return {
		"ok": errors.is_empty() and validated.size() == deliverables.size(),
		"errors": errors,
		"validated_files": validated
	}


static func _sha256(path: String) -> String:
	var context := HashingContext.new()
	if context.start(HashingContext.HASH_SHA256) != OK:
		return ""
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	while not file.eof_reached():
		var chunk := file.get_buffer(65536)
		if chunk.is_empty():
			break
		context.update(chunk)
	file.close()
	return context.finish().hex_encode()
