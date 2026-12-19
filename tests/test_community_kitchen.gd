extends Node
## v1.32.0 社区厨房 + 社区餐桌周常：
## 数据表 / 社区餐食物品注册 / 会堂公共灶台交互 / 每日 2 锅份额与原子回滚 /
## 周常订单（7 天一轮、5 天期限、交付金币+好感、过期与刷新）/ 存档往返 / UI 展示
## 运行：godot --headless --path <project> res://tests/test_community_kitchen.tscn

const EXPECT_RECIPES := {
	"community_stew": {"item": "food_community_stew", "name": "社区大锅炖菜", "count": 2,
		"inputs": {"crop_tomato": 2, "crop_carrot": 2, "crop_potato": 2}},
	"community_bread": {"item": "food_community_bread", "name": "社区蜂蜜面包", "count": 2,
		"inputs": {"crop_wheat": 3, "egg": 1}},
	"community_pea_soup": {"item": "food_community_pea_soup", "name": "社区豌豆浓汤", "count": 2,
		"inputs": {"crop_pea": 3, "crop_onion": 1}},
}
const EXPECT_ORDERS := {
	"community_stew_table": {"npc": "eleanor_whitaker", "item": "food_community_stew", "count": 4,
		"money": 180, "rel": 6},
	"community_bread_table": {"npc": "thomas_bennett", "item": "food_community_bread", "count": 4,
		"money": 210, "rel": 5},
}

var passed := 0
var failed := 0
var lines: Array = []
var spy_modes: Array = []


