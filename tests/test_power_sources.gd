extends Node
## 动力设施（风车 / 水轮）与水泵耗能测试
## 覆盖：定义与放置规则、风力映射、供能半径、自动泵无动力不启动、
##       动力不足降速、水轮满功率、多源叠加、手动泵不受限、停用动力源。
## 运行：godot --headless --path <project> res://tests/test_power_sources.tscn

const PowerSources := preload("res://scripts/power/power_sources.gd")

var passed := 0
var failed := 0
var lines: Array = []
var pump_id := ""
var tank_id := ""
var sprinkler_id := ""
var pipe_ids: Array = []
var farm := Rect2i()
var net_id := ""


func _ready() -> void:
	print("======== 沃野纪事 动力设施测试 ========")
	TimeManager.running = false
	_test_definitions()
	_test_placement_rules()
	_test_wind_factor_by_weather()
	_test_supply_radius()
	_test_auto_pump_needs_power()
	_test_throttled_output()
	_test_water_wheel_full_power()
	_test_multiple_sources()
	_test_manual_pump_unaffected()
	_test_disabled_source()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 动力设施通过 %d / 失败 %d ========" % [passed, failed])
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
	if TimeManager.day_started.is_connected(WeatherManager._on_day_started):
		TimeManager.day_started.disconnect(WeatherManager._on_day_started)
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	WeatherManager.base_temp = 16.0
	BuildingManager.clear_all()
	SoilManager.build_farm(farm_rect if farm_rect != Rect2i() else Rect2i(10, 11, 4, 2))
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	WaterNetwork.rebuild_dirty_components()
	pump_id = ""
	tank_id = ""
	sprinkler_id = ""
	pipe_ids.clear()
	farm = Rect2i()
	net_id = ""


func _plant(rect: Rect2i, crop_id: String = "wheat") -> void:
	for x in range(rect.position.x, rect.end.x):
		for y in range(rect.position.y, rect.end.y):
			var c := Vector2i(x, y)
			SoilManager.till(c)
			SoilManager.set_crop(c, crop_id, 0)


func _set_field_moisture(value: float) -> void:
	for x in range(farm.position.x, farm.end.x):
		for y in range(farm.position.y, farm.end.y):
			var c := SoilManager.get_cell(Vector2i(x, y))
			if c != null:
				c.moisture = value


func _place_pipe(cell: Vector2i) -> String:
	var iid := BuildingManager.force_place_facility("water_pipe", cell, 0)
	pipe_ids.append(iid)
	return iid


## 泵(2,8) → 管道 → 水箱(8,7) → 管道 → 洒水器(11,10) 朝南，与 test_water_network 同一水路。
func _build_pipeline() -> void:
	var rect := Rect2i(10, 11, 3, 2)
	_reset_world(rect)
	farm = rect
	_plant(rect)
	pump_id = BuildingManager.force_place_facility("water_pump", Vector2i(2, 8), 0)
	var pump_inst := BuildingManager.get_instance(pump_id)
	pump_inst.configuration["durability"] = 100000
	pump_inst.configuration["durability_max"] = 100000
	for x in range(3, 8):
		_place_pipe(Vector2i(x, 8))
	_place_pipe(Vector2i(7, 7))
	tank_id = BuildingManager.force_place_facility("water_tank", Vector2i(8, 7), 0)
	for x in range(8, 12):
		_place_pipe(Vector2i(x, 9))
	sprinkler_id = BuildingManager.force_place_facility("water_sprinkler", Vector2i(11, 10), 2)
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	WaterNetwork.rebuild_dirty_components()
	net_id = FacilityNetwork.network_id("water", pump_id)


func _tick() -> Dictionary:
	TimeManager.advance_minutes(10)
	return WaterNetwork.last_ledgers.get(net_id, {})


func _place_source(def_id: String, cell: Vector2i) -> String:
	var iid := BuildingManager.force_place_facility(def_id, cell, 0)
	var inst := BuildingManager.get_instance(iid)
	inst.configuration["durability"] = 100000
	inst.configuration["durability_max"] = 100000
	return iid


