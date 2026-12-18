extends Node
## v1.36.0 炉边小馆升级（大橱窗 / 暖灯招牌 / 堂食角）自动化验收：
## 升级定义与购买限制 → 大橱窗 6→8 格并可用新格上架/结算 → 暖灯招牌客流 ×1.15 →
## 堂食角多样性加成 8%→12% / 上限 32%→48% → 三项任意顺序买断与重复拒绝 → 存档往返/旧档/脏数据清洗 → 重置。
## 运行：godot --headless --path <project> res://tests/test_town_shop_upgrades.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 小馆升级测试（v1.36.0）========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	TownShopManager.ensure_loaded()
	_test_data_defs()
	_test_purchase_guards()
	_test_big_window()
	_test_signboard()
	_test_dining_corner()
	_test_order_and_total_cost()
	_test_big_window_settlement()
	_test_save_roundtrip()
	_test_old_save_and_cleaning()
	_test_reset()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 小馆升级通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])
	print(lines[lines.size() - 1])


func _fresh(money: int = 100000) -> void:
	SaveManager.start_new_game()
	TownShopManager.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	EconomyManager.reset()
	EconomyManager.money = money
	# 声望是账号级的，存在用户目录里；测试必须清零，否则别的套件写过的经验值会把客流基准顶高
	PlayerProfileStore.reset_profile()
	ReputationManager.reset_for_new_game()
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	_at_day(0, 9, 0)
	TownShopManager._day_snapshots.clear()
	TownShopManager._snapshot_day(0)


func _at_day(day_index: int, hour: int = 9, minute: int = 0) -> void:
	TimeManager.year = 1
	TimeManager.season = int(day_index / 14) % 4
	TimeManager.day_index = day_index
	TimeManager.day = day_index % 14 + 1
	TimeManager.world_minutes_total = day_index * 1440 + hour * 60 + minute
	TimeManager.total_minutes = hour * 60 + minute


func _give_batch(item_id: String, n: int, quality: String = "common", created: int = -1) -> String:
	var c := created
	if c < 0:
		c = int(TimeManager.world_minutes_total)
	InventoryManager.add_batch_to("bag", item_id, n, c, "test_upgrade", quality, false, 1.0, {})
	for raw in InventoryManager.batches_in("bag", item_id):
		var s: Dictionary = raw
		if int(s.get("count", 0)) == n and int(s.get("created", 0)) == c and String(s.get("quality", "")) == quality:
			return String(s.get("batch_id", ""))
	return ""


func _place(item_id: String, slot: int, n: int = 2) -> bool:
	var bid := _give_batch(item_id, n)
	var q := String(InventoryManager.get_def(item_id).get("name", ""))
	return bool(TownShopManager.place_from_bag(item_id, "common", bid, "market", n, slot).get("ok", false)) and q != ""


func _sunny_snap(day: int = 0) -> Dictionary:
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	TownShopManager._day_snapshots.erase(day)
	return TownShopManager._snapshot_day(day)


func _test_data_defs() -> void:
	print("--- 升级定义")
	TownShopManager.reset_new_game()
	_check("版本号 v5 数据（v1.39 起）", int(TownShopManager.cfg.get("version", 0)) == 5)
	var ids := TownShopManager.upgrade_ids()
	_check("升级顺序含三项", ids == ["big_window", "signboard", "dining_corner"], str(ids))
	_check("大橱窗名称", TownShopManager.upgrade_name("big_window") == "大橱窗")
	_check("暖灯招牌名称", TownShopManager.upgrade_name("signboard") == "暖灯招牌")
	_check("堂食角名称", TownShopManager.upgrade_name("dining_corner") == "堂食角")
	_check("大橱窗费用 8800", TownShopManager.upgrade_cost("big_window") == 8800)
	_check("暖灯招牌费用 4800", TownShopManager.upgrade_cost("signboard") == 4800)
	_check("堂食角费用 6600", TownShopManager.upgrade_cost("dining_corner") == 6600)
	_check("大橱窗 +2 格", int(TownShopManager.upgrade_def("big_window").get("slot_bonus", 0)) == 2)
	_check("招牌倍率 1.15", absf(float(TownShopManager.upgrade_def("signboard").get("traffic_mult", 0.0)) - 1.15) < 0.0001)
	_check("堂食角每类 +0.04", absf(float(TownShopManager.upgrade_def("dining_corner").get("diversity_per_category_bonus", 0.0)) - 0.04) < 0.0001)
	_check("堂食角上限 +0.16", absf(float(TownShopManager.upgrade_def("dining_corner").get("diversity_cap_bonus", 0.0)) - 0.16) < 0.0001)
	_check("默认 6 格", TownShopManager.slots_count() == 6)
	_check("默认无升级", not TownShopManager.upgrade_owned("big_window") and not TownShopManager.upgrade_owned("signboard") and not TownShopManager.upgrade_owned("dining_corner"))
	_check("未知升级返回空定义", TownShopManager.upgrade_def("nope").is_empty())
	_check("默认橱窗数组 6 格", TownShopManager.trays.size() == 6)


