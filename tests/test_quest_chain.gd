extends Node
## v1.4 主线委托链：章节结构 / 累计目标基线 / 交付结算 / 前置闸门 /
## 建筑与畜牧目标 / 旧式物品委托兼容 / 存档往返 / 对话驱动
## 运行：godot --headless --path <project> res://tests/test_quest_chain.tscn

var passed := 0
var failed := 0
var lines: Array = []

const SLOT := 4


func _ready() -> void:
	print("======== 沃野纪事 主线委托链测试（v1.4）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_fresh()
	_test_chain_shape()
	_test_baseline_and_progress()
	_test_deliver_rewards()
	_test_requires_gate()
	_test_building_goal()
	_test_animal_goal()
	_test_legacy_quest()
	_test_save_roundtrip()
	_test_dialogue_chain()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 主线通过 %d / 失败 %d ========" % [passed, failed])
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
	FarmStatisticsService.reset_new_game()
	AnimalManager.reset_new_game()
	BuildingManager.clear_all(true)
	ReputationManager.reset_for_new_game()


func _at(minute_of_day: int) -> void:
	TimeManager.total_minutes = minute_of_day
	TimeManager.world_minutes_total = TimeManager.day_index * 1440 + minute_of_day


## 直接把某条委托摆成"已接"，用于只测目标判定的场景
func _force_accept(qid: String) -> void:
	NpcManager.quest_state[qid] = {"state": NpcManager.QUEST_ACCEPTED,
		"accepted_at": TimeManager.world_minutes_total, "completed_at": -1, "baseline": {}}


# ---------------------------------------------------------------- 结构
func _test_chain_shape() -> void:
	print("[Q1] 章节结构")
	var chain: Array = NpcManager.main_chain()
	_check("主线共 10 件", chain.size() == 10, "%d" % chain.size())
	var sorted := true
	var last := 0
	var all_goal := true
	var all_hint := true
	for raw in chain:
		var q: Dictionary = raw
		var ch := int(q.get("chapter", 0))
		if ch < last:
			sorted = false
		last = ch
		if (q.get("progress", {}) as Dictionary).is_empty():
			all_goal = false
		if String(q.get("hint", "")) == "":
			all_hint = false
	_check("按章节升序", sorted)
	_check("每条都有可判定目标", all_goal)
	_check("每条都写了怎么做", all_hint)
	_check("第一章是父亲发的翻地", String(chain[0].get("id", "")) == "main_01_soil"
		and String(chain[0].get("npc", "")) == "dad", str(chain[0].get("id", "")))
	_check("父母都参与：父亲 ≥3 件、母亲 ≥3 件", _npc_count(chain, "dad") >= 3 and _npc_count(chain, "mom") >= 3,
		"dad=%d mom=%d" % [_npc_count(chain, "dad"), _npc_count(chain, "mom")])


func _npc_count(chain: Array, npc: String) -> int:
	var n := 0
	for raw in chain:
		if String((raw as Dictionary).get("npc", "")) == npc:
			n += 1
	return n


# ---------------------------------------------------------------- 累计目标
func _test_baseline_and_progress() -> void:
	print("[Q2] 累计目标与接取基线")
	# 先干了一部分活再接任务：基线要把这段抹掉，不能让玩家白赚
	FarmStatisticsService.record("soil_till", 3)
	var acc := NpcManager.accept_quest("main_01_soil")
	_check("能接下翻地", bool(acc.get("ok", false)), str(acc))
	var p := NpcManager.quest_progress("main_01_soil")
	_check("接取前翻的 3 格不算数", int(p.get("current", -1)) == 0, str(p))
	_check("目标 4 格", int(p.get("target", 0)) == 4, str(p))
	_check("进度文案带单位", String(p.get("text", "")).ends_with("格"), String(p.get("text", "")))
	FarmStatisticsService.record("soil_till", 2)
	p = NpcManager.quest_progress("main_01_soil")
	_check("再翻 2 格是 2/4", int(p.get("current", -1)) == 2, str(p))
	_check("没到目标不能交", not NpcManager.quest_ready("main_01_soil"))
	FarmStatisticsService.record("soil_till", 2)
	p = NpcManager.quest_progress("main_01_soil")
	_check("翻满 4 格达成", bool(p.get("done", false)) and int(p.get("current", 0)) >= 4, str(p))
	_check("达成后可交付", NpcManager.quest_ready("main_01_soil"))


# ---------------------------------------------------------------- 结算
func _test_deliver_rewards() -> void:
	print("[Q3] 交付结算与幂等")
	var before := EconomyManager.money
	var rel_before := NpcManager.relationship_score("dad")
	var r := NpcManager.deliver_quest("main_01_soil")
	_check("交付成功", bool(r.get("ok", false)), str(r))
	_check("报酬 60 金到账", EconomyManager.money == before + 60, "%d -> %d" % [before, EconomyManager.money])
	_check("父亲关系 +6", NpcManager.relationship_score("dad") == rel_before + 6,
		"%d -> %d" % [rel_before, NpcManager.relationship_score("dad")])
	_check("状态落 COMPLETED", NpcManager.quest_state_of("main_01_soil") == NpcManager.QUEST_COMPLETED)
	var dup := NpcManager.deliver_quest("main_01_soil")
	_check("重复交付被拒", not bool(dup.get("ok", false)), str(dup))
	_check("主线计数 1", NpcManager.main_done_count() == 1, "%d" % NpcManager.main_done_count())


# ---------------------------------------------------------------- 前置闸门
func _test_requires_gate() -> void:
	print("[Q4] 前置闸门与链式推进")
	var blocked := NpcManager.accept_quest("main_03_harvest")
	_check("跳过前一环接不了", not bool(blocked.get("ok", false)), str(blocked))
	var nxt := NpcManager.current_main_quest()
	_check("当前该做的是第二件", String(nxt.get("id", "")) == "main_02_plant", String(nxt.get("id", "")))
	var ok2 := NpcManager.accept_quest("main_02_plant")
	_check("前一环完成后能接第二件", bool(ok2.get("ok", false)), str(ok2))
	FarmStatisticsService.record("crop_planted", 6)
	_check("种满 6 格可交", NpcManager.quest_ready("main_02_plant"))
	var d := NpcManager.deliver_quest("main_02_plant")
	_check("第二件交付成功", bool(d.get("ok", false)), str(d))
	_check("主线计数 2", NpcManager.main_done_count() == 2)


# ---------------------------------------------------------------- 建筑目标
func _test_building_goal() -> void:
	print("[Q5] 建筑目标（读实时状态）")
	_force_accept("main_05_coop")
	var p := NpcManager.quest_progress("main_05_coop")
	_check("没建时进度 0/1", int(p.get("current", -1)) == 0, str(p))
	_check("没建时不能交", not NpcManager.quest_ready("main_05_coop"))
	BuildingManager.force_place("chicken_coop", Vector2i(4, 8))
	p = NpcManager.quest_progress("main_05_coop")
	_check("建成后进度 1/1", int(p.get("current", -1)) == 1 and bool(p.get("done", false)), str(p))
	_check("建成后可交付", NpcManager.quest_ready("main_05_coop"))


# ---------------------------------------------------------------- 畜牧目标
func _test_animal_goal() -> void:
	print("[Q6] 畜牧目标")
	_force_accept("main_06_chicken")
	EconomyManager.money = 5000
	var p := NpcManager.quest_progress("main_06_chicken")
	_check("没鸡时 0/2", int(p.get("current", -1)) == 0, str(p))
	var bought := 0
	for _i in range(2):
		if bool(AnimalManager.buy("chicken").get("ok", false)):
			bought += 1
	_check("买进 2 只鸡", bought == 2, "%d" % bought)
	p = NpcManager.quest_progress("main_06_chicken")
	_check("两只鸡达成 2/2", int(p.get("current", -1)) >= 2 and bool(p.get("done", false)), str(p))


# ---------------------------------------------------------------- 旧式委托
func _test_legacy_quest() -> void:
	print("[Q7] 旧式物品委托仍然可用")
	var acc := NpcManager.accept_quest("dad_corn_order")
	_check("能接玉米委托", bool(acc.get("ok", false)), str(acc))
	_check("没货不能交", not NpcManager.quest_ready("dad_corn_order"))
	InventoryManager.add_item("crop_corn", 3)
	_check("凑齐 3 根玉米可交", NpcManager.quest_ready("dad_corn_order"))
	var before := InventoryManager.get_count("crop_corn")
	var r := NpcManager.deliver_quest("dad_corn_order")
	_check("交付成功", bool(r.get("ok", false)), str(r))
	_check("扣掉 3 根玉米", InventoryManager.get_count("crop_corn") == before - 3)


# ---------------------------------------------------------------- 存档
func _test_save_roundtrip() -> void:
	print("[Q8] 存档往返")
	var blob := NpcManager.serialize()
	var base_before: Dictionary = (NpcManager.quest_state.get("main_01_soil", {}) as Dictionary).get("baseline", {})
	NpcManager.deserialize(blob)
	_check("交付状态保留", NpcManager.quest_state_of("main_01_soil") == NpcManager.QUEST_COMPLETED)
	var base_after: Dictionary = (NpcManager.quest_state.get("main_01_soil", {}) as Dictionary).get("baseline", {})
	_check("基线跟着存档走", base_after == base_before, "%s vs %s" % [str(base_after), str(base_before)])
	_check("存档往返后主线计数不变", NpcManager.main_done_count() == 2, "%d" % NpcManager.main_done_count())


# ---------------------------------------------------------------- 对话驱动
func _test_dialogue_chain() -> void:
	print("[Q9] 对话驱动：父母给任务、收任务")
	_fresh()
	_at(9 * 60)
	var pick := NpcManager.pick_dialogue("dad")
	_check("父亲先提主线（优先级压过寒暄）", String(pick.get("id", "")) == "dad_main_01",
		String(pick.get("id", "")))
	var talk := NpcManager.talk("dad", "warehouse")
	_check("能和父亲说上话", bool(talk.get("ok", false)), str(talk))
	var ch := NpcManager.choose("dad", 0)
	_check("选项接下了翻地", bool(ch.get("ok", false)), str(ch))
	_check("接取后状态 ACCEPTED", NpcManager.quest_state_of("main_01_soil") == NpcManager.QUEST_ACCEPTED)
	# 没翻完之前，父亲给的是催促而不是收任务
	var pick2 := NpcManager.pick_dialogue("dad")
	_check("没办完时父亲只催进度", String(pick2.get("id", "")) == "dad_main_01_nudge",
		String(pick2.get("id", "")))
	FarmStatisticsService.record("soil_till", 4)
	var pick3 := NpcManager.pick_dialogue("dad")
	_check("办完之后父亲要验收", String(pick3.get("id", "")) == "dad_main_02", String(pick3.get("id", "")))
	NpcManager.talk("dad", "warehouse")
	var ch2 := NpcManager.choose("dad", 0)
	_check("一句话同时交差并接下一件", bool(ch2.get("ok", false)), str(ch2))
	_check("第一件已交付", NpcManager.quest_state_of("main_01_soil") == NpcManager.QUEST_COMPLETED)
	_check("第二件已接下", NpcManager.quest_state_of("main_02_plant") == NpcManager.QUEST_ACCEPTED)
