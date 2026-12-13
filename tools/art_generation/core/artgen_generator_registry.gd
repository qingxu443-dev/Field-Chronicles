extends RefCounted
## Central allowlist and invocation contract for ARTGEN generators.

const TerrainGenerator = preload("res://tools/art_generation/generators/terrain_atlas_generator.gd")
const BuildingGenerator = preload("res://tools/art_generation/generators/building_sprite_generator.gd")
const CropGenerator = preload("res://tools/art_generation/generators/crop_atlas_generator.gd")
const WaterFacilityGenerator = preload("res://tools/art_generation/generators/water_facility_generator.gd")

const REGISTRY := {
	"terrain_atlas": {
		"version": "1.0.0",
		"script": TerrainGenerator,
		"description": "Four-season 8x4 terrain atlas preview."
	},
	"building_sprite": {
		"version": "1.0.0",
		"script": BuildingGenerator,
		"description": "Single transparent building concept preview."
	},
	"crop_atlas": {
		"version": "1.0.0",
		"script": CropGenerator,
		"description": "Eight-crop six-stage atlas preview."
	},
	"water_facility": {
		"version": "1.0.0",
		"script": WaterFacilityGenerator,
		"description": "Five isolated water infrastructure concept sprites."
	}
}


static func has_generator(generator_id: String) -> bool:
	return REGISTRY.has(generator_id)


static func get_generator_ids() -> Array[String]:
	var ids: Array[String] = []
	for key in REGISTRY.keys():
		ids.append(String(key))
	ids.sort()
	return ids


static func get_metadata(generator_id: String) -> Dictionary:
	if not REGISTRY.has(generator_id):
		return {}
	var entry: Dictionary = REGISTRY[generator_id]
	return {
		"generator_id": generator_id,
		"generator_version": String(entry["version"]),
		"description": String(entry["description"])
	}


static func generate(profile: Dictionary, recipe: Dictionary) -> Dictionary:
	var generator_id := String(recipe.get("generator_id", ""))
	if not REGISTRY.has(generator_id):
		return {"ok": false, "errors": ["Generator is not registered: %s" % generator_id]}
	var entry: Dictionary = REGISTRY[generator_id]
	if String(recipe.get("generator_version", "")) != String(entry["version"]):
		return {"ok": false, "errors": ["Recipe generator_version does not match registered version for %s." % generator_id]}
	var generator_script = entry["script"]
	return generator_script.generate(profile, recipe)
