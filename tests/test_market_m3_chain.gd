extends Node
## M3 村镇加工品落点测试
## 覆盖：收购位与卖货架分离、卖出记商户账、收货架满整笔拒绝（不吞货）、补货不占收购位、买卖资金守恒。
## 运行：godot --headless --path <project> res://tests/test_market_m3_chain.tscn

var passed := 0
var failed := 0
var lines: Array = []

const SID := "bennetts_general_store"


func _ready() -> void:
	print("======== 沃野纪事 村镇加工品落点测试（M3）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	MarketManager.ensure_loaded()
	MarketManager.reset()
	TimeManager.total_minutes = 600
	_test_rack_separation()
	_test_sell_records()
	_test_rack_full()
	_test_restock_skips_rack()
	_test_conservation()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 加工品落点通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _test_rack_separation() -> void:
	print("[C1] 收购位不进卖货架")
	MarketManager.select_shop(SID)
	var items := MarketManager.shop_items()
	_check("卖货架有鸡蛋", items.has("egg"), str(items))
	_check("卖货架没有面包（只收不卖）", not items.has("bread"), str(items))
	_check("卖货架没有苹果派（只收不卖）", not items.has("food_apple_pie"), str(items))
	_check("收购位仍在账本里", MarketManager.is_tracked("bread"), str(MarketManager.stock_of("bread")))
	_check("卖货架条目数少于账本条数", items.size() < 14, "%d / 14" % items.size())


func _test_sell_records() -> void:
	print("[C2] 卖加工品进商户账")
	MarketManager.select_shop(SID)
	EconomyManager.money = 1000
	InventoryManager.add_to("bag", "bread", 10)
	var q0 := MarketManager.stock_of("bread")
	var f0 := MarketManager.shop_funds(SID)
	var m0 := EconomyManager.money
	var r: Dictionary = MarketManager.sell("bread", 4, "tx_m3_sell_bread")
	_check("卖出面包成功", bool(r.get("ok", false)), str(r))
	_check("商户收货架 +4", MarketManager.stock_of("bread") == q0 + 4,
		"%d → %d" % [q0, MarketManager.stock_of("bread")])
	_check("商户资金减少", MarketManager.shop_funds(SID) < f0,
		"%d → %d" % [f0, MarketManager.shop_funds(SID)])
	_check("玩家进账", EconomyManager.money > m0, "%d → %d" % [m0, EconomyManager.money])
	_check("背包扣货", InventoryManager.count_in("bag", "bread") == 6,
		str(InventoryManager.count_in("bag", "bread")))
	_check("钱货对等（商户减少=玩家增加）", f0 - MarketManager.shop_funds(SID) == EconomyManager.money - m0,
		"%d vs %d" % [f0 - MarketManager.shop_funds(SID), EconomyManager.money - m0])


func _test_rack_full() -> void:
	print("[C3] 收货架满了整笔拒绝")
	MarketManager.select_shop(SID)
	var left := int(MarketManager.stock_entry("bread").get("max", 0)) - MarketManager.stock_of("bread")
	InventoryManager.add_to("bag", "bread", left + 5)
	var bag0 := InventoryManager.count_in("bag", "bread")
	var money0 := EconomyManager.money
	var funds0 := MarketManager.shop_funds(SID)
	var over: Dictionary = MarketManager.sell("bread", left + 5, "tx_m3_over")
	_check("超出剩余位置被拒", not bool(over.get("ok", true)), str(over))
	_check("被拒时背包不变", InventoryManager.count_in("bag", "bread") == bag0, str(InventoryManager.count_in("bag", "bread")))
	_check("被拒时钱不变", EconomyManager.money == money0, "%d vs %d" % [EconomyManager.money, money0])
	_check("被拒时商户资金不变", MarketManager.shop_funds(SID) == funds0, str(MarketManager.shop_funds(SID)))
	_check("被拒提示说明位置不够", String(over.get("message", "")).contains("收货架"), String(over.get("message", "")))
	# 正好填满可以成交
	var exact: Dictionary = MarketManager.sell("bread", left, "tx_m3_exact")
	_check("正好填满可以卖", bool(exact.get("ok", false)), str(exact))
	_check("收货架到上限", MarketManager.stock_of("bread") == int(MarketManager.stock_entry("bread").get("max", 0)),
		str(MarketManager.stock_of("bread")))
	var after: Dictionary = MarketManager.sell("bread", 1, "tx_m3_after_full")
	_check("满仓后一个也卖不进", not bool(after.get("ok", true)), str(after))


func _test_restock_skips_rack() -> void:
	print("[C4] 补货不占收购位")
	MarketManager.select_shop(SID)
	var q_before := MarketManager.stock_of("bread")
	MarketManager.restock_all(true)
	_check("补货后收购位数量不变", MarketManager.stock_of("bread") == q_before,
		"%d → %d" % [q_before, MarketManager.stock_of("bread")])
	var bad := 0
	var sample := ""
	for f in MarketManager.restock_failures:
		# 只关心本店的收购位；grain_exchange 的收购位历史行为不归本版管
		if String((f as Dictionary).get("shop", "")) == SID and String((f as Dictionary).get("item", "")) == "bread":
			bad += 1
			sample = str(f)
	_check("补货记录里没有收购位报错", bad == 0, "%d %s" % [bad, sample])
	_check("卖货位正常补货", MarketManager.stock_of("egg") > 0, str(MarketManager.stock_of("egg")))


func _test_conservation() -> void:
	print("[C5] 买卖两侧资金守恒")
	MarketManager.select_shop(SID)
	EconomyManager.money = 3000
	var total0 := EconomyManager.money + MarketManager.shop_funds(SID)
	var b: Dictionary = MarketManager.buy("butter", 2, "tx_m3_buy_butter")
	_check("买黄油成功", bool(b.get("ok", false)), str(b))
	var total1 := EconomyManager.money + MarketManager.shop_funds(SID)
	_check("买入后资金总额守恒", total1 == total0, "%d vs %d" % [total0, total1])
	InventoryManager.add_to("bag", "jam", 3)
	var s: Dictionary = MarketManager.sell("jam", 3, "tx_m3_sell_jam")
	_check("卖果酱成功", bool(s.get("ok", false)), str(s))
	var total2 := EconomyManager.money + MarketManager.shop_funds(SID)
	_check("卖出后资金总额守恒", total2 == total0, "%d vs %d" % [total0, total2])
	# 另一家店完全不受影响
	var g0 := MarketManager.shop_funds("grain_exchange")
	MarketManager.select_shop("grain_exchange")
	_check("切换商户不改资金", MarketManager.shop_funds("grain_exchange") == g0, str(MarketManager.shop_funds("grain_exchange")))
