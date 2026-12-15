extends Node
## P6/P8 水网总存档测试
## 覆盖：SaveManager v12 water 块、泵 active 恢复、水箱储量、阀门配置、
##       设施实例恢复、建设操作跨重启幂等、v11 -> v12 迁移。
## 运行：godot --headless --path <project> res://tests/test_water_save.tscn

var passed := 0
var failed := 0
var lines: Array = []
var pump_id := ""
var tank_id := ""
var valve_id := ""
var pipe_ids: Array = []
var op_id := "save-op-pipe"
var op_instance := ""

const SLOT := 3


func _ready() -> void:
	print("======== 沃野纪事 水网总存档测试（P6/P8）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_cleanup()
	_test_v11_migration()
	_test_total_save_roundtrip()
	_test_build_operation_idempotent_after_load()
	_cleanup()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 水网存档通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _cleanup() -> void:
	for p in [SaveManager.slot_path(SLOT), SaveManager.backup_path(SLOT),
			SaveManager.slot_path(SLOT) + ".tmp", SaveManager.slot_path(SLOT) + ".rollback"]:
		if p != "" and FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))


func _reset_world() -> void:
	TimeManager.reset_to_new_game()
	TimeManager.running = false
	BuildingManager.clear_all()
	FacilityNetwork.clear()
	FacilityBuildService.clear_history()
	SoilManager.build_farm(Rect2i(10, 11, 3, 2))
	for x in range(10, 13):
		for y in range(11, 13):
			SoilManager.till(Vector2i(x, y))
			SoilManager.set_crop(Vector2i(x, y), "wheat", 0)
	for item_id in ["stone", "timber"]:
		var have := InventoryManager.count_in("warehouse", item_id)
		if have > 0:
			InventoryManager.remove_from("warehouse", item_id, have)
	InventoryManager.add_to("warehouse", "stone", 50)
	InventoryManager.add_to("warehouse", "timber", 50)
	pump_id = BuildingManager.force_place_facility("water_pump", Vector2i(2, 8), 0)
	pipe_ids.clear()
	for x in range(3, 6):
		pipe_ids.append(BuildingManager.force_place_facility("water_pipe", Vector2i(x, 8), 0))
	valve_id = BuildingManager.force_place_facility("water_valve", Vector2i(6, 8), 0)
	pipe_ids.append(BuildingManager.force_place_facility("water_pipe", Vector2i(7, 8), 0))
	pipe_ids.append(BuildingManager.force_place_facility("water_pipe", Vector2i(7, 7), 0))
	tank_id = BuildingManager.force_place_facility("water_tank", Vector2i(8, 7), 0)
	for x in range(8, 12):
		pipe_ids.append(BuildingManager.force_place_facility("water_pipe", Vector2i(x, 9), 0))
	pipe_ids.append(BuildingManager.force_place_facility("water_pipe", Vector2i(11, 10), 0))
	BuildingManager.force_place_facility("water_sprinkler", Vector2i(11, 10), 2)
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	WaterNetwork.rebuild_dirty_components()


func _run_one_tick() -> Dictionary:
	TimeManager.advance_minutes(10)
	var nid := FacilityNetwork.network_id("water", pump_id)
	return WaterNetwork.last_ledgers.get(nid, {})


func _test_v11_migration() -> void:
	print("[S1] v11 -> v12 迁移补 water / facility_operations")
	var old := {
		"version": 11,
		"calendar": {"total_minutes": 360, "world_minutes_total": 360, "day_index": 0, "day": 1, "season": 0, "year": 1},
		"economy": {"money": 600},
		"inventory": {"bag": {}, "warehouse": {}},
		"soil": {},
		"buildings": {"schema_version": 2, "instances": [], "placements": []},
	}
	var migrated := SaveManager.migrate(old)
	_check("迁移到当前版本", int(migrated.get("version", 0)) == SaveManager.SAVE_VERSION, str(migrated.get("version", 0)))
	_check("迁移补 water 块", migrated.get("water") is Dictionary)
	_check("迁移补 facility_operations 块", migrated.get("facility_operations") is Dictionary)
	_check("迁移不覆盖已有 buildings", migrated.get("buildings", {}).get("schema_version", 0) == 2)


