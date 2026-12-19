extends Node
## v1.61.0 周常模板池扩展测试：三名 NPC 的模板组轮换 / 对话门控与优先级 /
## 接取交付 / 过期反馈 / 存档往返 / 公告栏与委托面板展示
## 运行：godot --headless --path <project> res://tests/test_town_commission_wave2.tscn

const GROUPS := {
	"eleanor_weekly": {"npc": "eleanor_whitaker", "offer": "eleanor_plaza_offer",
		"nudge": "eleanor_plaza_nudge", "done": "eleanor_plaza_done",
		"expired": "eleanor_plaza_expired", "intro": "eleanor_first_visit"},
	"miles_weekly": {"npc": "miles_harper", "offer": "miles_shed_offer",
		"nudge": "miles_shed_nudge", "done": "miles_shed_done",
		"expired": "miles_shed_expired", "intro": "miles_hint"},
	"thomas_weekly": {"npc": "thomas_bennett", "offer": "bennett_eggs_offer",
		"nudge": "bennett_eggs_nudge", "done": "bennett_eggs_done",
		"expired": "bennett_eggs_expired", "intro": "bennett_welcome"},
}
const STATIC_TOWN_QUESTS := ["town_eleanor_bread", "town_bennett_jam", "town_bennett_tofu", "town_miles_sauerkraut"]

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 周常居民委托扩展测试（v1.61.0 模板池）========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	_fresh()
	_test_templates()
	_test_cycle_resolution()
	_test_current_summary()
	_test_dialogue_gates()
	_test_accept_and_deliver()
	_test_expiry_feedback()
	_test_save_roundtrip()
	await _test_ui_texts()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 周常委托扩展通过 %d / 失败 %d ========" % [passed, failed])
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
	_at_day(0)
	EconomyManager.reset()
	EconomyManager.money = 500
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	SaveManager.start_new_game()
	NpcManager.reset_new_game()
	NpcManager.ensure_loaded()


func _at_day(day: int) -> void:
	TimeManager.day_index = day
	TimeManager.day = day + 1
	TimeManager.world_minutes_total = day * 1440 + 9 * 60
	TimeManager.total_minutes = 9 * 60


func _gid(group: String, day: int = -1) -> String:
	if day >= 0:
		_at_day(day)
	return NpcManager.cycle_group_instance_id(group)


func _mark_static_quests_done() -> void:
	NpcManager.ensure_loaded()
	for qid in STATIC_TOWN_QUESTS:
		NpcManager.quest_state[qid] = {"state": NpcManager.QUEST_COMPLETED,
			"accepted_at": -100, "completed_at": -50, "baseline": {}}


func _done_arr(npc_id: String) -> Array:
	return NpcManager._ensure_state(npc_id).get("completed", []) as Array


func _mark_intros() -> void:
	for gid in GROUPS.keys():
		var g: Dictionary = GROUPS[gid]
		var arr := _done_arr(String(g["npc"]))
		if not arr.has(String(g["intro"])):
			arr.append(String(g["intro"]))


func _pick_id(npc_id: String) -> String:
	return String(NpcManager.pick_dialogue(npc_id).get("id", ""))


func _choose_pending(npc_id: String) -> Dictionary:
	var d := NpcManager.pick_dialogue(npc_id)
	NpcManager.pending = {"npc_id": npc_id, "dialogue_id": String(d.get("id", "")),
		"choices": d.get("choices", []), "repeat": String(d.get("repeat", "always"))}
	return NpcManager.choose(npc_id, 0)


