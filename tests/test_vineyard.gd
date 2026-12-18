extends Node
## 葡萄园地基（v1.47.0）
## 覆盖：葡萄园用途与地块、立架消耗与去重、栽种季节校验、生长与成熟、
##      成色评分（架面/天气/采收时机/蜂箱）、采收写批次成色、产量区间、存档往返。
## 运行：godot --headless --path <project> res://tests/test_vineyard.tscn

var passed := 0
var failed := 0
var lines: Array = []
var parcel_id := "parcel_east_d"


func _ready() -> void:
	print("======== 沃野纪事 葡萄园测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_defs()
	_test_parcel()
	_test_trellis()
	_test_plant()
	_test_growth()
	_test_score()
	_test_harvest()
	_test_save()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 葡萄园通过 %d / 失败 %d ========" % [passed, failed])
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
	BuildingManager.reset_new_game() if BuildingManager.has_method("reset_new_game") else null


func _buy_parcel() -> void:
	EconomyManager.money = 50000
	var r := LandService.buy_parcel(parcel_id)
	_check("买下葡萄园地块", bool(r.get("ok", false)), String(r.get("code", "")))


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
	_check("品种数量为 3", VineyardManager.variety_ids().size() == 3, str(VineyardManager.variety_ids()))
	var white := VineyardManager.variety_def("grape_white_early")
	_check("白羽定义齐全", String(white.get("name", "")) != "" and int(white.get("grow_days", 0)) == 24)
	var red := VineyardManager.variety_def("grape_red_late")
	_check("赤岩基准分高于白羽", int(red.get("base_score", 0)) > int(white.get("base_score", 0)))
	var ice := VineyardManager.variety_def("grape_ice")
	_check("霜挂产量低于赤岩", int((ice.get("yield", [0, 0]) as Array)[1]) < int((red.get("yield", [0, 0]) as Array)[1]))
	_check("架面配置存在", int(VineyardManager.trellis_cfg().get("gold", 0)) > 0)
	_check("采收模式为 3 种", VineyardManager.harvest_modes().size() == 3)


func _test_parcel() -> void:
	_fresh()
	var p := LandService.parcel(parcel_id)
	_check("葡萄园地块存在", not p.is_empty())
	_check("地块用途为 vineyard", String(p.get("use", "")) == "vineyard")
	var rect: Rect2i = p.get("rect", Rect2i())
	_check("地块尺寸 12×8", rect.size == Vector2i(12, 8), str(rect.size))
	_check("未买时不能立架", not bool(VineyardManager.build_trellis(_first_cell()).get("ok", true)))
	_buy_parcel()
	var p2 := LandService.parcel(parcel_id)
	_check("买下后归属为已拥有", bool(p2.get("owned", false)))
	_check("买下后允许葡萄园", VineyardManager.parcel_allows_vineyard(_first_cell()))
	_check("农田格不算葡萄园", not VineyardManager.parcel_allows_vineyard(Vector2i(12, 12)))


func _test_trellis() -> void:
	_fresh()
	_buy_parcel()
	var c := _first_cell()
	InventoryManager.add_item("timber", 4)
	var r := VineyardManager.build_trellis(c)
	_check("立架成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("架面已登记", VineyardManager.has_trellis(c))
	_check("木料扣了 2 份", InventoryManager.count_in("bag", "timber") == 2, str(InventoryManager.count_in("bag", "timber")))
	var r2 := VineyardManager.build_trellis(c)
	_check("同格不能重复立架", not bool(r2.get("ok", true)))
	InventoryManager.remove_from("bag", "timber", 2)
	var r3 := VineyardManager.build_trellis(Vector2i(c.x + 1, c.y))
	_check("没木料时立架失败", not bool(r3.get("ok", true)), String(r3.get("message", "")))


func _test_plant() -> void:
	_fresh()
	_buy_parcel()
	var c := _first_cell()
	TimeManager.season = 0
	EconomyManager.money = 50000
	var ok := VineyardManager.plant(c, "grape_white_early")
	_check("春季能栽白羽", bool(ok.get("ok", false)), String(ok.get("message", "")))
	_check("栽下后占格", VineyardManager.has_plant(c))
	var dup := VineyardManager.plant(c, "grape_white_early")
	_check("同格不能重复栽", not bool(dup.get("ok", true)))
	var c2 := Vector2i(c.x + 1, c.y)
	TimeManager.season = 1
	var ice := VineyardManager.plant(c2, "grape_ice")
	_check("夏季不能栽霜挂", not bool(ice.get("ok", true)), String(ice.get("message", "")))
	EconomyManager.money = 10
	var c3 := Vector2i(c.x + 2, c.y)
	var poor := VineyardManager.plant(c3, "grape_white_early")
	_check("钱不够栽不下", not bool(poor.get("ok", true)))
	EconomyManager.money = 50000


func _test_growth() -> void:
	_fresh()
	_buy_parcel()
	var c := _first_cell()
	TimeManager.season = 0
	EconomyManager.money = 50000
	VineyardManager.plant(c, "grape_white_early")
	_check("刚栽下不能采", not VineyardManager.is_ready(c))
	var day0 := TimeManager.day_index
	TimeManager.day_index = day0 + 12
	_check("一半时间进度约 50%", absf(VineyardManager.growth(c) - 0.5) < 0.06, str(VineyardManager.growth(c)))
	_check("还差 12 天", VineyardManager.days_to_ready(c) == 12, str(VineyardManager.days_to_ready(c)))
	TimeManager.day_index = day0 + 24
	_check("满 24 天可采", VineyardManager.is_ready(c))
	_check("阶段为 ripe", VineyardManager.stage_of(c) == "ripe")


func _test_score() -> void:
	_fresh()
	_buy_parcel()
	var c := _first_cell()
	TimeManager.season = 0
	EconomyManager.money = 50000
	InventoryManager.add_item("timber", 2)
	VineyardManager.build_trellis(c)
	VineyardManager.plant(c, "grape_red_late")
	TimeManager.day_index += 30
	var s := VineyardManager.score_breakdown(c, "normal")
	var parts: Dictionary = s.get("parts", {})
	_check("有架面时给架面分", int(parts.get("trellis", 0)) > 0)
	_check("正常采收时机为 0 分", int(parts.get("mode", 99)) == 0)
	var late := VineyardManager.score_breakdown(c, "late")
	_check("晚收比正常分高", int(late.get("score", 0)) > int(s.get("score", 0)))
	var early := VineyardManager.score_breakdown(c, "early")
	_check("早收比正常分低", int(early.get("score", 0)) < int(s.get("score", 0)))
	# 没架面的株：成色封顶 fine
	var c2 := Vector2i(c.x + 1, c.y)
	VineyardManager.plant(c2, "grape_red_late")
	TimeManager.day_index += 30
	var s2 := VineyardManager.score_breakdown(c2, "late")
	_check("无架面不给架面分", int((s2.get("parts", {}) as Dictionary).get("trellis", -1)) == 0)
	var rank := ["UNKNOWN", "common", "good", "fine", "prime", "perfect"]
	_check("无架面成色不超过 fine", rank.find(String(s2.get("grade", ""))) <= rank.find("fine"), String(s2.get("grade", "")))


func _test_harvest() -> void:
	_fresh()
	_buy_parcel()
	var c := _first_cell()
	TimeManager.season = 0
	EconomyManager.money = 50000
	InventoryManager.add_item("timber", 2)
	VineyardManager.build_trellis(c)
	VineyardManager.plant(c, "grape_red_late")
	TimeManager.day_index += 30
	var before := InventoryManager.count_in("bag", "grape_red_late")
	var r := VineyardManager.harvest(c, "normal")
	_check("采收成功", bool(r.get("ok", false)), String(r.get("message", "")))
	var amount := int(r.get("amount", 0))
	_check("产量在 7–9 之间", amount >= 7 and amount <= 9, str(amount))
	var after := InventoryManager.count_in("bag", "grape_red_late")
	_check("背包多了对应串数", after - before == amount, str(after - before))
	_check("成色不是 UNKNOWN", String(r.get("grade", "UNKNOWN")) != "UNKNOWN", String(r.get("grade", "")))
	var again := VineyardManager.harvest(c, "normal")
	_check("同季不能采第二次", not bool(again.get("ok", true)))
	var s := VineyardManager.serialize()
	var has_grade := false
	var has_source := false
	for b in InventoryManager.batches_in("bag", "grape_red_late"):
		var bd: Dictionary = b
		if String(bd.get("source", "")) == "vineyard":
			has_source = true
			if String(bd.get("quality", "UNKNOWN")) != "UNKNOWN":
				has_grade = true
	_check("批次来源记为 vineyard", has_source)
	_check("批次带成色", has_grade)
	_check("存档里有该格", (s.get("plants", {}) as Dictionary).has("%d,%d" % [c.x, c.y]))


func _test_save() -> void:
	_fresh()
	_buy_parcel()
	var c := _first_cell()
	TimeManager.season = 0
	EconomyManager.money = 50000
	InventoryManager.add_item("timber", 2)
	VineyardManager.build_trellis(c)
	VineyardManager.plant(c, "grape_white_early")
	TimeManager.day_index += 10
	var snap := VineyardManager.serialize()
	VineyardManager.reset_new_game()
	_check("重置后清空", VineyardManager.all_plants().is_empty())
	VineyardManager.deserialize(snap)
	_check("读档恢复植株", VineyardManager.has_plant(c))
	_check("读档恢复架面", VineyardManager.has_trellis(c))
	_check("读档后进度一致", absf(VineyardManager.growth(c) - 10.0 / 24.0) < 0.02, str(VineyardManager.growth(c)))
	_check("存档版本号已到 34", SaveManager.SAVE_VERSION >= 34, str(SaveManager.SAVE_VERSION))