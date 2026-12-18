extends Node
## 酿酒棚：压榨与发酵（v1.49.0）
## 覆盖：定义表、压榨成色→出汁率、同成色凑料、2 小时结算、罐位约束、
##      7 天发酵与取酒、高温连续两天出醋、低温停滞 +3 天、加冰扣金与降温、
##      存档往返、建筑定义可建造。
## 运行：godot --headless --path <project> res://tests/test_winery_core.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 酿酒棚测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_defs()
	_test_building_def()
	_test_items()
	_test_press_need()
	_test_press_yield()
	_test_press_minutes()
	_test_tank_basics()
	_test_ferment_done()
	_test_hot_vinegar()
	_test_cold_stall()
	_test_ice()
	_test_save()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 酿酒棚通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	WineryManager.reset_new_game()
	WineryManager.temp_override = NAN
	for item in ["grape_white_early", "grape_red_late", "grape_ice",
			"grape_juice", "wine_base", "grape_vinegar"]:
		for cid in ["bag", "warehouse"]:
			var n := InventoryManager.count_in(cid, item)
			if n > 0:
				InventoryManager.remove_from(cid, item, n)
	EconomyManager.money = 50000
	TimeManager.season = 1
	TimeManager.day_index = 10
	TimeManager.world_minutes_total = TimeManager.day_index * 1440
	if WeatherManager != null:
		WeatherManager.weather = 0
		WeatherManager.base_temp = 20.0


func _give_grape(item: String, grade: String, n: int) -> void:
	InventoryManager.add_batch_to("bag", item, n, 0, "test", grade)


func _test_defs() -> void:
	_fresh()
	_check("定义已载入", not WineryManager.cfg.is_empty())
	var p: Dictionary = WineryManager.cfg.get("press", {})
	_check("压榨 2 小时", int(p.get("minutes", 0)) == 120, str(p.get("minutes")))
	_check("一次 10 串", int(p.get("grapes", 0)) == 10)
	_check("出汁率 perfect 最高", float((p.get("yield_by_grade", {}) as Dictionary).get("perfect", 0)) >
		float((p.get("yield_by_grade", {}) as Dictionary).get("common", 0)))
	var f: Dictionary = WineryManager.cfg.get("ferment", {})
	_check("三个发酵罐", int(f.get("tanks", 0)) == 3)
	_check("7 天发酵", int(f.get("days", 0)) == 7)
	_check("高温线 26℃", is_equal_approx(float(f.get("hot_temp", 0)), 26.0))
	_check("停滞线 14℃", is_equal_approx(float(f.get("stall_temp", 0)), 14.0))
	_check("罐数对齐 3", WineryManager.tank_count() == 3 and WineryManager.tanks.size() == 3)


func _test_building_def() -> void:
	_fresh()
	_check("buildings.json 有 winery", BuildingManager.defs.has("winery"))
	var d: Dictionary = BuildingManager.defs.get("winery", {})
	_check("酿酒棚是生产设施", String(d.get("category", "")) == "production")
	_check("只建一座", int(d.get("max_instances", 0)) == 1)
	_check("交互 open_winery", String(d.get("interact", "")) == "open_winery")
	var cost: Dictionary = d.get("build_cost", {})
	_check("造价与定义一致", int(cost.get("plank", 0)) == 8 and int(cost.get("timber", 0)) == 6
		and int(cost.get("stone", 0)) == 4, str(cost))
	_check("可强制放置", BuildingManager.force_place_facility("winery", Vector2i(20, 20), 0) != "")
	_check("贴图存在", FileAccess.file_exists("res://art/building_winery.png"))


func _test_items() -> void:
	_fresh()
	_check("葡萄汁已登记", InventoryManager.item_name("grape_juice") != "grape_juice")
	_check("原酒已登记", InventoryManager.item_name("wine_base") != "wine_base")
	_check("葡萄醋已登记", InventoryManager.item_name("grape_vinegar") != "grape_vinegar")
	InventoryManager.add_batch_to("bag", "wine_base", 1, 0, "test", "prime")
	_check("原酒能进批次", InventoryManager.batches_in("bag", "wine_base").size() == 1)


