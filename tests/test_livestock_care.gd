extends Node
## P3b 自动照料台测试：自动喂料、饮水、收产物、清粪、覆盖范围与缺料/缺钱。
## 运行：godot --headless --path <project> res://tests/test_livestock_care.tscn

var passed := 0
var failed := 0
var lines: Array = []
var station_id := ""
const COOP_CELL := Vector2i(16, 28)
const STATION_CELL := Vector2i(18, 29)


func _ready() -> void:
	print("======== 沃野纪事 自动照料台测试（P3b）========")
	TimeManager.running = false
	_fresh()
	_test_definition_and_registration()
	_test_automatic_care()
	_test_range_gate()
	_test_no_feed()
	_test_no_money_for_water()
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
