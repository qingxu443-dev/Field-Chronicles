extends Node
## v1.37.0 炉边小馆「看店学徒」自动化验收：
## 配置与雇佣限制 → 清晨自动代收（扣日薪 / 待领不足累计 / 同日幂等）→ 自动补货（空格、补齐同菜、跨格、优先级、过期跳过、8 格）→
## 与日切结算联动 → 存档往返/旧档/脏数据清洗 → 新游戏重置。
## 运行：godot --headless --path <project> res://tests/test_town_shop_staff.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 看店学徒测试（v1.37.0）========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	TownShopManager.ensure_loaded()
	_test_config()
	_test_hire_guards()
	_test_auto_collect()
	_test_day_guard()
	_test_auto_restock_basic()
	_test_auto_restock_priority_and_expired()
	_test_auto_restock_full_and_big_window()
	_test_quality_and_tier()
	_test_day_started_pipeline()
	_test_save_roundtrip()
	_test_old_save_and_cleaning()
	_test_reset()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 看店学徒通过 %d / 失败 %d ========" % [passed, failed])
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
	InventoryManager.add_batch_to("bag", item_id, n, c, "test_staff", quality, false, 1.0, {})
	for raw in InventoryManager.batches_in("bag", item_id):
		var s: Dictionary = raw
		if int(s.get("count", 0)) == n and int(s.get("created", 0)) == c and String(s.get("quality", "")) == quality:
			return String(s.get("batch_id", ""))
	return ""


func _place(item_id: String, slot: int, n: int = 2, tier: String = "market", quality: String = "common", created: int = -1) -> bool:
	var bid := _give_batch(item_id, n, quality, created)
	return bool(TownShopManager.place_from_bag(item_id, quality, bid, tier, n, slot).get("ok", false))


func _bag_count(item_id: String) -> int:
	var total := 0
	for raw in InventoryManager.batches_in("bag", item_id):
		total += int((raw as Dictionary).get("count", 0))
	total += InventoryManager.untracked_in("bag", item_id)
	return total


func _owned_hired(money: int = 100000, big_window: bool = false) -> void:
	_fresh(money)
	TownShopManager.buy_shop()
	if big_window:
		TownShopManager.buy_upgrade("big_window")
	TownShopManager.hire_staff()


func _test_config() -> void:
	print("--- 配置定义")
	_fresh()
	_check("配置版本 v4", int(TownShopManager.cfg.get("version", 0)) == 4)
	var sd := TownShopManager.staff_def()
	_check("staff 配置存在", not sd.is_empty())
	_check("staff id=apprentice", String(sd.get("id", "")) == "apprentice")
	_check("学徒名含小满", TownShopManager.staff_name().find("小满") >= 0)
	_check("雇佣费 9800", TownShopManager.staff_hire_cost() == 9800)
	_check("日薪 160", TownShopManager.staff_daily_wage() == 160)
	_check("默认上架档 market", TownShopManager.staff_default_tier() == "market")
	_check("说明文案非空", TownShopManager.staff_desc().length() > 10)
	_check("初始未雇佣", not TownShopManager.staff_hired)


func _test_hire_guards() -> void:
	print("--- 雇佣限制")
	_fresh(50000)
	var r0 := TownShopManager.hire_staff()
	_check("未买房不能雇佣", not bool(r0.get("ok", true)) and String(r0.get("reason", "")) == "not_owned")
	_check("未买房拒绝不扣钱", int(EconomyManager.money) == 50000 and not TownShopManager.staff_hired)
	TownShopManager.buy_shop()
	EconomyManager.money = 9799
	var r1 := TownShopManager.hire_staff()
	_check("差 1 金不能雇佣", not bool(r1.get("ok", true)) and String(r1.get("reason", "")) == "not_enough_money")
	_check("差 1 金不扣钱不置位", int(EconomyManager.money) == 9799 and not TownShopManager.staff_hired)
	EconomyManager.money = 9800
	var r2 := TownShopManager.hire_staff()
	_check("正好 9800 可雇佣", bool(r2.get("ok", false)) and TownShopManager.staff_hired)
	_check("雇佣扣款 9800", int(EconomyManager.money) == 0)
	var r3 := TownShopManager.hire_staff()
	_check("重复雇佣拒绝 already_hired", not bool(r3.get("ok", true)) and String(r3.get("reason", "")) == "already_hired")
	EconomyManager.money = 5000
	var r4 := TownShopManager.hire_staff()
	_check("重复雇佣不扣钱", int(EconomyManager.money) == 5000 and TownShopManager.staff_hired)


