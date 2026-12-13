extends Node
## 雇员服务吞吐测试：容量由当班雇员决定、交易消耗、超限拒绝、日切重置、存档恢复。
## 运行：godot --headless --path <project> res://tests/test_market_service.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 雇员服务吞吐测试 ========")
	TimeManager.running = false
	MarketManager.ensure_loaded()
	_test_capacity_from_staff()
	_test_capacity_drops_when_off_duty()
	_test_trade_consumes_and_blocks()
	_test_batch_blocked_atomically()
	_test_day_reset()
	_test_save_roundtrip()
	_test_zero_capacity_blocks()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 服务吞吐通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _at(minute_of_day: int) -> void:
	TimeManager.total_minutes = minute_of_day
	TimeManager.world_minutes_total = TimeManager.day_index * 1440 + minute_of_day


func _fresh() -> void:
	TimeManager.reset_to_new_game()
	TimeManager.running = false
	_at(6 * 60)
	EconomyManager.reset()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	MarketManager.reset()
	HouseholdManager.reset()
	_clear_override()


func _shop_cfg() -> Dictionary:
	return (MarketManager._merchant_cfg["merchants"]["seed_shop"] as Dictionary)


func _clear_override() -> void:
	var cfg := _shop_cfg()
	cfg.erase("service_capacity_override")


func _set_override(cap: int) -> void:
	_shop_cfg()["service_capacity_override"] = cap


func _money_total() -> int:
	var total := EconomyManager.money
	for sid in MarketManager.shop_ids():
		total += MarketManager.shop_funds(String(sid))
	total += MarketManager.wholesale_funds()
	total += MarketManager.wage_pool_total()
	if HouseholdManager != null:
		total += HouseholdManager.money_total()
	return total


func _test_capacity_from_staff() -> void:
	print("[S1] 容量来自当班雇员")
	_fresh()
	var sc := MarketManager.service_config()
	var base := int(sc.get("base_units_per_day", 0))
	var per := int(sc.get("units_per_capacity", 0))
	var roster: Array = MarketManager.employee_roster("seed_shop")
	var slots := 0
	for raw in roster:
		var e: Dictionary = raw
		if bool(e.get("on_duty", false)):
			slots += int(e.get("service_capacity", 0))
	var expected := base + slots * per
	_check("有当班雇员", slots > 0, str(roster))
	_check("容量=基础+当班容量×折算", MarketManager.service_capacity("seed_shop") == expected,
		"%d / %d" % [MarketManager.service_capacity("seed_shop"), expected])
	_check("初始已用为 0", MarketManager.service_used("seed_shop") == 0)


func _test_capacity_drops_when_off_duty() -> void:
	print("[S2] 不在班降低容量")
	_fresh()
	var full := MarketManager.service_capacity("seed_shop")
	var emp: Dictionary = (_shop_cfg()["employees"] as Array)[0]
	var saved_start := int(emp.get("shift_start", 0))
	var saved_end := int(emp.get("shift_end", 1440))
	emp["shift_start"] = 0
	emp["shift_end"] = 1
	_at(6 * 60)
	var off := MarketManager.service_capacity("seed_shop")
	_check("不在班容量更低", off < full, "%d / %d" % [off, full])
	emp["shift_start"] = saved_start
	emp["shift_end"] = saved_end


func _test_trade_consumes_and_blocks() -> void:
	print("[S3] 交易消耗与超限拒绝")
	_fresh()
	_set_override(5)
	var total0 := _money_total()
	var money0 := EconomyManager.money
	var stock0 := MarketManager.stock_of_shop("seed_shop", "seed_corn")
	var r1 := MarketManager.buy("seed_corn", 3, "svc_buy_1")
	_check("首笔买入成功", bool(r1.get("ok", false)), str(r1))
	_check("已用 3 件", MarketManager.service_used("seed_shop") == 3, str(MarketManager.service_used("seed_shop")))
	_check("剩余 2 件", int(MarketManager.service_report().get("remaining", -1)) == 2)
	var money1 := EconomyManager.money
	var r2 := MarketManager.buy("seed_corn", 3, "svc_buy_2")
	_check("超限买入拒绝", not bool(r2.get("ok", true)), str(r2))
	_check("超限不扣钱", EconomyManager.money == money1)
	_check("超限不扣库存", MarketManager.stock_of_shop("seed_shop", "seed_corn") == stock0 - 3)
	_check("超限不加背包", InventoryManager.count_in("bag", "seed_corn") == 3)
	var r3 := MarketManager.buy("seed_corn", 2, "svc_buy_3")
	_check("剩余额度可买满", bool(r3.get("ok", false)), str(r3))
	_check("已用等于容量", MarketManager.service_used("seed_shop") == 5)
	_check("货币总量守恒", _money_total() == total0, "%d / %d" % [_money_total(), total0])


func _test_batch_blocked_atomically() -> void:
	print("[S4] 批量超限整笔拒绝")
	_fresh()
	_set_override(4)
	EconomyManager.money = 100000
	var money0 := EconomyManager.money
	var stock0 := MarketManager.stock_of_shop("seed_shop", "seed_corn")
	var tomato0 := MarketManager.stock_of_shop("seed_shop", "seed_tomato")
	var r := MarketManager.buy_batch([
		{"id": "seed_corn", "qty": 2}, {"id": "seed_tomato", "qty": 3}], "svc_batch_1")
	_check("批量超限拒绝", not bool(r.get("ok", true)), str(r))
	_check("批量超限不扣钱", EconomyManager.money == money0)
	_check("批量超限不扣库存", MarketManager.stock_of_shop("seed_shop", "seed_corn") == stock0
		and MarketManager.stock_of_shop("seed_shop", "seed_tomato") == tomato0)
	_check("批量超限不加背包", InventoryManager.count_in("bag", "seed_corn") == 0
		and InventoryManager.count_in("bag", "seed_tomato") == 0)
	_check("失败批次不计服务量", MarketManager.service_used("seed_shop") == 0)


func _test_day_reset() -> void:
	print("[S5] 日切重置")
	_fresh()
	_set_override(5)
	MarketManager.buy("seed_corn", 2, "svc_day_1")
	_check("日切前已用 2", MarketManager.service_used("seed_shop") == 2)
	TimeManager.day_index = int(TimeManager.day_index) + 1
	_at(6 * 60)
	_check("新的一天已用归零", MarketManager.service_used("seed_shop") == 0)


func _test_save_roundtrip() -> void:
	print("[S6] 存档恢复服务用量")
	_fresh()
	_set_override(9)
	MarketManager.buy("seed_corn", 4, "svc_save_1")
	var blob := MarketManager.serialize()
	var used_before := MarketManager.service_used("seed_shop")
	MarketManager.deserialize(blob)
	_check("读档恢复已用件数", MarketManager.service_used("seed_shop") == used_before,
		"%d / %d" % [MarketManager.service_used("seed_shop"), used_before])
	_check("读档容量仍按雇员计算", MarketManager.service_capacity("seed_shop") == 9)


func _test_zero_capacity_blocks() -> void:
	print("[S7] 零容量拒绝交易")
	_fresh()
	_set_override(0)
	var money0 := EconomyManager.money
	var r := MarketManager.buy("seed_corn", 1, "svc_zero_1")
	_check("零容量拒绝", not bool(r.get("ok", true)), str(r))
	_check("零容量不扣钱", EconomyManager.money == money0)
