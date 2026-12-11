extends Control
## 简易地图（M 键）：按世界数据实时绘制，不占用额外美术资源

var visible_map := false


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func toggle() -> void:
	visible_map = not visible_map
	visible = visible_map
	queue_redraw()


func _draw() -> void:
	if not visible_map:
		return
	var vp := get_viewport_rect().size
	var pad := 40.0
	var w := vp.x - pad * 2
	var h := vp.y - pad * 2
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.03, 0.04, 0.03, 0.75))
	var origin := Vector2(pad, pad)
	draw_rect(Rect2(origin, Vector2(w, h)), Color(0.18, 0.26, 0.14))
	var sx := w / float(WorldManager.MAP_W)
	var sy := h / float(WorldManager.MAP_H)

	# 河流
	for y in WorldManager.MAP_H:
		for x in WorldManager.MAP_W:
			var cell := Vector2i(x, y)
			var p := WorldManager.farm_world
			if p == null:
				continue
			if p.call("_is_water", cell):
				draw_rect(Rect2(origin + Vector2(x * sx, y * sy), Vector2(sx + 0.6, sy + 0.6)), Color(0.22, 0.45, 0.62))

	# 农田
	var fr := WorldManager.FARM_RECT
	draw_rect(Rect2(origin + Vector2(fr.position.x * sx, fr.position.y * sy), Vector2(fr.size.x * sx, fr.size.y * sy)), Color(0.45, 0.33, 0.18))

	# 建筑
	for n in BuildingManager.nodes:
		if not is_instance_valid(n):
			continue
		var s: Vector2i = n.size_cells
		var c: Vector2i = n.cell
		draw_rect(Rect2(origin + Vector2(c.x * sx, c.y * sy), Vector2(s.x * sx, s.y * sy)), Color(0.75, 0.32, 0.24))

	# 玩家
	if GameManager.player != null:
		var pc := WorldManager.world_to_cell(GameManager.player.position)
		draw_circle(origin + Vector2(pc.x * sx + sx * 0.5, pc.y * sy + sy * 0.5), 5.0, Color(1, 0.95, 0.6))
