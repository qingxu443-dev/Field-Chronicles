extends Node
## 自动灌溉（水泵自动模式）测试
## 覆盖：定义与默认值、开启/关闭、水源与耐久门控、缺水启动、满水停机、
##       滞回区间、手动泵不受影响、设施停用停机、存档往返与老档兼容。
## 运行：godot --headless --path <project> res://tests/test_irrigation_auto.tscn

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
	print("======== 沃野纪事 自动灌溉测试 ========")
	TimeManager.running = false
	_test_definition()
	_test_toggle_guards()
	_test_thirsty_field_starts_pump()
	_test_full_tank_and_no_thirst_stops()
	_test_hysteresis_band()
	_test_manual_pump_untouched()
	_test_disabled_facility_stops()
	_test_serialize_roundtrip()
	_test_legacy_save_without_auto()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 自动灌溉通过 %d / 失败 %d ========" % [passed, failed])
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
	# 自动泵需要动力：本套件固定雷暴天（风车因子 1.15 → 封顶 1.0），
	# 让“水泵满速 9 WU”的口径不被风力打折干扰；风力映射本身由 test_power_sources 覆盖。
	WeatherManager.weather = WeatherManager.Kind.STORM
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


## 与 test_water_network 相同的水路：水泵(2,8) → 管道 → 水箱(8,7) → 管道 → 洒水器(11,10) 朝南
func _build_pipeline() -> void:
	var rect := Rect2i(10, 11, 3, 2)
	_reset_world(rect)
	farm = rect
	_plant(rect)
	pump_id = BuildingManager.force_place_facility("water_pump", Vector2i(2, 8), 0)
	var pump_inst := BuildingManager.get_instance(pump_id)
	pump_inst.configuration["durability"] = 100000
	pump_inst.configuration["durability_max"] = 100000
	# 给自动泵配一台风车：自动化必须有动力，这条链在本套件里始终接通。
	var mill := BuildingManager.force_place_facility("windmill", Vector2i(0, 4), 0)
	var mill_inst := BuildingManager.get_instance(mill)
	mill_inst.configuration["durability"] = 100000
	mill_inst.configuration["durability_max"] = 100000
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


func _test_definition() -> void:
	print("[AUTO-1] 水泵自动模式定义")
	_reset_world(Rect2i(10, 11, 3, 2))
	var def: Dictionary = BuildingManager.defs.get("water_pump", {})
	var auto: Dictionary = (def.get("water", {}) as Dictionary).get("automation", {})
	_check("水泵定义带 automation 块", not auto.is_empty(), str(auto))
	_check("自动模式可用", bool(auto.get("auto_available", false)))
	_check("默认仍是手动", not bool(auto.get("auto_default", true)))
	_check("低水位阈值为 0.35（待平衡参数）", is_equal_approx(float(auto.get("low_ratio", -1.0)), 0.35),
		str(auto.get("low_ratio", -1.0)))
	_check("高水位阈值为 0.95（待平衡参数）", is_equal_approx(float(auto.get("high_ratio", -1.0)), 0.95),
		str(auto.get("high_ratio", -1.0)))
	_check("阈值缺口写明了待平衡", String(auto.get("balance_note", "")) != "")
	var def_id := BuildingManager.force_place_facility("water_pump", Vector2i(2, 8), 0)
	_check("新放下的水泵默认手动", not WaterNetwork.pump_auto(def_id))
	_check("新放下的水泵默认不运行", not WaterNetwork.pump_active(def_id))


func _test_toggle_guards() -> void:
	print("[AUTO-2] 开启/关闭与门控")
	_build_pipeline()
	var on := WaterNetwork.command_device(pump_id, "set_pump_auto", {"auto": true})
	_check("井边水泵可开启自动", bool(on.get("ok", false)), str(on))
	_check("开启后状态为自动", WaterNetwork.pump_auto(pump_id))
	var off := WaterNetwork.command_device(pump_id, "set_pump_auto", {"auto": false})
	_check("可切回手动", bool(off.get("ok", false)) and not WaterNetwork.pump_auto(pump_id))
	_check("切回手动会立刻停机", not WaterNetwork.pump_active(pump_id))
	_check("切回手动写明原因", WaterNetwork.pump_auto_reason(pump_id) != "")

	var far_pump := BuildingManager.force_place_facility("water_pump", Vector2i(20, 20), 0)
	var far := WaterNetwork.command_device(far_pump, "set_pump_auto", {"auto": true})
	_check("远离水源不能开启自动", not bool(far.get("ok", false)))
	_check("远离水源错误码为 no_water_source", String(far.get("error", "")) == "no_water_source")

	var not_pump := WaterNetwork.command_device(tank_id, "set_pump_auto", {"auto": true})
	_check("非水泵不能开自动", not bool(not_pump.get("ok", false)))
	_check("非水泵错误码为 not_pump", String(not_pump.get("error", "")) == "not_pump")


