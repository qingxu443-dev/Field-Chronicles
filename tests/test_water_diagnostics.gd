extends Node
## 水网 12 类统一诊断测试：问题码、位置、范围、原因、建议、网络级去重。
## 运行：godot --headless --path <project> res://tests/test_water_diagnostics.tscn

var passed := 0
var failed := 0
var lines: Array = []
var stage: Node2D


func _ready() -> void:
	print("======== 沃野纪事 水网 12 类诊断测试 ========")
	TimeManager.running = false
	stage = Node2D.new()
	stage.name = "DiagStage"
	add_child(stage)
	BuildingManager.container = stage
	_test_catalog()
	_test_no_source_and_disconnected()
	_test_blocked_pipe()
	_test_pump_inactive_and_damaged()
	_test_tank_empty_and_full()
	_test_valve_closed()
	_test_irrigation_no_crop()
	_test_wrong_connection()
	_test_capacity_and_pump_insufficient()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 水网诊断通过 %d / 失败 %d ========" % [passed, failed])
	BuildingManager.clear_all()
	stage.queue_free()
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _reset() -> void:
	TimeManager.reset_to_new_game()
	TimeManager.running = false
	BuildingManager.container = stage
	BuildingManager.clear_all()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	CraftingManager.reset()
	FacilityDurability.ensure_loaded()
	WaterNetwork.last_ledgers.clear()
	WaterNetwork.rebuild_dirty_components()


func _codes(diag: Dictionary) -> Array:
	var out: Array = []
	for raw in diag.get("issues", []) as Array:
		out.append(String((raw as Dictionary).get("code", "")))
	return out


func _has(diag: Dictionary, code: String) -> bool:
	return _codes(diag).has(code)


func _issues_of(diag: Dictionary, code: String) -> Array:
	var out: Array = []
	for raw in diag.get("issues", []) as Array:
		if String((raw as Dictionary).get("code", "")) == code:
			out.append(raw)
	return out


func _test_catalog() -> void:
	print("[WD1] 12 类诊断目录")
	_reset()
	var diag := WaterDiagnostics.collect()
	var counts: Dictionary = diag.get("counts", {}) as Dictionary
	for code in WaterDiagnostics.CODES:
		_check("目录含 %s" % code, counts.has(code), code)
	_check("目录恰好 12 类", WaterDiagnostics.CODES.size() == 12, str(WaterDiagnostics.CODES.size()))
	_check("无设施时问题为 0", int(diag.get("total", -1)) == 0, str(diag.get("total")))


func _test_no_source_and_disconnected() -> void:
	print("[WD2] 水源缺失与管道断开")
	_reset()
	var far_pump := BuildingManager.force_place_facility("water_pump", Vector2i(20, 20))
	var pipe := BuildingManager.force_place_facility("water_pipe", Vector2i(15, 15))
	WaterNetwork.rebuild_dirty_components()
	var diag := WaterDiagnostics.collect()
	_check("检测水源缺失", _has(diag, "no_water_source"), str(_codes(diag)))
	_check("检测孤管断开", _has(diag, "pipe_disconnected"), str(_codes(diag)))
	var issue := _issues_of(diag, "no_water_source")
	_check("问题含位置", not issue.is_empty() and (issue[0] as Dictionary).has("location"))
	_check("问题含范围", not issue.is_empty() and String((issue[0] as Dictionary).get("scope", "")) != "")
	_check("问题含原因", not issue.is_empty() and String((issue[0] as Dictionary).get("reason", "")) != "")
	_check("问题含建议", not issue.is_empty() and String((issue[0] as Dictionary).get("suggestion", "")) != "")
	_check("问题绑定实例", not issue.is_empty() and String((issue[0] as Dictionary).get("instance_id", "")) == far_pump)
	_check("孤管绑定实例", _issues_of(diag, "pipe_disconnected").size() == 1)
	_check("孤管实例正确", String((_issues_of(diag, "pipe_disconnected")[0] as Dictionary).get("instance_id", "")) == pipe)


func _test_blocked_pipe() -> void:
	print("[WD3] 管道堵塞")
	_reset()
	var pipe := BuildingManager.force_place_facility("water_pipe", Vector2i(15, 15))
	BuildingManager.get_instance(pipe).configuration["blocked"] = true
	WaterNetwork.rebuild_dirty_components()
	var diag := WaterDiagnostics.collect()
	_check("检测管道堵塞", _has(diag, "pipe_blocked"), str(_codes(diag)))
	var issue := _issues_of(diag, "pipe_blocked")[0] as Dictionary
	_check("堵塞为错误级", String(issue.get("severity", "")) == "error", str(issue))
	_check("堵塞建议含更换", String(issue.get("suggestion", "")).contains("更换"), str(issue))


func _test_pump_inactive_and_damaged() -> void:
	print("[WD4] 水泵未启动与设施损坏")
	_reset()
	var pump := BuildingManager.force_place_facility("water_pump", Vector2i(3, 9))
	WaterNetwork.rebuild_dirty_components()
	var diag := WaterDiagnostics.collect()
	_check("检测水泵未启动", _has(diag, "pump_inactive"), str(_codes(diag)))
	BuildingManager.set_instance_state(pump, "faulted")
	diag = WaterDiagnostics.collect()
	_check("检测设施损坏", _has(diag, "facility_damaged"), str(_codes(diag)))
	_check("损坏优先于启动提示", not _has(diag, "pump_inactive"), str(_codes(diag)))


