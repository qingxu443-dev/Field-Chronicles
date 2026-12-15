extends Node
## P5 测试：屠宰场（待宰队列 / 日额度 / 出肉与副产品 / 仓库与资金闸门 / 存档）。
## 运行：godot --headless --path <project> res://tests/test_slaughter.tscn

var passed := 0
var failed := 0
var lines: Array = []

const PEN_CELL := Vector2i(19, 20)
const COOP_CELL := Vector2i(14, 18)
const HOUSE_CELL := Vector2i(24, 13)


func _ready() -> void:
	print("======== 沃野纪事 P5 屠宰线测试 ========")
	TimeManager.running = false
	_test_defs()
	_test_requires_building()
	_test_enqueue()
	_test_process_one()
	_test_daily_cap()
	_test_warehouse_gate()
	_test_money_gate()
	_test_cow_and_chicken()
	_test_byproduct_chain()
	_test_bone_feed()
	_test_leather_bag()
	_test_multi_slaughterhouse()
	_test_new_recipes()
	_test_pending_gate()
	_test_serialize_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== P5 屠宰线通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s%s" % [name, (" · " + extra) if extra != "" else ""])
	else:
		failed += 1
		lines.append("  [FAIL] %s%s" % [name, (" · " + extra) if extra != "" else ""])


func _fresh(with_house: bool = true) -> void:
	TimeManager.running = false
	TimeManager.day_index = 20
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 8 * 60
	TimeManager.world_minutes_total = 8 * 60
	EconomyManager.money = 4000
	BuildingManager.clear_all()
	AnimalManager.reset_new_game()
	SlaughterService.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	BuildingManager.force_place("sheep_pen", PEN_CELL)
	BuildingManager.force_place("chicken_coop", COOP_CELL)
	BuildingManager.force_place("cow_barn", Vector2i(19, 24))
	BuildingManager.force_place("pig_pen", Vector2i(26, 20))
	if with_house:
		BuildingManager.force_place_facility("slaughterhouse", HOUSE_CELL, 0)


func _house() -> FacilityInstance:
	for inst in BuildingManager.instances:
		if inst is FacilityInstance and inst.definition_id == "slaughterhouse":
			return inst
	return null


func _add_sheep(n: int = 1) -> Array:
	var out: Array = []
	for _i in range(n):
		var r := AnimalManager.buy("sheep")
		if bool(r.get("ok", false)):
			out.append(String((r.get("animal", {}) as Dictionary).get("id", "")))
	return out


func _test_defs() -> void:
	_fresh()
	_check("羊可屠宰", SlaughterService.can_slaughter("sheep"))
	_check("猪可屠宰", SlaughterService.can_slaughter("pig"))
	_check("奶牛可屠宰", SlaughterService.can_slaughter("cow"))
	_check("鸡可屠宰", SlaughterService.can_slaughter("chicken"))
	_check("日额度 12 载重", SlaughterService.daily_limit_cp == 12, str(SlaughterService.daily_limit_cp))
	var d := SlaughterService.species_def("sheep")
	_check("羊出 6 份羊肉", int(d.get("meat_count", 0)) == 6, str(d.get("meat_count", 0)))
	_check("羊出 1 张生皮", (d.get("byproducts", []) as Array).size() == 2)


func _test_requires_building() -> void:
	_fresh(false)
	var ids := _add_sheep(1)
	var r := SlaughterService.enqueue(String(ids[0]) if not ids.is_empty() else "")
	_check("没屠宰场不能送宰", not bool(r.get("ok", false))
		and String(r.get("reason", "")) == "no_slaughterhouse", String(r.get("reason", "")))
	_check("动物没被吞掉", AnimalManager.animals.size() == 1, str(AnimalManager.animals.size()))


func _test_enqueue() -> void:
	_fresh()
	var ids := _add_sheep(1)
	var r := SlaughterService.enqueue(String(ids[0]))
	_check("送宰成功", bool(r.get("ok", false)), String(r.get("reason", "")))
	_check("动物离开畜群", AnimalManager.animals.size() == 0, str(AnimalManager.animals.size()))
	_check("队列 1 头", SlaughterService.queue.size() == 1, str(SlaughterService.queue.size()))
	_check("队列权重 2", SlaughterService.queue_weight() == 2, str(SlaughterService.queue_weight()))
	_check("队列条目带物种", String(SlaughterService.queue_view()[0].get("meat", "")) == "mutton")


