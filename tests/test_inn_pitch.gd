extends Node
## 旅店上门推销（v1.56.0）：老板娘按市价 85% 收几份成菜与酒，一天一趟，先听需求再成交
## 运行：godot --headless --path <project> res://tests/test_inn_pitch.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 旅店推销测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_config()
	_test_hours()
	_test_candidates()
	_test_plan()
	_test_talk_flow()
	_test_router()
	_test_save()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 旅店推销通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _at(minutes: int) -> void:
	TimeManager.apply_preview(minutes)


func _fresh() -> void:
	InnPitchManager.reset_new_game()
	# 把上一段测试留下的成菜与酒清干净，否则「空手」这类断言会被串味
	for cid in ["bag", "warehouse"]:
		for raw in InventoryManager.list_container(cid):
			var e: Dictionary = raw
			var id := String(e.get("id", ""))
			if not (id.begins_with("food_") or id.begins_with("wine_") or id.begins_with("crop_")):
				continue
			InventoryManager.remove_from(cid, id, int(e.get("count", 0)))
	EconomyManager.money = 5000
	TimeManager.day_index = 0
	_at(8 * 60)


func _stock_bag() -> void:
	InventoryManager.add_item("food_lettuce_salad", 3)
	InventoryManager.add_item("wine_red_village", 2)


# ---------------------------------------------------------------- 配置
func _test_config() -> void:
	print("[旅店] 配置")
	var c: Dictionary = InnPitchManager.cfg
	_check("inn_pitch.json 可解析", not c.is_empty())
	_check("收价折扣在 0.6–0.95", InnPitchManager.price_mult() >= 0.6 and InnPitchManager.price_mult() <= 0.95,
		str(InnPitchManager.price_mult()))
	_check("一次只收很少（≤5 件）", InnPitchManager.max_units() <= 5, str(InnPitchManager.max_units()))
	_check("同一种也有限量", InnPitchManager.max_per_kind() <= InnPitchManager.max_units())


# ---------------------------------------------------------------- 营业时段
func _test_hours() -> void:
	print("[旅店] 营业时段")
	_fresh()
	_at(8 * 60)
	_check("早上 8 点柜台有人", InnPitchManager.is_open_now())
	_at(12 * 60)
	_check("中午也在", InnPitchManager.is_open_now())
	_at(23 * 60)
	_check("晚上 11 点不在", not InnPitchManager.is_open_now())
	_at(8 * 60)


# ---------------------------------------------------------------- 可推销的货
func _test_candidates() -> void:
	print("[旅店] 可推销的货")
	_fresh()
	_check("空手时没有货", InnPitchManager.candidates().is_empty())
	_stock_bag()
	InventoryManager.add_item("crop_wheat", 5)
	var c := InnPitchManager.candidates()
	_check("成菜和酒都能上", c.size() == 2, str(c.size()))
	var ids := {}
	for raw in c:
		ids[String((raw as Dictionary).get("item_id", ""))] = true
	_check("菜在里面", ids.has("food_lettuce_salad"))
	_check("酒在里面", ids.has("wine_red_village"))
	_check("小麦不算可推销的", not ids.has("crop_wheat"))
	# 仓库里的也算
	InventoryManager.add_to("warehouse", "food_lettuce_salad", 2, "test")
	var c2 := InnPitchManager.candidates()
	var salad := {}
	for raw in c2:
		if String((raw as Dictionary).get("item_id", "")) == "food_lettuce_salad":
			salad = raw
	_check("背包与仓库合并计数", int(salad.get("count", 0)) == 5, str(salad.get("count", 0)))
	var unit := InnPitchManager.unit_price("food_lettuce_salad")
	var want := maxi(4, int(round(float(EconomyManager.sell_price("food_lettuce_salad")) * 0.85)))
	_check("单价 = 市价 × 0.85", unit == want, "%d vs %d" % [unit, want])


# ---------------------------------------------------------------- 当天这一趟
func _test_plan() -> void:
	print("[旅店] 当天这一趟")
	_fresh()
	_stock_bag()
	InventoryManager.add_item("food_carrot_soup", 2)
	var p1 := InnPitchManager.plan(3)
	var p2 := InnPitchManager.plan(3)
	_check("同一天重算结果一致", str(p1) == str(p2))
	_check("她要的东西不超过上限", int(p1.get("units", 0)) <= InnPitchManager.max_units(),
		str(p1.get("units", 0)))
	_check("这一趟不会是空的", int(p1.get("units", 0)) > 0)
	var per := {}
	var sum := 0
	var money := 0
	for raw in p1.get("lines", []):
		var l: Dictionary = raw
		per[l.get("item_id")] = int(per.get(l.get("item_id"), 0)) + int(l.get("qty", 0))
		sum += int(l.get("qty", 0))
		money += int(l.get("revenue", 0))
	_check("每行总额 = 单价 × 数量", money == int(p1.get("revenue", 0)))
	_check("合计件数对得上", sum == int(p1.get("units", 0)))
	var over := false
	for k in per.keys():
		if int(per[k]) > InnPitchManager.max_per_kind():
			over = true
	_check("同一种不超过单种上限", not over, str(per))
	# 数量不会被库存撑破
	for raw in p1.get("lines", []):
		var l: Dictionary = raw
		var have := 0
		for cid in ["bag", "warehouse"]:
			have += InventoryManager.count_in(cid, String(l.get("item_id", "")))
		if int(l.get("qty", 0)) > have:
			over = true
	_check("不会卖超过手里有的", not over)


