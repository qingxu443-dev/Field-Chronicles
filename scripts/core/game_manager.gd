extends Node
## GameManager —— 全局运行状态、提示消息、全局引用注册

signal toast_requested(text: String)
signal paused_changed(is_paused: bool)
signal ui_blocking_changed(blocking: bool)
signal enter_building_requested(building_id: String)
## D11：室内布局原地重建（扩建）后让 Main 重新设相机边界
signal camera_refresh_requested

var paused: bool = false
var ui_open_count: int = 0        # 打开的界面数量 > 0 时玩家不响应操作
var world: Node2D = null
var player: Node2D = null
var hud: CanvasLayer = null
var touch_mode: bool = false
var pending_load_slot: int = -1   # 主菜单请求读取的存档槽
var inside_building: String = ""  # 当前所在的室内房间 id，空串表示在室外
var interior: Node2D = null       # 当前室内场景节点
var exterior_pos: Vector2 = Vector2.ZERO  # 进屋前的位置，出屋时回到这里
## 读档时由 SaveManager 写入：{map_id, x, y, entry_id}，Main 在 bootstrap 里按它重建场景
var pending_world_location: Dictionary = {}


func request_enter(building_id: String) -> void:
	enter_building_requested.emit(building_id)


func is_inside() -> bool:
	return inside_building != ""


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