func _test_templates() -> void:
	print("[W1] 模板组表")
	var groups: Dictionary = NpcManager.commission_groups
	_check("模板组共 3 个", groups.size() == 3, str(groups.keys()))
	_check("周期模板共 12 条", NpcManager.commission_defs.size() == 12, str(NpcManager.commission_defs.size()))
	var npc_seen := {}
	var title_seen := {}
	for gid in GROUPS.keys():
		var g: Dictionary = groups.get(gid, {})
		_check("组 %s 存在" % gid, not g.is_empty())
		if g.is_empty():
			continue
		var ids: Array = g.get("templates", [])
		_check("组 %s 有 4 个模板" % gid, ids.size() == 4, str(ids.size()))
		_check("组 %s 归属正确" % gid, String(g.get("npc", "")) == String((GROUPS[gid] as Dictionary)["npc"]))
		for tpl_id in ids:
			var tpl: Dictionary = NpcManager.commission_defs.get(String(tpl_id), {})
			_check("模板 %s 存在" % tpl_id, not tpl.is_empty())
			if tpl.is_empty():
				continue
			_check("%s 周期 7 天" % tpl_id, int(tpl.get("period_days", 0)) == 7)
			_check("%s 期限 5 天" % tpl_id, int(tpl.get("duration_days", 0)) == 5)
			_check("%s 有物品池" % tpl_id, (tpl.get("pool", []) as Array).size() >= 2)
			_check("%s 标题/描述/提示齐全" % tpl_id, String(tpl.get("title", "")) != ""
				and String(tpl.get("desc", "")) != "" and String(tpl.get("hint", "")) != "")
			_check("%s kind=town_cycle" % tpl_id, String(tpl.get("kind", "")) == "town_cycle")
			var fb := String(tpl.get("fallback", ""))
			var has_fb := false
			for raw in tpl.get("pool", []):
				if String((raw as Dictionary).get("id", "")) == fb:
					has_fb = true
			_check("%s 兜底物品在池内" % tpl_id, has_fb, fb)
			npc_seen[String(tpl.get("npc", ""))] = true
			title_seen[String(tpl.get("title", ""))] = true
	_check("模板覆盖三名不同 NPC", npc_seen.size() == 3, str(npc_seen))
	_check("12 条标题互不相同", title_seen.size() == 12, str(title_seen))


func _test_cycle_resolution() -> void:
	print("[W2] 周期实例解析")
	_fresh()
	for gid in GROUPS.keys():
		var ref := "cycle_group:%s" % gid
		_check("%s day0 解析第 0 期" % gid, NpcManager.resolve_quest_ref(ref) == "cycle_g_%s_0" % gid,
			NpcManager.resolve_quest_ref(ref))
		_check("%s day0 可接" % gid, NpcManager.quest_state_of("cycle_g_%s_0" % gid) == NpcManager.QUEST_AVAILABLE)
	_at_day(4)
	for gid in GROUPS.keys():
		_check("%s day4 仍可接" % gid, NpcManager.quest_state_of("cycle_g_%s_0" % gid) == NpcManager.QUEST_AVAILABLE)
	_at_day(5)
	for gid in GROUPS.keys():
		_check("%s day5 当期过期" % gid, NpcManager.quest_state_of("cycle_g_%s_0" % gid) == NpcManager.QUEST_EXPIRED)
	_at_day(7)
	for gid in GROUPS.keys():
		_check("%s day7 切到第 1 期" % gid, NpcManager.resolve_quest_ref("cycle_group:%s" % gid) == "cycle_g_%s_1" % gid)
		_check("%s day7 新期可接" % gid, NpcManager.quest_state_of("cycle_g_%s_1" % gid) == NpcManager.QUEST_AVAILABLE)
		var def := NpcManager.quest_def("cycle_g_%s_1" % gid)
		_check("%s 新期 deadline=11" % gid, int(def.get("deadline_day", -1)) == 11, str(def.get("deadline_day")))
		_check("%s 新期 start=7" % gid, int(def.get("start_day", -1)) == 7)
		_check("%s 新期 kind" % gid, String(def.get("kind", "")) == "town_cycle")
	_check("未知组不解析", NpcManager.quest_def("cycle_g_unknown_0").is_empty())


func _test_current_summary() -> void:
	print("[W3] 当期汇总与交付文本")
	_fresh()
	_at_day(1)
	var rows: Array = NpcManager.cycle_quests_current()
	_check("汇总返回 3 条", rows.size() == 3, str(rows.size()))
	var by_group := {}
	for r in rows:
		by_group[String((r as Dictionary).get("group", ""))] = r
	for gid in GROUPS.keys():
		_check("%s 在汇总里" % gid, by_group.has(gid))
		if not by_group.has(gid):
			continue
		var q: Dictionary = by_group[gid]
		var def := NpcManager.quest_def(String(q.get("id", "")))
		var deliver: Dictionary = def.get("deliver", {})
		var iid := String(deliver.keys()[0]) if not deliver.is_empty() else ""
		var cnt := int(deliver.get(iid, 0))
		_check("%s 汇总状态可接" % gid, String(q.get("state", "")) == NpcManager.QUEST_AVAILABLE)
		_check("%s 汇总带发布者名" % gid, String(q.get("npc_name", "")) != "")
		_check("%s 汇总交付文本匹配本期" % gid,
			String(q.get("deliver_text", "")).contains(InventoryManager.item_name(iid))
			and String(q.get("deliver_text", "")).contains("×%d" % cnt), String(q.get("deliver_text", "")))
		_check("%s 汇总奖励与期限" % gid,
			int(q.get("reward_money", 0)) == int(def.get("reward_money", -1)) and int(q.get("deadline_day", -1)) == 4)
		_check("%s 汇总 ready=false" % gid, not bool(q.get("ready", true)))
		_check("%s 汇总带模板 id" % gid, String(q.get("template_id", "")) != "")


