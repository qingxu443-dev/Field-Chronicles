extends Node
## v1.28.0 04 号规格二期扩展：三名村镇 NPC 周常委托模板 / 对话门控与优先级 /
## 接取交付 / 过期反馈对话 / 存档往返 / 公告栏与委托面板展示
## 运行：godot --headless --path <project> res://tests/test_town_commission_wave2.tscn

const EXPECTED := {
	"plaza_supplies": {"npc": "eleanor_whitaker", "item": "timber", "count": 8, "money": 90, "rel": 6,
		"offer": "eleanor_plaza_offer", "nudge": "eleanor_plaza_nudge", "done": "eleanor_plaza_done",
		"expired": "eleanor_plaza_expired", "intro": "eleanor_first_visit"},
	"market_shed": {"npc": "miles_harper", "item": "plank", "count": 4, "money": 110, "rel": 6,
		"offer": "miles_shed_offer", "nudge": "miles_shed_nudge", "done": "miles_shed_done",
		"expired": "miles_shed_expired", "intro": "miles_hint"},
	"pantry_eggs": {"npc": "thomas_bennett", "item": "egg", "count": 6, "money": 160, "rel": 6,
		"offer": "bennett_eggs_offer", "nudge": "bennett_eggs_nudge", "done": "bennett_eggs_done",
		"expired": "bennett_eggs_expired", "intro": "bennett_welcome"},
}
const STATIC_TOWN_QUESTS := ["town_eleanor_bread", "town_bennett_jam", "town_bennett_tofu", "town_miles_sauerkraut"]

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 周常居民委托扩展测试（v1.28.0）========")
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


func _mark_static_quests_done() -> void:
	NpcManager.ensure_loaded()
	for qid in STATIC_TOWN_QUESTS:
		NpcManager.quest_state[qid] = {"state": NpcManager.QUEST_COMPLETED,
			"accepted_at": -100, "completed_at": -50, "baseline": {}}


func _done_arr(npc_id: String) -> Array:
	return NpcManager._ensure_state(npc_id).get("completed", []) as Array


func _mark_intros() -> void:
	for tpl in EXPECTED.keys():
		var npc_id := String((EXPECTED[tpl] as Dictionary).get("npc", ""))
		var intro := String((EXPECTED[tpl] as Dictionary).get("intro", ""))
		var arr := _done_arr(npc_id)
		if not arr.has(intro):
			arr.append(intro)


func _pick_id(npc_id: String) -> String:
	var d := NpcManager.pick_dialogue(npc_id)
	return String(d.get("id", ""))


func _choose_pending(npc_id: String) -> Dictionary:
	var d := NpcManager.pick_dialogue(npc_id)
	NpcManager.pending = {"npc_id": npc_id, "dialogue_id": String(d.get("id", "")),
		"choices": d.get("choices", []), "repeat": String(d.get("repeat", "always"))}
	return NpcManager.choose(npc_id, 0)


func _test_templates() -> void:
	print("[W1] 模板表")
	var tpls: Dictionary = NpcManager.commission_defs
	_check("周期委托模板共 5 条", tpls.size() == 5, str(tpls.keys()))
	var npc_seen := {}
	var title_seen := {}
	for tpl_id in EXPECTED.keys():
		var exp: Dictionary = EXPECTED[tpl_id]
		_check("模板 %s 存在" % tpl_id, tpls.has(tpl_id))
		if not tpls.has(tpl_id):
			continue
		var tpl: Dictionary = tpls[tpl_id]
		_check("%s 归属正确" % tpl_id, String(tpl.get("npc", "")) == String(exp["npc"]),
			String(tpl.get("npc", "")))
		_check("%s 发布者在 NPC 表" % tpl_id, NpcManager.has_npc(String(tpl.get("npc", ""))))
		_check("%s 周期 7 天" % tpl_id, int(tpl.get("period_days", 0)) == 7)
		_check("%s 期限 5 天" % tpl_id, int(tpl.get("duration_days", 0)) == 5)
		_check("%s 奖励金币正确" % tpl_id, int(tpl.get("reward_money", 0)) == int(exp["money"]))
		_check("%s 奖励好感正确" % tpl_id, int(tpl.get("reward_rel", 0)) == int(exp["rel"]))
		var deliver: Dictionary = tpl.get("deliver", {})
		_check("%s 只收一种物品" % tpl_id, deliver.size() == 1)
		_check("%s 交付物 %s 正确" % [tpl_id, String(exp["item"])],
			deliver.has(String(exp["item"])) and int(deliver.get(String(exp["item"]), 0)) == int(exp["count"]),
			str(deliver))
		_check("%s 交付物已注册" % tpl_id, not InventoryManager.get_def(String(exp["item"])).is_empty())
		_check("%s 标题/描述/提示齐全" % tpl_id,
			String(tpl.get("title", "")) != "" and String(tpl.get("desc", "")) != ""
			and String(tpl.get("hint", "")) != "")
		_check("%s kind=town_cycle" % tpl_id, String(tpl.get("kind", "")) == "town_cycle")
		npc_seen[String(tpl.get("npc", ""))] = true
		title_seen[String(tpl.get("title", ""))] = true
	_check("三条模板覆盖三名不同 NPC", npc_seen.size() == 3, str(npc_seen))
	_check("三条模板标题互不相同", title_seen.size() == 3, str(title_seen))


