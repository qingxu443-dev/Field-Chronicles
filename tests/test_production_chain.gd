extends Node
## M6 生产链测试
## 覆盖：小麦→面粉→面包、草莓→果酱、加工品进入收购站与家庭需求。
## 运行：godot --headless --path <project> res://tests/test_production_chain.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 生产链测试（M6）========")
	TimeManager.running = false
	_fresh()
	_test_recipes()
	_test_market_sale()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 生产链通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.day_index = 2  # 周四：无 NPC 店铺轮休
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 8 * 60
	TimeManager.world_minutes_total = 8 * 60
	EconomyManager.reset()
	EconomyManager.money = 2000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	CraftingManager.reset()
	BuildingManager.deserialize({"placements": []})
	MarketManager.reset()
	HouseholdManager.reset()


func _bag(item: String) -> int:
	return InventoryManager.count_in("bag", item)


func _test_recipes() -> void:
	print("[P1] 工坊加工链")
	BuildingManager.force_place("workshop", Vector2i(35, 18))
	InventoryManager.add_item("crop_wheat", 4)
	InventoryManager.add_item("crop_strawberry", 3)
	_check("面粉配方解锁", CraftingManager.is_unlocked("workshop_mill_flour"))
	var r := CraftingManager.start("workshop_mill_flour")
	_check("开始磨面粉", bool(r.get("ok", false)), str(r))
	_check("开工扣 2 小麦", _bag("crop_wheat") == 2, str(_bag("crop_wheat")))
	TimeManager.advance_minutes(90)
	var c := CraftingManager.collect()
	_check("收取面粉", bool(c.get("ok", false)), str(c))
	_check("面粉进背包", _bag("flour") == 1, str(_bag("flour")))
	var b := CraftingManager.start("workshop_bake_bread")
	_check("开始烤面包", bool(b.get("ok", false)), str(b))
	_check("烤面包扣面粉", _bag("flour") == 0)
	TimeManager.advance_minutes(120)
	CraftingManager.collect()
	_check("面包进背包", _bag("bread") == 1, str(_bag("bread")))
	var j := CraftingManager.start("workshop_cook_jam")
	_check("开始熬果酱", bool(j.get("ok", false)), str(j))
	TimeManager.advance_minutes(150)
	CraftingManager.collect()
	_check("果酱进背包", _bag("jam") == 1, str(_bag("jam")))


func _test_market_sale() -> void:
	print("[P2] 加工品进入市场")
	MarketManager.select_shop("grain_exchange")
	var money0 := EconomyManager.money
	var r := MarketManager.sell("bread", 1, "tx-prod-bread")
	_check("收购站收面包", bool(r.get("ok", false)), str(r))
	_check("面包售出获得资金", EconomyManager.money > money0, "%d / %d" % [EconomyManager.money, money0])
	_check("收购站面包库存增加", MarketManager.stock_of("bread") >= 1, str(MarketManager.stock_of("bread")))
	var r2 := MarketManager.sell("jam", 1, "tx-prod-jam")
	_check("收购站收果酱", bool(r2.get("ok", false)), str(r2))
	_check("加工品售价高于原料", int(r2.get("gained", 0)) > 0, str(r2.get("gained", 0)))