func _test_dialogue_gates() -> void:
	print("[W4] 对话门控与优先级")
	_fresh()
	_at_day(1)
	_check("埃莉诺首访前仍先弹面包委托", _pick_id("eleanor_whitaker") == "eleanor_bread_offer",
		_pick_id("eleanor_whitaker"))
	_check("托马斯未招呼前仍先弹果酱委托", _pick_id("thomas_bennett") == "bennett_jam_offer",
		_pick_id("thomas_bennett"))
	_check("迈尔斯未聊过行情前不弹周期 offer", _pick_id("miles_harper") != "miles_shed_offer",
		_pick_id("miles_harper"))
	_mark_static_quests_done()
	_mark_intros()
	for gid in GROUPS.keys():
		var g: Dictionary = GROUPS[gid]
		var npc_id := String(g["npc"])
		_check("%s 开场后选到周期 offer" % gid, _pick_id(npc_id) == String(g["offer"]), _pick_id(npc_id))
		var offer := NpcManager.pick_dialogue(npc_id)
		var dlines := NpcManager._dialogue_lines(offer)
		_check("%s offer 文案无未替换占位符" % gid, dlines.is_empty() or String(dlines[0]).find("{") < 0,
			str(dlines))
		var res := _choose_pending(npc_id)
		_check("%s 对话接受成功" % gid, bool(res.get("ok", false)), str(res))
		var qid := "cycle_g_%s_0" % gid
		_check("%s 接取后 ACCEPTED" % gid, NpcManager.quest_state_of(qid) == NpcManager.QUEST_ACCEPTED)
		NpcManager.pending = {}
		var again := NpcManager.accept_quest(qid)
		_check("%s 重复接取被拒" % gid,
			not bool(again.get("ok", true)) and String(again.get("code", "")) == "QUEST_TAKEN", str(again))
		_check("%s 接取后播催促" % gid, _pick_id(npc_id) == String(g["nudge"]), _pick_id(npc_id))


func _test_accept_and_deliver() -> void:
	print("[W5] 接取、交付与防重复")
	for gid in GROUPS.keys():
		_fresh()
		_at_day(1)
		_mark_static_quests_done()
		_mark_intros()
		var g: Dictionary = GROUPS[gid]
		var npc_id := String(g["npc"])
		var qid := "cycle_g_%s_0" % gid
		var def := NpcManager.quest_def(qid)
		var deliver: Dictionary = def.get("deliver", {})
		var iid := String(deliver.keys()[0])
		var need := int(deliver[iid])
		var reward := int(def.get("reward_money", 0))
		var rel := int(def.get("reward_rel", 0))
		var acc := NpcManager.accept_quest(qid)
		_check("%s 接取成功" % gid, bool(acc.get("ok", false)), str(acc))
		var money0 := int(EconomyManager.money)
		var rel0 := NpcManager.relationship_score(npc_id)
		var short := NpcManager.deliver_quest(qid)
		_check("%s 缺货被拒 QUEST_SHORT" % gid,
			not bool(short.get("ok", true)) and String(short.get("code", "")) == "QUEST_SHORT", str(short))
		_check("%s 缺货不扣钱" % gid, int(EconomyManager.money) == money0)
		InventoryManager.add_item(iid, need + 1)
		_check("%s 备齐后 ready" % gid, NpcManager.quest_ready(qid))
		var dels: Array = NpcManager.deliverable_quests(npc_id)
		var listed := false
		for raw in dels:
			if String((raw as Dictionary).get("id", "")) == qid:
				listed = true
		_check("%s deliverable_quests 列出当期" % gid, listed, str(dels))
		_check("%s 备齐后对话切到交付" % gid, _pick_id(npc_id) == String(g["done"]), _pick_id(npc_id))
		var done := _choose_pending(npc_id)
		_check("%s 对话交付成功" % gid, bool(done.get("ok", false)), str(done))
		NpcManager.pending = {}
		_check("%s 状态 COMPLETED" % gid, NpcManager.quest_state_of(qid) == NpcManager.QUEST_COMPLETED)
		_check("%s 金币 +%d" % [gid, reward], int(EconomyManager.money) == money0 + reward, str(EconomyManager.money))
		_check("%s 只扣 %d 件剩 1" % [gid, need], int(InventoryManager.get_count(iid)) == 1,
			str(InventoryManager.get_count(iid)))
		_check("%s 好感 +%d" % [gid, rel], NpcManager.relationship_score(npc_id) == mini(100, rel0 + rel),
			str(NpcManager.relationship_score(npc_id)))
		var dup := NpcManager.deliver_quest(qid)
		_check("%s 重复交付被拒 QUEST_DONE" % gid,
			not bool(dup.get("ok", true)) and String(dup.get("code", "")) == "QUEST_DONE", str(dup))
		_check("%s 重复交付不发钱" % gid, int(EconomyManager.money) == money0 + reward)
		_check("%s 完成后不再弹交付对话" % gid, _pick_id(npc_id) != String(g["done"]), _pick_id(npc_id))
		var rows := NpcManager.cycle_quests_current()
		for raw in rows:
			if String((raw as Dictionary).get("group", "")) == gid:
				_check("%s 汇总显示已完成" % gid,
					String((raw as Dictionary).get("state", "")) == NpcManager.QUEST_COMPLETED)


