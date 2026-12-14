extends Node
## P3a 饲养照料测试：饮水扣费、清洁收厩肥、沤肥、口渴/肮脏停产、存档回填。
## 运行：godot --headless --path <project> res://tests/test_animal_care.tscn

var passed := 0
var failed := 0
var lines: Array = []
const COOP_CELL := Vector2i(16, 28)


func _ready() -> void:
	print("======== 沃野纪事 饲养照料测试（P3a）========")
	TimeManager.running = false
	_fresh()
	_test_defaults_and_drink()
	_fresh()
	_test_clean_and_compost()
	_fresh()
	_test_thirst_stops_production()
	_fresh()
	_test_dirty_stops_production()
	_fresh()
	_test_watered_produces()
	_fresh()
	_test_save_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 饲养照料通过 %d / 失败 %d ========" % [passed, failed])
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
	InventoryManager.add_item("feed_grain", 20)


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


func _first_group_id() -> String:
	var gs := AnimalManager.groups_snapshot()
	return String((gs[0] as Dictionary).get("id", "")) if not gs.is_empty() else ""


func _test_defaults_and_drink() -> void:
	print("[C1] 初始水/清洁与群饮水")
	_buy_chickens(2)
	var a: Dictionary = AnimalManager.animals[0]
	_check("新买动物当天已饮水", int(a.get("last_water_day", -1)) == TimeManager.day_index)
	_check("初始水 100", int(a.get("water", 0)) == 100)
	_check("初始清洁 80", int(a.get("cleanliness", 0)) == AnimalManager.cleanliness_start)
	_check("初始厩肥 0", int(a.get("manure_pending", -1)) == 0)
	var gid := _first_group_id()
	var gs := AnimalManager.group_status(gid)
	_check("群状态带水/清洁/厩肥", int(gs.get("water", 0)) == 100 and int(gs.get("cleanliness", 0)) == 80 and int(gs.get("manure", -1)) == 0)
	for a0 in AnimalManager.animals:
		a0["last_water_day"] = TimeManager.day_index - 1
		a0["water"] = 80
	var money_before := EconomyManager.money
	var r := AnimalManager.drink_group(gid)
	_check("首次群饮水成功", bool(r.get("ok", false)), str(r))
	_check("两只鸡扣 4 金", EconomyManager.money == money_before - 4, str(EconomyManager.money))
	_check("饮水数量 2", int(r.get("watered", 0)) == 2, str(r))
	var again := AnimalManager.drink_group(gid)
	_check("当天重复饮水被拒", String(again.get("reason", "")) == "already_watered", str(again))
	_check("重复饮水不扣钱", EconomyManager.money == money_before - 4, str(EconomyManager.money))
	var clean0 := AnimalManager.clean_group(gid)
	_check("没有厩肥也能打扫", bool(clean0.get("ok", false)) and int(clean0.get("manure", -1)) == 0, str(clean0))
	_check("打扫后清洁 100", int(AnimalManager.animals[0].get("cleanliness", 0)) == 100)
	var no_manure := AnimalManager.make_compost(1)
	_check("没有厩肥不能沤肥", String(no_manure.get("reason", "")) == "manure_short", str(no_manure))


func _test_clean_and_compost() -> void:
	print("[C2] 日产厩肥、清粪与沤肥")
	_buy_chickens(2)
	TimeManager.day_index += 1
	TimeManager.day_started.emit(TimeManager.day_index)
	_check("换日后两只各积 1 份厩肥", int(AnimalManager.animals[0].get("manure_pending", 0)) == 1 and int(AnimalManager.animals[1].get("manure_pending", 0)) == 1,
		"%d/%d" % [int(AnimalManager.animals[0].get("manure_pending", 0)), int(AnimalManager.animals[1].get("manure_pending", 0))])
	_check("换日后清洁下降", int(AnimalManager.animals[0].get("cleanliness", 0)) == 76,
		str(AnimalManager.animals[0].get("cleanliness", 0)))
	var gid := _first_group_id()
	var r := AnimalManager.clean_group(gid)
	_check("清粪成功", bool(r.get("ok", false)), str(r))
	_check("仓库收到 2 份厩肥", InventoryManager.count_in("warehouse", "manure") == 2,
		str(InventoryManager.count_in("warehouse", "manure")))
	_check("清粪后群内厩肥归零", int(AnimalManager.group_status(gid).get("manure", -1)) == 0)
	_check("清粪后清洁 100", int(AnimalManager.animals[0].get("cleanliness", 0)) == 100)
	InventoryManager.add_to_warehouse("manure", 1)
	var c := AnimalManager.make_compost(1)
	_check("3 份厩肥沤 1 袋堆肥", bool(c.get("ok", false)) and int(c.get("compost", 0)) == 1, str(c))
	_check("仓库厩肥清零", InventoryManager.count_in("warehouse", "manure") == 0)
	_check("仓库得到堆肥", InventoryManager.count_in("warehouse", "compost") == 1)


