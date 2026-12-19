extends Node
## v1.62.0 社区餐食扩容：200 周时令单抽签模拟
## 每周固定 2 条时令单、同季不重复、数量与报酬公式一致、组合餐桌按季挂出、
## 8 个模板 200 周全部轮到、重复解析不漂移、锅数成长阈值单调
## 运行：godot --headless --path <project> res://tests/test_community_kitchen_pool.tscn

const BLOCKS := 200

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 社区餐食扩容 200 周模拟 ========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	CommunityKitchenManager.ensure_loaded()
	_test_data_shape()
	_test_200_weeks()
	_test_growth()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 社区餐食扩容模拟通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _at(day: int) -> void:
	TimeManager.day_index = day
	TimeManager.day = day + 1
	TimeManager.world_minutes_total = day * 1440 + 9 * 60
	TimeManager.total_minutes = 9 * 60


func _price(item_id: String) -> int:
	return int(InventoryManager.get_def(item_id).get("price", 0))


func _test_data_shape() -> void:
	print("[CP1] 数据形状")
	_check("11 道公共食谱", CommunityKitchenManager.recipe_ids().size() == 11,
		str(CommunityKitchenManager.recipe_ids()))
	_check("8 条时令池模板", CommunityKitchenManager.order_pool.size() == 8,
		str(CommunityKitchenManager.order_pool.size()))
	_check("每周抽 2 条", CommunityKitchenManager.pool_draw == 2, str(CommunityKitchenManager.pool_draw))
	_check("2 桌组合", CommunityKitchenManager.combo_ids().size() == 2,
		str(CommunityKitchenManager.combo_ids()))
	var seasonal := 0
	for rid in CommunityKitchenManager.recipe_ids():
		var r := CommunityKitchenManager.get_recipe(String(rid))
		if not (r.get("seasons", []) as Array).is_empty():
			seasonal += 1
		_check("%s 产出已注册" % rid,
			not InventoryManager.get_def(String(r.get("item", ""))).is_empty(), String(r.get("item", "")))
		for raw in r.get("inputs", []):
			var iid := String((raw as Dictionary).get("item", ""))
			_check("%s 原料 %s 已注册" % [rid, iid],
				not InventoryManager.get_def(iid).is_empty(), iid)
	_check("其中 8 道是时令菜", seasonal == 8, str(seasonal))
	# 每个季节都至少 2 条时令单，抽 2 条不会断档
	for season in range(4):
		var n := 0
		for raw2 in CommunityKitchenManager.order_pool:
			var t: Dictionary = raw2
			for sv in t.get("seasons", []):
				if int(sv) == season:
					n += 1
					break
		_check("%s季至少 2 条时令单" % CommunityKitchenManager.SEASON_NAMES[season], n >= 2, str(n))


func _test_200_weeks() -> void:
	print("[CP2] 200 周逐周检查")
	var seen_templates := {}
	var seen_combos := {}
	var bad_size := 0
	var bad_season := 0
	var dup_same_week := 0
	var bad_item := 0
	var bad_reward := 0
	var bad_count := 0
	var bad_state := 0
	var bad_combo := 0
	var no_orders := 0
	var determinism_bad := 0
	for block in range(BLOCKS):
		var day := block * 7 + 1
		_at(day)
		var draws: Array = CommunityKitchenManager.pool_draws(block)
		if draws.size() != 2:
			bad_size += 1
			continue
		if draws[0] == draws[1]:
			dup_same_week += 1
		if str(draws) != str(CommunityKitchenManager.pool_draws(block)):
			determinism_bad += 1
		for tid in draws:
			seen_templates[tid] = true
			var tpl: Dictionary = CommunityKitchenManager.get_order(String(tid))
			if not CommunityKitchenManager.template_in_season(tpl, day):
				bad_season += 1
			var item := String(tpl.get("item", ""))
			if InventoryManager.get_def(item).is_empty():
				bad_item += 1
				continue
			var cnt := int(tpl.get("count", 0))
			var resolved: Dictionary = CommunityKitchenManager._resolve_pool_order(tpl)
			if int((resolved.get("needs", {}) as Dictionary).get(item, 0)) != cnt:
				bad_count += 1
			if int(resolved.get("reward_money", 0)) != _price(item) * cnt + CommunityKitchenManager.pool_wage_base:
				bad_reward += 1
			if str(resolved.get("desc", "")).find("{") >= 0:
				bad_reward += 1
		var cur: Array = CommunityKitchenManager.weekly_orders_current()
		var pool_rows := 0
		for raw in cur:
			var o: Dictionary = raw
			if String(o.get("template_id", "")).begins_with("pool_"):
				pool_rows += 1
				if String(o.get("state", "")) != CommunityKitchenManager.ORDER_AVAILABLE:
					bad_state += 1
		if pool_rows != 2:
			no_orders += 1
		for raw2 in CommunityKitchenManager.weekly_combos_current():
			var c: Dictionary = raw2
			seen_combos[c.get("template_id", "")] = true
			for iid in (c.get("needs", {}) as Dictionary).keys():
				if InventoryManager.get_def(String(iid)).is_empty():
					bad_combo += 1
			if not bool(c.get("ready", false)) and String(c.get("state", "")) != CommunityKitchenManager.ORDER_AVAILABLE:
				bad_combo += 1
		var season := int(day / TimeManager.DAYS_PER_SEASON) % 4
		var want_combos := 1 if season != 2 else 2
		if CommunityKitchenManager.weekly_combos_current().size() != want_combos:
			bad_combo += 1
	_check("200 周每周都抽满 2 条", bad_size == 0, str(bad_size))
	_check("同周两条不重复", dup_same_week == 0, str(dup_same_week))
	_check("抽出的单都在当季", bad_season == 0, str(bad_season))
	_check("需求物都已注册", bad_item == 0, str(bad_item))
	_check("数量与模板一致", bad_count == 0, str(bad_count))
	_check("报酬公式一致且无占位符残留", bad_reward == 0, str(bad_reward))
	_check("当期状态都是可接", bad_state == 0, str(bad_state))
	_check("每周都挂出 2 条时令单", no_orders == 0, str(no_orders))
	_check("组合餐桌按季挂出", bad_combo == 0, str(bad_combo))
	_check("同期重复解析不漂移", determinism_bad == 0, str(determinism_bad))
	_check("8 条时令模板全部轮到过", seen_templates.size() == 8, str(seen_templates.keys()))
	_check("2 桌组合都轮到过", seen_combos.size() == 2, str(seen_combos.keys()))


func _test_growth() -> void:
	print("[CP3] 锅数成长")
	var thresholds := [0, 24, 25, 59, 60, 200]
	var want := [2, 2, 3, 3, 4, 4]
	for i in range(thresholds.size()):
		CommunityKitchenManager.delivered_total = int(thresholds[i])
		_check("累计 %d 份 → %d 锅" % [int(thresholds[i]), int(want[i])],
			CommunityKitchenManager.batches_cap() == int(want[i]),
			str(CommunityKitchenManager.batches_cap()))
	CommunityKitchenManager.delivered_total = 0
	_check("成长不写存档字段", not CommunityKitchenManager.serialize().has("bonus"))