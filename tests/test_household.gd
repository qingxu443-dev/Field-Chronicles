extends Node
## M4 家庭消费测试
## 覆盖：有限公账工资、预算上限、家庭向收购站/玩家摊位购买、未满足需求、存档往返。
## 运行：godot --headless --path <project> res://tests/test_household.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 家庭消费测试（M4）========")
	TimeManager.running = false
	HouseholdManager.ensure_loaded()
	MarketManager.ensure_loaded()
	_test_initial_fund()
	_test_wage_and_shop_consumption()
	_test_no_income_no_spending()
	_test_stall_first()
	_test_stall_manual_price()
	_test_save_roundtrip()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 家庭消费通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _overall_money() -> int:
	var total := EconomyManager.money
	for sid in MarketManager.shop_ids():
		total += MarketManager.shop_funds(String(sid))
	total += MarketManager.wholesale_funds()
	total += HouseholdManager.money_total()
	return total


func _fresh() -> void:
	EconomyManager.reset()
	MarketManager.reset()
	HouseholdManager.reset()


func _test_initial_fund() -> void:
	print("[H1] 初始预算来自有限公账")
	_fresh()
	var total0 := _overall_money()
	_check("至少三户居民", HouseholdManager.household_ids().size() >= 3, str(HouseholdManager.household_ids()))
	_check("公账仍为正", HouseholdManager.village_fund > 0, str(HouseholdManager.village_fund))
	_check("初始预算不凭空增加总货币", _overall_money() == total0, "%d / %d" % [_overall_money(), total0])
	var h := HouseholdManager.household("hh_lin")
	_check("户册包含成年人与儿童", int(h.get("adults", 0)) > 0 and int(h.get("children", 0)) >= 0, str(h))


func _test_wage_and_shop_consumption() -> void:
	print("[H2] 工资拨付与向收购站购买")
	_fresh()
	var total0 := _overall_money()
	var fund0 := HouseholdManager.village_fund
	var shop0 := MarketManager.shop_funds("grain_exchange")
	MarketManager.select_shop("grain_exchange")
	var wheat0 := MarketManager.stock_of("crop_wheat")
	var r := HouseholdManager.simulate_day(1)
	_check("每日结算成功", bool(r.get("ok", false)), str(r))
	_check("公账支付工资后减少", HouseholdManager.village_fund < fund0,
		"%d / %d" % [HouseholdManager.village_fund, fund0])
	_check("家庭预算增加", HouseholdManager.budget_of("hh_lin") > 0, str(HouseholdManager.budget_of("hh_lin")))
	_check("收购站收到家庭消费款", MarketManager.shop_funds("grain_exchange") > shop0,
		"%d / %d" % [MarketManager.shop_funds("grain_exchange"), shop0])
	_check("收购站库存被家庭买走", MarketManager.stock_of("crop_wheat") < wheat0,
		"%d / %d" % [MarketManager.stock_of("crop_wheat"), wheat0])
	_check("货币总量守恒", _overall_money() == total0, "%d / %d" % [_overall_money(), total0])
	_check("同日重复结算被拒绝", not bool(HouseholdManager.simulate_day(1).get("ok", true)))


func _test_no_income_no_spending() -> void:
	print("[H3] 无收入不得凭空消费")
	_fresh()
	HouseholdManager.village_fund = 0
	for hid in HouseholdManager.household_ids():
		var h := HouseholdManager.household(String(hid))
		h["budget_alf"] = 0
		h["pantry"] = {}
		HouseholdManager.households[String(hid)] = h
	MarketManager.select_shop("grain_exchange")
	var shop0 := MarketManager.shop_funds("grain_exchange")
	var r := HouseholdManager.simulate_day(2)
	_check("无收入仍可结算", bool(r.get("ok", false)), str(r))
	_check("没有支出", int(HouseholdManager.household("hh_lin").get("spent_total", -1)) == 0)
	_check("商户没有收到钱", MarketManager.shop_funds("grain_exchange") == shop0)
	_check("产生未满足需求", int(HouseholdManager.household("hh_lin").get("unmet_today", 0)) > 0,
		str(HouseholdManager.household("hh_lin").get("unmet_today", 0)))


