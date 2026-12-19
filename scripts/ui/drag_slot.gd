class_name DragSlot
extends Button
## 背包 / 物品栏的格子：既能被拖走，也能接住别人拖进来的东西（v1.59.0）

signal dropped(payload: Dictionary)
signal context_requested(payload: Dictionary, at: Vector2)
signal drag_started()
signal drag_ended()

var payload: Dictionary = {}     # 被拖走时带出去的信息：{"from":"bag","id":...} / {"from":"hotbar","slot":n}
var accept_drop := false         # 这一格能不能接东西
var icon_tex: Texture2D = null

# 右键 / 触屏长按 → 分堆、锁格菜单
const LONG_PRESS_SECONDS := 0.45
var _press_time := -1.0
var _long_sent := false


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END:
		drag_ended.emit()


func _gui_input(event: InputEvent) -> void:
	if payload.is_empty():
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			context_requested.emit(payload, get_global_mouse_position())
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_press_time = Time.get_ticks_msec() / 1000.0
				_long_sent = false
			else:
				_press_time = -1.0
	elif event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			_press_time = Time.get_ticks_msec() / 1000.0
			_long_sent = false
		else:
			_press_time = -1.0


func _process(_delta: float) -> void:
	if _press_time < 0.0 or _long_sent or payload.is_empty():
		return
	if Time.get_ticks_msec() / 1000.0 - _press_time >= LONG_PRESS_SECONDS:
		_long_sent = true
		context_requested.emit(payload, get_global_mouse_position())


func _get_drag_data(_at_position: Vector2) -> Variant:
	if payload.is_empty():
		return null
	drag_started.emit()
	var preview := TextureRect.new()
	preview.texture = icon_tex
	preview.custom_minimum_size = Vector2(48, 48)
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.modulate = Color(1, 1, 1, 0.85)
	var box := Control.new()
	box.add_child(preview)
	set_drag_preview(box)
	return {"slot_drag": true, "source": payload}


func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
	if not accept_drop:
		return false
	return typeof(data) == TYPE_DICTIONARY and bool((data as Dictionary).get("slot_drag", false))


func _drop_data(_at_position: Vector2, data: Variant) -> void:
	var src: Variant = (data as Dictionary).get("source", {})
	if typeof(src) == TYPE_DICTIONARY:
		dropped.emit(src)