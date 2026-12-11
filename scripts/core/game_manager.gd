extends Node
## GameManager —— 全局运行状态、提示消息、全局引用注册

signal toast_requested(text: String)
signal paused_changed(is_paused: bool)
signal ui_blocking_changed(blocking: bool)

var paused: bool = false
var ui_open_count: int = 0        # 打开的界面数量 > 0 时玩家不响应操作
var world: Node2D = null
var player: Node2D = null
var hud: CanvasLayer = null
var touch_mode: bool = false
var pending_load_slot: int = -1   # 主菜单请求读取的存档槽


func notify(text: String) -> void:
	print("[提示] ", text)
	toast_requested.emit(text)


func set_paused(value: bool) -> void:
	paused = value
	paused_changed.emit(paused)


func toggle_pause() -> void:
	set_paused(not paused)


func push_ui() -> void:
	ui_open_count += 1
	ui_blocking_changed.emit(true)


func pop_ui() -> void:
	ui_open_count = maxi(0, ui_open_count - 1)
	ui_blocking_changed.emit(ui_open_count > 0)


func is_ui_blocking() -> bool:
	return ui_open_count > 0


func can_player_act() -> bool:
	return not paused and ui_open_count == 0


func reset_runtime_flags() -> void:
	paused = false
	ui_open_count = 0
	paused_changed.emit(false)
	ui_blocking_changed.emit(false)