func _test_purchase_guards() -> void:
	print("--- 购买限制")
	_fresh(50000)
	var m0 := int(EconomyManager.money)
	var r_not := TownShopManager.buy_upgrade("big_window")
	_check("未买房不能升级", not bool(r_not.get("ok", true)) and String(r_not.get("reason", "")) == "not_owned")
	_check("未买房不扣钱", int(EconomyManager.money) == m0)
	TownShopManager.buy_shop()
	_check("买房后仍无升级", TownShopManager.owned_upgrades().is_empty())
	var m1 := int(EconomyManager.money)
	var r_unknown := TownShopManager.buy_upgrade("nope")
	_check("未知升级拒绝", not bool(r_unknown.get("ok", true)) and String(r_unknown.get("reason", "")) == "unknown_upgrade")
	_check("未知升级不扣钱", int(EconomyManager.money) == m1)
	EconomyManager.money = 8799
	var r_poor := TownShopManager.buy_upgrade("big_window")
	_check("差 1 金不能买大橱窗", not bool(r_poor.get("ok", true)) and String(r_poor.get("reason", "")) == "not_enough_money")
	_check("余额不足不扣钱不改状态", int(EconomyManager.money) == 8799 and not TownShopManager.upgrade_owned("big_window") and TownShopManager.slots_count() == 6)
	EconomyManager.money = 8800
	var r_ok := TownShopManager.buy_upgrade("big_window")
	_check("正好 8800 可买大橱窗", bool(r_ok.get("ok", false)) and int(EconomyManager.money) == 0)
	_check("大橱窗已生效", TownShopManager.upgrade_owned("big_window") and TownShopManager.slots_count() == 8)
	EconomyManager.money = 50000
	var m2 := int(EconomyManager.money)
	var r_again := TownShopManager.buy_upgrade("big_window")
	_check("重复购买大橱窗拒绝", not bool(r_again.get("ok", true)) and String(r_again.get("reason", "")) == "already_owned")
	_check("重复购买不扣钱", int(EconomyManager.money) == m2)


func _test_big_window() -> void:
	print("--- 大橱窗 6→8 格")
	_fresh()
	TownShopManager.buy_shop()
	TownShopManager.buy_upgrade("big_window")
	_check("橱窗 8 格", TownShopManager.slots_count() == 8)
	_check("trays 同步 8 格", TownShopManager.trays.size() == 8)
	_check("第 7/8 格为空", TownShopManager.tray_view(6).get("empty", false) and TownShopManager.tray_view(7).get("empty", false))
	_check("新格默认定价市价", String(TownShopManager.tray_view(6).get("tier", "")) == "market")
	var r7 := TownShopManager.place_from_bag("food_cheese_bread", "common", _give_batch("food_cheese_bread", 3), "market", 3, 6)
	_check("可向第 7 格上架", bool(r7.get("ok", false)) and int(r7.get("slot", -1)) == 6)
	var r8 := TownShopManager.place_from_bag("food_tomato_soup", "common", _give_batch("food_tomato_soup", 2), "budget", 2, 7)
	_check("可向第 8 格上架", bool(r8.get("ok", false)) and int(r8.get("slot", -1)) == 7)
	_check("新格库存计入总库存", TownShopManager.total_inventory() == 5)
	_check("大橱窗总容量 8×12=96", TownShopManager.slots_count() * TownShopManager.stack_limit() == 96)
	# 自动找格也能落进新增格：占满前 7 格再放会进第 8 格
	_fresh()
	TownShopManager.buy_shop()
	TownShopManager.buy_upgrade("big_window")
	var fillers := ["food_cheese_bread", "food_tomato_soup", "food_apple_pie", "food_apple_juice", "food_roasted_corn", "food_pumpkin_mash", "food_carrot_potato_pan"]
	for i in 7:
		TownShopManager.place_from_bag(String(fillers[i]), "common", _give_batch(String(fillers[i]), 1), "market", 1, -1)
	var auto8 := TownShopManager.place_from_bag("food_grilled_fish", "common", _give_batch("food_grilled_fish", 1), "market", 1, -1)
	_check("前 7 格占满后自动落第 8 格", bool(auto8.get("ok", false)) and int(auto8.get("slot", -1)) == 7)
	# 扩容前旧 6 格数据在扩容后保留，新格为空
	_fresh()
	TownShopManager.buy_shop()
	TownShopManager.place_from_bag("food_cheese_bread", "common", _give_batch("food_cheese_bread", 4), "market", 4, 0)
	TownShopManager.buy_upgrade("big_window")
	_check("扩容保留第 1 格库存", TownShopManager.tray_qty(TownShopManager.trays[0]) == 4 and TownShopManager.slots_count() == 8)


