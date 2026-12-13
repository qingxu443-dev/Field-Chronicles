extends Node
## 播种机（农业自动化第一级）测试
## 覆盖：定义与模块注册、覆盖格与旋转、无种子、正常播种节奏、已种/未开垦跳过、
##       季节规则与温室豁免、动力门控、停用门控、换作物配置、调度器实跑。
## 运行：godot --headless --path <project> res://tests/test_seed_drill.tscn

var passed := 0
var failed := 0
var lines: Array = []
var drill_id := ""
var mill_id := ""
var farm := Rect2i(10, 11, 3, 2)


func _ready() -> void:
	print("======== 沃野纪事 播种机测试 ========")
	TimeManager.running = false
	_test_definition()
	_test_coverage()
	_test_no_seeds()
	_test_planting_pace()
	_test_skips_occupied_and_untilled()
	_test_season_and_greenhouse()
	_test_power_gate()
	_test_disabled_facility()
	_test_crop_config()
	_test_scheduler_path()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 播种机通过 %d / 失败 %d ========" % [passed, failed])
	_reset_world()
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _reset_world(season: int = 0) -> void:
	TimeManager.reset_to_new_game()
	TimeManager.running = false
	if TimeManager.day_started.is_connected(WeatherManager._on_day_started):
		TimeManager.day_started.disconnect(WeatherManager._on_day_started)
	TimeManager.apply_preview(-1, season)
	# 晴天：风车因子 0.35 → 3150 动力，刚好够一台 3000 需求的播种机满速
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	WeatherManager.base_temp = 16.0
	BuildingManager.clear_all()
	SoilManager.build_farm(farm)
	SeedDrillService.states.clear()
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	WaterNetwork.rebuild_dirty_components()
	drill_id = ""
	mill_id = ""


func _till_only(rect: Rect2i) -> void:
	for x in range(rect.position.x, rect.end.x):
		for y in range(rect.position.y, rect.end.y):
			SoilManager.till(Vector2i(x, y))


func _place_drill(cell: Vector2i = Vector2i(11, 13), orientation: int = 0) -> String:
	drill_id = BuildingManager.force_place_facility("seed_drill", cell, orientation)
	var inst := BuildingManager.get_instance(drill_id)
	inst.configuration["durability"] = 100000
	inst.configuration["durability_max"] = 100000
	return drill_id


func _place_mill(cell: Vector2i = Vector2i(13, 10)) -> String:
	mill_id = BuildingManager.force_place_facility("windmill", cell, 0)
	var inst := BuildingManager.get_instance(mill_id)
	inst.configuration["durability"] = 100000
	inst.configuration["durability_max"] = 100000
	return mill_id


func _give_seeds(crop: String, n: int) -> void:
	InventoryManager.add_item(CropManager.get_seed_item(crop), n)


func _count_planted(rect: Rect2i, crop: String) -> int:
	var n := 0
	for x in range(rect.position.x, rect.end.x):
		for y in range(rect.position.y, rect.end.y):
			var c := SoilManager.get_cell(Vector2i(x, y))
			if c != null and String(c.crop_id) == crop:
				n += 1
	return n


func _test_definition() -> void:
	print("[DRILL-1] 定义与模块注册")
	_reset_world()
	var def: Dictionary = BuildingManager.defs.get("seed_drill", {})
	_check("播种机定义存在", not def.is_empty())
	_check("播种机是生产设施", String(def.get("category", "")) == "production")
	_check("播种机可旋转", (def.get("capabilities", []) as Array).has("can_rotate"))
	var farm_cfg: Dictionary = def.get("farm_automation", {})
	_check("配置为 plant 动作", String(farm_cfg.get("action", "")) == "plant")
	_check("默认作物是小麦", String(farm_cfg.get("default_crop", "")) == "wheat")
	_check("每 tick 3 格", int(farm_cfg.get("cells_per_tick", 0)) == 3)
	_check("动力需求 3000", int((farm_cfg.get("power", {}) as Dictionary).get("demand_per_tick", 0)) == 3000)
	_check("参数标注待平衡", String(farm_cfg.get("balance_note", "")) != "")
	_check("farm 模块已注册", SeedDrillService.is_registered())