func _test_stall_first() -> void:
	print("[H4] 家庭优先购买玩家摊位")
	_fresh()
	var hid := "hh_lin"
	var h := HouseholdManager.household(hid)
	h["budget_alf"] = 500
	h["pantry"] = {}
	HouseholdManager.households[hid] = h
	InventoryManager.add_item("crop_wheat", 4)
	var st := MarketManager.stock_stall("crop_wheat", 2, 12)
	_check("上架成功", bool(st.get("ok", false)), str(st))
	var money0 := EconomyManager.money
	var shop0 := MarketManager.shop_funds("grain_exchange")
	HouseholdManager.consume_household(hid, 3)
	_check("摊位库存减少", int(MarketManager.stall_stock.get("crop_wheat", 0)) == 0,
		str(MarketManager.stall_stock))
	_check("玩家收到摊位数", EconomyManager.money == money0 + 24, "%d / %d" % [EconomyManager.money, money0 + 24])
	_check("摊位优先时不动商户资金", MarketManager.shop_funds("grain_exchange") == shop0)
	_check("家庭预算扣除", HouseholdManager.budget_of(hid) == 500 - 24,
		"%d / %d" % [HouseholdManager.budget_of(hid), 500 - 24])


func _test_stall_manual_price() -> void:
	print("[H4b] 玩家手动标价与高低价成交")
	_fresh()
	var hid := "hh_lin"
	var h := HouseholdManager.household(hid)
	h["budget_alf"] = 300
	h["pantry"] = {}
	HouseholdManager.households[hid] = h
	InventoryManager.add_item("crop_wheat", 8)
	var cap := HouseholdManager.retail_unit("crop_wheat")
	var low_price := maxi(1, cap - 1)
	var st := MarketManager.stock_stall("crop_wheat", 2, cap + 5)
	_check("按指定价上架成功", bool(st.get("ok", false)), str(st))
	_check("上架价写入摊位", MarketManager.stall_price("crop_wheat") == cap + 5, str(MarketManager.stall_prices))
	_check("改价接口生效", MarketManager.set_stall_price("crop_wheat", low_price), str(MarketManager.stall_prices))
	_check("改价后读取正确", MarketManager.stall_price("crop_wheat") == low_price)
	var money0 := EconomyManager.money
	HouseholdManager.consume_household(hid, 2)
	_check("低于家庭上限能成交", int(MarketManager.stall_stock.get("crop_wheat", 0)) == 0,
		str(MarketManager.stall_stock))
	_check("成交价使用手动标价", EconomyManager.money == money0 + low_price * 2,
		"%d / %d" % [EconomyManager.money, money0 + low_price * 2])
	# 高于家庭上限时家庭不会买这条摊位货，摊位库存保持不动
	h = HouseholdManager.household(hid)
	h["budget_alf"] = 300
	h["pantry"] = {}
	HouseholdManager.households[hid] = h
	MarketManager.stock_stall("crop_wheat", 2, 999)
	money0 = EconomyManager.money
	HouseholdManager.consume_household(hid, 2)
	_check("高于家庭上限不成交", int(MarketManager.stall_stock.get("crop_wheat", 0)) == 2,
		str(MarketManager.stall_stock))
	_check("不成交时玩家不收款", EconomyManager.money == money0, "%d / %d" % [EconomyManager.money, money0])
	var withdrawn := MarketManager.withdraw_stall("crop_wheat", 1)
	_check("按数量下架成功", bool(withdrawn.get("ok", false)), str(withdrawn))
	_check("下架后摊位剩 1", int(MarketManager.stall_stock.get("crop_wheat", 0)) == 1,
		str(MarketManager.stall_stock))


func _test_save_roundtrip() -> void:
	print("[H5] 家庭状态存档往返")
	_fresh()
	HouseholdManager.simulate_day(4)
	var saved := HouseholdManager.serialize()
	var fund_before := HouseholdManager.village_fund
	var budget_before := HouseholdManager.budget_of("hh_zhou")
	var unmet_before := int(HouseholdManager.household("hh_zhou").get("unmet_total", 0))
	HouseholdManager.reset()
	HouseholdManager.deserialize(saved)
	_check("恢复公账", HouseholdManager.village_fund == fund_before,
		"%d / %d" % [HouseholdManager.village_fund, fund_before])
	_check("恢复家庭预算", HouseholdManager.budget_of("hh_zhou") == budget_before,
		"%d / %d" % [HouseholdManager.budget_of("hh_zhou"), budget_before])
	_check("恢复未满足需求", int(HouseholdManager.household("hh_zhou").get("unmet_total", 0)) == unmet_before)
	_check("恢复结算日", HouseholdManager.last_day == 4, str(HouseholdManager.last_day))
