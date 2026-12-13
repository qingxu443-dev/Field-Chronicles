extends Node
## 收割机（农业自动化第三级）测试
## 覆盖：定义与模块注册、覆盖格与旋转、无成熟作物、正常收割节奏与入库、
##       未熟作物跳过、动力门控与减格、停用/耐久门控、调度器实跑。
## 运行：godot --headless --path <project> res://tests/test_harvester.tscn

var passed := 0
var failed := 0
var lines: Array = []
var harvester_id := ""
var mill_a := ""
var mill_b := ""
var farm := Rect2i(1, 10, 7, 5)


func _ready() -> void:
	print("======== 沃野纪事 收割机测试 ========")
	TimeManager.running = false
	_test_definition()
	_test_coverage()
	_test_nothing_mature()
	_test_harvest_pace()
	_test_skip_immature()
	_test_power_gate()
	_test_under_power_scales()
	_test_disabled_and_durability()
	_test_scheduler_path()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 收割机通过 %d / 失败 %d ========" % [passed, failed])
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
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	WeatherManager.base_temp = 16.0
	BuildingManager.clear_all()
	SoilManager.build_farm(farm)
	HarvesterService.states.clear()
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	WaterNetwork.rebuild_dirty_components()
	harvester_id = ""
	mill_a = ""
	mill_b = ""


func _place_harvester(cell: Vector2i = Vector2i(3, 13), orientation: int = 0) -> String:
	harvester_id = BuildingManager.force_place_facility("harvester", cell, orientation)
	var inst := BuildingManager.get_instance(harvester_id)
	inst.configuration["durability"] = 100000
	inst.configuration["durability_max"] = 100000
	return harvester_id


func _place_mill(cell: Vector2i) -> String:
	var iid := BuildingManager.force_place_facility("windmill", cell, 0)
	var inst := BuildingManager.get_instance(iid)
	inst.configuration["durability"] = 100000
	inst.configuration["durability_max"] = 100000
	return iid


func _grow(rect: Rect2i, crop: String, growth: float = 1.0) -> void:
	for x in range(rect.position.x, rect.end.x):
		for y in range(rect.position.y, rect.end.y):
			var cell := Vector2i(x, y)
			SoilManager.till(cell)
			SoilManager.set_crop(cell, crop, TimeManager.day_index)
			var c := SoilManager.get_cell(cell)
			if c != null:
				c.growth = growth


func _count_crop(rect: Rect2i, crop: String) -> int:
	var n := 0
	for x in range(rect.position.x, rect.end.x):
		for y in range(rect.position.y, rect.end.y):
			var c := SoilManager.get_cell(Vector2i(x, y))
			if c != null and String(c.crop_id) == crop:
				n += 1
	return n


## 收割机覆盖的 5×3 区域（朝北时）
func _cover() -> Rect2i:
	return Rect2i(1, 10, 5, 3)


func _test_definition() -> void:
	print("[HARV-1] 定义与模块注册")
	_reset_world()
	var def: Dictionary = BuildingManager.defs.get("harvester", {})
	_check("收割机定义存在", not def.is_empty())
	_check("收割机是生产设施", String(def.get("category", "")) == "production")
	_check("收割机可旋转", (def.get("capabilities", []) as Array).has("can_rotate"))
	var cfg: Dictionary = def.get("farm_automation", {})
	_check("配置为 harvest 动作", String(cfg.get("action", "")) == "harvest")
	_check("覆盖模式 front_5x3", String(cfg.get("coverage_pattern", "")) == "front_5x3")
	_check("每 tick 6 格", int(cfg.get("cells_per_tick", 0)) == 6)
	_check("动力需求 4000", int((cfg.get("power", {}) as Dictionary).get("demand_per_tick", 0)) == 4000)
	_check("参数标注待平衡", String(cfg.get("balance_note", "")) != "")
	_check("farm_harvest 模块已注册", HarvesterService.is_registered())
	var f := FileAccess.open("res://data/facility_maintenance.json", FileAccess.READ)
	var maint: Dictionary = JSON.parse_string(f.get_as_text())
	_check("维护数据有收割机", (maint.get("by_definition", {}) as Dictionary).has("harvester"))


func _test_coverage() -> void:
	print("[HARV-2] 覆盖格与旋转")
	_reset_world()
	_place_harvester(Vector2i(3, 13), 0)
	var inst := BuildingManager.get_instance(harvester_id)
	var north: Array = HarvesterService.coverage_cells(inst)
	_check("朝北覆盖 15 格", north.size() == 15, str(north.size()))
	_check("朝北覆盖在机器上方", north.has(Vector2i(3, 10)) and north.has(Vector2i(1, 12)) and north.has(Vector2i(5, 12)), str(north))
	_check("朝北不含机器脚下", not north.has(Vector2i(3, 13)))
	inst.orientation = 2
	var south: Array = HarvesterService.coverage_cells(inst)
	_check("朝南覆盖在机器下方", south.has(Vector2i(3, 16)) and south.has(Vector2i(1, 14)), str(south))
	_check("旋转后仍是 15 格", south.size() == 15, str(south.size()))


func _test_nothing_mature() -> void:
	print("[HARV-3] 覆盖范围内没有成熟作物")
	_reset_world()
	_place_harvester()
	_place_mill(Vector2i(3, 16))
	_grow(_cover(), "wheat", 0.5)
	var res: Dictionary = HarvesterService.run_once(BuildingManager.get_instance(harvester_id))
	_check("未熟的田不收", int(res.get("harvested", -1)) == 0, str(res))
	_check("原因写没长熟", String(res.get("reason", "")).find("没") >= 0 or String(res.get("reason", "")).find("成熟") >= 0, String(res.get("reason", "")))
	_check("作物还在田里", _count_crop(_cover(), "wheat") == 15, str(_count_crop(_cover(), "wheat")))


