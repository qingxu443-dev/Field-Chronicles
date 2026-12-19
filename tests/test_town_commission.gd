extends Node
## v1.61.0 周常模板池：模板组轮换 / 确定性抽物品 / 期限与过期 / 对话接取 /
## 交付与奖励 / 存档往返 / 旧模板实例仍按过期处理
## 运行：godot --headless --path <project> res://tests/test_town_commission.tscn

const GROUP_ELEANOR := "eleanor_weekly"
const GROUP_MILES := "miles_weekly"
const GROUP_THOMAS := "thomas_weekly"

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 周期居民委托测试（v1.61.0 模板池）========")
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
	NpcManager.ensure_loaded()


func _at_day(day: int) -> void:
	TimeManager.day_index = day
	TimeManager.day = day + 1
	TimeManager.world_minutes_total = day * 1440 + 9 * 60
	TimeManager.total_minutes = 9 * 60


func _gid(group: String, day: int) -> String:
	TimeManager.day_index = day
	return NpcManager.cycle_group_instance_id(group)


func _test_templates() -> void:
	print("[T1] 模板与模板组装载")
	var tpl: Dictionary = NpcManager.commission_defs.get("plaza_supplies", {})
	_check("plaza_supplies 模板存在", not tpl.is_empty())
	_check("归属埃莉诺", String(tpl.get("npc", "")) == "eleanor_whitaker")
	_check("周期 7 天", int(tpl.get("period_days", 0)) == 7)
	_check("期限 5 天", int(tpl.get("duration_days", 0)) == 5)
	_check("模板有物品池", (tpl.get("pool", []) as Array).size() >= 3)
	_check("有兜底物品", String(tpl.get("fallback", "")) == "timber")
	var g: Dictionary = NpcManager.commission_groups.get(GROUP_ELEANOR, {})
	_check("埃莉诺周常组存在", not g.is_empty())
	_check("组里有 4 个模板", (g.get("templates", []) as Array).size() == 4)
	_check("三名常驻各有一个组",
		NpcManager.commission_groups.has(GROUP_MILES) and NpcManager.commission_groups.has(GROUP_THOMAS))
	var def := NpcManager.quest_def(_gid(GROUP_ELEANOR, 7))
	var deliver: Dictionary = def.get("deliver", {})
	_check("第 1 期解析出单一交付物", deliver.size() == 1, str(deliver))
	var iid := String(deliver.keys()[0]) if not deliver.is_empty() else ""
	_check("交付物是已注册物品", iid != "" and not InventoryManager.get_def(iid).is_empty(), iid)
	_check("数量在合理区间", int(deliver.get(iid, 0)) >= 1 and int(deliver.get(iid, 0)) <= 20)
	_check("奖励按单价×数量+工钱算出来", int(def.get("reward_money", 0)) > 0)
	_check("文案占位符已替换", String(def.get("desc", "")).find("{item}") < 0
		and String(def.get("desc", "")).find("{count}") < 0)
	_check("实例标了模板与组", String(def.get("template_id", "")) != "" and String(def.get("group", "")) == GROUP_ELEANOR)


func _test_cycle_resolution() -> void:
	print("[T2] 周期实例解析与状态")
	_fresh()
	var gid0 := _gid(GROUP_ELEANOR, 0)
	_check("day0 解析为第 0 期", NpcManager.resolve_quest_ref("cycle_group:%s" % GROUP_ELEANOR) == gid0, gid0)
	_check("非 cycle 引用原样返回", NpcManager.resolve_quest_ref("town_eleanor_bread") == "town_eleanor_bread")
	_check("day0 可接", NpcManager.quest_state_of(gid0) == NpcManager.QUEST_AVAILABLE)
	_at_day(4)
	_check("day4 仍可接", NpcManager.quest_state_of(gid0) == NpcManager.QUEST_AVAILABLE)
	_at_day(5)
	_check("day5 当期实例已过期", NpcManager.quest_state_of(gid0) == NpcManager.QUEST_EXPIRED,
		NpcManager.quest_state_of(gid0))
	_at_day(7)
	var gid1 := NpcManager.cycle_group_instance_id(GROUP_ELEANOR)
	_check("day7 切到第 1 期", NpcManager.resolve_quest_ref("cycle_group:%s" % GROUP_ELEANOR) == gid1, gid1)
	_check("day7 新期可接", NpcManager.quest_state_of(gid1) == NpcManager.QUEST_AVAILABLE)
	var def := NpcManager.quest_def(gid1)
	_check("新期 deadline 为 day11", int(def.get("deadline_day", -1)) == 11, str(def.get("deadline_day")))
	_check("新期 start_day 为 day7", int(def.get("start_day", -1)) == 7)
	_check("实例 kind 为 town_cycle", String(def.get("kind", "")) == "town_cycle")
	_check("未知组不解析", NpcManager.quest_def("cycle_g_no_such_1").is_empty())
	_check("未知模板不解析", NpcManager.quest_def("cycle_no_such_0").is_empty())
	# 同一期重复解析必须完全一致（读档不换单）
	var again := NpcManager.quest_def(gid1)
	_check("同期解析稳定", str(def.get("deliver", {})) == str(again.get("deliver", {}))
		and int(def.get("reward_money", 0)) == int(again.get("reward_money", 0)))


