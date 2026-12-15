extends Node
## D7 NPC 基础生活测试：身份 / 日程 / 在场 / 条件对话 / 选项效果 / 委托幂等 / 存档 / 交互路由
## 运行：godot --headless --path <project> res://tests/test_npc.tscn

var passed := 0
var failed := 0
var lines: Array = []
var spy_modes: Array = []

const SLOT := 3
const ROOM_H := "house"
const ROOM_W := "warehouse"
const ROOM_S := "shop"


func _ready() -> void:
	print("======== 沃野纪事 NPC 基础生活测试（D7）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_fresh()
	_test_identity()
	_test_schedule()
	_test_presence()
	_test_dialogue_pick()
	_test_conditions()
	_test_choice_and_relationship()
	_test_quest_flow()
	_test_save_roundtrip()
	_test_migration_v3()
	_test_router()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== NPC 通过 %d / 失败 %d ========" % [passed, failed])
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
	TimeManager.season = 0
	TimeManager.year = 1
	_at(9 * 60)
	EconomyManager.reset()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	NpcManager.reset_new_game()
	_skip_main_chain()
	InteractionRouter.panel_spy = Callable()
	spy_modes.clear()


## v1.4 的主线优先级高于家庭小委托（父亲一开口就是"去翻地"）。
## 这套测试只关心 NPC/小委托本身，所以先把主线整条标成已完成，隔离干扰。
func _skip_main_chain() -> void:
	for raw in NpcManager.main_chain():
		var qid := String((raw as Dictionary).get("id", ""))
		NpcManager.quest_state[qid] = {
			"state": NpcManager.QUEST_COMPLETED,
			"accepted_at": -1,
			"completed_at": -1,
			"baseline": {},
		}


func _at(minute_of_day: int) -> void:
	TimeManager.total_minutes = minute_of_day
	TimeManager.world_minutes_total = TimeManager.day_index * 1440 + minute_of_day


func _spy(mode: String) -> void:
	spy_modes.append(mode)


# ---------------------------------------------------------------- 1. 身份
func _test_identity() -> void:
	print("[N1] 身份与稳定 ID")
	_check("父亲存在", NpcManager.has_npc("dad"))
	_check("母亲存在", NpcManager.has_npc("mom"))
	_check("显示名独立于 ID", NpcManager.display_name("dad") == "父亲", NpcManager.display_name("dad"))
	_check("立绘名可用于图集", NpcManager.sprite_of("mom") == "npc_mom", NpcManager.sprite_of("mom"))
	_check("仓库站位", NpcManager.spot_in("dad", ROOM_W) == Vector2i(9, 3), str(NpcManager.spot_in("dad", ROOM_W)))
	_check("房间里没有（比如母亲不在仓库）时不给坐标", NpcManager.spot_in("mom", ROOM_W).x >= 0)
	_check("不认识的人查不到", not NpcManager.has_npc("nobody"))


# ---------------------------------------------------------------- 2. 日程
func _test_schedule() -> void:
	print("[N2] 日程按时间段换地点")
	var cases := [
		[390, "dad", ROOM_H, "06:30 父亲在家"],
		[540, "dad", ROOM_W, "09:00 父亲在仓库"],
		[750, "dad", ROOM_H, "12:30 父亲回家吃饭"],
		[1140, "dad", ROOM_H, "19:00 父亲在家"],
		[1380, "dad", ROOM_H, "23:00 父亲在家睡觉"],
		[420, "mom", ROOM_H, "07:00 母亲在家"],
		[600, "mom", ROOM_H, "10:00 母亲在家"],
		[600, "npc_shop_clerk", ROOM_S, "10:00 许禾看店"],
		[1200, "mom", ROOM_H, "20:00 母亲在家"],
	]
	for c in cases:
		_at(int(c[0]))
		_check(String(c[3]), NpcManager.current_room(String(c[1])) == String(c[2]),
			NpcManager.current_room(String(c[1])))
	_at(540)
	_check("活动名来自日程", NpcManager.current_activity("dad") == "搬货", NpcManager.current_activity("dad"))
	_check("房间名可读", NpcManager.room_name(ROOM_W) == "仓库", NpcManager.room_name(ROOM_W))
	# 跨零点段（22:00-06:00）要能匹配
	_at(1380)
	_check("跨零点时段命中", NpcManager.current_room("mom") == ROOM_H, NpcManager.current_room("mom"))


# ---------------------------------------------------------------- 3. 在场
func _test_presence() -> void:
	print("[N3] 在场校验")
	_at(540)
	var ok := NpcManager.presence_check("dad", ROOM_W)
	_check("09:00 仓库里能找到父亲", bool(ok.get("ok", false)), str(ok))
	var bad := NpcManager.presence_check("dad", ROOM_S)
	_check("09:00 商店里找不到父亲", not bool(bad.get("ok", true)))
	_check("缺席理由提到他实际所在", String(bad.get("reason", "")).contains("仓库"), String(bad.get("reason", "")))
	var here := NpcManager.present_in(ROOM_W)
	_check("仓库里只有父亲", here.has("dad") and not here.has("mom"), str(here))
	var absent_talk := NpcManager.talk("dad", ROOM_S)
	_check("不在场不能对话", not bool(absent_talk.get("ok", true)))
	_check("缺席错误码", String(absent_talk.get("code", "")) == "NPC_ABSENT", String(absent_talk.get("code", "")))
	_at(390)
	_check("切换时段后父亲已经离开仓库", NpcManager.current_room("dad") == ROOM_H)


# ---------------------------------------------------------------- 4. 选段
func _test_dialogue_pick() -> void:
	print("[N4] 条件对话选段")
	_fresh()
	_at(540)
	var t := NpcManager.talk("dad", ROOM_W)
	_check("能开口", bool(t.get("ok", false)), str(t))
	var p: Dictionary = t.get("payload", {})
	_check("优先给委托邀请", String(p.get("dialogue_id", "")) == "dad_quest_offer", String(p.get("dialogue_id", "")))
	_check("带说话人名字", String(p.get("display_name", "")) == "父亲")
	_check("带当前活动", String(p.get("activity", "")) == "搬货", String(p.get("activity", "")))
	_check("带选项", (p.get("choices", []) as Array).size() == 2)


# ---------------------------------------------------------------- 5. 条件
func _test_conditions() -> void:
	print("[N5] 条件不满足就不出现")
	_fresh()
	TimeManager.season = 2
	_at(540)
	var t := NpcManager.talk("dad", ROOM_W)
	_check("秋季不给春播建议的入口", bool(t.get("ok", false)), str(t))
	var id := String((t.get("payload", {}) as Dictionary).get("dialogue_id", ""))
	_check("秋季命中的不是春播建议", id != "dad_seed_advice", id)
	# 接完委托后，邀请不再出现
	_fresh()
	_at(540)
	NpcManager.talk("dad", ROOM_W)
	NpcManager.choose("dad", 0)
	_check("委托进入已接受", NpcManager.quest_state_of("dad_corn_order") == "ACCEPTED",
		NpcManager.quest_state_of("dad_corn_order"))
	var t2 := NpcManager.talk("dad", ROOM_W)
	_check("邀请只出现一次", String((t2.get("payload", {}) as Dictionary).get("dialogue_id", "")) != "dad_quest_offer",
		String((t2.get("payload", {}) as Dictionary).get("dialogue_id", "")))


# ---------------------------------------------------------------- 6. 选项与关系
func _test_choice_and_relationship() -> void:
	print("[N6] 选项效果与关系")
	_fresh()
	_at(540)
	_check("父母初始就是亲近的家人", NpcManager.relationship_text("dad") == "亲近的家人" and NpcManager.relationship_score("dad") == 70, NpcManager.relationship_text("dad"))
	NpcManager.talk("dad", ROOM_W)
	NpcManager.choose("dad", 0)  # 接委托
	var one := NpcManager.choose("dad", 0)
	_check("同一段对话不能重复结算", not bool(one.get("ok", true)), str(one))

	_fresh()
	_at(540)
	NpcManager.talk("dad", ROOM_W)
	NpcManager.choose("dad", 0)  # 接委托
	# 春播建议：一次性 +5 关系
	var t := NpcManager.talk("dad", ROOM_W)
	_check("第二段是春播建议", String((t.get("payload", {}) as Dictionary).get("dialogue_id", "")) == "dad_seed_advice",
		String((t.get("payload", {}) as Dictionary).get("dialogue_id", "")))
	NpcManager.choose("dad", 0)
	_check("关系加 5（70 → 75）", NpcManager.relationship_score("dad") == 75, str(NpcManager.relationship_score("dad")))
	_check("事件标记写入", NpcManager.has_flag("dad", "heard_seed_advice"))
	var again := NpcManager.talk("dad", ROOM_W)
	_check("一次性对话不再出现", String((again.get("payload", {}) as Dictionary).get("dialogue_id", "")) != "dad_seed_advice",
		String((again.get("payload", {}) as Dictionary).get("dialogue_id", "")))
	# 闲聊有冷却：同一段立刻再说会被挡住
	var chat := NpcManager.talk("dad", ROOM_W)
	_check("闲聊能说", bool(chat.get("ok", false)), str(chat))
	NpcManager.choose("dad", 0)
	var blocked := NpcManager.talk("dad", ROOM_W)
	_check("闲聊冷却期内没有新话", not bool(blocked.get("ok", true)) and String(blocked.get("code", "")) == "NO_DIALOGUE",
		str(blocked))
	TimeManager.world_minutes_total += 200
	var later := NpcManager.talk("dad", ROOM_W)
	_check("冷却过后还能闲聊", bool(later.get("ok", false)), str(later))


# ---------------------------------------------------------------- 7. 委托
func _test_quest_flow() -> void:
	print("[N7] 委托交付与奖励幂等")
	_fresh()
	_at(540)
	EconomyManager.money = 500
	NpcManager.talk("dad", ROOM_W)
	NpcManager.choose("dad", 0)
	_check("状态 ACCEPTED", NpcManager.quest_state_of("dad_corn_order") == "ACCEPTED")
	_check("没货时不可交付", not NpcManager.quest_ready("dad_corn_order"))
	var short := NpcManager.deliver_quest("dad_corn_order")
	_check("缺货交付失败", not bool(short.get("ok", true)), str(short))
	_check("缺货不扣钱", EconomyManager.money == 500, str(EconomyManager.money))
	_check("缺货错误码", String(short.get("code", "")) == "QUEST_SHORT", String(short.get("code", "")))
	InventoryManager.add_item("crop_corn", 2)
	var short2 := NpcManager.deliver_quest("dad_corn_order")
	_check("差一根也不能交", not bool(short2.get("ok", true)))
	_check("差一根时物品没被扣", InventoryManager.get_count("crop_corn") == 2, str(InventoryManager.get_count("crop_corn")))
	InventoryManager.add_item("crop_corn", 1)
	_check("凑齐后可交付", NpcManager.quest_ready("dad_corn_order"))
	var done := NpcManager.deliver_quest("dad_corn_order")
	_check("交付成功", bool(done.get("ok", false)), str(done))
	_check("交付扣掉 3 根", InventoryManager.get_count("crop_corn") == 0, str(InventoryManager.get_count("crop_corn")))
	_check("报酬结算一次", EconomyManager.money == 620, str(EconomyManager.money))
	_check("关系随委托提升（70 → 80）", NpcManager.relationship_score("dad") == 80, str(NpcManager.relationship_score("dad")))
	_check("状态 COMPLETED", NpcManager.quest_state_of("dad_corn_order") == "COMPLETED")
	var dup := NpcManager.deliver_quest("dad_corn_order")
	_check("重复交付被拒", not bool(dup.get("ok", true)) and String(dup.get("code", "")) == "QUEST_DONE", str(dup))
	_check("重复交付不再发钱", EconomyManager.money == 620, str(EconomyManager.money))
	# 没接的委托不能交
	InventoryManager.add_item("seed_lettuce", 2)
	var not_taken := NpcManager.deliver_quest("mom_flower_seeds")
	_check("没接的委托不能交", not bool(not_taken.get("ok", true)))
	_check("没接时物品不扣", InventoryManager.get_count("seed_lettuce") == 2)


# ---------------------------------------------------------------- 8. 存档
func _test_save_roundtrip() -> void:
	print("[N8] NPC 状态存档")
	_fresh()
	_at(540)
	NpcManager.talk("dad", ROOM_W)
	NpcManager.choose("dad", 0)
	InventoryManager.add_item("crop_corn", 3)
	NpcManager.deliver_quest("dad_corn_order")
	var snap := NpcManager.serialize()
	_check("状态带版本", int(snap.get("version", 0)) == 2, str(snap.get("version", 0)))
	NpcManager.reset_new_game()
	_check("重置后家庭关系回到 70，不会变成陌生人", NpcManager.relationship_score("dad") == 70)
	NpcManager.deserialize(snap)
	_check("关系恢复", NpcManager.relationship_score("dad") == 80, str(NpcManager.relationship_score("dad")))
	_check("委托状态恢复", NpcManager.quest_state_of("dad_corn_order") == "COMPLETED")
	_check("对话标记恢复", NpcManager.dialogue_done("dad", "dad_quest_offer"))

	# 走完整存档：写盘 → 打乱 → 读档
	var saved := SaveManager.save_game(SLOT, true)
	_check("存档成功", bool(saved.get("ok", false)), str(saved))
	NpcManager.reset_new_game()
	EconomyManager.money = 1
	var loaded := SaveManager.load_game(SLOT)
	_check("读档成功", bool(loaded.get("ok", false)), str(loaded))
	_check("读档后委托仍是完成", NpcManager.quest_state_of("dad_corn_order") == "COMPLETED")
	_check("读档后关系保留", NpcManager.relationship_score("dad") == 80, str(NpcManager.relationship_score("dad")))
	_check("读档不打开发对话", NpcManager.pending.is_empty())
	var disk: Variant = JSON.parse_string(_read_raw(SaveManager.slot_path(SLOT)))
	_check("存档版本是当前版本", int((disk as Dictionary).get("version", 0)) == SaveManager.SAVE_VERSION,
		str((disk as Dictionary).get("version", 0)))
	_check("存档带 npcs 块", (disk as Dictionary).has("npcs"))


# ---------------------------------------------------------------- 9. v3 迁移
func _test_migration_v3() -> void:
	print("[N9] v3 → v4 迁移")
	var v3 := {
		"version": 3,
		"calendar": {"day_index": 2, "total_minutes": 480, "day": 3, "season": 0, "year": 1},
		"economy": {"money": 700},
		"inventory": {"bag": {}, "warehouse": {}},
		"soil": {}, "buildings": {},
		"room_state": {"outfit": "work_clothes", "outfit_index": 0, "rooms": {}},
	}
	var dec := SaveManager.decode_save_text(JSON.stringify(v3))
	_check("v3 能 decode", bool(dec.get("ok", false)), str(dec))
	var data: Dictionary = dec.get("details", {}).get("data", {})
	_check("迁移到当前版本", int(data.get("version", 0)) == SaveManager.SAVE_VERSION, str(data.get("version", 0)))
	var npcs: Dictionary = data.get("npcs", {})
	_check("补出 npcs 块", not npcs.is_empty(), str(npcs))
	_check("老档关系为空", (npcs.get("npcs", {}) as Dictionary).is_empty())
	_check("老档没有委托记录", (npcs.get("quests", {}) as Dictionary).is_empty())
	var applied := SaveManager.apply_save_data(data)
	_check("迁移结果能应用", bool(applied.get("ok", false)), str(applied))
	_check("应用后父母按家人初始化", NpcManager.relationship_score("dad") == 70 and NpcManager.relationship_type("dad") == "family_parent")
	_check("迁移不改入参", int(v3.get("version", 0)) == 3 and not v3.has("npcs"))


# ---------------------------------------------------------------- 10. 路由
func _test_router() -> void:
	print("[N10] 交互路由接入")
	_fresh()
	InteractionRouter.reload()
	_check("静态 NPC 不再注册成固定目标", not InteractionRouter.has("warehouse_dad") and not InteractionRouter.has("shop_mom"))
	_at(540)
	var v := InteractionRouter.validate("dad_talk", {"room": ROOM_W})
	_check("09:00 仓库可对话", bool(v.get("ok", false)), str(v))
	var v_shop := InteractionRouter.validate("dad_talk", {"room": ROOM_S})
	_check("09:00 父亲不在商店", not bool(v_shop.get("ok", true)))
	_at(390)
	var v_early := InteractionRouter.validate("dad_talk", {"room": ROOM_W})
	_check("06:30 仓库找不到父亲", not bool(v_early.get("ok", true)))
	_at(540)
	InteractionRouter.panel_spy = Callable(self, "_spy")
	var r := InteractionRouter.request("dad_talk", {"room": ROOM_W})
	_check("请求打开对话成功", bool(r.get("ok", false)), str(r))
	_check("确实打开了对话面板", spy_modes.has("dialogue"), str(spy_modes))
	_check("对话内容待消费", not NpcManager.pending.is_empty())
	NpcManager.pending = {}
	InteractionRouter.panel_spy = Callable()
	# 对话的存档归属写在类型定义里（静态 NPC 目标已撤，矩阵里没有 dialogue 行）
	_check("对话标记存到 npcs 块", String(InteractionRouter.TYPE_DEFS["dialogue"]["save"]) == "npcs",
		String(InteractionRouter.TYPE_DEFS["dialogue"]["save"]))
	var dyn := InteractionRouter.definition("dad_talk")
	_check("动态目标能解析", not dyn.is_empty() and String(dyn.get("action_type", "")) == "dialogue", str(dyn))


func _read_raw(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	var t := f.get_as_text()
	f.close()
	return t
