extends Node
## 果园告示牌 + 时间停表修复
## 牌子是果园唯一的"这里有东西"的视觉提示，也是玩家第一次进果园的入口；
## 时间那一组断言对应"演示档停在早上六点不动"的线上问题。

var passed := 0
var failed := 0
var main: Node


func _ready() -> void:
	print("======== 果园告示牌 ========")
	main = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame

	await _test_sign_def()
	await _test_sign_on_purchase()
	await _test_sign_opens_panel()
	await _test_legacy_backfill()
	await _test_time_not_stuck()
	_finish()


func _finish() -> void:
	print("======== 果园告示牌通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit()


func _check(name: String, ok: bool, extra: String = "") -> void:
	if ok:
		passed += 1
		print("  [PASS] %s" % name)
	else:
		failed += 1
		print("  [FAIL] %s %s" % [name, extra])


func _panels() -> Control:
	var hud: Node = main.get("hud")
	if hud == null:
		return null
	return hud.get("panels") as Control


func _sign_instances() -> Array:
	var out: Array = []
	for inst in BuildingManager.instances:
		if String(inst.definition_id) == "orchard_sign":
			out.append(inst)
	return out


# ---------------------------------------------------------------- 定义
func _test_sign_def() -> void:
	_check("建筑表里有果园告示牌", BuildingManager.has_def("orchard_sign"))
	_check("告示牌的交互是打开果园", String(BuildingManager.defs["orchard_sign"].get("interact", "")) == "open_orchard")
	_check("告示牌是 1×1", BuildingManager.size_of("orchard_sign") == Vector2i(1, 1))
	_check("告示牌贴图存在", FileAccess.file_exists("res://art/building_orchard_sign.png"))
	_check("告示牌不默认摆在地图上", _sign_instances().is_empty())


# ---------------------------------------------------------------- 买地立牌
func _test_sign_on_purchase() -> void:
	EconomyManager.money = 990000
	RegionManager.unlock("hills")
	var r: Dictionary = LandService.buy_parcel("parcel_east_b")
	_check("东岸 B 可以买下来", bool(r.get("ok", false)), str(r.get("reason", "")))
	var signs := _sign_instances()
	_check("买下果园后自动立起一块告示牌", signs.size() == 1, "signs=%d" % signs.size())

	var plot: Rect2i = LandService.parcel("parcel_east_b").get("rect", Rect2i())
	if signs.size() == 1:
		var cell: Vector2i = signs[0].cell
		_check("告示牌在地块外侧，不占可栽格", not plot.has_point(cell), "cell=%s" % str(cell))
		_check("告示牌紧贴果园地头", absi(cell.x - plot.position.x) <= 3 and absi(cell.y - plot.position.y) <= 3)

	# 重复走一遍立牌流程不该叠第二块
	LandService._raise_orchard_sign(LandService.parcel("parcel_east_b"))
	_check("重复立牌不会叠出第二块", _sign_instances().size() == 1, "signs=%d" % _sign_instances().size())

	# 农田地块不立牌
	RegionManager.unlock("hills")
	LandService.buy_parcel("parcel_east_c")
	_check("农田地块不立告示牌", _sign_instances().size() == 1, "signs=%d" % _sign_instances().size())


# ---------------------------------------------------------------- 靠近自动开面板
func _test_sign_opens_panel() -> void:
	var panels: Control = _panels()
	var player: Node2D = main.get("player")
	if panels == null or player == null:
		_check("面板与玩家可用", false)
		return
	panels.call("close")
	await get_tree().process_frame

	var signs := _sign_instances()
	if signs.is_empty():
		_check("有牌子可以靠近", false)
		return
	var cell: Vector2i = signs[0].cell
	# 站在牌子正下方半格处（在 46px 判定内）
	player.global_position = WorldManager.cell_to_world(cell) + Vector2(WorldManager.TILE * 0.5, WorldManager.TILE * 0.9)
	for i in 5:
		await get_tree().physics_frame
	_check("走到告示牌跟前会自动弹出果园面板", bool(panels.get("visible")), "")
	_check("弹的是果园面板", String(panels.get("mode")) == "orchard", String(panels.get("mode")))

	panels.call("close")
	await get_tree().process_frame
	_check("关掉面板后界面计数归零", GameManager.ui_open_count == 0, "count=%d" % GameManager.ui_open_count)

	# 走远再回来还能再弹
	player.global_position = WorldManager.cell_to_world(Vector2i(10, 12))
	for i in 5:
		await get_tree().physics_frame
	_check("走远后不再重复弹窗", not bool(panels.get("visible")))
	player.global_position = WorldManager.cell_to_world(cell) + Vector2(WorldManager.TILE * 0.5, WorldManager.TILE * 0.9)
	for i in 5:
		await get_tree().physics_frame
	_check("再走回来会再次弹出", bool(panels.get("visible")))
	panels.call("close")
	await get_tree().process_frame


# ---------------------------------------------------------------- 老档补牌
func _test_legacy_backfill() -> void:
	# 模拟"1.9.1 之前就买下果园、地块上没有牌子"的老档
	for inst in _sign_instances():
		BuildingManager.remove_facility(inst.instance_id)
	_check("模拟老档：果园没有告示牌", _sign_instances().is_empty())
	var added: int = LandService.ensure_orchard_signs()
	_check("读档时给老档补上告示牌", added == 1 and _sign_instances().size() == 1,
		"added=%d signs=%d" % [added, _sign_instances().size()])
	var again: int = LandService.ensure_orchard_signs()
	_check("已有牌子不会重复补", again == 0 and _sign_instances().size() == 1,
		"again=%d signs=%d" % [again, _sign_instances().size()])


# ---------------------------------------------------------------- 时间不该停
func _test_time_not_stuck() -> void:
	var panels := _panels()

	# 1) 后台恢复：只发焦点事件的机型也必须解除挂起
	TimeManager.set_suspended(true)
	main.call("resume_from_background")
	_check("回前台后时间解除挂起", not TimeManager.suspended)

	# 2) 界面计数泄漏：计数 > 0 但面板不可见时自愈
	panels.call("close")
	GameManager.ui_open_count = 3
	await get_tree().process_frame
	await get_tree().process_frame
	_check("界面计数泄漏会被自动归零", GameManager.ui_open_count == 0, "count=%d" % GameManager.ui_open_count)
	_check("泄漏修好后不再阻挡玩家操作", GameManager.can_player_act())

	# 3) 真推进：放开手让时间走一段
	TimeManager.set_speed(1)
	var before := TimeManager.total_minutes
	for i in 240:
		await get_tree().process_frame
	_check("时间会推进", TimeManager.total_minutes > before,
		"%d → %d" % [before, TimeManager.total_minutes])

	# 4) 暂停档只是暂停，不是永久停表：切回 1x 又能走
	TimeManager.set_speed(0)
	var hold := TimeManager.total_minutes
	for i in 60:
		await get_tree().process_frame
	_check("暂停档下时间确实不动", TimeManager.total_minutes == hold)
	TimeManager.set_speed(1)
	for i in 180:
		await get_tree().process_frame
	_check("从暂停档切回 1x 后时间继续走", TimeManager.total_minutes > hold,
		"%d → %d" % [hold, TimeManager.total_minutes])
