extends Node
## v1.38.0 炉边小馆「套餐牌与今日促销」自动化验收：
## 配置定义 → 切换限制与幂等 → 促销客流/售价影响 → 套餐备齐条件与加客/加价 →
## 日切结算账本口径（促销/套餐/未备齐/仅损耗）→ 存档往返/旧档/脏数据清洗/重置。
## 运行：godot --headless --path <project> res://tests/test_town_shop_promo.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 套餐牌与促销测试（v1.38.0）========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	TownShopManager.ensure_loaded()
	_test_config()
	_test_set_guards()
	_test_traffic_preview()
	_test_combo_ready_rules()
	_test_effective_price_and_view()
	_test_settlement_promo_combo()
	_test_settlement_combo_bonus()
	_test_settlement_not_ready_and_promo_only()
	_test_loss_entry()
	_test_save_roundtrip_and_cleaning()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 套餐促销通过 %d / 失败 %d ========" % [passed, failed])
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
	ReputationManager.reset_for_new_game()
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	_at_day(0, 9, 0)
	TownShopManager._day_snapshots.clear()
	_set_calm_snapshot(0)


func _at_day(day_index: int, hour: int = 9, minute: int = 0) -> void:
	TimeManager.year = 1
	TimeManager.season = int(day_index / 14) % 4
	TimeManager.day_index = day_index
	TimeManager.day = day_index % 14 + 1
	TimeManager.world_minutes_total = day_index * 1440 + hour * 60 + minute
	TimeManager.total_minutes = hour * 60 + minute


func _set_calm_snapshot(day_index: int) -> void:
	TownShopManager._day_snapshots[day_index] = {
		"day": day_index, "season": 0, "day_in_season": 1,
		"weather": 0, "weather_name": "晴", "fair": false,
		"festival_id": "", "festival_name": "", "events": [],
		"date_text": TownEventsManager.date_text(day_index),
	}


func _give_batch(item_id: String, n: int, quality: String = "common", created: int = -1, keeping: float = 1.0) -> String:
	var c := created
	if c < 0:
		c = int(TimeManager.world_minutes_total)
	InventoryManager.add_batch_to("bag", item_id, n, c, "test_promo", quality, false, keeping, {})
	for raw in InventoryManager.batches_in("bag", item_id):
		var s: Dictionary = raw
		if int(s.get("count", 0)) >= n and int(s.get("created", 0)) == c and String(s.get("quality", "")) == quality:
			return String(s.get("batch_id", ""))
	return ""


func _place(item_id: String, slot: int, n: int = 2, tier: String = "market", quality: String = "common", created: int = -1) -> bool:
	var bid := _give_batch(item_id, n, quality, created)
	return bool(TownShopManager.place_from_bag(item_id, quality, bid, tier, n, slot).get("ok", false))


func _owned(money: int = 100000) -> void:
	_fresh(money)
	TownShopManager.buy_shop()


