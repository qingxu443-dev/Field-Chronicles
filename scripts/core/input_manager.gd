extends Node
## InputManager —— 统一输入层
## PC 键鼠与 Android 触屏 → 同一套动作信号，游戏逻辑只认这里

signal action_pressed(action: String)
signal action_released(action: String)
signal slot_selected(index: int)

var _virtual_move := Vector2.ZERO
## 当前按住的逻辑动作。键鼠与触屏都走这里，手动水泵等“按住持续”交互
## 只依赖这个状态，不各自猜测输入设备。
var _held_actions: Dictionary = {}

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
	KEY_B: "toggle_facility",
	KEY_L: "toggle_land",
	KEY_P: "toggle_profile",
	KEY_J: "toggle_quests",
	KEY_R: "rotate_facility",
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
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if _touch_blocked(mb.position):
					return
				if (GameManager.touch_mode or DisplayServer.is_touchscreen_available()) \
						and GameManager.player != null:
					# 触屏没有鼠标指针，"面向哪格"没有任何可见反馈。先让玩家瞄准点击的那格，
					# 瞄不到（太远）就直接不动，避免"点这块地、结算那块地"。
					if not bool(GameManager.player.call("aim_at_mouse")):
						return
				hold("use_tool")
			else:
				release("use_tool")
			return
		if not mb.pressed:
			return
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			action_pressed.emit("cancel")
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			action_pressed.emit("hotbar_prev")
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			action_pressed.emit("hotbar_next")
		return
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.echo:
			return
		var code := key.physical_keycode
		if DIRECT_KEYS.has(code):
			if key.pressed:
				hold(DIRECT_KEYS[code])
			else:
				release(DIRECT_KEYS[code])
			get_viewport().set_input_as_handled()
			return
		if not key.pressed:
			return
		var idx := SLOT_KEYS.find(code)
		if idx >= 0:
			slot_selected.emit(idx)
			get_viewport().set_input_as_handled()


## 触屏“点一下”类动作：只发一次 pressed，不制造按住状态。
## 触屏时摇杆区域会模拟出鼠标事件，这里把它挡掉，避免“移动”被当成“使用工具”。
func _touch_blocked(pos: Vector2) -> bool:
	if not (GameManager.touch_mode or DisplayServer.is_touchscreen_available()):
		return false
	var hud: Object = GameManager.hud
	if hud == null or not hud.has_method("touch_blocks_world"):
		return false
	return bool(hud.call("touch_blocks_world", pos))


func press(action: String) -> void:
	action_pressed.emit(action)


## 触屏“按住”类动作：button_down / button_up 必须成对调用。
func hold(action: String) -> void:
	if _held_actions.has(action):
		return
	_held_actions[action] = true
	action_pressed.emit(action)


func release(action: String) -> void:
	if not _held_actions.has(action):
		return
	_held_actions.erase(action)
	action_released.emit(action)


func is_action_held(action: String) -> bool:
	return _held_actions.has(action)


## 窗口失焦时清空按住状态，避免读档/切窗口后水泵一直转。
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		release_all()


func set_virtual_move(v: Vector2) -> void:
	_virtual_move = v


func get_move_vector() -> Vector2:
	if _virtual_move.length() > 0.08:
		return _virtual_move.limit_length(1.0)
	return Input.get_vector("move_left", "move_right", "move_up", "move_down")


func release_all() -> void:
	for action in _held_actions.keys():
		action_released.emit(String(action))
	_held_actions.clear()


func clear() -> void:
	_virtual_move = Vector2.ZERO
	release_all()
