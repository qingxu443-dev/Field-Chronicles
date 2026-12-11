extends Node
## InputManager —— 统一输入层
## PC 键鼠与 Android 触屏 → 同一套动作信号，游戏逻辑只认这里

signal action_pressed(action: String)
signal slot_selected(index: int)

var _virtual_move := Vector2.ZERO

const ACTION_KEYS := {
	"move_left": [KEY_A, KEY_LEFT],
	"move_right": [KEY_D, KEY_RIGHT],
	"move_up": [KEY_W, KEY_UP],
	"move_down": [KEY_S, KEY_DOWN],
}

const DIRECT_KEYS := {
	KEY_E: "interact",
	KEY_TAB: "toggle_inventory",
	KEY_I: "toggle_inventory",
	KEY_M: "toggle_map",
	KEY_ESCAPE: "pause_game",
	KEY_F: "cycle_speed",
	KEY_F5: "quick_save",
	KEY_F9: "quick_load",
	KEY_SPACE: "use_tool",
}

const SLOT_KEYS := [KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9]


func _ready() -> void:
	_register_actions()


func _register_actions() -> void:
	for action in ACTION_KEYS.keys():
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		for k in ACTION_KEYS[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = k
			InputMap.action_add_event(action, ev)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed:
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			action_pressed.emit("use_tool")
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			action_pressed.emit("cancel")
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			action_pressed.emit("hotbar_prev")
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			action_pressed.emit("hotbar_next")
		return
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return
		var code := key.physical_keycode
		if DIRECT_KEYS.has(code):
			action_pressed.emit(DIRECT_KEYS[code])
			get_viewport().set_input_as_handled()
			return
		var idx := SLOT_KEYS.find(code)
		if idx >= 0:
			slot_selected.emit(idx)
			get_viewport().set_input_as_handled()


## 供触屏控件调用
func press(action: String) -> void:
	action_pressed.emit(action)


func set_virtual_move(v: Vector2) -> void:
	_virtual_move = v


func get_move_vector() -> Vector2:
	if _virtual_move.length() > 0.08:
		return _virtual_move.limit_length(1.0)
	return Input.get_vector("move_left", "move_right", "move_up", "move_down")


func clear() -> void:
	_virtual_move = Vector2.ZERO