func _test_auto_collect() -> void:
	print("--- 自动代收与日薪")
	_fresh(100000)
	TownShopManager.buy_shop()
	TownShopManager.pending_cash = 500
	var rn := TownShopManager.run_staff_routine(1)
	_check("未雇佣 routine 拒绝", not bool(rn.get("ok", true)) and String(rn.get("reason", "")) == "not_hired")
	_check("未雇佣不动待领", TownShopManager.pending_cash == 500)
	TownShopManager.hire_staff()
	var money0 := int(EconomyManager.money)
	TownShopManager.pending_cash = 500
	var r1 := TownShopManager.run_staff_routine(1)
	_check("代收成功 ok", bool(r1.get("ok", false)))
	_check("待领 500 扣日薪 160 后清零", TownShopManager.pending_cash == 0 and int(r1.get("wage_paid", 0)) == 160)
	_check("净额 340 进钱袋", int(r1.get("collected_net", 0)) == 340 and int(EconomyManager.money) == money0 + 340)
	_check("累计代收/日薪记录", TownShopManager.staff_total_collected == 340 and TownShopManager.staff_total_wages == 160)
	# 正好等于日薪
	TownShopManager.pending_cash = 160
	var m1 := int(EconomyManager.money)
	var r2 := TownShopManager.run_staff_routine(2)
	_check("待领正好 160：全扣日薪，待领清零", TownShopManager.pending_cash == 0 and int(r2.get("wage_paid", 0)) == 160 and int(r2.get("collected_net", 0)) == 0)
	_check("待领正好 160：钱袋不变", int(EconomyManager.money) == m1 and TownShopManager.staff_total_wages == 320)
	# 待领不足日薪：先累计
	TownShopManager.pending_cash = 100
	var m2 := int(EconomyManager.money)
	var r3 := TownShopManager.run_staff_routine(3)
	_check("待领 100 不足日薪：暂不代收", TownShopManager.pending_cash == 100 and String(r3.get("collect_skipped", "")) == "pending_below_wage")
	_check("待领不足不扣日薪不进钱", int(EconomyManager.money) == m2 and TownShopManager.staff_total_wages == 320 and int(r3.get("wage_paid", 0)) == 0)
	TownShopManager.pending_cash += 150
	var r4 := TownShopManager.run_staff_routine(4)
	_check("累计到 250 后次年代收", TownShopManager.pending_cash == 0 and int(r4.get("wage_paid", 0)) == 160 and int(r4.get("collected_net", 0)) == 90)
	_check("累计代收 430 / 日薪 480", TownShopManager.staff_total_collected == 430 and TownShopManager.staff_total_wages == 480 and int(EconomyManager.money) == m2 + 90)
	# 无待领
	var m3 := int(EconomyManager.money)
	var r5 := TownShopManager.run_staff_routine(5)
	_check("待领为 0 不扣日薪", String(r5.get("collect_skipped", "")) == "no_pending" and TownShopManager.staff_total_wages == 480 and int(EconomyManager.money) == m3)
	# 直接调用不带 day 参数可再次执行
	TownShopManager.pending_cash = 200
	var r6 := TownShopManager.run_staff_routine()
	_check("不带日期可执行并扣日薪", bool(r6.get("ok", false)) and TownShopManager.pending_cash == 0 and TownShopManager.staff_total_collected == 470 and TownShopManager.staff_total_wages == 640)


