extends Node
## MKT 市场补丁测试：营业时间、雇员工资、补货预算、真实报价历史、批量单商品、合同信用与追偿。
## 运行：godot --headless --path <project> res://tests/test_market_patch.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 市场补丁测试（MKT）========")
	TimeManager.running = false
	MarketManager.ensure_loaded()
	_test_business_hours()
	_test_wages()
	_test_restock_policy()
	_test_quote_history()
	_test_batch_single_item()
	_test_credit_and_claims()
	_test_save_roundtrip()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 市场补丁通过 %d / 失败 %d ========" % [passed, failed])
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


func _test_business_hours() -> void:
	print("[K1] 营业时间")
	_fresh()
	_at(23 * 60)
	var st := MarketManager.shop_status("seed_shop")
	_check("夜间闭店", not bool(st.get("open", true)), str(st))
	_check("闭店给下次开门时间", int(st.get("next_open_minutes", -1)) > 0, str(st))
	var money0 := EconomyManager.money
	var r := MarketManager.buy("seed_corn", 1)
	_check("闭店拒绝交易", not bool(r.get("ok", true)), str(r))
	_check("闭店不扣钱", EconomyManager.money == money0, str(EconomyManager.money))
	_at(6 * 60)
	_check("清晨开门", bool(MarketManager.shop_status("seed_shop").get("open", false)))
	_check("清晨可以买", bool(MarketManager.buy("seed_corn", 1).get("ok", false)))


func _test_wages() -> void:
	print("[K2] 雇员与工资")
	_fresh()
	var funds0 := MarketManager.shop_funds("seed_shop")
	var total0 := _money_total()
	var res := MarketManager.pay_wages()
	_check("工资结算返回雇员", res.size() >= 1, str(res))
	_check("工资从商户资金扣除", MarketManager.shop_funds("seed_shop") == funds0 - 60,
		"%d / %d" % [MarketManager.shop_funds("seed_shop"), funds0 - 60])
	_check("工资进入系统账本（阿岚 60 + 周管事 80 + 班尼特 70）", MarketManager.wage_pool_total() == 210, str(MarketManager.wage_pool_total()))
	_check("工资不改变货币总量", _money_total() == total0, "%d / %d" % [_money_total(), total0])
	var again := MarketManager.pay_wages()
	_check("同日工资不重复结算", again.is_empty(), str(again))
	_check("雇员名册有当班状态", MarketManager.employee_roster("seed_shop")[0].has("on_duty"))


func _test_restock_policy() -> void:
	print("[K3] 自动补货预算与失败原因")
	_fresh()
	MarketManager.stock["seed_wheat"]["qty"] = 0
	var funds0 := MarketManager.shop_funds("seed_shop")
	# 把资金压低到买不起一单位，验证失败原因与不产生负余额
	MarketManager._funds["seed_shop"] = 1
	MarketManager.restock_all(true)
	_check("资金不足不补货", MarketManager.stock_of("seed_wheat") == 0, str(MarketManager.stock_of("seed_wheat")))
	_check("资金不会变负", MarketManager.shop_funds("seed_shop") >= 0, str(MarketManager.shop_funds("seed_shop")))
	var found := false
	for raw in MarketManager.restock_failures:
		if String((raw as Dictionary).get("reason", "")).find("资金") >= 0:
			found = true
	_check("补货失败记录原因", found, str(MarketManager.restock_failures))
	MarketManager._funds["seed_shop"] = 100000
	var total0 := _money_total()
	MarketManager.restock_all(true)
	_check("资金恢复后补货成功", MarketManager.stock_of("seed_wheat") > 0, str(MarketManager.stock_of("seed_wheat")))
	_check("补货资金守恒", _money_total() == total0, "%d / %d" % [_money_total(), total0])


func _test_quote_history() -> void:
	print("[K4] 报价历史")
	_fresh()
	MarketManager.select_shop("seed_shop")
	var q1 := MarketManager.quote("seed_wheat", 1, "buy")
	var n1 := MarketManager.quote_history_view("seed_wheat", 99).size()
	MarketManager.quote("seed_wheat", 1, "buy")
	var n2 := MarketManager.quote_history_view("seed_wheat", 99).size()
	_check("同一报价不重复记录", n1 == 1 and n2 == 1, "%d / %d" % [n1, n2])
	_check("历史带真实单价", int(MarketManager.quote_history_view("seed_wheat", 1)[0].get("unit", 0)) == int(q1.get("unit", 0)))
	TimeManager.advance_minutes(31)
	MarketManager.quote("seed_wheat", 1, "buy")
	_check("跨报价桶新增记录", MarketManager.quote_history_view("seed_wheat", 99).size() >= 2,
		str(MarketManager.quote_history_view("seed_wheat", 99)))
	MarketManager.select_shop("grain_exchange")
	MarketManager.quote("crop_wheat", 1, "sell")
	var gh := MarketManager.quote_history_view("crop_wheat", 99)
	_check("不同商户历史独立", not gh.is_empty() and String(gh[0].get("shop_id", "")) == "grain_exchange", str(gh))
	_check("历史字段完整", gh[0].has("quote_id") and gh[0].has("world_minutes") and gh[0].has("source"), str(gh[0]))


