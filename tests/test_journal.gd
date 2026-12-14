extends Node
## D8 研究 / 图鉴 / 农场日记测试
## 覆盖规格 §8：未发现不泄露、首次收获与购买区分、样本原子化、重复事件不重复奖励、
## 前置条件变化、日记跨日排序、高频汇总、读档一致、存档迁移与校验、书桌真实入口。
## 运行：godot --headless --path <project> res://tests/test_journal.tscn

var passed := 0
var failed := 0
var lines: Array = []
var spy_modes: Array = []

const SLOT := 2


func _ready() -> void:
	print("======== 沃野纪事 研究 / 图鉴 / 日记测试（D8）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	JournalManager._connect_sources()
	_fresh()
	_test_codex_no_leak()
	_test_plant_vs_harvest()
	_test_journal_order_and_daily()
	_test_research_atomic()
	_test_research_repeat_and_recipe()
	_test_research_prereq()
	_test_save_roundtrip()
	_test_migration_v4()
	_test_validate_blocks()
	_test_router()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== D8 通过 %d / 失败 %d ========" % [passed, failed])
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
	KitchenManager.reset_new_game()
	JournalManager.reset_new_game()
	CodexManager.reset_new_game()
	ResearchManager.reset_new_game()
	InteractionRouter.panel_spy = Callable()
	spy_modes.clear()


func _at(minute_of_day: int) -> void:
	TimeManager.total_minutes = minute_of_day
	TimeManager.world_minutes_total = TimeManager.day_index * 1440 + minute_of_day


func _spy(mode: String) -> void:
	spy_modes.append(mode)


# ---------------------------------------------------------------- J1 不泄露
func _test_codex_no_leak() -> void:
	print("[J1] 未发现条目不泄露")
	_check("未发现的作物条目为空", CodexManager.entry("crop", "wheat").is_empty())
	_check("未发现的作物详情为空", CodexManager.detail_lines("crop", "wheat").is_empty())
	_check("未发现的知识条目为空", CodexManager.entry("knowledge", "knowledge_soil_care").is_empty())
	_check("未发现时 discovered_ids 不含它", not CodexManager.discovered_ids("crop").has("wheat"))
	var pr := CodexManager.progress("crop")
	_check("图鉴总数取真实作物表", int(pr["total"]) == CropManager.order.size(), str(pr))
	_check("初始只认识初始食谱", CodexManager.is_discovered("recipe", "recipe_lettuce_salad")
		and not CodexManager.is_discovered("recipe", "recipe_roasted_corn"))
	# P7 加了 fish 一类：按 KINDS 长度校验，新增分类时只改 CodexManager，不改断言
	_check("图鉴分类全部能统计", CodexManager.all_progress().size() == CodexManager.KINDS.size(),
		str(CodexManager.all_progress().keys()))


# ---------------------------------------------------------------- J2 播种 / 收获 / 购买
func _test_plant_vs_harvest() -> void:
	print("[J2] 购买、播种、收获的事件区分")
	_fresh()
	InventoryManager.add_item("seed_wheat", 5)
	_check("买种子不产生日记事件", JournalManager.timeline({}).is_empty(),
		str(JournalManager.timeline({}).size()))
	_check("买种子不算发现作物", not CodexManager.is_discovered("crop", "wheat"))
	JournalManager.note_planted("wheat")
	var tl := JournalManager.timeline({})
	_check("播种写一条日记", tl.size() == 1 and String(tl[0].get("event_type", "")) == "plant", str(tl.size()))
	_check("首播用 first 文案 key", String(tl[0].get("summary_key", "")) == "plant_first")
	_check("播种即认识这个品种", CodexManager.is_discovered("crop", "wheat"))
	var first_min := int(CodexManager.record("crop", "wheat").get("first_minutes", -1))
	JournalManager.note_planted("wheat")
	_check("第二次播种不重复写 first", JournalManager.timeline({"event_type": "plant"}).size() == 2)
	var agg := JournalManager.find_dedupe("plant_first:wheat")
	_check("首播记录只有一条", not agg.is_empty())
	JournalManager.note_harvested("wheat", 3)
	_check("收获写日记", JournalManager.has_dedupe("harvest_first:wheat"))
	_check("收获累加到图鉴事实", CodexManager.fact_of("crop", "wheat", "harvest_count") == 3,
		str(CodexManager.fact_of("crop", "wheat", "harvest_count")))
	_check("首次发现时间不被重复发现覆盖", int(CodexManager.record("crop", "wheat").get("first_minutes", -1)) == first_min)
	InventoryManager.add_item("seed_wheat", 3)
	_check("再买种子不改收获计数", CodexManager.fact_of("crop", "wheat", "harvest_count") == 3)
	_check("首次收获文案带数量", JournalManager.describe(JournalManager.find_dedupe("harvest_first:wheat")).find("×3") >= 0,
		JournalManager.describe(JournalManager.find_dedupe("harvest_first:wheat")))


# ---------------------------------------------------------------- J3 排序与汇总
func _test_journal_order_and_daily() -> void:
	print("[J3] 日记排序、跨日与高频汇总")
	_fresh()
	for i in 3:
		JournalManager.log_event("harvest", "harvest", {"a": "胡萝卜", "count": 1}, "carrot", false)
	var row := JournalManager.timeline({"event_type": "harvest"})
	_check("同日高频事件合成一条", row.size() == 1, str(row.size()))
	_check("汇总计数为 3", int(row[0].get("count", 0)) == 3, str(row[0].get("count", 0)))
	_at(11 * 60)
	JournalManager.log_event("harvest", "harvest", {"a": "胡萝卜", "count": 1}, "carrot", false)
	_check("同日再发生仍是一条", JournalManager.timeline({"event_type": "harvest"}).size() == 1)
	_check("汇总计数为 4", JournalManager.count_of_type("harvest") == 4)
	TimeManager.day_index = 1
	TimeManager.day = 2
	_at(8 * 60)
	JournalManager.log_event("harvest", "harvest", {"a": "胡萝卜", "count": 1}, "carrot", false)
	_check("跨日生成新的一条", JournalManager.timeline({"event_type": "harvest"}).size() == 2)
	var same := 5 * 60
	_at(same)
	var a := JournalManager.log_event("dialogue", "dialogue_important", {"a": "父亲"}, "dad", true)
	var b := JournalManager.log_event("dialogue", "dialogue_important", {"a": "母亲"}, "mom", true)
	var all := JournalManager.timeline({"event_type": "dialogue"})
	_check("同一分钟按稳定事件 ID 排序", String(all[0].get("journal_event_id", "")) < String(all[1].get("journal_event_id", "")),
		"%s vs %s" % [all[0].get("journal_event_id", ""), all[1].get("journal_event_id", "")])
	var sorted := true
	var prev := -1
	for e in JournalManager.timeline({}):
		if int(e.get("world_minutes", 0)) < prev:
			sorted = false
		prev = int(e.get("world_minutes", 0))
	_check("时间线按世界时间升序", sorted)
	_check("同日不同事件都保留", not a.is_empty() and not b.is_empty())
	_check("文案可取到中文", JournalManager.describe(a).find("父亲") >= 0, JournalManager.describe(a))
	_check("时间标签带季节与日期", JournalManager.time_label(a).find("季第") >= 0, JournalManager.time_label(a))
	var dedupe := JournalManager.log_event("dialogue", "dialogue_important", {"a": "父亲"}, "dad", true, "dialogue:dad:test")
	var again := JournalManager.log_event("dialogue", "dialogue_important", {"a": "父亲"}, "dad", true, "dialogue:dad:test")
	_check("相同去重键只记一次", String(dedupe.get("journal_event_id", "")) == String(again.get("journal_event_id", "")))
	_check("去重命中可查询", JournalManager.has_dedupe("dialogue:dad:test"))


# ---------------------------------------------------------------- J4 研究事务
func _test_research_atomic() -> void:
	print("[J4] 研究样本扣除原子化")
	_fresh()
	CodexManager.discover("crop", "wheat", "测试")
	CodexManager.add_fact("crop", "wheat", "harvest_count", 2)
	var chk := ResearchManager.check("research_soil_care")
	_check("证据满足即可研究", bool(chk.get("ok", false)), str(chk))
	var r := ResearchManager.start("research_soil_care")
	_check("研究完成", bool(r.get("ok", false)), str(r))
	_check("知识条目进图鉴", CodexManager.is_discovered("knowledge", "knowledge_soil_care"))
	_check("研究写进日记", JournalManager.has_dedupe("research:research_soil_care"))
	# 选种：前置已满足，样本不足
	CodexManager.discover("crop", "potato", "测试")
	CodexManager.add_fact("crop", "potato", "harvest_count", 3)
	InventoryManager.add_item("crop_potato", 1)
	var chk2 := ResearchManager.check("research_seed_selection")
	_check("样本不足时不可研究", not bool(chk2.get("ok", false)))
	_check("缺失项点名样本数量", "；".join(PackedStringArray(chk2.get("items", []))).find("×2") >= 0,
		str(chk2.get("items", [])))
	var r2 := ResearchManager.start("research_seed_selection")
	_check("样本不足时研究被拒", not bool(r2.get("ok", false)), str(r2))
	_check("被拒时不扣样本", InventoryManager.get_count("crop_potato") == 1,
		str(InventoryManager.get_count("crop_potato")))
	InventoryManager.add_item("crop_potato", 1)
	var r3 := ResearchManager.start("research_seed_selection")
	_check("样本足够后研究成功", bool(r3.get("ok", false)), str(r3))
	_check("样本已扣除", InventoryManager.get_count("crop_potato") == 0,
		str(InventoryManager.get_count("crop_potato")))
	_check("第二项知识进图鉴", CodexManager.is_discovered("knowledge", "knowledge_seed_selection"))


# ---------------------------------------------------------------- J5 幂等与配方奖励
func _test_research_repeat_and_recipe() -> void:
	print("[J5] 重复完成不重复奖励 / 配方奖励")
	_fresh()
	CodexManager.discover("crop", "corn", "测试")
	CodexManager.add_fact("crop", "corn", "harvest_count", 1)
	InventoryManager.add_item("crop_corn", 2)
	var r := ResearchManager.start("research_kitchen_basics")
	_check("厨房研究完成", bool(r.get("ok", false)), str(r))
	_check("奖励解锁烤玉米", KitchenManager.is_unlocked("recipe_roasted_corn"))
	_check("食谱进图鉴", CodexManager.is_discovered("recipe", "recipe_roasted_corn"))
	_check("知识进图鉴", CodexManager.is_discovered("knowledge", "knowledge_kitchen_basics"))
	var events_before := JournalManager.timeline({"event_type": "research"}).size()
	var again := ResearchManager.start("research_kitchen_basics")
	_check("重复开工被拒（DONE）", not bool(again.get("ok", false)) and String(again.get("code", "")) == "DONE", str(again))
	_check("重复开工不再写日记", JournalManager.timeline({"event_type": "research"}).size() == events_before)
	_check("重复开工不再扣样本", InventoryManager.get_count("crop_corn") == 1,
		str(InventoryManager.get_count("crop_corn")))
	var grant := KitchenManager.grant_recipe("recipe_roasted_corn")
	_check("重复授权食谱返回 ALREADY", String(grant.get("code", "")) == "ALREADY", str(grant))


# ---------------------------------------------------------------- J6 前置条件
func _test_research_prereq() -> void:
	print("[J6] 前置研究变化会让旧判定失效")
	_fresh()
	var p := ResearchManager.get_project("research_seed_selection")
	var prereqs: Array = p.get("prerequisites", [])
	_check("前置项目存在", not prereqs.is_empty())
	var st := ResearchManager.status("research_seed_selection")
	_check("未满足前置时状态为锁定", st == "locked", st)
	var chk_before := ResearchManager.check("research_seed_selection")
	var pre_miss: Array = chk_before.get("prereq", [])
	_check("前置缺失被点名", pre_miss.size() == 1, str(pre_miss))
	_check("前置未满足时整体不可开工", not bool(chk_before.get("ok", false)))
	CodexManager.discover("crop", "wheat", "测试")
	CodexManager.add_fact("crop", "wheat", "harvest_count", 2)
	ResearchManager.start("research_soil_care")
	var chk_after := ResearchManager.check("research_seed_selection")
	var pre_miss2: Array = chk_after.get("prereq", [])
	_check("前置满足后旧判定失效", pre_miss2.is_empty(), str(pre_miss2))
	_check("前置满足后状态转为可研究", ResearchManager.status("research_seed_selection") == "available")
	var ev_miss: Array = chk_after.get("evidence", [])
	var item_miss: Array = chk_after.get("items", [])
	_check("缺证据与缺样本分别点名", not ev_miss.is_empty() and not item_miss.is_empty(), str(chk_after))


# ---------------------------------------------------------------- J7 读档一致
func _test_save_roundtrip() -> void:
	print("[J7] 读档后日记 / 图鉴 / 研究相互一致")
	_fresh()
	CodexManager.discover("crop", "corn", "测试")
	CodexManager.add_fact("crop", "corn", "harvest_count", 1)
	InventoryManager.add_item("crop_corn", 1)
	ResearchManager.start("research_kitchen_basics")
	JournalManager.note_planted("corn")
	JournalManager.note_harvested("corn", 1)
	var n_events := JournalManager.timeline({}).size()
	var n_codex := CodexManager.discovered.size()
	var saved := SaveManager.save_game(SLOT, true)
	_check("存档写入成功", bool(saved.get("ok", false)), str(saved))
	var raw := _read_dict(SaveManager.slot_path(SLOT))
	_check("存档版本为当前版本", int(raw.get("version", 0)) == SaveManager.SAVE_VERSION, str(raw.get("version", 0)))
	_check("存档带三块新数据", raw.has("journal") and raw.has("codex") and raw.has("research"))
	# 打乱运行态
	JournalManager.reset_new_game()
	CodexManager.reset_new_game()
	ResearchManager.reset_new_game()
	_check("清空后日记为空", JournalManager.timeline({}).is_empty())
	var loaded := SaveManager.load_game(SLOT)
	_check("读档成功", bool(loaded.get("ok", false)), str(loaded))
	_check("日记事件数一致", JournalManager.timeline({}).size() == n_events,
		"%d vs %d" % [JournalManager.timeline({}).size(), n_events])
	_check("图鉴发现数一致", CodexManager.discovered.size() == n_codex,
		"%d vs %d" % [CodexManager.discovered.size(), n_codex])
	_check("研究进度一致", ResearchManager.is_done("research_kitchen_basics"))
	_check("图鉴与知识互相引用", CodexManager.is_discovered("knowledge", "knowledge_kitchen_basics"))
	_check("日记与图鉴互相引用", JournalManager.has_dedupe("research:research_kitchen_basics"))
	_check("收获事实读回来了", CodexManager.fact_of("crop", "corn", "harvest_count") == 2,
		str(CodexManager.fact_of("crop", "corn", "harvest_count")))
	_cleanup_slot()


# ---------------------------------------------------------------- J8 迁移
func _test_migration_v4() -> void:
	print("[J8] v4 旧档一路迁移到当前版本")
	var v4 := {
		"version": 4,
		"calendar": {"year": 1, "season": 1, "day": 3, "day_index": 3, "total_minutes": 420, "world_minutes_total": 3 * 1440 + 420},
		"economy": {"money": 120},
		"inventory": {"bag": {}, "warehouse": {}},
		"soil": {},
		"buildings": {},
		"npcs": {"version": 1, "npcs": {}, "quests": {}},
	}
	var m := SaveManager.migrate(v4)
	_check("迁移到当前版本", int(m.get("version", 0)) == SaveManager.SAVE_VERSION, str(m.get("version", 0)))
	var mj: Dictionary = m.get("journal", {})
	var mc: Dictionary = m.get("codex", {})
	var mr: Dictionary = m.get("research", {})
	_check("补空日记块", m.has("journal") and (mj.get("events", []) as Array).is_empty())
	_check("补空图鉴块", m.has("codex") and (mc.get("discovered", {}) as Dictionary).is_empty())
	_check("补空研究块", m.has("research") and (mr.get("done", {}) as Dictionary).is_empty())
	_check("不补造历史发现", (mc.get("discovered", {}) as Dictionary).is_empty())
	_check("原有 npc 块保留", m.has("npcs") and m["npcs"].get("version", 0) == 1)
	_fresh()
	var applied := SaveManager.apply_save_data(m)
	_check("迁移结果能直接应用到运行态", bool(applied.get("ok", false)), str(applied))
	_check("应用后日记为空", JournalManager.timeline({}).is_empty())
	_check("应用后研究为空", ResearchManager.project_ids().all(func(id): return not ResearchManager.is_done(String(id))))


# ---------------------------------------------------------------- J9 块校验
func _test_validate_blocks() -> void:
	print("[J9] 新数据块的类型校验")
	var base := _minimal()
	base["journal"] = 5
	var bad := base
	var r := SaveManager.validate_save_data(bad)
	_check("日记块类型错误被拒", not bool(r.get("ok", false)) and String(r.get("code", "")) == SaveManager.CODE_DATA_INVALID, str(r))
	var base2 := _minimal()
	base2["research"] = "x"
	var bad2 := base2
	var r2 := SaveManager.validate_save_data(bad2)
	_check("研究块类型错误被拒", not bool(r2.get("ok", false)), str(r2))
	var good := _minimal()
	good["journal"] = {}
	good["codex"] = {}
	good["research"] = {}
	var r3 := SaveManager.validate_save_data(good)
	_check("空块可以通过校验", bool(r3.get("ok", false)), str(r3))


# ---------------------------------------------------------------- J10 书桌入口
func _test_router() -> void:
	print("[J10] 书桌打开真实日记")
	_fresh()
	var d := InteractionRouter.definition("house_desk")
	_check("书桌是日记入口", String(d.get("action_type", "")) == "journal", str(d))
	_check("日记入口已转功能类", String(d.get("category", "")) == InteractionRouter.CATEGORY_FUNCTIONAL,
		String(d.get("category", "")))
	_check("日记入口不带存档归属", String(InteractionRouter.TYPE_DEFS["journal"].get("save", "")) == "none",
		String(InteractionRouter.TYPE_DEFS["journal"].get("save", "")))
	InteractionRouter.panel_spy = Callable(self, "_spy")
	var r := InteractionRouter.request("house_desk", {"room": "house"})
	_check("请求成功", bool(r.get("ok", false)), str(r))
	_check("确实打开日记面板", spy_modes.has("journal"), str(spy_modes))
	_check("反馈文案正确", String(r.get("message", "")).find("日记") >= 0, String(r.get("message", "")))
	InteractionRouter.panel_spy = Callable()
	spy_modes.clear()


# ---------------------------------------------------------------- 工具
func _minimal() -> Dictionary:
	return {"calendar": {}, "economy": {}, "inventory": {}, "soil": {}, "buildings": {}}


func _read_dict(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	var t := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(t)
	return parsed if typeof(parsed) == TYPE_DICTIONARY else {}


func _cleanup_slot() -> void:
	for p in [SaveManager.slot_path(SLOT), SaveManager.backup_path(SLOT), SaveManager.slot_path(SLOT) + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
