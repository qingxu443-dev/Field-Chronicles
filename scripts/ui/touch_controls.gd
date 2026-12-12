extends Control
## 触屏控件：左侧虚拟摇杆 + 右侧工具/交互/背包/暂停按钮
## 所有按钮最终都调用 InputManager，与键鼠走同一条逻辑链

const JOY_RADIUS := 92.0

var base: Panel
var knob: Panel
var btn_use: Button
var btn_interact: Button
var btn_bag: Button
var btn_pause: Button
var btn_prev: Button
var btn_next: Button
var enabled := false

var _touch_id := -1
var _center := Vector2.ZERO
var _mouse_active := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# CanvasLayer 下没有 Control 父节点，锚点不会自动铺满视口，这里显式对齐一次
	_fit_viewport()
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_fit_viewport):
		vp.size_changed.connect(_fit_viewport)
	_build()
	var auto := DisplayServer.is_touchscreen_available() or GameManager.touch_mode
	set_enabled(auto)


func _fit_viewport() -> void:
	var vp := get_viewport()
	if vp != null:
		size = vp.get_visible_rect().size
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _build() -> void:
	base = Panel.new()
	var circle := StyleBoxFlat.new()
	circle.bg_color = Color(0.08, 0.1, 0.08, 0.35)
	circle.border_color = Color(1, 0.95, 0.8, 0.45)
	circle.set_border_width_all(3)
	circle.set_corner_radius_all(int(JOY_RADIUS))
	base.add_theme_stylebox_override("panel", circle)
	base.custom_minimum_size = Vector2(JOY_RADIUS * 2, JOY_RADIUS * 2)
	base.size = Vector2(JOY_RADIUS * 2, JOY_RADIUS * 2)
	base.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	base.position = Vector2(40, -JOY_RADIUS * 2 - 40)
	base.anchor_top = 1.0
	base.anchor_bottom = 1.0
	base.offset_left = 40
	base.offset_top = -JOY_RADIUS * 2 - 36
	base.offset_right = 40 + JOY_RADIUS * 2
	base.offset_bottom = -36
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(base)

	knob = Panel.new()
	var kc := StyleBoxFlat.new()
	kc.bg_color = Color(1, 0.93, 0.72, 0.72)
	kc.set_corner_radius_all(30)
	knob.add_theme_stylebox_override("panel", kc)
	knob.size = Vector2(60, 60)
	knob.position = Vector2(JOY_RADIUS - 30, JOY_RADIUS - 30)
	knob.mouse_filter = Control.MOUSE_FILTER_IGNORE
	base.add_child(knob)

	btn_use = _round_button("用", 88)
	btn_use.pressed.connect(func(): InputManager.press("use_tool"))
	add_child(btn_use)
	btn_use.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	btn_use.offset_left = -150
	btn_use.offset_top = -190
	btn_use.offset_right = -62
	btn_use.offset_bottom = -102

	btn_interact = _round_button("交互", 76)
	btn_interact.button_down.connect(func(): InputManager.hold("interact"))
	btn_interact.button_up.connect(func(): InputManager.release("interact"))
	add_child(btn_interact)
	btn_interact.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	btn_interact.offset_left = -256
	btn_interact.offset_top = -172
	btn_interact.offset_right = -180
	btn_interact.offset_bottom = -96

	btn_bag = _round_button("背包", 62)
	btn_bag.pressed.connect(func(): InputManager.press("toggle_inventory"))
	add_child(btn_bag)
	btn_bag.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	btn_bag.offset_left = -240
	btn_bag.offset_top = -270
	btn_bag.offset_right = -178
	btn_bag.offset_bottom = -208

	btn_pause = _round_button("暂停", 62)
	btn_pause.pressed.connect(func(): InputManager.press("pause_game"))
	add_child(btn_pause)
	btn_pause.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	btn_pause.offset_left = -88
	btn_pause.offset_top = 74
	btn_pause.offset_right = -26
	btn_pause.offset_bottom = 136

	# 物品栏左右切换：手机没有滚轮，靠这两个按钮走 hotbar_prev/next
	btn_prev = _round_button("◀", 60)
	btn_prev.pressed.connect(func(): InputManager.press("hotbar_prev"))
	add_child(btn_prev)
	btn_prev.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	btn_prev.offset_left = 40
	btn_prev.offset_top = -300
	btn_prev.offset_right = 104
	btn_prev.offset_bottom = -236

	btn_next = _round_button("▶", 60)
	btn_next.pressed.connect(func(): InputManager.press("hotbar_next"))
	add_child(btn_next)
	btn_next.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	btn_next.offset_left = 112
	btn_next.offset_top = -300
	btn_next.offset_right = 176
	btn_next.offset_bottom = -236


func _round_button(text: String, d: float) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(d, d)
	b.size = Vector2(d, d)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 18)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.12, 0.14, 0.11, 0.5)
	sb.border_color = Color(1, 0.95, 0.8, 0.5)
	sb.set_border_width_all(3)
	sb.set_corner_radius_all(int(d * 0.5))
	b.add_theme_stylebox_override("normal", sb)
	var pressed := sb.duplicate() as StyleBoxFlat
	pressed.bg_color = Color(0.3, 0.3, 0.22, 0.7)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_color_override("font_color", Color("#fff3d6"))
	return b


func set_enabled(v: bool) -> void:
	enabled = v
	visible = v
	InputManager.clear()
	if base != null:
		_center = base.get_global_rect().get_center()


func _input(event: InputEvent) -> void:
	if not enabled:
		return
	if base == null:
		return
	_center = base.get_global_rect().get_center()
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed and _touch_id == -1 and t.position.distance_to(_center) < JOY_RADIUS * 1.25:
			_touch_id = t.index
			_update_stick(t.position)
		elif not t.pressed and t.index == _touch_id:
			_touch_id = -1
			_reset_stick()
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if d.index == _touch_id:
			_update_stick(d.position)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_mouse_active = mb.pressed and mb.position.distance_to(_center) < JOY_RADIUS * 1.25
			if _mouse_active:
				_update_stick(mb.position)
			else:
				_reset_stick()
	elif event is InputEventMouseMotion and _mouse_active:
		_update_stick((event as InputEventMouseMotion).position)


func _update_stick(pos: Vector2) -> void:
	var delta := pos - _center
	if delta.length() > JOY_RADIUS:
		delta = delta.normalized() * JOY_RADIUS
	knob.position = delta + Vector2(JOY_RADIUS - 30, JOY_RADIUS - 30)
	InputManager.set_virtual_move(delta / JOY_RADIUS)


func _reset_stick() -> void:
	knob.position = Vector2(JOY_RADIUS - 30, JOY_RADIUS - 30)
	InputManager.set_virtual_move(Vector2.ZERO)
