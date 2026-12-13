extends Node
## 工坊管理站数据层测试：统一列表、状态、位置、统计、停用/启用、检修。
## 运行：godot --headless --path <project> res://tests/test_workshop_station.tscn

var passed := 0
var failed := 0
var lines: Array = []
var stage: Node2D


func _ready() -> void:
	print("======== 沃野纪事 工坊管理站测试 ========")
	TimeManager.running = false
	stage = Node2D.new()
	stage.name = "StationStage"
	add_child(stage)
	BuildingManager.container = stage
	_test_rows_and_stats()
	_test_toggle_enabled()
	_test_repair_fault()
	_test_unknown_targets()
	_test_labels()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 管理站通过 %d / 失败 %d ========" % [passed, failed])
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


func _test_rows_and_stats() -> void:
	print("[WS1] 列表与统计")
	_reset()
	var pump := BuildingManager.force_place_facility("water_pump", Vector2i(2, 2))
	var tank := BuildingManager.force_place_facility("water_tank", Vector2i(4, 2))
	_check("放置水泵", pump != "", pump)
	_check("放置水箱", tank != "", tank)
	var rows := FacilityAdmin.rows()
	_check("统一列表包含两台设施", rows.size() == 2, str(rows.size()))
	var found_pump := false
	var found_tank := false
	for raw in rows:
		var r: Dictionary = raw
		_check("行含位置", (r.get("cell", []) as Array).size() == 2, str(r))
		_check("行含状态标签", String(r.get("state_label", "")) != "", str(r))
		if String(r.get("instance_id", "")) == pump:
			found_pump = true
			_check("水泵类别为基础设施", String(r.get("category", "")) == "infrastructure", str(r))
		if String(r.get("instance_id", "")) == tank:
			found_tank = true
			_check("水箱详情含储水", String(r.get("detail", "")).contains("储水"), str(r))
	_check("列表可定位水泵", found_pump)
	_check("列表可定位水箱", found_tank)
	var st := FacilityAdmin.stats()
	_check("统计总数 2", int(st.get("total", 0)) == 2, str(st))
	_check("统计运行中 2", int((st.get("by_state", {}) as Dictionary).get("active", 0)) == 2, str(st))
	_check("统计基础设施类别", int((st.get("by_category", {}) as Dictionary).get("infrastructure", 0)) == 2, str(st))
	_check("统计水网容量字段存在", st.has("water_capacity_mwu"))


func _test_toggle_enabled() -> void:
	print("[WS2] 停用与启用")
	_reset()
	var pump := BuildingManager.force_place_facility("water_pump", Vector2i(2, 2))
	var r := FacilityAdmin.set_enabled(pump, false)
	_check("停用成功", bool(r.get("ok", false)), str(r))
	_check("实例状态为停用", String(BuildingManager.get_instance(pump).state) == "disabled")
	var rows := FacilityAdmin.rows()
	_check("列表显示停用", String((rows[0] as Dictionary).get("state_label", "")) == "停用", str(rows))
	var r2 := FacilityAdmin.set_enabled(pump, true)
	_check("重新启用", bool(r2.get("ok", false)), str(r2))
	_check("实例恢复运行", String(BuildingManager.get_instance(pump).state) == "active")


func _test_repair_fault() -> void:
	print("[WS3] 故障检修")
	_reset()
	var pump := BuildingManager.force_place_facility("water_pump", Vector2i(2, 2))
	BuildingManager.set_instance_state(pump, "faulted")
	InventoryManager.add_item("timber", 1)
	InventoryManager.add_item("stone", 1)
	var r := FacilityAdmin.repair(pump)
	_check("故障可检修", bool(r.get("ok", false)), str(r))
	_check("检修后恢复运行", String(BuildingManager.get_instance(pump).state) == "active")
	_check("记录检修次数", int(BuildingManager.get_instance(pump).configuration.get("maintenance_count", 0)) == 1)
	var r2 := FacilityAdmin.repair(pump)
	_check("正常设施不能重复检修", not bool(r2.get("ok", true)), str(r2))
	var dis := FacilityAdmin.set_enabled(pump, false)
	_check("重复停用保持停用", bool(dis.get("ok", false)) and String(BuildingManager.get_instance(pump).state) == "disabled", str(dis))


func _test_unknown_targets() -> void:
	print("[WS4] 未知设施")
	_reset()
	_check("未知设施切换失败", not bool(FacilityAdmin.set_enabled("missing", false).get("ok", true)))
	_check("未知设施检修失败", not bool(FacilityAdmin.repair("missing").get("ok", true)))


func _test_labels() -> void:
	print("[WS5] 状态与类别标签")
	_check("故障标签", FacilityAdmin.state_label("faulted") == "故障")
	_check("基础设施标签", FacilityAdmin.category_label("infrastructure") == "水利与基础设施")
	_check("未知状态原样返回", FacilityAdmin.state_label("weird") == "weird")
