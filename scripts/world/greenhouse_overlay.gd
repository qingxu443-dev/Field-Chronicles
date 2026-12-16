extends Node2D
## GreenhouseOverlay —— 温室（farm_greenhouse）在农场世界层的可视化叠层。
## 只读 SoilManager.greenhouse_rect / greenhouse_temp_floor，画半透明玻璃罩、格子线与标签；
## 不含碰撞和交互。没建温室时什么都不画。

const T := 32


func _ready() -> void:
	z_index = 9
	if not SoilManager.greenhouse_changed.is_connected(queue_redraw):
		SoilManager.greenhouse_changed.connect(queue_redraw)
	queue_redraw()


func _draw() -> void:
	var r := SoilManager.greenhouse_rect
	if r.size.x <= 0 or r.size.y <= 0:
		return
	var rect := Rect2(Vector2(r.position) * T, Vector2(r.size) * T)
	# 玻璃罩：很淡的冷色 + 亮边框
	draw_rect(rect, Color(0.72, 0.93, 1.0, 0.14))
	draw_rect(rect, Color(0.80, 0.96, 1.0, 0.95), false, 4.0)
	# 每格一根细线，标出 4×6 的格子
	for i in range(1, r.size.x):
		var x := rect.position.x + float(i) * T
		draw_line(Vector2(x, rect.position.y), Vector2(x, rect.end.y), Color(0.86, 0.97, 1.0, 0.42), 1.5)
	for j in range(1, r.size.y):
		var y := rect.position.y + float(j) * T
		draw_line(Vector2(rect.position.x, y), Vector2(rect.end.x, y), Color(0.86, 0.97, 1.0, 0.42), 1.5)
	# 四角立柱：像素地上和其他地块边界区分开
	var col := Color(0.92, 0.99, 1.0, 1.0)
	for c in [rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)]:
		draw_rect(Rect2(c - Vector2(3, 3), Vector2(6, 6)), col)
	# 标签
	var font := ThemeDB.fallback_font
	var label := "温室 %d×%d · %d℃ 托底" % [r.size.x, r.size.y, int(round(SoilManager.greenhouse_temp_floor))]
	var w := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x
	var at := rect.position + Vector2(10, 24)
	draw_rect(Rect2(at + Vector2(-6, -20), Vector2(w + 12, 28)), Color(0.06, 0.12, 0.16, 0.62))
	draw_string(font, at, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(0.90, 0.99, 1.0, 1.0))
