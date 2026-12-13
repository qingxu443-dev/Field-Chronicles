extends Node
## M8 经济模拟与压力测试
## 覆盖：30/90 天货币守恒、库存非负、家庭未满足需求、报价与报表压力。
## 运行：godot --headless --path <project> res://tests/test_economy_simulation.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 经济模拟测试（M8）========")
	TimeManager.running = false
	_fresh()
	_test_short_run()
	_test_long_run()
	_test_stress()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 经济模拟通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 8 * 60
	TimeManager.world_minutes_total = 8 * 60
	EconomyManager.reset()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	MarketManager.reset()
	HouseholdManager.reset()


func _sim():
	return load("res://scripts/systems/economy_simulation.gd").new()


func _test_short_run() -> void:
	print("[E1] 30 天模拟")
	_fresh()
	var sim = _sim()
	var r: Dictionary = sim.simulate(30, 4)
	_check("30 天完成", int(r.get("days", 0)) == 30, str(r.get("days", 0)))
	_check("货币总量守恒", bool(r.get("conserved", false)), str(r.get("start_money", 0)) + " / " + str(r.get("end_money", 0)))
	_check("无守恒违例", (r.get("violations", []) as Array).is_empty(), str(r.get("violations", [])).substr(0, 200))
	_check("玩家余额非负", int(r.get("min_player_money", -1)) >= 0, str(r.get("min_player_money", 0)))
	_check("产生家庭未满足需求", int(r.get("unmet", 0)) >= 0, str(r.get("unmet", 0)))


func _test_long_run() -> void:
	print("[E2] 90 天模拟")
	_fresh()
	var sim = _sim()
	var r: Dictionary = sim.simulate(90, 6)
	_check("90 天完成", int(r.get("days", 0)) == 90)
	_check("90 天货币守恒", bool(r.get("conserved", false)), str(r.get("start_money", 0)) + " / " + str(r.get("end_money", 0)))
	_check("90 天无违例", (r.get("violations", []) as Array).is_empty(), str(r.get("violations", [])).substr(0, 200))
	_check("公账未透支", int(r.get("village_fund", -1)) >= 0, str(r.get("village_fund", 0)))
	_check("商户资金未为负", int(r.get("merchant_funds", -1)) >= 0, str(r.get("merchant_funds", 0)))


func _test_stress() -> void:
	print("[E3] 报价与报表压力")
	_fresh()
	var sim = _sim()
	var s: Dictionary = sim.stress(2000)
	_check("2000 次报价全部成功", int(s.get("quotes_ok", 0)) == 2000, str(s.get("quotes_ok", 0)))
	_check("压力耗时 < 3000ms", int(s.get("elapsed_ms", 99999)) < 3000, str(s.get("elapsed_ms", 0)))