func _test_expiry_feedback() -> void:
	print("[W6] 过期反馈与跨期")
	_fresh()
	_at_day(8)
	_mark_static_quests_done()
	_mark_intros()
	for gid in GROUPS.keys():
		var qid := "cycle_g_%s_1" % gid
		var def := NpcManager.quest_def(qid)
		var deliver: Dictionary = def.get("deliver", {})
		var iid := String(deliver.keys()[0])
		var need := int(deliver[iid])
		var acc := NpcManager.accept_quest(qid)
		_check("%s day8 接第 1 期" % gid, bool(acc.get("ok", false)), str(acc))
		InventoryManager.add_item(iid, need)
	_at_day(12)
	NpcManager._on_day_started(12)
	for gid in GROUPS.keys():
		var g: Dictionary = GROUPS[gid]
		var npc_id := String(g["npc"])
		var qid := "cycle_g_%s_1" % gid
		var def := NpcManager.quest_def(qid)
		var deliver: Dictionary = def.get("deliver", {})
		var iid := String(deliver.keys()[0])
		_check("%s day12 标 EXPIRED" % gid, NpcManager.quest_state_of(qid) == NpcManager.QUEST_EXPIRED,
			NpcManager.quest_state_of(qid))
		_check("%s 过期后 quest_ready=false" % gid, not NpcManager.quest_ready(qid))
		var money0 := int(EconomyManager.money)
		var items0 := int(InventoryManager.get_count(iid))
		var res := NpcManager.deliver_quest(qid)
		_check("%s 过期交付被拒 QUEST_EXPIRED" % gid,
			not bool(res.get("ok", true)) and String(res.get("code", "")) == "QUEST_EXPIRED", str(res))
		_check("%s 过期不扣料" % gid, int(InventoryManager.get_count(iid)) == items0)
		_check("%s 过期不发钱" % gid, int(EconomyManager.money) == money0)
		_check("%s 对话播过期提示" % gid, _pick_id(npc_id) == String(g["expired"]), _pick_id(npc_id))
		var retake := NpcManager.accept_quest(qid)
		_check("%s 过期实例不能重接" % gid,
			not bool(retake.get("ok", true)) and String(retake.get("code", "")) == "QUEST_EXPIRED", str(retake))
	_at_day(14)
	for gid in GROUPS.keys():
		_check("%s day14 第 2 期可接" % gid,
			NpcManager.quest_state_of("cycle_g_%s_2" % gid) == NpcManager.QUEST_AVAILABLE)
		_check("%s day14 旧期仍过期" % gid,
			NpcManager.quest_state_of("cycle_g_%s_1" % gid) == NpcManager.QUEST_EXPIRED)


