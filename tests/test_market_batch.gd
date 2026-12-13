extends Node
## 多商品批量交易测试：预检、总价、原子性、幂等、资金/库存守恒、报表明细。
## 运行：godot --headless --path <project> res://tests/test_market_batch.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 多商品批量交易测试 ========")
	TimeManager.running = false
	MarketManager.ensure_loaded()
	_test_preview()
	_test_buy_success_and_idempotency()
	_test_buy_insufficient_funds()
	_test_buy_stock_shortage()
	_test_duplicate_merge()
	_test_invalid_requests()
	_test_sell_success()
	_test_sell_shortage()
	_test_closed_shop()
	_test_report_lines()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 批量交易通过 %d / 失败 %d ========" % [passed, failed])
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


func _money_total() -> int:
	var total := EconomyManager.money
	for sid in MarketManager.shop_ids():
		total += MarketManager.shop_funds(String(sid))
	total += MarketManager.wholesale_funds()
	total += MarketManager.wage_pool_total()
	if HouseholdManager != null:
		total += HouseholdManager.money_total()
	return total


func _test_preview() -> void:
	print("[B1] 预检")
	_fresh()
	var stock0_a := MarketManager.stock_of_shop("seed_shop", "seed_corn")
	var stock0_b := MarketManager.stock_of_shop("seed_shop", "seed_tomato")
	var money0 := EconomyManager.money
	var p := MarketManager.preview_batch([
		{"id": "seed_corn", "qty": 2}, {"id": "seed_tomato", "qty": 3}], "buy")
	_check("多商品预检通过", bool(p.get("ok", false)), str(p))
	_check("商品数为 2", int(p.get("item_count", 0)) == 2, str(p))
	_check("总件数为 5", int(p.get("total_qty", 0)) == 5, str(p))
	var expected := int((p.get("lines", [])[0] as Dictionary).get("total", 0)) + int((p.get("lines", [])[1] as Dictionary).get("total", 0))
	_check("总价为各行之和", int(p.get("total", -1)) == expected, "%d / %d" % [int(p.get("total", -1)), expected])
	_check("预检不扣钱", EconomyManager.money == money0, str(EconomyManager.money))
	_check("预检不扣库存", MarketManager.stock_of_shop("seed_shop", "seed_corn") == stock0_a)
	_check("预检不加背包", InventoryManager.count_in("bag", "seed_corn") == 0)
	_check("预检不改变另一商品库存", MarketManager.stock_of_shop("seed_shop", "seed_tomato") == stock0_b)


func _test_buy_success_and_idempotency() -> void:
	print("[B2] 批量买入与幂等")
	_fresh()
	var total0 := _money_total()
	var money0 := EconomyManager.money
	var corn0 := MarketManager.stock_of_shop("seed_shop", "seed_corn")
	var tomato0 := MarketManager.stock_of_shop("seed_shop", "seed_tomato")
	var r := MarketManager.buy_batch([
		{"id": "seed_corn", "qty": 2}, {"id": "seed_tomato", "qty": 3}], "batch_tx_1")
	_check("批量买入成功", bool(r.get("ok", false)), str(r))
	_check("一次扣款等于总价", EconomyManager.money == money0 - int(r.get("spent", 0)),
		"%d / %d" % [EconomyManager.money, money0 - int(r.get("spent", 0))])
	_check("背包得到玉米 2", InventoryManager.count_in("bag", "seed_corn") == 2)
	_check("背包得到番茄 3", InventoryManager.count_in("bag", "seed_tomato") == 3)
	_check("玉米库存减 2", MarketManager.stock_of_shop("seed_shop", "seed_corn") == corn0 - 2)
	_check("番茄库存减 3", MarketManager.stock_of_shop("seed_shop", "seed_tomato") == tomato0 - 3)
	_check("货币总量守恒", _money_total() == total0, "%d / %d" % [_money_total(), total0])
	var money1 := EconomyManager.money
	var r2 := MarketManager.buy_batch([
		{"id": "seed_corn", "qty": 2}, {"id": "seed_tomato", "qty": 3}], "batch_tx_1")
	_check("同 tx 返回同一结果", bool(r2.get("ok", false)) and int(r2.get("spent", 0)) == int(r.get("spent", 0)))
	_check("同 tx 不重复扣钱", EconomyManager.money == money1)
	_check("同 tx 不重复加货", InventoryManager.count_in("bag", "seed_corn") == 2)


func _test_buy_insufficient_funds() -> void:
	print("[B3] 资金不足整笔取消")
	_fresh()
	EconomyManager.money = 1
	var corn0 := MarketManager.stock_of_shop("seed_shop", "seed_corn")
	var tomato0 := MarketManager.stock_of_shop("seed_shop", "seed_tomato")
	var r := MarketManager.buy_batch([
		{"id": "seed_corn", "qty": 2}, {"id": "seed_tomato", "qty": 3}])
	_check("资金不足拒绝", not bool(r.get("ok", true)), str(r))
	_check("资金不足不扣钱", EconomyManager.money == 1)
	_check("资金不足不加玉米", InventoryManager.count_in("bag", "seed_corn") == 0)
	_check("资金不足不加番茄", InventoryManager.count_in("bag", "seed_tomato") == 0)
	_check("资金不足不扣玉米库存", MarketManager.stock_of_shop("seed_shop", "seed_corn") == corn0)
	_check("资金不足不扣番茄库存", MarketManager.stock_of_shop("seed_shop", "seed_tomato") == tomato0)


