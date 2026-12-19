extends Node
## v1.61.0 周常模板池 200 周期模拟：
## 每周三家都有单 / 需求物与数量落在池内 / 季节与 min_day 过滤生效 /
## 奖励公式一致 / 同期重复解析完全一致 / 200 周里确实轮换出多种物品
## 运行：godot --headless --path <project> res://tests/test_town_commission_pool.tscn

const BLOCKS := 200
const PERIOD := 7

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 周常模板池 200 周期模拟 ========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	_fresh()
	_test_200_blocks()
	_test_determinism()
	_test_legacy_matches_group()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 模板池模拟通过 %d / 失败 %d ========" % [passed, failed])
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
	TimeManager.total_minutes = 9 * 60
	TimeManager.world_minutes_total = 9 * 60
	EconomyManager.reset()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	NpcManager.reset_new_game()
	NpcManager.ensure_loaded()


func _at_day(day: int) -> void:
	TimeManager.day_index = day
	TimeManager.day = day + 1
	TimeManager.world_minutes_total = day * 1440 + 9 * 60
	TimeManager.total_minutes = 9 * 60


func _entry_of(tpl: Dictionary, iid: String) -> Dictionary:
	for raw in tpl.get("pool", []):
		if String((raw as Dictionary).get("id", "")) == iid:
			return raw
	return {}


func _season_of(day: int) -> int:
	return int(day / TimeManager.DAYS_PER_SEASON) % 4


func _eligible(entry: Dictionary, day: int) -> bool:
	if entry.has("min_day") and day < int(entry["min_day"]):
		return false
	if entry.has("seasons"):
		var hit := false
		for sv in entry["seasons"]:
			if int(sv) == _season_of(day):
				hit = true
		return hit
	return true


func _test_200_blocks() -> void:
	print("[P1] 200 个周期逐周检查")
	var groups: Array = NpcManager.commission_groups.keys()
	groups.sort()
	_check("共 3 个模板组", groups.size() == 3, str(groups))
	var items_by_group := {}
	var templates_by_group := {}
	var empty_defs := 0
	var bad_item := 0
	var bad_range := 0
	var bad_reward := 0
	var bad_tokens := 0
	var bad_season := 0
	var missing_week := 0
	var all_same_week := 0
	for block in range(BLOCKS):
		_at_day(block * PERIOD + 1)
		var week_items: Array = []
		for gid in groups:
			var qid := NpcManager.cycle_group_instance_id(String(gid))
			var def := NpcManager.quest_def(qid)
			if def.is_empty():
				empty_defs += 1
				continue
			var g: Dictionary = NpcManager.commission_groups[gid]
			var tpl_id := String(def.get("template_id", ""))
			if not (g.get("templates", []) as Array).has(tpl_id):
				bad_tokens += 1
			if not templates_by_group.has(gid):
				templates_by_group[gid] = {}
			(templates_by_group[gid] as Dictionary)[tpl_id] = true
			var deliver: Dictionary = def.get("deliver", {})
			var iid := String(deliver.keys()[0]) if deliver.size() == 1 else ""
			var cnt := int(deliver.get(iid, 0))
			var tpl: Dictionary = NpcManager.commission_defs[tpl_id]
			var entry := _entry_of(tpl, iid)
			if iid == "" or entry.is_empty() or InventoryManager.get_def(iid).is_empty():
				bad_item += 1
				continue
			if cnt < int(entry.get("min", 0)) or cnt > int(entry.get("max", 0)):
				bad_range += 1
			# 池里还有符合季节/天数的选项时，抽中的必须也符合
			var any_ok := false
			for raw in tpl.get("pool", []):
				if _eligible(raw, block * PERIOD):
					any_ok = true
					break
			if any_ok and not _eligible(entry, block * PERIOD):
				bad_season += 1
			var want_reward := int(entry.get("unit", 0)) * cnt + int(tpl.get("wage_base", 20))
			if int(def.get("reward_money", -1)) != want_reward:
				bad_reward += 1
			for key in ["desc", "hint"]:
				if String(def.get(key, "")).find("{") >= 0:
					bad_tokens += 1
			if not items_by_group.has(gid):
				items_by_group[gid] = {}
			(items_by_group[gid] as Dictionary)[iid] = true
			week_items.append(iid)
		if week_items.size() < 3:
			missing_week += 1
		elif week_items[0] == week_items[1] and week_items[1] == week_items[2]:
			all_same_week += 1
	_check("200 周内没有解析失败", empty_defs == 0, str(empty_defs))
	_check("每周三家都有单", missing_week == 0, str(missing_week))
	_check("需求物都是已注册物品", bad_item == 0, str(bad_item))
	_check("数量都落在池的 min/max 内", bad_range == 0, str(bad_range))
	_check("奖励都等于单价×数量+工钱", bad_reward == 0, str(bad_reward))
	_check("季节与 min_day 过滤生效", bad_season == 0, str(bad_season))
	_check("文案占位符全部替换", bad_tokens == 0, str(bad_tokens))
	_check("不会三家要同一种东西", all_same_week == 0, str(all_same_week))
	# 每条模板在它实际出现的周次里，池中至少有一个当季/已解锁的选项（不靠回退）
	var fallback_weeks := 0
	for block in range(BLOCKS):
		for gid in groups:
			var g2: Dictionary = NpcManager.commission_groups[gid]
			var idx := (block + int(g2.get("rotate", 0))) % (g2.get("templates", []) as Array).size()
			var tid := String((g2.get("templates", []) as Array)[idx])
			var ok := 0
			for raw in (NpcManager.commission_defs[tid] as Dictionary).get("pool", []):
				if _eligible(raw, block * PERIOD):
					ok += 1
			if ok == 0:
				fallback_weeks += 1
	_check("200 周里没有一周需要回退整池", fallback_weeks == 0, str(fallback_weeks))
	for gid in groups:
		var seen: Dictionary = items_by_group.get(gid, {})
		_check("%s 200 周抽出了至少 3 种物品" % gid, seen.size() >= 3, str(seen.keys()))
		var tpls: Dictionary = templates_by_group.get(gid, {})
		_check("%s 4 个模板都轮到过" % gid, tpls.size() == 4, str(tpls.keys()))