func _test_config() -> void:
	print("--- 配置定义")
	_fresh()
	_check("配置版本 v5", int(TownShopManager.cfg.get("version", 0)) == 5)
	_check("促销顺序 none/happy_hour/sampling/signature_night",
		TownShopManager.promo_ids() == ["none", "happy_hour", "sampling", "signature_night"])
	_check("不挂促销 1.00/1.00",
		absf(float(TownShopManager.promo_def("none").get("traffic_mult", 0.0)) - 1.0) < 0.0001
		and absf(float(TownShopManager.promo_def("none").get("price_mult", 0.0)) - 1.0) < 0.0001)
	_check("傍晚折扣 客流×1.25 售价×0.90",
		absf(float(TownShopManager.promo_def("happy_hour").get("traffic_mult", 0.0)) - 1.25) < 0.0001
		and absf(float(TownShopManager.promo_def("happy_hour").get("price_mult", 0.0)) - 0.90) < 0.0001)
	_check("门口试吃 客流×1.40 售价×0.95",
		absf(float(TownShopManager.promo_def("sampling").get("traffic_mult", 0.0)) - 1.40) < 0.0001
		and absf(float(TownShopManager.promo_def("sampling").get("price_mult", 0.0)) - 0.95) < 0.0001)
	_check("招牌夜宴 客流×0.85 售价×1.20",
		absf(float(TownShopManager.promo_def("signature_night").get("traffic_mult", 0.0)) - 0.85) < 0.0001
		and absf(float(TownShopManager.promo_def("signature_night").get("price_mult", 0.0)) - 1.20) < 0.0001)
	_check("套餐顺序 farmer_lunch/warm_soup/tea_time",
		TownShopManager.combo_ids() == ["farmer_lunch", "warm_soup", "tea_time"])
	var fl := TownShopManager.combo_def("farmer_lunch")
	_check("农夫午餐 两道菜/加客2/加价1.10",
		TownShopManager.combo_items("farmer_lunch") == ["food_cheese_bread", "food_baked_potato"]
		and int(fl.get("traffic_bonus", 0)) == 2
		and absf(float(fl.get("price_mult", 0.0)) - 1.10) < 0.0001)
	var ws := TownShopManager.combo_def("warm_soup")
	_check("暖胃汤套餐 两道菜/加客2/加价1.12",
		TownShopManager.combo_items("warm_soup") == ["food_farm_vegetable_stew", "food_garlic_bread"]
		and int(ws.get("traffic_bonus", 0)) == 2
		and absf(float(ws.get("price_mult", 0.0)) - 1.12) < 0.0001)
	var tt := TownShopManager.combo_def("tea_time")
	_check("午后茶点 两道菜/加客3/加价1.08",
		TownShopManager.combo_items("tea_time") == ["food_blueberry_muffin", "food_pear_tart"]
		and int(tt.get("traffic_bonus", 0)) == 3
		and absf(float(tt.get("price_mult", 0.0)) - 1.08) < 0.0001)
	_check("三张套餐说明与菜名非空",
		TownShopManager.combo_name("farmer_lunch").length() > 0
		and TownShopManager.combo_item_names("warm_soup").size() == 2
		and TownShopManager.promo_name("sampling") == "门口试吃")
	_check("初始促销 none", TownShopManager.current_promo_id() == "none" and TownShopManager.promo_mode == "none")
	_check("初始未挂套餐", TownShopManager.current_combo_id() == "" and TownShopManager.combo_id == "")


func _test_set_guards() -> void:
	print("--- 切换限制与幂等")
	_fresh()
	_check("未买房不能改促销", String(TownShopManager.set_promo("happy_hour").get("reason", "")) == "not_owned")
	_check("未买房不能挂套餐", String(TownShopManager.set_combo("farmer_lunch").get("reason", "")) == "not_owned")
	_owned()
	var r_unknown := TownShopManager.set_promo("flash_sale")
	_check("未知促销拒绝", not bool(r_unknown.get("ok", true)) and String(r_unknown.get("reason", "")) == "unknown_promo")
	_check("未知促销不改当前值", TownShopManager.current_promo_id() == "none")
	var r_same := TownShopManager.set_promo("none")
	_check("相同促销幂等 changed=false", bool(r_same.get("ok", false)) and not bool(r_same.get("changed", true)))
	var r_ok := TownShopManager.set_promo("happy_hour")
	_check("切换傍晚折扣成功", bool(r_ok.get("ok", false)) and bool(r_ok.get("changed", false)) and TownShopManager.promo_mode == "happy_hour")
	var r_unknown_c := TownShopManager.set_combo("marathon_set")
	_check("未知套餐拒绝", not bool(r_unknown_c.get("ok", true)) and String(r_unknown_c.get("reason", "")) == "unknown_combo")
	var r_same_c := TownShopManager.set_combo("")
	_check("相同空套餐幂等 changed=false", bool(r_same_c.get("ok", false)) and not bool(r_same_c.get("changed", true)))
	var r_c := TownShopManager.set_combo("farmer_lunch")
	_check("挂上农夫午餐成功", bool(r_c.get("ok", false)) and TownShopManager.combo_id == "farmer_lunch")
	var r_off := TownShopManager.set_combo("")
	_check("空 id 撤下套餐", bool(r_off.get("ok", false)) and TownShopManager.combo_id == "")
	TownShopManager.set_combo("warm_soup")
	var r_none := TownShopManager.set_combo("none")
	_check("none 别名也撤下套餐", bool(r_none.get("ok", false)) and TownShopManager.combo_id == "")
	# 切换不扣钱
	var before := int(EconomyManager.money)
	TownShopManager.set_promo("sampling")
	TownShopManager.set_combo("tea_time")
	_check("切换促销/套餐免费", int(EconomyManager.money) == before)