func _test_batch_single_item() -> void:
	print("[K5] 单商品批量交易")
	_fresh()
	EconomyManager.money = 5000
	var bag0 := InventoryManager.count_in("bag", "seed_corn")
	var r := MarketManager.buy("seed_corn", 5, "tx-batch-buy")
	_check("批量买入成功", bool(r.get("ok", false)), str(r))
	_check("批量买入数量正确", InventoryManager.count_in("bag", "seed_corn") == bag0 + 5,
		str(InventoryManager.count_in("bag", "seed_corn")))
	var money1 := EconomyManager.money
	var again := MarketManager.buy("seed_corn", 5, "tx-batch-buy")
	_check("重复 transaction_id 不重复扣款", EconomyManager.money == money1 and bool(again.get("repeat", false)), str(again))
	var money2 := EconomyManager.money
	var bag2 := InventoryManager.count_in("bag", "seed_corn")
	var bad := MarketManager.buy("seed_corn", 99999, "tx-batch-fail")
	_check("超量整笔失败", not bool(bad.get("ok", true)), str(bad))
	_check("超量失败不扣钱", EconomyManager.money == money2)
	_check("超量失败不发货", InventoryManager.count_in("bag", "seed_corn") == bag2)
	var sold := MarketManager.sell("seed_corn", 2, "tx-batch-sell")
	_check("种子不能按收购价卖出（规则不变）", not bool(sold.get("ok", true)), str(sold))


func _test_credit_and_claims() -> void:
	print("[K6] 合同信用与追偿")
	_fresh()
	EconomyManager.money = 10
	MarketManager.accept_contract("contract_wheat_week", "tx-credit-accept")
	var start := int(MarketManager.active_contract("contract_wheat_week").get("start_day", 1))
	MarketManager.settle_contracts(start)
	EconomyManager.money = 10
	var credit := MarketManager.credit_view("player")
	_check("缺货记入信用", int(credit.get("missed_days", 0)) == 1, str(credit))
	_check("产生未结追偿", int(credit.get("outstanding_alf", 0)) == 14, str(credit.get("outstanding_alf", 0)))
	var open_claims: Array = credit.get("open_claims", [])
	_check("追偿只生成一条", open_claims.size() == 1, str(open_claims))
	if open_claims.is_empty():
		return
	var cid := String((open_claims[0] as Dictionary).get("claim_id", ""))
	var before := EconomyManager.money
	var pay1 := MarketManager.pay_claim(cid, "tx-claim-pay-1")
	_check("资金不足时部分支付", bool(pay1.get("ok", false)) and int(pay1.get("paid", 0)) == 10, str(pay1))
	_check("追偿不产生负余额", EconomyManager.money >= 0, str(EconomyManager.money))
	_check("部分支付后仍未结", int(MarketManager.credit_view("player").get("outstanding_alf", 0)) == 4,
		str(MarketManager.credit_view("player").get("outstanding_alf", 0)))
	var repeat := MarketManager.pay_claim(cid, "tx-claim-pay-1")
	_check("重复追偿幂等", bool(repeat.get("repeat", false)) and EconomyManager.money == before - 10, str(repeat))
	EconomyManager.money = 100
	var pay2 := MarketManager.pay_claim(cid, "tx-claim-pay-2")
	_check("补足后结清", bool(pay2.get("ok", false)) and int(pay2.get("outstanding", -1)) == 0, str(pay2))
	_check("结清后信用未结归零", int(MarketManager.credit_view("player").get("outstanding_alf", 0)) == 0)
	_check("信用仍保留违约记录", int(MarketManager.credit_view("player").get("missed_days", 0)) >= 1)


func _test_save_roundtrip() -> void:
	print("[K7] 存档往返")
	_fresh()
	EconomyManager.money = 0
	MarketManager.accept_contract("contract_corn_week", "tx-save-credit")
	var start := int(MarketManager.active_contract("contract_corn_week").get("start_day", 1))
	MarketManager.settle_contracts(start)
	MarketManager.quote("seed_wheat", 1, "buy")
	var saved := MarketManager.serialize()
	var hist_n := MarketManager.quote_history_view("seed_wheat", 99).size()
	var claim_n := MarketManager.claims_view().size()
	MarketManager.reset()
	MarketManager.deserialize(saved)
	_check("存档恢复报价历史", MarketManager.quote_history_view("seed_wheat", 99).size() == hist_n,
		"%d / %d" % [MarketManager.quote_history_view("seed_wheat", 99).size(), hist_n])
	_check("存档恢复追偿", MarketManager.claims_view().size() == claim_n,
		"%d / %d" % [MarketManager.claims_view().size(), claim_n])
	_check("存档恢复信用", int(MarketManager.credit_view("player").get("missed_days", 0)) >= 1,
		str(MarketManager.credit_view("player")))
	_check("存档块版本 9", int(saved.get("version", 0)) == 9, str(saved.get("version", 0)))
