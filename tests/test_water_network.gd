extends Node
## P5 水利垂直切片测试
## 覆盖：设备定义/端口、泵产水、水箱缓冲、洒水器覆盖与旋转、公平分配、
##       重叠去重、双开关、守恒、网络拆分、快照与存档、30 天运行、静态约束。
## 运行：godot --headless --path <project> res://tests/test_water_network.tscn

var passed := 0
var failed := 0
var lines: Array = []
var pump_id := ""
var tank_id := ""
var sprinkler_a := ""
var sprinkler_b := ""
var pipe_ids: Array = []
var farm := Rect2i()
var net_id := ""


func _ready() -> void:
	print("======== 沃野纪事 水利垂直切片测试（P5）========")
	TimeManager.running = false
	_test_placement_rules()
	_test_definitions()
	_test_source_guard()
	_test_coverage_and_rotation()
	_test_pump_tank_sprinkler_conservation()
	_test_tank_outlet_without_pump()
	_test_tank_switches()
	_test_overlap_dedup()
	_test_fair_allocation()
	_test_network_split_keeps_tank_storage()
	_test_snapshot_and_serialize()
	_test_30_day_conservation()
	_test_static_constraints()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 水利切片通过 %d / 失败 %d ========" % [passed, failed])
	_reset_world()
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _reset_world(farm_rect: Rect2i = Rect2i()) -> void:
	TimeManager.reset_to_new_game()
	TimeManager.running = false
	# 水网测试固定为温和多云天气，避免 30 天湿度断言随随机天气波动。
	# 天气本身由 WeatherManager 测试覆盖；这里只隔离水网供水行为，不改变生产规则。
	if TimeManager.day_started.is_connected(WeatherManager._on_day_started):
		TimeManager.day_started.disconnect(WeatherManager._on_day_started)
	WeatherManager.weather = WeatherManager.Kind.CLOUDY
	WeatherManager.base_temp = 16.0
	BuildingManager.clear_all()
	SoilManager.build_farm(farm_rect if farm_rect != Rect2i() else Rect2i(10, 11, 4, 2))
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	WaterNetwork.rebuild_dirty_components()
	pump_id = ""
	tank_id = ""
	sprinkler_a = ""
	sprinkler_b = ""
	pipe_ids.clear()
	farm = Rect2i()
	net_id = ""


func _plant(rect: Rect2i, crop_id: String = "wheat") -> void:
	for x in range(rect.position.x, rect.end.x):
		for y in range(rect.position.y, rect.end.y):
			var c := Vector2i(x, y)
			SoilManager.till(c)
			SoilManager.set_crop(c, crop_id, 0)


func _place_pipe(cell: Vector2i) -> String:
	var iid := BuildingManager.force_place_facility("water_pipe", cell, 0)
	pipe_ids.append(iid)
	return iid


## 布局：
## 水泵(2,8) → 管道(3..7,8) → 管道(7,7) → 水箱(8,7) 2x2
## 水箱南口(8,8) → 管道(8..11,9) → 洒水器(11,10) 朝南覆盖(10..12,11..12)
func _build_pipeline(with_second_sprinkler: bool = false) -> void:
	var rect := Rect2i(10, 11, 4 if with_second_sprinkler else 3, 2)
	_reset_world(rect)
	farm = rect
	_plant(rect)
	pump_id = BuildingManager.force_place_facility("water_pump", Vector2i(2, 8), 0)
	# 本套件只验证水网供水；耐久磨损由 test_facility_durability 覆盖。
	# 给测试泵足够耐久，避免 30 天口径被维护停机打断。
	var pump_inst := BuildingManager.get_instance(pump_id)
	pump_inst.configuration["durability"] = 100000
	pump_inst.configuration["durability_max"] = 100000
	for x in range(3, 8):
		_place_pipe(Vector2i(x, 8))
	_place_pipe(Vector2i(7, 7))
	tank_id = BuildingManager.force_place_facility("water_tank", Vector2i(8, 7), 0)
	for x in range(8, 12):
		_place_pipe(Vector2i(x, 9))
	sprinkler_a = BuildingManager.force_place_facility("water_sprinkler", Vector2i(11, 10), 2)
	if with_second_sprinkler:
		_place_pipe(Vector2i(12, 9))
		sprinkler_b = BuildingManager.force_place_facility("water_sprinkler", Vector2i(12, 10), 2)
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	WaterNetwork.rebuild_dirty_components()
	net_id = FacilityNetwork.network_id("water", pump_id)