func _test_dialogue_accept() -> void:
	print("[T3] 对话接取周期委托")
	_fresh()
	_at_day(8)
	var est: Dictionary = NpcManager._ensure_state("eleanor_whitaker")
	(est.get("completed", []) as Array).clear()
	var first_pick := NpcManager.pick_dialogue("eleanor_whitaker")
	_check("首访未完成时不刷周期 offer", String((first_pick as Dictionary).get("id", "")) != "eleanor_plaza_offer",
		String((first_pick as Dictionary).get("id", "")))
	(est.get("completed", []) as Array).append("eleanor_first_visit")
	var picked := NpcManager.pick_dialogue("eleanor_whitaker")
	_check("首访后选到周期委托 offer", String((picked as Dictionary).get("id", "")) == "eleanor_plaza_offer",
		String((picked as Dictionary).get("id", "")))
	var offer_lines := NpcManager._dialogue_lines(picked)
	_check("offer 文案里没有未替换占位符", offer_lines.size() > 0
		and String(offer_lines[0]).find("{") < 0, str(offer_lines))
	var gid := _gid(GROUP_ELEANOR, 8)
	NpcManager.pending = {"npc_id": "eleanor_whitaker", "dialogue_id": "eleanor_plaza_offer",
		"choices": picked.get("choices", []), "repeat": String(picked.get("repeat", "always"))}
	var res := NpcManager.choose("eleanor_whitaker", 0)
	_check("选择接受成功", bool(res.get("ok", false)), str(res))
	_check("状态变 ACCEPTED", NpcManager.quest_state_of(gid) == NpcManager.QUEST_ACCEPTED,
		NpcManager.quest_state_of(gid))
	NpcManager.pending = {}
	var again := NpcManager.accept_quest(gid)
	_check("重复接受被拒 QUEST_TAKEN", not bool(again.get("ok", true)) and String(again.get("code", "")) == "QUEST_TAKEN",
		str(again))
	var nudge := NpcManager.pick_dialogue("eleanor_whitaker")
	_check("接取后播催促对话", String((nudge as Dictionary).get("id", "")) == "eleanor_plaza_nudge",
		String((nudge as Dictionary).get("id", "")))
	var nudge_lines := NpcManager._dialogue_lines(nudge)
	_check("催促文案已替换占位符", nudge_lines.size() > 0 and String(nudge_lines[0]).find("{") < 0,
		str(nudge_lines))


func _test_deliver_flow() -> void:
	print("[T4] 交付、奖励与防重复")
	_fresh()
	_at_day(8)
	var gid := _gid(GROUP_ELEANOR, 8)
	var def := NpcManager.quest_def(gid)
	var deliver: Dictionary = def.get("deliver", {})
	var iid := String(deliver.keys()[0])
	var need := int(deliver[iid])
	var reward := int(def.get("reward_money", 0))
	var rel := int(def.get("reward_rel", 0))
	var acc := NpcManager.accept_quest(gid)
	_check("直接接取成功", bool(acc.get("ok", false)), str(acc))
	var money0 := int(EconomyManager.money)
	var rel0 := NpcManager.relationship_score("eleanor_whitaker")
	var short_res := NpcManager.deliver_quest(gid)
	_check("没货交付被拒 QUEST_SHORT",
		not bool(short_res.get("ok", true)) and String(short_res.get("code", "")) == "QUEST_SHORT", str(short_res))
	_check("失败不扣钱", int(EconomyManager.money) == money0)
	_check("失败不加好感", NpcManager.relationship_score("eleanor_whitaker") == rel0)
	_check("失败不改状态", NpcManager.quest_state_of(gid) == NpcManager.QUEST_ACCEPTED)
	InventoryManager.add_item(iid, need + 2)
	_check("备齐后 ready", NpcManager.quest_ready(gid))
	var dels := NpcManager.deliverable_quests("eleanor_whitaker")
	var found := false
	for raw in dels:
		if String((raw as Dictionary).get("id", "")) == gid:
			found = true
	_check("deliverable_quests 列出周期委托", found, str(dels))
	var done := NpcManager.deliver_quest(gid)
	_check("交付成功", bool(done.get("ok", false)), str(done))
	_check("状态 COMPLETED", NpcManager.quest_state_of(gid) == NpcManager.QUEST_COMPLETED)
	_check("金币按本期奖励增加", int(EconomyManager.money) == money0 + reward,
		"%d -> %d, reward %d" % [money0, int(EconomyManager.money), reward])
	var left := int(InventoryManager.get_count(iid))
	_check("只扣需求数量，剩 2", left == 2, str(left))
	_check("好感按本期好感增加", NpcManager.relationship_score("eleanor_whitaker") == mini(100, rel0 + rel),
		str(NpcManager.relationship_score("eleanor_whitaker")))
	var dup := NpcManager.deliver_quest(gid)
	_check("重复交付被拒 QUEST_DONE",
		not bool(dup.get("ok", true)) and String(dup.get("code", "")) == "QUEST_DONE", str(dup))
	_check("重复交付不发钱", int(EconomyManager.money) == money0 + reward)
	_check("重复交付不扣料", int(InventoryManager.get_count(iid)) == 2)


