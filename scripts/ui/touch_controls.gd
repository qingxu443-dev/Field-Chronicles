extends Control
## 触屏控件：左侧虚拟摇杆 + 右侧动作按钮组
##
## 约定：
## - 全部按钮最终都调 InputManager，和键鼠走同一条逻辑链，不另开一套玩法分支；
## - 摇杆吃掉自己的触摸事件（set_input_as_handled），否则手指滑动会被判成"在世界里点了一下"，
##   变成拿浇水壶浇空地这类误操作；
## - 按钮样式不自己画，直接吃 HUD 主题（ui_button / ui_panel 九宫格），和背包、商店保持同一套美术；
## - 坐标全部落在 UIRoot 里，UIRoot 已按安全区缩进，所以刘海/挖孔不会压住按钮。

const JOY_RADIUS := 92.0
const BTN_USE := 92.0
const BTN_INTERACT := 78.0
const BTN_SMALL := 62.0
const BTN_TINY := 54.0
const USE_REPEAT_SEC := 0.24

var base: Panel
var knob: Panel
var btn_use: Button
var btn_interact: Button
var btn_bag: Button
var btn_facility: Button
var btn_pause: Button
var btn_rotate: Button
var btn_cancel: Button
var btn_prev: Button
var btn_next: Button
var btn_menu: Button
var btn_map: Button
var enabled := false

var _touch_id := -1
var _mouse_active := false
var _use_held := false
var _use_timer := 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	var auto := DisplayServer.is_touchscreen_available() or GameManager.touch_mode
	set_enabled(auto)


