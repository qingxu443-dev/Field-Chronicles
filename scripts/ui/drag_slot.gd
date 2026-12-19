class_name DragSlot
extends Button
## 背包 / 物品栏的格子：既能被拖走，也能接住别人拖进来的东西（v1.59.0）

signal dropped(payload: Dictionary)

var payload: Dictionary = {}     # 被拖走时带出去的信息：{"from":"bag","id":...} / {"from":"hotbar","slot":n}
var accept_drop := false         # 这一格能不能接东西
var icon_tex: Texture2D = null


func _get_drag_data(_at_position: Vector2) -> Variant:
	if payload.is_empty():
		return null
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