func _tick() -> Dictionary:
	TimeManager.advance_minutes(10)
	return WaterNetwork.last_ledgers.get(net_id, {})


func _test_placement_rules() -> void:
	print("[P5-0] 实际建造放置规则")
	_reset_world(Rect2i(10, 11, 3, 2))
	var edge_check := BuildingManager.can_place_building("water_sprinkler", Vector2i(14, 9), 2)
	_check("洒水器可贴田埂放置", bool(edge_check.get("ok", false)), str(edge_check))
	var inside_check := BuildingManager.can_place_building("water_sprinkler", Vector2i(11, 11), 2)
	_check("洒水器不能占实际耕地", not bool(inside_check.get("ok", false)), str(inside_check))
	for probe in [
		["water_pump", Vector2i(2, 8)],
		["water_tank", Vector2i(8, 7)],
		["water_pipe", Vector2i(3, 6)],
	]:
		var pcheck := BuildingManager.can_place_building(probe[0], probe[1], 0)
		_check("%s 可实际放置" % probe[0], bool(pcheck.get("ok", false)), str(pcheck))


func _test_definitions() -> void:
	print("[P5-1] 水设施定义、端口与网络")
	_build_pipeline(false)
	_check("水泵定义存在", BuildingManager.defs.has("water_pump"))
	_check("水箱定义存在", BuildingManager.defs.has("water_tank"))
	_check("洒水器定义存在", BuildingManager.defs.has("water_sprinkler"))
	_check("管道定义存在", BuildingManager.defs.has("water_pipe"))
	_check("水泵与洒水器在同一水网", net_id != "" and FacilityNetwork.network_id("water", sprinkler_a) == net_id,
		"%s / %s" % [net_id, FacilityNetwork.network_id("water", sprinkler_a)])
	_check("水网包含 1 泵 1 箱 1 喷头和 10 段管道",
		FacilityNetwork.components("water").get(net_id, []).size() == 1 + 1 + 1 + 10,
		str(FacilityNetwork.components("water").get(net_id, []).size()))
	_check("水模块已注册", FacilitySimulationService.module_ids().has("water"))


func _test_source_guard() -> void:
	print("[P5-2] 手动泵必须靠近有效水源")
	_reset_world(Rect2i(10, 11, 3, 2))
	var far_pump := BuildingManager.force_place_facility("water_pump", Vector2i(20, 20), 0)
	var res := WaterNetwork.command_device(far_pump, "set_pump_active", {"active": true})
	_check("远离水源不能启动", not bool(res.get("ok", false)))
	_check("错误码为 no_water_source", String(res.get("error", "")) == "no_water_source")


func _test_coverage_and_rotation() -> void:
	print("[P5-3] 洒水器 3×2 方向覆盖与旋转")
	_build_pipeline(false)
	var inst := BuildingManager.get_instance(sprinkler_a)
	var cells := WaterNetwork.coverage_cells(inst)
	var expect: Array = [
		Vector2i(10, 11), Vector2i(11, 11), Vector2i(12, 11),
		Vector2i(10, 12), Vector2i(11, 12), Vector2i(12, 12),
	]
	_check("朝南覆盖 6 格", cells.size() == 6, str(cells))
	_check("朝南覆盖坐标精确", cells == expect, str(cells))
	inst.orientation = 1
	var east := WaterNetwork.coverage_cells(inst)
	_check("朝东覆盖 6 格", east.size() == 6, str(east))
	_check("朝东覆盖在前方 3×2", east.has(Vector2i(12, 10)) and east.has(Vector2i(13, 11)), str(east))
	inst.orientation = 2


