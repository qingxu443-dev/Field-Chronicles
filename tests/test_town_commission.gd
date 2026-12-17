extends Node
## v1.27.0 04 号规格二期：周期性居民委托模板 / 期限与过期 / 接取与交付 /
## 对话入口 / 存档往返 / 旧周期不可重接
## 运行：godot --headless --path <project> res://tests/test_town_commission.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 周期居民委托测试（v1.27.0）========")
	TimeManager.running = false
	_fresh()
	_test_templates()
	_test_cycle_resolution()
	_test_dialogue_accept()
	_test_deliver_flow()
	_test_expiry_flow()
	_test_expired_cannot_deliver()
	_test_save_roundtrip()
	_test_old_cycle_rejected()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 周期委托通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 1
	TimeManager.year = 1
	TimeManager.total_minutes = 9 * 60
	TimeManager.world_minutes_total = 9 * 60
	EconomyManager.reset()
	EconomyManager.money = 500
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	NpcManager.reset_new_game()
	# ensure_loaded 之后才能往 completed 里塞首访标记
	NpcManager.ensure_loaded()


func _at_day(day: int) -> void:
	TimeManager.day_index = day
	TimeManager.day = day + 1
	TimeManager.world_minutes_total = day * 1440 + 9 * 60
	TimeManager.total_minutes = 9 * 60


func _test_templates() -> void:
	print("[T1] 模板装载")
	var tpl: Dictionary = NpcManager.commission_defs.get("plaza_supplies", {})
	_check("plaza_supplies 模板存在", not tpl.is_empty())
	_check("归属埃莉诺", String(tpl.get("npc", "")) == "eleanor_whitaker")
	_check("周期 7 天", int(tpl.get("period_days", 0)) == 7)
	_check("期限 5 天", int(tpl.get("duration_days", 0)) == 5)
	_check("奖励金币 90", int(tpl.get("reward_money", 0)) == 90)
	_check("奖励好感 6", int(tpl.get("reward_rel", 0)) == 6)
	var deliver: Dictionary = tpl.get("deliver", {})
	_check("交付物只有木材", deliver.size() == 1 and deliver.has("timber"), str(deliver))
	_check("木材数量 8", int(deliver.get("timber", 0)) == 8)
	_check("木材是已注册物品", not InventoryManager.get_def("timber").is_empty())
	_check("模板发布者有定义", NpcManager.has_npc(String(tpl.get("npc", ""))))


func _test_cycle_resolution() -> void:
	print("[T2] 周期实例解析与状态")
	_fresh()
	_check("day0 解析为第 0 期", NpcManager.resolve_quest_ref("cycle:plaza_supplies") == "cycle_plaza_supplies_0",
		NpcManager.resolve_quest_ref("cycle:plaza_supplies"))
	_check("非 cycle 引用原样返回", NpcManager.resolve_quest_ref("town_eleanor_bread") == "town_eleanor_bread")
	_check("day0 可接", NpcManager.quest_state_of("cycle_plaza_supplies_0") == NpcManager.QUEST_AVAILABLE)
	_at_day(4)
	_check("day4 仍可接", NpcManager.quest_state_of("cycle_plaza_supplies_0") == NpcManager.QUEST_AVAILABLE)
	_at_day(5)
	_check("day5 当期实例已过期", NpcManager.quest_state_of("cycle_plaza_supplies_0") == NpcManager.QUEST_EXPIRED,
		NpcManager.quest_state_of("cycle_plaza_supplies_0"))
	_at_day(7)
	_check("day7 切到第 1 期", NpcManager.resolve_quest_ref("cycle:plaza_supplies") == "cycle_plaza_supplies_1")
	_check("day7 新期可接", NpcManager.quest_state_of("cycle_plaza_supplies_1") == NpcManager.QUEST_AVAILABLE)
	var def := NpcManager.quest_def("cycle_plaza_supplies_1")
	_check("新期 deadline 为 day11", int(def.get("deadline_day", -1)) == 11, str(def.get("deadline_day")))
	_check("新期 start_day 为 day7", int(def.get("start_day", -1)) == 7)
	_check("实例 kind 为 town_cycle", String(def.get("kind", "")) == "town_cycle")
	_check("未知模板不解析", NpcManager.quest_def("cycle_no_such_0").is_empty())


