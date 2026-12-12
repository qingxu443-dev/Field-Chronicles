extends Node
## P6b-1 水阀与关断拓扑测试
## 覆盖：水阀定义、开阀合网、关阀拆网、关阀断流、重新开阀恢复、
##       配置持久化、非法命令拒绝与静态约束。
## 运行：godot --headless --path <project> res://tests/test_water_valve.tscn

var passed := 0
var failed := 0
var lines: Array = []
var pump_id := ""
var valve_id := ""
var tank_id := ""
var pipe_a := ""
var pipe_b := ""
var net_id := ""


func _ready() -> void:
	print("======== 沃野纪事 水阀与关断拓扑测试（P6b-1）========")
	TimeManager.running = false
	_test_definition()
	_test_build_and_demolish()
	_test_open_topology()
	_test_close_splits_network()
	_test_close_blocks_flow()
	_test_reopen_restores_flow()
	_test_configuration_save_roundtrip()
	_test_invalid_commands()
	_test_static_constraints()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 水阀测试通过 %d / 失败 %d ========" % [passed, failed])
	_reset_world()
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _reset_world() -> void:
	TimeManager.reset_to_new_game()
	TimeManager.running = false
	BuildingManager.clear_all()
	SoilManager.build_farm(Rect2i(10, 11, 4, 2))
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	WaterNetwork.rebuild_dirty_components()
	pump_id = ""
	valve_id = ""
	tank_id = ""
	pipe_a = ""
	pipe_b = ""
	net_id = ""


## 布局：水泵(2,8) → 水阀(3,8) → 管道(4,8) → 管道(5,8) → 水箱(6,8) 2×2
func _build_chain() -> void:
	_reset_world()
	pump_id = BuildingManager.force_place_facility("water_pump", Vector2i(2, 8), 0)
	valve_id = BuildingManager.force_place_facility("water_valve", Vector2i(3, 8), 0)
	pipe_a = BuildingManager.force_place_facility("water_pipe", Vector2i(4, 8), 0)
	pipe_b = BuildingManager.force_place_facility("water_pipe", Vector2i(5, 8), 0)
	tank_id = BuildingManager.force_place_facility("water_tank", Vector2i(6, 8), 0)
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	WaterNetwork.rebuild_dirty_components()
	net_id = FacilityNetwork.network_id("water", pump_id)


func _tick() -> Dictionary:
	TimeManager.advance_minutes(10)
	return WaterNetwork.last_ledgers.get(net_id, {})


func _test_definition() -> void:
	print("[P6b-1-0] 水阀定义")
	_reset_world()
	_check("水阀定义存在", BuildingManager.defs.has("water_valve"))
	var def: Dictionary = BuildingManager.defs.get("water_valve", {})
	_check("水阀是 1×1", (def.get("size", []) as Array) == [1, 1])
	_check("水阀有四个方向端口", (def.get("ports", []) as Array).size() == 4)
	_check("水阀不可旋转", String(def.get("rotation_policy", "")) == "none")
	_check("水阀带关断标记", bool(def.get("show_flow_state", false)))
	_check("水阀默认开启", bool((def.get("default_configuration", {}) as Dictionary).get("flow_enabled", true)))


func _test_build_and_demolish() -> void:
	print("[P6b-1-0b] 水阀实际建造与拆除")
	_reset_world()
	InventoryManager.add_to_warehouse("timber", 10)
	InventoryManager.add_to_warehouse("stone", 10)
	var res := FacilityBuildService.build("water_valve", Vector2i(12, 8), 0)
	_check("水阀原子建造成功", bool(res.get("ok", false)), str(res))
	var iid := String(res.get("instance_id", ""))
	_check("水阀建造返回实例 ID", iid != "")
	_check("水阀建成后默认开启", WaterNetwork.valve_open(iid))
	var dem := FacilityBuildService.demolish(iid)
	_check("水阀拆除成功并退款", bool(dem.get("ok", false)), str(dem))
	_check("水阀实例已移除", BuildingManager.get_instance(iid) == null)


func _test_open_topology() -> void:
	print("[P6b-1-1] 开阀时是一条完整水网")
	_build_chain()
	var comp: Array = FacilityNetwork.components("water").get(net_id, [])
	_check("水泵、水阀、两段管道、水箱在同一网络", comp.size() == 5, str(comp))
	_check("水阀有网络 ID", FacilityNetwork.network_id("water", valve_id) == net_id)
	_check("水阀默认开启", WaterNetwork.valve_open(valve_id))
	var snap := WaterNetwork.get_network_snapshot(net_id)
	_check("网络快照统计到 1 个水阀", int(snap.get("valve_count", 0)) == 1, str(snap.get("valve_count", -1)))