func _test_definitions() -> void:
	print("[PWR-1] 动力设施定义")
	_reset_world(Rect2i(10, 11, 3, 2))
	for id in ["windmill", "water_wheel"]:
		_check("%s 定义存在" % id, BuildingManager.defs.has(id))
	var wind: Dictionary = BuildingManager.defs.get("windmill", {})
	var wheel: Dictionary = BuildingManager.defs.get("water_wheel", {})
	var wpow: Dictionary = wind.get("power", {})
	var hpow: Dictionary = wheel.get("power", {})
	_check("风车是动力源", String(wpow.get("role", "")) == "source")
	_check("风车动力类型为 wind", String(wpow.get("kind", "")) == "wind")
	_check("风车额定出力 9000", int(wpow.get("output_per_tick", 0)) == 9000)
	_check("风车供能半径 4 格", int(wpow.get("range", 0)) == 4)
	_check("风车参数标注待平衡", String(wpow.get("balance_note", "")) != "")
	_check("水轮动力类型为 water", String(hpow.get("kind", "")) == "water")
	_check("水轮额定出力 9000", int(hpow.get("output_per_tick", 0)) == 9000)
	var pump_water: Dictionary = (BuildingManager.defs.get("water_pump", {}) as Dictionary).get("water", {})
	var ppow: Dictionary = pump_water.get("power", {})
	_check("水泵有动力需求配置", not ppow.is_empty(), str(ppow))
	_check("水泵每 tick 需要 9000 动力", int(ppow.get("demand_per_tick", 0)) == 9000)
	_check("手动摇泵标注不受动力限制", bool(ppow.get("manual_ok", false)))
	_check("自动模式需要动力", bool(ppow.get("auto_needs_power", false)))


func _test_placement_rules() -> void:
	print("[PWR-2] 水轮必须临水，普通设施不能上河岸")
	_reset_world(Rect2i(10, 11, 3, 2))
	var near := BuildingManager.can_place_building("water_wheel", Vector2i(42, 19), 0)
	_check("水轮能架在临水河岸", bool(near.get("ok", false)), str(near))
	var far := BuildingManager.can_place_building("water_wheel", Vector2i(32, 15), 0)
	_check("离水远的地方放不了水轮", not bool(far.get("ok", false)))
	_check("拒绝原因写明必须临水", String(far.get("reason", "")).contains("水"), str(far.get("reason", "")))
	var bank_pump := BuildingManager.can_place_building("water_pump", Vector2i(43, 19), 0)
	_check("普通设施仍然不能压河岸", not bool(bank_pump.get("ok", false)), str(bank_pump))
	var wind := BuildingManager.can_place_building("windmill", Vector2i(0, 4), 0)
	_check("风车按普通建筑规则落位", bool(wind.get("ok", false)), str(wind))


func _test_wind_factor_by_weather() -> void:
	print("[PWR-3] 风力随天气变化")
	_reset_world(Rect2i(10, 11, 3, 2))
	var wid := _place_source("windmill", Vector2i(0, 4))
	var wind_inst := BuildingManager.get_instance(wid)
	var expect := {
		WeatherManager.Kind.SUNNY: 0.05,
		WeatherManager.Kind.CLOUDY: 0.15,
		WeatherManager.Kind.RAIN: 0.45,
		WeatherManager.Kind.STORM: 0.85,
	}
	var last_output := -1
	var monotonic := true
	for kind in [WeatherManager.Kind.SUNNY, WeatherManager.Kind.CLOUDY,
			WeatherManager.Kind.RAIN, WeatherManager.Kind.STORM]:
		WeatherManager.weather = kind
		var res := PowerSources.source_output(wind_inst)
		var factor := float(res.get("factor", 0.0))
		var want := 0.30 + float(expect[kind])
		_check("天气 %d 风力因子 %.2f" % [int(kind), want], absf(factor - want) < 0.001,
			"实际 %.3f" % factor)
		var out := int(res.get("output", 0))
		if last_output >= 0 and out <= last_output:
			monotonic = false
		last_output = out
	_check("风越大出力越高（单调）", monotonic)


