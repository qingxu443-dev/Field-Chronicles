extends Node
## NPC 身份与家庭关系修正：父母家人身份 / 店员许禾 / 旧档兼容 / 商店入口
## 运行：godot --headless --path <project> res://tests/test_npc_identity.tscn

var passed := 0
var failed := 0
var lines: Array = []
var spy_modes: Array = []

const ROOM_H := "house"
const ROOM_S := "shop"
const CLERK := "npc_shop_clerk"


func _ready() -> void:
	print("======== 沃野纪事 NPC 身份与家庭关系修正测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_test_identity()
	_test_parent_family()
	_test_clerk_identity()
	_test_schedule_split()
	_test_new_game_idempotent()
	_test_old_save_keep_parent()
	_test_old_save_missing_parent()
	_test_no_cross_inheritance()
	_test_relationship_events()
	_test_family_text_floor()
	_test_clerk_dialogue_shop()
	_test_counter_entry_intact()
	_test_save_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== NPC 身份 通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _at(minute_of_day: int) -> void:
	TimeManager.total_minutes = minute_of_day
	TimeManager.world_minutes_total = TimeManager.day_index * 1440 + minute_of_day


func _spy(mode: String) -> void:
	spy_modes.append(mode)


func _fresh() -> void:
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	_at(9 * 60)
	EconomyManager.reset()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	NpcManager.reset_new_game()
	InteractionRouter.panel_spy = Callable()
	spy_modes.clear()


func _test_identity() -> void:
	print("[I1] 身份注册")
	_fresh()
	_check("父亲仍在", NpcManager.has_npc("dad"))
	_check("母亲仍在", NpcManager.has_npc("mom"))
	_check("工匠仍在", NpcManager.has_npc("artisan"))
	_check("新增店员许禾", NpcManager.has_npc(CLERK))
	_check("许禾显示名", NpcManager.display_name(CLERK) == "许禾", NpcManager.display_name(CLERK))
	_check("许禾立绘键", NpcManager.sprite_of(CLERK) == "npc_shop_clerk_xuhe", NpcManager.sprite_of(CLERK))
	var ids_now := NpcManager.npc_ids()
	var uniq: Array = []
	for one in ids_now:
		if not uniq.has(one):
			uniq.append(one)
	_check("身份不重复", uniq.size() == ids_now.size(), str(ids_now))
	_check("名册含农场 4 人 + 村镇 3 人", ids_now.size() == 7, str(ids_now))


func _test_parent_family() -> void:
	print("[I2] 父母家庭身份")
	for id in ["dad", "mom"]:
		var p := NpcManager.profile(id)
		_check("%s 是家庭关系" % id, String(p.get("type", "")) == "family_parent", str(p.get("type", "")))
		_check("%s 初值 70" % id, int(p.get("score", -1)) == 70, str(p.get("score", -1)))
		_check("%s 阶段 close_family" % id, String(p.get("stage_id", "")) == "close_family", String(p.get("stage_id", "")))
		_check("%s 文案是亲近的家人" % id, String(p.get("stage_name", "")) == "亲近的家人", String(p.get("stage_name", "")))
		_check("%s 不再是陌生" % id, NpcManager.relationship_text(id) != "陌生")
		_check("%s 家庭身份已知" % id, NpcManager.has_flag(id, "family_role_known"))
		_check("%s 共同经历已知" % id, NpcManager.has_flag(id, "family_shared_history_known"))
	_check("父亲 family_role=father", NpcManager.family_role("dad") == "father")
	_check("母亲 family_role=mother", NpcManager.family_role("mom") == "mother")
	_check("父母都算家人", NpcManager.is_family("dad") and NpcManager.is_family("mom"))
	_check("母亲仍在家在场", NpcManager.present_in(ROOM_H).has("mom"), str(NpcManager.present_in(ROOM_H)))
	_check("母亲没有商店站位", NpcManager.spot_in("mom", ROOM_S).x < 0, str(NpcManager.spot_in("mom", ROOM_S)))


func _test_clerk_identity() -> void:
	print("[I3] 店员许禾")
	var p := NpcManager.profile(CLERK)
	_check("许禾不是家人", not NpcManager.is_family(CLERK))
	_check("许禾初值 10", int(p.get("score", -1)) == 10, str(p.get("score", -1)))
	_check("许禾初识阶段", String(p.get("stage_id", "")) == "new_acquaintance", String(p.get("stage_id", "")))
	_check("许禾文案是刚认识", String(p.get("stage_name", "")) == "刚认识", String(p.get("stage_name", "")))
	_check("许禾没有家庭标记", not NpcManager.has_flag(CLERK, "family_role_known"))
	_check("许禾站商店", NpcManager.spot_in(CLERK, ROOM_S) == Vector2i(7, 3), str(NpcManager.spot_in(CLERK, ROOM_S)))
	_check("许禾家是商店", NpcManager.current_room(CLERK) == ROOM_S, NpcManager.current_room(CLERK))


func _test_schedule_split() -> void:
	print("[I4] 日程拆分：母亲回家、许禾看店")
	_fresh()
	_at(10 * 60)
	_check("10:00 许禾在商店", NpcManager.current_room(CLERK) == ROOM_S, NpcManager.current_room(CLERK))
	_check("10:00 母亲不在商店", NpcManager.current_room("mom") != ROOM_S, NpcManager.current_room("mom"))
	_check("10:00 商店在场只有许禾", NpcManager.present_in(ROOM_S).has(CLERK) and not NpcManager.present_in(ROOM_S).has("mom"),
		str(NpcManager.present_in(ROOM_S)))
	_at(20 * 60)
	_check("20:00 许禾仍在商店", NpcManager.current_room(CLERK) == ROOM_S, NpcManager.current_room(CLERK))
	_check("20:00 母亲在家", NpcManager.current_room("mom") == ROOM_H, NpcManager.current_room("mom"))
	_at(2 * 60)
	_check("凌晨母亲在家睡觉", NpcManager.current_room("mom") == ROOM_H, NpcManager.current_room("mom"))


func _test_new_game_idempotent() -> void:
	print("[I5] 新档初始化幂等")
	_fresh()
	var first := NpcManager.serialize().duplicate(true)
	NpcManager.reset_new_game()
	var second := NpcManager.serialize()
	_check("重复重置不翻倍", int(second.get("npcs", {}).size()) == NpcManager.npc_ids().size(), str(second.get("npcs", {}).keys()))
	_check("重复重置后父母仍 70", NpcManager.relationship_score("dad") == 70 and NpcManager.relationship_score("mom") == 70)
	_check("重复重置后许禾仍 10", NpcManager.relationship_score(CLERK) == 10)
	_check("状态版本为 2", int(second.get("version", 0)) == 2, str(second.get("version", 0)))
	_check("重置前快照也是全名册", int(first.get("npcs", {}).size()) == NpcManager.npc_ids().size())


func _test_old_save_keep_parent() -> void:
	print("[I6] 旧档：已有父母关系原样保留")
	var old := {
		"version": 1,
		"npcs": {
			"dad": {"rel": 42, "completed": ["dad_greeting"], "flags": ["met_dad"], "last_talk": 120, "cooldowns": {}},
			"mom": {"rel": 55, "completed": [], "flags": [], "last_talk": 300, "cooldowns": {}},
		},
		"quests": {},
	}
	NpcManager.deserialize(old)
	_check("旧档父亲 42 不被覆盖", NpcManager.relationship_score("dad") == 42, str(NpcManager.relationship_score("dad")))
	_check("旧档母亲 55 不被覆盖", NpcManager.relationship_score("mom") == 55, str(NpcManager.relationship_score("mom")))
	_check("旧档父亲补上家庭类型", NpcManager.relationship_type("dad") == "family_parent", NpcManager.relationship_type("dad"))
	_check("旧档父亲补家庭角色", NpcManager.family_role("dad") == "father")
	_check("旧档父亲旧标记保留", NpcManager.has_flag("dad", "met_dad"))
	_check("旧档父亲旧对话记录保留", NpcManager.dialogue_done("dad", "dad_greeting"))
	_check("旧档父亲补家庭标记", NpcManager.has_flag("dad", "family_role_known"))
	_check("旧档缺许禾时补建", NpcManager.has_npc(CLERK) and NpcManager.relationship_score(CLERK) == 10)
	_check("旧档许禾不带父母对话记录", not NpcManager.dialogue_done(CLERK, "dad_greeting"))


func _test_old_save_missing_parent() -> void:
	print("[I7] 旧档：完全没有父母状态时按家人补建")
	NpcManager.deserialize({"version": 1, "npcs": {}, "quests": {}})
	_check("父母补建为 70", NpcManager.relationship_score("dad") == 70 and NpcManager.relationship_score("mom") == 70)
	_check("补建后不是陌生", NpcManager.relationship_text("mom") == "亲近的家人", NpcManager.relationship_text("mom"))
	_check("补建后阶段正确", NpcManager.relationship_stage_id("mom") == "close_family")
	NpcManager.deserialize({})
	_check("空存档也补父母", NpcManager.relationship_score("dad") == 70)
	_check("空存档也补许禾", NpcManager.relationship_score(CLERK) == 10)


func _test_no_cross_inheritance() -> void:
	print("[I8] 状态隔离")
	_fresh()
	NpcManager.talk("dad", ROOM_H)
	NpcManager.pending = {}
	_check("父亲对话不污染许禾", not NpcManager.dialogue_done(CLERK, "dad_greeting"))
	_check("许禾没有父亲标记", not NpcManager.has_flag(CLERK, "family_shared_history_known"))
	NpcManager._add_relationship(CLERK, 5)
	_check("许禾关系独立加 5", NpcManager.relationship_score(CLERK) == 15, str(NpcManager.relationship_score(CLERK)))
	_check("许禾加关系不影响母亲", NpcManager.relationship_score("mom") == 70)


func _test_relationship_events() -> void:
	print("[I9] 关系事件幂等与上下限")
	_fresh()
	var a := NpcManager.apply_relationship_event("mom", "ev_mom_help", 5, "帮忙")
	_check("首次事件生效", bool(a.get("ok", false)), str(a))
	_check("母亲 70 → 75", NpcManager.relationship_score("mom") == 75, str(NpcManager.relationship_score("mom")))
	var b := NpcManager.apply_relationship_event("mom", "ev_mom_help", 5, "帮忙")
	_check("重复事件不叠加", not bool(b.get("ok", true)) and NpcManager.relationship_score("mom") == 75, str(b))
	_check("事件有记录", NpcManager.has_event_been_applied("mom", "ev_mom_help"))
	NpcManager._add_relationship("mom", 100)
	_check("上限 100", NpcManager.relationship_score("mom") == 100, str(NpcManager.relationship_score("mom")))
	NpcManager._add_relationship(CLERK, -500)
	_check("负向加分被忽略，不会出现负分", NpcManager.relationship_score(CLERK) == 10, str(NpcManager.relationship_score(CLERK)))


func _test_family_text_floor() -> void:
	print("[I10] 家人不会因低分显示陌生")
	NpcManager.deserialize({"npcs": {"dad": {"rel": 0, "type": "family_parent", "family_role": "father"}}, "quests": {}})
	_check("父亲 0 分仍是家人语气", NpcManager.relationship_text("dad") != "陌生", NpcManager.relationship_text("dad"))
	_check("父亲 0 分阶段仍是家庭分段", NpcManager.relationship_stage_id("dad") == "strained", NpcManager.relationship_stage_id("dad"))
	NpcManager.deserialize({"npcs": {CLERK: {"rel": 0}}, "quests": {}})
	_check("许禾 0 分仍是刚认识语气", NpcManager.relationship_text(CLERK) == "刚认识", NpcManager.relationship_text(CLERK))


func _test_clerk_dialogue_shop() -> void:
	print("[I11] 许禾对话打开商店")
	_fresh()
	_at(10 * 60)
	var t := NpcManager.talk(CLERK, ROOM_S)
	_check("能和许禾对话", bool(t.get("ok", false)), str(t))
	var payload: Dictionary = t.get("payload", {})
	_check("对话是许禾的", String(payload.get("dialogue_id", "")) == "clerk_greeting" and String(payload.get("npc_id", "")) == CLERK, str(payload))
	InteractionRouter.panel_spy = Callable(self, "_spy")
	var c := NpcManager.choose(CLERK, 0)
	_check("选择看货成功", bool(c.get("ok", false)), str(c))
	_check("确实打开商店面板", spy_modes.has("shop"), str(spy_modes))
	InteractionRouter.panel_spy = Callable()
	var again := NpcManager.talk(CLERK, ROOM_S)
	_check("刚聊完进入冷却", not bool(again.get("ok", true)) and String(again.get("code", "")) == "NO_DIALOGUE", str(again))
	var v := InteractionRouter.validate("npc_shop_clerk_talk", {"room": ROOM_S})
	_check("商店里可对许禾交互", bool(v.get("ok", false)), str(v))
	var v_bad := InteractionRouter.validate("npc_shop_clerk_talk", {"room": ROOM_H})
	_check("农舍里找不到许禾", not bool(v_bad.get("ok", true)), str(v_bad))


func _test_counter_entry_intact() -> void:
	print("[I12] 柜台交易入口保留")
	var v := InteractionRouter.validate("shop_counter", {"room": ROOM_S})
	_check("柜台仍可打开商店", bool(v.get("ok", false)), str(v))
	var d := InteractionRouter.definition("shop_counter")
	_check("柜台动作类型是 shop", String(d.get("action_type", "")) == "shop", str(d))


func _test_save_roundtrip() -> void:
	print("[I13] 存档往返")
	_fresh()
	NpcManager._add_relationship(CLERK, 7)
	NpcManager.apply_relationship_event("dad", "ev_dad_field", 3, "一起下地")
	var snap := NpcManager.serialize()
	NpcManager.reset_new_game()
	NpcManager.deserialize(snap)
	_check("许禾关系往返", NpcManager.relationship_score(CLERK) == 17, str(NpcManager.relationship_score(CLERK)))
	_check("父亲关系往返", NpcManager.relationship_score("dad") == 73, str(NpcManager.relationship_score("dad")))
	_check("父亲事件记录往返", NpcManager.has_event_been_applied("dad", "ev_dad_field"))
	_check("类型往返", NpcManager.relationship_type("dad") == "family_parent")
	_check("家庭角色往返", NpcManager.family_role("mom") == "mother")
	_check("母亲关系未被误改", NpcManager.relationship_score("mom") == 70)