func _build() -> void:
	# 摇杆底盘：半透明深底 + 米黄描边，和 HUD 的羊皮纸边框同一色系
	base = Panel.new()
	base.add_theme_stylebox_override("panel", _circle_style(
		Color(0.09, 0.08, 0.06, 0.38), Color(0.96, 0.88, 0.70, 0.55), 3, JOY_RADIUS))
	base.size = Vector2(JOY_RADIUS * 2, JOY_RADIUS * 2)
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	base.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	base.offset_left = 36
	base.offset_top = -JOY_RADIUS * 2 - 36
	base.offset_right = 36 + JOY_RADIUS * 2
	base.offset_bottom = -36
	add_child(base)

	knob = Panel.new()
	knob.add_theme_stylebox_override("panel", _circle_style(
		Color(0.99, 0.92, 0.74, 0.78), Color(0.72, 0.56, 0.30, 0.9), 2, 30))
	knob.size = Vector2(60, 60)
	knob.position = Vector2(JOY_RADIUS - 30, JOY_RADIUS - 30)
	knob.mouse_filter = Control.MOUSE_FILTER_IGNORE
	base.add_child(knob)

	# 用：按住会按工具的冷却节奏连续使用，刨地/收割不用一直戳屏幕
	btn_use = _touch_button("用", BTN_USE)
	btn_use.button_down.connect(_on_use_down)
	btn_use.button_up.connect(_on_use_up)
	_anchor(btn_use, Control.PRESET_BOTTOM_RIGHT,
		-(BTN_USE + 34), -(BTN_USE + 34), -34, -34)

	# 交互：按住持续（抽水泵/读牌），松开停止
	btn_interact = _touch_button("交互", BTN_INTERACT)
	btn_interact.button_down.connect(func(): InputManager.hold("interact"))
	btn_interact.button_up.connect(func(): InputManager.release("interact"))
	_anchor(btn_interact, Control.PRESET_BOTTOM_RIGHT,
		-(BTN_USE + BTN_INTERACT + 62), -(BTN_INTERACT + 52), -(BTN_USE + 62), -52)

	btn_bag = _touch_button("背包", BTN_SMALL)
	btn_bag.pressed.connect(func(): InputManager.press("toggle_inventory"))
	_anchor(btn_bag, Control.PRESET_BOTTOM_RIGHT,
		-(BTN_SMALL + 34), -(BTN_SMALL + BTN_USE + 56), -34, -(BTN_USE + 56))

	# 设施/建造面板，手机上没有 B 键，必须有对应按钮
	btn_facility = _touch_button("设施", BTN_SMALL)
	btn_facility.pressed.connect(func(): InputManager.press("toggle_facility"))
	_anchor(btn_facility, Control.PRESET_BOTTOM_RIGHT,
		-(BTN_SMALL * 2 + 46), -(BTN_SMALL + BTN_USE + 56), -(BTN_SMALL + 46), -(BTN_USE + 56))

	# 放置模式专用：旋转 / 取消。手机上既没有 R 也没有 Esc，只能给按钮
	btn_rotate = _touch_button("旋转", BTN_SMALL)
	btn_rotate.pressed.connect(func(): InputManager.press("rotate_facility"))
	_anchor(btn_rotate, Control.PRESET_BOTTOM_RIGHT,
		-(BTN_SMALL * 2 + 46), -(BTN_SMALL * 2 + BTN_USE + 78), -(BTN_SMALL + 46), -(BTN_SMALL + BTN_USE + 78))
	btn_rotate.visible = false

	btn_cancel = _touch_button("取消", BTN_SMALL)
	btn_cancel.pressed.connect(func(): InputManager.press("cancel_placement"))
	_anchor(btn_cancel, Control.PRESET_BOTTOM_RIGHT,
		-(BTN_SMALL + 34), -(BTN_SMALL * 2 + BTN_USE + 78), -34, -(BTN_SMALL + BTN_USE + 78))
	btn_cancel.visible = false

	# 物品栏左右切换：手机没有滚轮，靠这两个按钮走 hotbar_prev/next
	btn_prev = _touch_button("◀", BTN_TINY)
	btn_prev.pressed.connect(func(): InputManager.press("hotbar_prev"))
	_anchor(btn_prev, Control.PRESET_BOTTOM_LEFT,
		36, -(JOY_RADIUS * 2 + BTN_TINY + 62), 36 + BTN_TINY, -(JOY_RADIUS * 2 + 62))

	btn_next = _touch_button("▶", BTN_TINY)
	btn_next.pressed.connect(func(): InputManager.press("hotbar_next"))
	_anchor(btn_next, Control.PRESET_BOTTOM_LEFT,
		36 + BTN_TINY + 12, -(JOY_RADIUS * 2 + BTN_TINY + 62),
		36 + BTN_TINY * 2 + 12, -(JOY_RADIUS * 2 + 62))

	# 左上角：手机上没有 Esc / M，暂停菜单（内含设置、存档、倍速、退出）和地图
	# 都得有实体入口，不能只靠顶部栏那个小字。
	btn_menu = _touch_button("菜单", BTN_TINY)
	btn_menu.pressed.connect(func():
		if GameManager.hud != null:
			GameManager.hud.call("open_panel", "pause"))
	_anchor(btn_menu, Control.PRESET_TOP_LEFT, 22, 68, 22 + BTN_TINY, 68 + BTN_TINY)

	btn_map = _touch_button("地图", BTN_TINY)
	btn_map.pressed.connect(func(): InputManager.press("toggle_map"))
	_anchor(btn_map, Control.PRESET_TOP_LEFT, 22 + BTN_TINY + 10, 68, 22 + BTN_TINY * 2 + 10, 68 + BTN_TINY)