func _test_expiry_flow() -> void:
	print("[T5] 跨期过期：已接委托被标 EXPIRED")
	_fresh()
	_at_day(8)
	var gid := _gid(GROUP_ELEANOR, 8)
	var acc := NpcManager.accept_quest(gid)
	_check("day8 接第 1 期成功", bool(acc.get("ok", false)), str(acc))
	_at_day(12)
	NpcManager._on_day_started(12)
	_check("day12 跨过 deadline(11) 标 EXPIRED",
		NpcManager.quest_state_of(gid) == NpcManager.QUEST_EXPIRED,
		NpcManager.quest_state_of(gid))
	_check("过期后 quest_ready 为 false", not NpcManager.quest_ready(gid))
	var retry := NpcManager.accept_quest(gid)
	_check("过期实例不能重接", not bool(retry.get("ok", true)) and String(retry.get("code", "")) == "QUEST_EXPIRED",
		str(retry))
	_check("day12 仍是第 1 期", NpcManager.resolve_quest_ref("cycle_group:%s" % GROUP_ELEANOR) == gid)
	_at_day(14)
	var gid2 := NpcManager.cycle_group_instance_id(GROUP_ELEANOR)
	_check("day14 第 2 期可接", NpcManager.quest_state_of(gid2) == NpcManager.QUEST_AVAILABLE)


func _test_expired_cannot_deliver() -> void:
	print("[T6] 过期后不能交付、不扣物品不发奖")
	_fresh()
	_at_day(8)
	var gid := _gid(GROUP_ELEANOR, 8)
	var def := NpcManager.quest_def(gid)
	var deliver: Dictionary = def.get("deliver", {})
	var iid := String(deliver.keys()[0])
	var need := int(deliver[iid])
	NpcManager.accept_quest(gid)
	InventoryManager.add_item(iid, need)
	_at_day(12)
	NpcManager._on_day_started(12)
	var money0 := int(EconomyManager.money)
	var rel0 := NpcManager.relationship_score("eleanor_whitaker")
	var res := NpcManager.deliver_quest(gid)
	_check("过期交付被拒 QUEST_EXPIRED",
		not bool(res.get("ok", true)) and String(res.get("code", "")) == "QUEST_EXPIRED", str(res))
	_check("过期交付不扣物品", int(InventoryManager.get_count(iid)) == need)
	_check("过期交付不发钱", int(EconomyManager.money) == money0)
	_check("过期交付不加好感", NpcManager.relationship_score("eleanor_whitaker") == rel0)
	_check("状态保持 EXPIRED", NpcManager.quest_state_of(gid) == NpcManager.QUEST_EXPIRED)


func _test_save_roundtrip() -> void:
	print("[T7] 存档往返")
	_fresh()
	_at_day(8)
	var gid := _gid(GROUP_ELEANOR, 8)
	var def := NpcManager.quest_def(gid)
	var deliver: Dictionary = def.get("deliver", {})
	var iid := String(deliver.keys()[0])
	var need := int(deliver[iid])
	NpcManager.accept_quest(gid)
	var snap := NpcManager.serialize()
	NpcManager.reset_new_game()
	NpcManager.deserialize(snap)
	_check("读档后仍是 ACCEPTED", NpcManager.quest_state_of(gid) == NpcManager.QUEST_ACCEPTED)
	var def2 := NpcManager.quest_def(gid)
	_check("读档后需求不变", str(def2.get("deliver", {})) == str(deliver))
	InventoryManager.add_item(iid, need)
	_check("读档后可交付", NpcManager.quest_ready(gid))
	var done := NpcManager.deliver_quest(gid)
	_check("读档后交付成功", bool(done.get("ok", false)), str(done))
	var snap2 := NpcManager.serialize()
	NpcManager.reset_new_game()
	NpcManager.deserialize(snap2)
	_check("读档保留 COMPLETED", NpcManager.quest_state_of(gid) == NpcManager.QUEST_COMPLETED)


func _test_old_cycle_rejected() -> void:
	print("[T8] 旧周期实例按过期处理")
	_fresh()
	_at_day(14)
	_check("day14 第 0 期旧实例过期", NpcManager.quest_state_of("cycle_plaza_supplies_0") == NpcManager.QUEST_EXPIRED)
	_check("day14 第 1 期旧实例过期", NpcManager.quest_state_of("cycle_plaza_supplies_1") == NpcManager.QUEST_EXPIRED)
	var old_res := NpcManager.accept_quest("cycle_plaza_supplies_0")
	_check("旧实例接取被拒",
		not bool(old_res.get("ok", true)) and String(old_res.get("code", "")) == "QUEST_EXPIRED", str(old_res))
	_check("普通城镇委托仍然存在", not NpcManager.quest_def("town_eleanor_bread").is_empty())