func _test_dialogue_accept() -> void:
	print("[T3] 对话接取周期委托")
	_fresh()
	_at_day(8)
	# 首次到访前不该刷出周期 offer
	var est: Dictionary = NpcManager._ensure_state("eleanor_whitaker")
	(est.get("completed", []) as Array).clear()
	var first_pick := NpcManager.pick_dialogue("eleanor_whitaker")
	_check("首访未完成时不刷周期 offer", String((first_pick as Dictionary).get("id", "")) != "eleanor_plaza_offer",
		String((first_pick as Dictionary).get("id", "")))
	# 标记首访完成后，周期 offer（106）应优先于普通面包委托（104）
	(est.get("completed", []) as Array).append("eleanor_first_visit")
	var picked := NpcManager.pick_dialogue("eleanor_whitaker")
	_check("首访后选到周期委托 offer", String((picked as Dictionary).get("id", "")) == "eleanor_plaza_offer",
		String((picked as Dictionary).get("id", "")))
	_check("period offer 带接受选项", (picked as Dictionary).get("choices", []).size() >= 1)
	NpcManager.pending = {"npc_id": "eleanor_whitaker", "dialogue_id": "eleanor_plaza_offer", "choices": picked.get("choices", []), "repeat": String(picked.get("repeat", "always"))}
	var res := NpcManager.choose("eleanor_whitaker", 0)
	_check("选择接受成功", bool(res.get("ok", false)), str(res))
	_check("状态变 ACCEPTED", NpcManager.quest_state_of("cycle_plaza_supplies_1") == NpcManager.QUEST_ACCEPTED,
		NpcManager.quest_state_of("cycle_plaza_supplies_1"))
	NpcManager.pending = {}
	var again := NpcManager.accept_quest("cycle_plaza_supplies_1")
	_check("重复接受被拒 QUEST_TAKEN", not bool(again.get("ok", true)) and String(again.get("code", "")) == "QUEST_TAKEN",
		str(again))
	# 接取后对话切到催促
	var nudge := NpcManager.pick_dialogue("eleanor_whitaker")
	_check("接取后播催促对话", String((nudge as Dictionary).get("id", "")) == "eleanor_plaza_nudge",
		String((nudge as Dictionary).get("id", "")))


func _test_deliver_flow() -> void:
	print("[T4] 交付、奖励与防重复")
	_fresh()
	_at_day(8)
	# 直接接取
	var acc := NpcManager.accept_quest("cycle_plaza_supplies_1")
	_check("直接接取成功", bool(acc.get("ok", false)), str(acc))
	var money0 := int(EconomyManager.money)
	var rel0 := NpcManager.relationship_score("eleanor_whitaker")
	var short_res := NpcManager.deliver_quest("cycle_plaza_supplies_1")
	_check("没木头交付被拒 QUEST_SHORT", not bool(short_res.get("ok", true)) and String(short_res.get("code", "")) == "QUEST_SHORT",
		str(short_res))
	_check("失败不扣钱", int(EconomyManager.money) == money0)
	_check("失败不加好感", NpcManager.relationship_score("eleanor_whitaker") == rel0)
	_check("失败不改状态", NpcManager.quest_state_of("cycle_plaza_supplies_1") == NpcManager.QUEST_ACCEPTED)
	InventoryManager.add_item("timber", 10)
	_check("放够木头后 ready", NpcManager.quest_ready("cycle_plaza_supplies_1"))
	var dels := NpcManager.deliverable_quests("eleanor_whitaker")
	var found := false
	for d in dels:
		if String((d as Dictionary).get("id", "")) == "cycle_plaza_supplies_1":
			found = true
	_check("deliverable_quests 列出周期委托", found, str(dels))
	var done := NpcManager.deliver_quest("cycle_plaza_supplies_1")
	_check("交付成功", bool(done.get("ok", false)), str(done))
	_check("状态 COMPLETED", NpcManager.quest_state_of("cycle_plaza_supplies_1") == NpcManager.QUEST_COMPLETED)
	_check("金币 +90", int(EconomyManager.money) == money0 + 90, str(EconomyManager.money))
	# 只扣 8 份，剩 2 份
	var left := int(InventoryManager.get_count("timber"))
	_check("木材扣 8 剩 2", left == 2, str(left))
	_check("好感 +6（或到上限）",
		NpcManager.relationship_score("eleanor_whitaker") == mini(100, rel0 + 6),
		str(NpcManager.relationship_score("eleanor_whitaker")))
	var dup := NpcManager.deliver_quest("cycle_plaza_supplies_1")
	_check("重复交付被拒 QUEST_DONE", not bool(dup.get("ok", true)) and String(dup.get("code", "")) == "QUEST_DONE",
		str(dup))
	_check("重复交付不发钱", int(EconomyManager.money) == money0 + 90)
	_check("重复交付不扣料", int(InventoryManager.get_count("timber")) == 2)


