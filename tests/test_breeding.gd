extends Node
## P4b 育种/谱系测试
## 覆盖：原种生成、突变性状、生长/耐旱/产量系数进入模拟、人工杂交、异作物拒绝、
## 世代上限、自然授粉、存档往返、v18→v19 迁移、老地块回填当前品种。
## 运行：godot --headless --path <project> res://tests/test_breeding.tscn

var passed := 0
var failed := 0
var lines: Array = []

const RECT := Rect2i(60, 4, 4, 2)
const SLOT := 3


func _ready() -> void:
	print("======== 沃野纪事 育种与谱系测试（P4b）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.delete_slot(SLOT)
	SaveManager.start_new_game()
	SoilManager.build_farm(RECT)
	_test_base_varieties()
	_test_mutation_traits()
	_test_traits_enter_growth()
	_test_manual_cross()
	_test_cross_guards()
	_test_natural_pollination()
	_test_serialize_roundtrip()
	_test_save_roundtrip()
	_test_migration()
	_test_legacy_soil_backfill()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 育种谱系通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _mutated(crop_id: String) -> String:
	var old := BreedingManager.mutation_chance
	BreedingManager.mutation_chance = 1.0
	var r := BreedingManager.natural_pollinate(crop_id, BreedingManager.active_variety(crop_id), true)
	BreedingManager.mutation_chance = old
	if not bool(r.get("ok", false)):
		return ""
	return String((r.get("variety", {}) as Dictionary).get("id", ""))


func _test_base_varieties() -> void:
	lines.append("[P4b] 原种")
	_check("每种作物都有原种", BreedingManager.varieties_for_crop("wheat").size() >= 1)
	_check("原种世代为 0", int(BreedingManager.variety("base:wheat").get("generation", -1)) == 0)
	_check("原种为稳定品种", bool(BreedingManager.variety("base:wheat").get("stable", false)))
	_check("默认当前品种为原种", BreedingManager.active_variety("wheat") == "base:wheat")
	_check("原种长势系数 1.0", is_equal_approx(BreedingManager.growth_multiplier("base:wheat"), 1.0))
	_check("原种产量系数 1.0", is_equal_approx(BreedingManager.yield_multiplier("base:wheat"), 1.0))


func _test_mutation_traits() -> void:
	lines.append("[P4b] 突变与性状")
	var id := _mutated("wheat")
	_check("突变产生子代", id != "")
	_check("子代世代为 1", int(BreedingManager.variety(id).get("generation", -1)) == 1)
	_check("子代记录亲本", (BreedingManager.variety(id).get("parents", []) as Array).size() == 2)
	_check("长势系数提高", BreedingManager.growth_multiplier(id) > 1.0)
	_check("耐旱系数提高", BreedingManager.water_multiplier(id) > 1.0)
	_check("产量系数提高", BreedingManager.yield_multiplier(id) > 1.0)
	_check("性状摘要含四项", (BreedingManager.trait_summary(id) as Dictionary).size() >= 6)


func _test_traits_enter_growth() -> void:
	lines.append("[P4b] 性状进入模拟")
	var base := _mutated("wheat")
	_check("可创建测试改良种", base != "")
	BreedingManager.set_active(base)
	var cell := Vector2i(RECT.position.x, RECT.position.y)
	SoilManager.set_crop(cell, "wheat", 1)
	var c := SoilManager.get_cell(cell)
	_check("地块记录品种 ID", String(c.variety_id) == base)
	var def := CropManager.get_def("wheat")
	var improved := CropManager.growth_delta(c, def, 10.0, 20.0)
	BreedingManager.set_active("base:wheat")
	SoilManager.set_crop(cell, "wheat", 1)
	var plain := CropManager.growth_delta(c, def, 10.0, 20.0)
	_check("改良种生长更快", improved > plain, "improved=%f plain=%f" % [improved, plain])
	_check("地块品种随当前品种回填", String(c.variety_id) == "base:wheat")
	SoilManager.clear_crop(cell)
	_check("收割后清空品种", String(c.variety_id) == "")


func _test_manual_cross() -> void:
	lines.append("[P4b] 人工杂交")
	var a := _mutated("carrot")
	var b := _mutated("carrot")
	_check("两个亲本不同", a != "" and b != "" and a != b)
	var r := BreedingManager.cross(a, b)
	_check("杂交成功", bool(r.get("ok", false)), String(r.get("reason", "")))
	var child: Dictionary = r.get("variety", {})
	_check("子代世代 2", int(child.get("generation", 0)) == 2)
	_check("亲本记录正确", (child.get("parents", []) as Array) == [a, b])
	_check("子代进入谱系", BreedingManager.varieties.has(String(child.get("id", ""))))
	var loci: Dictionary = child.get("loci", {})
	_check("每个位点有两个等位基因", bool(loci.size() > 0) and (loci.values()[0] as Array).size() == 2)


func _test_cross_guards() -> void:
	lines.append("[P4b] 杂交边界")
	var wheat := _mutated("wheat")
	var carrot := _mutated("carrot")
	_check("异作物拒绝", String(BreedingManager.cross(wheat, carrot).get("reason", "")) == "crop_mismatch")
	_check("同品种拒绝", String(BreedingManager.cross(wheat, wheat).get("reason", "")) == "same_variety")
	_check("未知品种拒绝", String(BreedingManager.cross("nope", wheat).get("reason", "")) == "unknown_variety")
	var old_max := BreedingManager.max_generation
	BreedingManager.max_generation = 1
	_check("世代上限拒绝", String(BreedingManager.cross(wheat, _mutated("wheat")).get("reason", "")) == "generation_limit")
	BreedingManager.max_generation = old_max


func _test_natural_pollination() -> void:
	lines.append("[P4b] 自然授粉")
	var before := BreedingManager.varieties.size()
	var r := BreedingManager.natural_pollinate("tomato", BreedingManager.active_variety("tomato"), true)
	_check("强制自然授粉成功", bool(r.get("ok", false)), String(r.get("reason", "")))
	_check("自然授粉新增品种", BreedingManager.varieties.size() > before)
	var source := String((r.get("variety", {}) as Dictionary).get("id", ""))
	BreedingManager.set_active(source)
	_check("可切换当前品种", BreedingManager.active_variety("tomato") == source)


func _test_serialize_roundtrip() -> void:
	lines.append("[P4b] 存档序列化")
	var id := _mutated("pumpkin")
	BreedingManager.set_active(id)
	var snap := BreedingManager.serialize()
	BreedingManager.reset_new_game()
	_check("重置后只剩原种", BreedingManager.varieties_for_crop("pumpkin").size() == 1)
	BreedingManager.deserialize(snap)
	_check("品种恢复", BreedingManager.varieties.has(id))
	_check("当前品种恢复", BreedingManager.active_variety("pumpkin") == id)
	_check("谱系恢复", (BreedingManager.variety(id).get("lineage", []) as Array).size() >= 2)


func _test_save_roundtrip() -> void:
	lines.append("[P4b] 整档往返")
	var id := _mutated("lettuce")
	BreedingManager.set_active(id)
	var sv := SaveManager.save_game(SLOT, true)
	_check("存档成功", bool(sv.get("ok", false)), String(sv.get("message", "")))
	BreedingManager.set_active("base:lettuce")
	var ld := SaveManager.load_game(SLOT)
	_check("读档成功", bool(ld.get("ok", false)), String(ld.get("message", "")))
	_check("读档恢复当前品种", BreedingManager.active_variety("lettuce") == id)
	_check("读档恢复谱系", BreedingManager.varieties.has(id))


func _test_migration() -> void:
	lines.append("[P4b] v18→v21 迁移")
	var injected := _mutated("wheat")
	BreedingManager.set_active(injected)
	var old := {"version": 18, "calendar": {"day_index": 10}, "economy": {"money": 0}}
	var out := SaveManager.migrate(old)
	_check("版本升到最新 v%d" % SaveManager.SAVE_VERSION, int(out.get("version", 0)) == SaveManager.SAVE_VERSION)
	_check("迁移补育种块", out.has("breeding"))
	_check("迁移不伪造品种", (out.get("breeding", {}) as Dictionary).get("varieties", []).size() == CropManager.order.size())
	_check("迁移不复制当前改良种", not (out.get("breeding", {}) as Dictionary).get("varieties", []).any(func(v): return String((v as Dictionary).get("id", "")) == injected))


func _test_legacy_soil_backfill() -> void:
	lines.append("[P4b] 老地块回填")
	SoilManager.deserialize({"cells": [{"c": [RECT.position.x, RECT.position.y], "t": true, "id": "wheat", "g": 0.4}]})
	var c := SoilManager.get_cell(Vector2i(RECT.position.x, RECT.position.y))
	_check("老地块仍能读到作物", c != null and String(c.crop_id) == "wheat")
	_check("老地块品种回填为当前品种", c != null and String(c.variety_id) != "")