func _test_save_roundtrip() -> void:
	print("[W7] 存档往返")
	_fresh()
	_at_day(8)
	var g1 := "cycle_g_eleanor_weekly_1"
	var g2 := "cycle_g_miles_weekly_1"
	var d1 := NpcManager.quest_def(g1).get("deliver", {}) as Dictionary
	var d2 := NpcManager.quest_def(g2).get("deliver", {}) as Dictionary
	NpcManager.accept_quest(g1)
	NpcManager.accept_quest(g2)
	var snap := NpcManager.serialize()
	NpcManager.reset_new_game()
	NpcManager.deserialize(snap)
	_check("读档保留 2 条 ACCEPTED",
		NpcManager.quest_state_of(g1) == NpcManager.QUEST_ACCEPTED
		and NpcManager.quest_state_of(g2) == NpcManager.QUEST_ACCEPTED)
	for iid in d1.keys():
		InventoryManager.add_item(String(iid), int(d1[iid]))
	for iid in d2.keys():
		InventoryManager.add_item(String(iid), int(d2[iid]))
	var r1 := NpcManager.deliver_quest(g1)
	var r2 := NpcManager.deliver_quest(g2)
	_check("读档后两条都能交付", bool(r1.get("ok", false)) and bool(r2.get("ok", false)),
		"%s / %s" % [str(r1), str(r2)])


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
	print("[W8] 公告栏与委托面板展示")
	_fresh()
	_at_day(1)
	_mark_static_quests_done()
	_mark_intros()
	var defs := {}
	for gid in GROUPS.keys():
		defs[gid] = NpcManager.quest_def("cycle_g_%s_0" % gid)
	var main: Node = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	TimeManager.running = false
	var hud: CanvasLayer = main.get("hud")
	var panels: Control = hud.get("panels")
	_check("主场景加载出 HUD", hud != null and panels != null)
	hud.call("open_panel", "town_board")
	await get_tree().process_frame
	panels.call("_rebuild")
	await get_tree().process_frame
	var t := _all_text(panels.get("body"))
	_check("公告栏有「本周居民委托」段", t.contains("本周居民委托"), t.substr(0, 200))
	for gid in GROUPS.keys():
		var def: Dictionary = defs[gid]
		_check("公告栏列出本期标题「%s」" % def.get("title", ""), t.contains(String(def.get("title", ""))),
			t.substr(0, 300))
		var deliver: Dictionary = def.get("deliver", {})
		var iid := String(deliver.keys()[0])
		_check("公告栏列出本期需求「%s×%d」" % [InventoryManager.item_name(iid), int(deliver[iid])],
			t.contains("%s×%d" % [InventoryManager.item_name(iid), int(deliver[iid])]), t.substr(0, 400))
	for key in ["可接", "每 7 天一轮", "还剩"]:
		_check("公告栏含「%s」" % key, t.contains(key), t.substr(0, 300))
	for key in ["埃莉诺·惠特克", "迈尔斯·哈珀", "托马斯·班尼特"]:
		_check("公告栏标注发布者「%s」" % key, t.contains(key), t.substr(0, 300))
	# 接一条并备齐：公告栏应改显示可交付
	var q0 := "cycle_g_eleanor_weekly_0"
	var d0: Dictionary = defs["eleanor_weekly"].get("deliver", {}) as Dictionary
	var i0 := String(d0.keys()[0])
	NpcManager.accept_quest(q0)
	InventoryManager.add_item(i0, int(d0[i0]))
	panels.call("_rebuild")
	await get_tree().process_frame
	t = _all_text(panels.get("body"))
	_check("公告栏显示已备齐", t.contains("已备齐") or t.contains("可交付"), t.substr(0, 400))
	hud.call("open_panel", "quests")
	await get_tree().process_frame
	panels.call("_rebuild")
	await get_tree().process_frame
	t = _all_text(panels.get("body"))
	_check("委托面板有「村镇周期委托」段", t.contains("村镇周期委托"), t.substr(0, 200))
	_check("委托面板含本期标题与需求", t.contains(String(defs["eleanor_weekly"].get("title", "")))
		and t.contains("%s×%d" % [InventoryManager.item_name(i0), int(d0[i0])]), t.substr(0, 400))
	for key in ["期限至", "需："]:
		_check("委托面板含「%s」" % key, t.contains(key), t.substr(0, 400))
	NpcManager.deliver_quest(q0)
	panels.call("_rebuild")
	await get_tree().process_frame
	t = _all_text(panels.get("body"))
	_check("委托面板显示本周已完成", t.contains("本周已完成"), t.substr(0, 400))
	main.queue_free()