extends Node
## KX-10 房间舒适度测试
## 覆盖：单件折算、品质倍率、累加与封顶、档位边界、摆家具记成色、老档兼容、
##      睡觉按卧室舒适度给当天精力上限、空房间行为与旧版一致。
## 运行：godot --headless --path <project> res://tests/test_room_comfort.tscn

var passed := 0
var failed := 0
var lines: Array = []

const ROOM := "house"


func _ready() -> void:
	print("======== 沃野纪事 房间舒适度测试（KX-10）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_empty()
	_test_single()
	_test_accumulate()
	_test_tiers()
	_test_place_records_quality()
	_test_sleep_bonus()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 房间舒适度通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	RoomStateManager.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	VitalityManager.reset_new_game()


func _add(item_id: String, quality: String) -> void:
	(RoomStateManager.ensure_room(ROOM)["furniture"] as Array).append(
		{"item": item_id, "cell": [1, 1], "rot": 0, "quality": quality})


# ---------------------------------------------------------------- R1 空房间
func _test_empty() -> void:
	print("[R1] 空房间")
	_fresh()
	var c: Dictionary = RoomStateManager.comfort(ROOM)
	_check("空房间舒适度 0", int(c.get("score", -1)) == 0, str(c))
	_check("空房间档位是简陋", String(c.get("tier", "")) == "简陋", String(c.get("tier", "")))
	_check("空房间不给精力加成", int(c.get("bonus", -1)) == 0, str(c))
	_check("空房间文案说明还空着", RoomStateManager.comfort_text(ROOM).contains("空着"),
		RoomStateManager.comfort_text(ROOM))


# ---------------------------------------------------------------- R2 单件与倍率
func _test_single() -> void:
	print("[R2] 单件折算与品质倍率")
	_fresh()
	# 木凳 60 价 → 基础 1 分
	_check("木凳普通档 = 1 分",
		is_equal_approx(RoomStateManager.furniture_comfort("furniture_stool", "common"), 1.0),
		str(RoomStateManager.furniture_comfort("furniture_stool", "common")))
	_check("木凳完美档 = 1.5 分",
		is_equal_approx(RoomStateManager.furniture_comfort("furniture_stool", "perfect"), 1.5),
		str(RoomStateManager.furniture_comfort("furniture_stool", "perfect")))
	_check("未定级与普通同分",
		is_equal_approx(RoomStateManager.furniture_comfort("furniture_stool", "UNKNOWN"),
			RoomStateManager.furniture_comfort("furniture_stool", "common")))
	# 木床 460 → 基础 8 分
	_check("木床基础 8 分",
		is_equal_approx(RoomStateManager.furniture_comfort("furniture_bed", "common"), 8.0),
		str(RoomStateManager.furniture_comfort("furniture_bed", "common")))
	_check("品质越高越舒服（床）",
		RoomStateManager.furniture_comfort("furniture_bed", "perfect")
		> RoomStateManager.furniture_comfort("furniture_bed", "common"))


# ---------------------------------------------------------------- R3 累加与封顶
func _test_accumulate() -> void:
	print("[R3] 累加与封顶")
	_fresh()
	_add("furniture_bed", "common")       # 8
	_add("furniture_sofa", "common")      # 7（420/60=7）
	_check("两件家具分数相加", int(RoomStateManager.comfort(ROOM).get("score", 0)) == 15,
		str(RoomStateManager.comfort(ROOM)))
	_fresh()
	for i in 20:
		_add("furniture_bed", "perfect")   # 8×1.5=12，20 件 = 240
	_check("分数封顶 100", int(RoomStateManager.comfort(ROOM).get("score", 0)) == 100,
		str(RoomStateManager.comfort(ROOM).get("score", 0)))
	_check("家具件数照实统计", int(RoomStateManager.comfort(ROOM).get("count", 0)) == 20,
		str(RoomStateManager.comfort(ROOM).get("count", 0)))


# ---------------------------------------------------------------- R4 档位边界
func _test_tiers() -> void:
	print("[R4] 档位边界与精力加成")
	var cases := [
		[0, "简陋", 0],
		[19, "简陋", 0],
		[20, "朴素", 0],
		[44, "朴素", 0],
		[45, "舒适", 5],
		[69, "舒适", 5],
		[70, "雅致", 10],
		[89, "雅致", 10],
		[90, "考究", 15],
		[100, "考究", 15],
	]
	for c in cases:
		var score := int(c[0])
		var tier := ""
		var bonus := -1
		for t in RoomStateManager.COMFORT_TIERS:
			if score >= int((t as Dictionary).get("min", 0)):
				tier = String((t as Dictionary).get("label", ""))
				bonus = int((t as Dictionary).get("bonus", 0))
				break
		_check("%d 分 → %s（+%d）" % [score, String(c[1]), int(c[2])],
			tier == String(c[1]) and bonus == int(c[2]), "%s / %d" % [tier, bonus])


# ---------------------------------------------------------------- R5 摆放记成色
func _test_place_records_quality() -> void:
	print("[R5] 摆家具时记下成色")
	_fresh()
	InventoryManager.add_batch_to("bag", "furniture_stool", 2, 0, "test", "perfect")
	var r: Dictionary = RoomStateManager.place_near_player(ROOM, "furniture_stool")
	_check("摆放成功", bool(r.get("ok", false)), str(r))
	var list: Array = RoomStateManager.ensure_room(ROOM).get("furniture", [])
	_check("房间里有了一件家具", list.size() == 1, str(list.size()))
	_check("家具记下完美成色",
		String((list[0] as Dictionary).get("quality", "")) == "perfect",
		str(list[0]))
	_check("舒适度按完美折算（1 件木凳 → 2 分）",
		int(RoomStateManager.comfort(ROOM).get("score", 0)) == 2,
		str(RoomStateManager.comfort(ROOM).get("score", 0)))
	# 老档家具没有 quality 字段
	_fresh()
	(RoomStateManager.ensure_room(ROOM)["furniture"] as Array).append({"item": "furniture_bed", "cell": [2, 2], "rot": 0})
	(RoomStateManager.ensure_room(ROOM)["furniture"] as Array).append("脏条目")
	_check("脏档条目被跳过而不是让读取崩掉",
		int(RoomStateManager.comfort(ROOM).get("score", 0)) == 8 and int(RoomStateManager.comfort(ROOM).get("count", 0)) == 2,
		str(RoomStateManager.comfort(ROOM)))
	_check("老档家具按未定级读，分数不退化为 0",
		int(RoomStateManager.comfort(ROOM).get("score", 0)) == 8,
		str(RoomStateManager.comfort(ROOM).get("score", 0)))


# ---------------------------------------------------------------- R6 睡觉加成
func _test_sleep_bonus() -> void:
	print("[R6] 睡觉按卧室舒适度给上限")
	_fresh()
	VitalityManager.energy = 10.0
	VitalityManager.sleep_reset()
	_check("空房间睡醒上限不变", VitalityManager.max_energy() == int(VitalityManager.BASE_MAX),
		str(VitalityManager.max_energy()))
	_check("睡醒精力回满", is_equal_approx(VitalityManager.energy, float(VitalityManager.max_energy())),
		str(VitalityManager.energy))
	# 布置到「雅致」（>=70）
	for i in 6:
		_add("furniture_bed", "perfect")   # 12 × 6 = 72
	_check("卧室达到雅致", String(RoomStateManager.comfort(ROOM).get("tier", "")) == "雅致",
		String(RoomStateManager.comfort(ROOM).get("tier", "")))
	VitalityManager.sleep_reset()
	_check("睡醒当天上限 +10", VitalityManager.max_energy() == int(VitalityManager.BASE_MAX) + 10,
		str(VitalityManager.max_energy()))
	_check("回满到新上限", is_equal_approx(VitalityManager.energy, float(VitalityManager.max_energy())),
		"%s / %d" % [str(VitalityManager.energy), VitalityManager.max_energy()])
	# 全家共餐仍能在此基础上叠加，但不越 20
	VitalityManager.max_bonus = 20
	VitalityManager.sleep_reset()
	_check("加成不会超过 20", VitalityManager.max_energy() <= int(VitalityManager.BASE_MAX) + 20,
		str(VitalityManager.max_energy()))
