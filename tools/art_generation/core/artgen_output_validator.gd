extends RefCounted
## Validates generator result metadata and generated PNG files before success is reported.

const PREVIEW_ROOT := "res://artgen_preview/"


static func validate(result: Dictionary, recipe: Dictionary) -> Array[String]:
	var errors: Array[String] = []
	if not result.get("ok", false):
		errors.append("Generator result is not successful.")
		return errors
	var outputs: Variant = result.get("outputs", null)
	if typeof(outputs) != TYPE_ARRAY or outputs.is_empty():
		errors.append("Generator must return a non-empty outputs array.")
		return errors
	var declared: Array = recipe.get("outputs", [])
	var seen: Dictionary = {}
	for index in outputs.size():
		var output: Variant = outputs[index]
		if typeof(output) != TYPE_DICTIONARY:
			errors.append("Output entry %d must be an object." % index)
			continue
		var path := String(output.get("path", ""))
		var filename := String(output.get("filename", ""))
		if not path.begins_with(PREVIEW_ROOT) or path.contains("..") or path.contains("\\"):
			errors.append("Output path must remain inside %s: %s" % [PREVIEW_ROOT, path])
			continue
		if filename.is_empty() or filename != path.get_file() or not declared.has(filename):
			errors.append("Output filename is not declared by the recipe: %s" % filename)
			continue
		if seen.has(path):
			errors.append("Duplicate output path: %s" % path)
			continue
		seen[path] = true
		var absolute_path := ProjectSettings.globalize_path(path)
		if not FileAccess.file_exists(absolute_path):
			errors.append("Generated output file does not exist: %s" % path)
			continue
		var image := Image.new()
		var load_error := image.load(absolute_path)
		if load_error != OK:
			errors.append("Generated output is not a readable image: %s" % path)
			continue
		if image.get_width() != int(output.get("width", -1)) or image.get_height() != int(output.get("height", -1)):
			errors.append("Reported dimensions do not match PNG dimensions: %s" % path)
		var checksum := FileAccess.get_md5(absolute_path)
		if checksum.is_empty() or checksum != String(output.get("md5", "")):
			errors.append("Reported MD5 does not match generated file: %s" % path)
	if seen.size() != declared.size():
		errors.append("Generated output count (%d) does not match recipe declaration (%d)." % [seen.size(), declared.size()])
	return errors
