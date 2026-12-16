extends Node
## P3 腌渍切片测试：腌渍缸配方、品质继承、副产品、电费、批次耐储。
## 运行：godot --headless --path <project> res://tests/test_pickling.tscn

var passed := 0
var failed := 0
var lines: Array = []
var barrel_id := ""


func _ready() -> void:
	print("======== 沃野纪事 腌渍与品质测试（P3）========")
	TimeManager.running = false
	_fresh()
	_test_recipes()
	_fresh()
	_test_energy()
	_fresh()
	_test_quality_and_byproduct()
	_fresh()
	_test_quality_shelf()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 腌渍品质通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _fresh() -> void:
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 6 * 60
	TimeManager.world_minutes_total = 6 * 60
	EconomyManager.reset()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	ProductionManager.reset_new_game()
	JournalManager.reset_new_game()
	for iid in BuildingManager.instance_ids():
		BuildingManager.remove_facility(String(iid))
	barrel_id = BuildingManager.force_place("pickling_crocks", Vector2i(40, 26))
	_check("腌渍缸可落位", barrel_id != "", barrel_id)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _wh(item: String) -> int:
	return InventoryManager.count_in("warehouse", item)


func _test_recipes() -> void:
	print("[P3] 腌渍配方")
	var list := ProductionManager.recipes_for_facility("pickling_crocks")
	_check("三条腌渍配方（胡萝卜/番茄/酸菜）", list.size() == 3, str(list.size()))
	var rv := ProductionManager.recipe_view("pickle_carrot")
	_check("腌胡萝卜电费 12", int(rv.get("energy_cost", 0)) == 12, str(rv.get("energy_cost", 0)))
	_check("配方带副产品", int((rv.get("byproducts", []) as Array).size()) == 1, str(rv.get("byproducts", [])))
	InventoryManager.add_to("warehouse", "crop_carrot", 4)
	var r := ProductionManager.enqueue(barrel_id, "pickle_carrot", 1)
	_check("缺盐拒绝", not bool(r.get("ok", true)), String(r.get("message", "")))


func _test_energy() -> void:
	print("[P3] 电费扣款")
	InventoryManager.add_to("warehouse", "crop_carrot", 4)
	InventoryManager.add_to("warehouse", "salt", 1)
	var before := EconomyManager.money
	var r := ProductionManager.enqueue(barrel_id, "pickle_carrot", 1)
	_check("排产成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("电费按批扣除 12", EconomyManager.money == before - 12, "%d -> %d" % [before, EconomyManager.money])
	EconomyManager.money = 0
	InventoryManager.add_to("warehouse", "crop_carrot", 4)
	InventoryManager.add_to("warehouse", "salt", 1)
	var rich_task := ProductionManager.enqueue(barrel_id, "pickle_carrot", 1)
	ProductionManager.cancel(barrel_id, String((rich_task.get("task", {}) as Dictionary).get("task_id", "")))
	var poor := ProductionManager.enqueue(barrel_id, "pickle_carrot", 1)
	_check("电费不足拒绝排产", not bool(poor.get("ok", true)), String(poor.get("message", "")))


func _test_quality_and_byproduct() -> void:
	print("[P3] 品质继承与副产品")
	InventoryManager.add_batch_to("warehouse", "crop_carrot", 4, TimeManager.get_world_minutes_total(),
		"harvest", "prime", false, 1.2)
	InventoryManager.add_to("warehouse", "salt", 1)
	var r := ProductionManager.enqueue(barrel_id, "pickle_carrot", 1)
	_check("优品原料排产", bool(r.get("ok", false)), String(r.get("message", "")))
	TimeManager.advance_minutes(300)
	var st := ProductionManager.status(barrel_id)
	_check("产出 3 罐腌胡萝卜 + 1 份堆肥（4 格）", int(st.get("buffer_units", 0)) == 4,
		str(st.get("buffer_units", 0)))
	var cl := ProductionManager.claim(barrel_id)
	_check("领取成功", bool(cl.get("ok", false)), str(cl))
	_check("腌胡萝卜进仓库", _wh("pickled_carrot") == 3, str(_wh("pickled_carrot")))
	_check("副产品堆肥进仓库", _wh("compost") == 1, str(_wh("compost")))
	_check("成品继承优品品质", InventoryManager.quality_in("warehouse", "pickled_carrot") == "prime",
		InventoryManager.quality_in("warehouse", "pickled_carrot"))
	_check("成品继承耐储倍率", InventoryManager.keeping_in("warehouse", "pickled_carrot") >= 1.19,
		str(InventoryManager.keeping_in("warehouse", "pickled_carrot")))


func _test_quality_shelf() -> void:
	print("[P3] 品质与耐储影响腐败")
	InventoryManager.add_batch_to("warehouse", "egg", 2, TimeManager.get_world_minutes_total(),
		"test_common", "common", false, 1.0)
	InventoryManager.add_batch_to("warehouse", "egg", 2, TimeManager.get_world_minutes_total(),
		"test_prime", "prime", false, 1.2)
	var shelf := InventoryManager.shelf_minutes("egg")
	TimeManager.world_minutes_total += int(shelf * 1.1)
	var gone := InventoryManager.discard_spoiled("warehouse", "egg")
	_check("普通蛋先坏被清掉 2 个", gone == 2, str(gone))
	_check("优品耐储蛋仍留在仓库", _wh("egg") == 2, str(_wh("egg")))
	_check("留下的批次是优品", InventoryManager.quality_in("warehouse", "egg") == "prime",
		InventoryManager.quality_in("warehouse", "egg"))
	var left := InventoryManager.hours_left_in("warehouse", "egg")
	_check("剩余时间被耐储批次拉长", left > 20.0, str(left))