func _test_signboard() -> void:
	print("--- 暖灯招牌 ×1.15")
	_fresh()
	_check("平时空店基准客流 6", int(TownShopManager.preview_traffic(_sunny_snap()).get("guests", 0)) == 6)
	var before_mult := float(TownShopManager.upgrade_def("signboard").get("traffic_mult", 1.0))
	TownShopManager.buy_shop()
	TownShopManager.buy_upgrade("signboard")
	var pv := TownShopManager.preview_traffic(_sunny_snap())
	_check("招牌空店客流 7（6×1.15 四舍五入）", int(pv.get("guests", 0)) == 7, str(pv))
	_check("招牌口径 sign_mult=1.15", absf(float(pv.get("sign_mult", 0.0)) - before_mult) < 0.0001)
	_check("招牌不改变基础客流", absf(float(pv.get("base", 0.0)) - 6.0) < 0.0001)
	_check("招牌 adjusted=6.9", absf(float(pv.get("adjusted", 0.0)) - 6.9) < 0.0001)
	# 空店预览与有库存计算口径一致
	TownShopManager.place_from_bag("food_cheese_bread", "common", _give_batch("food_cheese_bread", 2), "market", 2, 0)
	var pv2 := TownShopManager.preview_traffic(_sunny_snap())
	_check("有库存时 adjusted 仍 6.9", absf(float(pv2.get("adjusted", 0.0)) - 6.9) < 0.0001)
	_check("有库存时客流 7", int(pv2.get("guests", 0)) == 7)
	# 招牌倍率只影响一次，不随再次进入重复叠乘
	var pv3 := TownShopManager.preview_traffic(_sunny_snap())
	_check("重复预览不重复叠乘", absf(float(pv3.get("adjusted", 0.0)) - 6.9) < 0.0001)


func _test_dining_corner() -> void:
	print("--- 堂食角多样性加成")
	_fresh()
	TownShopManager.buy_shop()
	var items := ["food_cheese_bread", "food_tomato_soup", "food_apple_pie", "food_apple_juice", "food_roasted_corn"]
	for i in items.size():
		TownShopManager.place_from_bag(items[i], "common", _give_batch(items[i], 2), "market", 2, i)
	var pv0 := TownShopManager.preview_traffic(_sunny_snap())
	_check("5 个品类", int(pv0.get("diversity_count", 0)) == 5, str(pv0))
	_check("升级前每类 +8% 上限 32%", absf(float(pv0.get("diversity_bonus", 0.0)) - 0.32) < 0.0001)
	TownShopManager.buy_upgrade("dining_corner")
	var pv1 := TownShopManager.preview_traffic(_sunny_snap())
	_check("升级后每类 +12% 上限 48%", absf(float(pv1.get("diversity_bonus", 0.0)) - 0.48) < 0.0001, str(pv1))
	_check("堂食角只影响多样性不改基础", absf(float(pv1.get("adjusted", 0.0)) - float(pv0.get("adjusted", 0.0))) < 0.0001)
	# 3 品类时：0.16 -> 0.24，不触发上限
	_fresh()
	TownShopManager.buy_shop()
	for i in 3:
		TownShopManager.place_from_bag(items[i], "common", _give_batch(items[i], 1), "market", 1, i)
	var pv2 := TownShopManager.preview_traffic(_sunny_snap())
	_check("3 品类升级前 +16%", absf(float(pv2.get("diversity_bonus", 0.0)) - 0.16) < 0.0001)
	TownShopManager.buy_upgrade("dining_corner")
	var pv3 := TownShopManager.preview_traffic(_sunny_snap())
	_check("3 品类升级后 +24%", absf(float(pv3.get("diversity_bonus", 0.0)) - 0.24) < 0.0001, str(pv3))
	_check("客流因多样性提高", int(pv3.get("guests", 0)) >= int(pv2.get("guests", 0)))


