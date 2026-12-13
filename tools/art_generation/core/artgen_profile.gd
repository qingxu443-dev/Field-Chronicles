extends RefCounted
class_name ArtgenProfile
## Typed access layer for validated ARTGEN Profile dictionaries.
## Schema v1 is the only supported profile format. Migration is explicit, never silent.

const ConfigLoader = preload("res://tools/art_generation/core/artgen_config_loader.gd")
const SUPPORTED_SCHEMA_VERSION := 1

var _data: Dictionary = {}


func _init(profile_data: Dictionary = {}) -> void:
	_data = profile_data.duplicate(true)


static func create(profile_data: Variant) -> Dictionary:
	if typeof(profile_data) != TYPE_DICTIONARY:
		return {"ok": false, "errors": ["Profile data must be a Dictionary."]}
	var errors: Array[String] = ConfigLoader.validate_profile(profile_data)
	if not errors.is_empty():
		return {"ok": false, "errors": errors}
	return {"ok": true, "profile": ArtgenProfile.new(profile_data), "errors": []}


func get_profile_id() -> String:
	return String(_data.get("profile_id", ""))


func get_profile_version() -> int:
	return int(_data.get("profile_version", 0))


func get_schema_version() -> int:
	return int(_data.get("schema_version", 0))


func get_base_tile_px() -> int:
	return int(_data.get("base_tile_px", 32))


func get_large_object_cell_px() -> int:
	return int(_data.get("large_object_cell_px", 64))


func get_palette_color(key: String, fallback: Color = Color.WHITE, season: String = "") -> Color:
	var palette: Dictionary = _data.get("palette", {})
	if not season.is_empty():
		var seasonal: Dictionary = _data.get("seasonal_palette_overrides", {})
		var overrides: Dictionary = seasonal.get(season, {})
		if overrides.has(key):
			return Color(String(overrides[key]))
	if palette.has(key):
		return Color(String(palette[key]))
	return fallback


func get_palette(season: String = "") -> Dictionary:
	var palette: Dictionary = _data.get("palette", {}).duplicate(true)
	var seasonal: Dictionary = _data.get("seasonal_palette_overrides", {})
	var overrides: Dictionary = seasonal.get(season, {})
	for key in overrides:
		palette[key] = overrides[key]
	return palette


func get_style() -> Dictionary:
	return {
		"outline_mode": String(_data.get("outline_mode", "soft_dark")),
		"contrast": String(_data.get("contrast", "medium")),
		"shading_steps": int(_data.get("shading_steps", 3)),
		"texture_density": float(_data.get("texture_density", 0.35)),
		"pixel_cluster_scale": int(_data.get("pixel_cluster_scale", 2))
	}


func to_manifest_data() -> Dictionary:
	return {
		"profile_id": get_profile_id(),
		"profile_version": get_profile_version(),
		"schema_version": get_schema_version(),
		"base_tile_px": get_base_tile_px(),
		"large_object_cell_px": get_large_object_cell_px(),
		"palette": _data.get("palette", {}).duplicate(true),
		"style": get_style()
	}


static func migration_policy() -> Dictionary:
	return {
		"supported_schema_versions": [SUPPORTED_SCHEMA_VERSION],
		"automatic_migration": false,
		"policy": "Reject unsupported versions. Add a versioned migration function and fixture tests before accepting a new schema."
	}