func _ready() -> void:
	print("======== 沃野纪事 社区厨房与社区餐桌周常测试（v1.32.0）========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	_fresh()
	_test_data_and_items()
	_test_interaction_target()
	_test_cooking()
	_test_batch_reset_and_rollback()
	_test_weekly_orders()
	_test_pool_and_combos()
	_test_expiry_and_refresh()
	_test_save_roundtrip()
	await _test_ui_texts()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 社区厨房通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	SaveManager.start_new_game()
	NpcManager.reset_new_game()
	NpcManager.ensure_loaded()
	CommunityKitchenManager.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	EconomyManager.reset()
	EconomyManager.money = 500
	_at_day(0)


func _at_day(day: int) -> void:
	TimeManager.year = 1
	TimeManager.season = 1
	TimeManager.day_index = day
	TimeManager.day = day + 1
	TimeManager.world_minutes_total = day * 1440 + 9 * 60
	TimeManager.total_minutes = 9 * 60


func _give_inputs(recipe_id: String) -> void:
	var d := CommunityKitchenManager.get_recipe(recipe_id)
	for raw in d.get("inputs", []):
		var it: Dictionary = raw
		InventoryManager.add_item(String(it.get("item", "")), int(it.get("count", 0)))


func _test_data_and_items() -> void:
	print("[CK1] 数据表与社区餐食物品注册")
	CommunityKitchenManager.ensure_loaded()
	_check("每日公共灶台份数为 2 锅", CommunityKitchenManager.daily_batches == 2,
		str(CommunityKitchenManager.daily_batches))
	_check("公共食谱共 11 道（3 常驻 + 8 时令）", CommunityKitchenManager.recipe_ids().size() == 11,
		str(CommunityKitchenManager.recipe_ids()))
	_check("周常模板共 10 条（2 固定 + 8 时令池）", CommunityKitchenManager.order_ids().size() == 10,
		str(CommunityKitchenManager.order_ids()))
	_check("组合餐桌共 2 桌", CommunityKitchenManager.combo_ids().size() == 2,
		str(CommunityKitchenManager.combo_ids()))
	for rid2 in ["community_spring_soup", "community_summer_salad", "community_pumpkin_pie", "community_honey_milk"]:
		var r2 := CommunityKitchenManager.get_recipe(rid2)
		_check("时令食谱 %s 存在且带季节" % rid2, not r2.is_empty() and not (r2.get("seasons", []) as Array).is_empty(), str(r2))
		_check("%s 产出已注册" % rid2,
			not InventoryManager.get_def(String(r2.get("item", ""))).is_empty(), String(r2.get("item", "")))
	_check("常驻炖菜四季都能做", CommunityKitchenManager.in_season(CommunityKitchenManager.get_recipe("community_stew")))
	for rid in EXPECT_RECIPES.keys():
		var exp: Dictionary = EXPECT_RECIPES[rid]
		var r := CommunityKitchenManager.get_recipe(String(rid))
		_check("食谱 %s 存在" % rid, not r.is_empty())
		if r.is_empty():
			continue
		_check("%s 产出物品正确" % rid, String(r.get("item", "")) == String(exp["item"]),
			String(r.get("item", "")))
		_check("%s 每锅出 2 份" % rid, int(r.get("count", 0)) == int(exp["count"]))
		var inputs := {}
		for raw in r.get("inputs", []):
			var it: Dictionary = raw
			var iid := String(it.get("item", ""))
			inputs[iid] = int(it.get("count", 0))
			_check("%s 原料 %s 已注册" % [rid, iid], not InventoryManager.get_def(iid).is_empty(), iid)
		_check("%s 原料表正确" % rid, inputs == exp["inputs"], "%s vs %s" % [str(inputs), str(exp["inputs"])])
		var item := String(exp["item"])
		var def := InventoryManager.get_def(item)
		_check("%s 已注册进统一物品表" % item, not def.is_empty(), item)
		_check("%s 类型为食物" % item, String(def.get("type", "")) == "food", str(def))
		_check("%s 名称正确" % item, String(def.get("name", "")) == String(exp["name"]),
			String(def.get("name", "")))
		_check("%s 有价格与保鲜时长" % item, int(def.get("price", 0)) > 0 and float(def.get("shelf_hours", 0.0)) > 0.0, str(def))
		_check("%s 配方描述齐全" % rid, String(r.get("desc", "")) != "" and String(r.get("name", "")) != "")
	for oid in EXPECT_ORDERS.keys():
		var oe: Dictionary = EXPECT_ORDERS[oid]
		var o := CommunityKitchenManager.get_order(String(oid))
		_check("周常订单 %s 存在" % oid, not o.is_empty())
		if o.is_empty():
			continue
		_check("%s 归属 NPC 正确" % oid, String(o.get("npc", "")) == String(oe["npc"]),
			String(o.get("npc", "")))
		_check("%s 发布者在 NPC 表" % oid, NpcManager.has_npc(String(oe["npc"])))
		_check("%s 周期 7 天" % oid, int(o.get("period_days", 0)) == 7)
		_check("%s 期限 5 天" % oid, int(o.get("duration_days", 0)) == 5)
		_check("%s 奖励金币正确" % oid, int(o.get("reward_money", 0)) == int(oe["money"]))
		_check("%s 奖励好感正确" % oid, int(o.get("reward_rel", 0)) == int(oe["rel"]))
		var needs: Dictionary = o.get("needs", {})
		_check("%s 只收一种社区餐食" % oid, needs.size() == 1, str(needs))
		_check("%s 交付物正确" % oid,
			needs.has(String(oe["item"])) and int(needs.get(String(oe["item"]), 0)) == int(oe["count"]),
			str(needs))
		_check("%s 交付物已注册" % oid, not InventoryManager.get_def(String(oe["item"])).is_empty())
		_check("%s 标题/描述齐全" % oid,
			String(o.get("title", "")) != "" and String(o.get("desc", "")) != "")


func _test_interaction_target() -> void:
	print("[CK2] 会堂公共灶台交互")
	var target := InteractionRouter.find_by_type("hall", "community_kitchen")
	_check("会堂能按类型找到社区厨房", not target.is_empty(), str(target))
	_check("交互 id 为 hall_community_kitchen",
		String(target.get("action_id", "")) == "hall_community_kitchen", str(target))
	_check("提示文案指向社区餐食", String(target.get("prompt", "")).contains("社区"), String(target.get("prompt", "")))
	var ok := InteractionRouter.validate("hall_community_kitchen", {"room": "hall"})
	_check("在会堂里校验通过", bool(ok.get("ok", false)), str(ok))
	var wrong := InteractionRouter.validate("hall_community_kitchen", {"room": "house"})
	_check("在别处不可用", not bool(wrong.get("ok", false)), str(wrong))
	var rep := InteractionRouter.check_room("hall")
	_check("会堂房间体检仍通过", bool(rep.get("ok", false)), str(rep.get("reason", rep)))
	spy_modes.clear()
	InteractionRouter.panel_spy = func(mode: String) -> void: spy_modes.append(mode)
	var req := InteractionRouter.request("hall_community_kitchen", {"room": "hall"})
	InteractionRouter.panel_spy = Callable()
	_check("请求成功打开面板", bool(req.get("ok", false)), str(req))
	_check("打开的是 community_kitchen 面板", spy_modes.has("community_kitchen"), str(spy_modes))
	# 公告墙仍然正常
	var notice := InteractionRouter.validate("hall_notice_wall", {"room": "hall"})
	_check("会堂公告墙交互不受影响", bool(notice.get("ok", false)), str(notice))


func _test_cooking() -> void:
	print("[CK3] 公共灶台制作与份额")
	_fresh()
	_check("新的一天满 2 锅", CommunityKitchenManager.batches_left() == 2,
		str(CommunityKitchenManager.batches_left()))
	var lack := CommunityKitchenManager.can_cook("community_stew")
	_check("没食材时不能做", not bool(lack.get("ok", false)), str(lack))
	var bad_id := CommunityKitchenManager.cook("community_stew")
	_check("缺料制作被拒", not bool(bad_id.get("ok", false)) and String(bad_id.get("code", "")) == "CANNOT_COOK",
		str(bad_id))
	_check("被拒时不扣份额", CommunityKitchenManager.batches_left() == 2)

	_give_inputs("community_stew")
	var before_tomato := InventoryManager.get_count("crop_tomato")
	var r1 := CommunityKitchenManager.cook("community_stew")
	_check("第一锅炖菜做成", bool(r1.get("ok", false)), str(r1))
	_check("产出 2 份社区大锅炖菜", InventoryManager.get_count("food_community_stew") == 2,
		str(InventoryManager.get_count("food_community_stew")))
	_check("按食谱扣掉 2 个番茄", InventoryManager.get_count("crop_tomato") == before_tomato - 2)
	_check("份额减到 1 锅", CommunityKitchenManager.batches_left() == 1,
		str(CommunityKitchenManager.batches_left()))
	_give_inputs("community_stew")
	var r2 := CommunityKitchenManager.cook("community_stew")
	_check("第二锅炖菜做成", bool(r2.get("ok", false)), str(r2))
	_check("累计有 4 份炖菜", InventoryManager.get_count("food_community_stew") == 4)
	_check("今日份额用完", CommunityKitchenManager.batches_left() == 0)
	_give_inputs("community_stew")
	var r3 := CommunityKitchenManager.cook("community_stew")
	_check("第三锅被份额拦住", not bool(r3.get("ok", false))
		and String(r3.get("reason", "")).contains("份额"), str(r3))
	_check("被拦住时不偷扣食材", InventoryManager.get_count("food_community_stew") == 4)

	_at_day(1)
	_check("跨日后份额恢复 2 锅", CommunityKitchenManager.batches_left() == 2,
		str(CommunityKitchenManager.batches_left()))
	_give_inputs("community_bread")
	var rb := CommunityKitchenManager.cook("community_bread")
	_check("蜂蜜面包做成", bool(rb.get("ok", false)), str(rb))
	_check("产出 2 份社区蜂蜜面包", InventoryManager.get_count("food_community_bread") == 2)
	_check("扣掉小麦和鸡蛋", InventoryManager.get_count("crop_wheat") == 0 and InventoryManager.get_count("egg") == 0)
	_give_inputs("community_pea_soup")
	var rp := CommunityKitchenManager.cook("community_pea_soup")
	_check("豌豆浓汤做成", bool(rp.get("ok", false)), str(rp))
	_check("产出 2 份社区豌豆浓汤", InventoryManager.get_count("food_community_pea_soup") == 2)
	_check("三道食谱都可制作", InventoryManager.get_count("food_community_stew") == 4
		and InventoryManager.get_count("food_community_bread") == 2
		and InventoryManager.get_count("food_community_pea_soup") == 2)


func _test_batch_reset_and_rollback() -> void:
	print("[CK4] 背包满时原子回滚")
	_fresh()
	# 每样食材都给两份：扣掉一锅用量后仍有剩余，不会腾出格子
	_give_inputs("community_stew")
	_give_inputs("community_stew")
	var bag = InventoryManager.get_container("bag")
	_check("拿到背包容器", bag != null)
	if bag == null:
		return
	var old_slots := int(bag.slots)
	var used_before := int(bag.used_slots())
	bag.slots = used_before
	var before_used := CommunityKitchenManager.batches_today_used()
	var before_tomato := InventoryManager.get_count("crop_tomato")
	var before_carrot := InventoryManager.get_count("crop_carrot")
	var res := CommunityKitchenManager.cook("community_stew")
	bag.slots = old_slots
	_check("背包满时制作被拒且回滚", not bool(res.get("ok", false))
		and String(res.get("code", "")) == "NO_SPACE", str(res))
	_check("回滚后食材原样退回", InventoryManager.get_count("crop_tomato") == before_tomato
		and InventoryManager.get_count("crop_carrot") == before_carrot,
		"番茄 %d → %d / 胡萝卜 %d → %d" % [before_tomato, InventoryManager.get_count("crop_tomato"),
			before_carrot, InventoryManager.get_count("crop_carrot")])
	_check("回滚后没有凭空多出成品", InventoryManager.get_count("food_community_stew") == 0)
	_check("回滚后不占当日份额", CommunityKitchenManager.batches_today_used() == before_used)

func _test_weekly_orders() -> void:
	print("[CK5] 社区餐桌周常交付")
	_fresh()
	_at_day(1)
	var cur := CommunityKitchenManager.weekly_orders_current()
	_check("当期社区餐桌周常 4 条（2 固定 + 2 时令）", cur.size() == 4, str(cur.size()))
	var by_tpl := {}
	for raw in cur:
		by_tpl[String((raw as Dictionary).get("template_id", ""))] = raw
	for oid in EXPECT_ORDERS.keys():
		_check("%s 当期存在" % oid, by_tpl.has(String(oid)))
		if not by_tpl.has(String(oid)):
			continue
		var o: Dictionary = by_tpl[String(oid)]
		_check("%s 当期状态进行中" % oid, String(o.get("state", "")) == CommunityKitchenManager.ORDER_AVAILABLE,
			String(o.get("state", "")))
		_check("%s 实例 id 为第 0 轮" % oid,
			String(o.get("id", "")) == "ck_%s_w0" % String(oid), String(o.get("id", "")))
		_check("%s 截止第 4 天" % oid, int(o.get("deadline_day", -1)) == 4, str(o.get("deadline_day", -1)))
		_check("%s 发布者名称已解析" % oid, String(o.get("npc_name", "")) != "", String(o.get("npc_name", "")))

	var money0 := EconomyManager.money
	var rel0 := NpcManager.relationship_score("eleanor_whitaker")
	var need_txt := String((by_tpl.get("community_stew_table", {}) as Dictionary).get("needs_text", ""))
	_check("需求文案含社区大锅炖菜×4", need_txt.contains("社区大锅炖菜×4"), need_txt)
	var no_meal := CommunityKitchenManager.deliver_order("community_stew_table")
	_check("没餐食不能交付", not bool(no_meal.get("ok", false))
		and String(no_meal.get("code", "")) == "NOT_ENOUGH", str(no_meal))
	_check("失败不扣钱也不加好感", EconomyManager.money == money0
		and NpcManager.relationship_score("eleanor_whitaker") == rel0)

	InventoryManager.add_item("food_community_stew", 4)
	var ok := CommunityKitchenManager.deliver_order("community_stew_table")
	_check("炖菜周常交付成功", bool(ok.get("ok", false)), str(ok))
	_check("扣掉 4 份炖菜", InventoryManager.get_count("food_community_stew") == 0)
	_check("金币 +180", EconomyManager.money == money0 + 180,
		"%d → %d" % [money0, EconomyManager.money])
	_check("埃莉诺好感 +6", NpcManager.relationship_score("eleanor_whitaker") == rel0 + 6,
		"%d → %d" % [rel0, NpcManager.relationship_score("eleanor_whitaker")])
	_check("累计送出 4 份", CommunityKitchenManager.delivered_total == 4,
		str(CommunityKitchenManager.delivered_total))
	_check("订单状态变成本周已完成",
		CommunityKitchenManager.order_state_of("community_stew_table") == CommunityKitchenManager.ORDER_DELIVERED)
	var cur2 := CommunityKitchenManager.weekly_orders_current()
	var stew2 := {}
	for raw2 in cur2:
		if String((raw2 as Dictionary).get("template_id", "")) == "community_stew_table":
			stew2 = raw2
	_check("列表显示已交付", String(stew2.get("state", "")) == CommunityKitchenManager.ORDER_DELIVERED)

	InventoryManager.add_item("food_community_stew", 4)
	var dup := CommunityKitchenManager.deliver_order("community_stew_table")
	_check("同一周不能重复交付", not bool(dup.get("ok", false))
		and String(dup.get("code", "")) == "ALREADY_DELIVERED", str(dup))
	_check("重复交付不扣餐食不重复发奖", InventoryManager.get_count("food_community_stew") == 4
		and EconomyManager.money == money0 + 180)

	# 第二条：蜂蜜面包
	var money_b := EconomyManager.money
	var rel_b := NpcManager.relationship_score("thomas_bennett")
	InventoryManager.add_item("food_community_bread", 4)
	var okb := CommunityKitchenManager.deliver_order("community_bread_table")
	_check("面包周常交付成功", bool(okb.get("ok", false)), str(okb))
	_check("面包周常金币 +210", EconomyManager.money == money_b + 210)
	_check("托马斯好感 +5", NpcManager.relationship_score("thomas_bennett") == rel_b + 5)
	_check("累计送出 8 份", CommunityKitchenManager.delivered_total == 8)


func _test_pool_and_combos() -> void:
	print("[CK9] 时令池 / 组合餐桌 / 锅数成长")
	_fresh()
	_at_day(1)
	var draws: Array = CommunityKitchenManager.pool_draws(0)
	_check("春第一周时令单 2 条", draws.size() == 2, str(draws))
	var all_spring := true
	for tid in draws:
		var tpl := CommunityKitchenManager.get_order(String(tid))
		if not CommunityKitchenManager.template_in_season(tpl, 1):
			all_spring = false
	_check("抽出的时令单都在当季", all_spring, str(draws))
	_check("重复解析同一周结果一致", str(CommunityKitchenManager.pool_draws(0)) == str(draws))

	var cur := CommunityKitchenManager.weekly_orders_current()
	var pool_rows: Array = []
	for raw in cur:
		if not String((raw as Dictionary).get("template_id", "")).begins_with("pool_"):
			continue
		pool_rows.append(raw)
	_check("当期挂出 2 条时令单", pool_rows.size() == 2, str(pool_rows.size()))
	for raw2 in pool_rows:
		var o: Dictionary = raw2
		var needs: Dictionary = o.get("needs", {})
		_check("%s 只要一种菜" % String(o.get("template_id", "")), needs.size() == 1, str(needs))
		var iid := String(needs.keys()[0])
		var cnt := int(needs[iid])
		var recipe_price := int(InventoryManager.get_def(iid).get("price", 0))
		_check("%s 报酬 = 菜价×数量+40" % String(o.get("template_id", "")),
			int(o.get("reward_money", 0)) == recipe_price * cnt + 40,
			"%d vs %d" % [int(o.get("reward_money", 0)), recipe_price * cnt + 40])
		_check("%s 交付物已注册" % String(o.get("template_id", "")),
			not InventoryManager.get_def(iid).is_empty(), iid)

	# 不在本周挂出的时令单不能交
	var hidden := ""
	for raw3 in CommunityKitchenManager.order_ids():
		var tid2 := String(raw3)
		if tid2.begins_with("pool_") and not draws.has(tid2):
			hidden = tid2
			break
	if hidden != "":
		var bad := CommunityKitchenManager.deliver_order(hidden)
		_check("未挂出的时令单交不了", not bool(bad.get("ok", false))
			and String(bad.get("code", "")) == "NOT_ACTIVE", str(bad))

	var combos_now := CommunityKitchenManager.weekly_combos_current()
	_check("春季挂出 1 桌组合（秋收桌不当季）", combos_now.size() == 1, str(combos_now.map(func(x): return x.get("template_id"))))
	var combo := {}
	for raw4 in combos_now:
		if String((raw4 as Dictionary).get("template_id", "")) == "combo_home_table":
			combo = raw4
	_check("家常组合单存在且有三道菜", not combo.is_empty()
		and (combo.get("needs", {}) as Dictionary).size() == 3, str(combo.get("needs", {})))
	if not combo.is_empty():
		var money0 := EconomyManager.money
		var rel0 := NpcManager.relationship_score("eleanor_whitaker")
		var not_ready := CommunityKitchenManager.deliver_combo("combo_home_table")
		_check("菜没齐不能上桌", not bool(not_ready.get("ok", false))
			and String(not_ready.get("code", "")) == "NOT_ENOUGH", str(not_ready))
		for raw5 in (combo.get("needs", {}) as Dictionary).keys():
			InventoryManager.add_item(String(raw5), int(combo["needs"][raw5]))
		var okc := CommunityKitchenManager.deliver_combo("combo_home_table")
		_check("家常组合上桌成功", bool(okc.get("ok", false)), str(okc))
		_check("组合奖励 +240 金", EconomyManager.money == money0 + 240,
			"%d → %d" % [money0, EconomyManager.money])
		_check("组合好感 +5", NpcManager.relationship_score("eleanor_whitaker") == rel0 + 5)
		_check("组合计入累计送出 4 份", CommunityKitchenManager.delivered_total == 4,
			str(CommunityKitchenManager.delivered_total))
		var dupc := CommunityKitchenManager.deliver_combo("combo_home_table")
		_check("同一周不能重复上同一桌", not bool(dupc.get("ok", false))
			and String(dupc.get("code", "")) == "ALREADY_DELIVERED", str(dupc))

	# 锅数成长：累计送出阈值
	CommunityKitchenManager.delivered_total = 0
	_check("累计 0 份时每天 2 锅", CommunityKitchenManager.batches_cap() == 2, str(CommunityKitchenManager.batches_cap()))
	CommunityKitchenManager.delivered_total = 24
	_check("累计 24 份仍是 2 锅", CommunityKitchenManager.batches_cap() == 2)
	CommunityKitchenManager.delivered_total = 25
	_check("累计 25 份多开 1 锅", CommunityKitchenManager.batches_cap() == 3, str(CommunityKitchenManager.batches_cap()))
	CommunityKitchenManager.delivered_total = 60
	_check("累计 60 份多开 2 锅", CommunityKitchenManager.batches_cap() == 4, str(CommunityKitchenManager.batches_cap()))
	CommunityKitchenManager.delivered_total = 0


func _test_expiry_and_refresh() -> void:
	print("[CK6] 过期与下一轮刷新")
	_fresh()
	_at_day(1)
	InventoryManager.add_item("food_community_bread", 4)
	_at_day(5)
	_check("第 5 天面包订单已过期",
		CommunityKitchenManager.order_state_of("community_bread_table") == CommunityKitchenManager.ORDER_EXPIRED)
	var money0 := EconomyManager.money
	var exp := CommunityKitchenManager.deliver_order("community_bread_table")
	_check("过期订单不能交付", not bool(exp.get("ok", false))
		and String(exp.get("code", "")) == "EXPIRED", str(exp))
	_check("过期被拒不扣餐食", InventoryManager.get_count("food_community_bread") == 4)
	_check("过期被拒不扣钱", EconomyManager.money == money0)
	_at_day(7)
	_check("第 7 天进入新一轮", CommunityKitchenManager.order_instance_id("community_bread_table") == "ck_community_bread_table_w1",
		CommunityKitchenManager.order_instance_id("community_bread_table"))
	_check("新一轮面包订单恢复可交付",
		CommunityKitchenManager.order_state_of("community_bread_table") == CommunityKitchenManager.ORDER_AVAILABLE)
	var ok := CommunityKitchenManager.deliver_order("community_bread_table")
	_check("新一轮可以交付", bool(ok.get("ok", false)), str(ok))
	_check("新一轮交付后状态为已完成",
		CommunityKitchenManager.order_state_of("community_bread_table") == CommunityKitchenManager.ORDER_DELIVERED)


func _test_save_roundtrip() -> void:
	print("[CK7] 存档往返与旧档兼容")
	_fresh()
	_at_day(2)
	_give_inputs("community_stew")
	CommunityKitchenManager.cook("community_stew")
	InventoryManager.add_item("food_community_stew", 4)
	CommunityKitchenManager.deliver_order("community_stew_table")
	_check("存档前记录已写入", CommunityKitchenManager.delivered_total == 4
		and CommunityKitchenManager.batches_today_used() == 1)
	var block := CommunityKitchenManager.serialize()
	var full: Dictionary = SaveManager._collect()
	_check("总存档含 community_kitchen 块", full.has("community_kitchen")
		and typeof(full.get("community_kitchen")) == TYPE_DICTIONARY, str(full.keys()))
	CommunityKitchenManager.reset_new_game()
	_check("重置后清空", CommunityKitchenManager.delivered_total == 0
		and CommunityKitchenManager.batches_today_used() == 0)
	CommunityKitchenManager.deserialize(block)
	_check("区块读档保留当日份额", CommunityKitchenManager.batches_today_used() == 1,
		str(CommunityKitchenManager.batches_today_used()))
	_check("区块读档保留累计送出", CommunityKitchenManager.delivered_total == 4)
	_check("区块读档保留已交付订单",
		CommunityKitchenManager.order_state_of("community_stew_table") == CommunityKitchenManager.ORDER_DELIVERED)
	var dup := CommunityKitchenManager.deliver_order("community_stew_table")
	_check("读档后仍不能重复交付", not bool(dup.get("ok", false)))
	# 旧版存档完全没有 community_kitchen 块：默认安全、状态为空
	CommunityKitchenManager.deserialize({})
	_check("旧档缺块时交付记录清空", CommunityKitchenManager.delivered_total == 0
		and CommunityKitchenManager.order_state_of("community_stew_table") == CommunityKitchenManager.ORDER_AVAILABLE)
	_check("旧档缺块时份额从零开始", CommunityKitchenManager.batches_today_used() == 0)


func _all_labels(node: Node) -> Array:
	var out: Array = []
	if node == null:
		return out
	for c in node.get_children():
		if c is Label:
			out.append(c)
		out.append_array(_all_labels(c))
	return out


func _all_buttons(node: Node) -> Array:
	var out: Array = []
	if node == null:
		return out
	for c in node.get_children():
		if c is Button:
			out.append(c)
		out.append_array(_all_buttons(c))
	return out


func _all_text(node: Node) -> String:
	var parts: PackedStringArray = []
	for l in _all_labels(node):
		parts.append(String((l as Label).text))
	for b in _all_buttons(node):
		parts.append(String((b as Button).text))
	return "\n".join(parts)


func _test_ui_texts() -> void:
	print("[CK8] 社区厨房 / 公告栏 / 委托面板 UI")
	_fresh()
	_at_day(1)
	InventoryManager.add_item("crop_tomato", 2)
	InventoryManager.add_item("crop_carrot", 2)
	InventoryManager.add_item("crop_potato", 2)
	var main: Node = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	TimeManager.running = false
	var hud: CanvasLayer = main.get("hud")
	var panels: Control = hud.get("panels")
	_check("主场景加载出 HUD", hud != null and panels != null)
	hud.call("open_panel", "community_kitchen")
	await get_tree().process_frame
	panels.call("_rebuild")
	await get_tree().process_frame
	var t := _all_text(panels.get("body"))
	for key in ["社区厨房", "会堂公共灶台", "今日公共灶台", "社区大锅炖菜", "社区蜂蜜面包",
		"社区豌豆浓汤", "春野菜蛋汤", "秋收南瓜派", "做一锅", "社区餐桌周常",
		"社区餐桌 · 大锅炖菜", "周末茶点 · 蜂蜜面包", "社区组合餐桌", "一桌家常", "交付"]:
		_check("社区厨房面板含「%s」" % key, t.contains(key), t.substr(0, 400))
	# 公告栏只读展示社区餐桌周常
	hud.call("open_panel", "town_board")
	await get_tree().process_frame
	panels.call("_rebuild")
	await get_tree().process_frame
	t = _all_text(panels.get("body"))
	for key in ["社区餐桌周常", "社区餐桌 · 大锅炖菜", "周末茶点 · 蜂蜜面包", "社区大锅炖菜×4",
		"社区蜂蜜面包×4", "到会堂公共灶台交付", "社区组合餐桌", "一桌家常"]:
		_check("公告栏含「%s」" % key, t.contains(key), t.substr(0, 400))
	# 委托面板也显示社区餐桌周常
	hud.call("open_panel", "quests")
	await get_tree().process_frame
	panels.call("_rebuild")
	await get_tree().process_frame
	t = _all_text(panels.get("body"))
	_check("委托面板含社区餐桌周常段", t.contains("社区餐桌周常"), t.substr(-300))
	_check("委托面板含社区炖菜订单", t.contains("社区餐桌 · 大锅炖菜"), t.substr(-300))
	main.queue_free()