func _test_thirsty_field_starts_pump() -> void:
	print("[AUTO-3] 田间缺水时自动泵自行启动")
	_build_pipeline()
	_set_field_moisture(0.30)
	WaterNetwork.command_device(pump_id, "set_pump_auto", {"auto": true})
	_check("开启自动时尚未启动", not WaterNetwork.pump_active(pump_id))
	var led := _tick()
	_check("自动泵在缺水 tick 启动", WaterNetwork.pump_active(pump_id))
	_check("启动原因写明田间缺水", WaterNetwork.pump_auto_reason(pump_id).contains("缺水"),
		WaterNetwork.pump_auto_reason(pump_id))
	_check("本 tick 实际产水 9 WU", int(led.get("pump_mwu", 0)) == 9000, str(led.get("pump_mwu", 0)))
	_check("6 格作物全部被灌溉", int(led.get("accepted_mwu", 0)) == 6000,
		str(led.get("accepted_mwu", 0)))
	var cell := SoilManager.get_cell(Vector2i(11, 11))
	_check("土壤湿度上升", cell != null and float(cell.moisture) > 0.70,
		"%.3f" % (float(cell.moisture) if cell != null else -1.0))
	_check("本 tick 守恒差为 0", int(led.get("conservation_delta_mwu", 999)) == 0,
		str(led.get("conservation_delta_mwu", 999)))
	_check("多余 3 WU 进了水箱", int(led.get("tank_in_mwu", 0)) == 3000,
		str(led.get("tank_in_mwu", 0)))


func _test_full_tank_and_no_thirst_stops() -> void:
	print("[AUTO-4] 水够用且不缺水时自动停机，不白白溢流")
	_build_pipeline()
	WaterNetwork.command_device(pump_id, "set_pump_auto", {"auto": true})
	_set_field_moisture(1.0)
	WaterNetwork.command_device(tank_id, "set_tank_stored", {"stored_mwu": 45000})
	var led := _tick()
	_check("满水且不缺水时自动泵停机", not WaterNetwork.pump_active(pump_id))
	_check("停机原因写明待机或已满", WaterNetwork.pump_auto_reason(pump_id).contains("待机")
		or WaterNetwork.pump_auto_reason(pump_id).contains("满"),
		WaterNetwork.pump_auto_reason(pump_id))
	_check("停机 tick 不产水", int(led.get("pump_mwu", 0)) == 0, str(led.get("pump_mwu", 0)))
	_check("没有产生溢流", int(led.get("overflow_mwu", 0)) == 0, str(led.get("overflow_mwu", 0)))
	_check("水箱仍是满的", WaterNetwork.tank_stored(tank_id) == 45000,
		str(WaterNetwork.tank_stored(tank_id)))


func _test_hysteresis_band() -> void:
	print("[AUTO-5] 低/高水位之间保持原状态（滞回）")
	_build_pipeline()
	WaterNetwork.command_device(pump_id, "set_pump_auto", {"auto": true})
	_set_field_moisture(1.0)
	# 50% 水位落在 35%–95% 之间：已停机就继续停，不会被“没满”拉起来。
	WaterNetwork.command_device(tank_id, "set_tank_stored", {"stored_mwu": 22500})
	_tick()
	_check("落在区间内且已停机时保持停机", not WaterNetwork.pump_active(pump_id))
	# 低于低水位：即使不缺水也补库。
	WaterNetwork.command_device(tank_id, "set_tank_stored", {"stored_mwu": 4000})
	_tick()
	_check("低于 35% 时自动补库", WaterNetwork.pump_active(pump_id))
	_check("补库原因写明水位", WaterNetwork.pump_auto_reason(pump_id).contains("35"),
		WaterNetwork.pump_auto_reason(pump_id))
	_check("补库后水位上升", WaterNetwork.tank_stored(tank_id) > 4000,
		str(WaterNetwork.tank_stored(tank_id)))
	# 只到 60%：仍在区间内，泵应继续跑到 95% 才停。
	WaterNetwork.command_device(tank_id, "set_tank_stored", {"stored_mwu": 27000})
	_tick()
	_check("区间内已运行时继续运行", WaterNetwork.pump_active(pump_id))
	WaterNetwork.command_device(tank_id, "set_tank_stored", {"stored_mwu": 44100})
	var led := _tick()
	_check("到 95% 以上才停机", not WaterNetwork.pump_active(pump_id))
	# 判定发生在结算之前：这一 tick 已经停机，所以不再产水，也不会白白溢流。
	_check("停机判定在结算前生效，本 tick 不产水", int(led.get("pump_mwu", 0)) == 0,
		str(led.get("pump_mwu", 0)))
	_check("停机 tick 没有溢流", int(led.get("overflow_mwu", 0)) == 0,
		str(led.get("overflow_mwu", 0)))