func _test_process_one() -> void:
	_fresh()
	var ids := _add_sheep(1)
	SlaughterService.enqueue(String(ids[0]))
	var before := EconomyManager.money
	var st := SlaughterService.run_once(_house())
	_check("处理完队列清空", SlaughterService.queue.size() == 0, str(SlaughterService.queue.size()))
	_check("仓库进 6 份羊肉", InventoryManager.count_in("warehouse", "mutton") == 6,
		str(InventoryManager.count_in("warehouse", "mutton")))
	_check("仓库进 1 张生皮", InventoryManager.count_in("warehouse", "hide") == 1,
		str(InventoryManager.count_in("warehouse", "hide")))
	_check("仓库进 2 根骨头", InventoryManager.count_in("warehouse", "bone") == 2,
		str(InventoryManager.count_in("warehouse", "bone")))
	_check("扣人工费 12", EconomyManager.money == before - 12, str(before - EconomyManager.money))
	_check("今日已用 2 载重", int(st.get("processed_cp", 0)) == 2, str(st.get("processed_cp", 0)))
	_check("肉按批次入库（会过期）", InventoryManager.batches_in("warehouse", "mutton").size() >= 1)
	var state := InventoryManager.item_state("warehouse", "mutton")
	_check("刚出的肉是新鲜的", state == "fresh", state)


func _test_daily_cap() -> void:
	_fresh()
	# 把日上限临时压到 4 载重，三只羊里只该处理两只
	var orig := SlaughterService.daily_limit_cp
	SlaughterService.daily_limit_cp = 4
	var ids := _add_sheep(3)
	for i in ids:
		SlaughterService.enqueue(String(i))
	_check("送出 3 只羊，共 6 载重", SlaughterService.queue_weight() == 6,
		str(SlaughterService.queue_weight()))
	SlaughterService.run_once(_house())
	_check("日上限 4 只处理 2 只", SlaughterService.queue.size() == 1,
		str(SlaughterService.queue.size()))
	_check("今日额度归零", SlaughterService.remaining_cp() == 0, str(SlaughterService.remaining_cp()))
	var st2 := SlaughterService.run_once(_house())
	_check("额度用完不再吃队列", SlaughterService.queue.size() == 1, str(SlaughterService.queue.size()))
	_check("给出额度用完原因", String(st2.get("reason", "")).contains("额度") or String(st2.get("reason", "")).contains("用完"),
		String(st2.get("reason", "")))
	TimeManager.advance_minutes(24 * 60)
	_check("第二天额度恢复", SlaughterService.remaining_cp() == 4, str(SlaughterService.remaining_cp()))
	var st3 := SlaughterService.run_once(_house())
	_check("第二天把剩下那只处理掉", SlaughterService.queue.size() == 0,
		"queue=%d reason=%s money=%d wh=%d" % [SlaughterService.queue.size(), String(st3.get("reason", "")),
		EconomyManager.money, InventoryManager.count_in("warehouse", "mutton")])
	SlaughterService.daily_limit_cp = orig


func _test_warehouse_gate() -> void:
	_fresh()
	var ids := _add_sheep(1)
	SlaughterService.enqueue(String(ids[0]))
	# 仓库 100 格按物品类型计，塞满后新物品放不进去
	var c = InventoryManager.get_container("warehouse")
	var cap := int(c.slots)
	for iid in InventoryManager.item_defs.keys():
		if c.used_slots() >= cap:
			break
		InventoryManager.add_to("warehouse", String(iid), 99)
	_check("仓库已塞满", not InventoryManager.can_add_to("warehouse", "mutton", 6),
		"%d/%d" % [c.used_slots(), cap])
	var before := EconomyManager.money
	SlaughterService.run_once(_house())
	_check("仓库满时不处理", SlaughterService.queue.size() == 1, str(SlaughterService.queue.size()))
	_check("仓库满时不扣钱", EconomyManager.money == before, str(before - EconomyManager.money))
	_check("给出放不下原因", String(SlaughterService.status().get("reason", "")).contains("放不下"),
		String(SlaughterService.status().get("reason", "")))


func _test_money_gate() -> void:
	_fresh()
	var ids := _add_sheep(1)
	SlaughterService.enqueue(String(ids[0]))
	EconomyManager.money = 5
	SlaughterService.run_once(_house())
	_check("没钱不动刀", SlaughterService.queue.size() == 1, str(SlaughterService.queue.size()))
	_check("动物留在队列里不丢", InventoryManager.count_in("warehouse", "mutton") == 0)


