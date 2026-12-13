extends RefCounted
## EconomySimulation —— 可重复的经济模拟/压力驱动
##
## 只用于测试、平衡与验收，不进入正式存档；调用方必须先建立干净世界。
## 每天顺序：商户补货 → 合同结算 → 家庭工资/消费 → 玩家收成并出售一部分。
## 收成代表农场产出，不是货币；所有货币转移都必须让总量保持不变。

const DEFAULT_HARVEST := 4


func total_money() -> int:
	var total := EconomyManager.money
	for sid in MarketManager.shop_ids():
		total += MarketManager.shop_funds(String(sid))
	total += MarketManager.wholesale_funds()
	total += HouseholdManager.money_total()
	return total


func simulate(days: int = 30, harvest_per_day: int = DEFAULT_HARVEST) -> Dictionary:
	var start_total := total_money()
	var start_day := int(TimeManager.day_index)
	var violations: Array = []
	var trades := 0
	var sold := 0
	var unmet := 0
	var min_money := EconomyManager.money
	var max_money := EconomyManager.money
	var t0 := Time.get_ticks_msec()
	for offset in range(1, maxi(1, days) + 1):
		var day := start_day + offset
		TimeManager.day_index = day
		MarketManager.restock_all()
		MarketManager.settle_contracts(day)
		HouseholdManager.simulate_day(day)
		if harvest_per_day > 0:
			InventoryManager.add_item("crop_wheat", harvest_per_day)
		MarketManager.select_shop("grain_exchange")
		var sell_n := maxi(0, int(harvest_per_day / 2))
		if sell_n > 0:
			var r := MarketManager.sell("crop_wheat", sell_n, "sim_sell_%d" % day)
			if bool(r.get("ok", false)):
				trades += 1
				sold += sell_n
		min_money = mini(min_money, EconomyManager.money)
		max_money = maxi(max_money, EconomyManager.money)
		if EconomyManager.money < 0:
			violations.append("player_money_negative@%d" % day)
		if MarketManager.wholesale_funds() < 0:
			violations.append("wholesale_funds_negative@%d" % day)
		if _any_negative_stock():
			violations.append("negative_stock@%d" % day)
		for hid in HouseholdManager.household_ids():
			if HouseholdManager.budget_of(String(hid)) < 0:
				violations.append("household_budget_negative@%d" % day)
		for sid in MarketManager.shop_ids():
			if MarketManager.stock_of_shop(String(sid), "crop_wheat") < 0:
				violations.append("shop_stock_negative@%d" % day)
		for hid in HouseholdManager.household_ids():
			unmet += int(HouseholdManager.household(String(hid)).get("unmet_today", 0))
		if total_money() != start_total:
			violations.append("money_not_conserved@%d:%d!=%d" % [day, total_money(), start_total])
	var elapsed := Time.get_ticks_msec() - t0
	return {"days": days, "start_day": start_day, "end_day": start_day + days,
		"start_money": start_total, "end_money": total_money(), "conserved": total_money() == start_total,
		"trades": trades, "sold": sold, "unmet": unmet, "min_player_money": min_money,
		"max_player_money": max_money, "elapsed_ms": elapsed, "violations": violations,
		"merchant_funds": MarketManager.shop_funds("grain_exchange"),
		"village_fund": HouseholdManager.village_fund}


func _any_negative_stock() -> bool:
	for sid in MarketManager.shop_ids():
		for iid in MarketManager.stock_items_of(String(sid)):
			if MarketManager.stock_of_shop(String(sid), String(iid)) < 0:
				return true
	for iid in MarketManager.wholesale_items():
		if MarketManager.wholesale_stock_of(String(iid)) < 0:
			return true
	return false


func stress(iterations: int = 2000) -> Dictionary:
	var n := maxi(1, iterations)
	var t0 := Time.get_ticks_msec()
	var txs := 0
	for i in range(n):
		var q := EconomyManager.quote("crop_wheat", 1, "sell")
		if not q.is_empty() and int(q.get("unit", 0)) > 0:
			txs += 1
		if i % 20 == 0:
			MarketManager.report(7)
	var elapsed := Time.get_ticks_msec() - t0
	return {"iterations": n, "quotes_ok": txs, "elapsed_ms": elapsed,
		"per_iter_us": int(float(elapsed) * 1000.0 / float(n))}
