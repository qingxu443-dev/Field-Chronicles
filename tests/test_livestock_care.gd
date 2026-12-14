extends Node
## P3b/P3c 自动照料台测试：自动喂料、饮水、收产物、清粪、覆盖范围、缺料/缺钱、动力门槛与轮转。
## 运行：godot --headless --path <project> res://tests/test_livestock_care.tscn

var passed := 0
var failed := 0
var lines: Array = []
var station_id := ""
var mill_id := ""
const COOP_CELL := Vector2i(16, 28)
const STATION_CELL := Vector2i(18, 29)
## 风车放在照料台东侧 3 格，落在 4 格动力半径内
const WINDMILL_CELL := Vector2i(21, 29)


func _ready() -> void:
	print("======== 沃野纪事 自动照料台测试（P3b）========")
	TimeManager.running = false
	_fresh()
	_test_definition_and_registration()
	_test_automatic_care()
	_test_range_gate()
	_test_no_feed()
	_test_no_money_for_water()
	_test_no_power()
	_test_partial_power_rotation()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 自动照料台通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _fresh() -> void:
	TimeManager.running = false
	TimeManager.day_index = 10
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 6 * 60
	TimeManager.world_minutes_total = 6 * 60
	EconomyManager.money = 10000
	BuildingManager.clear_all()
	AnimalManager.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	BuildingManager.force_place("chicken_coop", COOP_CELL)
	station_id = BuildingManager.force_place_facility("auto_care_station", STATION_CELL, 0)
	mill_id = BuildingManager.force_place_facility("windmill", WINDMILL_CELL, 0)
	InventoryManager.add_item("feed_grain", 20)
	InventoryManager.add_to_warehouse("feed_grain", 10)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _buy_chickens(n: int) -> void:
	for _i in range(n):
		var r := AnimalManager.buy("chicken")
		if not bool(r.get("ok", false)):
			_check("买鸡成功", false, str(r))


func _make_hungry_and_thirsty() -> void:
	for a in AnimalManager.animals:
		a["last_fed_day"] = TimeManager.day_index - 1
		a["last_water_day"] = TimeManager.day_index - 1
		a["water"] = 70
		a["cleanliness"] = 50
		a["manure_pending"] = 0
		a["pending"] = 0


func _station() -> FacilityInstance:
	return BuildingManager.get_instance(station_id)


func _test_definition_and_registration() -> void:
	print("[A1] 定义与模块接入")
	_check("自动照料台定义存在", BuildingManager.defs.has("auto_care_station"))
	var d: Dictionary = BuildingManager.defs.get("auto_care_station", {})
	_check("占地 2×2", (d.get("size", []) as Array) == [2, 2], str(d.get("size", [])))
	_check("模块已注册", LivestockCareService.is_registered())
	_check("设施实例存在", _station() != null, station_id)


func _test_automatic_care() -> void:
	print("[A2] 自动喂料、饮水、收产物、清粪")
	_buy_chickens(2)
	_make_hungry_and_thirsty()
	var feed_before := InventoryManager.count_in("warehouse", "feed_grain")
	var money_before := EconomyManager.money
	var r := LivestockCareService.run_once(_station())
	_check("照料台运行成功", int(r.get("groups", 0)) == 1, str(r))
	_check("自动喂 2 只", int(r.get("fed_last_tick", 0)) == 2, str(r))
	_check("仓库扣 2 份饲料", InventoryManager.count_in("warehouse", "feed_grain") == feed_before - 2,
		str(InventoryManager.count_in("warehouse", "feed_grain")))
	_check("自动饮 2 只", int(r.get("watered_last_tick", 0)) == 2, str(r))
	_check("饮水扣 4 金", EconomyManager.money == money_before - 4, str(EconomyManager.money))
	_check("动物已喂", int(AnimalManager.animals[0].get("last_fed_day", -1)) == TimeManager.day_index)
	# 换日产出，下一 tick 自动收蛋与清粪
	TimeManager.day_index += 1
	TimeManager.day_started.emit(TimeManager.day_index)
	var r2 := LivestockCareService.run_once(_station())
	_check("下一 tick 自动收蛋", int(r2.get("collected_last_tick", 0)) >= 2, str(r2))
	_check("蛋已收空", int(AnimalManager.animals[0].get("pending", 0)) == 0 and int(AnimalManager.animals[1].get("pending", 0)) == 0)
	_check("未到 3 份厩肥不清", int(r2.get("cleaned_last_tick", 0)) == 0, str(r2))
	TimeManager.day_index += 1
	TimeManager.day_started.emit(TimeManager.day_index)
	var r3 := LivestockCareService.run_once(_station())
	_check("厩肥满 3 份自动清粪", int(r3.get("cleaned_last_tick", 0)) == 1, str(r3))
	_check("仓库收到 4 份厩肥", InventoryManager.count_in("warehouse", "manure") == 4,
		str(InventoryManager.count_in("warehouse", "manure")))
	_check("清粪后清洁 100", int(AnimalManager.animals[0].get("cleanliness", 0)) == 100)