## 牛 4 载重、出 8 份牛肉 + 2 张生皮 + 4 根骨头；鸡 1 载重、出 2 份鸡肉 + 1 根骨头
func _test_cow_and_chicken() -> void:
	_fresh()
	var cow := AnimalManager.buy("cow")
	var cow_id := String((cow.get("animal", {}) as Dictionary).get("id", ""))
	var r1 := SlaughterService.enqueue(cow_id)
	_check("奶牛可以送宰", bool(r1.get("ok", false)), String(r1.get("reason", "")))
	_check("牛占 4 载重", SlaughterService.queue_weight() == 4, str(SlaughterService.queue_weight()))
	var money := EconomyManager.money
	SlaughterService.run_once(_house())
	_check("牛出 8 份牛肉", InventoryManager.count_in("warehouse", "beef") == 8,
		str(InventoryManager.count_in("warehouse", "beef")))
	_check("牛出 2 张生皮", InventoryManager.count_in("warehouse", "hide") == 2,
		str(InventoryManager.count_in("warehouse", "hide")))
	_check("牛出 4 根骨头", InventoryManager.count_in("warehouse", "bone") == 4,
		str(InventoryManager.count_in("warehouse", "bone")))
	_check("牛人工费 20", EconomyManager.money == money - 20, str(money - EconomyManager.money))

	var ch := AnimalManager.buy("chicken")
	var ch_id := String((ch.get("animal", {}) as Dictionary).get("id", ""))
	var r2 := SlaughterService.enqueue(ch_id)
	_check("鸡可以送宰", bool(r2.get("ok", false)), String(r2.get("reason", "")))
	_check("鸡占 1 载重", SlaughterService.queue_weight() == 1, str(SlaughterService.queue_weight()))
	SlaughterService.run_once(_house())
	_check("鸡出 2 份鸡肉", InventoryManager.count_in("warehouse", "chicken_meat") == 2,
		str(InventoryManager.count_in("warehouse", "chicken_meat")))
	_check("鸡出 1 根骨头", InventoryManager.count_in("warehouse", "bone") == 5,
		str(InventoryManager.count_in("warehouse", "bone")))


## 副产物链：皮骨作坊把生皮鞣成皮革、骨头磨成骨粉（磷肥）
func _test_byproduct_chain() -> void:
	_fresh()
	var tid := BuildingManager.force_place_facility("tannery", Vector2i(27, 17), 0)
	_check("皮骨作坊可落位", tid != "", tid)
	var list := ProductionManager.recipes_for_facility("tannery")
	# P6：鞣皮 / 骨粉 / 强化饲料 / 皮包 / 围裙 / 手套 / 皮靴 共 7 条
	_check("皮骨作坊七条配方（鞣皮/骨粉/饲料/皮包/围裙/手套/皮靴）", list.size() == 7, str(list.size()))
	var ids: Array = []
	for r in list:
		ids.append(String((r as Dictionary).get("id", "")))
	for want in ["tannery_hide", "tannery_bone_meal", "tannery_bone_feed", "tannery_leather_bag",
			"tannery_apron", "tannery_gloves", "tannery_boots"]:
		_check("配方含 %s" % want, ids.has(want), str(ids))
	InventoryManager.add_to("warehouse", "hide", 4)
	InventoryManager.add_to("warehouse", "bone", 6)
	var r1 := ProductionManager.enqueue(tid, "tannery_hide", 1)
	_check("鞣皮排产成功", bool(r1.get("ok", false)), String(r1.get("message", "")))
	TimeManager.advance_minutes(150)
	var claim := ProductionManager.claim(tid)
	_check("皮革领取成功", bool(claim.get("ok", false)), str(claim))
	_check("生皮变皮革", InventoryManager.count_in("warehouse", "leather") == 1,
		str(InventoryManager.count_in("warehouse", "leather")))
	_check("皮革无保质期（可久放）", InventoryManager.get_def("leather").get("shelf_hours", null) == null)
	var r2 := ProductionManager.enqueue(tid, "tannery_bone_meal", 1)
	_check("磨骨粉排产成功", bool(r2.get("ok", false)), String(r2.get("message", "")))
	TimeManager.advance_minutes(60)
	var claim2 := ProductionManager.claim(tid)
	_check("骨粉领取成功", bool(claim2.get("ok", false)), str(claim2))
	_check("3 根骨头出 3 份骨粉", InventoryManager.count_in("warehouse", "bone_meal") == 3,
		str(InventoryManager.count_in("warehouse", "bone_meal")))
	var def := InventoryManager.get_def("bone_meal")
	_check("骨粉是肥料", String(def.get("type", "")) == "fertilizer", String(def.get("type", "")))
	_check("骨粉补磷 10", int((def.get("nutrient", {}) as Dictionary).get("p", 0)) == 10,
		str(def.get("nutrient", {})))