func _test_manual_pump_untouched() -> void:
	print("[AUTO-6] 手动泵不被自动规则接管")
	_build_pipeline()
	_set_field_moisture(0.20)
	var led := _tick()
	_check("手动泵在缺水时也不会自行启动", not WaterNetwork.pump_active(pump_id))
	_check("手动泵本 tick 不产水", int(led.get("pump_mwu", 0)) == 0, str(led.get("pump_mwu", 0)))
	_check("缺水仍然被记为需求", int(led.get("demand_mwu", 0)) == 6000,
		str(led.get("demand_mwu", 0)))
	_check("没有水就没有接纳", int(led.get("accepted_mwu", 0)) == 0,
		str(led.get("accepted_mwu", 0)))
	var manual := WaterNetwork.command_device(pump_id, "set_pump_active", {"active": true})
	_check("手动按住仍可启动", bool(manual.get("ok", false)), str(manual))
	_tick()
	_check("手动启动后正常灌溉", WaterNetwork.pump_active(pump_id))


func _test_disabled_facility_stops() -> void:
	print("[AUTO-7] 设施停用后自动泵必须停机")
	_build_pipeline()
	_set_field_moisture(0.30)
	WaterNetwork.command_device(pump_id, "set_pump_auto", {"auto": true})
	_tick()
	_check("先确认已在运行", WaterNetwork.pump_active(pump_id))
	BuildingManager.set_instance_state(pump_id, FacilityInstance.STATE_DISABLED)
	var led := _tick()
	_check("停用后自动泵停机", not WaterNetwork.pump_active(pump_id))
	_check("停用原因写明设施已停用", WaterNetwork.pump_auto_reason(pump_id).contains("停用"),
		WaterNetwork.pump_auto_reason(pump_id))
	_check("停用 tick 不产水", int(led.get("pump_mwu", 0)) == 0, str(led.get("pump_mwu", 0)))


func _test_serialize_roundtrip() -> void:
	print("[AUTO-8] 自动开关进存档并能读回")
	_build_pipeline()
	WaterNetwork.command_device(pump_id, "set_pump_auto", {"auto": true})
	var data := WaterNetwork.serialize()
	_check("水网存档版本升到 3", int(data.get("schema_version", 0)) == 3,
		str(data.get("schema_version", 0)))
	var pumps: Dictionary = data.get("pump_states", {})
	_check("水泵条目写了 auto", bool((pumps.get(pump_id, {}) as Dictionary).get("auto", false)),
		str(pumps.get(pump_id, {})))

	WaterNetwork.command_device(pump_id, "set_pump_auto", {"auto": false})
	_check("切换后内存为手动", not WaterNetwork.pump_auto(pump_id))
	WaterNetwork.deserialize(data)
	_check("读档后恢复自动", WaterNetwork.pump_auto(pump_id))
	_check("读档不会把泵凭空点亮", not WaterNetwork.pump_active(pump_id))


func _test_legacy_save_without_auto() -> void:
	print("[AUTO-9] 老档（无 auto 字段）按手动处理")
	_build_pipeline()
	WaterNetwork.command_device(pump_id, "set_pump_auto", {"auto": true})
	var data := WaterNetwork.serialize()
	data["schema_version"] = 2
	var pumps: Dictionary = data.get("pump_states", {})
	var entry: Dictionary = (pumps.get(pump_id, {}) as Dictionary).duplicate(true)
	entry.erase("auto")
	pumps[pump_id] = entry
	data["pump_states"] = pumps
	var res := WaterNetwork.deserialize(data)
	_check("老档读档成功", bool(res.get("ok", false)), str(res))
	_check("缺少 auto 时按手动处理", not WaterNetwork.pump_auto(pump_id))
	_check("老档不会自动启动水泵", not WaterNetwork.pump_active(pump_id))
