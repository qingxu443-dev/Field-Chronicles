extends Node2D
## LandOverlay —— 地面上的 Parcel 边界与待售信息，不含碰撞和交互。
## 产权/价格只读 LandService；这里只负责让玩家在地图上看见“哪块地能买”。

const T := 32


func _ready() -> void:
	z_index = 10
	if not LandService.land_changed.is_connected(_on_land_changed):
		LandService.land_changed.connect(_on_land_changed)
	queue_redraw()


func _on_land_changed(_parcel_id: String) -> void:
	queue_redraw()


func _draw() -> void:
	var font := ThemeDB.fallback_font
	for raw in LandService.ordered_parcels():
		var p: Dictionary = raw
		var r: Rect2i = p.get("rect", Rect2i())
		var owned := bool(p.get("owned", false))
		var rect := Rect2(Vector2(r.position) * T, Vector2(r.size) * T)
		if not owned:
			draw_rect(rect, Color(0.95, 0.72, 0.28, 0.14))
			draw_rect(rect, Color(1.0, 0.78, 0.30, 0.95), false, 3.0)
			var label := "%s · %d 金" % [String(p.get("name", "")), int(p.get("price", 0))]
			_draw_plate(font, rect.position + Vector2(10, rect.size.y * 0.72), label,
				Color(1.0, 0.92, 0.70, 1.0), 18)
		else:
			draw_rect(rect, Color(0.55, 0.92, 1.0, 0.42), false, 2.0)
			var use_name := LandService.use_name(String(p.get("use", "other")))
			_draw_plate(font, rect.position + Vector2(10, rect.size.y * 0.72),
				"%s · %s" % [String(p.get("name", "")), use_name],
				Color(0.88, 0.98, 1.0, 1.0), 16)


func _draw_plate(font: Font, at: Vector2, text: String, color: Color, size: int) -> void:
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	draw_rect(Rect2(at + Vector2(-6, -size - 4), Vector2(w + 12, size + 10)),
		Color(0.08, 0.10, 0.09, 0.58))
	draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