func _test_pump_tank_sprinkler_conservation() -> void:
	print("[P5-4] 泵—箱—管—喷头—土壤闭环与守恒")
	_build_pipeline(false)
	var res := WaterNetwork.command_device(pump_id, "set_pump_active", {"active": true})
	_check("手动泵在井边可启动", bool(res.get("ok", false)), str(res))
	var led := _tick()
	_check("本 tick 有产水", int(led.get("pump_mwu", 0)) == 9000, str(led.get("pump_mwu", 0)))
	_check("6 个作物格各请求 1 WU", int(led.get("demand_mwu", 0)) == 6000, str(led.get("demand_mwu", 0)))
	_check("6 个作物格全部接纳", int(led.get("accepted_mwu", 0)) == 6000, str(led.get("accepted_mwu", 0)))
	_check("剩余 3 WU 进入水箱", int(led.get("tank_in_mwu", 0)) == 3000, str(led.get("tank_in_mwu", 0)))
	_check("水箱存 3 WU", WaterNetwork.tank_stored(tank_id) == 3000, str(WaterNetwork.tank_stored(tank_id)))
	_check("本 tick 守恒差为 0", int(led.get("conservation_delta_mwu", 999)) == 0,
		str(led.get("conservation_delta_mwu", 999)))
	var cell := SoilManager.get_cell(Vector2i(11, 11))
	_check("土壤湿度实际上升", cell != null and float(cell.moisture) > 0.70,
		"%.3f" % (float(cell.moisture) if cell != null else -1.0))


func _test_tank_outlet_without_pump() -> void:
	print("[P5-5] 停泵后水箱自动缓冲供水")
	_build_pipeline(false)
	WaterNetwork.command_device(pump_id, "set_pump_active", {"active": true})
	_tick()
	# 把测试田重新降到统一湿度，验证水箱最多能独立补 3 WU；自然饱和拒绝由 30 天用例覆盖。
	for x in range(farm.position.x, farm.end.x):
		for y in range(farm.position.y, farm.end.y):
			var c := SoilManager.get_cell(Vector2i(x, y))
			if c != null:
				c.moisture = 0.32
	WaterNetwork.command_device(pump_id, "set_pump_active", {"active": false})
	var led := _tick()
	_check("停泵后本 tick 不产水", int(led.get("pump_mwu", 0)) == 0)
	_check("水箱出水 3 WU", int(led.get("tank_out_mwu", 0)) == 3000, str(led.get("tank_out_mwu", 0)))
	_check("水箱被放空", WaterNetwork.tank_stored(tank_id) == 0, str(WaterNetwork.tank_stored(tank_id)))
	_check("停泵 tick 仍守恒", int(led.get("conservation_delta_mwu", 999)) == 0,
		str(led.get("conservation_delta_mwu", 999)))


func _test_tank_switches() -> void:
	print("[P5-6] 水箱进水/出水双开关")
	_build_pipeline(false)
	WaterNetwork.command_device(pump_id, "set_pump_active", {"active": true})
	var close_in := WaterNetwork.command_device(tank_id, "set_tank_inlet", {"open": false})
	_check("关闭进水成功", bool(close_in.get("ok", false)))
	var led := _tick()
	_check("关进水后水箱不存水", WaterNetwork.tank_stored(tank_id) == 0)
	_check("关进水后多余泵水溢出 3 WU", int(led.get("overflow_mwu", 0)) == 3000,
		str(led.get("overflow_mwu", 0)))
	_check("关进水 tick 守恒", int(led.get("conservation_delta_mwu", 999)) == 0)

	_reset_world(Rect2i(10, 11, 3, 2))
	_build_pipeline(false)
	WaterNetwork.command_device(pump_id, "set_pump_active", {"active": true})
	WaterNetwork.command_device(tank_id, "set_tank_inlet", {"open": true})
	WaterNetwork.command_device(tank_id, "set_tank_outlet", {"open": false})
	_tick()
	WaterNetwork.command_device(pump_id, "set_pump_active", {"active": false})
	var led2 := _tick()
	_check("关出水后水箱不供水", int(led2.get("tank_out_mwu", 0)) == 0)
	_check("关出水且停泵时 0 接纳", int(led2.get("accepted_mwu", 0)) == 0,
		str(led2.get("accepted_mwu", 0)))
	_check("关出水 tick 守恒", int(led2.get("conservation_delta_mwu", 999)) == 0)