func _test_supply_radius() -> void:
	print("[PWR-4] 供能半径 4 格")
	_build_pipeline()
	var pump := BuildingManager.get_instance(pump_id)
	var none := PowerSources.supply_for_pump(pump)
	_check("没有动力源时供给为 0", int(none.get("supply", -1)) == 0)
	_check("没有动力源时写明半径", String(none.get("reason", "")).contains("半径"),
		String(none.get("reason", "")))
	_place_source("windmill", Vector2i(0, 4))
	var inside := PowerSources.supply_for_pump(pump)
	_check("4 格内风车可供能", int(inside.get("supply", 0)) > 0, str(inside.get("supply", 0)))
	_check("记录到 1 台动力源", (inside.get("sources", []) as Array).size() == 1)
	BuildingManager.remove_facility(inside.get("sources", [])[0].get("instance_id", ""))
	var outside_id := _place_source("windmill", Vector2i(1, 1))
	var outside := PowerSources.supply_for_pump(pump)
	_check("超出半径的风车不算供能", int(outside.get("supply", -1)) == 0,
		"%s / 风车 %s" % [str(outside.get("supply", 0)), outside_id])


func _test_auto_pump_needs_power() -> void:
	print("[PWR-5] 自动泵没有动力就不启动")
	_build_pipeline()
	_set_field_moisture(0.30)
	WaterNetwork.command_device(pump_id, "set_pump_auto", {"auto": true})
	var led := _tick()
	_check("自动泵在缺水但没有动力时不启动", not WaterNetwork.pump_active(pump_id))
	_check("原因写明没有动力", WaterNetwork.pump_auto_reason(pump_id).contains("没有动力"),
		WaterNetwork.pump_auto_reason(pump_id))
	_check("这一 tick 不产水", int(led.get("pump_mwu", 0)) == 0, str(led.get("pump_mwu", 0)))
	_check("作物缺水仍然被记为需求", int(led.get("demand_mwu", 0)) == 6000,
		str(led.get("demand_mwu", 0)))


func _test_throttled_output() -> void:
	print("[PWR-6] 动力不足时自动泵按比例降速")
	_build_pipeline()
	_set_field_moisture(0.30)
	_place_source("windmill", Vector2i(0, 4))
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	WaterNetwork.command_device(pump_id, "set_pump_auto", {"auto": true})
	var led := _tick()
	_check("晴天有一台风车即可启动", WaterNetwork.pump_active(pump_id),
		WaterNetwork.pump_auto_reason(pump_id))
	# 晴天风力 0.05 → 因子 0.35 → 3150 动力 → 9000 × 0.35 = 3150 mWU
	_check("本 tick 只出 3.15 WU 水", int(led.get("pump_mwu", 0)) == 3150,
		str(led.get("pump_mwu", 0)))
	_check("动力倍率记为 0.35", absf(WaterNetwork.pump_power_ratio(pump_id) - 0.35) < 0.001,
		str(WaterNetwork.pump_power_ratio(pump_id)))
	_check("原因里带动力百分比", WaterNetwork.pump_auto_reason(pump_id).contains("%"),
		WaterNetwork.pump_auto_reason(pump_id))
	_check("作物只被灌了一部分", int(led.get("accepted_mwu", 0)) < 6000,
		str(led.get("accepted_mwu", 0)))
	_check("本 tick 守恒差为 0", int(led.get("conservation_delta_mwu", 999)) == 0,
		str(led.get("conservation_delta_mwu", 999)))
	# 雷暴：因子 1.15 → 10350 动力，泵满速 9000
	WeatherManager.weather = WeatherManager.Kind.STORM
	var storm := _tick()
	_check("雷暴天风车出力足够满速", int(storm.get("pump_mwu", 0)) == 9000,
		str(storm.get("pump_mwu", 0)))
	_check("满速时动力倍率封顶在 1", absf(WaterNetwork.pump_power_ratio(pump_id) - 1.0) < 0.001,
		str(WaterNetwork.pump_power_ratio(pump_id)))


