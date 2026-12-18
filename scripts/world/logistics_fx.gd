extends Node2D
## LogisticsFx —— v1.45.0 物流表现层
##
## 农场里有车在路上时，沿东西向土路画一辆小推车/马车来回走；有单在「等待库位」时
## 在目标仓上方闪一个感叹号，提醒玩家去腾地方。只在有活动单时跑，空闲不耗帧。

const SPEED := 26.0        # 像素/秒

var world_zone := "farm"   # 这块地图代表哪个分区（farm / town），决定画哪边的车与角标
var lane_y := 24.5         # 车道所在的格子 Y（世界格坐标）
var x_from := 6.0
var x_to := 52.0
var screen_space := false   # 挂 CanvasLayer 时用屏幕坐标画，避免被世界层遮挡
var _t := 0.0
var _x := 6.0
var _dir := 1


## v1.46.0：一张地图一份表现层，农场画土路推车、村镇画炉边巷马车
func configure(zone: String, lane_y_cell: float, from_cell: float, to_cell: float) -> void:
	world_zone = zone
	lane_y = lane_y_cell
	x_from = from_cell
	x_to = to_cell
	_x = x_from


func _ready() -> void:
	z_index = 2000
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
	if _x > x_to:
		_x = x_to
		_dir = -1
	elif _x < x_from:
		_x = x_from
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
	var origin := Vector2.ZERO
	if screen_space:
		var cam := get_viewport().get_camera_2d()
		var center: Vector2 = cam.get_screen_center_position() if cam != null else Vector2.ZERO
		origin = Vector2(-center.x, -center.y) + get_viewport_rect().size * 0.5
	if moving > 0:
		if world_zone == "town":
			_draw_wagon(origin + Vector2(_x * 32.0, lane_y * 32.0))
		else:
			_draw_cart(origin + Vector2(_x * 32.0, lane_y * 32.0))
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


func _draw_wagon(at: Vector2) -> void:
	## 村镇路上的马车：车斗 + 两匹拉车的马，比手推车长一点
	var body := Color(0.50, 0.33, 0.20)
	var wood := Color(0.72, 0.52, 0.30)
	draw_rect(Rect2(at + Vector2(-12, -14), Vector2(22, 11)), body, true)
	draw_rect(Rect2(at + Vector2(-12, -14), Vector2(22, 3)), wood, true)
	draw_circle(at + Vector2(-7, 1), 4.4, Color(0.28, 0.24, 0.22))
	draw_circle(at + Vector2(7, 1), 4.4, Color(0.28, 0.24, 0.22))
	draw_circle(at + Vector2(-7, 1), 1.5, Color(0.72, 0.66, 0.58))
	draw_circle(at + Vector2(7, 1), 1.5, Color(0.72, 0.66, 0.58))
	# 车辕
	draw_line(at + Vector2(10, -8), at + Vector2(20, -6), wood, 2.0)
	# 两匹马
	for i in 2:
		var hx: float = 18.0 + float(i) * 8.0
		draw_rect(Rect2(at + Vector2(hx, -12), Vector2(6, 9)), Color(0.44, 0.30, 0.24), true)
		draw_circle(at + Vector2(hx + 5, -10), 2.6, Color(0.44, 0.30, 0.24))
		draw_line(at + Vector2(hx, -3), at + Vector2(hx, 1), Color(0.30, 0.22, 0.18), 1.6)
		draw_line(at + Vector2(hx + 4, -3), at + Vector2(hx + 4, 1), Color(0.30, 0.22, 0.18), 1.6)
	# 货箱
	draw_rect(Rect2(at + Vector2(-9, -19), Vector2(8, 5)), Color(0.86, 0.74, 0.52), true)
	draw_rect(Rect2(at + Vector2(-1, -18), Vector2(6, 4)), Color(0.80, 0.62, 0.36), true)


func _node_screen_anchor(cid: String) -> Variant:
	## 本分区的仓就画在仓上方；另一边的仓不在这张图上，不画
	var zone := LogisticsManager.node_zone(cid)
	if zone == "farm":
		return Vector2(28.0 * 32.0, 18.0 * 32.0)
	if zone == "town":
		return Vector2(34.0 * 32.0, 34.0 * 32.0)
	var vp := get_viewport()
	if vp == null:
		return null
	var size := vp.get_visible_rect().size
	return Vector2(size.x - 46.0, 62.0)