func _test_day_guard() -> void:
	print("--- 同日幂等")
	_owned_hired()
	TownShopManager.pending_cash = 500
	var r1 := TownShopManager.run_staff_routine(5)
	_check("第 5 天首次执行成功", bool(r1.get("ok", false)) and TownShopManager.last_staff_day == 5 and TownShopManager.pending_cash == 0)
	TownShopManager.pending_cash = 600
	_give_batch("food_cheese_bread", 3)
	var r2 := TownShopManager.run_staff_routine(5)
	_check("同一天第二次跳过", not bool(r2.get("ok", true)) and String(r2.get("reason", "")) == "already_ran")
	_check("同日跳过不代收不补货", TownShopManager.pending_cash == 600 and TownShopManager.staff_total_restocked == 0 and TownShopManager.total_inventory() == 0)
	var r3 := TownShopManager.run_staff_routine(6)
	_check("次日恢复执行", bool(r3.get("ok", false)) and TownShopManager.pending_cash == 0 and TownShopManager.staff_total_wages == 320 and TownShopManager.staff_total_restocked == 3)


func _test_auto_restock_basic() -> void:
	print("--- 自动补货基础")
	_owned_hired()
	_give_batch("food_tomato_soup", 3, "common")
	var r := TownShopManager.run_staff_routine(1)
	_check("空格自动上架 3 份", TownShopManager.total_inventory() == 3 and int(r.get("restocked", 0)) == 3)
	_check("落在第 1 格", TownShopManager.tray_qty(TownShopManager.trays[0]) == 3 and String((TownShopManager.trays[0] as Dictionary).get("item_id", "")) == "food_tomato_soup")
	_check("新格按市价档上架", String((TownShopManager.trays[0] as Dictionary).get("tier", "")) == "market")
	_check("累计自动补货 3 份", TownShopManager.staff_total_restocked == 3)
	# 同菜同品质优先补齐已有格，不占空格
	_owned_hired()
	_place("food_cheese_bread", 0, 6, "premium", "fine")
	_give_batch("food_cheese_bread", 4, "fine")
	var r2 := TownShopManager.run_staff_routine(1)
	_check("同菜同品质优先补已有格", TownShopManager.tray_qty(TownShopManager.trays[0]) == 10 and int(r2.get("restocked", 0)) == 4)
	_check("补齐不占新格", TownShopManager.tray_qty(TownShopManager.trays[1]) == 0 and TownShopManager.total_inventory() == 10)
	_check("补齐不改已有档位", String((TownShopManager.trays[0] as Dictionary).get("tier", "")) == "premium")
	# 不同品质不混格
	_give_batch("food_cheese_bread", 3, "common")
	var r3 := TownShopManager.run_staff_routine(2)
	_check("不同品质落到空格", TownShopManager.tray_qty(TownShopManager.trays[1]) == 3 and String((TownShopManager.trays[1] as Dictionary).get("quality", "")) == "common")
	_check("原格品质不变", TownShopManager.tray_qty(TownShopManager.trays[0]) == 10 and String((TownShopManager.trays[0] as Dictionary).get("quality", "")) == "fine")
	_check("品质分离补货合计 3", int(r3.get("restocked", 0)) == 3)


func _test_auto_restock_priority_and_expired() -> void:
	print("--- 补货优先级与过期跳过")
	# 只剩 1 个空格：快过期批次优先
	_owned_hired()
	var now := int(TimeManager.world_minutes_total)
	var fillers := ["food_apple_pie", "food_tomato_soup", "food_lettuce_salad", "food_roasted_corn", "food_grilled_fish"]
	for i in fillers.size():
		_place(String(fillers[i]), i, 2)
	_give_batch("food_apple_juice", 3, "common", now - 600)
	_give_batch("food_cheese_bread", 3, "common", now)
	var r := TownShopManager.run_staff_routine(1)
	_check("只剩一空格时只补 3 份", int(r.get("restocked", 0)) == 3 and TownShopManager.total_inventory() == 13)
	_check("快过期批次优先进入空格", TownShopManager.tray_qty(TownShopManager.trays[5]) == 3 and String((TownShopManager.trays[5] as Dictionary).get("item_id", "")) == "food_apple_juice")
	_check("较新鲜批次留在背包", _bag_count("food_cheese_bread") == 3 and _bag_count("food_apple_juice") == 0)
	# 过期菜跳过（把时间放到第 100 天，保证旧批次 created 仍为正数且确实过期）
	_owned_hired()
	_at_day(100, 9, 0)
	_give_batch("food_cheese_bread", 3, "common", int(TimeManager.world_minutes_total) - 100000)
	var r2 := TownShopManager.run_staff_routine(1)
	_check("过期菜不自动上架", int(r2.get("restocked", 0)) == 0 and TownShopManager.total_inventory() == 0 and TownShopManager.staff_total_restocked == 0)
	_check("过期菜仍在背包未消失", _bag_count("food_cheese_bread") == 3)


