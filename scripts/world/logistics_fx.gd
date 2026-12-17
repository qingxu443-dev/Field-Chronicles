extends Node2D
## LogisticsFx —— v1.45.0 物流表现层
##
## 农场里有车在路上时，沿东西向土路画一辆小推车/马车来回走；有单在「等待库位」时
## 在目标仓上方闪一个感叹号，提醒玩家去腾地方。只在有活动单时跑，空闲不耗帧。

const SPEED := 26.0        # 像素/秒
const LANE_Y := 24.5       # 农场土路的格子 Y（世界格坐标）
const X_FROM := 6.0
const X_TO := 52.0

var _t := 0.0
var _x := X_FROM
var _dir := 1


func _ready() -> void:
	z_index = 40
	if LogisticsManager != null and not LogisticsManager.orders_changed.is_connected(queue_redraw):
		LogisticsManager.orders_changed.connect(queue_redraw)


func _process(delta: float) -> void:
	if LogisticsManager == null or LogisticsManager.orders.is_empty():
		if _t > 0.0:
			_t = 0.0
			queue_redraw()
		return
	_t += delta
	_x += _dir * SPEED * delta / 16.0
	if _x > X_TO:
		_x = X_TO
		_dir = -1
	elif _x < X_FROM:
		_x = X_FROM
		_dir = 1
	queue_redraw()


func _draw() -> void:
	if LogisticsManager == null or LogisticsManager.orders.is_empty():
		return
	var moving := 0
	var waiting := 0
	for raw in LogisticsManager.orders:
		var st := String((raw as Dictionary).get("status", ""))
		if st == "in_transit":
			moving += 1
		elif st == "waiting":
			waiting += 1
	if moving > 0:
		_draw_cart(Vector2(_x * 32.0, LANE_Y * 32.0))
	# 等待库位：在目标仓正上方闪一下
	if waiting > 0:
		var blink := 0.5 + 0.5 * sin(_t * 6.0)
		var col := Color(0.95, 0.45, 0.2, 0.55 + 0.45 * blink)
		for raw in LogisticsManager.orders:
			var o: Dictionary = raw
			if String(o.get("status", "")) != "waiting":
				continue
			var cid := String(o.get("to", ""))
			var anchor: Variant = _node_screen_anchor(cid)
			if anchor == null:
				continue
			var p: Vector2 = anchor
			draw_circle(p, 7.0, col)
			draw_line(p + Vector2(0, -2), p + Vector2(0, 2), Color(1, 1, 1, 0.95), 2.0)
			draw_circle(p + Vector2(0, 5), 1.2, Color(1, 1, 1, 0.95))


func _draw_cart(at: Vector2) -> void:
	var body := Color(0.55, 0.38, 0.22)
	var wood := Color(0.72, 0.52, 0.30)
	# 车厢
	draw_rect(Rect2(at + Vector2(-9, -12), Vector2(18, 9)), body, true)
	draw_rect(Rect2(at + Vector2(-9, -12), Vector2(18, 3)), wood, true)
	# 轮子
	draw_circle(at + Vector2(-5, 0), 4.0, Color(0.28, 0.24, 0.22))
	draw_circle(at + Vector2(6, 0), 4.0, Color(0.28, 0.24, 0.22))
	draw_circle(at + Vector2(-5, 0), 1.4, Color(0.72, 0.66, 0.58))
	draw_circle(at + Vector2(6, 0), 1.4, Color(0.72, 0.66, 0.58))
	# 货箱
	draw_rect(Rect2(at + Vector2(-6, -17), Vector2(7, 5)), Color(0.86, 0.74, 0.52), true)
	draw_rect(Rect2(at + Vector2(0, -16), Vector2(5, 4)), Color(0.80, 0.62, 0.36), true)


func _node_screen_anchor(cid: String) -> Variant:
	## 村镇的仓不在当前地图上，就画在屏幕右上角当作「村镇那边堵了」
	var zone := LogisticsManager.node_zone(cid)
	if zone == "farm":
		return Vector2(28.0 * 32.0, 18.0 * 32.0)
	var vp := get_viewport()
	if vp == null:
		return null
	var size := vp.get_visible_rect().size
	return Vector2(size.x - 46.0, 62.0)