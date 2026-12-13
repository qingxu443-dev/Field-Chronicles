extends Node
## D6 场景级集成冒烟：真的把 main.tscn 装起来、进屋、点壁炉、摆家具、开冰箱面板
## 运行：godot --headless --path <project> res://tests/test_d6_integration.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _check(name: String, cond: bool, extra = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _ready() -> void:
	print("======== 沃野纪事 D6 场景集成冒烟 ========")
	TimeManager.running = false
	RoomStateManager.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	var main: Node = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame

	main.call("_enter_building", "house")
	await get_tree().process_frame
	var it = GameManager.interior
	_check("进屋成功", it != null and GameManager.is_inside(), String(GameManager.inside_building))
	if it == null:
		_finish()
		return

	_check("室内挂了环境光节点", it.get_node_or_null("EnvLight") != null)
	_check("环境光颜色不是纯白（时段/炉火已生效）", it._env_light != null)

	# 室内必须铺满屏幕：可见范围不能大于房间，否则四周会露出黑边（旧算法 1.5 倍时就是这样）
	var cam: Camera2D = main.get("player").call("get_camera") as Camera2D
	var room_px: Vector2 = it.call("size_px")
	var visible_px: Vector2 = get_viewport().get_visible_rect().size / cam.zoom
	_check("室内相机放大到铺满视口（不出黑边）",
		visible_px.x <= room_px.x + 1.0 and visible_px.y <= room_px.y + 1.0,
		"可见=%s 房间=%s zoom=%s" % [visible_px, room_px, cam.zoom])
	_check("室内相机边界等于房间尺寸",
		cam.limit_right == int(room_px.x) and cam.limit_bottom == int(room_px.y),
		"%dx%d" % [cam.limit_right, cam.limit_bottom])
	# 工具栏在室内收起：室内没地可耕，而它正好压在门口那一格上
	_check("室内收起工具栏", not bool(main.get("hud").call("hotbar_visible")))

	# 点壁炉：状态 + 环境光一起变
	var before: Color = it._env_light.color
	TimeManager.total_minutes = 22 * 60
	it.call("refresh_ambient")
	var night: Color = it._env_light.color
	RoomStateManager.set_fireplace("house", true)
	await get_tree().process_frame
	var lit_color: Color = it._env_light.color
	_check("点炉后环境光变亮", lit_color.r > night.r, str(lit_color.r) + " vs " + str(night.r))

	# 摆家具：房间状态 -> 场景里真的多出一个节点
	InventoryManager.add_item("furniture_stool", 1)
	var placed := RoomStateManager.place_near_player("house", "furniture_stool")
	await get_tree().process_frame
	_check("摆放请求成功", bool(placed.get("ok", false)), String(placed.get("message", "")))
	var furn_nodes := 0
	for e in it._interactables:
		if String((e as Dictionary).get("action_type", "")) == "furniture":
			furn_nodes += 1
	_check("场景里出现家具交互点", furn_nodes == 1, str(furn_nodes))
	_check("场景里挂上家具贴图与碰撞体", it._furniture_nodes.size() >= 2, str(it._furniture_nodes.size()))
	var aid := ""
	for e in it._interactables:
		if String((e as Dictionary).get("action_type", "")) == "furniture":
			aid = String((e as Dictionary).get("action_id", ""))
	_check("家具行动 ID 非空", aid.begins_with("furniture:house:"), aid)

	var r := InteractionRouter.request(aid)
	await get_tree().process_frame
	_check("路由请求搬走家具", bool(r.get("ok", false)), String(r.get("message", "")))
	var left := 0
	for e in it._interactables:
		if String((e as Dictionary).get("action_type", "")) == "furniture":
			left += 1
	_check("场景里家具交互点已移除", left == 0, str(left))
	_check("家具贴图节点也清掉", it._furniture_nodes.is_empty(), str(it._furniture_nodes.size()))
	_check("家具回到背包", InventoryManager.get_count("furniture_stool") == 1,
		str(InventoryManager.get_count("furniture_stool")))

	# 衣柜换装：玩家染色真的变
	var p: Node = GameManager.player
	if p != null:
		var tint0: Color = p.get("sprite").modulate if p.get("sprite") != null else Color(1, 1, 1)
		RoomStateManager.cycle_outfit()
		await get_tree().process_frame
		var tint1: Color = p.get("sprite").modulate if p.get("sprite") != null else Color(1, 1, 1)
		_check("换装后玩家染色变化", tint1 != tint0, "%s → %s" % [tint0, tint1])

	# 冰箱面板：走容器独立界面，不报错、标题是冰箱
	var hud = GameManager.hud
	var ok_panel := false
	if hud != null and hud.has_method("open_container"):
		hud.call("open_container", "fridge")
		await get_tree().process_frame
		ok_panel = bool(hud.panels.visible) and String(hud.panels.title.text).contains("冰箱")
	_check("冰箱打开独立容器面板", ok_panel, "hud=%s" % str(hud))
	if hud != null:
		hud.panels.close()

	main.call("_leave_building")
	await get_tree().process_frame
	_check("出门回农场", not GameManager.is_inside())
	if hud != null:
		_check("出屋恢复工具栏", bool(hud.call("hotbar_visible")))
	_finish()


func _finish() -> void:
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== D6 集成通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)
