extends Node2D
## LandOverlay —— 地面上的 Parcel 边界与待售信息，不含碰撞和交互。
## 产权/价格只读 LandService；这里只负责让玩家在地图上看见“哪块地能买”。

const T := 32


func _ready() -> void:
	z_index = 1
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
			draw_rect(rect, Color(0.95, 0.72, 0.28, 0.10))
			draw_rect(rect, Color(0.95, 0.72, 0.28, 0.55), false, 2.0)
			var label := "%s · %d 金" % [String(p.get("name", "")), int(p.get("price", 0))]
			draw_string(font, rect.position + Vector2(10, 26), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 18,
				Color(1.0, 0.92, 0.70, 0.95))
		else:
			draw_rect(rect, Color(0.45, 0.85, 0.45, 0.18), false, 1.5)
			var use_name := LandService.use_name(String(p.get("use", "other")))
			draw_string(font, rect.position + Vector2(10, 24), "%s · %s" % [String(p.get("name", "")), use_name],
				HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.86, 1.0, 0.82, 0.85))