func _test_traffic_preview() -> void:
	print("--- 促销与套餐客流")
	_owned()
	_set_calm_snapshot(0)
	var pv_none := TownShopManager.preview_traffic()
	var adj0 := float(pv_none.get("adjusted", 0.0))
	_check("空店默认 none 客流=round(调整基数)", int(pv_none.get("guests", -1)) == int(round(adj0)) and String(pv_none.get("promo_id", "")) == "none")
	TownShopManager.set_promo("happy_hour")
	var pv_hh := TownShopManager.preview_traffic()
	_check("空店傍晚折扣客流×1.25", int(pv_hh.get("guests", -1)) == int(round(adj0 * 1.25)) and absf(float(pv_hh.get("promo_traffic_mult", 0.0)) - 1.25) < 0.0001)
	TownShopManager.set_promo("sampling")
	var pv_s := TownShopManager.preview_traffic()
	_check("空店试吃客流×1.40", int(pv_s.get("guests", -1)) == int(round(adj0 * 1.40)))
	TownShopManager.set_promo("signature_night")
	var pv_sn := TownShopManager.preview_traffic()
	_check("空店招牌夜宴客流×0.85", int(pv_sn.get("guests", -1)) == int(round(adj0 * 0.85)))
	# 有货 + 套餐备齐 + 促销
	TownShopManager.set_promo("none")
	_check("放两块套餐菜", _place("food_cheese_bread", 0, 4) and _place("food_baked_potato", 1, 4))
	_set_calm_snapshot(0)
	var pv_base := TownShopManager.preview_traffic()
	_check("有货但未挂套餐 combo_active=false", not bool(pv_base.get("combo_active", true)) and int(pv_base.get("combo_bonus_guests", -1)) == 0)
	TownShopManager.set_combo("farmer_lunch")
	var pv_combo := TownShopManager.preview_traffic()
	var expected_g := int(round(float(pv_combo.get("adjusted", 0.0)) * float(pv_combo.get("tier_mult", 1.0)) * (1.0 + float(pv_combo.get("diversity_bonus", 0.0))) + 2.0))
	_check("套餐备齐 combo_active=true", bool(pv_combo.get("combo_active", false)) and String(pv_combo.get("combo_id", "")) == "farmer_lunch")
	_check("套餐加客 +2 且计入最终客流", int(pv_combo.get("combo_bonus_guests", 0)) == 2 and int(pv_combo.get("guests", -1)) == expected_g)
	_check("套餐备齐比未挂多 2 人", int(pv_combo.get("guests", 0)) == int(pv_base.get("guests", 0)) + 2)
	_check("套餐加价倍率 1.10", absf(float(pv_combo.get("combo_price_mult", 0.0)) - 1.10) < 0.0001)
	TownShopManager.set_promo("happy_hour")
	var pv_both := TownShopManager.preview_traffic()
	var expected_adj := maxf(3.0, float(pv_both.get("raw_adjusted", 0.0)) * float(pv_both.get("sign_mult", 1.0)) * 1.25)
	_check("促销×招牌/套餐叠加：adjusted 口径", absf(float(pv_both.get("adjusted", 0.0)) - expected_adj) < 0.001)
	_check("促销字段随预览返回", String(pv_both.get("promo_id", "")) == "happy_hour" and String(pv_both.get("promo_name", "")) == "傍晚折扣")


