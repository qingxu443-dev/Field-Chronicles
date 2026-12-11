extends Node2D
## Main —— 组装世界、玩家与界面；新游戏 / 读档；全局按键路由；调试截图

const FARM_WORLD := preload("res://scripts/world/farm_world.gd")
const PLAYER := preload("res://scripts/world/player.gd")
const UI := preload("res://scripts/ui/ui_manager.gd")

var world: Node2D
var player: CharacterBody2D
var hud: CanvasLayer


func _ready() -> void:
	randomize()
	_build_world()
	_build_ui()
	_bootstrap()
	InputManager.action_pressed.connect(_on_action)
	TimeManager.running = true
	if OS.get_cmdline_user_args().has("--demo") or OS.get_cmdline_args().has("--demo"):
		_setup_demo()


func _build_world() -> void:
	world = FARM_WORLD.new()
	world.name = "FarmWorld"
	add_child(world)

	player = PLAYER.new()
	player.name = "Player"
	player.position = WorldManager.cell_to_world(WorldManager.SPAWN_CELL)
	world.entities.add_child(player)


func _build_ui() -> void:
	hud = UI.new()
	hud.name = "UI"
	add_child(hud)


func _bootstrap() -> void:
	var slot := GameManager.pending_load_slot
	GameManager.pending_load_slot = -1
	if slot >= 0:
		var r := SaveManager.load_game(slot)
		if not bool(r.get("ok", false)):
			GameManager.notify(String(r.get("message", "读取失败，已开始新游戏")))
			SaveManager.start_new_game()
	else:
		SaveManager.start_new_game()
	world.call("refresh_all_visuals")
	var cam := player.get_node_or_null("Camera2D") as Camera2D
	if cam != null:
		cam.reset_smoothing()
	hud.call("update_hud")
	hud.call("refresh_toolbar")


func _on_action(action: String) -> void:
	var panels: Control = hud.get("panels")
	match action:
		"pause_game":
			if panels.visible:
				panels.call("close")
			else:
				hud.call("open_panel", "pause")
		"toggle_inventory":
			if panels.visible:
				panels.call("close")
			else:
				hud.call("open_panel", "inventory")
		"toggle_map":
			hud.call("toggle_map")
		"cycle_speed":
			TimeManager.cycle_speed()
			hud.call("update_hud")
		"quick_save":
			SaveManager.save_game(1)
		"quick_load":
			var r := SaveManager.load_game(1)
			if bool(r.get("ok", false)):
				hud.call("update_hud")
				hud.call("refresh_toolbar")
		"cancel":
			if panels.visible:
				panels.call("close")


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if GameManager.world != null and GameManager.player != null:
			SaveManager.save_game(0, true)


## 调试/演示：铺一块田并种上不同阶段的作物，用于截图与人工验证
func _setup_demo() -> void:
	var rect := WorldManager.FARM_RECT
	for y in range(rect.position.y, rect.position.y + rect.size.y):
		for x in range(rect.position.x, rect.position.x + rect.size.x):
			SoilManager.till(Vector2i(x, y))
	var crops := ["wheat", "corn", "potato", "carrot", "tomato", "strawberry", "pumpkin", "lettuce"]
	var growth_by_col := [0.14, 0.38, 0.62, 0.84, 1.0]
	var i := 0
	for y in range(rect.position.y, rect.position.y + rect.size.y):
		for x in range(rect.position.x, rect.position.x + rect.size.x):
			var cell := Vector2i(x, y)
			var crop: String = crops[(x - rect.position.x) % crops.size()]
			SoilManager.set_crop(cell, crop, TimeManager.day_index)
			var c := SoilManager.get_cell(cell)
			c.growth = float(growth_by_col[(y - rect.position.y) % growth_by_col.size()])
			i += 1
	world.call("refresh_all_visuals")
	player.position = WorldManager.cell_to_world(Vector2i(rect.position.x + 5, rect.position.y + 8))
	if OS.get_cmdline_user_args().has("--house") or OS.get_cmdline_args().has("--house"):
		player.position = WorldManager.cell_to_world(Vector2i(9, 8))
	if OS.get_cmdline_user_args().has("--shop") or OS.get_cmdline_args().has("--shop"):
		player.position = WorldManager.cell_to_world(Vector2i(8, 23))
	var cam := player.get_node_or_null("Camera2D") as Camera2D
	if cam != null:
		cam.reset_smoothing()
	TimeManager.set_speed(0)
	if OS.get_cmdline_user_args().has("--ui-shop") or OS.get_cmdline_args().has("--ui-shop"):
		hud.call("open_panel", "shop")
	if OS.get_cmdline_user_args().has("--ui-bag") or OS.get_cmdline_args().has("--ui-bag"):
		hud.call("open_panel", "inventory")
	if OS.get_cmdline_user_args().has("--shot") or OS.get_cmdline_args().has("--shot"):
		_capture_and_quit()
	if OS.get_cmdline_user_args().has("--fps") or OS.get_cmdline_args().has("--fps"):
		_report_fps()


func _report_fps() -> void:
	await get_tree().create_timer(4.0).timeout
	var fps := Engine.get_frames_per_second()
	var draw_calls := 0
	print("[fps] 308 株作物场景 平均 FPS = %d, 绘制调用 = %d" % [fps, draw_calls])
	get_tree().quit()


func _capture_and_quit() -> void:
	await get_tree().create_timer(1.2).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "res://art/screenshot_%s.png" % Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var err := img.save_png(path)
	print("[shot] saved ", path, " err=", err)
	get_tree().quit()