func _test_thirst_stops_production() -> void:
	print("[C3] 口渴停产")
	_buy_chickens(2)
	for a in AnimalManager.animals:
		a["last_water_day"] = TimeManager.day_index - 2
		a["last_fed_day"] = TimeManager.day_index
		a["pending"] = 0
		a["cleanliness"] = 80
	TimeManager.day_index += 1
	TimeManager.day_started.emit(TimeManager.day_index)
	_check("口渴时没有产出", int(AnimalManager.animals[0].get("pending", 0)) == 0 and int(AnimalManager.animals[1].get("pending", 0)) == 0,
		"%d/%d" % [int(AnimalManager.animals[0].get("pending", 0)), int(AnimalManager.animals[1].get("pending", 0))])
	_check("口渴会扣水值", int(AnimalManager.animals[0].get("water", 100)) < 100,
		str(AnimalManager.animals[0].get("water", 100)))


func _test_dirty_stops_production() -> void:
	print("[C4] 肮脏停产")
	_buy_chickens(2)
	for a in AnimalManager.animals:
		a["last_water_day"] = TimeManager.day_index
		a["last_fed_day"] = TimeManager.day_index
		a["pending"] = 0
		a["cleanliness"] = 10
	TimeManager.day_index += 1
	TimeManager.day_started.emit(TimeManager.day_index)
	_check("清洁低于门槛时没有产出", int(AnimalManager.animals[0].get("pending", 0)) == 0 and int(AnimalManager.animals[1].get("pending", 0)) == 0)


func _test_watered_produces() -> void:
	print("[C5] 喂水且干净时正常产蛋")
	_buy_chickens(2)
	for a in AnimalManager.animals:
		a["last_water_day"] = TimeManager.day_index
		a["last_fed_day"] = TimeManager.day_index
		a["pending"] = 0
		a["cleanliness"] = 80
	TimeManager.day_index += 1
	TimeManager.day_started.emit(TimeManager.day_index)
	_check("条件齐备时产蛋", int(AnimalManager.animals[0].get("pending", 0)) > 0 and int(AnimalManager.animals[1].get("pending", 0)) > 0,
		"%d/%d" % [int(AnimalManager.animals[0].get("pending", 0)), int(AnimalManager.animals[1].get("pending", 0))])


func _test_save_roundtrip() -> void:
	print("[C6] 照料字段存档与旧档回填")
	_buy_chickens(2)
	var a: Dictionary = AnimalManager.animals[0]
	a["water"] = 64
	a["cleanliness"] = 42
	a["manure_pending"] = 3
	a["last_water_day"] = TimeManager.day_index - 1
	var saved := AnimalManager.serialize()
	AnimalManager.reset_new_game()
	AnimalManager.deserialize(saved)
	var r: Dictionary = AnimalManager.animals[0]
	_check("读档保留水值", int(r.get("water", 0)) == 64, str(r.get("water", 0)))
	_check("读档保留清洁", int(r.get("cleanliness", 0)) == 42, str(r.get("cleanliness", 0)))
	_check("读档保留厩肥", int(r.get("manure_pending", 0)) == 3, str(r.get("manure_pending", 0)))
	_check("读档保留饮水日", int(r.get("last_water_day", -1)) == TimeManager.day_index - 1)
	var old_animals := []
	for raw in AnimalManager.animals:
		var old: Dictionary = (raw as Dictionary).duplicate(true)
		old.erase("last_water_day")
		old.erase("water")
		old.erase("cleanliness")
		old.erase("manure_pending")
		old_animals.append(old)
	AnimalManager.deserialize({"version": 1, "animals": old_animals})
	var old: Dictionary = AnimalManager.animals[0]
	_check("旧档回填水 100", int(old.get("water", 0)) == 100, str(old.get("water", 0)))
	_check("旧档回填清洁 80", int(old.get("cleanliness", 0)) == AnimalManager.cleanliness_start)
	_check("旧档回填当天饮水", int(old.get("last_water_day", -1)) == TimeManager.day_index)