func _test_coverage() -> void:
	print("[DRILL-2] 覆盖格与旋转")
	_reset_world()
	_place_drill(Vector2i(11, 9), 2)
	var inst := BuildingManager.get_instance(drill_id)
	var cells: Array = SeedDrillService.coverage_cells(inst)
	var expect: Array = [
		Vector2i(10, 10), Vector2i(11, 10), Vector2i(12, 10),
		Vector2i(10, 11), Vector2i(11, 11), Vector2i(12, 11),
	]
	_check("朝南覆盖 6 格", cells.size() == 6, str(cells))
	_check("朝南覆盖坐标精确", cells == expect, str(cells))
	inst.orientation = 0
	var north: Array = SeedDrillService.coverage_cells(inst)
	_check("朝北覆盖到机器上方", north.has(Vector2i(11, 7)) and north.has(Vector2i(11, 8)), str(north))
	_check("朝北与朝南不重叠", not north.has(Vector2i(10, 11)), str(north))
	inst.orientation = 2


func _test_no_seeds() -> void:
	print("[DRILL-3] 没有种子就不播种")
	_reset_world()
	_till_only(farm)
	_place_drill()
	_place_mill()
	# 先清掉背包里的种子，避免开局默认物资影响断言
	for crop_id in CropManager.order:
		var seed_item := CropManager.get_seed_item(String(crop_id))
		var held := InventoryManager.get_count(seed_item)
		if held > 0:
			InventoryManager.remove_item(seed_item, held)
	var res := SeedDrillService.run_once(BuildingManager.get_instance(drill_id))
	_check("没有种子时一格都不播", int(res.get("planted", -1)) == 0, str(res))
	_check("原因写明缺种子", String(res.get("reason", "")).contains("种子"), String(res.get("reason", "")))
	_check("田里没有作物", _count_planted(farm, "wheat") == 0)


func _test_planting_pace() -> void:
	print("[DRILL-4] 每 tick 播 3 格并扣 3 颗种子")
	_reset_world()
	_till_only(farm)
	_place_drill()
	_place_mill()
	_give_seeds("wheat", 10)
	var before := InventoryManager.get_count("seed_wheat")
	var res := SeedDrillService.run_once(BuildingManager.get_instance(drill_id))
	var after := InventoryManager.get_count("seed_wheat")
	_check("第一次 tick 播下 3 格", int(res.get("planted", -1)) == 3, str(res))
	_check("扣了 3 颗种子", before - after == 3, "%d → %d" % [before, after])
	_check("田里确实有 3 株小麦", _count_planted(farm, "wheat") == 3)
	_check("原因写明播了几格", String(res.get("reason", "")).contains("3"), String(res.get("reason", "")))
	var cell := SoilManager.get_cell(Vector2i(10, 11))
	_check("记录播种当天的日序", cell != null and int(cell.planted_day) == int(TimeManager.day_index),
		str(cell.planted_day if cell != null else -1))
	var second := SeedDrillService.run_once(BuildingManager.get_instance(drill_id))
	_check("第二次 tick 再播剩下的 3 格", int(second.get("planted", -1)) == 3, str(second))
	_check("6 格全部种满", _count_planted(farm, "wheat") == 6)
	var third := SeedDrillService.run_once(BuildingManager.get_instance(drill_id))
	_check("再跑一次没有空地可播", int(third.get("planted", -1)) == 0, str(third))
	_check("原因写明已经种上", String(third.get("reason", "")).contains("种"), String(third.get("reason", "")))


func _test_skips_occupied_and_untilled() -> void:
	print("[DRILL-5] 已种与未开垦的格子跳过")
	_reset_world()
	_till_only(Rect2i(10, 11, 3, 1))
	# 只有一行开垦；另一行保持草地
	SoilManager.set_crop(Vector2i(10, 11), "carrot", 0)
	_place_drill()
	_place_mill()
	_give_seeds("wheat", 10)
	var res := SeedDrillService.run_once(BuildingManager.get_instance(drill_id))
	_check("只播了未开垦行以外的空地", int(res.get("planted", -1)) == 2, str(res))
	_check("原有胡萝卜没被覆盖", String(SoilManager.get_cell(Vector2i(10, 11)).crop_id) == "carrot")
	_check("草地没有被强行播种", String(SoilManager.get_cell(Vector2i(10, 12)).crop_id) == "")


func _test_season_and_greenhouse() -> void:
	print("[DRILL-6] 季节规则与温室豁免")
	_reset_world(0)  # 春
	_till_only(farm)
	_place_drill()
	_place_mill()
	_give_seeds("wheat", 4)
	_give_seeds("pumpkin", 4)
	var set_res := SeedDrillService.set_crop(drill_id, "pumpkin")
	_check("可以给播种机设定南瓜", bool(set_res.get("ok", false)), str(set_res))
	var blocked := SeedDrillService.run_once(BuildingManager.get_instance(drill_id))
	_check("春季不播秋季作物", int(blocked.get("planted", -1)) == 0, str(blocked))
	_check("原因写明季节", String(blocked.get("reason", "")).contains("季"), String(blocked.get("reason", "")))
	_check("被季节挡住时不扣种子", InventoryManager.get_count("seed_pumpkin") == 4,
		str(InventoryManager.get_count("seed_pumpkin")))
	SoilManager.build_greenhouse(farm)
	var indoor := SeedDrillService.run_once(BuildingManager.get_instance(drill_id))
	_check("温室内不受季节限制", int(indoor.get("planted", -1)) == 3, str(indoor))
	_check("温室内确实种下南瓜", _count_planted(farm, "pumpkin") == 3)