func _test_combo_ready_rules() -> void:
	print("--- 套餐备齐条件")
	_owned()
	_set_calm_snapshot(0)
	_check("空店任何套餐都未备齐", not TownShopManager.combo_ready("farmer_lunch", TownShopManager._stock_indices()) and not TownShopManager.is_combo_ready_now("warm_soup"))
	_check("只放第一道菜未备齐", _place("food_cheese_bread", 0, 2) and not TownShopManager.combo_ready("farmer_lunch", TownShopManager._stock_indices()))
	_check("缺菜列表=黄油烤土豆", TownShopManager.combo_missing_items("farmer_lunch") == ["food_baked_potato"])
	_check("放齐第二道菜后备齐", _place("food_baked_potato", 1, 2) and TownShopManager.combo_ready("farmer_lunch", TownShopManager._stock_indices()))
	_check("缺菜列表清空", TownShopManager.combo_missing_items("farmer_lunch").is_empty())
	_check("其他套餐仍未备齐", not TownShopManager.combo_ready("warm_soup", TownShopManager._stock_indices()))
	_check("未知套餐 combo_ready=false", not TownShopManager.combo_ready("nope", TownShopManager._stock_indices()))
	# 只放同菜两份仍然未备齐
	_owned()
	_check("同菜两份不等于备齐", _place("food_cheese_bread", 0, 5) and not TownShopManager.combo_ready("farmer_lunch", TownShopManager._stock_indices()))


func _test_effective_price_and_view() -> void:
	print("--- 促销/套餐售价与托盘预估")
	_owned()
	_set_calm_snapshot(0)
	_place("food_cheese_bread", 0, 3)
	_place("food_baked_potato", 1, 3)
	var base_b := TownShopManager.unit_price("food_cheese_bread", "common", "market")
	var base_j := TownShopManager.unit_price("food_baked_potato", "common", "market")
	_check("基础标价不变（未改 unit_price）", TownShopManager.effective_unit_price("food_cheese_bread", "common", "market") == base_b)
	TownShopManager.set_promo("happy_hour")
	_check("促销价=round(标价×0.90)", TownShopManager.effective_unit_price("food_cheese_bread", "common", "market") == int(round(float(base_b) * 0.90)))
	TownShopManager.set_combo("farmer_lunch")
	var exp_member := maxi(1, int(round(float(base_b) * 0.90 * 1.10)))
	var exp_other := maxi(1, int(round(float(base_b) * 0.90)))
	_check("套餐成员菜=round(标价×0.90×1.10)", TownShopManager.effective_unit_price("food_cheese_bread", "common", "market", true, true) == exp_member)
	_check("非套餐菜只吃促销价", TownShopManager.effective_unit_price("food_cheese_bread", "common", "market", true, false) == exp_other)
	var tv0 := TownShopManager.tray_view(0)
	_check("托盘视图：基础 unit_price 保持标价", int(tv0.get("unit_price", 0)) == base_b)
	_check("托盘视图：sale_price 为折后套餐价", int(tv0.get("sale_price", 0)) == exp_member and bool(tv0.get("combo_member", false)))
	var tv1 := TownShopManager.tray_view(1)
	_check("黄油烤土豆同样套餐成员且预估价不同基准", bool(tv1.get("combo_member", false)) and int(tv1.get("sale_price", 0)) == maxi(1, int(round(float(base_j) * 0.90 * 1.10))))
	TownShopManager.set_promo("none")
	var tv_none := TownShopManager.tray_view(0)
	_check("无促销时套餐预估价=round(标价×1.10)", int(tv_none.get("sale_price", 0)) == maxi(1, int(round(float(base_b) * 1.10))))