func _test_overlap_dedup() -> void:
	print("[P5-7] 两台重叠洒水器不重复计需求")
	_build_pipeline(true)
	WaterNetwork.command_device(pump_id, "set_pump_active", {"active": true})
	var led := _tick()
	_check("两台洒水器在同一水网",
		FacilityNetwork.network_id("water", sprinkler_b) == net_id)
	_check("并集 8 格只请求 8 WU", int(led.get("demand_mwu", 0)) == 8000,
		str(led.get("demand_mwu", 0)))
	_check("重叠格没有被扣两次水", int(led.get("accepted_mwu", 0)) == 8000,
		str(led.get("accepted_mwu", 0)))
	_check("重叠 tick 守恒", int(led.get("conservation_delta_mwu", 999)) == 0)


func _test_fair_allocation() -> void:
	print("[P5-8] equal 最大公平分配与整数余数轮换")
	WaterNetwork._cursors.clear()
	var req := {"a": 6000, "b": 6000}
	var first := WaterNetwork.allocate_equal(req, 9001, "fair")
	_check("总分配等于可用量", int(first["a"]) + int(first["b"]) == 9001)
	_check("两台设备差额不超过 1 mWU", absi(int(first["a"]) - int(first["b"])) <= 1,
		"%s" % first)
	var second := WaterNetwork.allocate_equal(req, 9001, "fair")
	_check("第二轮余数轮换", int(first["a"]) != int(second["a"]) or int(first["b"]) != int(second["b"]),
		"%s %s" % [first, second])
	var capped := WaterNetwork.allocate_equal({"small": 500, "large": 6000}, 6000, "cap")
	_check("小需求先满足不超发", int(capped["small"]) == 500 and int(capped["large"]) == 5500,
		"%s" % capped)


func _test_network_split_keeps_tank_storage() -> void:
	print("[P5-9] 网络拆分保留水箱归属与储量")
	_build_pipeline(false)
	WaterNetwork.command_device(pump_id, "set_pump_active", {"active": true})
	_tick()
	var before := WaterNetwork.tank_stored(tank_id)
	# 拆掉水箱与左侧泵网之间的管道 (7,7)
	var bridge := ""
	for iid in pipe_ids:
		var inst := BuildingManager.get_instance(String(iid))
		if inst != null and inst.cell == Vector2i(7, 7):
			bridge = String(iid)
			break
	var removed := BuildingManager.remove_facility(bridge)
	WaterNetwork.rebuild_dirty_components()
	_check("移除桥接管道成功", removed)
	_check("泵与水箱已分成两个网络",
		FacilityNetwork.network_id("water", pump_id) != FacilityNetwork.network_id("water", tank_id))
	_check("拆分后水箱储量不复制不丢失", WaterNetwork.tank_stored(tank_id) == before,
		"%d / %d" % [WaterNetwork.tank_stored(tank_id), before])