func _test_order_and_total_cost() -> void:
	print("--- 任意顺序与总价")
	var orders := [["signboard", "dining_corner", "big_window"], ["dining_corner", "big_window", "signboard"], ["big_window", "signboard", "dining_corner"]]
	for order in orders:
		_fresh()
		TownShopManager.buy_shop()
		var m0 := int(EconomyManager.money)
		for uid in order:
			var r := TownShopManager.buy_upgrade(String(uid))
			_check("顺序 %s 买 %s" % ["-".join(order), String(uid)], bool(r.get("ok", false)))
		_check("顺序 %s 总花 20200" % "-".join(order), m0 - int(EconomyManager.money) == 20200)
		_check("顺序 %s 三项全有且 8 格" % "-".join(order), TownShopManager.owned_upgrades().size() == 3 and TownShopManager.slots_count() == 8)


func _test_big_window_settlement() -> void:
	print("--- 扩容后第 7/8 格参与结算")
	_fresh()
	TownShopManager.buy_shop()
	TownShopManager.buy_upgrade("big_window")
	TownShopManager.place_from_bag("food_tomato_soup", "common", _give_batch("food_tomato_soup", 4, "common"), "market", 4, 6)
	TownShopManager.place_from_bag("food_apple_pie", "common", _give_batch("food_apple_pie", 4, "common"), "market", 4, 7)
	var st := TownShopManager.settle_day(0)
	_check("第 7/8 格参与结算", bool(st.get("ok", false)) and Array(st.get("lines", [])).size() == 2)
	var saw6 := false
	var saw7 := false
	for raw in st.get("lines", []):
		var l: Dictionary = raw
		if int(l.get("slot", -1)) == 6 and String(l.get("name", "")).length() > 0:
			saw6 = true
		if int(l.get("slot", -1)) == 7 and String(l.get("name", "")).length() > 0:
			saw7 = true
	_check("账本含第 7 格明细", saw6)
	_check("账本含第 8 格明细", saw7)
	_check("扩容后售出与收入合理", int(st.get("sold", 0)) > 0 and int(st.get("revenue", 0)) > 0 and TownShopManager.pending_cash == int(st.get("revenue", 0)))
	_check("剩余库存仍在 8 格内", TownShopManager.trays.size() == 8 and TownShopManager.total_inventory() == 8 - int(st.get("sold", 0)))


func _test_save_roundtrip() -> void:
	print("--- 存档往返")
	_fresh()
	TownShopManager.buy_shop()
	TownShopManager.buy_upgrade("big_window")
	TownShopManager.buy_upgrade("dining_corner")
	TownShopManager.place_from_bag("food_tomato_soup", "common", _give_batch("food_tomato_soup", 3), "market", 3, 7)
	var ser := TownShopManager.serialize()
	_check("序列化含 upgrades", typeof(ser.get("upgrades", null)) == TYPE_DICTIONARY)
	_check("序列化记录 big_window/dining_corner", bool((ser.get("upgrades", {}) as Dictionary).get("big_window", false)) and bool((ser.get("upgrades", {}) as Dictionary).get("dining_corner", false)))
	_check("序列化未买 signboard", not bool((ser.get("upgrades", {}) as Dictionary).get("signboard", true)))
	_check("序列化 trays 8 格", Array(ser.get("trays", [])).size() == 8)
	TownShopManager.reset_new_game()
	TownShopManager.deserialize(ser)
	_check("读档恢复 big_window/dining_corner", TownShopManager.upgrade_owned("big_window") and TownShopManager.upgrade_owned("dining_corner") and not TownShopManager.upgrade_owned("signboard"))
	_check("读档恢复 8 格", TownShopManager.slots_count() == 8 and TownShopManager.trays.size() == 8)
	_check("读档保留第 8 格 3 份菜", TownShopManager.tray_qty(TownShopManager.trays[7]) == 3 and String((TownShopManager.trays[7] as Dictionary).get("item_id", "")) == "food_tomato_soup")
	var ser2 := TownShopManager.serialize()
	_check("二次序列化升级一致", ser2.get("upgrades", {}) == ser.get("upgrades", {}))