func _test_cycle_resolution() -> void:
	print("[W2] 周期实例解析")
	_fresh()
	for tpl_id in EXPECTED.keys():
		var exp: Dictionary = EXPECTED[tpl_id]
		var ref := "cycle:%s" % tpl_id
		_check("%s day0 解析第 0 期" % tpl_id, NpcManager.resolve_quest_ref(ref) == "cycle_%s_0" % tpl_id,
			NpcManager.resolve_quest_ref(ref))
		_check("%s day0 可接" % tpl_id, NpcManager.quest_state_of("cycle_%s_0" % tpl_id) == NpcManager.QUEST_AVAILABLE)
	_at_day(4)
	for tpl_id in EXPECTED.keys():
		_check("%s day4 仍可接" % tpl_id, NpcManager.quest_state_of("cycle_%s_0" % tpl_id) == NpcManager.QUEST_AVAILABLE)
	_at_day(5)
	for tpl_id in EXPECTED.keys():
		_check("%s day5 当期过期" % tpl_id, NpcManager.quest_state_of("cycle_%s_0" % tpl_id) == NpcManager.QUEST_EXPIRED)
	_at_day(7)
	for tpl_id in EXPECTED.keys():
		_check("%s day7 切到第 1 期" % tpl_id, NpcManager.resolve_quest_ref("cycle:%s" % tpl_id) == "cycle_%s_1" % tpl_id)
		_check("%s day7 新期可接" % tpl_id, NpcManager.quest_state_of("cycle_%s_1" % tpl_id) == NpcManager.QUEST_AVAILABLE)
		var def := NpcManager.quest_def("cycle_%s_1" % tpl_id)
		_check("%s 新期 deadline=11" % tpl_id, int(def.get("deadline_day", -1)) == 11, str(def.get("deadline_day")))
		_check("%s 新期 start=7" % tpl_id, int(def.get("start_day", -1)) == 7)
		_check("%s 新期 kind" % tpl_id, String(def.get("kind", "")) == "town_cycle")
	_check("未知模板不解析", NpcManager.quest_def("cycle_unknown_0").is_empty())


func _test_current_summary() -> void:
	print("[W3] 当期汇总与交付文本")
	_fresh()
	_at_day(1)
	var rows: Array = NpcManager.cycle_quests_current()
	_check("汇总返回 5 条", rows.size() == 5, str(rows.size()))
	var by_tpl := {}
	for r in rows:
		by_tpl[String((r as Dictionary).get("template_id", ""))] = r
	for tpl_id in EXPECTED.keys():
		var exp: Dictionary = EXPECTED[tpl_id]
		_check("%s 在汇总里" % tpl_id, by_tpl.has(tpl_id))
		if not by_tpl.has(tpl_id):
			continue
		var q: Dictionary = by_tpl[tpl_id]
		_check("%s 汇总状态可接" % tpl_id, String(q.get("state", "")) == NpcManager.QUEST_AVAILABLE)
		_check("%s 汇总带发布者名" % tpl_id, String(q.get("npc_name", "")) != "")
		_check("%s 汇总交付文本正确" % tpl_id,
			String(q.get("deliver_text", "")).contains(InventoryManager.item_name(String(exp["item"])))
			and String(q.get("deliver_text", "")).contains("×%d" % int(exp["count"])),
			String(q.get("deliver_text", "")))
		_check("%s 汇总带奖励与期限" % tpl_id,
			int(q.get("reward_money", 0)) == int(exp["money"]) and int(q.get("deadline_day", -1)) == 4)
		_check("%s 汇总 ready=false" % tpl_id, not bool(q.get("ready", true)))