func _test_harvest_pace() -> void:
	print("[HARV-4] 正常收割与入库")
	_reset_world()
	_place_harvester()
	# 两台晴天风车 6300 动力 ≥ 4000，满速收 6 格
	mill_a = _place_mill(Vector2i(3, 15))
	mill_b = _place_mill(Vector2i(1, 15))
	_grow(_cover(), "wheat", 1.0)
	var produce := CropManager.get_produce_item("wheat")
	var before := InventoryManager.get_count(produce)
	var res: Dictionary = HarvesterService.run_once(BuildingManager.get_instance(harvester_id))
	_check("一 tick 收 6 格", int(res.get("harvested", 0)) == 6, str(res))
	_check("田里剩 9 格", _count_crop(_cover(), "wheat") == 9, str(_count_crop(_cover(), "wheat")))
	var gained := InventoryManager.get_count(produce) - before
	_check("小麦进了背包", gained >= 6, str(gained))
	_check("原因写收了几格", String(res.get("reason", "")).find("收割 6 格") >= 0, String(res.get("reason", "")))
	_check("状态记录上次 6 格", int(HarvesterService.status(harvester_id).get("harvested_last_tick", 0)) == 6)


func _test_skip_immature() -> void:
	print("[HARV-5] 只收熟的")
	_reset_world()
	_place_harvester()
	mill_a = _place_mill(Vector2i(3, 15))
	mill_b = _place_mill(Vector2i(1, 15))
	_grow(Rect2i(1, 10, 5, 1), "wheat", 1.0)
	_grow(Rect2i(1, 11, 5, 2), "wheat", 0.7)
	var res: Dictionary = HarvesterService.run_once(BuildingManager.get_instance(harvester_id))
	_check("只收成熟那一行", int(res.get("harvested", 0)) == 5, str(res))
	_check("未熟两行还在", _count_crop(Rect2i(1, 11, 5, 2), "wheat") == 10, str(_count_crop(Rect2i(1, 11, 5, 2), "wheat")))


func _test_power_gate() -> void:
	print("[HARV-6] 动力门控")
	_reset_world()
	_place_harvester()
	_grow(_cover(), "wheat", 1.0)
	var res: Dictionary = HarvesterService.run_once(BuildingManager.get_instance(harvester_id))
	_check("没有动力就不收", int(res.get("harvested", -1)) == 0, str(res))
	_check("原因写没有动力", String(res.get("reason", "")).find("没有动力") >= 0, String(res.get("reason", "")))
	_check("作物原样留在田里", _count_crop(_cover(), "wheat") == 15)


func _test_under_power_scales() -> void:
	print("[HARV-7] 动力不足按比例减格")
	_reset_world()
	_place_harvester()
	mill_a = _place_mill(Vector2i(3, 15))   # 晴天 3150 / 4000 = 79% → round(6*0.79)=5
	_grow(_cover(), "wheat", 1.0)
	var res: Dictionary = HarvesterService.run_once(BuildingManager.get_instance(harvester_id))
	_check("只收 5 格", int(res.get("harvested", 0)) == 5, str(res))
	_check("原因带动力百分比", String(res.get("reason", "")).find("动力") >= 0, String(res.get("reason", "")))
	_check("状态记录动力比", absf(float(HarvesterService.status(harvester_id).get("power_ratio", 0.0)) - 0.79) < 0.02, str(HarvesterService.status(harvester_id).get("power_ratio", 0.0)))


func _test_disabled_and_durability() -> void:
	print("[HARV-8] 停用与耐久门控")
	_reset_world()
	_place_harvester()
	mill_a = _place_mill(Vector2i(3, 15))
	mill_b = _place_mill(Vector2i(1, 15))
	_grow(_cover(), "wheat", 1.0)
	var inst := BuildingManager.get_instance(harvester_id)
	inst.state = FacilityInstance.STATE_DISABLED
	var res: Dictionary = HarvesterService.run_once(inst)
	_check("停用的收割机不动", int(res.get("harvested", -1)) == 0, str(res))
	_check("原因写已停用", String(res.get("reason", "")).find("停用") >= 0, String(res.get("reason", "")))
	inst.state = FacilityInstance.STATE_ACTIVE
	inst.configuration["durability"] = 0
	var res2: Dictionary = HarvesterService.run_once(inst)
	_check("耐久归零不动", int(res2.get("harvested", -1)) == 0, str(res2))
	_check("原因写耐久不足", String(res2.get("reason", "")).find("耐久") >= 0, String(res2.get("reason", "")))


func _test_scheduler_path() -> void:
	print("[HARV-9] 走真实调度器 tick")
	_reset_world()
	_place_harvester()
	mill_a = _place_mill(Vector2i(3, 15))
	mill_b = _place_mill(Vector2i(1, 15))
	_grow(_cover(), "wheat", 1.0)
	TimeManager.running = true
	TimeManager.advance_minutes(10)
	TimeManager.running = false
	_check("调度器一 tick 收了 6 格", _count_crop(_cover(), "wheat") == 9, str(_count_crop(_cover(), "wheat")))
	_check("状态里记了上次 6 格", int(HarvesterService.status(harvester_id).get("harvested_last_tick", 0)) >= 1, str(HarvesterService.status(harvester_id)))