## 圆形底板样式（摇杆专用；按钮走主题，不在这里画）
func _circle_style(bg: Color, border: Color, width: int, radius: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(width)
	sb.set_corner_radius_all(int(radius))
	return sb


## 统一触屏按键样式（v1.33.0）：所有触控键共用同一套羊皮纸底 + 深木描边 + 落影，
## 与背包/HUD 保持同一套美术语言，不再出现一半系统灰按钮、一半羊皮纸的分裂感。
const TOUCH_BG := Color("#ecd9b0")
const TOUCH_BG_PRESSED := Color("#d2b684")
const TOUCH_BG_HOVER := Color("#f5e6c6")
const TOUCH_BORDER := Color("#6b4a2c")
const TOUCH_BORDER_PRESSED := Color("#44301c")
const TOUCH_FONT := Color("#3b2a16")


func _touch_style(bg: Color, border: Color, d: float, shadow: bool = true) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(3)
	sb.set_corner_radius_all(int(clampf(d * 0.26, 12.0, 28.0)))
	sb.anti_aliasing = true
	if shadow:
		sb.shadow_color = Color(0.08, 0.06, 0.03, 0.34)
		sb.shadow_size = 5
		sb.shadow_offset = Vector2(0, 3)
	return sb


func _style_touch_button(b: Button, d: float) -> void:
	b.add_theme_stylebox_override("normal", _touch_style(TOUCH_BG, TOUCH_BORDER, d))
	b.add_theme_stylebox_override("hover", _touch_style(TOUCH_BG_HOVER, TOUCH_BORDER, d))
	b.add_theme_stylebox_override("pressed", _touch_style(TOUCH_BG_PRESSED, TOUCH_BORDER_PRESSED, d, false))
	b.add_theme_stylebox_override("disabled", _touch_style(Color(0.72, 0.66, 0.56, 0.7), Color(0.45, 0.39, 0.32, 0.8), d, false))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())


func _touch_button(text: String, d: float) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(d, d)
	b.size = Vector2(d, d)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", int(clampf(d * 0.34, 15.0, 26.0)))
	b.add_theme_color_override("font_color", TOUCH_FONT)
	b.add_theme_color_override("font_pressed_color", Color("#241a0d"))
	b.add_theme_color_override("font_hover_color", TOUCH_FONT)
	b.add_theme_color_override("font_focus_color", TOUCH_FONT)
	_style_touch_button(b, d)
	return b


## 供测试与截图核对：当前所有触屏键是否共用同一套样式参数。
func touch_style_summary() -> Dictionary:
	var buttons := touch_buttons()
	var corners: Array = []
	var widths: Array = []
	var shadows: Array = []
	var fills: Array = []
	for raw in buttons:
		if raw == null:
			continue
		var b: Button = raw
		var sb := b.get_theme_stylebox("normal") as StyleBoxFlat
		if sb == null:
			continue
		corners.append(sb.corner_radius_top_left)
		widths.append(sb.border_width_left)
		shadows.append(sb.shadow_size)
		fills.append(sb.bg_color.to_html(false))
	return {"count": buttons.size(), "corners": corners, "border_widths": widths,
		"shadows": shadows, "fills": fills}


func touch_buttons() -> Array:
	return [btn_use, btn_interact, btn_bag, btn_facility, btn_rotate, btn_cancel,
		btn_prev, btn_next, btn_menu, btn_map]


func _anchor(c: Control, preset: int, left: float, top: float, right: float, bottom: float) -> void:
	add_child(c)
	c.set_anchors_preset(preset)
	c.offset_left = left
	c.offset_top = top
	c.offset_right = right
	c.offset_bottom = bottom


func set_enabled(v: bool) -> void:
	enabled = v
	visible = v
	_touch_id = -1
	_mouse_active = false
	_use_held = false
	if btn_rotate != null:
		btn_rotate.visible = false
	if btn_cancel != null:
		btn_cancel.visible = false
	_reset_stick()
	InputManager.clear()


func _process(delta: float) -> void:
	_sync_panel_state()
	if not visible:
		return
	_sync_placement_buttons()
	if not _use_held:
		return
	# 按住"用"持续触发：工具本身有 0.22 秒冷却，这里按同样的节奏补 press
	_use_timer -= delta
	if _use_timer <= 0.0:
		_use_timer = USE_REPEAT_SEC
		InputManager.press("use_tool")