func _test_determinism() -> void:
	print("[P2] 同期重复解析一致（读档不换单）")
	var groups: Array = NpcManager.commission_groups.keys()
	groups.sort()
	var mismatched := 0
	for block in [0, 1, 2, 13, 57, 199]:
		_at_day(block * PERIOD + 1)
		for gid in groups:
			var qid := NpcManager.cycle_group_instance_id(String(gid))
			var a := NpcManager.quest_def(qid)
			var b := NpcManager.quest_def(qid)
			if str(a.get("deliver", {})) != str(b.get("deliver", {})):
				mismatched += 1
			if int(a.get("reward_money", 0)) != int(b.get("reward_money", 0)):
				mismatched += 1
			if String(a.get("template_id", "")) != String(b.get("template_id", "")):
				mismatched += 1
	_check("重复解析无漂移", mismatched == 0, str(mismatched))


func _test_legacy_matches_group() -> void:
	print("[P3] 旧模板直连与组内抽签结果一致")
	var mismatched := 0
	var checked := 0
	for block in range(0, 60):
		_at_day(block * PERIOD + 1)
		for gid in NpcManager.commission_groups.keys():
			var g: Dictionary = NpcManager.commission_groups[gid]
			for tpl_id in g.get("templates", []):
				var legacy := NpcManager.quest_def("cycle_%s_%d" % [tpl_id, block])
				var group_def := NpcManager.quest_def("cycle_g_%s_%d" % [gid, block])
				if String(group_def.get("template_id", "")) != String(tpl_id):
					continue
				checked += 1
				if str(legacy.get("deliver", {})) != str(group_def.get("deliver", {})):
					mismatched += 1
	_check("组内当期模板与直连解析一致（抽查 %d 次）" % checked, mismatched == 0 and checked > 0,
		"mismatch=%d checked=%d" % [mismatched, checked])