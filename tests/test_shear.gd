extends Node
## P6d 剪毛测试：羊群剪毛动作、蓬松加成、非产毛物种拒绝、collect 兼容路径。
## 运行：godot --headless --path <project> res://tests/test_shear.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 剪毛测试（P6d）========")
	TimeManager.running = false
	SaveManager.start_new_game()
	TimeManager.day_index = 1
	_test_defs()
	_test_shear_cycle()
	_test_bonus_and_group()
	_test_collect_compat()
	_test_not_shearable()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 剪毛通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _setup_pen() -> void:
	EconomyManager.money = 5000
	RegionManager.unlock("hills")
	LandService.buy_parcel("parcel_east_a")
	BuildingManager.place_building("sheep_pen", Vector2i(57, 14))


## 把时间推到 day，并让所有动物"昨天喂过、饮过、干净"，触发当天清晨产出
func _produce_on(day: int, happy: int = 80) -> void:
	TimeManager.day_index = day
	for raw in AnimalManager.animals:
		var a: Dictionary = raw
		a["last_fed_day"] = day - 1
		a["last_water_day"] = day - 1
		a["water"] = 100
		a["cleanliness"] = 80
		a["happiness"] = happy
	TimeManager.day_started.emit(day)


func _test_defs() -> void:
	lines.append("[P6d] 数据")
	var sheep := AnimalManager.get_def("sheep")
	_check("羊标了 shearable", bool(sheep.get("shearable", false)))
	_check("蓬松加成阈值 85", int(sheep.get("shear_bonus_happiness", 0)) == 85)
	_check("鸡不产毛", not bool(AnimalManager.get_def("chicken").get("shearable", false)))
	_check("牛不产毛", not bool(AnimalManager.get_def("cow").get("shearable", false)))


func _test_shear_cycle() -> void:
	lines.append("[P6d] 剪毛基础流程")
	_setup_pen()
	var bought := AnimalManager.buy("sheep")
	_check("买羊成功", bool(bought.get("ok", false)), String(bought.get("reason", "")))
	var aid := String((AnimalManager.animals[0] as Dictionary).get("id", ""))
	var early := AnimalManager.shear(aid)
	_check("毛没长齐剪不了", not bool(early.get("ok", false))
		and String(early.get("reason", "")) == "nothing_to_shear", String(early.get("reason", "")))
	# 第 1 天喂好，第 3 天毛长齐
	_produce_on(3, 80)
	var a := AnimalManager.find(aid)
	_check("三天后毛长齐", int(a.get("pending", 0)) > 0, str(int(a.get("pending", 0))))
	var before := InventoryManager.get_count("wool")
	var happy_before := int(a.get("happiness", 0))
	var r := AnimalManager.shear(aid)
	_check("剪毛成功", bool(r.get("ok", false)), String(r.get("reason", "")))
	_check("羊毛进背包", InventoryManager.get_count("wool") > before,
		"%d -> %d" % [before, InventoryManager.get_count("wool")])
	_check("剪完待收清零", int(a.get("pending", 0)) == 0, str(int(a.get("pending", 0))))
	_check("剪完心情小涨", int(a.get("happiness", 0)) >= happy_before, "%d -> %d" % [happy_before, int(a.get("happiness", 0))])
	_check("记下剪毛日", int(a.get("last_shear_day", -1)) == TimeManager.day_index)
	var again := AnimalManager.shear(aid)
	_check("同一天不能连剪", not bool(again.get("ok", false)), String(again.get("reason", "")))
	_check("状态文案提示可剪", AnimalManager.status_text(aid) != "")


func _test_bonus_and_group() -> void:
	lines.append("[P6d] 蓬松加成与群剪")
	for _i in range(3):
		AnimalManager.buy("sheep")
	_produce_on(6, 90)
	var gid := String((AnimalManager.groups[0] as Dictionary).get("id", ""))
	var before := InventoryManager.get_count("wool")
	var r := AnimalManager.shear_group(gid)
	_check("群剪成功", bool(r.get("ok", false)), String(r.get("reason", "")))
	_check("剪到羊毛", InventoryManager.get_count("wool") > before)
	_check("精神 90 触发蓬松加成", int(r.get("bonus", 0)) > 0, str(int(r.get("bonus", 0))))
	_check("群剪记录剪了几只", int(r.get("sheared", 0)) >= 1, str(int(r.get("sheared", 0))))
	var empty := AnimalManager.shear_group(gid)
	_check("剪光了再剪被拒", not bool(empty.get("ok", false)), String(empty.get("reason", "")))


func _test_collect_compat() -> void:
	lines.append("[P6d] 旧「收取」入口兼容")
	_produce_on(9, 90)
	var aid := String((AnimalManager.animals[0] as Dictionary).get("id", ""))
	var before := InventoryManager.get_count("wool")
	var r := AnimalManager.collect(aid)
	_check("collect 走剪毛", bool(r.get("ok", false))
		and String(r.get("item", "")) == "wool", String(r.get("reason", "")))
	_check("collect 也拿到羊毛", InventoryManager.get_count("wool") > before)


func _test_not_shearable() -> void:
	lines.append("[P6d] 非产毛物种")
	BuildingManager.force_place("chicken_coop", Vector2i(12, 4))
	var b := AnimalManager.buy("chicken")
	_check("买鸡成功", bool(b.get("ok", false)), String(b.get("reason", "")))
	var cid := ""
	for raw in AnimalManager.animals:
		if String((raw as Dictionary).get("species", "")) == "chicken":
			cid = String((raw as Dictionary).get("id", ""))
			break
	_check("找到鸡", cid != "")
	var r := AnimalManager.shear(cid)
	_check("鸡不能剪毛", not bool(r.get("ok", false))
		and String(r.get("reason", "")) == "not_shearable", String(r.get("reason", "")))
	_check("is_shearable 只对羊为真", AnimalManager.is_shearable(cid) == false)