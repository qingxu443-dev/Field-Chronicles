extends Node
## P6 水利交互测试
## 覆盖：输入按住/松开生命周期、手动泵按住才运行、离开范围停止、
##       UI 打开停止、设施放置预览、设施面板可构建、原子建造/拆除。
## 运行：godot --headless --path <project> res://tests/test_facility_interaction.tscn

const PLAYER_SCRIPT := preload("res://scripts/world/player.gd")
const PLACEMENT_SCRIPT := preload("res://scripts/world/facility_placement.gd")
const PANEL_SCRIPT := preload("res://scripts/ui/ui_panels.gd")

var passed := 0
var failed := 0
var lines: Array = []
var stage: Node2D
var pressed_actions: Array = []
var released_actions: Array = []


func _ready() -> void:
	print("======== 沃野纪事 水利交互测试（P6）========")
	TimeManager.running = false
	stage = Node2D.new()
	stage.name = "InteractionStage"
	add_child(stage)
	BuildingManager.container = stage
	_test_input_lifecycle()
	_test_pump_hold_and_release()
	_test_hold_before_range()
	_test_pump_stops_out_of_range()
	_test_pump_stops_when_ui_open()
	_test_placement_preview()
	_test_build_demolish_transaction()
	_test_facility_panel_builds()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 水利交互通过 %d / 失败 %d ========" % [passed, failed])
	_cleanup()
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _reset_world(farm_rect: Rect2i = Rect2i()) -> void:
	if BuildingManager.container == null:
		BuildingManager.container = stage
	TimeManager.reset_to_new_game()
	TimeManager.running = false
	BuildingManager.clear_all()
	FacilityBuildService.clear_history()
	SoilManager.build_farm(farm_rect if farm_rect != Rect2i() else Rect2i(10, 11, 4, 2))
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	WaterNetwork.rebuild_dirty_components()
	GameManager.reset_runtime_flags()


func _test_input_lifecycle() -> void:
	print("[P6-1] 输入按住/松开生命周期")
	pressed_actions.clear()
	released_actions.clear()
	if not InputManager.action_pressed.is_connected(_on_pressed):
		InputManager.action_pressed.connect(_on_pressed)
	if not InputManager.action_released.is_connected(_on_released):
		InputManager.action_released.connect(_on_released)
	InputManager.release_all()
	InputManager.hold("interact")
	InputManager.hold("interact")
	_check("按住只发一次 pressed", pressed_actions.count("interact") == 1, str(pressed_actions))
	_check("按住状态可查询", InputManager.is_action_held("interact"))
	InputManager.release("interact")
	InputManager.release("interact")
	_check("松开只发一次 released", released_actions.count("interact") == 1, str(released_actions))
	_check("松开后状态清空", not InputManager.is_action_held("interact"))


func _on_pressed(action: String) -> void:
	pressed_actions.append(action)


func _on_released(action: String) -> void:
	released_actions.append(action)


func _test_pump_hold_and_release() -> void:
	print("[P6-2] 手动泵按住运行、松开停止")
	_reset_world()
	var pump_id := BuildingManager.force_place_facility("water_pump", Vector2i(2, 8), 0)
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	WaterNetwork.rebuild_dirty_components()
	var player = PLAYER_SCRIPT.new()
	add_child(player)
	player.global_position = WorldManager.cell_to_world(Vector2i(2, 9))
	InputManager.hold("interact")
	_check("按住 E 启动泵", WaterNetwork.pump_active(pump_id))
	InputManager.release("interact")
	_check("松开 E 停止泵", not WaterNetwork.pump_active(pump_id))
	InputManager.release_all()
	player.free()



func _test_hold_before_range() -> void:
	print("[P6-2b] 先按住 E 再走进水泵范围")
	_reset_world()
	var pump_id := BuildingManager.force_place_facility("water_pump", Vector2i(2, 8), 0)
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	WaterNetwork.rebuild_dirty_components()
	var player = PLAYER_SCRIPT.new()
	add_child(player)
	player.global_position = WorldManager.cell_to_world(Vector2i(20, 20))
	InputManager.hold("interact")
	_check("范围外按住不启动", not WaterNetwork.pump_active(pump_id))
	player.global_position = WorldManager.cell_to_world(Vector2i(2, 9))
	player.call("_tick_pump_hold")
	_check("跨格进入范围后自动启动", WaterNetwork.pump_active(pump_id))
	InputManager.release("interact")
	player.free()


