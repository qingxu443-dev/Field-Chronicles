extends Node
## v1.33.0 P6 B7 场景细节：果园围栏 / 路灯与夜光 / 畜牧标牌 / 收获装饰 / 稻草人 / 草垛
## 运行：godot --headless --path <project> res://tests/test_scene_decor_b7.tscn

const DECOR := preload("res://scripts/world/scene_decor.gd")
var passed := 0
var failed := 0
var lines: Array = []
var main: Node


func _ready() -> void:
	print("======== 沃野纪事 P6 B7 场景细节测试（v1.33.0）========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	_test_data_and_art()
	_test_plans()
	_test_night_curve()
	main = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	await _test_farm_runtime()
	await _test_orchard_unlock()
	await _test_town_runtime()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== P6 B7 场景细节通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _count_kind(decor: Node, prefix: String) -> int:
	var n := 0
	for s in decor.call("decor_kinds"):
		if String(s).begins_with("Decor_" + prefix):
			n += 1
	return n


func _test_data_and_art() -> void:
	var d := DECOR.load_data()
	_check("数据表可解析且含围栏/路灯/装饰字段", not d.is_empty() and d.has("fence_rect") and d.has("farm_lamps") and d.has("town_lamps") and d.has("farm_props") and d.has("town_props"))
	_check("农场路灯 9 盏、村镇路灯 12 盏", (d.get("farm_lamps", []) as Array).size() == 9 and (d.get("town_lamps", []) as Array).size() == 12)
	var expect := {
		"decor_fence_h": [32, 32], "decor_fence_v": [32, 32], "decor_street_lamp": [32, 64],
		"decor_livestock_sign": [32, 32], "decor_hay_bale": [32, 32], "decor_scarecrow": [32, 48],
		"decor_harvest_basket": [32, 32], "decor_pumpkin_pile": [32, 32], "decor_orchard_crate": [32, 32],
		"decor_light_glow": [128, 128],
	}
	var bad: Array = []
	for name in expect.keys():
		var path := "res://art/%s.png" % name
		if not FileAccess.file_exists(path):
			bad.append(name + ":missing")
			continue
		var tex := load(path) as Texture2D
		if tex == null or tex.get_width() != int(expect[name][0]) or tex.get_height() != int(expect[name][1]):
			bad.append(name + ":size")
	_check("10 张 B7 贴图齐全且尺寸正确（9 物件 + 1 光晕）", bad.is_empty(), str(bad))
	var manifest: Dictionary = JSON.parse_string(FileAccess.open("res://data/art_manifest.json", FileAccess.READ).get_as_text())
	var approved := 0
	var b7_paths := {}
	for a in manifest.get("assets", []):
		if String(a.get("status", "")) == "approved":
			approved += 1
		if String(a.get("source_package", "")).findn("P6 B7") >= 0:
			b7_paths[String(a.get("path", ""))] = true
	_check("art_manifest 109 条 approved（B7 10 + 顾客 3 + 蜂箱 1）", approved == 109 and b7_paths.size() == 10, "%d/%d" % [approved, b7_paths.size()])
	var missing_manifest: Array = []
	for name in expect.keys():
		if not b7_paths.has("res://art/%s.png" % name):
			missing_manifest.append(name)
	_check("B7 贴图全部登记进清单", missing_manifest.is_empty(), str(missing_manifest))


func _test_plans() -> void:
	var d := DECOR.load_data()
	var fence := DECOR.fence_cells(d)
	# 22 列 × 上下 2 排 = 44 横栏；左右竖栏 11+12 = 23（左边入口留口）
	_check("果园围栏 67 段（横 44 + 竖 23）", fence.size() == 67, str(fence.size()))
	var entrance_y := int(d.get("fence_entrance_y", 34))
	var gap_ok := true
	for it in fence:
		if String(it["kind"]) == "fence_v" and int((it["cell"] as Vector2i).x) == 54 and int((it["cell"] as Vector2i).y) == entrance_y:
			gap_ok = false
	_check("围栏在果园入口留出一格缺口", gap_ok)
	var no_orchard := DECOR.farm_plan(0, false, d)
	var with_orchard := DECOR.farm_plan(0, true, d)
	_check("未买果园不画围栏与果箱", with_orchard.size() - no_orchard.size() == 68, "%d" % (with_orchard.size() - no_orchard.size()))
	var autumn := DECOR.farm_plan(2, true, d)
	var winter := DECOR.farm_plan(3, true, d)
	_check("秋季比冬季多出南瓜堆等收获装饰", autumn.size() > winter.size(), "%d/%d" % [autumn.size(), winter.size()])
	for it in autumn:
		if String(it["kind"]) == "pumpkin_pile":
			_check("南瓜堆位于秋季布置中", true)
			break
	var town := DECOR.town_plan(d)
	var town_lamps := 0
	var town_props := 0
	for it in town:
		if String(it["kind"]) == "street_lamp":
			town_lamps += 1
		else:
			town_props += 1
	_check("村镇计划 12 路灯 + 7 装饰", town_lamps == 12 and town_props == 7, "%d/%d" % [town_lamps, town_props])


func _test_night_curve() -> void:
	_check("正午 12:00 夜灯强度 0", is_equal_approx(DECOR.night_strength(12.0), 0.0))
	_check("傍晚 19:30 夜灯半亮 0.5", absf(DECOR.night_strength(19.5) - 0.5) < 0.01)
	_check("21:00 后夜灯全亮 1.0", is_equal_approx(DECOR.night_strength(21.0), 1.0))
	_check("凌晨 03:00 夜灯全亮 1.0", is_equal_approx(DECOR.night_strength(27.0), 1.0))
	_check("清晨 06:00 夜灯半亮 0.5", absf(DECOR.night_strength(6.0) - 0.5) < 0.01)
	_check("07:00 夜灯全灭 0", is_equal_approx(DECOR.night_strength(7.0), 0.0))


func _test_farm_runtime() -> void:
	var world := main.get("world") as Node2D
	var decor := world.get("scene_decor") as Node
	_check("农场世界挂上了 SceneDecor", decor != null)
	if decor == null:
		return
	var expect_plan := DECOR.farm_plan(TimeManager.season, false, DECOR.load_data())
	_check("农场装饰数量与计划一致", int(decor.call("decor_sprite_count")) == expect_plan.size(), "%d/%d" % [int(decor.call("decor_sprite_count")), expect_plan.size()])
	_check("农场有 10 盏路灯（含乡道口 1 盏）", _count_kind(decor, "street_lamp") == 10, "%d / %s" % [_count_kind(decor, "street_lamp"), str(decor.call("decor_kinds").slice(0, 4))])
	_check("农场有畜牧区标牌和稻草人/草垛/收获篮", _count_kind(decor, "livestock_sign") >= 1 and _count_kind(decor, "scarecrow") >= 1 and _count_kind(decor, "hay_bale") >= 1 and _count_kind(decor, "harvest_basket") >= 1)
	_check("未买果园时农场只有乡道 10 段引道栅栏", _count_kind(decor, "fence_") == 10)
	var glows := int(decor.call("glow_count"))
	_check("农场路灯光晕 + 建筑窗光 >= 15 个", glows >= 15, str(glows))
	decor.call("update_night", 12.0, true)
	_check("中午光晕全灭", is_equal_approx(float(decor.call("current_glow_alpha")), 0.0))
	decor.call("update_night", 21.0, true)
	_check("夜里光晕亮起", float(decor.call("current_glow_alpha")) > 0.5, str(decor.call("current_glow_alpha")))
	var glow_ok := true
	for c in decor.get("_glows"):
		if is_instance_valid(c) and (c as Sprite2D).modulate.a < 0.35:
			glow_ok = false
	_check("夜间每个光晕透明度都 > 0.35", glow_ok)


func _test_orchard_unlock() -> void:
	var world := main.get("world") as Node2D
	var decor := world.get("scene_decor") as Node
	if decor == null:
		return
	var before := int(decor.call("decor_sprite_count"))
	EconomyManager.money = 99999
	RegionManager.unlock("hills")
	var r := LandService.buy_parcel("parcel_east_b")
	_check("东岸 B（果园）可购买", bool(r.get("ok", false)), str(r.get("reason", "")))
	await get_tree().process_frame
	await get_tree().process_frame
	var after := int(decor.call("decor_sprite_count"))
	_check("买下果园后围栏 + 果箱多出 68 个装饰", after - before == 68, "%d → %d" % [before, after])
	_check("果园横栏 54 段（乡道 10 + 果园 44）、竖栏 23 段", _count_kind(decor, "fence_h") == 54 and _count_kind(decor, "fence_v") == 23, "%d/%d" % [_count_kind(decor, "fence_h"), _count_kind(decor, "fence_v")])
	_check("果园入口木箱出现", _count_kind(decor, "orchard_crate") == 1)


func _test_town_runtime() -> void:
	var res: Dictionary = main.call("_travel_impl", "alderbrook_town", "town_west_lane_entry")
	_check("能切换到村镇地图", bool(res.get("ok", false)), str(res.get("message", "")))
	await get_tree().process_frame
	await get_tree().process_frame
	var town := main.get("town_world") as Node2D
	_check("村镇世界已创建", town != null)
	if town == null:
		return
	var crowd := town.call("shop_crowd") as Node
	_check("村镇挂上小馆客流表现节点（v1.39）", crowd != null)
	var entities := town.get("entities") as Node
	var visitor_nodes := 0
	if entities != null:
		for ch in entities.get_children():
			if String(ch.name).begins_with("ShopVisitor_"):
				visitor_nodes += 1
	_check("Entities 下生成 4 个顾客精灵（参与 y-sort，未购时隐藏）", visitor_nodes == 4, str(visitor_nodes))
	var decor := town.get("scene_decor") as Node
	_check("村镇挂上了 SceneDecor", decor != null)
	if decor == null:
		return
	var plan := DECOR.town_plan(DECOR.load_data())
	_check("村镇装饰数量与计划一致（19）", int(decor.call("decor_sprite_count")) == plan.size() and plan.size() == 19, str(decor.call("decor_sprite_count")))
	_check("村镇有 12 盏路灯", _count_kind(decor, "street_lamp") == 12, str(_count_kind(decor, "street_lamp")))
	_check("村镇有稻草人/草垛/收获篮/南瓜堆/标牌", _count_kind(decor, "scarecrow") >= 1 and _count_kind(decor, "hay_bale") >= 2 and _count_kind(decor, "harvest_basket") >= 2 and _count_kind(decor, "pumpkin_pile") >= 1 and _count_kind(decor, "livestock_sign") >= 1)
	var glows := int(decor.call("glow_count"))
	_check("村镇路灯光晕 + 建筑窗光 >= 30 个", glows >= 30, str(glows))
	decor.call("update_night", 22.0, true)
	_check("村镇夜景光晕亮起", float(decor.call("current_glow_alpha")) > 0.5)
	decor.call("update_night", 12.0, true)
	_check("村镇白天光晕全灭", is_equal_approx(float(decor.call("current_glow_alpha")), 0.0))