func _test_auto_restock_full_and_big_window() -> void:
	print("--- 跨格、满店与 8 格")
	# 单菜 20 份跨两格：12 + 8
	_owned_hired()
	_give_batch("food_cheese_bread", 20, "common")
	var r := TownShopManager.run_staff_routine(1)
	_check("20 份同菜跨两格上架", TownShopManager.tray_qty(TownShopManager.trays[0]) == 12 and TownShopManager.tray_qty(TownShopManager.trays[1]) == 8)
	_check("跨格合计 20 且累计 20", int(r.get("restocked", 0)) == 20 and TownShopManager.total_inventory() == 20 and TownShopManager.staff_total_restocked == 20)
	_check("余下 4 格仍空", TownShopManager.tray_qty(TownShopManager.trays[2]) == 0 and TownShopManager.tray_qty(TownShopManager.trays[5]) == 0)
	_check("背包已清空", _bag_count("food_cheese_bread") == 0)
	# 满店不再补货，背包保留
	_owned_hired()
	var fillers := ["food_tomato_soup", "food_apple_pie", "food_apple_juice", "food_lettuce_salad", "food_roasted_corn", "food_grilled_fish"]
	for i in fillers.size():
		_place(String(fillers[i]), i, 2)
	_give_batch("food_cheese_bread", 5, "common")
	var r2 := TownShopManager.run_staff_routine(1)
	_check("满店补货 0 份", int(r2.get("restocked", 0)) == 0 and TownShopManager.total_inventory() == 12)
	_check("满店背包原样保留", _bag_count("food_cheese_bread") == 5)
	# 大橱窗 8 格可全部补满
	_owned_hired(100000, true)
	var eight := ["food_cheese_bread", "food_tomato_soup", "food_apple_pie", "food_apple_juice", "food_lettuce_salad", "food_roasted_corn", "food_grilled_fish", "food_pumpkin_mash"]
	for fid in eight:
		_give_batch(String(fid), 2, "common")
	var r3 := TownShopManager.run_staff_routine(1)
	_check("大橱窗 8 格全部补满", TownShopManager.slots_count() == 8 and int(r3.get("restocked", 0)) == 16 and TownShopManager.total_inventory() == 16)
	var nonempty := 0
	for i in 8:
		if TownShopManager.tray_qty(TownShopManager.trays[i]) == 2:
			nonempty += 1
	_check("8 格各 2 份", nonempty == 8 and TownShopManager.staff_total_restocked == 16)


func _test_quality_and_tier() -> void:
	print("--- 品质/档位保持")
	_owned_hired()
	_place("food_cheese_bread", 0, 6, "premium", "fine")
	_place("food_tomato_soup", 1, 6, "budget", "good")
	_give_batch("food_cheese_bread", 4, "fine")
	_give_batch("food_tomato_soup", 4, "good")
	TownShopManager.run_staff_routine(1)
	_check("已有 premium 格补齐后仍 premium", TownShopManager.tray_qty(TownShopManager.trays[0]) == 10 and String((TownShopManager.trays[0] as Dictionary).get("tier", "")) == "premium")
	_check("已有 budget 格补齐后仍 budget", TownShopManager.tray_qty(TownShopManager.trays[1]) == 10 and String((TownShopManager.trays[1] as Dictionary).get("tier", "")) == "budget")
	_check("品质保持 fine/good", String((TownShopManager.trays[0] as Dictionary).get("quality", "")) == "fine" and String((TownShopManager.trays[1] as Dictionary).get("quality", "")) == "good")


