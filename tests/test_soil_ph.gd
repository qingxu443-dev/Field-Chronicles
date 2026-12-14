extends Node
## P4h 土壤有机质（OM）与 pH 测试
## 覆盖：土类基准、pH 对 N/P/K 可吸收比例的钟形曲线、有机质对保水与养分保持的影响、
## 石灰/硫磺/草木灰/堆肥四种改良剂、休耕回升与自然酸化、存档往返与老档回填、台账报表。
## 运行：godot --headless --path <project> res://tests/test_soil_ph.tscn

var passed := 0
var failed := 0
var lines: Array = []

const RECT := Rect2i(40, 4, 8, 2)


func _ready() -> void:
	print("======== 沃野纪事 土壤 pH 与有机质测试（P4h）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_test_soil_defs()
	_test_init()
	_test_ph_curve()
	_test_ph_affects_nutrient_factor()
	_test_amendments()
	_test_amendment_limits()
	_test_om_water()
	_test_om_hold()
	_test_simulate()
	_test_labels_and_report()
	_test_serialize()
	_test_legacy_save()
	_test_items_and_market()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 土壤 pH 组通过 %d / 失败 %d ========" % [passed, failed])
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


## 按 x 相对位置找一块指定土类的地（左侧砂土、中部壤土、右侧黏土）
func _cell_of_type(t: String) -> SoilManager.SoilCell:
	for c in SoilManager.cells.values():
		if String(c.soil_type) == t:
			return c
	return null


func _test_soil_defs() -> void:
	var ok := true
	var om := {}
	var ph := {}
	for sid in ["sand", "clay", "loam"]:
		var d: Dictionary = SoilManager.defs.get(sid, {})
		if not d.has("om") or not d.has("ph"):
			ok = false
		om[sid] = float(d.get("om", -1))
		ph[sid] = float(d.get("ph", -1))
	_check("三种土都带有机质与 pH 基准", ok, str(om))
	_check("砂土有机质低于壤土", float(om.get("sand", 0)) < float(om.get("loam", 0)),
		"sand=%.1f loam=%.1f" % [float(om.get("sand", 0)), float(om.get("loam", 0))])
	_check("黏土偏酸、壤土近中性", float(ph.get("clay", 7)) < float(ph.get("loam", 7)),
		"clay=%.2f loam=%.2f" % [float(ph.get("clay", 7)), float(ph.get("loam", 7))])
	var loam: Dictionary = SoilManager.defs.get("loam", {})
	_check("壤土 pH 落在适种区间 5.8–7.2", float(loam.get("ph", 0)) >= 5.8 and float(loam.get("ph", 0)) <= 7.2)


func _test_init() -> void:
	_fresh()
	var loam := _cell_of_type("loam")
	var d: Dictionary = SoilManager.defs.get("loam", {})
	_check("新农田按土类初始化有机质与 pH",
		loam != null and is_equal_approx(loam.om, float(d.get("om", 0.0)))
		and is_equal_approx(loam.ph, float(d.get("ph", 0.0))),
		"om=%.1f ph=%.2f" % [loam.om if loam != null else -1.0, loam.ph if loam != null else -1.0])


func _test_ph_curve() -> void:
	_fresh()
	var c := _cell(0)
	c.ph = SoilManager.PH_IDEAL
	_check("pH 6.5 时磷可全额吸收", is_equal_approx(SoilManager.ph_availability(c, "p"), 1.0),
		"%.3f" % SoilManager.ph_availability(c, "p"))
	c.ph = 5.0
	var p_acid := SoilManager.ph_availability(c, "p")
	_check("强酸锁磷：pH 5.0 时磷吸收显著下降", p_acid < 0.75, "%.3f" % p_acid)
	_check("强酸下磷比氮更受限", p_acid < SoilManager.ph_availability(c, "n"),
		"p=%.3f n=%.3f" % [p_acid, SoilManager.ph_availability(c, "n")])
	c.ph = 8.2
	var n_alk := SoilManager.ph_availability(c, "n")
	_check("偏碱抑氮：pH 8.2 时氮吸收下降", n_alk < 0.8, "%.3f" % n_alk)
	_check("钾对酸碱更宽容（pH 8.2 时仍高于氮）", SoilManager.ph_availability(c, "k") > n_alk,
		"k=%.3f n=%.3f" % [SoilManager.ph_availability(c, "k"), n_alk])
	c.ph = 6.5
	_check("可吸收比例永不高于 1", SoilManager.ph_availability(c, "n") <= 1.0)


func _test_ph_affects_nutrient_factor() -> void:
	_fresh()
	var def: Dictionary = CropManager.get_def("wheat")
	var c := _cell(1)
	# 养分给到"刚好够"的水平（40），才不会因为余量大而把 pH 的惩罚掩盖掉
	SoilManager.set_nutrients(c.cell, 40, 40, 40)
	c.ph = 6.5
	var good := SoilManager.nutrient_factor(c, def)
	c.ph = 4.8
	var bad := SoilManager.nutrient_factor(c, def)
	_check("同样的 N/P/K，酸性土里生长乘数更低", bad < good, "good=%.3f bad=%.3f" % [good, bad])
	_check("酸化后仍守住 0.35 下限", bad >= SoilManager.NUTRIENT_MIN_FACTOR, "%.3f" % bad)


func _test_amendments() -> void:
	_fresh()
	var c := _cell(0)
	c.tilled = true
	c.ph = 5.4
	var lime: Dictionary = _item_def("lime")
	var res := SoilManager.apply_amendment(c.cell, lime)
	_check("石灰能把 pH 提上来", bool(res.get("ok", false)) and c.ph > 5.4, "ph=%.2f" % c.ph)
	_check("石灰反馈里报出 pH 变化", String(SoilManager.amendment_feedback(res)).contains("pH"),
		SoilManager.amendment_feedback(res))
	var before := c.ph
	var sulfur: Dictionary = _item_def("sulfur")
	SoilManager.apply_amendment(c.cell, sulfur)
	_check("硫磺粉能把 pH 压下去", c.ph < before, "%.2f → %.2f" % [before, c.ph])
	c.ph = 6.6
	c.k = 40.0
	var ash: Dictionary = _item_def("wood_ash")
	var ash_res := SoilManager.apply_amendment(c.cell, ash)
	_check("草木灰补钾", c.k > 40.0, "k=%.1f" % c.k)
	_check("草木灰轻微抬 pH", c.ph > 6.6, "ph=%.2f" % c.ph)
	_check("草木灰反馈里报出有机质", String(SoilManager.amendment_feedback(ash_res)).contains("有机质")
		or ash_res.get("om_delta", 0.0) > 0.0)
	c.om = 30.0
	var compost: Dictionary = _item_def("compost")
	SoilManager.apply_amendment(c.cell, compost)
	_check("堆肥提升有机质", c.om > 30.0, "om=%.1f" % c.om)
	var before_n := c.n
	SoilManager.apply_amendment(c.cell, compost)
	_check("堆肥同时补氮", c.n > before_n, "%.1f → %.1f" % [before_n, c.n])


func _test_amendment_limits() -> void:
	_fresh()
	var c := _cell(0)
	c.tilled = true
	c.ph = 8.4
	var lime: Dictionary = _item_def("lime")
	for i in range(6):
		SoilManager.apply_amendment(c.cell, lime)
	_check("石灰封顶在 8.5", is_equal_approx(c.ph, 8.5), "ph=%.2f" % c.ph)
	c.ph = 4.8
	var sulfur: Dictionary = _item_def("sulfur")
	for i in range(6):
		SoilManager.apply_amendment(c.cell, sulfur)
	_check("硫磺封底在 4.5", is_equal_approx(c.ph, 4.5), "ph=%.2f" % c.ph)
	c.om = 98.0
	var compost: Dictionary = _item_def("compost")
	SoilManager.apply_amendment(c.cell, compost)
	_check("有机质封顶 100", is_equal_approx(c.om, 100.0), "om=%.1f" % c.om)
	var c2 := _cell(1)
	c2.tilled = false
	var res := SoilManager.apply_amendment(c2.cell, compost)
	_check("没开垦的地不能改土", not bool(res.get("ok", false)) and String(res.get("reason", "")) == "not_tilled")
	var water: Dictionary = {"id": "water", "type": "fertilizer"}
	_check("没有改良字段的东西不算改良剂", String(SoilManager.apply_amendment(c.cell, water).get("reason", "")) == "not_amendment")


func _test_om_water() -> void:
	_fresh()
	var poor := _cell(0)
	var rich := _cell(1)
	poor.tilled = true
	rich.tilled = true
	poor.om = 10.0
	rich.om = 80.0
	_check("有机质高保水乘数更大",
		SoilManager.om_water_multiplier(rich) > SoilManager.om_water_multiplier(poor),
		"rich=%.3f poor=%.3f" % [SoilManager.om_water_multiplier(rich), SoilManager.om_water_multiplier(poor)])
	poor.moisture = 0.7
	rich.moisture = 0.7
	poor.soil_type = "loam"
	rich.soil_type = "loam"
	SoilManager.simulate(600.0, 20.0, false)
	_check("同一段时间里低有机质地失水更多", poor.moisture < rich.moisture,
		"poor=%.3f rich=%.3f" % [poor.moisture, rich.moisture])


func _test_om_hold() -> void:
	_fresh()
	var poor := _cell(0)
	var rich := _cell(1)
	poor.om = 8.0
	rich.om = 85.0
	_check("有机质高，养分保持系数更低（消耗更慢）",
		SoilManager.om_hold_multiplier(rich) < SoilManager.om_hold_multiplier(poor),
		"rich=%.3f poor=%.3f" % [SoilManager.om_hold_multiplier(rich), SoilManager.om_hold_multiplier(poor)])
	var def: Dictionary = CropManager.get_def("wheat")
	SoilManager.set_nutrients(poor.cell, 60, 60, 60)
	SoilManager.set_nutrients(rich.cell, 60, 60, 60)
	SoilManager.consume_growth(poor, def, 1.0)
	SoilManager.consume_growth(rich, def, 1.0)
	_check("同一茬作物，贫瘠地掉氮更多", poor.n < rich.n, "poor=%.2f rich=%.2f" % [poor.n, rich.n])
	_check("作物生长会消耗有机质", rich.om < 85.0, "om=%.2f" % rich.om)


func _test_simulate() -> void:
	_fresh()
	var c := _cell(0)
	c.crop_id = ""
	c.om = 30.0
	c.ph = 6.5
	var dry_before := c.ph
	SoilManager.simulate(1440.0, 18.0, false)
	var dry_drop := dry_before - c.ph
	_check("休耕一天有机质回升", c.om > 30.0, "om=%.2f" % c.om)
	_check("土壤自然酸化（pH 缓慢下降）", c.ph < 6.5, "ph=%.4f" % c.ph)
	var c2 := _cell(1)
	c2.ph = 6.5
	c2.crop_id = ""
	c2.soil_type = c.soil_type
	c2.om = c.om
	var rain_before := c2.ph
	SoilManager.simulate(1440.0, 18.0, true)
	var rain_drop := rain_before - c2.ph
	_check("雨天 pH 掉得比晴天多", rain_drop > dry_drop,
		"rain_drop=%.5f dry_drop=%.5f" % [rain_drop, dry_drop])


func _test_labels_and_report() -> void:
	_fresh()
	var c := _cell(0)
	c.tilled = true
	c.ph = 4.8
	c.om = 15.0
	_check("强酸标签", SoilManager.ph_label(c) == "强酸", SoilManager.ph_label(c))
	_check("贫瘠有机质标签", SoilManager.om_label(c) == "贫瘠", SoilManager.om_label(c))
	_check("偏酸时给出撒石灰的建议", String(SoilManager.soil_advice(c)).contains("石灰"),
		SoilManager.soil_advice(c))
	c.ph = 6.5
	c.om = 40.0
	_check("正常地块没有多余建议", SoilManager.soil_advice(c) == "", SoilManager.soil_advice(c))
	var rep := SoilManager.cell_report(c.cell)
	_check("台账报表带 pH 与有机质",
		rep.has("ph") and rep.has("om") and rep.has("ph_label") and rep.has("om_label"),
		str(rep.keys()))
	_check("台账报表带可吸收比例", rep.has("ph_n") and rep.has("ph_p") and rep.has("ph_k"))
	_check("snapshot 带 pH/OM",
		SoilManager.nutrient_snapshot(c.cell).has("ph") and SoilManager.nutrient_snapshot(c.cell).has("om"))


func _test_serialize() -> void:
	_fresh()
	var c := _cell(0)
	c.om = 55.5
	c.ph = 5.75
	var data := SoilManager.serialize()
	var e: Dictionary = (data.get("cells", []) as Array)[0]
	_check("存档写出 om/ph", e.has("om") and e.has("ph"), str(e.keys()))
	SoilManager.cells.clear()
	SoilManager.deserialize(data)
	var back := _cell(0)
	_check("读档恢复有机质", is_equal_approx(back.om, 55.5), "%.2f" % back.om)
	_check("读档恢复 pH", is_equal_approx(back.ph, 5.75), "%.3f" % back.ph)


func _test_legacy_save() -> void:
	SoilManager.cells.clear()
	var legacy := {
		"farm_rect": [RECT.position.x, RECT.position.y, RECT.size.x, RECT.size.y],
		"cells": [{"c": [RECT.position.x, RECT.position.y], "t": true, "s": "loam",
			"m": 0.4, "n": 50, "p": 50, "k": 50}],
	}
	SoilManager.deserialize(legacy)
	var c := _cell(0)
	var d: Dictionary = SoilManager.defs.get("loam", {})
	_check("老档没有 om/ph 时按土类基准回填",
		is_equal_approx(c.om, float(d.get("om", 0.0))) and is_equal_approx(c.ph, float(d.get("ph", 0.0))),
		"om=%.1f ph=%.2f" % [c.om, c.ph])


func _test_items_and_market() -> void:
	for id in ["lime", "sulfur", "wood_ash"]:
		var d := InventoryManager.get_def(id)
		_check("%s 已登记为肥料类物品" % id,
			String(d.get("type", "")) == "fertilizer" and d.has("ph_delta"), str(d.get("type", "")))
	_check("石灰是升 pH 的", float(InventoryManager.get_def("lime").get("ph_delta", 0.0)) > 0.0)
	_check("硫磺是降 pH 的", float(InventoryManager.get_def("sulfur").get("ph_delta", 0.0)) < 0.0)
	_check("堆肥带有机质增量", float(InventoryManager.get_def("compost").get("om_delta", 0.0)) > 0.0)
	_check("厩肥也能直接施田", float(InventoryManager.get_def("manure").get("om_delta", 0.0)) > 0.0)
	# 直接读配置核对上架，不去猜 MarketManager 的运行时库存接口
	var shop_ids: Array = []
	var raw := FileAccess.get_file_as_string("res://data/market.json")
	var parsed: Variant = JSON.parse_string(raw)
	if typeof(parsed) == TYPE_DICTIONARY:
		for row in (parsed.get("shop", {}) as Dictionary).get("stock", []):
			shop_ids.append(String((row as Dictionary).get("item", "")))
	var all_in := true
	for id in ["lime", "sulfur", "wood_ash"]:
		if not shop_ids.has(id):
			all_in = false
	_check("三种改良剂在种子店有货", all_in, str(shop_ids.slice(-3)))


func _item_def(id: String) -> Dictionary:
	return InventoryManager.get_def(id)