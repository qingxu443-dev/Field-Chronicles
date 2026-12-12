extends Node
## M4 多商户账本测试
## 覆盖：商户切换、收购站独立库存、购买门禁、出售回补只影响当前商户、存档往返。
## 运行：godot --headless --path <project> res://tests/test_market_multi_shop.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 多商户账本测试（M4）========")
	TimeManager.running = false
	MarketManager.ensure_loaded()
	_test_catalog()
	_test_switch()
	_test_sell_into_current_shop()
	_test_save_roundtrip()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 多商户通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _test_catalog() -> void:
	print("[S1] 商户目录")
	MarketManager.reset()
	MarketManager.select_shop("seed_shop")
	var ids := MarketManager.shop_ids()
	_check("至少两个商户", ids.size() >= 2, str(ids))
	_check("包含种子商店", ids.has("seed_shop"), str(ids))
	_check("包含集市收购站", ids.has("grain_exchange"), str(ids))
	_check("种子商店是卖方", not MarketManager.is_buyer_shop())
	_check("默认商户名", MarketManager.shop_name == "种子商店", MarketManager.shop_name)


func _test_switch() -> void:
	print("[S2] 切换商户与购买门禁")
	var money0 := EconomyManager.money
	_check("切到收购站", MarketManager.select_shop("grain_exchange"))
	_check("收购站标记为买方", MarketManager.is_buyer_shop())
	_check("名称切换", MarketManager.shop_name == "集市收购站", MarketManager.shop_name)
	var r := MarketManager.buy("crop_wheat", 1)
	_check("收购站不卖作物", not bool(r.get("ok", true)), str(r))
	_check("失败不扣款", EconomyManager.money == money0, str(EconomyManager.money))
	_check("未知商户切换失败", not MarketManager.select_shop("no_such_shop"))


func _test_sell_into_current_shop() -> void:
	print("[S3] 出售只回补当前商户")
	MarketManager.reset()
	MarketManager.select_shop("seed_shop")
	var seed_stock_before := MarketManager.stock_of("crop_wheat")
	MarketManager.select_shop("grain_exchange")
	var buyer_before := MarketManager.stock_of("crop_wheat")
	InventoryManager.add_item("crop_wheat", 3)
	var money0 := EconomyManager.money
	var r := MarketManager.sell("crop_wheat", 2, "tx-multi-shop-sell")
	_check("收购站收下小麦", bool(r.get("ok", false)), str(r))
	_check("出售入账", EconomyManager.money > money0, "%d / %d" % [EconomyManager.money, money0])
	_check("收购站库存增加并封顶", MarketManager.stock_of("crop_wheat") == mini(80, buyer_before + 2),
		"%d / %d" % [MarketManager.stock_of("crop_wheat"), mini(80, buyer_before + 2)])
	MarketManager.select_shop("seed_shop")
	_check("种子商店不跟踪作物库存", MarketManager.stock_of("crop_wheat") == seed_stock_before,
		"%d / %d" % [MarketManager.stock_of("crop_wheat"), seed_stock_before])
	MarketManager.select_shop("grain_exchange")
	_check("切回收购站仍保留库存", MarketManager.stock_of("crop_wheat") == mini(80, buyer_before + 2),
		"%d / %d" % [MarketManager.stock_of("crop_wheat"), mini(80, buyer_before + 2)])


func _test_save_roundtrip() -> void:
	print("[S4] 多商户存档往返")
	MarketManager.reset()
	MarketManager.select_shop("grain_exchange")
	InventoryManager.add_item("crop_corn", 2)
	MarketManager.sell("crop_corn", 2, "tx-multi-shop-save")
	var qty_before := MarketManager.stock_of("crop_corn")
	var saved := MarketManager.serialize()
	MarketManager.reset()
	MarketManager.select_shop("seed_shop")
	MarketManager.deserialize(saved)
	_check("读档恢复当前商户", MarketManager.shop_id == "grain_exchange", MarketManager.shop_id)
	_check("读档恢复收购站库存", MarketManager.stock_of("crop_corn") == qty_before,
		"%d / %d" % [MarketManager.stock_of("crop_corn"), qty_before])
	_check("读档后仍是买方", MarketManager.is_buyer_shop())
	MarketManager.select_shop("seed_shop")
	_check("读档后种子商店可正常切换", MarketManager.shop_name == "种子商店", MarketManager.shop_name)
