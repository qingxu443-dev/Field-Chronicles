extends Node
## KX-10 品质第五步：委托按成色收货
## 覆盖：数据门槛、数量够但成色不够必须拒、只扣达标批次且先扣低档、
##      无门槛委托行为不变、图鉴记最高成色只升不降、详情页出现成色行。
## 运行：godot --headless --path <project> res://tests/test_quest_quality.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 委托品质门槛测试（KX-10）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_data()
	_test_blocked_by_quality()
	_test_partial_quality()
	_test_pass_and_consume()
	_test_lowest_tier_first()
	_test_no_req_unchanged()
	_test_codex_best()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 委托品质门槛通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	NpcManager.reset_new_game()
	RoomStateManager.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})


func _give(item_id: String, n: int, quality: String) -> void:
	InventoryManager.add_batch_to("bag", item_id, n, 0, "test", quality)


# ---------------------------------------------------------------- Q1 数据
func _test_data() -> void:
	print("[Q1] 委托数据")
	_check("埃莉诺的委托存在", not NpcManager.quest_def("town_eleanor_bread").is_empty())
	var req := NpcManager.quest_quality_req("town_eleanor_bread")
	_check("门槛写成 fine", String(req.get("bread", "")) == "fine", str(req))
	_check("托马斯要卓越果酱",
		String(NpcManager.quest_quality_req("town_bennett_jam").get("jam", "")) == "prime")
	_check("普通家庭委托没有门槛",
		NpcManager.quest_quality_req("dad_corn_order").is_empty(),
		str(NpcManager.quest_quality_req("dad_corn_order")))
	_check("埃莉诺的接取对话在数据里", _has_dialogue("eleanor_bread_offer"))
	_check("埃莉诺的交付对话以 quest_ready 为条件", _dialogue_cond("eleanor_bread_done", "quest_ready") == "town_eleanor_bread")
	# 真实路径：去村镇找埃莉诺说话，第一条应该是这条 offer（不是闲聊）
	var pick := NpcManager.pick_dialogue("eleanor_whitaker")
	_check("和埃莉诺说话会先弹接委托", String(pick.get("id", "")) == "eleanor_bread_offer",
		String(pick.get("id", "")))
	var pick2 := NpcManager.pick_dialogue("thomas_bennett")
	_check("和托马斯说话会先弹接委托", String(pick2.get("id", "")) == "bennett_jam_offer",
		String(pick2.get("id", "")))


func _has_dialogue(id: String) -> bool:
	NpcManager.ensure_loaded()
	for e in NpcManager.dialogue_defs:
		if String((e as Dictionary).get("id", "")) == id:
			return true
	return false


func _dialogue_cond(id: String, key: String) -> String:
	NpcManager.ensure_loaded()
	for e in NpcManager.dialogue_defs:
		var d: Dictionary = e
		if String(d.get("id", "")) != id:
			continue
		return String((d.get("conditions", {}) as Dictionary).get(key, ""))
	return ""


# ---------------------------------------------------------------- Q2 成色不够必须拒
func _test_blocked_by_quality() -> void:
	print("[Q2] 数量够、成色不够")
	_fresh()
	_give("bread", 3, "common")
	NpcManager.accept_quest("town_eleanor_bread")
	_check("三份普通面包：不认为可交", not NpcManager.quest_ready("town_eleanor_bread"))
	var r: Dictionary = NpcManager.deliver_quest("town_eleanor_bread")
	_check("交付被拒并说明成色不够", String(r.get("code", "")) == "QUEST_QUALITY_SHORT", str(r))
	_check("拒收时提示里点名要精致", String(r.get("message", "")).contains("精致"), String(r.get("message", "")))
	_check("拒收不扣东西", InventoryManager.get_count("bread") == 3, str(InventoryManager.get_count("bread")))
	_check("委托仍是进行中", NpcManager.quest_state_of("town_eleanor_bread") == NpcManager.QUEST_ACCEPTED)


# ---------------------------------------------------------------- Q3 部分够
func _test_partial_quality() -> void:
	print("[Q3] 只够一部分")
	_fresh()
	_give("bread", 2, "fine")
	_give("bread", 2, "common")
	NpcManager.accept_quest("town_eleanor_bread")
	_check("2 精致不够 3 份", not NpcManager.quest_ready("town_eleanor_bread"))
	var short := NpcManager.quest_quality_shortfall("town_eleanor_bread")
	_check("说明里报出够档数量 2", short.size() == 1 and String(short[0]).contains("只有 2"), str(short))


