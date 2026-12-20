extends Node
## 回归：切图后非活动地图的碰撞体必须整体关掉，
## 否则农场隐藏的树石/建筑会在村镇里变成看不见的"空气墙"。
## 运行：godot --headless --path . res://tests/test_world_collision.tscn

var passed := 0
var failed := 0
var main: Node


func _ready() -> void:
	print("======== 跨地图碰撞隔离测试 ========")
	TimeManager.day_index = 2
	TimeManager.total_minutes = 9 * 60
	main = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame

	var farm: Node = main.get("world")
	_check("农场地图已加载", farm != null)
	var farm_layers := _count_bodies(farm)

	# 确保村镇地图存在，再切过去
	main.call("_ensure_map", "alderbrook_town")
	main.call("_activate_map", "alderbrook_town")
	await get_tree().process_frame
	var town: Node = main.get("town_world")
	_check("村镇地图已加载", town != null)
	_check("农场的碰撞体全部关闭", _count_bodies(farm) == 0, "剩余 %d" % _count_bodies(farm))
	_check("村镇的碰撞体保持开启", _count_bodies(town) > 0, "数量 %d" % _count_bodies(town))

	# 切回农场：农场碰撞恢复、村镇碰撞关闭
	main.call("_activate_map", "central_farm")
	await get_tree().process_frame
	_check("回农场后碰撞恢复", _count_bodies(farm) == farm_layers, "%d/%d" % [_count_bodies(farm), farm_layers])
	_check("离开后村镇碰撞关闭", _count_bodies(town) == 0, "剩余 %d" % _count_bodies(town))

	# 再切一次，确认恢复值不是被 0 覆盖成 0
	main.call("_activate_map", "alderbrook_town")
	await get_tree().process_frame
	main.call("_activate_map", "central_farm")
	await get_tree().process_frame
	_check("反复切换后农场碰撞仍是原值", _count_bodies(farm) == farm_layers, "%d/%d" % [_count_bodies(farm), farm_layers])

	print("---- 结果：通过 %d，失败 %d ----" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _count_bodies(root: Node) -> int:
	var n := 0
	if root == null or not is_instance_valid(root):
		return 0
	if root is CollisionObject2D and (root as CollisionObject2D).collision_layer != 0:
		n += 1
	for child in root.get_children():
		n += _count_bodies(child)
	return n


func _check(what: String, ok: bool, detail: String = "") -> void:
	if ok:
		passed += 1
		print("  [PASS] ", what)
	else:
		failed += 1
		print("  [FAIL] ", what, "  ", detail)