func _test_water_wheel_full_power() -> void:
	print("[PWR-7] 水轮稳定满功率")
	_reset_world(Rect2i(10, 11, 3, 2))
	var wheel := _place_source("water_wheel", Vector2i(42, 19))
	var res := PowerSources.source_output(BuildingManager.get_instance(wheel))
	_check("水轮出力 9000", int(res.get("output", 0)) == 9000, str(res.get("output", 0)))
	_check("水轮因子恒为 1", absf(float(res.get("factor", 0.0)) - 1.0) < 0.001)
	WeatherManager.weather = WeatherManager.Kind.STORM
	var storm := PowerSources.source_output(BuildingManager.get_instance(wheel))
	_check("暴雨不影响水轮", int(storm.get("output", 0)) == 9000, str(storm.get("output", 0)))
	var pump := BuildingManager.force_place_facility("water_pump", Vector2i(40, 19), 0)
	var supply := PowerSources.supply_for_pump(BuildingManager.get_instance(pump))
	_check("水泵接到水轮满供能", absf(float(supply.get("capped_ratio", 0.0)) - 1.0) < 0.001,
		str(supply.get("capped_ratio", 0.0)))


func _test_multiple_sources() -> void:
	print("[PWR-8] 多台动力源叠加")
	_build_pipeline()
	var pump := BuildingManager.get_instance(pump_id)
	_place_source("windmill", Vector2i(0, 4))
	_place_source("windmill", Vector2i(0, 6))
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	var supply := PowerSources.supply_for_pump(pump)
	_check("两台风车都计入", (supply.get("sources", []) as Array).size() == 2,
		str((supply.get("sources", []) as Array).size()))
	_check("晴天两台风车合计 6300 动力", int(supply.get("supply", 0)) == 6300,
		str(supply.get("supply", 0)))
	_check("倍率 0.70 未封顶", absf(float(supply.get("ratio", 0.0)) - 0.7) < 0.001,
		str(supply.get("ratio", 0.0)))


func _test_manual_pump_unaffected() -> void:
	print("[PWR-9] 手动摇泵不受动力限制")
	_build_pipeline()
	_set_field_moisture(0.30)
	var start := WaterNetwork.command_device(pump_id, "set_pump_active", {"active": true})
	_check("没有动力也能手动启动", bool(start.get("ok", false)), str(start))
	var led := _tick()
	_check("手动泵满速产水 9 WU", int(led.get("pump_mwu", 0)) == 9000,
		str(led.get("pump_mwu", 0)))
	_check("手动泵动力倍率保持 1.0", absf(WaterNetwork.pump_power_ratio(pump_id) - 1.0) < 0.001,
		str(WaterNetwork.pump_power_ratio(pump_id)))


func _test_disabled_source() -> void:
	print("[PWR-10] 动力源停用后不再供能")
	_build_pipeline()
	var wind := _place_source("windmill", Vector2i(0, 4))
	var pump := BuildingManager.get_instance(pump_id)
	_check("停用前有供能", int(PowerSources.supply_for_pump(pump).get("supply", 0)) > 0)
	BuildingManager.set_instance_state(wind, FacilityInstance.STATE_DISABLED)
	var after := PowerSources.supply_for_pump(pump)
	_check("停用后供给归零", int(after.get("supply", -1)) == 0, str(after.get("supply", 0)))
	var res := PowerSources.source_output(BuildingManager.get_instance(wind))
	_check("停用原因写明设施已停用", String(res.get("reason", "")).contains("停用"),
		String(res.get("reason", "")))
