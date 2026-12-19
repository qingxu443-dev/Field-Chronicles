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
## v1.33.0 Android 触屏收尾：世界点按改为"松手且没滑动才用工具"。
## 滑动阈值 16px / 最长 450ms，超过任一条件视为拖动或长按，不触发工具。
const TAP_MAX_DIST := 16.0
const TAP_MAX_MS := 450
var test_force_touch := false
var _tap_index: int = -1
var _tap_start := Vector2.ZERO
var _tap_dragging := false
var _tap_started_ms: int = 0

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

const SLOT_KEYS := [KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9, KEY_0]


func _ready() -> void:
	_register_actions()


## 数字键 1–0 同时被别的动作占用时给出提示（启动时调用一次）
func slot_key_conflicts() -> Array:
	var out: Array = []
	for i in SLOT_KEYS.size():
		var key: int = SLOT_KEYS[i]
		for action in InputMap.get_actions():
			if String(action) == "hotbar_slot_%d" % (i + 1):
				continue
			if action.begins_with("ui_"):
				continue
			for ev in InputMap.action_get_events(action):
				if ev is InputEventKey and (ev as InputEventKey).physical_keycode == key:
					out.append("数字键 %s 同时绑给了 %s" % ["0" if key == KEY_0 else str(i + 1), action])
					break
	return out


func _register_actions() -> void:
	for action in ACTION_KEYS.keys():
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		for k in ACTION_KEYS[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = k
			InputMap.action_add_event(action, ev)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		_handle_screen_touch(event as InputEventScreenTouch)
		return
	if event is InputEventScreenDrag:
		_handle_screen_drag(event as InputEventScreenDrag)
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		# 原生触屏设备上，触摸会再模拟一份鼠标左键事件：正常世界操作统一由
		# ScreenTouch 在"松手且没滑动"时触发，避免按下瞬间就误用工具。
		# 设施放置/室内装修仍只监听鼠标左键，保留模拟事件让它们照常落位。
		if _native_touch_mode() and not _placement_active() and not _decorate_active():
			return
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


func _native_touch_mode() -> bool:
	return test_force_touch or OS.has_feature("android") or DisplayServer.is_touchscreen_available()


func _placement_active() -> bool:
	var node := get_tree().get_first_node_in_group("facility_placement")
	return node != null and bool(node.get("active"))


func _decorate_active() -> bool:
	if GameManager.is_inside() and GameManager.interior != null:
		return bool(GameManager.interior.get("decorate_mode"))
	if GameManager.player != null and GameManager.player.has_method("_decorate_active"):
		return bool(GameManager.player.call("_decorate_active"))
	return false


func _world_tap_allowed(pos: Vector2) -> bool:
	if _placement_active() or _decorate_active():
		return false
	var hud: Object = GameManager.hud
	if hud == null:
		return true
	var panels: Variant = hud.get("panels")
	if panels != null and panels is CanvasItem and (panels as CanvasItem).visible:
		return false
	if hud.has_method("touch_blocks_world") and bool(hud.call("touch_blocks_world", pos)):
		return false
	return true


func _handle_screen_touch(ev: InputEventScreenTouch) -> void:
	if ev.pressed:
		if _tap_index != -1 or not _world_tap_allowed(ev.position):
			return
		_tap_index = ev.index
		_tap_start = ev.position
		_tap_dragging = false
		_tap_started_ms = Time.get_ticks_msec()
		get_viewport().set_input_as_handled()
		return
	if ev.index != _tap_index:
		return
	var was_drag := _tap_dragging
	var elapsed := Time.get_ticks_msec() - _tap_started_ms
	var start := _tap_start
	_reset_touch_tap()
	get_viewport().set_input_as_handled()
	if was_drag or elapsed > TAP_MAX_MS:
		return
	if ev.position.distance_to(start) > TAP_MAX_DIST:
		return
	if not _world_tap_allowed(ev.position):
		return
	_fire_touch_tap(ev.position)


func _handle_screen_drag(ev: InputEventScreenDrag) -> void:
	if ev.index != _tap_index:
		return
	if ev.position.distance_to(_tap_start) > TAP_MAX_DIST:
		_tap_dragging = true
	get_viewport().set_input_as_handled()


func _reset_touch_tap() -> void:
	_tap_index = -1
	_tap_dragging = false


func _fire_touch_tap(pos: Vector2) -> void:
	if GameManager.player != null and GameManager.player.has_method("aim_at_screen_pos"):
		if not bool(GameManager.player.call("aim_at_screen_pos", pos)):
			return
	press("use_tool")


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
	_reset_touch_tap()
	release_all()