func _test_day_started_pipeline() -> void:
	print("--- 日切联动")
	# 未雇工：照常结算，不代收不补货
	_fresh(100000)
	TownShopManager.buy_shop()
	_place("food_cheese_bread", 0, 10, "market", "fine")
	_give_batch("food_tomato_soup", 4, "common")
	TownShopManager._on_day_started(1)
	_check("未雇工日切仍结算", TownShopManager.pending_cash > 0 and TownShopManager.ledger.size() == 1 and TownShopManager.total_sold > 0)
	_check("未雇工不代收不补货", TownShopManager.staff_total_wages == 0 and TownShopManager.staff_total_restocked == 0 and TownShopManager.total_inventory() == 10 - TownShopManager.total_sold)
	# 已雇工：结算 → 代收净额 → 补货
	_owned_hired()
	_place("food_cheese_bread", 0, 10, "market", "fine")
	_give_batch("food_tomato_soup", 4, "common")
	var money_before := int(EconomyManager.money)
	TownShopManager._on_day_started(1)
	var sold := TownShopManager.total_sold
	var revenue := TownShopManager.total_revenue
	_check("日切已结算且售出>0", TownShopManager.ledger.size() == 1 and sold > 0 and revenue > 160)
	_check("学徒自动代收待领清零", TownShopManager.pending_cash == 0 and TownShopManager.staff_total_wages == 160)
	_check("净额=营业额-日薪进钱袋", TownShopManager.staff_total_collected == revenue - 160 and int(EconomyManager.money) == money_before + revenue - 160)
	_check("结算后自动补 4 份汤", TownShopManager.staff_total_restocked == 4 and TownShopManager.tray_qty(TownShopManager.trays[1]) == 4 and String((TownShopManager.trays[1] as Dictionary).get("item_id", "")) == "food_tomato_soup")
	_check("记录 last_staff_day=1", TownShopManager.last_staff_day == 1)
	# 同一营业日重复 day_started 不重复扣薪/补货
	TownShopManager._on_day_started(1)
	_give_batch("food_apple_pie", 2, "common")
	var restock_before := TownShopManager.staff_total_restocked
	TownShopManager._on_day_started(1)
	_check("同日重复 day_started 不重复补货", TownShopManager.staff_total_restocked == restock_before and _bag_count("food_apple_pie") == 2)
	# 低营业额（待领不足）仍补货但待领累计
	_owned_hired()
	TownShopManager.pending_cash = 50
	_give_batch("food_apple_pie", 2, "common")
	var m2 := int(EconomyManager.money)
	var rr := TownShopManager.run_staff_routine(1)
	_check("待领不足时仍可自动补货", int(rr.get("restocked", 0)) == 2 and TownShopManager.total_inventory() == 2)
	_check("待领不足时不扣日薪", TownShopManager.pending_cash == 50 and int(EconomyManager.money) == m2 and TownShopManager.staff_total_wages == 0)