## 打开任何面板（背包/商店/手册/暂停）时收起触屏键，避免按钮压在弹窗上被误触
func _sync_panel_state() -> void:
	if not enabled:
		return
	var open := false
	var hud: Object = GameManager.hud
	if hud != null:
		var p: Object = hud.get("panels")
		if p != null:
			open = bool(p.get("visible"))
	if open and visible:
		# 面板弹出时按钮会被隐藏，button_up 收不到；这里必须同时清掉按住状态，
		# 否则抽水泵/使用工具会一直卡在按住。
		_reset_stick()
		_use_held = false
		InputManager.clear()
	visible = not open


## 放置模式 / 屋内装修模式下露出旋转（取消只在放置模式）
## 手机上没键盘，"R 转向"没有实体键，这里必须给一颗能点的按钮
func _sync_placement_buttons() -> void:
	if btn_rotate == null or btn_cancel == null:
		return
	var fp := get_tree().get_first_node_in_group("facility_placement")
	var placing := fp != null and fp.has_method("is_active") and bool(fp.call("is_active"))
	var decorating := false
	if GameManager.interior != null and is_instance_valid(GameManager.interior):
		decorating = bool(GameManager.interior.get("decorate_mode"))
	var show_rotate := placing or decorating
	if btn_rotate.visible != show_rotate:
		btn_rotate.visible = show_rotate
	if btn_cancel.visible != placing:
		btn_cancel.visible = placing


func _on_use_down() -> void:
	_use_held = true
	_use_timer = USE_REPEAT_SEC
	InputManager.press("use_tool")


func _on_use_up() -> void:
	_use_held = false


func _input(event: InputEvent) -> void:
	if not enabled or base == null:
		return
	var center := base.get_global_rect().get_center()
	var reach := base.size.x * 0.5 * 1.35
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed and _touch_id == -1 and t.position.distance_to(center) < reach:
			_touch_id = t.index
			_update_stick(t.position)
			get_viewport().set_input_as_handled()
		elif not t.pressed and t.index == _touch_id:
			_touch_id = -1
			_reset_stick()
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if d.index == _touch_id:
			_update_stick(d.position)
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_mouse_active = mb.pressed and mb.position.distance_to(center) < reach
			if _mouse_active:
				_update_stick(mb.position)
				get_viewport().set_input_as_handled()
			elif not mb.pressed:
				_reset_stick()
	elif event is InputEventMouseMotion and _mouse_active:
		_update_stick((event as InputEventMouseMotion).position)
		get_viewport().set_input_as_handled()


## 世界里"点一下就用工具"靠的是触摸模拟出来的鼠标事件；摇杆区域要把它挡掉，
## 否则拇指一滑动就会被判成对准脚下那块地用了手里的工具（浇空地、刨已开垦的地）。
func blocks_world_click(pos: Vector2) -> bool:
	if not enabled or base == null:
		return false
	if pos.distance_to(base.get_global_rect().get_center()) < base.size.x * 0.5 * 1.45:
		return true
	for raw in touch_buttons():
		if raw == null:
			continue
		var b: Button = raw
		if b.visible and b.get_global_rect().has_point(pos):
			return true
	return false


const STICK_DEAD_ZONE := 0.16

func _update_stick(pos: Vector2) -> void:
	var delta := pos - base.get_global_rect().get_center()
	if delta.length() > JOY_RADIUS:
		delta = delta.normalized() * JOY_RADIUS
	knob.position = delta + Vector2(JOY_RADIUS - 30, JOY_RADIUS - 30)
	var v := delta / JOY_RADIUS
	# 拇指按住不动时会有几像素抖动，没有死区就会原地抽动、也更容易把脚下那格蹭到
	InputManager.set_virtual_move(Vector2.ZERO if v.length() < STICK_DEAD_ZONE else v)


func _reset_stick() -> void:
	if knob != null:
		knob.position = Vector2(JOY_RADIUS - 30, JOY_RADIUS - 30)
	InputManager.set_virtual_move(Vector2.ZERO)