func _test_pump_stops_out_of_range() -> void:
	print("[P6-3] 离开水泵交互范围停止")
	_reset_world()
	var pump_id := BuildingManager.force_place_facility("water_pump", Vector2i(2, 8), 0)
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	WaterNetwork.rebuild_dirty_components()
	var player = PLAYER_SCRIPT.new()
	add_child(player)
	player.global_position = WorldManager.cell_to_world(Vector2i(2, 9))
	InputManager.hold("interact")
	_check("范围内泵已启动", WaterNetwork.pump_active(pump_id))
	player.global_position = WorldManager.cell_to_world(Vector2i(20, 20))
	player.call("_tick_pump_hold")
	_check("离开范围后停止", not WaterNetwork.pump_active(pump_id))
	InputManager.release("interact")
	player.free()


func _test_pump_stops_when_ui_open() -> void:
	print("[P6-4] UI 打开时停止手动泵")
	_reset_world()
	var pump_id := BuildingManager.force_place_facility("water_pump", Vector2i(2, 8), 0)
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	WaterNetwork.rebuild_dirty_components()
	var player = PLAYER_SCRIPT.new()
	add_child(player)
	player.global_position = WorldManager.cell_to_world(Vector2i(2, 9))
	InputManager.hold("interact")
	_check("UI 打开前泵运行", WaterNetwork.pump_active(pump_id))
	GameManager.push_ui()
	player.call("_tick_pump_hold")
	_check("UI 打开后泵停止", not WaterNetwork.pump_active(pump_id))
	GameManager.pop_ui()
	InputManager.release("interact")
	player.free()


func _test_placement_preview() -> void:
	print("[P6-5] 放置预览与旋转")
	_reset_world()
	var c = PLACEMENT_SCRIPT.new()
	add_child(c)
	var res: Dictionary = c.call("begin", "water_pump")
	_check("预览可启动", bool(res.get("ok", false)))
	_check("预览处于激活", bool(c.call("is_active")))
	c.call("rotate_preview", 1)
	_check("预览可旋转", int(c.call("current_orientation")) == 1)
	InventoryManager.add_to_warehouse("timber", 10)
	InventoryManager.add_to_warehouse("stone", 10)
	var built: Dictionary = c.call("build_here", Vector2i(2, 8), 0)
	_check("预览路径可实际建造", bool(built.get("ok", false)), str(built))
	_check("建造后实例存在", BuildingManager.get_instance(String(built.get("instance_id", ""))) != null)
	c.call("cancel", false)
	_check("预览可取消", not bool(c.call("is_active")))
	c.free()


func _test_build_demolish_transaction() -> void:
	print("[P6-6] 建造与拆除事务")
	_reset_world()
	InventoryManager.add_to_warehouse("timber", 10)
	InventoryManager.add_to_warehouse("stone", 10)
	var before_timber := InventoryManager.available_in("warehouse", "timber")
	var res := FacilityBuildService.build("water_pump", Vector2i(2, 8), 0)
	_check("水泵原子建造成功", bool(res.get("ok", false)), str(res))
	var iid := String(res.get("instance_id", ""))
	_check("建造返回实例 ID", iid != "")
	_check("扣除了木材", InventoryManager.available_in("warehouse", "timber") < before_timber)
	var dem := FacilityBuildService.demolish(iid)
	_check("拆除成功并退款", bool(dem.get("ok", false)), str(dem))
	_check("实例已移除", BuildingManager.get_instance(iid) == null)


func _test_facility_panel_builds() -> void:
	print("[P6-7] 设施面板可构建")
	_reset_world()
	var host := CanvasLayer.new()
	add_child(host)
	var panel = PANEL_SCRIPT.new()
	host.add_child(panel)
	panel.call("setup", host)
	panel.call("open", "facility")
	_check("设施面板打开", bool(panel.get("visible")))
	_check("设施面板有内容", panel.get("body") != null and panel.get("body").get_child_count() > 0)
	panel.call("close")
	host.free()


func _cleanup() -> void:
	InputManager.release_all()
	GameManager.reset_runtime_flags()
	BuildingManager.clear_all()
	FacilityBuildService.clear_history()
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
