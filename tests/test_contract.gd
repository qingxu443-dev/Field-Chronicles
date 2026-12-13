extends Node
## M5 长期合同测试
## 覆盖：接单、每日交付、按交付付款、缺货违约金、完成/违约状态、存档往返、资金守恒。
## 运行：godot --headless --path <project> res://tests/test_contract.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 长期合同测试（M5）========")
	TimeManager.running = false
	MarketManager.ensure_loaded()
	_test_accept()
	_test_delivery_and_penalty()
	_test_finish_and_save()
	_test_report()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 长期合同通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _total_money() -> int:
	var total := EconomyManager.money
	for sid in MarketManager.shop_ids():
		total += MarketManager.shop_funds(String(sid))
	total += MarketManager.wholesale_funds()
	total += HouseholdManager.money_total()
	return total


func _test_accept() -> void:
	print("[C1] 接合同")
	EconomyManager.reset()
	MarketManager.reset()
	HouseholdManager.reset()
	var r := MarketManager.accept_contract("contract_wheat_week", "tx-contract-accept")
	_check("合同接单成功", bool(r.get("ok", false)), str(r))
	var c := MarketManager.active_contract("contract_wheat_week")
	_check("合同进入 ACTIVE", not c.is_empty(), str(c))
	_check("每日数量为 4", int(c.get("qty_per_day", 0)) == 4, str(c.get("qty_per_day", 0)))
	_check("重复接单被拒绝", not bool(MarketManager.accept_contract("contract_wheat_week").get("ok", true)))
	_check("未知合同被拒绝", not bool(MarketManager.accept_contract("no_such_contract").get("ok", true)))


func _test_delivery_and_penalty() -> void:
	print("[C2] 交付、付款与违约金")
	var c := MarketManager.active_contract("contract_wheat_week")
	var start := int(c.get("start_day", 1))
	InventoryManager.add_item("crop_wheat", 4)
	var money0 := EconomyManager.money
	var shop0 := MarketManager.shop_funds("grain_exchange")
	var total0 := _total_money()
	var res := MarketManager.settle_contracts(start)
	_check("结算返回一条记录", res.size() == 1, str(res))
	_check("交满 4 份", int((res[0] as Dictionary).get("delivered", 0)) == 4, str(res))
	_check("奖励 = 4 × 18", int((res[0] as Dictionary).get("reward", 0)) == 72, str(res))
	_check("玩家收到货款", EconomyManager.money == money0 + 72, "%d / %d" % [EconomyManager.money, money0 + 72])
	_check("商户付出货款", MarketManager.shop_funds("grain_exchange") == shop0 - 72,
		"%d / %d" % [MarketManager.shop_funds("grain_exchange"), shop0 - 72])
	_check("合同资金守恒", _total_money() == total0, "%d / %d" % [_total_money(), total0])
	_check("背包小麦被扣完", InventoryManager.count_in("bag", "crop_wheat") == 0)
	_check("同日重复结算不重复扣货", MarketManager.settle_contracts(start).is_empty())
	# 第二天只交 1 份，缺 3 份
	InventoryManager.add_item("crop_wheat", 1)
	var money1 := EconomyManager.money
	var r2 := MarketManager.settle_contracts(start + 1)
	_check("第二天结算成功", r2.size() == 1, str(r2))
	_check("缺货 3 份", int((r2[0] as Dictionary).get("missing", 0)) == 3, str(r2))
	_check("违约金 18", int((r2[0] as Dictionary).get("penalty", 0)) == 18, str(r2))
	_check("玩家净变化 = 18 - 18", EconomyManager.money == money1, "%d / %d" % [EconomyManager.money, money1])
	var cc := MarketManager.active_contract("contract_wheat_week")
	_check("累计缺货 3", int(cc.get("missed_total", 0)) == 3, str(cc.get("missed_total", 0)))


func _test_finish_and_save() -> void:
	print("[C3] 合同结束与存档")
	var c := MarketManager.active_contract("contract_wheat_week")
	var end := int(c.get("end_day", 1))
	for d in range(int(c.get("last_settled_day", 1)) + 1, end + 1):
		MarketManager.settle_contracts(d)
	var done: Dictionary = MarketManager.contracts.get("contract_wheat_week", {})
	_check("合同已结束", String(done.get("status", "")) == "BREACHED" or String(done.get("status", "")) == "COMPLETED",
		String(done.get("status", "")))
	_check("累计缺货 > 0", int(done.get("missed_total", 0)) > 0, str(done.get("missed_total", 0)))
	var saved := MarketManager.serialize()
	var missed_before := int(done.get("missed_total", 0))
	MarketManager.reset()
	MarketManager.deserialize(saved)
	var back: Dictionary = MarketManager.contracts.get("contract_wheat_week", {})
	_check("存档恢复合同", not back.is_empty(), str(back))
	_check("存档恢复缺货累计", int(back.get("missed_total", 0)) == missed_before,
		"%d / %d" % [int(back.get("missed_total", 0)), missed_before])
	_check("存档恢复合同状态", String(back.get("status", "")) == String(done.get("status", "")))


func _test_report() -> void:
	print("[C4] 经营报表")
	MarketManager.reset()
	MarketManager.accept_contract("contract_potato_tavern", "tx-contract-report")
	InventoryManager.add_item("crop_potato", 2)
	MarketManager.settle_contracts(int(MarketManager.contracts["contract_potato_tavern"].get("start_day", 1)))
	var money0 := EconomyManager.money
	var rep := MarketManager.report(7)
	_check("报表统计交易", int(rep.get("trade_count", 0)) > 0, str(rep.get("trade_count", 0)))
	_check("报表收入覆盖合同", int(rep.get("income", 0)) > 0, str(rep.get("income", 0)))
	_check("报表有库存估值字段", rep.has("stock_value"))
	_check("报表有家庭未满足字段", rep.has("household_unmet"))
	_check("报表只读不改资金", EconomyManager.money == money0)