func _test_power_gate() -> void:
	print("[DRILL-7] 没有动力不播种")
	_reset_world()
	_till_only(farm)
	_place_drill()
	_give_seeds("wheat", 10)
	var before := InventoryManager.get_count("seed_wheat")
	var res := SeedDrillService.run_once(BuildingManager.get_instance(drill_id))
	_check("没有动力时一格都不播", int(res.get("planted", -1)) == 0, str(res))
	_check("原因写明没有动力", String(res.get("reason", "")).contains("动力"), String(res.get("reason", "")))
	_check("没有动力时不扣种子", InventoryManager.get_count("seed_wheat") == before)
	_check("状态里动力为 0", absf(float(SeedDrillService.status(drill_id).get("power_ratio", -1.0))) < 0.001,
		str(SeedDrillService.status(drill_id).get("power_ratio", -1.0)))
	_place_mill()
	var ok := SeedDrillService.run_once(BuildingManager.get_instance(drill_id))
	_check("接上风车后恢复播种", int(ok.get("planted", -1)) == 3, str(ok))
	_check("状态里动力为 100%", absf(float(SeedDrillService.status(drill_id).get("power_ratio", -1.0)) - 1.0) < 0.001,
		str(SeedDrillService.status(drill_id).get("power_ratio", -1.0)))


func _test_disabled_facility() -> void:
	print("[DRILL-8] 停用的播种机不工作")
	_reset_world()
	_till_only(farm)
	_place_drill()
	_place_mill()
	_give_seeds("wheat", 6)
	BuildingManager.set_instance_state(drill_id, FacilityInstance.STATE_DISABLED)
	var res := SeedDrillService.run_once(BuildingManager.get_instance(drill_id))
	_check("停用后不播种", int(res.get("planted", -1)) == 0, str(res))
	_check("原因写明设施已停用", String(res.get("reason", "")).contains("停用"), String(res.get("reason", "")))
	BuildingManager.set_instance_state(drill_id, FacilityInstance.STATE_ACTIVE)
	var back := SeedDrillService.run_once(BuildingManager.get_instance(drill_id))
	_check("重新启用后恢复", int(back.get("planted", -1)) == 3, str(back))


func _test_crop_config() -> void:
	print("[DRILL-9] 换作物配置")
	_reset_world(0)
	_till_only(farm)
	_place_drill()
	_place_mill()
	_give_seeds("wheat", 1)
	var bad := SeedDrillService.set_crop(drill_id, "not_a_crop")
	_check("拒绝不存在的作物", not bool(bad.get("ok", false)), str(bad))
	var default_crop := SeedDrillService.crop_of(drill_id)
	_check("默认作物为小麦", default_crop == "wheat", default_crop)
	var changed := SeedDrillService.set_crop(drill_id, "carrot")
	_check("可以换种胡萝卜", bool(changed.get("ok", false)), str(changed))
	_check("配置已写进设施实例", SeedDrillService.crop_of(drill_id) == "carrot")
	_give_seeds("carrot", 6)
	var res := SeedDrillService.run_once(BuildingManager.get_instance(drill_id))
	_check("按新配置播胡萝卜", int(res.get("planted", -1)) == 3, str(res))
	_check("田里是胡萝卜", _count_planted(farm, "carrot") == 3)
	var with_seeds: Array = SeedDrillService.crops_with_seeds()
	_check("有种子作物列表包含胡萝卜", with_seeds.has("carrot"), str(with_seeds))


func _test_scheduler_path() -> void:
	print("[DRILL-10] 走真实调度器 tick")
	_reset_world()
	_till_only(farm)
	_place_drill()
	_place_mill()
	_give_seeds("wheat", 10)
	FacilitySimulationService.mark_dirty(drill_id, "test")
	TimeManager.advance_minutes(10)
	_check("调度器一 tick 后播下 3 格", _count_planted(farm, "wheat") == 3,
		str(_count_planted(farm, "wheat")))
	var status := SeedDrillService.status(drill_id)
	_check("状态里记了上次播 3 格", int(status.get("planted_last_tick", -1)) == 3, str(status))