func _test_dialogue_gates() -> void:
	print("[W4] 对话门控与优先级")
	_fresh()
	_at_day(1)
	# 未完成各自开场对话前，周期 offer 不能插队
	_check("埃莉诺首访前仍先弹面包委托", _pick_id("eleanor_whitaker") == "eleanor_bread_offer",
		_pick_id("eleanor_whitaker"))
	_check("托马斯未招呼前仍先弹果酱委托", _pick_id("thomas_bennett") == "bennett_jam_offer",
		_pick_id("thomas_bennett"))
	_check("迈尔斯未聊过行情前不弹周期 offer", _pick_id("miles_harper") != "miles_shed_offer",
		_pick_id("miles_harper"))
	for tpl_id in EXPECTED.keys():
		var exp: Dictionary = EXPECTED[tpl_id]
		var npc_id := String(exp["npc"])
		_check("%s offer 对话存在" % tpl_id, _pick_id(npc_id) != String(exp["offer"]))
	# 开场 + 静态委托清掉后，三人各自先弹周期 offer
	_mark_static_quests_done()
	_mark_intros()
	for tpl_id in EXPECTED.keys():
		var exp: Dictionary = EXPECTED[tpl_id]
		var npc_id := String(exp["npc"])
		_check("%s 开场后选到周期 offer" % tpl_id, _pick_id(npc_id) == String(exp["offer"]),
			_pick_id(npc_id))
		var res := _choose_pending(npc_id)
		_check("%s 对话接受成功" % tpl_id, bool(res.get("ok", false)), str(res))
		_check("%s 接取后 ACCEPTED" % tpl_id,
			NpcManager.quest_state_of("cycle_%s_0" % tpl_id) == NpcManager.QUEST_ACCEPTED)
		NpcManager.pending = {}
		var again := NpcManager.accept_quest("cycle_%s_0" % tpl_id)
		_check("%s 重复接取被拒" % tpl_id,
			not bool(again.get("ok", true)) and String(again.get("code", "")) == "QUEST_TAKEN", str(again))
		_check("%s 接取后播催促" % tpl_id, _pick_id(npc_id) == String(exp["nudge"]),
			_pick_id(npc_id))