## 骨粉接进饲料：骨粉 + 谷物 → 强化饲料，喂食加成读物品 def
func _test_bone_feed() -> void:
	_fresh()
	var tid := BuildingManager.force_place_facility("tannery", Vector2i(27, 17), 0)
	InventoryManager.add_to("warehouse", "bone_meal", 2)
	InventoryManager.add_to("warehouse", "feed_grain", 2)
	var r := ProductionManager.enqueue(tid, "tannery_bone_feed", 1)
	_check("强化饲料排产成功", bool(r.get("ok", false)), String(r.get("message", "")))
	TimeManager.advance_minutes(30)
	var claim := ProductionManager.claim(tid)
	_check("强化饲料领取成功", bool(claim.get("ok", false)), str(claim))
	_check("2 骨粉 + 2 谷物出 4 份强化饲料", InventoryManager.count_in("warehouse", "feed_bone") == 4,
		str(InventoryManager.count_in("warehouse", "feed_bone")))
	var def := InventoryManager.get_def("feed_bone")
	_check("强化饲料 feed_bonus 8", int(def.get("feed_bonus", 0)) == 8, str(def.get("feed_bonus", 0)))
	_check("奶牛饲料首选强化饲料",
		String(((AnimalManager.get_def("cow").get("feed_items", []) as Array)[0])) == "feed_bone",
		str(AnimalManager.get_def("cow").get("feed_items", [])))
	# 真喂一次：精神应 +6 基础 +8 加成
	var bought := AnimalManager.buy("cow")
	_check("买到奶牛", bool(bought.get("ok", false)), str(bought))
	var cow: Dictionary = AnimalManager.animals[0]
	cow["last_fed_day"] = TimeManager.day_index - 1
	cow["happiness"] = 40
	InventoryManager.add_item("feed_bone", 4)
	var f := AnimalManager.feed(String(cow.get("id", "")))
	_check("喂食成功", bool(f.get("ok", false)), str(f))
	_check("喂的是强化饲料", String(f.get("item", "")) == "feed_bone", str(f.get("item", "")))
	_check("精神 +14（6 基础 + 8 强化）", int(cow.get("happiness", 0)) - 40 == 14,
		"实际 +%d" % (int(cow.get("happiness", 0)) - 40))


## 皮革做成皮具：皮包 → 背包扩容 +6 格，存档要记住
func _test_leather_bag() -> void:
	_fresh()
	_check("背包默认 24 格", InventoryManager.bag_slots() == 24, str(InventoryManager.bag_slots()))
	var tid := BuildingManager.force_place_facility("tannery", Vector2i(27, 17), 0)
	InventoryManager.add_to("warehouse", "leather", 3)
	var r := ProductionManager.enqueue(tid, "tannery_leather_bag", 1)
	_check("皮包排产成功", bool(r.get("ok", false)), String(r.get("message", "")))
	TimeManager.advance_minutes(70)
	var claim := ProductionManager.claim(tid)
	_check("皮包领取成功", bool(claim.get("ok", false)), str(claim))
	_check("3 张皮革缝 1 个皮包", InventoryManager.count_in("warehouse", "leather_bag") == 1,
		str(InventoryManager.count_in("warehouse", "leather_bag")))
	var bag_steps: Array = []
	var guard := 0
	while InventoryManager.bag_slots() < InventoryManager.BAG_SLOTS_MAX and guard < 10:
		var e := InventoryManager.expand_bag(InventoryManager.BAG_EXPAND_STEP)
		bag_steps.append(int(e.get("slots", 0)))
		guard += 1
	_check("每次 +6 格：24→30→36→42→48", str(bag_steps) == "[30, 36, 42, 48]", str(bag_steps))
	var over := InventoryManager.expand_bag(InventoryManager.BAG_EXPAND_STEP)
	_check("到 48 格封顶", int(over.get("slots", 0)) == InventoryManager.BAG_SLOTS_MAX, str(over))
	# 存档往返：扩容后的格数要带回来，旧存档没有该字段则回到 24
	var snap := InventoryManager.serialize_containers()
	InventoryManager.deserialize_containers({})
	_check("没有 containers 块时回到 24 格", InventoryManager.bag_slots() == 24, str(InventoryManager.bag_slots()))
	InventoryManager.deserialize_containers(snap)
	_check("读档恢复 48 格", InventoryManager.bag_slots() == InventoryManager.BAG_SLOTS_MAX,
		str(InventoryManager.bag_slots()))
	InventoryManager.deserialize_containers({})
	_check("重置后回到 24 格", InventoryManager.bag_slots() == 24, str(InventoryManager.bag_slots()))