func _test_expiry_flow() -> void:
	print("[T5] 跨期过期：已接委托被标 EXPIRED")
	_fresh()
	_at_day(8)
	var acc := NpcManager.accept_quest("cycle_plaza_supplies_1")
	_check("day8 接第 1 期成功", bool(acc.get("ok", false)), str(acc))
	_at_day(12)
	NpcManager._on_day_started(12)
	_check("day12 跨过 deadline(11) 标 EXPIRED",
		NpcManager.quest_state_of("cycle_plaza_supplies_1") == NpcManager.QUEST_EXPIRED,
		NpcManager.quest_state_of("cycle_plaza_supplies_1"))
	_check("过期后 quest_ready 为 false", not NpcManager.quest_ready("cycle_plaza_supplies_1"))
	var retry := NpcManager.accept_quest("cycle_plaza_supplies_1")
	_check("过期实例不能重接", not bool(retry.get("ok", true)) and String(retry.get("code", "")) == "QUEST_EXPIRED",
		str(retry))
	# 新一期已可接
	_check("day12 属于第 1 期？(12/7=1)", NpcManager.resolve_quest_ref("cycle:plaza_supplies") == "cycle_plaza_supplies_1")
	_at_day(14)
	_check("day14 第 2 期可接", NpcManager.quest_state_of("cycle_plaza_supplies_2") == NpcManager.QUEST_AVAILABLE)


func _test_expired_cannot_deliver() -> void:
	print("[T6] 过期后不能交付、不扣物品不发奖")
	_fresh()
	_at_day(8)
	NpcManager.accept_quest("cycle_plaza_supplies_1")
	InventoryManager.add_item("timber", 8)
	_at_day(12)
	NpcManager._on_day_started(12)
	var money0 := int(EconomyManager.money)
	var rel0 := NpcManager.relationship_score("eleanor_whitaker")
	var res := NpcManager.deliver_quest("cycle_plaza_supplies_1")
	_check("过期交付被拒 QUEST_EXPIRED", not bool(res.get("ok", true)) and String(res.get("code", "")) == "QUEST_EXPIRED",
		str(res))
	_check("过期交付不扣木材", int(InventoryManager.get_count("timber")) == 8)
	_check("过期交付不发钱", int(EconomyManager.money) == money0)
	_check("过期交付不加好感", NpcManager.relationship_score("eleanor_whitaker") == rel0)
	_check("状态保持 EXPIRED", NpcManager.quest_state_of("cycle_plaza_supplies_1") == NpcManager.QUEST_EXPIRED)


func _test_save_roundtrip() -> void:
	print("[T7] 存档往返")
	_fresh()
	_at_day(8)
	NpcManager.accept_quest("cycle_plaza_supplies_1")
	var snap := NpcManager.serialize()
	NpcManager.reset_new_game()
	NpcManager.deserialize(snap)
	_check("读档后仍是 ACCEPTED", NpcManager.quest_state_of("cycle_plaza_supplies_1") == NpcManager.QUEST_ACCEPTED)
	InventoryManager.add_item("timber", 8)
	_check("读档后可交付", NpcManager.quest_ready("cycle_plaza_supplies_1"))
	var done := NpcManager.deliver_quest("cycle_plaza_supplies_1")
	_check("读档后交付成功", bool(done.get("ok", false)), str(done))
	var snap2 := NpcManager.serialize()
	NpcManager.reset_new_game()
	NpcManager.deserialize(snap2)
	_check("读档保留 COMPLETED", NpcManager.quest_state_of("cycle_plaza_supplies_1") == NpcManager.QUEST_COMPLETED)


func _test_old_cycle_rejected() -> void:
	print("[T8] 旧周期实例按过期处理")
	_fresh()
	_at_day(14)
	_check("day14 第 0 期旧实例过期", NpcManager.quest_state_of("cycle_plaza_supplies_0") == NpcManager.QUEST_EXPIRED)
	_check("day14 第 1 期旧实例过期", NpcManager.quest_state_of("cycle_plaza_supplies_1") == NpcManager.QUEST_EXPIRED)
	var old_res := NpcManager.accept_quest("cycle_plaza_supplies_0")
	_check("旧实例接取被拒", not bool(old_res.get("ok", true)) and String(old_res.get("code", "")) == "QUEST_EXPIRED",
		str(old_res))
	_check("普通城镇委托仍然存在", not NpcManager.quest_def("town_eleanor_bread").is_empty())