# ---------------------------------------------------------------- 搭话成交
func _test_talk_flow() -> void:
	print("[旅店] 搭话成交")
	_fresh()
	_stock_bag()
	var money0 := int(EconomyManager.money)
	var t1: Dictionary = InnPitchManager.talk()
	_check("第一次搭话成功", bool(t1.get("ok", false)), str(t1))
	_check("第一次只是报价", String(t1.get("stage", "")) == "offer", String(t1.get("stage", "")))
	_check("报价里说了折扣", String(t1.get("text", "")).find("85%") >= 0, String(t1.get("text", "")))
	_check("第一次没扣货", InventoryManager.count_in("bag", "food_lettuce_salad") == 3)
	_check("第一次没给钱", int(EconomyManager.money) == money0)
	_check("记下今天聊过", InnPitchManager.talked_today())
	var plan: Dictionary = t1.get("plan", {})
	var expect := int(plan.get("revenue", 0))
	var t2: Dictionary = InnPitchManager.talk()
	_check("第二次成交", String(t2.get("stage", "")) == "sold", String(t2.get("stage", "")))
	_check("钱按报价到账", int(EconomyManager.money) == money0 + expect, "%d vs %d" % [int(EconomyManager.money), money0 + expect])
	_check("今天的这一趟记为已完成", InnPitchManager.pitched_today())
	_check("累计件数对上", InnPitchManager.total_units == int(plan.get("units", 0)))
	_check("累计收入对上", InnPitchManager.total_revenue == expect)
	var left := 0
	for raw in plan.get("lines", []):
		var l: Dictionary = raw
		var have2 := 0
		for cid2 in ["bag", "warehouse"]:
			have2 += InventoryManager.count_in(cid2, String(l.get("item_id", "")))
		left += have2
	_check("东西确实少了", left == 5 - int(plan.get("units", 0)), "%d vs %d" % [left, 5 - int(plan.get("units", 0))])
	var t3: Dictionary = InnPitchManager.talk()
	_check("第三次不再收", not bool(t3.get("ok", true)) and String(t3.get("stage", "")) == "done",
		String(t3.get("stage", "")))
	_check("第三次没再给钱", int(EconomyManager.money) == money0 + expect)
	# 换一天可以再卖
	TimeManager.day_index = 1
	_check("第二天还能再谈", not InnPitchManager.pitched_today())
	# 时段外
	_fresh()
	_stock_bag()
	_at(23 * 60)
	var late: Dictionary = InnPitchManager.talk()
	_check("晚上不收货", not bool(late.get("ok", true)) and String(late.get("stage", "")) == "closed")
	# 空手
	_fresh()
	_at(8 * 60)
	var none: Dictionary = InnPitchManager.talk()
	_check("空手时她不要", not bool(none.get("ok", true)) and String(none.get("stage", "")) == "empty")


# ---------------------------------------------------------------- 路由
func _test_router() -> void:
	print("[旅店] 交互路由")
	var tgt := {}
	for t in InteractionRouter.for_room("inn"):
		if String((t as Dictionary).get("action_id", "")) == "inn_pitch":
			tgt = t
	_check("旅店柜台登记了推销点", not tgt.is_empty())
	_check("提示里带菜品", String(tgt.get("prompt", "")).find("菜") >= 0 or String(tgt.get("prompt", "")).find("酒") >= 0,
		String(tgt.get("prompt", "")))
	_check("旅店房间体检通过", bool(InteractionRouter.check_room("inn").get("ok", false)),
		str(InteractionRouter.check_room("inn").get("issues", [])))
	_fresh()
	_stock_bag()
	var wrong: Dictionary = InteractionRouter.request("inn_pitch", {"room": "house"})
	_check("在农舍点旅店推销会被拒", not bool(wrong.get("ok", true)))
	var r1: Dictionary = InteractionRouter.request("inn_pitch", {"room": "inn"})
	_check("在旅店点得通（报价）", bool(r1.get("ok", false)), str(r1))
	var r2: Dictionary = InteractionRouter.request("inn_pitch", {"room": "inn"})
	_check("再点一次成交", bool(r2.get("ok", false)) and String(r2.get("message", "")).find("金") >= 0)
	_at(23 * 60)
	var r3: Dictionary = InteractionRouter.request("inn_pitch", {"room": "inn"})
	_check("晚上点不到人", not bool(r3.get("ok", true)))
	_at(8 * 60)


# ---------------------------------------------------------------- 存档
func _test_save() -> void:
	print("[旅店] 存档")
	_fresh()
	_stock_bag()
	InnPitchManager.talk()
	var sold: Dictionary = InnPitchManager.talk()
	var snap: Dictionary = InnPitchManager.serialize()
	_check("存档带 pitched_day", snap.has("pitched_day"))
	_check("存档带累计收入", int(snap.get("total_revenue", -1)) == int(sold.get("revenue", 0)))
	InnPitchManager.reset_new_game()
	_check("重置清空", not InnPitchManager.pitched_today() and InnPitchManager.total_units == 0)
	InnPitchManager.deserialize(snap)
	_check("读档带回今天已收", InnPitchManager.pitched_today())
	_check("读档带回累计件数", InnPitchManager.total_units > 0)
	InnPitchManager.deserialize({"pitched_day": -5, "total_units": -3, "total_revenue": -9})
	_check("脏数据归零", InnPitchManager.total_units == 0 and InnPitchManager.total_revenue == 0)
	_check("负日期当作没卖过", not InnPitchManager.pitched_today())
	InnPitchManager.deserialize({})
	_check("旧档缺块不炸", not InnPitchManager.pitched_today())
	_check("存档版本升到 40", SaveManager.SAVE_VERSION == 40)
	var collected := SaveManager._collect()
	_check("主存档里有 inn_pitch 块", collected.has("inn_pitch"))