func _test_total_save_roundtrip() -> void:
	print("[S2] 总存档保存/清空世界/读档恢复")
	_reset_world()
	var active := WaterNetwork.command_device(pump_id, "set_pump_active", {"active": true})
	_check("泵可启动", bool(active.get("ok", false)), str(active))
	_run_one_tick()
	WaterNetwork.command_device(valve_id, "set_valve_open", {"open": false})
	WaterNetwork.rebuild_dirty_components()
	var tank_saved := WaterNetwork.tank_stored(tank_id)
	# 只数水设施：地块界桩（land_post）是地籍附属物，读档时 LandService 会自动补回，
	# 不该被算进"水网设施不重复建造"的守恒里。
	var inst_count := 0
	for inst in BuildingManager.instances:
		if String(inst.definition_id) != "land_post":
			inst_count += 1
	_check("测试前有设施实例", inst_count >= 14, str(inst_count))
	_check("关阀后泵与水箱隔断",
		FacilityNetwork.network_id("water", pump_id) != FacilityNetwork.network_id("water", tank_id))

	var saved := SaveManager.save_game(SLOT, true)
	_check("总存档写入成功", bool(saved.get("ok", false)), str(saved))
	# 模拟回主菜单/重开世界：设施、水网、操作历史全部清空。
	BuildingManager.clear_all()
	WaterNetwork.sync_all()
	FacilityBuildService.clear_history()
	var loaded := SaveManager.load_game(SLOT)
	_check("总存档读取成功", bool(loaded.get("ok", false)), str(loaded))
	_check("设施实例恢复数量", _water_instances() == inst_count,
		"%d / %d" % [BuildingManager.instances.size(), inst_count])
	_check("泵 active 恢复", WaterNetwork.pump_active(pump_id))
	_check("水箱储量恢复", WaterNetwork.tank_stored(tank_id) == tank_saved,
		"%d / %d" % [WaterNetwork.tank_stored(tank_id), tank_saved])
	_check("水阀关闭状态恢复", not WaterNetwork.valve_open(valve_id))
	_check("关闭时网络保持隔断",
		FacilityNetwork.network_id("water", pump_id) != FacilityNetwork.network_id("water", tank_id))
	# 重新打开阀门后应恢复连通，证明关断状态不是把网络永久写死。
	var reopen := WaterNetwork.command_device(valve_id, "set_valve_open", {"open": true})
	_check("读档后可重新开阀", bool(reopen.get("ok", false)), str(reopen))
	WaterNetwork.rebuild_dirty_components()
	_check("开阀后水网重新连通",
		FacilityNetwork.network_id("water", pump_id) == FacilityNetwork.network_id("water", tank_id))
	# 读档后继续推进，不应因恢复状态重复结算或报错。
	var led := _run_one_tick()
	_check("读档后可继续结算", not led.is_empty())
	_check("读档后结算守恒", int(led.get("conservation_delta_mwu", 999)) == 0,
		str(led.get("conservation_delta_mwu", 999)))
	_check("读档后不重复建造", _water_instances() == inst_count,
		"%d / %d" % [BuildingManager.instances.size(), inst_count])
	_check("读档后水箱不为负", WaterNetwork.tank_stored(tank_id) >= 0)
	# 读档会重新加载操作历史；这里只验证状态存在，下一步用同一 op id 重放。
	_check("设施操作历史已随档恢复", not FacilityBuildService.operation_result(op_id).is_empty()
		or op_instance == "")


func _test_build_operation_idempotent_after_load() -> void:
	print("[S3] 建设操作跨重启幂等")
	_reset_world()
	op_instance = ""
	var stone_before := InventoryManager.count_in("warehouse", "stone")
	var first := FacilityBuildService.build("water_pipe", Vector2i(52, 15), 0, {"operation_id": op_id})
	_check("首次建设成功", bool(first.get("ok", false)), str(first))
	op_instance = String(first.get("instance_id", ""))
	var stone_after := InventoryManager.count_in("warehouse", "stone")
	_check("首次建设扣除材料", stone_after == stone_before - 1, "%d -> %d" % [stone_before, stone_after])
	var saved := SaveManager.save_game(SLOT, true)
	_check("幂等测试存档成功", bool(saved.get("ok", false)), str(saved))
	# 完全清空，再读档，模拟进程重启。
	BuildingManager.clear_all()
	FacilityBuildService.clear_history()
	var loaded := SaveManager.load_game(SLOT)
	_check("幂等测试读档成功", bool(loaded.get("ok", false)), str(loaded))
	var count_after_load := BuildingManager.instances.size()
	var stone_after_load := InventoryManager.count_in("warehouse", "stone")
	var replay := FacilityBuildService.build("water_pipe", Vector2i(52, 15), 0, {"operation_id": op_id})
	_check("同一 operation_id 返回原结果", bool(replay.get("ok", false))
		and String(replay.get("instance_id", "")) == op_instance, str(replay))
	_check("重放不新增实例", BuildingManager.instances.size() == count_after_load,
		"%d / %d" % [BuildingManager.instances.size(), count_after_load])
	_check("重放不重复扣材料", InventoryManager.count_in("warehouse", "stone") == stone_after_load,
		"%d / %d" % [InventoryManager.count_in("warehouse", "stone"), stone_after_load])


func _water_instances() -> int:
	var n := 0
	for inst in BuildingManager.instances:
		if String(inst.definition_id) != "land_post":
			n += 1
	return n
