extends Node
## 园务管理（v1.48.0）
## 覆盖：五动作定义与季节窗口、每株每年一次、麦麸消耗、熏烟温控、
##      成色评分表（架面/土壤/园务/霜冻/连雨/时机/授粉）、霜冻减产的量、
##      越冬埋土对来年萌芽速度的影响、存档往返。
## 运行：godot --headless --path <project> res://tests/test_vineyard_care.tscn

var passed := 0
var failed := 0
var lines: Array = []
var parcel_id := "parcel_east_d"


func _ready() -> void:
	print("======== 沃野纪事 葡萄园园务测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_defs()
	_test_season_window()
	_test_once_per_year()
	_test_items()
	_test_score_care()
	_test_frost()
	_test_rain_rot()
	_test_winter_bury()
	_test_save()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 葡萄园园务通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	PlayerProfileStore.reset_profile()
	ReputationManager.reset_for_new_game()
	VineyardManager.reset_new_game()
	LandService.reset_new_game()
	if BuildingManager.has_method("reset_new_game"):
		BuildingManager.reset_new_game()
	TimeManager.season = 0
	TimeManager.day_index = 0
	EconomyManager.money = 50000
	if WeatherManager != null:
		WeatherManager.weather = 0
		WeatherManager.base_temp = 18.0


func _plant_ready(vid: String = "grape_white_early") -> Vector2i:
	_fresh()
	LandService.buy_parcel(parcel_id)
	var c := _first_cell()
	VineyardManager.plant(c, vid)
	TimeManager.day_index = int(VineyardManager.plant_at(c).get("day", 0)) + 40
	return c


func _first_cell() -> Vector2i:
	var p := LandService.parcel(parcel_id)
	var rect: Rect2i = p.get("rect", Rect2i())
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var c := Vector2i(x, y)
			if not VineyardManager.is_blocked(c):
				return c
	return rect.position


func _test_defs() -> void:
	_fresh()
	var acts := VineyardManager.care_actions()
	_check("园务动作 5 个", acts.size() == 5, str(acts.size()))
	var ids: Array = []
	for raw in acts:
		ids.append(String((raw as Dictionary).get("id", "")))
	for want in ["prune", "thin", "leaf", "smoke", "bury"]:
		_check("有 %s" % want, ids.has(want), str(ids))
	_check("修剪 +3 分", int(VineyardManager.care_def("prune").get("score", 0)) == 3)
	_check("疏果 +3 分", int(VineyardManager.care_def("thin").get("score", 0)) == 3)
	_check("除叶 +3 分", int(VineyardManager.care_def("leaf").get("score", 0)) == 3)
	_check("熏烟 +2 分", int(VineyardManager.care_def("smoke").get("score", 0)) == 2)
	_check("园务分封顶 9", int(VineyardManager.care_rule().get("score_cap", 0)) == 9)


func _test_season_window() -> void:
	var c := _plant_ready()
	TimeManager.season = 1
	var r1 := VineyardManager.care_available(c, "prune")
	_check("夏季不能修剪", not bool(r1.get("ok", true)), String(r1.get("reason", "")))
	var r2 := VineyardManager.care_available(c, "thin")
	_check("夏季能疏果", bool(r2.get("ok", false)), String(r2.get("reason", "")))
	TimeManager.season = 0
	var r3 := VineyardManager.care_available(c, "thin")
	_check("春季不能疏果", not bool(r3.get("ok", true)), String(r3.get("reason", "")))
	var r4 := VineyardManager.care_available(c, "prune")
	_check("春季能修剪", bool(r4.get("ok", false)), String(r4.get("reason", "")))
	TimeManager.season = 3
	var r5 := VineyardManager.care_available(c, "bury")
	_check("冬季能埋土", bool(r5.get("ok", false)) or String(r5.get("reason", "")).contains("麸"), String(r5.get("reason", "")))


func _test_once_per_year() -> void:
	var c := _plant_ready()
	TimeManager.season = 0
	var r1 := VineyardManager.apply_care(c, "prune")
	_check("第一次修剪成功", bool(r1.get("ok", false)), String(r1.get("message", "")))
	_check("修剪已记录", VineyardManager.care_done(c, "prune"))
	var r2 := VineyardManager.apply_care(c, "prune")
	_check("同年不能重复修剪", not bool(r2.get("ok", true)), String(r2.get("message", "")))
	var r3 := VineyardManager.apply_care(Vector2i(c.x + 5, c.y + 5), "prune")
	_check("空格上没有园务", not bool(r3.get("ok", true)))


func _test_items() -> void:
	var c := _plant_ready()
	TimeManager.season = 2
	if WeatherManager != null:
		WeatherManager.base_temp = 0.0
	var no_item := VineyardManager.apply_care(c, "smoke")
	_check("没麦麸熏不了烟", not bool(no_item.get("ok", true)), String(no_item.get("message", "")))
	InventoryManager.add_item("bran", 3)
	var ok := VineyardManager.apply_care(c, "smoke")
	_check("有麦麸能熏烟", bool(ok.get("ok", false)), String(ok.get("message", "")))
	_check("麦麸扣了 1 份", InventoryManager.count_in("bag", "bran") == 2, str(InventoryManager.count_in("bag", "bran")))
	if WeatherManager != null:
		WeatherManager.base_temp = 20.0
	var warm := VineyardManager.apply_care(c, "smoke")
	_check("天不冷时熏烟无意义", not bool(warm.get("ok", true)), String(warm.get("message", "")))


func _test_score_care() -> void:
	var c := _plant_ready()
	TimeManager.season = 0
	var before := VineyardManager.score_breakdown(c, "normal")
	_check("未做园务时 care 分为 0", int((before.get("parts", {}) as Dictionary).get("care", -1)) == 0)
	VineyardManager.apply_care(c, "prune")
	var s1 := VineyardManager.score_breakdown(c, "normal")
	_check("修剪后 care 分 +3", int((s1.get("parts", {}) as Dictionary).get("care", 0)) == 3)
	TimeManager.season = 1
	VineyardManager.apply_care(c, "thin")
	VineyardManager.apply_care(c, "leaf")
	var s2 := VineyardManager.score_breakdown(c, "normal")
	_check("三动作齐时 care 分为 9", int((s2.get("parts", {}) as Dictionary).get("care", 0)) == 9, str(s2.get("parts", {})))
	_check("care 分把总分抬高了 9", int(s2.get("score", 0)) - int(before.get("score", 0)) == 9)
	_check("评分表含 weather/soil/frost/rot 四项", (s2.get("parts", {}) as Dictionary).has("weather")
		and (s2.get("parts", {}) as Dictionary).has("soil")
		and (s2.get("parts", {}) as Dictionary).has("frost")
		and (s2.get("parts", {}) as Dictionary).has("rot"))


func _test_frost() -> void:
	var c := _plant_ready()
	if WeatherManager != null:
		WeatherManager.base_temp = -3.0
	VineyardManager._on_day(TimeManager.day_index)
	var p := VineyardManager.plant_at(c)
	_check("霜夜记到这一株上", bool(p.get("frosted", false)))
	_check("霜夜计数 +1", int(VineyardManager.stats.get("frost_nights", 0)) == 1)
	var sc := VineyardManager.score_breakdown(c, "normal")
	_check("霜冻糖度 +6", int((sc.get("parts", {}) as Dictionary).get("frost", 0)) == 6, str(sc.get("parts", {})))
	# 熏过烟的那天不算冻伤
	var c2 := Vector2i(c.x + 4, c.y)
	VineyardManager.plant(c2, "grape_white_early")
	InventoryManager.add_item("bran", 2)
	VineyardManager.apply_care(c2, "smoke")
	VineyardManager._on_day(TimeManager.day_index)
	_check("熏过烟的株不算冻伤", not bool(VineyardManager.plant_at(c2).get("frosted", false)))


func _test_rain_rot() -> void:
	var c := _plant_ready()
	var sc0 := VineyardManager.score_breakdown(c, "normal")
	_check("不连雨时 rot 为 0", int((sc0.get("parts", {}) as Dictionary).get("rot", 0)) == 0)
	VineyardManager.stats["rain_streak"] = 4
	var sc1 := VineyardManager.score_breakdown(c, "normal")
	_check("连雨四天扣 4 分", int((sc1.get("parts", {}) as Dictionary).get("rot", 0)) == -4)
	_check("连雨让总分降 4", int(sc0.get("score", 0)) - int(sc1.get("score", 0)) == 4)
	VineyardManager.stats["rain_streak"] = 0


func _test_winter_bury() -> void:
	var c := _plant_ready()
	# 先收一次，这一株才进入「越冬」流程
	TimeManager.season = 2
	VineyardManager.harvest(c, "normal")
	TimeManager.season = 3
	InventoryManager.add_item("bran", 4)
	var bran_before := InventoryManager.count_in("bag", "bran") + InventoryManager.count_in("warehouse", "bran")
	var b := VineyardManager.apply_care(c, "bury")
	_check("冬季埋土成功", bool(b.get("ok", false)), String(b.get("message", "")))
	var bran_after := InventoryManager.count_in("bag", "bran") + InventoryManager.count_in("warehouse", "bran")
	_check("埋土扣了 2 份麦麸", bran_before - bran_after == 2, "%d→%d" % [bran_before, bran_after])
	# 从冬跨到春，触发越冬结算
	VineyardManager.stats["last_season"] = 3
	TimeManager.season = 0
	VineyardManager._on_day(TimeManager.day_index + 1)
	var p := VineyardManager.plant_at(c)
	_check("越冬后可再生长", int(p.get("harvests", 0)) == 0)
	_check("埋土后生长系数 0.9", is_equal_approx(float(p.get("grow_mult", 1.0)), 0.9), str(p.get("grow_mult", -1)))
	_check("新年份 +1", int(p.get("year", 0)) == 1, str(p.get("year", -1)))
	_check("越冬后天数按 0.9 折算", VineyardManager.days_to_ready(c) == 22, str(VineyardManager.days_to_ready(c)))
	# 没埋土的株慢三成
	var c2 := Vector2i(c.x + 3, c.y)
	TimeManager.season = 0
	VineyardManager.plant(c2, "grape_white_early")
	TimeManager.day_index += 40
	TimeManager.season = 2
	VineyardManager.harvest(c2, "normal")
	VineyardManager.stats["last_season"] = 3
	TimeManager.season = 0
	VineyardManager._on_day(TimeManager.day_index + 1)
	var p2 := VineyardManager.plant_at(c2)
	_check("没埋土生长系数 1.3", is_equal_approx(float(p2.get("grow_mult", 1.0)), 1.3), str(p2.get("grow_mult", -1)))
	_check("没埋土要 31 天", VineyardManager.days_to_ready(c2) == 31, str(VineyardManager.days_to_ready(c2)))


func _test_save() -> void:
	var c := _plant_ready()
	TimeManager.season = 0
	VineyardManager.apply_care(c, "prune")
	VineyardManager.stats["rain_streak"] = 2
	var data := VineyardManager.serialize()
	_check("存档块版本 2", int(data.get("version", 0)) == 2)
	_check("存档含 care", (data.get("care", {}) as Dictionary).has("%d,%d" % [c.x, c.y]))
	_check("存档含 stats", (data.get("stats", {}) as Dictionary).has("rain_streak"))
	VineyardManager.reset_new_game()
	_check("重置后 care 清空", VineyardManager.care.is_empty())
	VineyardManager.deserialize(data)
	_check("读档恢复园务记录", VineyardManager.care_done(c, "prune"))
	_check("读档恢复连雨计数", int(VineyardManager.stats.get("rain_streak", 0)) == 2)
	var sc := VineyardManager.score_breakdown(c, "normal")
	_check("读档后 care 分仍是 3", int((sc.get("parts", {}) as Dictionary).get("care", 0)) == 3)