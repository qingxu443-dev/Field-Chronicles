extends RefCounted
## ARTGEN GeneratorRegistry —— 只允许显式白名单生成器，不接受脚本路径或表达式。

const TerrainAtlas = preload("res://tools/art_generation/generators/terrain_atlas_generator.gd")
const CropAtlas = preload("res://tools/art_generation/generators/crop_atlas_generator.gd")
const BuildingAtlas = preload("res://tools/art_generation/generators/building_atlas_generator.gd")
const ItemIconAtlas = preload("res://tools/art_generation/generators/item_icon_atlas_generator.gd")
const InfrastructureAtlas = preload("res://tools/art_generation/generators/infrastructure_atlas_generator.gd")

const ENTRIES := {
	"terrain_atlas": {
		"script": TerrainAtlas,
		"version": "1.0.0",
	},
	"crop_atlas": {
		"script": CropAtlas,
		"version": "1.0.0",
	},
	"building_atlas": {
		"script": BuildingAtlas,
		"version": "1.0.0",
	},
	"item_icon_atlas": {
		"script": ItemIconAtlas,
		"version": "1.0.0",
	},
	"infrastructure_atlas": {
		"script": InfrastructureAtlas,
		"version": "1.0.0",
	},
}


static func has_generator(generator_id: String) -> bool:
	return ENTRIES.has(generator_id)


static func version_of(generator_id: String) -> String:
	if not ENTRIES.has(generator_id):
		return ""
	return String((ENTRIES[generator_id] as Dictionary).get("version", ""))


static func ids() -> Array:
	var out: Array = ENTRIES.keys()
	out.sort()
	return out


static func resolve(generator_id: String, generator_version: String) -> Dictionary:
	if not ENTRIES.has(generator_id):
		return {"ok": false, "error": "unknown_generator",
			"message": "生成器不在白名单：%s" % generator_id}
	var entry: Dictionary = ENTRIES[generator_id]
	var expected := String(entry.get("version", ""))
	if generator_version != expected:
		return {"ok": false, "error": "generator_version_mismatch",
			"message": "生成器 %s 版本为 %s，配置要求 %s" % [generator_id, expected, generator_version]}
	return {"ok": true, "script": entry.get("script"), "version": expected}