func _test_tank_empty_and_full() -> void:
	print("[WD5] 水箱为空与已满")
	_reset()
	var tank := BuildingManager.force_place_facility("water_tank", Vector2i(6, 9))
	WaterNetwork.rebuild_dirty_components()
	var diag := WaterDiagnostics.collect()
	_check("检测水箱为空", _has(diag, "tank_empty"), str(_codes(diag)))
	var cap := WaterNetwork.tank_capacity(BuildingManager.get_instance(tank))
	WaterNetwork.tank_states[tank]["stored_mwu"] = cap
	diag = WaterDiagnostics.collect()
	_check("检测水箱已满", _has(diag, "tank_full"), str(_codes(diag)))
	var issue := _issues_of(diag, "tank_full")[0] as Dictionary
	_check("满箱为提示级", String(issue.get("severity", "")) == "info", str(issue))


func _test_valve_closed() -> void:
	print("[WD6] 阀门关闭")
	_reset()
	var valve := BuildingManager.force_place_facility("water_valve", Vector2i(10, 10))
	BuildingManager.set_instance_configuration(valve, "flow_enabled", false)
	WaterNetwork.rebuild_dirty_components()
	var diag := WaterDiagnostics.collect()
	_check("检测阀门关闭", _has(diag, "valve_closed"), str(_codes(diag)))
	var issue := _issues_of(diag, "valve_closed")[0] as Dictionary
	_check("阀门关闭为警告", String(issue.get("severity", "")) == "warning", str(issue))
	_check("阀门关闭建议含打开", String(issue.get("suggestion", "")).contains("打开"), str(issue))


func _test_irrigation_no_crop() -> void:
	print("[WD7] 灌溉范围无作物")
	_reset()
	var sprinkler := BuildingManager.force_place_facility("water_sprinkler", Vector2i(15, 15), 2)
	WaterNetwork.rebuild_dirty_components()
	var diag := WaterDiagnostics.collect()
	_check("检测灌溉无作物", _has(diag, "irrigation_no_crop"), str(_codes(diag)))
	var issue := _issues_of(diag, "irrigation_no_crop")[0] as Dictionary
	_check("灌溉问题含覆盖格数", String(issue.get("reason", "")).contains("覆盖"), str(issue))
	_check("灌溉问题实例正确", String(issue.get("instance_id", "")) == sprinkler)


func _test_wrong_connection() -> void:
	print("[WD8] 设施连接错误")
	_reset()
	var pump := BuildingManager.force_place_facility("water_pump", Vector2i(3, 9))
	var pipe := BuildingManager.force_place_facility("water_pipe", Vector2i(4, 9))
	WaterNetwork.rebuild_dirty_components()
	var diag := WaterDiagnostics.collect()
	_check("检测泵无承接端", _has(diag, "wrong_connection"), str(_codes(diag)))
	var issue := _issues_of(diag, "wrong_connection")[0] as Dictionary
	_check("连接错误绑定泵", String(issue.get("instance_id", "")) == pump)
	_check("连接错误原因含水箱", String(issue.get("reason", "")).contains("水箱"), str(issue))


func _test_capacity_and_pump_insufficient() -> void:
	print("[WD9] 容量不足与泵供水不足")
	_reset()
	var pump := BuildingManager.force_place_facility("water_pump", Vector2i(2, 8))
	for x in range(3, 8):
		BuildingManager.force_place_facility("water_pipe", Vector2i(x, 8))
	BuildingManager.force_place_facility("water_pipe", Vector2i(7, 7))
	var tank := BuildingManager.force_place_facility("water_tank", Vector2i(8, 7))
	for x in range(8, 12):
		BuildingManager.force_place_facility("water_pipe", Vector2i(x, 9))
	var sprinkler := BuildingManager.force_place_facility("water_sprinkler", Vector2i(11, 10), 2)
	WaterNetwork.rebuild_dirty_components()
	WaterNetwork.command_device(pump, "set_pump_active", {"active": true})
	var nid := FacilityNetwork.network_id("water", pump)
	WaterNetwork.last_ledgers[nid] = {
		"demand_mwu": 2000, "accepted_mwu": 1000, "pump_mwu": 1000,
	}
	var diag := WaterDiagnostics.collect()
	_check("检测泵供水不足", _has(diag, "pump_insufficient"), str(_codes(diag)))
	_check("容量不足只报一次", _issues_of(diag, "capacity_insufficient").size() == 0,
		str(_issues_of(diag, "capacity_insufficient")))
	WaterNetwork.last_ledgers[nid] = {
		"demand_mwu": 2000, "accepted_mwu": 1000, "pump_mwu": 2000,
	}
	diag = WaterDiagnostics.collect()
	_check("检测网络容量不足", _has(diag, "capacity_insufficient"), str(_codes(diag)))
	_check("网络容量问题去重", _issues_of(diag, "capacity_insufficient").size() == 1,
		str(_issues_of(diag, "capacity_insufficient").size()))
	var issue := _issues_of(diag, "capacity_insufficient")[0] as Dictionary
	_check("容量问题绑定网络", String(issue.get("network_id", "")) == nid, str(issue))
	_check("网络总览含成员数", not (diag.get("networks", []) as Array).is_empty())