func _test_settlement_promo_combo() -> void:
	print("--- 日切结算：傍晚折扣 + 农夫午餐")
	_owned()
	_set_calm_snapshot(0)
	_place("food_cheese_bread", 0, 4)
	_place("food_baked_potato", 1, 4)
	TownShopManager.set_promo("happy_hour")
	TownShopManager.set_combo("farmer_lunch")
	var pv := TownShopManager.preview_traffic()
	var entry := TownShopManager.settle_day(0)
	_check("结算成功", bool(entry.get("ok", false)) and not bool(entry.get("empty", false)))
	_check("结算客流=预览客流", int(entry.get("guests", -1)) == int(pv.get("guests", -2)))
	_check("账本记录促销 id/名称/倍率",
		String(entry.get("promo_id", "")) == "happy_hour" and String(entry.get("promo_name", "")) == "傍晚折扣"
		and absf(float(entry.get("promo_traffic_mult", 0.0)) - 1.25) < 0.0001
		and absf(float(entry.get("promo_price_mult", 0.0)) - 0.90) < 0.0001)
	_check("账本记录套餐激活/加客2/加价1.10",
		bool(entry.get("combo_active", false)) and String(entry.get("combo_id", "")) == "farmer_lunch"
		and String(entry.get("combo_name", "")) == "农夫午餐" and int(entry.get("combo_bonus_guests", 0)) == 2
		and absf(float(entry.get("combo_price_mult", 0.0)) - 1.10) < 0.0001)
	var bonus_sum := 0
	var subtotal_sum := 0
	var sold_items: Dictionary = {}
	for raw in entry.get("lines", []):
		var l: Dictionary = raw
		if int(l.get("sold", 0)) > 0:
			sold_items[String(l.get("item_id", ""))] = int(l.get("sold", 0))
		subtotal_sum += int(l.get("subtotal", 0))
		bonus_sum += int(l.get("combo_bonus", 0))
		if bool(l.get("combo_member", false)):
			var base_line := TownShopManager.unit_price(String(l.get("item_id", "")), "common", "market")
			var exp_line := maxi(1, int(round(float(base_line) * 0.90 * 1.10)))
			_check("套餐成员行：base_unit_price=标价", int(l.get("base_unit_price", -1)) == base_line)
			_check("套餐成员行：unit_price=折后套餐价", int(l.get("unit_price", -1)) == exp_line)
			_check("套餐成员行：combo_bonus=max(0,(成交价-标价)×份数)", int(l.get("combo_bonus", -1)) == maxi(0, (exp_line - base_line) * int(l.get("sold", 0))))
	_check("款待收入=各行 subtotal 之和", int(entry.get("revenue", -1)) == subtotal_sum)
	_check("账本 combo_bonus_revenue=各行 combo_bonus 之和", int(entry.get("combo_bonus_revenue", -1)) == bonus_sum)
	_check("待领营业款=本次收入", TownShopManager.pending_cash == subtotal_sum)
	_check("两道套餐菜均有卖出", int(sold_items.get("food_cheese_bread", 0)) > 0 and int(sold_items.get("food_baked_potato", 0)) > 0)


func _test_settlement_combo_bonus() -> void:
	print("--- 日切结算：无促销纯套餐加价")
	_owned()
	_set_calm_snapshot(0)
	_place("food_cheese_bread", 0, 4)
	_place("food_baked_potato", 1, 4)
	TownShopManager.set_promo("none")
	TownShopManager.set_combo("farmer_lunch")
	var base_b := TownShopManager.unit_price("food_cheese_bread", "common", "market")
	var base_j := TownShopManager.unit_price("food_baked_potato", "common", "market")
	var entry := TownShopManager.settle_day(0)
	_check("无促销套餐结算成功", bool(entry.get("ok", false)) and bool(entry.get("combo_active", false)))
	_check("套餐加成收入 > 0", int(entry.get("combo_bonus_revenue", 0)) > 0)
	var bonus_ok := true
	for raw in entry.get("lines", []):
		var l: Dictionary = raw
		if int(l.get("sold", 0)) <= 0:
			continue
		var base_line := base_b if String(l.get("item_id", "")) == "food_cheese_bread" else base_j
		var exp_line := maxi(1, int(round(float(base_line) * 1.10)))
		if int(l.get("unit_price", -1)) != exp_line or int(l.get("combo_bonus", -1)) != (exp_line - base_line) * int(l.get("sold", 1)):
			bonus_ok = false
	_check("两套餐菜按 round(标价×1.10) 结算", bonus_ok)
	_check("combo_bonus_revenue 精确等于加成差之和", int(entry.get("combo_bonus_revenue", -1)) == int(entry.get("revenue", 0)) - (int(entry.get("sold", 0)) * 0 + _base_revenue(entry, base_b, base_j)))
	_check("账本溢价为正且 revenue>底价合计", int(entry.get("revenue", 0)) > _base_revenue(entry, base_b, base_j))


func _base_revenue(entry: Dictionary, base_b: int, base_j: int) -> int:
	var total := 0
	for raw in entry.get("lines", []):
		var l: Dictionary = raw
		var base_line := base_b if String(l.get("item_id", "")) == "food_cheese_bread" else base_j
		total += base_line * int(l.get("sold", 0))
	return total