# ---------------------------------------------------------------- Q4 成功交付
func _test_pass_and_consume() -> void:
	print("[Q4] 成色达标交付")
	_fresh()
	_give("bread", 3, "fine")
	_give("bread", 1, "common")
	NpcManager.accept_quest("town_eleanor_bread")
	_check("可交付", NpcManager.quest_ready("town_eleanor_bread"))
	var money0 := EconomyManager.money
	var r2: Dictionary = NpcManager.deliver_quest("town_eleanor_bread")
	_check("交付成功", bool(r2.get("ok", false)), str(r2))
	_check("只扣达标的三份，普通的那份留着", InventoryManager.get_count("bread") == 1,
		str(InventoryManager.get_count("bread")))
	_check("剩下的仍是普通档", InventoryManager.quality_in("bag", "bread") == "common",
		InventoryManager.quality_in("bag", "bread"))
	_check("奖励到账 180", EconomyManager.money == money0 + 180, str(EconomyManager.money - money0))
	_check("委托结清", NpcManager.quest_state_of("town_eleanor_bread") == NpcManager.QUEST_COMPLETED)


# ---------------------------------------------------------------- Q5 先扣低档
func _test_lowest_tier_first() -> void:
	print("[Q5] 达标批次里先扣低档")
	_fresh()
	_give("bread", 3, "fine")
	_give("bread", 2, "perfect")
	NpcManager.accept_quest("town_eleanor_bread")
	_check("可交付", NpcManager.quest_ready("town_eleanor_bread"))
	NpcManager.deliver_quest("town_eleanor_bread")
	_check("三份精致被扣走", InventoryManager.quality_count_at_least("bag", "bread", "fine") == 2,
		str(InventoryManager.quality_count_at_least("bag", "bread", "fine")))
	_check("完美品一个没动", InventoryManager.quality_count_at_least("bag", "bread", "perfect") == 2,
		str(InventoryManager.quality_count_at_least("bag", "bread", "perfect")))
	_check("背包总数 2", InventoryManager.get_count("bread") == 2, str(InventoryManager.get_count("bread")))


# ---------------------------------------------------------------- Q6 无门槛不变
func _test_no_req_unchanged() -> void:
	print("[Q6] 没有门槛的委托照旧")
	_fresh()
	_give("crop_corn", 3, "UNKNOWN")
	NpcManager.accept_quest("dad_corn_order")
	_check("普通委托可交", NpcManager.quest_ready("dad_corn_order"))
	var r3: Dictionary = NpcManager.deliver_quest("dad_corn_order")
	_check("普通委托交付成功", bool(r3.get("ok", false)), str(r3))
	_check("玉米扣完", InventoryManager.get_count("crop_corn") == 0)
	_check("未定级的库存不算高档货",
		InventoryManager.quality_count_at_least("bag", "crop_corn", "common") == 0)


# ---------------------------------------------------------------- Q7 图鉴最高成色
func _test_codex_best() -> void:
	print("[Q7] 图鉴记最高成色")
	_fresh()
	CodexManager.discover("recipe", "salad_lettuce", "测试")
	var r1 := CodexManager.raise_fact("recipe", "salad_lettuce", "best_quality", 2)
	_check("首次写入 2", r1 == 2, str(r1))
	var r2 := CodexManager.raise_fact("recipe", "salad_lettuce", "best_quality", 1)
	_check("更低的档位不覆盖（还是 2）", r2 == 2, str(r2))
	_check("读回来仍是 2", CodexManager.fact_of("recipe", "salad_lettuce", "best_quality") == 2)
	CodexManager.raise_fact("recipe", "salad_lettuce", "best_quality", 5)
	_check("更高档位会刷新到 5", CodexManager.fact_of("recipe", "salad_lettuce", "best_quality") == 5)
	var dl := CodexManager.detail_lines("recipe", "salad_lettuce")
	var has_line := false
	for line in dl:
		if String(line).contains("做过的最好成色"):
			has_line = true
	_check("详情页出现成色行", has_line, str(dl))
	_check("未发现的条目不会被写入",
		CodexManager.raise_fact("recipe", "not_exist_recipe", "best_quality", 3) == 0)
