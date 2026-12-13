extends Node
## 合同争议/宽限/利息/信用恢复/连续履约奖励测试。
## 运行：godot --headless --path <project> res://tests/test_contract_dispute.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 合同争议与信用恢复测试 ========")
	TimeManager.running = false
	MarketManager.ensure_loaded()
	_test_grace_period()
	_test_overdue_interest()
	_test_dispute_freezes_interest()
	_test_dispute_reduces_overcharge()
	_test_dispute_rejects_valid_claim()
	_test_dispute_window()
	_test_recovery_streak_and_bonus()
	_test_save_roundtrip()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 合同争议通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh(day: int = 10) -> void:
	TimeManager.reset_to_new_game()
	TimeManager.running = false
	TimeManager.day_index = day
	TimeManager.total_minutes = 6 * 60
	TimeManager.world_minutes_total = day * 1440 + 6 * 60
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


func _claim() -> Dictionary:
	return MarketManager.claims["claim_test_10"]


func _test_grace_period() -> void:
	print("[D1] 宽限期")
	_fresh(10)
	MarketManager._create_claim("test", 10, "crop_wheat", 3, 1000, 0, 100)
	var cl := _claim()
	_check("新追偿进入宽限", String(cl.get("status", "")) == "GRACE", str(cl))
	_check("到期日=创建日+宽限", int(cl.get("due_day", -1)) == 11, str(cl))
	MarketManager.accrue_claim_interest(10)
	_check("宽限期内不计息", int(_claim().get("interest_alf", -1)) == 0)
	MarketManager.accrue_claim_interest(11)
	_check("到期日转逾期", String(_claim().get("status", "")) == "OPEN", str(_claim()))
	_check("到期日当天不计息", int(_claim().get("interest_alf", -1)) == 0)


func _test_overdue_interest() -> void:
	print("[D2] 逾期利息")
	_fresh(10)
	MarketManager._create_claim("test", 10, "crop_wheat", 3, 1000, 0, 100)
	MarketManager.accrue_claim_interest(12)
	var it := int(_claim().get("interest_alf", 0))
	_check("逾期一天产生利息", it > 0, str(_claim()))
	_check("利息=未结×日利率", it == int(round(1000.0 * 50.0 / 10000.0)), str(it))
	_check("未结包含利息", MarketManager.claim_outstanding(_claim()) == 1000 + it,
		str(MarketManager.claim_outstanding(_claim())))
	MarketManager.accrue_claim_interest(13)
	_check("继续逾期继续计息", int(_claim().get("interest_alf", 0)) > it, str(_claim()))


func _test_dispute_freezes_interest() -> void:
	print("[D3] 争议冻结计息")
	_fresh(10)
	MarketManager._create_claim("test", 10, "crop_wheat", 3, 1000, 0, 100)
	var r := MarketManager.dispute_claim("claim_test_10", "缺货件数不符", 10)
	_check("窗口内可提交争议", bool(r.get("ok", false)), str(r))
	_check("状态变为争议", String(_claim().get("status", "")) == "DISPUTED", str(_claim()))
	var before := int(_claim().get("interest_alf", 0))
	MarketManager.accrue_claim_interest(15)
	_check("争议期间不计息", int(_claim().get("interest_alf", 0)) == before)
	var pr := MarketManager.pay_claim("claim_test_10", "dispute_pay_1")
	_check("争议期间不能清偿", not bool(pr.get("ok", true)), str(pr))


func _test_dispute_reduces_overcharge() -> void:
	print("[D4] 争议复核下调超额")
	_fresh(10)
	MarketManager._create_claim("test", 10, "crop_wheat", 3, 1000, 0, 100)
	MarketManager.dispute_claim("claim_test_10", "金额过高", 10)
	var r := MarketManager.resolve_dispute("claim_test_10", 11)
	_check("复核完成", bool(r.get("ok", false)), str(r))
	_check("复核结果下调", String(r.get("result", "")) == "reduced", str(r))
	_check("金额按缺货×单价封顶", int(_claim().get("amount", -1)) == 300, str(_claim()))
	_check("复核后回到逾期", String(_claim().get("status", "")) == "OPEN", str(_claim()))


func _test_dispute_rejects_valid_claim() -> void:
	print("[D5] 合法追偿争议被驳回")
	_fresh(10)
	MarketManager._create_claim("test", 10, "crop_wheat", 3, 300, 0, 100)
	MarketManager.dispute_claim("claim_test_10", "不认可", 10)
	var r := MarketManager.resolve_dispute("claim_test_10", 11)
	_check("合法金额维持原判", String(r.get("result", "")) == "rejected", str(r))
	_check("金额不变", int(_claim().get("amount", -1)) == 300, str(_claim()))


func _test_dispute_window() -> void:
	print("[D6] 争议窗口")
	_fresh(10)
	MarketManager._create_claim("test", 10, "crop_wheat", 3, 300, 0, 100)
	var r := MarketManager.dispute_claim("claim_test_10", "过期争议", 13)
	_check("超过窗口拒绝争议", not bool(r.get("ok", true)), str(r))
	_check("状态仍为宽限/逾期", String(_claim().get("status", "")) in ["GRACE", "OPEN"], str(_claim()))


func _test_recovery_streak_and_bonus() -> void:
	print("[D7] 连续履约恢复与奖励")
	_fresh(1)
	var total0 := _money_total()
	var acc := MarketManager.accept_contract("contract_wheat_week", "recover_accept")
	_check("接合同成功", bool(acc.get("ok", false)), str(acc))
	for d in [2, 3, 4]:
		InventoryManager.add_item("crop_wheat", 4)
		MarketManager.settle_contracts(d)
	var c := MarketManager.credit_view("player")
	_check("连续按期 3 天", int(c.get("fulfilled_streak", 0)) == 3, str(c))
	_check("恢复目标达到", int(c.get("recovery_progress", 0)) >= int(c.get("recovery_target", 3)))
	_check("信用分上升", int(c.get("credit_score", 0)) > 60, str(c))
	_check("履约奖励已发放", int(c.get("bonus_total", 0)) == 12, str(c))
	_check("奖励后货币总量守恒", _money_total() == total0, "%d / %d" % [_money_total(), total0])


func _test_save_roundtrip() -> void:
	print("[D8] 存档恢复追偿与信用")
	_fresh(10)
	MarketManager._create_claim("test", 10, "crop_wheat", 3, 1000, 0, 100)
	MarketManager.accrue_claim_interest(12)
	MarketManager.dispute_claim("claim_test_10", "存档争议", 12)
	var blob := MarketManager.serialize()
	MarketManager.deserialize(blob)
	var cl: Dictionary = MarketManager.claims["claim_test_10"]
	_check("读档恢复争议状态", String(cl.get("status", "")) == "DISPUTED", str(cl))
	_check("读档恢复利息", int(cl.get("interest_alf", 0)) > 0, str(cl))
	_check("读档恢复到期日", int(cl.get("due_day", -1)) == 11, str(cl))
	_check("读档恢复信用分", int(MarketManager.credit_view("player").get("credit_score", -1)) >= 0)