func _test_settlement_not_ready_and_promo_only() -> void:
	print("--- 日切结算：套餐未备齐 / 仅促销")
	_owned()
	_set_calm_snapshot(0)
	_place("food_cheese_bread", 0, 4)
	TownShopManager.set_promo("none")
	TownShopManager.set_combo("farmer_lunch")
	var pv_nr := TownShopManager.preview_traffic()
	var entry_nr := TownShopManager.settle_day(0)
	_check("缺套餐菜时 combo_active=false", not bool(entry_nr.get("combo_active", true)))
	_check("未备齐不记录 combo_id/name", String(entry_nr.get("combo_id", "x")) == "" and String(entry_nr.get("combo_name", "x")) == "")
	_check("未备齐不加客流（combo_bonus_guests=0）", int(entry_nr.get("combo_bonus_guests", -1)) == 0 and int(entry_nr.get("guests", -1)) == int(round(float(pv_nr.get("adjusted", 0.0)) * float(pv_nr.get("tier_mult", 1.0)) * (1.0 + float(pv_nr.get("diversity_bonus", 0.0))))))
	_check("未备齐无套餐加成收入", int(entry_nr.get("combo_bonus_revenue", -1)) == 0)
	var line_nr: Dictionary = entry_nr.get("lines", [])[0]
	_check("未备齐行 combo_member=false/unit_price=标价", not bool(line_nr.get("combo_member", true)) and int(line_nr.get("unit_price", -1)) == TownShopManager.unit_price("food_cheese_bread", "common", "market"))
	# 仅促销：招牌夜宴
	_owned()
	_set_calm_snapshot(0)
	_place("food_cheese_bread", 0, 4)
	TownShopManager.set_promo("signature_night")
	var pv_so := TownShopManager.preview_traffic()
	var entry_so := TownShopManager.settle_day(0)
	var base_b := TownShopManager.unit_price("food_cheese_bread", "common", "market")
	var exp_so := maxi(1, int(round(float(base_b) * 1.20)))
	_check("仅促销：账本 promo=signature_night", String(entry_so.get("promo_id", "")) == "signature_night" and String(entry_so.get("promo_name", "")) == "招牌夜宴")
	var so_line: Dictionary = entry_so.get("lines", [])[0]
	_check("仅促销：成交价=round(标价×1.20)", int(so_line.get("unit_price", -1)) == exp_so)
	_check("仅促销：无套餐标记与加成", not bool(entry_so.get("combo_active", true)) and int(entry_so.get("combo_bonus_revenue", -1)) == 0)
	_check("仅促销客流=预览客流", int(entry_so.get("guests", -1)) == int(pv_so.get("guests", -2)))
	_check("仅促销：售价倍率记录 1.20", absf(float(entry_so.get("promo_price_mult", 0.0)) - 1.20) < 0.0001)


func _test_loss_entry() -> void:
	print("--- 仅损耗账本记录")
	_owned()
	_at_day(0, 9, 0)
	_set_calm_snapshot(0)
	_place("food_cheese_bread", 0, 2, "market", "common", 0)
	TownShopManager.set_promo("happy_hour")
	TownShopManager.set_combo("farmer_lunch")
	# 跳到 5 天后，让奶酪面包彻底过期
	_at_day(5, 9, 0)
	_set_calm_snapshot(5)
	var entry := TownShopManager.settle_day(5)
	_check("全过期返回 ok/empty", bool(entry.get("ok", false)) and int(entry.get("lost", 0)) == 2 and int(entry.get("sold", -1)) == 0)
	_check("损耗账本记录促销信息", String(entry.get("promo_id", "")) == "happy_hour" and String(entry.get("promo_name", "")) == "傍晚折扣")
	_check("损耗账本套餐不激活", not bool(entry.get("combo_active", true)) and String(entry.get("combo_id", "x")) == "" and int(entry.get("combo_bonus_revenue", -1)) == 0)
	_check("损耗账本已入账本", TownShopManager.ledger.size() == 1)