func _test_old_save_and_cleaning() -> void:
	print("--- 旧档兼容与脏数据清洗")
	_fresh()
	# 旧档无 upgrades 字段、6 格
	var old_save := {
		"version": 1, "owned": true, "pending_cash": 120,
		"trays": [
			{"item_id": "food_cheese_bread", "quality": "common", "tier": "market", "batches": [{"created": 0, "keeping": 1.0, "qty": 2}]},
		],
		"ledger": [], "last_settled_day": 0, "total_sold": 2, "total_revenue": 10,
	}
	TownShopManager.deserialize(old_save)
	_check("旧档默认无升级", TownShopManager.owned_upgrades().is_empty() and TownShopManager.slots_count() == 6)
	_check("旧档 6 格且第 1 格保留", TownShopManager.trays.size() == 6 and TownShopManager.tray_qty(TownShopManager.trays[0]) == 2)
	_check("旧档待领与累计保留", TownShopManager.pending_cash == 120 and TownShopManager.total_sold == 2 and TownShopManager.total_revenue == 10)
	# 脏数据：非字典、未知键、非 bool 值；trays 仅 1 格但 big_window 已开
	var dirty := {
		"owned": true, "pending_cash": -50, "total_sold": -3, "total_revenue": -9,
		"upgrades": {"big_window": true, "signboard": "yes", "dining_corner": 1, "hacked": true},
		"trays": [{"item_id": "food_cheese_bread", "quality": "common", "tier": "market", "batches": [{"created": 0, "keeping": 1.0, "qty": 1}]}],
		"ledger": [],
	}
	TownShopManager.deserialize(dirty)
	_check("合法 big_window=true 保留", TownShopManager.upgrade_owned("big_window") and TownShopManager.slots_count() == 8)
	_check("非 bool signboard 清洗为 false", not TownShopManager.upgrade_owned("signboard"))
	_check("非 bool dining_corner 清洗为 false", not TownShopManager.upgrade_owned("dining_corner"))
	_check("未知升级键不进 upgrades", not (TownShopManager.upgrades as Dictionary).has("hacked"))
	_check("缺格自动补齐至 8 格", TownShopManager.trays.size() == 8 and TownShopManager.tray_qty(TownShopManager.trays[0]) == 1)
	_check("负待领/累计清洗为 0", TownShopManager.pending_cash == 0 and TownShopManager.total_sold == 0 and TownShopManager.total_revenue == 0)
	# upgrades 非字典时全部默认未升级
	var dirty2 := {"owned": true, "upgrades": ["big_window"], "trays": []}
	TownShopManager.deserialize(dirty2)
	_check("upgrades 非字典按无升级处理", TownShopManager.owned_upgrades().is_empty() and TownShopManager.slots_count() == 6 and TownShopManager.trays.size() == 6)
	# 无 big_window 但旧档 trays 多出两格：截断到 6
	var over := {"owned": true, "upgrades": {"big_window": false}, "trays": []}
	for i in 8:
		(over["trays"] as Array).append({"item_id": "food_cheese_bread", "quality": "common", "tier": "market", "batches": [{"created": 0, "keeping": 1.0, "qty": 1}]})
	TownShopManager.deserialize(over)
	_check("未开大橱窗时多出的 2 格被截断", TownShopManager.trays.size() == 6 and TownShopManager.slots_count() == 6)


func _test_reset() -> void:
	print("--- 新游戏重置")
	_fresh()
	TownShopManager.buy_shop()
	TownShopManager.buy_upgrade("big_window")
	TownShopManager.buy_upgrade("signboard")
	TownShopManager.buy_upgrade("dining_corner")
	TownShopManager.place_from_bag("food_cheese_bread", "common", _give_batch("food_cheese_bread", 2), "market", 2, 6)
	TownShopManager.reset_new_game()
	_check("重置清空三项升级", TownShopManager.owned_upgrades().is_empty())
	_check("重置回到 6 格", TownShopManager.slots_count() == 6 and TownShopManager.trays.size() == 6)
	_check("重置清空库存与归属", TownShopManager.total_inventory() == 0 and not TownShopManager.is_owned())
	_check("重置后客流回到基准 6", int(TownShopManager.preview_traffic(_sunny_snap()).get("guests", 0)) == 6)
