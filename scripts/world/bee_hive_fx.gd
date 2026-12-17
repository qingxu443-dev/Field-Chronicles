extends Node2D
## 蜂箱上空的蜜蜂（v1.42.0）
##
## 纯表现：只在有蜂箱、蜂群健康够的时候画几只绕飞的小点，不读写任何结算数据。
## 用 draw_circle 手绘而不是贴图，避免为了几只像素蜂再加一张图集。

const BEES_PER_HIVE := 3
const ORBIT_RADIUS := 9.0
const HEALTH_MIN := 40
const BEE_BODY := Color(0.16, 0.12, 0.07, 1.0)
const BEE_STRIPE := Color(0.96, 0.76, 0.25, 1.0)

var _t := 0.0


func _ready() -> void:
	z_index = 4
	if BeekeepingManager != null and not BeekeepingManager.hives_changed.is_connected(queue_redraw):
		BeekeepingManager.hives_changed.connect(queue_redraw)
	set_process(true)


func _process(delta: float) -> void:
	if BeekeepingManager == null or BeekeepingManager.hives.is_empty():
		return
	_t += delta
	queue_redraw()


func _draw() -> void:
	if BeekeepingManager == null:
		return
	for hid in BeekeepingManager.hives.keys():
		var h: Dictionary = BeekeepingManager.hives[hid]
		if int(h.get("health", 0)) < HEALTH_MIN:
			continue
		var raw: Array = h.get("cell", [])
		if raw.size() < 2:
			continue
		var cell := Vector2i(int(raw[0]), int(raw[1]))
		var base: Vector2 = WorldManager.cell_bottom_center(cell) + Vector2(0, -14)
		var seed_i := float(abs(cell.x * 7 + cell.y * 13) % 17)
		var lv := clampi(int(h.get("level", 1)), 1, 3)
		for i in range(BEES_PER_HIVE + lv - 1):
			var ph := _t * (1.6 + 0.35 * float(i)) + seed_i + float(i) * 2.1
			var r := ORBIT_RADIUS + 2.5 * float(i % 2)
			var p := base + Vector2(cos(ph) * r, sin(ph * 1.7) * r * 0.45)
			draw_circle(p, 1.4, BEE_BODY)
			draw_circle(p + Vector2(0.4, -0.4), 0.7, BEE_STRIPE)
			# 翅膀：两片半透明小三角，扇动靠相位差
			var flap := sin(_t * 26.0 + float(i)) * 0.9
			draw_line(p, p + Vector2(-1.6, -1.2 + flap * 0.3), Color(1, 1, 1, 0.45), 1.0)
			draw_line(p, p + Vector2(1.6, -1.2 - flap * 0.3), Color(1, 1, 1, 0.45), 1.0)