func _test_accept_and_deliver() -> void:
	print("[W5] 接取、交付与防重复")
	for tpl_id in EXPECTED.keys():
		_fresh()
		_at_day(1)
		_mark_static_quests_done()
		_mark_intros()
		var exp: Dictionary = EXPECTED[tpl_id]
		var npc_id := String(exp["npc"])
		var qid := "cycle_%s_0" % tpl_id
		var item_id := String(exp["item"])
		var need := int(exp["count"])
		var acc := NpcManager.accept_quest(qid)
		_check("%s 接取成功" % tpl_id, bool(acc.get("ok", false)), str(acc))
		var money0 := int(EconomyManager.money)
		var rel0 := NpcManager.relationship_score(npc_id)
		var short := NpcManager.deliver_quest(qid)
		_check("%s 缺货被拒 QUEST_SHORT" % tpl_id,
			not bool(short.get("ok", true)) and String(short.get("code", "")) == "QUEST_SHORT", str(short))
		_check("%s 缺货不扣钱" % tpl_id, int(EconomyManager.money) == money0)
		InventoryManager.add_item(item_id, need + 1)
		_check("%s 备齐后 ready" % tpl_id, NpcManager.quest_ready(qid))
		var dels: Array = NpcManager.deliverable_quests(npc_id)
		var listed := false
		for d in dels:
			if String((d as Dictionary).get("id", "")) == qid:
				listed = true
		_check("%s deliverable_quests 列出当期" % tpl_id, listed, str(dels))
		_check("%s 备齐后对话切到交付" % tpl_id, _pick_id(npc_id) == String(exp["done"]),
			_pick_id(npc_id))
		var done := _choose_pending(npc_id)
		_check("%s 对话交付成功" % tpl_id, bool(done.get("ok", false)), str(done))
		NpcManager.pending = {}
		_check("%s 状态 COMPLETED" % tpl_id, NpcManager.quest_state_of(qid) == NpcManager.QUEST_COMPLETED)
		_check("%s 金币 +%d" % [tpl_id, int(exp["money"])],
			int(EconomyManager.money) == money0 + int(exp["money"]), str(EconomyManager.money))
		_check("%s 只扣 %d 件剩 1" % [tpl_id, need],
			int(InventoryManager.get_count(item_id)) == 1, str(InventoryManager.get_count(item_id)))
		_check("%s 好感 +%d" % [tpl_id, int(exp["rel"])],
			NpcManager.relationship_score(npc_id) == mini(100, rel0 + int(exp["rel"])),
			str(NpcManager.relationship_score(npc_id)))
		var dup := NpcManager.deliver_quest(qid)
		_check("%s 重复交付被拒 QUEST_DONE" % tpl_id,
			not bool(dup.get("ok", true)) and String(dup.get("code", "")) == "QUEST_DONE", str(dup))
		_check("%s 重复交付不发钱" % tpl_id, int(EconomyManager.money) == money0 + int(exp["money"]))
		_check("%s 完成后不再弹交付对话" % tpl_id, _pick_id(npc_id) != String(exp["done"]),
			_pick_id(npc_id))
		var rows := NpcManager.cycle_quests_current()
		for r in rows:
			if String((r as Dictionary).get("template_id", "")) == tpl_id:
				_check("%s 汇总显示已完成" % tpl_id,
					String((r as Dictionary).get("state", "")) == NpcManager.QUEST_COMPLETED)


func _test_expiry_feedback() -> void:
	print("[W6] 过期反馈与跨期")
	_fresh()
	_at_day(8)
	_mark_static_quests_done()
	_mark_intros()
	for tpl_id in EXPECTED.keys():
		var exp: Dictionary = EXPECTED[tpl_id]
		var qid := "cycle_%s_1" % tpl_id
		var acc := NpcManager.accept_quest(qid)
		_check("%s day8 接第 1 期" % tpl_id, bool(acc.get("ok", false)), str(acc))
		InventoryManager.add_item(String(exp["item"]), int(exp["count"]))
	_at_day(12)
	NpcManager._on_day_started(12)
	for tpl_id in EXPECTED.keys():
		var exp: Dictionary = EXPECTED[tpl_id]
		var npc_id := String(exp["npc"])
		var qid := "cycle_%s_1" % tpl_id
		_check("%s day12 标 EXPIRED" % tpl_id, NpcManager.quest_state_of(qid) == NpcManager.QUEST_EXPIRED,
			NpcManager.quest_state_of(qid))
		_check("%s 过期后 quest_ready=false" % tpl_id, not NpcManager.quest_ready(qid))
		var money0 := int(EconomyManager.money)
		var items0 := int(InventoryManager.get_count(String(exp["item"])))
		var res := NpcManager.deliver_quest(qid)
		_check("%s 过期交付被拒 QUEST_EXPIRED" % tpl_id,
			not bool(res.get("ok", true)) and String(res.get("code", "")) == "QUEST_EXPIRED", str(res))
		_check("%s 过期不扣料" % tpl_id, int(InventoryManager.get_count(String(exp["item"]))) == items0)
		_check("%s 过期不发钱" % tpl_id, int(EconomyManager.money) == money0)
		_check("%s 对话播过期提示" % tpl_id, _pick_id(npc_id) == String(exp["expired"]),
			_pick_id(npc_id))
		var retake := NpcManager.accept_quest(qid)
		_check("%s 过期实例不能重接" % tpl_id,
			not bool(retake.get("ok", true)) and String(retake.get("code", "")) == "QUEST_EXPIRED", str(retake))
	_at_day(14)
	for tpl_id in EXPECTED.keys():
		_check("%s day14 第 2 期可接" % tpl_id,
			NpcManager.quest_state_of("cycle_%s_2" % tpl_id) == NpcManager.QUEST_AVAILABLE)
		_check("%s day14 旧期仍过期" % tpl_id,
			NpcManager.quest_state_of("cycle_%s_1" % tpl_id) == NpcManager.QUEST_EXPIRED)