func _test_close_splits_network() -> void:
	print("[P6b-1-2] 关阀把水网拆成两个分量")
	var res := WaterNetwork.command_device(valve_id, "set_valve_open", {"open": false})
	_check("关闭水阀成功", bool(res.get("ok", false)), str(res))
	_check("关闭后阀门报告为关", not WaterNetwork.valve_open(valve_id))
	var pump_net := FacilityNetwork.network_id("water", pump_id)
	var tank_net := FacilityNetwork.network_id("water", tank_id)
	_check("关闭的阀门不属于任何网络", FacilityNetwork.network_id("water", valve_id) == "")
	_check("泵侧和水箱侧已拆分", pump_net != "" and tank_net != "" and pump_net != tank_net,
		"%s / %s" % [pump_net, tank_net])
	_check("拆分后正好两个水网分量", FacilityNetwork.components("water").size() == 2,
		str(FacilityNetwork.components("water").keys()))
	var state := WaterNetwork.get_device_connection_state(valve_id)
	_check("设备快照显示阀门未接入", not bool(state.get("connected", true)))
	_check("设备快照显示阀门为关", not bool(state.get("open", true)))


func _test_close_blocks_flow() -> void:
	print("[P6b-1-3] 关阀后水箱不再进水")
	_build_chain()
	WaterNetwork.command_device(pump_id, "set_pump_active", {"active": true})
	WaterNetwork.command_device(valve_id, "set_valve_open", {"open": false})
	var pump_net := FacilityNetwork.network_id("water", pump_id)
	var led := _tick()
	_check("关阀后水箱储量保持 0", WaterNetwork.tank_stored(tank_id) == 0,
		str(WaterNetwork.tank_stored(tank_id)))
	_check("关阀 tick 仍守恒", int(led.get("conservation_delta_mwu", 999)) == 0,
		str(led.get("conservation_delta_mwu", 999)))
	_check("泵侧没有把水送进被隔断的水箱", int(led.get("tank_in_mwu", 0)) == 0,
		str(led.get("tank_in_mwu", 0)))
	_check("泵侧多余水计为溢流", int(led.get("overflow_mwu", 0)) == 9000,
		str(led.get("overflow_mwu", 0)))
	_check("关阀期间泵侧网络仍可查询", FacilityNetwork.components("water").has(pump_net))


func _test_reopen_restores_flow() -> void:
	print("[P6b-1-4] 重新开阀恢复输水")
	_build_chain()
	var closed := WaterNetwork.command_device(valve_id, "set_valve_open", {"open": false})
	_check("先关阀成功", bool(closed.get("ok", false)))
	var opened := WaterNetwork.command_device(valve_id, "set_valve_open", {"open": true})
	_check("再开阀成功", bool(opened.get("ok", false)))
	_check("开阀后重新与水泵同网",
		FacilityNetwork.network_id("water", valve_id) != ""
		and FacilityNetwork.network_id("water", valve_id) == FacilityNetwork.network_id("water", pump_id))
	WaterNetwork.command_device(pump_id, "set_pump_active", {"active": true})
	net_id = FacilityNetwork.network_id("water", pump_id)
	var led := _tick()
	_check("开阀后水箱收到 9 WU", WaterNetwork.tank_stored(tank_id) == 9000,
		str(WaterNetwork.tank_stored(tank_id)))
	_check("开阀 tick 守恒", int(led.get("conservation_delta_mwu", 999)) == 0,
		str(led.get("conservation_delta_mwu", 999)))


func _test_configuration_save_roundtrip() -> void:
	print("[P6b-1-5] 水阀配置进入实例存档字段")
	_build_chain()
	WaterNetwork.command_device(valve_id, "set_valve_open", {"open": false})
	var inst := BuildingManager.get_instance(valve_id)
	var restored := FacilityInstance.from_dict(inst.to_dict())
	_check("关闭状态写入 configuration", not bool(restored.configuration.get("flow_enabled", true)),
		str(restored.configuration))


func _test_invalid_commands() -> void:
	print("[P6b-1-6] 非法命令与通用配置接口")
	_build_chain()
	var res := WaterNetwork.command_device(pump_id, "set_valve_open", {"open": false})
	_check("对水泵开阀被拒绝", not bool(res.get("ok", false)))
	_check("错误码为 not_valve", String(res.get("error", "")) == "not_valve")
	var missing := WaterNetwork.command_device("no_such_valve", "set_valve_open", {"open": false})
	_check("不存在设施开阀被拒绝", not bool(missing.get("ok", false)))
	var bad := BuildingManager.set_instance_configuration(valve_id, "", false)
	_check("空配置键被拒绝", not bad)
	var toggled := WaterNetwork.command_device(valve_id, "toggle_valve")
	_check("toggle_valve 可关闭", bool(toggled.get("ok", false)) and not bool(toggled.get("open", true)))
	var toggled2 := WaterNetwork.command_device(valve_id, "toggle_valve")
	_check("toggle_valve 可再打开", bool(toggled2.get("ok", false)) and bool(toggled2.get("open", false)))


func _test_static_constraints() -> void:
	print("[P6b-1-7] 静态约束")
	var net_text := FileAccess.get_file_as_string("res://scripts/facilities/facility_network.gd")
	var water_text := FileAccess.get_file_as_string("res://scripts/water/water_network.gd")
	_check("FacilityNetwork 不定义 _process", not net_text.contains("func _process("))
	_check("FacilityNetwork 不新建 Timer", not net_text.contains("Timer.new("))
	_check("WaterNetwork 不定义 _process", not water_text.contains("func _process("))
	_check("WaterNetwork 不新建 Timer", not water_text.contains("Timer.new("))
	_check("水阀关断走增量 sync_instance", net_text.contains("flow_enabled"))