func _test_range_gate() -> void:
	print("[A3] 覆盖范围")
	_fresh()
	_buy_chickens(2)
	_make_hungry_and_thirsty()
	var inst := _station()
	inst.cell = Vector2i(55, 10)
	# 风车跟着搬过去，先把动力门槛排除，只测覆盖半径
	var wm := BuildingManager.get_instance(mill_id)
	if wm != null:
		wm.cell = Vector2i(58, 10)
	var r := LivestockCareService.run_once(inst)
	_check("站太远时不照料", int(r.get("fed_last_tick", 0)) == 0, str(r))
	_check("给出覆盖原因", String(r.get("reason", "")).contains("覆盖半径"), str(r))


func _test_no_feed() -> void:
	print("[A4] 仓库缺饲料")
	_fresh()
	_buy_chickens(2)
	_make_hungry_and_thirsty()
	InventoryManager.remove_from_warehouse("feed_grain", 99)
	var r := LivestockCareService.run_once(_station())
	_check("缺料时不喂", int(r.get("fed_last_tick", 0)) == 0, str(r))
	_check("给出缺料原因", String(r.get("reason", "")).contains("饲料不足"), str(r))
	_check("仍会自动饮水", int(r.get("watered_last_tick", 0)) == 2, str(r))


func _test_no_money_for_water() -> void:
	print("[A5] 没钱饮水")
	_fresh()
	_buy_chickens(2)
	_make_hungry_and_thirsty()
	EconomyManager.money = 0
	var r := LivestockCareService.run_once(_station())
	_check("没钱时不饮水", int(r.get("watered_last_tick", 0)) == 0, str(r))
	_check("给出饮水失败原因", String(r.get("reason", "")).contains("饮水失败"), str(r))
	_check("仍会自动喂料", int(r.get("fed_last_tick", 0)) == 2, str(r))


func _test_no_power() -> void:
	print("[A6] 没有动力时停工")
	_fresh()
	_buy_chickens(2)
	_make_hungry_and_thirsty()
	BuildingManager.set_instance_state(mill_id, FacilityInstance.STATE_DISABLED)
	var r := LivestockCareService.run_once(_station())
	_check("无动力不喂料", int(r.get("fed_last_tick", 0)) == 0, str(r))
	_check("无动力不饮水", int(r.get("watered_last_tick", 0)) == 0, str(r))
	_check("给出没有动力原因", String(r.get("reason", "")).contains("没有动力"), str(r))
	_check("动力比例 0", float(r.get("power_ratio", 1.0)) <= 0.001, str(r))
	BuildingManager.set_instance_state(mill_id, FacilityInstance.STATE_ACTIVE)


func _test_partial_power_rotation() -> void:
	print("[A7] 动力不足按比例轮转")
	_fresh()
	_buy_chickens(4)
	# 拆成两群，确保“每 tick 只照料一部分”可被观察到
	var gid := String((AnimalManager.groups_snapshot()[0] as Dictionary).get("id", ""))
	AnimalManager.split_group(gid, 2)
	_check("拆成两群", AnimalManager.groups.size() == 2, str(AnimalManager.groups.size()))
	var wm := BuildingManager.get_instance(mill_id)
	_check("风车实例存在", wm != null, mill_id)
	var def_backup: Dictionary = (BuildingManager.defs["windmill"]["power"] as Dictionary).duplicate(true)
	# 把风车出力压到不足以满速驱动照料台，制造 0 < ratio < 1
	BuildingManager.defs["windmill"]["power"]["output_per_tick"] = 900
	_make_hungry_and_thirsty()
	var r1 := LivestockCareService.run_once(_station())
	var ratio := float(r1.get("power_ratio", 1.0))
	_check("动力比例介于 0 和 1 之间", ratio > 0.0 and ratio < 1.0, str(r1))
	_check("本 tick 只照料 1 群", int(r1.get("groups", 0)) == 1, str(r1))
	_check("提示动力百分比", String(r1.get("reason", "")).contains("动力"), str(r1))
	_make_hungry_and_thirsty()
	var r2 := LivestockCareService.run_once(_station())
	_check("下一 tick 轮到另一群", int(r2.get("groups", 0)) == 1, str(r2))
	_check("两 tick 共喂 4 只（不重复不遗漏）", int(r1.get("fed_last_tick", 0)) + int(r2.get("fed_last_tick", 0)) == 4,
		"%d + %d" % [int(r1.get("fed_last_tick", 0)), int(r2.get("fed_last_tick", 0))])
	BuildingManager.defs["windmill"]["power"] = def_backup