func _test_save_roundtrip() -> void:
	print("[W7] 存档往返")
	_fresh()
	_at_day(8)
	NpcManager.accept_quest("cycle_plaza_supplies_1")
	NpcManager.accept_quest("cycle_market_shed_1")
	var snap := NpcManager.serialize()
	NpcManager.reset_new_game()
	NpcManager.deserialize(snap)
	_check("读档保留 2 条 ACCEPTED",
		NpcManager.quest_state_of("cycle_plaza_supplies_1") == NpcManager.QUEST_ACCEPTED
		and NpcManager.quest_state_of("cycle_market_shed_1") == NpcManager.QUEST_ACCEPTED)
	InventoryManager.add_item("timber", 8)
	InventoryManager.add_item("plank", 4)
	var r1 := NpcManager.deliver_quest("cycle_plaza_supplies_1")
	var r2 := NpcManager.deliver_quest("cycle_market_shed_1")
	_check("读档后两条都能交付", bool(r1.get("ok", false)) and bool(r2.get("ok", false)),
		"%s / %s" % [str(r1), str(r2)])
	var snap2 := NpcManager.serialize()
	NpcManager.reset_new_game()
	NpcManager.deserialize(snap2)
	_check("读档保留 COMPLETED",
		NpcManager.quest_state_of("cycle_plaza_supplies_1") == NpcManager.QUEST_COMPLETED
		and NpcManager.quest_state_of("cycle_market_shed_1") == NpcManager.QUEST_COMPLETED)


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
	var main: Node = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	TimeManager.running = false
	var hud: CanvasLayer = main.get("hud")
	var panels: Control = hud.get("panels")
	_check("主场景加载出 HUD", hud != null and panels != null)
	# 公告栏：三条可接
	hud.call("open_panel", "town_board")
	await get_tree().process_frame
	panels.call("_rebuild")
	await get_tree().process_frame
	var t := _all_text(panels.get("body"))
	_check("公告栏有「本周居民委托」段", t.contains("本周居民委托"), t.substr(0, 200))
	for key in ["广场整理物资", "翻修行情棚", "杂货铺补一批鸡蛋"]:
		_check("公告栏列出「%s」" % key, t.contains(key), t.substr(0, 300))
	for key in ["木料×8", "木板×4", "鸡蛋×6", "可接", "每 7 天一轮", "还剩"]:
		_check("公告栏含「%s」" % key, t.contains(key), t.substr(0, 300))
	for key in ["埃莉诺·惠特克", "迈尔斯·哈珀", "托马斯·班尼特"]:
		_check("公告栏标注发布者「%s」" % key, t.contains(key), t.substr(0, 300))
	# 接一条并备齐：公告栏应改显示进行中/可交付
	NpcManager.accept_quest("cycle_plaza_supplies_0")
	InventoryManager.add_item("timber", 8)
	panels.call("_rebuild")
	await get_tree().process_frame
	t = _all_text(panels.get("body"))
	_check("公告栏显示可交付状态", t.contains("可交付") and t.contains("进行中"), t.substr(0, 400))
	# 委托面板（quests）：周期委托区与期限
	hud.call("open_panel", "quests")
	await get_tree().process_frame
	panels.call("_rebuild")
	await get_tree().process_frame
	t = _all_text(panels.get("body"))
	_check("委托面板有「村镇周期委托」段", t.contains("村镇周期委托"), t.substr(0, 200))
	for key in ["广场整理物资", "翻修行情棚", "杂货铺补一批鸡蛋", "已备齐。去找埃莉诺·惠特克交差", "期限至", "需：木料×8"]:
		_check("委托面板含「%s」" % key, t.contains(key), t.substr(0, 400))
	# 完成一条后公告栏/面板显示本周已完成
	NpcManager.deliver_quest("cycle_plaza_supplies_0")
	panels.call("_rebuild")
	await get_tree().process_frame
	t = _all_text(panels.get("body"))
	_check("委托面板显示本周已完成", t.contains("本周已完成"), t.substr(0, 400))
	main.queue_free()