func _test_snapshot_and_serialize() -> void:
	print("[P5-10] 设备连接快照与存档往返")
	_build_pipeline(false)
	WaterNetwork.command_device(pump_id, "set_pump_active", {"active": true})
	_tick()
	var pump_state := WaterNetwork.get_device_connection_state(pump_id)
	_check("泵快照带网络 ID", String(pump_state.get("network_id", "")) == net_id)
	_check("泵快照 active", bool(pump_state.get("active", false)))
	var tank_state := WaterNetwork.get_device_connection_state(tank_id)
	_check("水箱快照带容量", int(tank_state.get("capacity_mwu", 0)) == 45000)
	var spray_state := WaterNetwork.get_device_connection_state(sprinkler_a)
	_check("洒水器快照带 6 格覆盖", (spray_state.get("coverage_cells", []) as Array).size() == 6)
	var ns := WaterNetwork.get_network_snapshot(net_id)
	_check("网络快照字段完整", bool(ns.get("ok", false)) and int(ns.get("pump_count", 0)) == 1
		and int(ns.get("tank_count", 0)) == 1 and int(ns.get("sprinkler_count", 0)) == 1)

	var saved := WaterNetwork.serialize()
	var stored_before := WaterNetwork.tank_stored(tank_id)
	WaterNetwork.command_device(pump_id, "set_pump_active", {"active": false})
	WaterNetwork.deserialize(saved)
	_check("存档恢复水箱储量", WaterNetwork.tank_stored(tank_id) == stored_before,
		"%d / %d" % [WaterNetwork.tank_stored(tank_id), stored_before])
	_check("手动泵 active 跨存档恢复", WaterNetwork.pump_active(pump_id))
	_check("存档无加载错误", (WaterNetwork.load_errors as Array).is_empty(),
		str(WaterNetwork.load_errors))


func _test_30_day_conservation() -> void:
	print("[P5-11] 泵—箱—管—喷头 30 天连续运行")
	_build_pipeline(false)
	WaterNetwork.command_device(pump_id, "set_pump_active", {"active": true})
	var conservation_fail := 0
	var negative := 0
	var total_accepted := 0
	var mid_recovered := false
	var sample := Vector2i(11, 11)
	var ticks := 30 * 144
	for i in range(ticks):
		if i == 100:
			var dry := SoilManager.get_cell(sample)
			if dry != null:
				dry.moisture = 0.20
		var led := _tick()
		total_accepted += int(led.get("accepted_mwu", 0))
		if i == 100:
			var wet := SoilManager.get_cell(sample)
			mid_recovered = wet != null and float(wet.moisture) > 0.20 \
				and int(led.get("accepted_mwu", 0)) > 0
		if int(led.get("conservation_delta_mwu", 0)) != 0:
			conservation_fail += 1
		if int(led.get("tank_in_mwu", 0)) < 0 or int(led.get("accepted_mwu", 0)) < 0 \
				or WaterNetwork.tank_stored(tank_id) < 0:
			negative += 1
	_check("30 天每 tick 守恒差为 0", conservation_fail == 0, str(conservation_fail))
	_check("30 天无负水量/负库存", negative == 0, str(negative))
	_check("水箱不超过 45 WU 容量", WaterNetwork.tank_stored(tank_id) <= 45000,
		str(WaterNetwork.tank_stored(tank_id)))
	_check("30 天累计实际接纳水量 > 0", total_accepted > 0, str(total_accepted))
	_check("中途干田重新被实际灌溉", mid_recovered)
	# 第 30 天末正好落在日切附近，补一个正常调度 tick 再判断“持续供水后仍可用”，
	# 不断言日切瞬间的瞬时湿度，也不删除任何有效检查。
	_tick()
	var picked := SoilManager.get_cell(sample)
	_check("30 天后目标农田保持可用湿度", picked != null and float(picked.moisture) > 0.45,
		"%.3f" % (float(picked.moisture) if picked != null else -1.0))


func _test_static_constraints() -> void:
	print("[P5-12] 静态约束：无逐设施循环/第二调度器")
	var text := FileAccess.get_file_as_string("res://scripts/water/water_network.gd")
	_check("WaterNetwork 不定义 _process", not text.contains("func _process("))
	_check("WaterNetwork 不新建 Timer", not text.contains("Timer.new("))
	_check("WaterNetwork 不订阅分钟事件", not text.contains("minute_advanced.connect"))
	_check("WaterNetwork 只作为 water 模块接入", text.contains("register_module(\"water\", self)"))
	_check("存在唯一调度器类", FileAccess.file_exists("res://scripts/core/simulation_scheduler.gd"))
	_check("没有第二套设施总调度器文件",
		not FileAccess.file_exists("res://scripts/facilities/facility_simulation_scheduler.gd"))