func _test_press_need() -> void:
	_fresh()
	var r0 := WineryManager.start_press("grape_white_early", "prime")
	_check("没葡萄压不了", not bool(r0.get("ok", false)))
	_give_grape("grape_white_early", "prime", 9)
	var r1 := WineryManager.start_press("grape_white_early", "prime")
	_check("9 串不够 10 串", not bool(r1.get("ok", false)))
	_give_grape("grape_white_early", "prime", 1)
	var r2 := WineryManager.start_press("grape_white_early", "prime")
	_check("凑够 10 串能上机", bool(r2.get("ok", false)), String(r2.get("message", "")))
	_check("上机后葡萄清零", InventoryManager.count_in("bag", "grape_white_early") == 0)
	_check("压榨中", WineryManager.press_busy())
	var r3 := WineryManager.start_press("grape_white_early", "prime")
	_check("上机中不能再上", not bool(r3.get("ok", false)))


func _test_press_yield() -> void:
	_fresh()
	_give_grape("grape_red_late", "perfect", 10)
	WineryManager.start_press("grape_red_late", "perfect")
	TimeManager.advance_minutes(125)
	var j := InventoryManager.count_in("bag", "grape_juice")
	_check("perfect 出 9 份汁", j == 9, str(j))
	_check("出汁后压榨机空", not WineryManager.press_busy())
	var b: Array = InventoryManager.batches_in("bag", "grape_juice")
	_check("果汁继承成色", not b.is_empty() and String((b[0] as Dictionary).get("quality", "")) == "perfect")

	_fresh()
	_give_grape("grape_red_late", "common", 10)
	WineryManager.start_press("grape_red_late", "common")
	TimeManager.advance_minutes(125)
	var j2 := InventoryManager.count_in("bag", "grape_juice")
	_check("common 只出 7 份汁", j2 == 7, str(j2))


func _test_press_minutes() -> void:
	_fresh()
	_give_grape("grape_white_early", "fine", 10)
	WineryManager.start_press("grape_white_early", "fine")
	TimeManager.advance_minutes(60)
	_check("1 小时还没出汁", InventoryManager.count_in("bag", "grape_juice") == 0)
	_check("进度约一半", WineryManager.press_progress() > 0.45 and WineryManager.press_progress() < 0.55)
	TimeManager.advance_minutes(61)
	_check("2 小时后出汁", InventoryManager.count_in("bag", "grape_juice") > 0)


func _test_tank_basics() -> void:
	_fresh()
	var r0 := WineryManager.tank_put(0, "prime")
	_check("没果汁装不了罐", not bool(r0.get("ok", false)))
	InventoryManager.add_batch_to("bag", "grape_juice", 2, 0, "test", "prime")
	var r1 := WineryManager.tank_put(0, "prime")
	_check("有果汁能装罐", bool(r1.get("ok", false)), String(r1.get("message", "")))
	_check("罐位占用", not WineryManager.tank_state(0).is_empty())
	_check("果汁被扣 1", InventoryManager.count_in("bag", "grape_juice") == 1)
	var r2 := WineryManager.tank_put(0, "prime")
	_check("同罐不能重复装", not bool(r2.get("ok", false)))
	_check("剩余 7 天", WineryManager.tank_days_left(0) == 7)
	_check("没到天不能取", not bool(WineryManager.tank_take(0).get("ok", false)))
	_check("越界罐位安全", WineryManager.tank_state(9).is_empty())


