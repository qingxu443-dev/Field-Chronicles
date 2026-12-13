extends Node
## 设施耐久、日磨损、故障停机、检修材料与工坊生产联动测试。
## 运行：godot --headless --path <project> res://tests/test_facility_durability.tscn

var passed := 0
var failed := 0
var lines: Array = []
var stage: Node2D


func _ready() -> void:
	print("======== 沃野纪事 设施耐久与维护测试 ========")
	TimeManager.running = false
	stage = Node2D.new()
	stage.name = "DurabilityStage"
	add_child(stage)
	BuildingManager.container = stage
	_test_initial_durability()
	_test_wear_to_fault_and_pump_stop()
	_test_daily_wear_scope()
	_test_repair_materials()
	_test_crafting_blocked_when_faulted()
	_test_crafting_wears_workshop()
	_test_durability_survives_save()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 耐久维护通过 %d / 失败 %d ========" % [passed, failed])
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


func _reset(day: int = 3) -> void:
	TimeManager.reset_to_new_game()
	TimeManager.running = false
	TimeManager.day_index = day
	TimeManager.total_minutes = 6 * 60
	TimeManager.world_minutes_total = day * 1440 + 6 * 60
	BuildingManager.container = stage
	BuildingManager.clear_all()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	CraftingManager.reset()
	FacilityDurability.ensure_loaded()


func _test_initial_durability() -> void:
	print("[FD1] 初始耐久")
	_reset()
	var pump := BuildingManager.force_place_facility("water_pump", Vector2i(2, 2))
	var st := FacilityDurability.report(pump)
	_check("耐久上限来自配置", int(st.get("durability_max", 0)) == 90, str(st))
	_check("初始耐久满值", int(st.get("durability", 0)) == 90, str(st))
	_check("设施可运行", FacilityDurability.is_operational(pump))


func _test_wear_to_fault_and_pump_stop() -> void:
	print("[FD2] 磨损到故障并停泵")
	_reset()
	var pump := BuildingManager.force_place_facility("water_pump", Vector2i(3, 9))
	WaterNetwork.sync_all()
	var act := WaterNetwork.command_device(pump, "set_pump_active", {"active": true})
	_check("水泵可启动", bool(act.get("ok", true)), str(act))
	var r := FacilityDurability.apply_wear(pump, 90, "test")
	_check("耐久归零", int(r.get("current", -1)) == 0, str(r))
	_check("触发故障标记", bool(r.get("faulted", false)), str(r))
	_check("实例状态故障", String(BuildingManager.get_instance(pump).state) == "faulted")
	_check("故障水泵自动停机", not WaterNetwork.pump_active(pump))
	var again := WaterNetwork.command_device(pump, "set_pump_active", {"active": true})
	_check("故障后不能启动", not bool(again.get("ok", true)), str(again))


func _test_daily_wear_scope() -> void:
	print("[FD3] 日磨损范围")
	_reset()
	var pump := BuildingManager.force_place_facility("water_pump", Vector2i(2, 2))
	var house := BuildingManager.force_place_facility("house", Vector2i(8, 8))
	var pump_before := FacilityDurability.current(pump)
	var house_before := FacilityDurability.current(house)
	FacilityDurability.apply_daily_wear()
	_check("水泵按日磨损", FacilityDurability.current(pump) == pump_before - 4,
		"%d / %d" % [FacilityDurability.current(pump), pump_before])
	_check("普通住宅不按日磨损", FacilityDurability.current(house) == house_before,
		"%d / %d" % [FacilityDurability.current(house), house_before])


func _test_repair_materials() -> void:
	print("[FD4] 检修材料")
	_reset()
	var pump := BuildingManager.force_place_facility("water_pump", Vector2i(2, 2))
	FacilityDurability.apply_wear(pump, 20, "test")
	var no_mat := FacilityDurability.repair(pump)
	_check("材料不足拒绝检修", not bool(no_mat.get("ok", true)), str(no_mat))
	_check("拒绝后耐久不变", FacilityDurability.current(pump) == 70)
	InventoryManager.add_item("timber", 1)
	InventoryManager.add_item("stone", 1)
	var ok := FacilityDurability.repair(pump)
	_check("材料够可检修", bool(ok.get("ok", false)), str(ok))
	_check("耐久恢复 60", FacilityDurability.current(pump) == min(90, 70 + 60), str(FacilityDurability.current(pump)))
	_check("扣除木材", InventoryManager.count_in("bag", "timber") == 0)
	_check("扣除石料", InventoryManager.count_in("bag", "stone") == 0)
	_check("记录检修次数", int(BuildingManager.get_instance(pump).configuration.get("maintenance_count", 0)) == 1)


func _test_crafting_blocked_when_faulted() -> void:
	print("[FD5] 工坊故障阻断生产")
	_reset()
	var ws := BuildingManager.force_place_facility("workshop", Vector2i(4, 4))
	InventoryManager.add_item("timber", 2)
	var ok := CraftingManager.can_start("workshop_make_plank")
	_check("工坊正常可开工", bool(ok.get("ok", false)), str(ok))
	BuildingManager.set_instance_state(ws, "faulted")
	var blocked := CraftingManager.can_start("workshop_make_plank")
	_check("工坊故障拒绝开工", not bool(blocked.get("ok", true)), str(blocked))
	InventoryManager.add_item("timber", 1)
	InventoryManager.add_item("plank", 1)
	var fixed := FacilityDurability.repair(ws)
	_check("工坊可检修", bool(fixed.get("ok", false)), str(fixed))
	var after := CraftingManager.can_start("workshop_make_plank")
	_check("检修后恢复开工", bool(after.get("ok", false)), str(after))


func _test_crafting_wears_workshop() -> void:
	print("[FD6] 生产消耗工坊耐久")
	_reset()
	var ws := BuildingManager.force_place_facility("workshop", Vector2i(4, 4))
	InventoryManager.add_item("timber", 4)
	var before := FacilityDurability.current(ws)
	CraftingManager.start("workshop_make_plank")
	CraftingManager._finish_first()
	_check("完成加工扣耐久", FacilityDurability.current(ws) == before - 2,
		"%d / %d" % [FacilityDurability.current(ws), before])
	BuildingManager.set_instance_state(ws, "active")
	var st := FacilityDurability.ensure(ws)
	BuildingManager.get_instance(ws).configuration["durability"] = 2
	CraftingManager.start("workshop_make_plank")
	CraftingManager._finish_first()
	_check("耐久耗尽后故障", String(BuildingManager.get_instance(ws).state) == "faulted")
	var blocked := CraftingManager.can_start("workshop_make_plank")
	_check("故障后生产被阻断", not bool(blocked.get("ok", true)), str(blocked))


func _test_durability_survives_save() -> void:
	print("[FD7] 耐久随设施存档恢复")
	_reset()
	var pump := BuildingManager.force_place_facility("water_pump", Vector2i(2, 2))
	FacilityDurability.apply_wear(pump, 30, "test")
	var saved := BuildingManager.serialize()
	BuildingManager.deserialize({})
	BuildingManager.deserialize(saved)
	var restored := BuildingManager.get_instance(pump)
	_check("读档恢复设施", restored != null)
	if restored != null:
		_check("读档恢复耐久", FacilityDurability.current(pump) == 60,
			str(FacilityDurability.current(pump)))
		_check("读档恢复耐久上限", FacilityDurability.maximum(pump) == 90)