func _test_save_roundtrip() -> void:
	print("--- 存档往返")
	_owned_hired(100000, true)
	TownShopManager.pending_cash = 500
	_give_batch("food_tomato_soup", 3, "common")
	TownShopManager.run_staff_routine(3)
	var ser := TownShopManager.serialize()
	_check("序列化含 staff_hired=true", ser.get("staff_hired", null) == true)
	_check("序列化含累计代收/日薪/补货", int(ser.get("staff_total_collected", -1)) == 340 and int(ser.get("staff_total_wages", -1)) == 160 and int(ser.get("staff_total_restocked", -1)) == 3)
	_check("序列化含 last_staff_day=3", int(ser.get("last_staff_day", -1)) == 3)
	TownShopManager.reset_new_game()
	_check("重置后内存未雇佣", not TownShopManager.staff_hired and TownShopManager.staff_total_restocked == 0)
	TownShopManager.deserialize(ser)
	_check("读档恢复已雇佣", TownShopManager.staff_hired)
	_check("读档恢复三项累计", TownShopManager.staff_total_collected == 340 and TownShopManager.staff_total_wages == 160 and TownShopManager.staff_total_restocked == 3)
	_check("读档恢复 last_staff_day", TownShopManager.last_staff_day == 3)
	_check("读档恢复 8 格与自动补货库存", TownShopManager.slots_count() == 8 and TownShopManager.tray_qty(TownShopManager.trays[0]) == 3)
	var r_skip := TownShopManager.run_staff_routine(3)
	_check("读档后同日仍跳过", String(r_skip.get("reason", "")) == "already_ran")
	var ser2 := TownShopManager.serialize()
	_check("二次序列化 staff 字段一致", bool(ser2.get("staff_hired", false)) and int(ser2.get("staff_total_collected", 0)) == 340 and int(ser2.get("last_staff_day", 0)) == 3)


func _test_old_save_and_cleaning() -> void:
	print("--- 旧档兼容与脏数据清洗")
	_fresh()
	var old_save := {
		"version": 1, "owned": true, "pending_cash": 120,
		"trays": [{"item_id": "food_cheese_bread", "quality": "common", "tier": "market", "batches": [{"created": 0, "keeping": 1.0, "qty": 2}]}],
		"ledger": [], "last_settled_day": 0, "total_sold": 2, "total_revenue": 10,
	}
	TownShopManager.deserialize(old_save)
	_check("旧档默认未雇佣", not TownShopManager.staff_hired)
	_check("旧档 staff 累计为 0 且 last_staff_day=-1", TownShopManager.staff_total_collected == 0 and TownShopManager.staff_total_wages == 0 and TownShopManager.staff_total_restocked == 0 and TownShopManager.last_staff_day == -1)
	_check("旧档可照常手动领取", bool(TownShopManager.collect_cash().get("ok", false)) and TownShopManager.pending_cash == 0)
	var dirty := {
		"owned": true, "staff_hired": "yes", "staff_total_collected": -5, "staff_total_wages": -2, "staff_total_restocked": -9,
		"last_staff_day": 4, "trays": [], "ledger": [],
	}
	TownShopManager.deserialize(dirty)
	_check("非 bool staff_hired 清洗为 false", not TownShopManager.staff_hired)
	_check("负累计清洗为 0", TownShopManager.staff_total_collected == 0 and TownShopManager.staff_total_wages == 0 and TownShopManager.staff_total_restocked == 0)
	_check("int last_staff_day 保留", TownShopManager.last_staff_day == 4)
	var dirty2 := {"owned": true, "staff_hired": true, "staff_total_collected": "bad", "last_staff_day": "bad", "trays": []}
	TownShopManager.deserialize(dirty2)
	_check("合法 staff_hired=true 保留", TownShopManager.staff_hired)
	_check("脏累计/日期回落安全默认", TownShopManager.staff_total_collected == 0 and TownShopManager.last_staff_day == 0)


func _test_reset() -> void:
	print("--- 新游戏重置")
	_owned_hired()
	TownShopManager.pending_cash = 500
	_give_batch("food_tomato_soup", 2, "common")
	TownShopManager.run_staff_routine(1)
	TownShopManager.reset_new_game()
	_check("重置清空雇佣状态", not TownShopManager.staff_hired)
	_check("重置清空学徒累计", TownShopManager.staff_total_collected == 0 and TownShopManager.staff_total_wages == 0 and TownShopManager.staff_total_restocked == 0)
	_check("重置清空 last_staff_day", TownShopManager.last_staff_day == -1)
	_check("重置后未雇佣 routine 拒绝", String(TownShopManager.run_staff_routine(1).get("reason", "")) == "not_hired")
	var ser := TownShopManager.serialize()
	_check("重置后序列化 staff_hired=false", ser.get("staff_hired", null) == false)