## 多座屠宰场：每座一份当日额度
func _test_multi_slaughterhouse() -> void:
	_fresh()
	_check("一座屠宰场额度 12", SlaughterService.limit_cp() == 12, str(SlaughterService.limit_cp()))
	BuildingManager.force_place_facility("slaughterhouse", Vector2i(30, 13), 0)
	_check("两座屠宰场额度 24", SlaughterService.limit_cp() == 24, str(SlaughterService.limit_cp()))
	_check("status 报座数", int(SlaughterService.status().get("houses", 0)) == 2,
		str(SlaughterService.status().get("houses", 0)))
	_check("剩余额度按 24 算", SlaughterService.remaining_cp() == 24, str(SlaughterService.remaining_cp()))
	var ids := _add_sheep(4)
	for i in ids:
		SlaughterService.enqueue(String(i))
	SlaughterService.run_once(_house())
	_check("一座跑一轮处理 4 只羊（8 载重）", int(SlaughterService.status().get("processed_cp", 0)) == 8,
		str(SlaughterService.status().get("processed_cp", 0)))


## 新菜谱：红烧牛肉、鸡汤都能用新肉做，且原料都是已注册物品
func _test_new_recipes() -> void:
	_fresh()
	KitchenManager.reset_new_game()
	var ok := true
	var names: Array = []
	for rid in ["recipe_beef_stew", "recipe_chicken_soup"]:
		var d := KitchenManager.get_recipe(rid)
		if d.is_empty():
			ok = false
			continue
		names.append(String(d.get("name", "")))
		for raw in d.get("inputs", []):
			if InventoryManager.get_def(String((raw as Dictionary).get("item", ""))).is_empty():
				ok = false
	_check("红烧牛肉与鸡汤已入菜谱", ok and names.size() == 2, str(names))
	_check("牛肉/鸡肉能卖给市场",
		EconomyManager.sell_price("beef") > 0 and EconomyManager.sell_price("chicken_meat") > 0,
		"%d/%d" % [EconomyManager.sell_price("beef"), EconomyManager.sell_price("chicken_meat")])


func _test_pending_gate() -> void:
	_fresh()
	var ids := _add_sheep(1)
	var aid := String(ids[0])
	for a in AnimalManager.animals:
		if String((a as Dictionary).get("id", "")) == aid:
			(a as Dictionary)["pending"] = 2
	var res := SlaughterService.enqueue(aid)
	_check("有未收产物不能送宰", not bool(res.get("ok", false))
		and String(res.get("reason", "")) == "pending_uncollected", String(res.get("reason", "")))


func _test_serialize_roundtrip() -> void:
	_fresh()
	SlaughterService.daily_limit_cp = 2   # 临时压低额度，只处理一只
	var ids := _add_sheep(4)
	for i in ids:
		SlaughterService.enqueue(String(i))
	SlaughterService.run_once(_house())   # 只处理 1 只，剩 3 只留在队列
	var snap := SlaughterService.serialize()
	SlaughterService.reset_new_game()
	_check("重置清空队列", SlaughterService.queue.size() == 0)
	SlaughterService.deserialize(snap)
	_check("存档恢复队列", SlaughterService.queue.size() == 3, str(SlaughterService.queue.size()))
	_check("存档恢复当日额度", int(SlaughterService.serialize().get("processed_cp", 0)) == 2,
		str(SlaughterService.serialize().get("processed_cp", 0)))
	SlaughterService.daily_limit_cp = 12
	_check("存档恢复累计处理数", int(SlaughterService.serialize().get("total_processed", 0)) == 1,
		str(SlaughterService.serialize().get("total_processed", 0)))