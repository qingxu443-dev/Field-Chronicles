extends Node
## P4 土壤 N/P/K 与轮作测试
## 覆盖：11 个现有作物的科属/吸收量、三种土的底肥、缺素减速、按生长进度扣养分、
## 轮作系数（换科/连作/连两茬）、休耕回补、存档往返与老档兼容、下限不为负。
## 运行：godot --headless --path <project> res://tests/test_soil_nutrients.tscn

var passed := 0
var failed := 0
var lines: Array = []

const RECT := Rect2i(40, 4, 6, 2)


func _ready() -> void:
	print("======== 沃野纪事 土壤养分与轮作测试（P4）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_test_crop_data()
	_test_soil_data()
	_test_build_farm()
	_test_nutrient_factor()
	_test_growth_slowdown()
	_test_consume()
	_test_grow_pass_consumes()
	_test_rotation_factor()
	_test_rotation_history()
	_test_fallow_regen()
	_test_serialize_roundtrip()
	_test_legacy_save()
	_test_floor()
	_test_soybean()
	_test_legume_rotation()
	_test_compost_item()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 土壤养分组通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 6 * 60
	TimeManager.world_minutes_total = 6 * 60
	SoilManager.build_farm(RECT)


func _cell(i: int) -> SoilManager.SoilCell:
	return SoilManager.get_cell(Vector2i(RECT.position.x + i, RECT.position.y))


func _test_crop_data() -> void:
	var families := {}
	var ok := true
	for id in CropManager.order:
		var d: Dictionary = CropManager.get_def(id)
		var fam := String(d.get("family", ""))
		var nut: Dictionary = d.get("nutrients", {})
		if fam == "" or nut.is_empty() or not nut.has("n") or not nut.has("p") or not nut.has("k"):
			ok = false
		families[fam] = true
	_check("12 个作物（含大豆）都有科属与 N/P/K 吸收量", ok and CropManager.order.size() == 12, "ids=%d" % CropManager.order.size())
	_check("现有作物覆盖 7 个科属", families.size() == 7, str(families.keys()))
	_check("硬粒小麦与小麦同科（可互相轮作参照）",
		String(CropManager.get_def("wheat_durum").get("family", "")) == "cereal")


func _test_soil_data() -> void:
	var ok := true
	for sid in ["sand", "clay", "loam"]:
		var d: Dictionary = SoilManager.defs.get(sid, {})
		if not d.has("n") or not d.has("p") or not d.has("k"):
			ok = false
	_check("三种土都带 N/P/K 底肥", ok)
	var sand: Dictionary = SoilManager.defs.get("sand", {})
	var loam: Dictionary = SoilManager.defs.get("loam", {})
	_check("砂土底肥低于壤土", float(sand.get("n", 0)) < float(loam.get("n", 0)))


func _test_build_farm() -> void:
	_fresh()
	var c := _cell(0)
	var sd: Dictionary = SoilManager.defs.get(c.soil_type, {})
	_check("新建农田按土壤类型铺底肥",
		is_equal_approx(c.n, float(sd.get("n", 60.0))) and is_equal_approx(c.k, float(sd.get("k", 60.0))),
		"n=%.1f k=%.1f" % [c.n, c.k])
	_check("新格子没有轮作历史", c.rotation.is_empty() and c.last_family == "")


func _test_nutrient_factor() -> void:
	var def: Dictionary = CropManager.get_def("wheat")
	var c := _cell(1)
	SoilManager.set_nutrients(c.cell, 80, 80, 80)
	_check("养分充足时乘数为 1", is_equal_approx(SoilManager.nutrient_factor(c, def), 1.0))
	SoilManager.set_nutrients(c.cell, 10, 80, 80)
	_check("缺氮时乘数触底 0.35", is_equal_approx(SoilManager.nutrient_factor(c, def), 0.35),
		str(SoilManager.nutrient_factor(c, def)))
	SoilManager.set_nutrients(c.cell, 16, 80, 80)
	var mid := SoilManager.nutrient_factor(c, def)
	_check("16 点处于线性中段", mid > 0.35 and mid < 1.0, "%.3f" % mid)
	_check("缺素提示指出氮", SoilManager.missing_nutrient(c, def) == "n")


func _test_growth_slowdown() -> void:
	_fresh()
	var def: Dictionary = CropManager.get_def("wheat")
	var poor := _cell(2)
	var rich := _cell(3)
	for cl in [poor, rich]:
		cl.tilled = true
		cl.moisture = 0.8
		cl.crop_id = "wheat"
	SoilManager.set_nutrients(poor.cell, 5, 5, 5)
	SoilManager.set_nutrients(rich.cell, 80, 80, 80)
	var gp := CropManager.growth_delta(poor, def, 600.0, 20.0)
	var gr := CropManager.growth_delta(rich, def, 600.0, 20.0)
	_check("缺素地块生长明显慢于足肥地块", gp < gr * 0.5, "poor=%.6f rich=%.6f" % [gp, gr])
	_check("足肥地块轮作无历史时不吃惩罚", is_equal_approx(SoilManager.rotation_factor_for(rich, def), 1.0))


func _test_consume() -> void:
	_fresh()
	var def: Dictionary = CropManager.get_def("wheat")
	var c := _cell(0)
	c.tilled = true
	SoilManager.set_nutrients(c.cell, 50, 50, 50)
	# P4h：实际扣减 = 定义吸收量 × 有机质保持系数（OM 越低越抱不住养分）
	var hold := SoilManager.om_hold_multiplier(c)
	SoilManager.consume_growth(c, def, 0.5)
	_check("半季扣除一半吸收量",
		is_equal_approx(c.n, 50.0 - 9.0 * hold) and is_equal_approx(c.p, 50.0 - 4.0 * hold)
		and is_equal_approx(c.k, 50.0 - 5.0 * hold),
		"n=%.2f p=%.2f k=%.2f hold=%.4f" % [c.n, c.p, c.k, hold])
	SoilManager.consume_growth(c, def, 0.5)
	# 半季之间 OM 自己也会掉一点点，hold 随之微变，所以这里用 0.05 的容差而不是精确相等
	_check("整季扣完恰好等于定义吸收量", absf(c.n - (50.0 - 18.0 * hold)) < 0.05,
		"n=%.3f 期望≈%.3f" % [c.n, 50.0 - 18.0 * hold])


func _test_grow_pass_consumes() -> void:
	_fresh()
	var def: Dictionary = CropManager.get_def("carrot")
	var c := _cell(4)
	c.tilled = true
	c.moisture = 0.8
	c.crop_id = "carrot"
	SoilManager.set_nutrients(c.cell, 60, 60, 60)
	c.growth = 0.0
	var before_n := c.n
	CropManager.grow_pass(6.0 * 1440.0, 20.0)
	_check("一整季生长后养分下降", c.n < before_n - 1.0, "n %.2f→%.2f growth %.3f" % [before_n, c.n, c.growth])
	_check("生长进度不超过 1", c.growth <= 1.0)
	_check("氮不会被扣成负数", c.n >= 0.0)


func _test_rotation_factor() -> void:
	_fresh()
	var c := _cell(0)
	var wheat: Dictionary = CropManager.get_def("wheat")
	var tomato: Dictionary = CropManager.get_def("tomato")
	c.rotation.clear()
	_check("无历史轮作系数 1.0", is_equal_approx(SoilManager.rotation_factor_for(c, wheat), 1.0))
	c.rotation = ["solanaceous"]
	_check("换科 +4%", is_equal_approx(SoilManager.rotation_factor_for(c, wheat), SoilManager.ROTATION_DIFFERENT))
	c.rotation = ["cereal"]
	_check("同科连作 -8%", is_equal_approx(SoilManager.rotation_factor_for(c, wheat), SoilManager.ROTATION_SAME))
	c.rotation = ["cereal", "cereal"]
	_check("连续两茬同科 -15%", is_equal_approx(SoilManager.rotation_factor_for(c, wheat), SoilManager.ROTATION_MONO))
	c.rotation = ["cereal", "solanaceous", "leafy"]
	_check("只看紧邻上一茬（换科仍 +4%）",
		is_equal_approx(SoilManager.rotation_factor_for(c, tomato), SoilManager.ROTATION_DIFFERENT))


func _test_rotation_history() -> void:
	_fresh()
	var c := _cell(5)
	c.tilled = true
	SoilManager.set_crop(c.cell, "wheat", 1)
	c.growth = 1.0
	SoilManager.clear_crop(c.cell)
	_check("收获后记录上一茬科属", c.rotation == ["cereal"] and c.last_family == "cereal", str(c.rotation))
	SoilManager.set_crop(c.cell, "corn", 2)
	c.growth = 1.0
	SoilManager.clear_crop(c.cell)
	SoilManager.set_crop(c.cell, "lettuce", 3)
	c.growth = 1.0
	SoilManager.clear_crop(c.cell)
	SoilManager.set_crop(c.cell, "tomato", 4)
	c.growth = 1.0
	SoilManager.clear_crop(c.cell)
	_check("轮作历史最多保留 3 茬", c.rotation.size() == 3, str(c.rotation))
	_check("历史按时间顺序保留最近的", String(c.rotation[2]) == "solanaceous")


func _test_fallow_regen() -> void:
	_fresh()
	var c := _cell(1)
	c.tilled = true
	SoilManager.set_nutrients(c.cell, 10, 10, 10)
	SoilManager.simulate(1440.0, 20.0, false)
	_check("休耕一天回补 N/P/K", c.n > 10.0 and c.p > 10.0 and c.k > 10.0,
		"n=%.2f p=%.2f k=%.2f" % [c.n, c.p, c.k])
	c.n = 99.9
	SoilManager.simulate(1440.0, 20.0, false)
	_check("回补不超过 100 上限", c.n <= 100.0)


func _test_serialize_roundtrip() -> void:
	_fresh()
	var c := _cell(2)
	c.tilled = true
	SoilManager.set_nutrients(c.cell, 71.5, 33.25, 8.0)
	SoilManager.set_crop(c.cell, "wheat", 3)
	c.rotation = ["leafy", "root"]
	c.last_family = "root"
	var data := SoilManager.serialize()
	SoilManager.build_farm(Rect2i(90, 90, 2, 2))
	SoilManager.deserialize(data)
	var back := SoilManager.get_cell(c.cell)
	_check("读档恢复 N/P/K", back != null and is_equal_approx(back.n, 71.5) and is_equal_approx(back.p, 33.25) and is_equal_approx(back.k, 8.0),
		"" if back == null else "n=%.2f p=%.2f k=%.2f" % [back.n, back.p, back.k])
	_check("读档恢复轮作历史", back != null and back.rotation == ["leafy", "root"] and back.last_family == "root")


func _test_legacy_save() -> void:
	_fresh()
	var c := _cell(3)
	c.tilled = true
	c.soil_type = "loam"
	c.fertility = 0.9
	var legacy := {"cells": [{
		"c": [c.cell.x, c.cell.y], "t": true, "s": "loam", "m": 0.4, "f": 0.9,
		"id": "", "g": 0.0, "pd": 0, "lc": "wheat"
	}], "farm_rect": [RECT.position.x, RECT.position.y, RECT.size.x, RECT.size.y], "greenhouse": []}
	SoilManager.build_farm(Rect2i(90, 90, 2, 2))
	SoilManager.deserialize(legacy)
	var back := SoilManager.get_cell(c.cell)
	var sd: Dictionary = SoilManager.defs.get("loam", {})
	_check("老档没有 n/p/k 时按壤土底肥补齐", back != null and is_equal_approx(back.n, float(sd.get("n", 60.0))),
		"" if back == null else "n=%.2f" % back.n)
	_check("老档可从 lc 推出上一茬科属", back != null and back.last_family == "cereal")


func _test_floor() -> void:
	_fresh()
	var c := _cell(0)
	SoilManager.set_nutrients(c.cell, 0, 0, 0)
	var def: Dictionary = CropManager.get_def("pumpkin")
	SoilManager.consume_growth(c, def, 1.0)
	_check("零养分扣完不为负", c.n == 0.0 and c.p == 0.0 and c.k == 0.0)
	_check("零养分生长仍有 0.35 下限", is_equal_approx(SoilManager.nutrient_factor(c, def), SoilManager.NUTRIENT_MIN_FACTOR))


func _test_soybean() -> void:
	var d: Dictionary = CropManager.get_def("soybean")
	_check("大豆归豆科", String(d.get("family", "")) == "legume", str(d.get("family", "")))
	_check("大豆带固氮量", float(d.get("fix_n", 0.0)) == 7.0)
	_check("大豆有 5 个生长阶段", (d.get("stages", []) as Array).size() == 5)
	var c := _cell(0)
	c.tilled = true
	SoilManager.set_nutrients(c.cell, 50, 50, 50)
	SoilManager.consume_growth(c, d, 1.0)
	# P4h 起消耗要乘有机质保持系数（砂土 OM 低，养分更容易淋失），所以不再是精确 53/41/38，
	# 但"固氮 > 吸收"这个产品语义必须成立：氮净增，磷钾净减。
	_check("大豆整季净增氮（固氮 7 > 吸收 4）", c.n > 50.0, "n=%.2f" % c.n)
	_check("大豆整季仍消耗磷钾", c.p < 50.0 and c.k < 50.0, "p=%.2f k=%.2f" % [c.p, c.k])


func _test_legume_rotation() -> void:
	var c := _cell(1)
	var wheat: Dictionary = CropManager.get_def("wheat")
	c.rotation = ["legume"]
	_check("豆科茬口后种禾本科 +8%",
		is_equal_approx(SoilManager.rotation_factor_for(c, wheat), SoilManager.ROTATION_AFTER_LEGUME))
	c.rotation = ["legume", "legume"]
	_check("豆科连茬后再种豆科仍吃连作惩罚",
		is_equal_approx(SoilManager.rotation_factor_for(c, CropManager.get_def("soybean")), SoilManager.ROTATION_MONO))
	SoilManager.set_crop(c.cell, "soybean", 1)
	c.growth = 1.0
	SoilManager.clear_crop(c.cell)
	_check("收获大豆后记录 legume 茬口", String(c.last_family) == "legume")


func _test_compost_item() -> void:
	var d := InventoryManager.get_def("compost")
	_check("堆肥是肥料类物品", String(d.get("type", "")) == "fertilizer", str(d.get("type", "")))
	var nut: Dictionary = d.get("nutrient", {})
	_check("堆肥补氮磷钾各 8", int(nut.get("n", 0)) == 8 and int(nut.get("p", 0)) == 8 and int(nut.get("k", 0)) == 8)
	var c := _cell(2)
	c.tilled = true
	SoilManager.set_nutrients(c.cell, 30, 30, 30)
	var res := SoilManager.add_nutrients(c.cell, 8, 8, 8)
	_check("施肥接口生效", bool(res.get("ok", false)) and is_equal_approx(c.n, 38.0))