func _test_save_roundtrip_and_cleaning() -> void:
	print("--- 存档往返 / 旧档 / 脏数据 / 重置")
	_owned()
	_set_calm_snapshot(0)
	_place("food_cheese_bread", 0, 4)
	_place("food_baked_potato", 1, 4)
	TownShopManager.set_promo("sampling")
	TownShopManager.set_combo("tea_time")
	TownShopManager.settle_day(0)
	var saved := TownShopManager.serialize()
	_check("serialize 含 promo_mode/combo_id", String(saved.get("promo_mode", "")) == "sampling" and String(saved.get("combo_id", "")) == "tea_time")
	# 清洗后读回
	var raw := saved.duplicate(true)
	TownShopManager.deserialize(raw)
	_check("deserialize 恢复促销与套餐", TownShopManager.promo_mode == "sampling" and TownShopManager.combo_id == "tea_time")
	var e0: Dictionary = TownShopManager.ledger[TownShopManager.ledger.size() - 1] if not TownShopManager.ledger.is_empty() else {}
	_check("账本促销/套餐字段往返", String(e0.get("promo_id", "")) == "sampling" and absf(float(e0.get("promo_price_mult", 0.0)) - 0.95) < 0.0001
		and String(e0.get("combo_selected_id", "")) == "tea_time")
	var l0: Dictionary = e0.get("lines", [])[0] if not (e0.get("lines", []) as Array).is_empty() else {}
	_check("账本行 base_unit_price/combo_bonus 字段往返", l0.has("base_unit_price") and int(l0.get("base_unit_price", -1)) >= 0 and l0.has("combo_bonus"))
	# 旧档：缺 promo/combo 字段
	var old_save := saved.duplicate(true)
	old_save.erase("promo_mode")
	old_save.erase("combo_id")
	TownShopManager.deserialize(old_save)
	_check("旧档缺字段默认 none/未挂", TownShopManager.promo_mode == "none" and TownShopManager.combo_id == "")
	# 脏值：未知促销/未知套餐/类型错误
	var dirty := saved.duplicate(true)
	dirty["promo_mode"] = "hack"
	dirty["combo_id"] = "hack_combo"
	TownShopManager.deserialize(dirty)
	_check("未知促销/套餐清洗回默认", TownShopManager.promo_mode == "none" and TownShopManager.combo_id == "")
	dirty["promo_mode"] = 123
	dirty["combo_id"] = ["x"]
	TownShopManager.deserialize(dirty)
	_check("非字符串类型清洗回默认", TownShopManager.promo_mode == "none" and TownShopManager.combo_id == "")
	# 账本脏字段清洗
	var dirty_ledger := saved.duplicate(true)
	var dl: Array = dirty_ledger.get("ledger", [])
	if not dl.is_empty():
		var de: Dictionary = dl[dl.size() - 1]
		de["promo_id"] = "hack"
		de["combo_bonus_guests"] = -5
		de["combo_bonus_revenue"] = -9
		var dl_lines: Array = de.get("lines", [])
		if not dl_lines.is_empty():
			dl_lines[0]["combo_bonus"] = -3
			dl_lines[0]["base_unit_price"] = -7
	TownShopManager.deserialize(dirty_ledger)
	var de2: Dictionary = TownShopManager.ledger[TownShopManager.ledger.size() - 1] if not TownShopManager.ledger.is_empty() else {}
	_check("账本负数清洗归零", int(de2.get("combo_bonus_guests", -1)) == 0 and int(de2.get("combo_bonus_revenue", -1)) == 0)
	var dl2: Dictionary = (de2.get("lines", []) as Array)[0] if not (de2.get("lines", []) as Array).is_empty() else {}
	_check("账本行负数清洗归零", int(dl2.get("combo_bonus", -1)) == 0 and int(dl2.get("base_unit_price", -1)) == 0)
	# 重置
	TownShopManager.reset_new_game()
	_check("reset 清空促销与套餐", TownShopManager.promo_mode == "none" and TownShopManager.combo_id == "" and TownShopManager.current_promo_id() == "none")
	# 存档版本 31（货币统一为金）
	_check("存档版本常量不低于 33", int(SaveManager.SAVE_VERSION) >= 33)
