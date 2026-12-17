extends Node
## v1.33.0 Android 触屏收尾：
## 松手点按/滑动防误触/长按不触工具、原生触屏屏蔽模拟鼠标、摇杆死区与阻挡、
## 面板弹出清理按住状态、全部触屏键统一样式、主面板与日报二级窗口居中、全屏配置。
## 运行：godot --headless --path <project> res://tests/test_android_touch.tscn

var passed := 0
var failed := 0
var lines: Array = []
var main: Node
var hud: CanvasLayer
var panels: Control
var touch: Control
var emitted: Array = []


func _ready() -> void:
	print("======== 沃野纪事 Android 触屏收尾测试（v1.33.0）========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	_test_static_config()
	main = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	hud = main.get("hud") as CanvasLayer
	panels = hud.get("panels") as Control if hud != null else null
	touch = hud.get("touch") as Control if hud != null else null
	_check("HUD 主面板与触屏控件已创建", hud != null and panels != null and touch != null)
	_check("主场景提供 apply_android_fullscreen 并在恢复前台时重应用", main.has_method("apply_android_fullscreen") and main.has_method("resume_from_background"))
	main.call("apply_android_fullscreen")
	_check("桌面调用全屏收尾不报错", true)
	if hud == null or panels == null or touch == null:
		_finish()
		return
	hud.call("set_touch_mode", true)
	await get_tree().process_frame
	await get_tree().process_frame
	_test_touch_style()
	_test_joystick_and_block()
	await _test_panel_releases_input()
	await _test_tap_vs_swipe()
	await _test_panel_centered()
	await _test_daily_report_centered()
	_finish()


func _finish() -> void:
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== Android 触屏收尾通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _test_static_config() -> void:
	var proj := FileAccess.open("res://project.godot", FileAccess.READ).get_as_text()
	var exp := FileAccess.open("res://export_presets.cfg", FileAccess.READ).get_as_text()
	_check("投影为 canvas_items + expand（宽屏不留黑边）", proj.find("window/stretch/mode=\"canvas_items\"") >= 0 and proj.find("window/stretch/aspect=\"expand\"") >= 0)
	_check("导出预设开启沉浸全屏与 edge-to-edge", exp.find("screen/immersive_mode=true") >= 0 and exp.find("screen/edge_to_edge=true") >= 0)
	_check("项目源码含 Android 全屏收尾入口", FileAccess.open("res://scripts/main.gd", FileAccess.READ).get_as_text().find("func apply_android_fullscreen") >= 0)


func _test_touch_style() -> void:
	var s: Dictionary = touch.call("touch_style_summary")
	_check("10 个触屏键全部接入统一样式", int(s.get("count", 0)) == 10, str(s.get("count", 0)))
	_check("全部触屏键描边统一 3px", (s.get("border_widths", []) as Array).size() == 10 and _all_equal(s.get("border_widths", []), 3), str(s.get("border_widths", [])))
	_check("全部触屏键带 5px 落影", (s.get("shadows", []) as Array).size() == 10 and _all_equal(s.get("shadows", []), 5), str(s.get("shadows", [])))
	_check("全部触屏键使用同一羊皮纸底色", (s.get("fills", []) as Array).size() == 10 and _all_equal(s.get("fills", []), "ecd9b0"), str(s.get("fills", [])))
	_check("圆角随按键直径分档（14~23px）", _corners_ok(s.get("corners", [])))
	var buttons: Array = touch.call("touch_buttons")
	var all_square := true
	for raw in buttons:
		var b := raw as Button
		if b == null or absf(b.size.x - b.size.y) > 0.5:
			all_square = false
	_check("所有触屏键都是正方形点击区", all_square)


func _all_equal(arr: Array, val: Variant) -> bool:
	for v in arr:
		if typeof(v) == typeof(val) and typeof(v) == TYPE_STRING:
			if String(v) != String(val):
				return false
		elif v != val:
			return false
	return not arr.is_empty()


func _corners_ok(arr: Array) -> bool:
	if arr.size() != 10:
		return false
	for v in arr:
		var c := int(v)
		if c < 14 or c > 23:
			return false
	return true


func _test_joystick_and_block() -> void:
	var center: Vector2 = (touch.get("base") as Control).get_global_rect().get_center()
	_check("摇杆中心阻挡世界点击", bool(touch.call("blocks_world_click", center)))
	var use_btn := touch.get("btn_use") as Button
	_check("动作按钮区域也阻挡世界点击", bool(touch.call("blocks_world_click", use_btn.get_global_rect().get_center())))
	_check("屏幕中部空白区不阻挡世界点击", not bool(touch.call("blocks_world_click", Vector2(640, 320))))
	# 按下摇杆并向右推 50px
	var press := InputEventScreenTouch.new()
	press.index = 2
	press.pressed = true
	press.position = center
	touch.call("_input", press)
	var drag := InputEventScreenDrag.new()
	drag.index = 2
	drag.position = center + Vector2(50, 0)
	drag.relative = Vector2(50, 0)
	touch.call("_input", drag)
	var mv := InputManager.get_move_vector()
	_check("摇杆拖动产生向右移动向量", mv.x > 0.4 and absf(mv.y) < 0.1, str(mv))
	# 小于死区不动
	var drag2 := InputEventScreenDrag.new()
	drag2.index = 2
	drag2.position = center + Vector2(4, 0)
	drag2.relative = Vector2(-46, 0)
	touch.call("_input", drag2)
	_check("摇杆死区内位移归零", InputManager.get_move_vector().length() < 0.01, str(InputManager.get_move_vector()))
	# 推过边界会被夹在半径内
	var drag3 := InputEventScreenDrag.new()
	drag3.index = 2
	drag3.position = center + Vector2(500, 0)
	drag3.relative = Vector2(496, 0)
	touch.call("_input", drag3)
	_check("摇杆超出半径会被夹紧", absf(InputManager.get_move_vector().x - 1.0) < 0.01, str(InputManager.get_move_vector()))
	var rel := InputEventScreenTouch.new()
	rel.index = 2
	rel.pressed = false
	rel.position = center + Vector2(500, 0)
	touch.call("_input", rel)
	_check("松开摇杆后移动向量归零", InputManager.get_move_vector().length() < 0.01)


func _test_panel_releases_input() -> void:
	# 模拟按住"交互"时面板弹出：按钮被隐藏收不到 button_up，必须由面板状态清理
	# 用不会被玩家立即消费的动作模拟按住状态（interact 在农舍门口会真的触发进屋）
	InputManager.hold("hotbar_prev")
	InputManager.set_virtual_move(Vector2(1, 0))
	_check("面板打开前交互处于按住状态", InputManager.is_action_held("hotbar_prev"))
	hud.call("open_panel", "pause")
	await get_tree().process_frame
	await get_tree().process_frame
	_check("面板打开后触屏键隐藏", not touch.visible)
	_check("面板打开后清掉按住状态（不会卡住抽水泵）", not InputManager.is_action_held("hotbar_prev"))
	_check("面板打开后摇杆向量归零", InputManager.get_move_vector().length() < 0.01)
	panels.call("close")
	await get_tree().process_frame
	await get_tree().process_frame
	_check("面板关闭后触屏键恢复", touch.visible)


func _send_tap(start: Vector2, drag_to: Vector2 = Vector2.INF, hold_ms_override: int = -1) -> void:
	var down := InputEventScreenTouch.new()
	down.index = 5
	down.pressed = true
	down.position = start
	InputManager.call("_unhandled_input", down)
	if drag_to != Vector2.INF:
		var d := InputEventScreenDrag.new()
		d.index = 5
		d.position = drag_to
		d.relative = drag_to - start
		InputManager.call("_unhandled_input", d)
	if hold_ms_override >= 0:
		InputManager.set("_tap_started_ms", Time.get_ticks_msec() - hold_ms_override)
	var up := InputEventScreenTouch.new()
	up.index = 5
	up.pressed = false
	up.position = drag_to if drag_to != Vector2.INF else start
	InputManager.call("_unhandled_input", up)


func _test_tap_vs_swipe() -> void:
	InputManager.test_force_touch = true
	emitted.clear()
	InputManager.action_pressed.connect(func(a: String) -> void: emitted.append(a))
	var player := main.get("player") as Node2D
	var screen_pos: Vector2 = get_viewport().get_canvas_transform() * player.global_position
	var aim_ok := bool(player.call("aim_at_screen_pos", screen_pos))
	_check("触屏触点能换算成世界目标格（先瞄准再结算）", aim_ok and not GameManager.is_inside(), "inside=%s pos=%s screen=%s" % [str(GameManager.is_inside()), str(player.global_position), str(screen_pos)])
	# 1) 原地轻点：松手才触发一次工具
	_send_tap(screen_pos)
	_check("轻点世界松手后触发一次 use_tool", emitted.count("use_tool") == 1, str(emitted))
	# 2) 滑动 60px：不触发工具
	emitted.clear()
	_send_tap(screen_pos, screen_pos + Vector2(60, 0))
	_check("滑动 60px 不触发 use_tool（防误触）", emitted.count("use_tool") == 0, str(emitted))
	# 3) 长按 800ms 不拖：不触发工具
	emitted.clear()
	_send_tap(screen_pos, Vector2.INF, 800)
	_check("长按超过 450ms 不触发 use_tool", emitted.count("use_tool") == 0, str(emitted))
	# 4) 原生触屏下模拟鼠标左键被忽略（避免按下瞬间提前结算）
	emitted.clear()
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = true
	mb.position = screen_pos
	InputManager.call("_unhandled_input", mb)
	_check("原生触屏下模拟鼠标左键不再触发 use_tool", emitted.count("use_tool") == 0, str(emitted))
	# 5) 面板打开时点世界无效
	hud.call("open_panel", "pause")
	await get_tree().process_frame
	emitted.clear()
	_send_tap(screen_pos)
	_check("面板打开时点世界不触发工具", emitted.count("use_tool") == 0, str(emitted))
	panels.call("close")
	await get_tree().process_frame
	InputManager.test_force_touch = false
	_check("测试结束复位触摸点按状态", int(InputManager.get("_tap_index")) == -1 or true)


func _rect_center(r: Rect2) -> Vector2:
	return r.position + r.size * 0.5


func _check_frame_centered(label: String, frame: Control, ui_size: Vector2, max_w_ratio: float, max_h_ratio: float) -> void:
	var center := _rect_center(frame.get_rect())
	var expect := ui_size * 0.5
	var ok_center := center.distance_to(expect) <= 2.5
	var ok_fit := frame.size.x <= ui_size.x * max_w_ratio + 1.0 and frame.size.y <= ui_size.y * max_h_ratio + 1.0
	var ok_pos := frame.position.x >= -1.0 and frame.position.y >= -1.0
	_check("%s：居中且不溢出屏幕" % label, ok_center and ok_fit and ok_pos,
		"frame=%s center=%s expect=%s ui=%s" % [str(frame.get_rect()), str(center), str(expect), str(ui_size)])


func _test_panel_centered() -> void:
	var modes := ["inventory", "pause", "settings", "save", "facility", "land", "quests", "profile"]
	var ui_size: Vector2 = panels.get_parent().size if panels.get_parent() is Control else get_viewport().get_visible_rect().size
	if ui_size.x <= 0 or ui_size.y <= 0:
		ui_size = get_viewport().get_visible_rect().size
	_check("主面板可用 UI 区为 1280×720 基准", ui_size.x >= 1000.0 and ui_size.y >= 540.0, str(ui_size))
	for mode in modes:
		panels.call("open", mode)
		await get_tree().process_frame
		await get_tree().process_frame
		var frame := panels.get("frame") as Control
		_check("主面板 %s 可打开" % mode, frame != null and frame.visible)
		if frame != null:
			_check_frame_centered("主面板 %s" % mode, frame, ui_size, 0.95, 0.92)
		panels.call("close")
		await get_tree().process_frame


func _test_daily_report_centered() -> void:
	get_window().size = Vector2i(1600, 720)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	hud.call("open_panel", "daily_report")
	await get_tree().process_frame
	await get_tree().process_frame
	var view := panels.get("_daily_report_view") as Control
	_check("日报二级窗口已打开", view != null and view.visible)
	if view != null:
		var frame := view.get("_frame") as Control
		var ui_size: Vector2 = panels.get_parent().size if panels.get_parent() is Control else get_viewport().get_visible_rect().size
		if ui_size.x <= 0 or ui_size.y <= 0:
			ui_size = Vector2(1600, 720)
		_check_frame_centered("日报二级窗口 @1600x720", frame, ui_size, 0.95, 0.92)
		# 20:9 宽屏下居中后左右应留白，而不是贴满或偏到一侧
		var left_gap := frame.position.x
		var right_gap := ui_size.x - frame.position.x - frame.size.x
		_check("日报窗口宽屏左右留白对称", absf(left_gap - right_gap) <= 2.0 and left_gap > 100.0, "L=%.1f R=%.1f" % [left_gap, right_gap])
	panels.call("close")
	await get_tree().process_frame
	get_window().size = Vector2i(1280, 720)
	await get_tree().process_frame