func _test_buy_stock_shortage() -> void:
	print("[B4] 单商品库存不足整笔取消")
	_fresh()
	var corn0 := MarketManager.stock_of_shop("seed_shop", "seed_corn")
	var money0 := EconomyManager.money
	var r := MarketManager.buy_batch([
		{"id": "seed_corn", "qty": 2}, {"id": "seed_strawberry", "qty": 999}])
	_check("库存不足拒绝", not bool(r.get("ok", true)), str(r))
	_check("库存不足提示商品", String(r.get("message", "")).contains("草莓") or String(r.get("message", "")).contains("只剩"), String(r.get("message", "")))
	_check("库存不足不扣钱", EconomyManager.money == money0)
	_check("库存不足不加玉米", InventoryManager.count_in("bag", "seed_corn") == 0)
	_check("库存不足不改玉米库存", MarketManager.stock_of_shop("seed_shop", "seed_corn") == corn0)


func _test_duplicate_merge() -> void:
	print("[B5] 重复商品合并")
	_fresh()
	var p := MarketManager.preview_batch([
		{"id": "seed_corn", "qty": 1}, {"id": "seed_corn", "qty": 2}], "buy")
	_check("重复商品合并成功", bool(p.get("ok", false)), str(p))
	_check("合并后只有一行", int(p.get("item_count", 0)) == 1, str(p))
	_check("合并后数量为 3", int(p.get("total_qty", 0)) == 3, str(p))


func _test_invalid_requests() -> void:
	print("[B6] 非法请求")
	_fresh()
	for req in [[], [{"id": "seed_corn", "qty": 0}], [{"id": "", "qty": 1}], [{"id": "no_such_item", "qty": 1}]]:
		var r := MarketManager.buy_batch(req)
		_check("非法批量被拒绝：%s" % str(req), not bool(r.get("ok", true)), str(r))


func _test_sell_success() -> void:
	print("[B7] 批量出售")
	_fresh()
	InventoryManager.add_item("crop_wheat", 5)
	InventoryManager.add_item("crop_corn", 4)
	# 种子商店默认不备货农产品；为了验证“出售回补商户库存”的代码路径，
	# 测试里给这两种商品挂上商户库存条目（真实收购站会由配置提供）。
	MarketManager.stock["crop_wheat"] = {"qty": 0, "max": 100, "restock": 0}
	MarketManager.stock["crop_corn"] = {"qty": 0, "max": 100, "restock": 0}
	var money0 := EconomyManager.money
	var total0 := _money_total()
	var stock_w0 := MarketManager.stock_of_shop("seed_shop", "crop_wheat")
	var stock_c0 := MarketManager.stock_of_shop("seed_shop", "crop_corn")
	var r := MarketManager.sell_batch([
		{"id": "crop_wheat", "qty": 2}, {"id": "crop_corn", "qty": 3}], "batch_sell_1")
	_check("批量出售成功", bool(r.get("ok", false)), str(r))
	_check("出售后小麦剩 3", InventoryManager.count_in("bag", "crop_wheat") == 3)
	_check("出售后玉米剩 1", InventoryManager.count_in("bag", "crop_corn") == 1)
	_check("出售一次入账", EconomyManager.money == money0 + int(r.get("gained", 0)),
		"%d / %d" % [EconomyManager.money, money0 + int(r.get("gained", 0))])
	_check("商户库存回补小麦 2", MarketManager.stock_of_shop("seed_shop", "crop_wheat") == stock_w0 + 2)
	_check("商户库存回补玉米 3", MarketManager.stock_of_shop("seed_shop", "crop_corn") == stock_c0 + 3)
	_check("出售货币总量守恒", _money_total() == total0, "%d / %d" % [_money_total(), total0])


func _test_sell_shortage() -> void:
	print("[B8] 出售单商品不足整笔取消")
	_fresh()
	InventoryManager.add_item("crop_wheat", 2)
	InventoryManager.add_item("crop_corn", 1)
	var money0 := EconomyManager.money
	var r := MarketManager.sell_batch([
		{"id": "crop_wheat", "qty": 1}, {"id": "crop_corn", "qty": 5}])
	_check("出售不足拒绝", not bool(r.get("ok", true)), str(r))
	_check("出售不足不扣小麦", InventoryManager.count_in("bag", "crop_wheat") == 2)
	_check("出售不足不扣玉米", InventoryManager.count_in("bag", "crop_corn") == 1)
	_check("出售不足不入账", EconomyManager.money == money0)


func _test_closed_shop() -> void:
	print("[B9] 闭店拒绝批量")
	_fresh()
	_at(23 * 60)
	var money0 := EconomyManager.money
	var r := MarketManager.buy_batch([{"id": "seed_corn", "qty": 1}])
	_check("闭店拒绝批量买入", not bool(r.get("ok", true)), str(r))
	_check("闭店不扣钱", EconomyManager.money == money0)
	_at(6 * 60)


func _test_report_lines() -> void:
	print("[B10] 报表按商品聚合")
	_fresh()
	var before := int(MarketManager.report(7).get("trade_count", 0))
	MarketManager.buy_batch([{"id": "seed_corn", "qty": 2}, {"id": "seed_tomato", "qty": 1}])
	var rep := MarketManager.report(7)
	var items: Dictionary = rep.get("items", {})
	_check("批量交易只计 1 笔", int(rep.get("trade_count", 0)) == before + 1,
		"%d / %d" % [int(rep.get("trade_count", 0)), before + 1])
	_check("报表聚合玉米数量", int(items.get("seed_corn", 0)) == 2, str(items))
	_check("报表聚合番茄数量", int(items.get("seed_tomato", 0)) == 1, str(items))
