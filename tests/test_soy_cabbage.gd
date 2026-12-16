extends Node
## v1.23.0 补缺口：卷心菜→酸菜、大豆→豆浆→豆腐，全部走既有加工站，
## 顺便把 18 种没登记进经济目录的作物补齐、给两条新委托。
## 覆盖：配方数据、腌渍闭环、磨浆闭环、点卤闭环、同站链式排队、
##      经济目录补登与报价、两条村镇委托成色门槛、图标登记。
## 运行：godot --headless --path <project> res://tests/test_soy_cabbage.tscn

var passed := 0
var failed := 0
var lines: Array = []
var barrel_id := ""
var mill_id := ""


func _ready() -> void:
	print("======== 沃野纪事 酸菜与豆制品测试（v1.23.0）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_fresh()
	_test_data()
	_fresh()
	_test_cabbage_blocked()
	_fresh()
	_test_cabbage_pass()
	_fresh()
	_test_soy_milk()
	_fresh()
	_test_tofu()
	_fresh()
	_test_chain()
	_fresh()
	_test_economy()
	_fresh()
	_test_quests()
	_test_icons()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 酸菜豆制品通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _fresh() -> void:
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 9 * 60
	TimeManager.world_minutes_total = 9 * 60
	EconomyManager.reset()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	ProductionManager.reset_new_game()
	JournalManager.reset_new_game()
	NpcManager.reset_new_game()
	for iid in BuildingManager.instance_ids():
		BuildingManager.remove_facility(String(iid))
	barrel_id = BuildingManager.force_place("pickling_crocks", Vector2i(40, 26))
	mill_id = BuildingManager.force_place("mill", Vector2i(44, 26))
	_check("腌渍缸可落位", barrel_id != "", barrel_id)
	_check("磨坊可落位", mill_id != "", mill_id)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _wh(item: String) -> int:
	return InventoryManager.count_in("warehouse", item)


# ---------------------------------------------------------------- S1 数据
func _test_data() -> void:
	print("[S1] 三次加工的数据")
	_check("腌酸菜物品已登记", not InventoryManager.get_def("pickled_cabbage").is_empty())
	_check("豆浆物品已登记", not InventoryManager.get_def("soy_milk").is_empty())
	_check("豆腐物品已登记", not InventoryManager.get_def("tofu").is_empty())
	_check("酸菜按 30 天耐储登记", int(InventoryManager.get_def("pickled_cabbage").get("shelf_hours", 0)) == 720,
		str(InventoryManager.get_def("pickled_cabbage").get("shelf_hours", 0)))
	_check("豆浆一天就坏", int(InventoryManager.get_def("soy_milk").get("shelf_hours", 0)) == 24,
		str(InventoryManager.get_def("soy_milk").get("shelf_hours", 0)))
	_check("豆腐两天耐储", int(InventoryManager.get_def("tofu").get("shelf_hours", 0)) == 48,
		str(InventoryManager.get_def("tofu").get("shelf_hours", 0)))

	var c := ProductionManager.recipe_view("pickle_cabbage")
	_check("酸菜配方在腌渍缸", String(c.get("facility", "")) == "pickling_crocks", str(c.get("facility", "")))
	_check("酸菜 4 菜 + 1 盐", _need(c, "crop_cabbage") == 4 and _need(c, "salt") == 1, str(c.get("inputs", [])))
	_check("酸菜出 3 份", _give_n(c, "pickled_cabbage") == 3, str(c.get("outputs", [])))
	_check("酸菜 300 分钟", int(c.get("minutes", 0)) == 300, str(c.get("minutes", 0)))

	var m := ProductionManager.recipe_view("mill_soy_milk")
	_check("磨浆在磨坊", String(m.get("facility", "")) == "mill", str(m.get("facility", "")))
	_check("5 豆出 4 浆", _need(m, "crop_soybean") == 5 and _give_n(m, "soy_milk") == 4, str(m.get("outputs", [])))

	var t := ProductionManager.recipe_view("mill_tofu")
	_check("点卤在磨坊", String(t.get("facility", "")) == "mill", str(t.get("facility", "")))
	_check("4 浆 + 1 盐出 3 豆腐",
		_need(t, "soy_milk") == 4 and _need(t, "salt") == 1 and _give_n(t, "tofu") == 3,
		str(t.get("inputs", [])) + str(t.get("outputs", [])))

	var barrel_list := ProductionManager.recipes_for_facility("pickling_crocks")
	var barrel_ids: Array = []
	for rv in barrel_list:
		barrel_ids.append(String((rv as Dictionary).get("id", "")))
	_check("腌渍缸面板列出酸菜", barrel_ids.has("pickle_cabbage"), str(barrel_ids))
	var mill_list := ProductionManager.recipes_for_facility("mill")
	var mill_ids: Array = []
	for rv in mill_list:
		mill_ids.append(String((rv as Dictionary).get("id", "")))
	_check("磨坊面板列出磨浆与点卤",
		mill_ids.has("mill_soy_milk") and mill_ids.has("mill_tofu"), str(mill_ids))


func _need(rv: Dictionary, item_id: String) -> int:
	for inp in rv.get("inputs", []):
		if String((inp as Dictionary).get("item", "")) == item_id:
			return int((inp as Dictionary).get("need", 0))
	return -1


func _give_n(rv: Dictionary, item_id: String) -> int:
	for o in rv.get("outputs", []):
		if String((o as Dictionary).get("item", "")) == item_id:
			return int((o as Dictionary).get("n", 0))
	return -1


# ---------------------------------------------------------------- S2 缺料
func _test_cabbage_blocked() -> void:
	print("[S2] 酸菜缺料与缺钱")
	InventoryManager.add_to("warehouse", "crop_cabbage", 4)
	var r := ProductionManager.enqueue(barrel_id, "pickle_cabbage", 1)
	_check("缺盐拒绝", not bool(r.get("ok", true)), String(r.get("message", "")))
	_check("拒绝后卷心菜没被扣", _wh("crop_cabbage") == 4, str(_wh("crop_cabbage")))

	EconomyManager.money = 0
	InventoryManager.add_to("warehouse", "salt", 1)
	var poor := ProductionManager.enqueue(barrel_id, "pickle_cabbage", 1)
	_check("电费不足拒绝", not bool(poor.get("ok", true)), String(poor.get("message", "")))


# ---------------------------------------------------------------- S3 酸菜闭环
func _test_cabbage_pass() -> void:
	print("[S3] 酸菜从菜到坛")
	InventoryManager.add_batch_to("warehouse", "crop_cabbage", 4, TimeManager.get_world_minutes_total(),
		"harvest", "prime", false, 1.2)
	InventoryManager.add_to("warehouse", "salt", 1)
	var before := EconomyManager.money
	var r := ProductionManager.enqueue(barrel_id, "pickle_cabbage", 1)
	_check("排产成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("电费扣 12", EconomyManager.money == before - 12, "%d -> %d" % [before, EconomyManager.money])
	TimeManager.advance_minutes(300)
	var st := ProductionManager.status(barrel_id)
	_check("出 3 酸菜 + 1 堆肥（4 格）", int(st.get("buffer_units", 0)) == 4, str(st.get("buffer_units", 0)))
	var cl := ProductionManager.claim(barrel_id)
	_check("领取成功", bool(cl.get("ok", false)), str(cl))
	_check("酸菜进仓库 3 份", _wh("pickled_cabbage") == 3, str(_wh("pickled_cabbage")))
	_check("豆渣/菜渣堆肥 1 份", _wh("compost") == 1, str(_wh("compost")))
	_check("酸菜继承优品成色",
		InventoryManager.quality_in("warehouse", "pickled_cabbage") == "prime",
		InventoryManager.quality_in("warehouse", "pickled_cabbage"))


# ---------------------------------------------------------------- S4 豆浆
func _test_soy_milk() -> void:
	print("[S4] 大豆磨浆")
	var no_bean := ProductionManager.enqueue(mill_id, "mill_soy_milk", 1)
	_check("没豆子拒绝", not bool(no_bean.get("ok", true)), String(no_bean.get("message", "")))
	InventoryManager.add_batch_to("warehouse", "crop_soybean", 5, TimeManager.get_world_minutes_total(),
		"harvest", "good", false, 1.1)
	var before := EconomyManager.money
	var r := ProductionManager.enqueue(mill_id, "mill_soy_milk", 1)
	_check("磨浆排产成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("磨浆电费 6", EconomyManager.money == before - 6, "%d -> %d" % [before, EconomyManager.money])
	TimeManager.advance_minutes(90)
	var cl := ProductionManager.claim(mill_id)
	_check("领取成功", bool(cl.get("ok", false)), str(cl))
	_check("豆浆 4 份", _wh("soy_milk") == 4, str(_wh("soy_milk")))
	_check("豆浆继承优良成色",
		InventoryManager.quality_in("warehouse", "soy_milk") == "good",
		InventoryManager.quality_in("warehouse", "soy_milk"))


# ---------------------------------------------------------------- S5 豆腐
func _test_tofu() -> void:
	print("[S5] 豆浆点卤压豆腐")
	var no_milk := ProductionManager.enqueue(mill_id, "mill_tofu", 1)
	_check("没豆浆拒绝", not bool(no_milk.get("ok", true)), String(no_milk.get("message", "")))
	InventoryManager.add_to("warehouse", "soy_milk", 4)
	InventoryManager.add_to("warehouse", "salt", 1)
	var r := ProductionManager.enqueue(mill_id, "mill_tofu", 1)
	_check("点卤排产成功", bool(r.get("ok", false)), String(r.get("message", "")))
	TimeManager.advance_minutes(90)
	var st := ProductionManager.status(mill_id)
	_check("出 3 豆腐 + 1 堆肥（4 格）", int(st.get("buffer_units", 0)) == 4, str(st.get("buffer_units", 0)))
	var cl := ProductionManager.claim(mill_id)
	_check("领取成功", bool(cl.get("ok", false)), str(cl))
	_check("豆腐 3 块", _wh("tofu") == 3, str(_wh("tofu")))
	_check("豆浆被消耗", _wh("soy_milk") == 0, str(_wh("soy_milk")))


# ---------------------------------------------------------------- S6 同站链式
func _test_chain() -> void:
	print("[S6] 一座磨坊连跑两道工序")
	InventoryManager.add_to("warehouse", "crop_soybean", 5)
	var a := ProductionManager.enqueue(mill_id, "mill_soy_milk", 1)
	_check("第一道排产", bool(a.get("ok", false)), String(a.get("message", "")))
	TimeManager.advance_minutes(90)
	ProductionManager.claim(mill_id)
	InventoryManager.add_to("warehouse", "salt", 1)
	var b := ProductionManager.enqueue(mill_id, "mill_tofu", 1)
	_check("第二道紧接着排产", bool(b.get("ok", false)), String(b.get("message", "")))
	TimeManager.advance_minutes(90)
	ProductionManager.claim(mill_id)
	_check("一条链走完：3 块豆腐", _wh("tofu") == 3, str(_wh("tofu")))
	_check("豆浆中间品清零", _wh("soy_milk") == 0, str(_wh("soy_milk")))


# ---------------------------------------------------------------- S7 经济
func _test_economy() -> void:
	print("[S7] 经济目录补登")
	for iid in ["pickled_cabbage", "soy_milk", "tofu"]:
		_check("%s 已登记进目录" % iid, EconomyManager.is_registered(iid), iid)
		_check("%s 可卖" % iid, EconomyManager.is_tradeable(iid, "sell"), iid)
		_check("%s 报价为正" % iid, EconomyManager.sell_price(iid) > 0, str(EconomyManager.sell_price(iid)))
	var crops := CropManager.order
	var missing: Array = []
	for cid in crops:
		if not EconomyManager.is_registered("crop_" + String(cid)):
			missing.append(String(cid))
	_check("29 种作物全部在目录里（含新增 17 种与大豆）", missing.is_empty(), str(missing))
	_check("洋葱已登记", EconomyManager.is_registered("crop_onion"))
	_check("香草也登记了", EconomyManager.is_registered("crop_basil") and EconomyManager.is_registered("crop_dill"))
	_check("酸菜比卷心菜值钱",
		EconomyManager.sell_price("pickled_cabbage") > EconomyManager.sell_price("crop_cabbage"),
		"%d vs %d" % [EconomyManager.sell_price("pickled_cabbage"), EconomyManager.sell_price("crop_cabbage")])


# ---------------------------------------------------------------- S8 委托
func _test_quests() -> void:
	print("[S8] 两条新委托")
	_check("米尔斯酸菜委托存在", not NpcManager.quest_def("town_miles_sauerkraut").is_empty())
	_check("托马斯豆腐委托存在", not NpcManager.quest_def("town_bennett_tofu").is_empty())
	_check("酸菜门槛 fine",
		String(NpcManager.quest_quality_req("town_miles_sauerkraut").get("pickled_cabbage", "")) == "fine",
		str(NpcManager.quest_quality_req("town_miles_sauerkraut")))
	_check("豆腐门槛 good",
		String(NpcManager.quest_quality_req("town_bennett_tofu").get("tofu", "")) == "good",
		str(NpcManager.quest_quality_req("town_bennett_tofu")))

	InventoryManager.add_batch_to("bag", "pickled_cabbage", 3, 0, "test", "common")
	NpcManager.accept_quest("town_miles_sauerkraut")
	_check("普通酸菜不算数", not NpcManager.quest_ready("town_miles_sauerkraut"))
	var short := NpcManager.deliver_quest("town_miles_sauerkraut")
	_check("普通酸菜被拒", not bool(short.get("ok", true)), str(short))

	InventoryManager.add_batch_to("bag", "pickled_cabbage", 2, 0, "test", "fine")
	InventoryManager.add_batch_to("bag", "pickled_cabbage", 1, 0, "test", "fine")
	var money := EconomyManager.money
	var ok := NpcManager.deliver_quest("town_miles_sauerkraut")
	_check("三份精致酸菜可交", bool(ok.get("ok", false)), str(ok))
	# 交的是 3 份精致，袋里那 3 份普通酸菜必须原样留着（只扣达标批次）
	_check("达标的 3 份被收走、普通品留着",
		InventoryManager.count_in("bag", "pickled_cabbage") == 3,
		str(InventoryManager.count_in("bag", "pickled_cabbage")))
	_check("留下的仍是普通酸菜",
		InventoryManager.quality_in("bag", "pickled_cabbage") == "common",
		InventoryManager.quality_in("bag", "pickled_cabbage"))
	_check("赏金 260", EconomyManager.money == money + 260, "%d -> %d" % [money, EconomyManager.money])

	InventoryManager.add_batch_to("bag", "tofu", 3, 0, "test", "good")
	NpcManager.accept_quest("town_bennett_tofu")
	var money2 := EconomyManager.money
	var ok2 := NpcManager.deliver_quest("town_bennett_tofu")
	_check("三块优良豆腐可交", bool(ok2.get("ok", false)), str(ok2))
	_check("赏金 240", EconomyManager.money == money2 + 240, "%d -> %d" % [money2, EconomyManager.money])

	var miles_pick := NpcManager.pick_dialogue("miles_harper")
	_check("米尔斯会主动提酸菜", String(miles_pick.get("id", "")) != "", String(miles_pick.get("id", "")))


# ---------------------------------------------------------------- S9 图标
func _test_icons() -> void:
	print("[S9] 图标")
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://art/item_icons.json"))
	_check("图标表可解析", typeof(raw) == TYPE_DICTIONARY)
	if typeof(raw) != TYPE_DICTIONARY:
		return
	var tbl: Dictionary = raw
	for iid in ["pickled_cabbage", "soy_milk", "tofu"]:
		_check("%s 有图标坐标" % iid, tbl.has(iid), iid)