func _test_ferment_done() -> void:
	_fresh()
	WineryManager.temp_override = 22.0
	InventoryManager.add_batch_to("bag", "grape_juice", 1, 0, "test", "prime")
	WineryManager.tank_put(0, "prime")
	for i in 7:
		TimeManager.day_index += 1
		TimeManager.day_started.emit(TimeManager.day_index)
	_check("7 天后可出酒", WineryManager.tank_ready(0), "left=%d" % WineryManager.tank_days_left(0))
	var r := WineryManager.tank_take(0)
	_check("取酒成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("出的是原酒", String(r.get("item", "")) == "wine_base")
	_check("原酒继承 prime", String(r.get("grade", "")) == "prime")
	_check("罐位清空", WineryManager.tank_state(0).is_empty())
	_check("原酒进背包", InventoryManager.count_in("bag", "wine_base") == 1)


func _test_hot_vinegar() -> void:
	_fresh()
	WineryManager.temp_override = 28.0
	InventoryManager.add_batch_to("bag", "grape_juice", 1, 0, "test", "prime")
	WineryManager.tank_put(0, "prime")
	_check("罐温算到 28℃", WineryManager.tank_temp(0) > 26.0, "%.1f" % WineryManager.tank_temp(0))
	TimeManager.day_index += 1
	TimeManager.day_started.emit(TimeManager.day_index)
	_check("热一天还没坏", String(WineryManager.tank_state(0).get("defect", "")) == "")
	TimeManager.day_index += 1
	TimeManager.day_started.emit(TimeManager.day_index)
	_check("连热两天出醋味", String(WineryManager.tank_state(0).get("defect", "")) == "vinegar")
	for i in 7:
		TimeManager.day_index += 1
		TimeManager.day_started.emit(TimeManager.day_index)
	var r := WineryManager.tank_take(0)
	_check("坏酒取出来是醋", String(r.get("item", "")) == "grape_vinegar")
	_check("醋固定 common", String(r.get("grade", "")) == "common")


func _test_cold_stall() -> void:
	_fresh()
	WineryManager.temp_override = 10.0
	InventoryManager.add_batch_to("bag", "grape_juice", 1, 0, "test", "fine")
	WineryManager.tank_put(0, "fine")
	_check("罐温算到 10℃", WineryManager.tank_temp(0) < 14.0, "%.1f" % WineryManager.tank_temp(0))
	TimeManager.day_index += 1
	TimeManager.day_started.emit(TimeManager.day_index)
	_check("冷过标记停滞", bool(WineryManager.tank_state(0).get("stalled", false)))
	_check("需要多等 3 天", int(WineryManager.tank_state(0).get("need_days", 0)) == 10,
		str(WineryManager.tank_state(0).get("need_days", 0)))
	TimeManager.day_index += 1
	TimeManager.day_started.emit(TimeManager.day_index)
	_check("停滞不叠加", int(WineryManager.tank_state(0).get("need_days", 0)) == 10)
	for i in 9:
		TimeManager.day_index += 1
		TimeManager.day_started.emit(TimeManager.day_index)
	_check("10 天后才出酒", WineryManager.tank_ready(0))
	_check("冷天不出醋", String(WineryManager.tank_state(0).get("defect", "")) == "")


func _test_ice() -> void:
	_fresh()
	WineryManager.temp_override = 28.0
	InventoryManager.add_batch_to("bag", "grape_juice", 1, 0, "test", "prime")
	WineryManager.tank_put(0, "prime")
	var gold0 := EconomyManager.money
	var r := WineryManager.tank_ice(0)
	_check("加冰成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("扣 30 金", EconomyManager.money == gold0 - 30, str(gold0 - EconomyManager.money))
	var drop := float((WineryManager.cfg.get("ferment", {}) as Dictionary).get("ice_drop", 3.0))
	_check("罐温按加冰降幅下降", is_equal_approx(WineryManager.tank_temp(0), 28.0 - drop), "%.1f" % WineryManager.tank_temp(0))
	_check("同一天不能加两次", not bool(WineryManager.tank_ice(0).get("ok", false)))
	_check("空罐不能加冰", not bool(WineryManager.tank_ice(1).get("ok", false)))
	# 加了冰当天不算热，第二天冰化才热
	TimeManager.day_index += 1
	TimeManager.day_started.emit(TimeManager.day_index)
	_check("冰化后当天降温失效", WineryManager.tank_temp(0) > 26.0, "%.1f" % WineryManager.tank_temp(0))


func _test_save() -> void:
	_fresh()
	_give_grape("grape_white_early", "fine", 10)
	WineryManager.start_press("grape_white_early", "fine")
	InventoryManager.add_batch_to("bag", "grape_juice", 2, 0, "test", "fine")
	WineryManager.tank_put(1, "fine")
	var data := WineryManager.serialize()
	_check("存档带压榨", (data.get("press", {}) as Dictionary).has("grade"))
	_check("存档带三罐", (data.get("tanks", []) as Array).size() == 3)
	WineryManager.reset_new_game()
	_check("重置后罐空", WineryManager.tank_state(1).is_empty())
	WineryManager.deserialize(data)
	_check("读档压榨恢复", WineryManager.press_busy())
	_check("读档罐恢复", not WineryManager.tank_state(1).is_empty())
	_check("读档成色保留", String(WineryManager.tank_state(1).get("grade", "")) == "fine")
	_check("存档版本已升到 35", SaveManager.SAVE_VERSION == 35, str(SaveManager.SAVE_VERSION))