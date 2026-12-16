extends Node
## M2 村镇商户（班尼特杂货铺）接入测试
## 覆盖：商户注册 / 独立库存 / 独立资金 / 跨店不串账 / 营业时段 / 存档往返 / 老档初始化。
## 运行：godot --headless --path <project> res://tests/test_market_bennett.tscn

var passed := 0
var failed := 0
var lines: Array = []

const SID := "bennetts_general_store"
const SLOT := 5


func _ready() -> void:
	print("======== 沃野纪事 村镇商户接入测试（M2）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	MarketManager.ensure_loaded()
	MarketManager.reset()
	_test_registered()
	_test_independent_stock()
	_test_independent_funds()
	_test_no_cross_talk()
	_test_open_hours()
	_test_save_roundtrip()
	_test_entry_mapping()
	_test_old_save_bootstrap()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 村镇商户通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _test_registered() -> void:
	print("[B1] 商户注册")
	var ids := MarketManager.shop_ids()
	_check("商户目录里有班尼特杂货铺", ids.has(SID), str(ids))
	_check("能切到班尼特杂货铺", MarketManager.select_shop(SID))
	_check("店名正确", MarketManager.shop_name == "班尼特杂货铺", MarketManager.shop_name)
	_check("是卖方（不挡买）", not MarketManager.is_buyer_shop(), MarketManager.shop_kind)
	_check("货架非空", MarketManager.shop_items().size() >= 6, str(MarketManager.shop_items().size()))


func _test_independent_stock() -> void:
	print("[B2] 独立库存")
	MarketManager.select_shop(SID)
	var salt_b := MarketManager.stock_of("salt")
	_check("杂货铺有粗盐", salt_b > 0, str(salt_b))
	# 种子店不卖面包：切成「不限量」(-1) 或 0，都不该和杂货铺同账
	MarketManager.select_shop("seed_shop")
	var salt_s := MarketManager.stock_of("salt")
	_check("种子店也卖粗盐，但记在自己的账上", salt_s > 0, str(salt_s))
	# 种子店种子在杂货铺里没有
	var seed_b := MarketManager.stock_of("seed_wheat")
	MarketManager.select_shop(SID)
	var seed_g := MarketManager.stock_of("seed_wheat")
	_check("杂货铺不卖种子店的种子", seed_g <= 0, "seed店=%d 杂货铺=%d" % [seed_b, seed_g])


func _test_independent_funds() -> void:
	print("[B3] 独立资金")
	var fb := MarketManager.shop_funds(SID)
	var fs := MarketManager.shop_funds("seed_shop")
	_check("杂货铺有独立资金", fb > 0, str(fb))
	_check("两家资金不相等", fb != fs, "杂货铺=%d 种子店=%d" % [fb, fs])


func _test_no_cross_talk() -> void:
	print("[B4] 跨店不串账")
	TimeManager.total_minutes = 600  # 10:00，两家都在营业
	MarketManager.select_shop(SID)
	EconomyManager.money = 5000
	var money0 := EconomyManager.money
	var b0 := MarketManager.stock_of("salt")
	var f0 := MarketManager.shop_funds(SID)
	var seed_b0 := MarketManager.shop_funds("seed_shop")
	var r := MarketManager.buy("salt", 1, "tx_bennett_salt_1")
	_check("在杂货铺买面包成功", bool(r.get("ok", false)), str(r))
	_check("玩家扣了钱", EconomyManager.money < money0, "%d → %d" % [money0, EconomyManager.money])
	_check("杂货铺库存 -1", MarketManager.stock_of("salt") == b0 - 1, "%d → %d" % [b0, MarketManager.stock_of("salt")])
	_check("钱进了杂货铺", MarketManager.shop_funds(SID) > f0, "%d → %d" % [f0, MarketManager.shop_funds(SID)])
	_check("种子店资金没动", MarketManager.shop_funds("seed_shop") == seed_b0, str(MarketManager.shop_funds("seed_shop")))
	# 幂等：同一 tx 不重复扣
	var money1 := EconomyManager.money
	var r2 := MarketManager.buy("salt", 1, "tx_bennett_salt_1")
	_check("同一 tx 不重复成交", EconomyManager.money == money1 and bool(r2.get("ok", false)), str(r2))
	# 卖空后不能买
	var left := MarketManager.stock_of("salt")
	if left > 0:
		MarketManager.buy("salt", left, "tx_bennett_salt_clear")
	_check("货架卖空", MarketManager.stock_of("salt") == 0, str(MarketManager.stock_of("salt")))
	var r3 := MarketManager.buy("salt", 1, "tx_bennett_salt_over")
	_check("卖空后买不到", not bool(r3.get("ok", true)), str(r3))


func _test_open_hours() -> void:
	print("[B5] 营业时段")
	MarketManager.select_shop(SID)
	TimeManager.total_minutes = 240  # 04:00，未开门
	var st := MarketManager.shop_status(SID)
	_check("凌晨闭店", not bool(st.get("open", true)), str(st))
	var r := MarketManager.buy("flour", 1, "tx_bennett_closed")
	_check("闭店买不了", not bool(r.get("ok", true)), str(r))
	_check("闭店提示带商户名", String(r.get("message", "")).contains("班尼特") or String(r.get("message", "")).contains("关"), String(r.get("message", "")))
	TimeManager.total_minutes = 600
	_check("白天开门", bool(MarketManager.shop_status(SID).get("open", false)))


func _test_save_roundtrip() -> void:
	print("[B6] 存档往返")
	TimeManager.total_minutes = 600
	MarketManager.select_shop(SID)
	MarketManager.buy("salt", 1, "tx_bennett_save_salt")
	var qty_before := MarketManager.stock_of("salt")
	var funds_before := MarketManager.shop_funds(SID)
	var block := MarketManager.serialize()
	MarketManager.reset()
	MarketManager.deserialize(block)
	_check("读档后仍指向杂货铺", MarketManager.shop_id == SID, MarketManager.shop_id)
	_check("读档后库存一致", MarketManager.stock_of("salt") == qty_before,
		"%d vs %d" % [MarketManager.stock_of("salt"), qty_before])
	_check("读档后资金一致", MarketManager.shop_funds(SID) == funds_before,
		"%d vs %d" % [MarketManager.shop_funds(SID), funds_before])


func _test_entry_mapping() -> void:
	print("[B7] 入口 → 商户映射")
	MarketManager.reset()
	_check("农场 shop 门 → 种子商店",
		MarketManager.shop_for_entry("central_farm", "shop") == "seed_shop",
		MarketManager.shop_for_entry("central_farm", "shop"))
	_check("村镇 shop 门 → 班尼特杂货铺",
		MarketManager.shop_for_entry("alderbrook_town", "shop") == SID,
		MarketManager.shop_for_entry("alderbrook_town", "shop"))
	_check("没配入口的房间不返回商户",
		MarketManager.shop_for_entry("alderbrook_town", "bakery") == "",
		MarketManager.shop_for_entry("alderbrook_town", "bakery"))
	MarketManager.select_shop("seed_shop")
	_check("进村镇门会切到杂货铺", MarketManager.enter_shop_for("alderbrook_town", "shop")
		and MarketManager.shop_id == SID, MarketManager.shop_id)
	_check("进农场门会切回种子店", MarketManager.enter_shop_for("central_farm", "shop")
		and MarketManager.shop_id == "seed_shop", MarketManager.shop_id)
	_check("无映射时不乱切", not MarketManager.enter_shop_for("alderbrook_town", "hall")
		and MarketManager.shop_id == "seed_shop", MarketManager.shop_id)


func _test_old_save_bootstrap() -> void:
	print("[B8] 老档初始化")
	# 模拟 v1.13.0 之前的存档块：只有 seed_shop / grain_exchange 的账，没有班尼特
	MarketManager.reset()
	var old := MarketManager.serialize()
	var slim_stocks: Dictionary = {}
	var slim_funds: Dictionary = {}
	for sid in ["seed_shop", "grain_exchange"]:
		if (old["stocks"] as Dictionary).has(sid):
			slim_stocks[sid] = (old["stocks"] as Dictionary)[sid]
		if (old["funds"] as Dictionary).has(sid):
			slim_funds[sid] = (old["funds"] as Dictionary)[sid]
	old["stocks"] = slim_stocks
	old["funds"] = slim_funds
	old["shop_id"] = "seed_shop"
	MarketManager.reset()
	MarketManager.deserialize(old)
	_check("老档读入不报错且仍在种子店", MarketManager.shop_id == "seed_shop", MarketManager.shop_id)
	_check("班尼特商户按配置存在", MarketManager.shop_ids().has(SID), str(MarketManager.shop_ids()))
	_check("能切到班尼特", MarketManager.select_shop(SID))
	var q := MarketManager.stock_of("salt")
	_check("班尼特按配置初始化库存", q > 0, str(q))
	var f := MarketManager.shop_funds(SID)
	_check("班尼特按配置初始化资金", f > 0, str(f))
	# 幂等：再读一次同样的老档，结果不变
	var q1 := MarketManager.stock_of("salt")
	var f1 := MarketManager.shop_funds(SID)
	MarketManager.deserialize(old)
	MarketManager.select_shop(SID)   # stock_of 依赖当前商户，比之前先切回来
	_check("重复迁移幂等（库存）", MarketManager.stock_of("salt") == q1,
		"%d vs %d" % [MarketManager.stock_of("salt"), q1])
	_check("重复迁移幂等（资金）", MarketManager.shop_funds(SID) == f1, str(MarketManager.shop_funds(SID)))