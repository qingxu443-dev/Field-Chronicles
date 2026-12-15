extends Node
## 厨房第二波（KX-6+7）：53+ 道配方、三台新设备、熟练度、精力
##
## 验收点：
## 1. 配方数量与设施数量对得上路线图，且每条配方的原料都真实存在——
##    不允许出现"配方表里有这道菜，但主料是没有物品 id 的幽灵"；
## 2. 新设备能真开火、真出锅、真进各自取货口；
## 3. 熟练度按"做了几锅"涨，Lv.4 一锅多一份、Lv.5 时间打折，且读档不丢；
## 4. 精力：干活扣、吃菜补、全家共餐顶上限、睡觉回满。

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 厨房第二波测试 ========")
	TimeManager.running = false
	_fresh()
	_test_recipe_data()
	_fresh()
	_test_facilities()
	_fresh()
	_test_cook_new_facility()
	_fresh()
	_test_mastery()
	_fresh()
	_test_mastery_save()
	_fresh()
	_test_vitality()
	_fresh()
	_test_meal()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 厨房第二波通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.day_index = 10
	TimeManager.day = 11
	TimeManager.season = 0
	TimeManager.total_minutes = 8 * 60
	TimeManager.world_minutes_total = 8 * 60
	EconomyManager.reset()
	EconomyManager.money = 50000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	KitchenManager.deserialize({})
	VitalityManager.reset_new_game()
	KitchenManager.apply_kitchen_extension(1)


func _test_recipe_data() -> void:
	var ids := KitchenManager.recipe_ids()
	_check("配方至少 53 道", ids.size() >= 53, str(ids.size()))
	_check("实装 62 道", ids.size() == 62, str(ids.size()))
	# 每条配方的原料必须真实存在：物品表 / 作物表 / 别的配方产物
	var ghosts: Array = []
	for rid in ids:
		var d := KitchenManager.get_recipe(rid)
		for i in d.get("inputs", []):
			var iid := String(i.get("item", ""))
			var known := not InventoryManager.get_def(iid).is_empty()
			if not known:
				for other in ids:
					if String(KitchenManager.get_recipe(other).get("item", "")) == iid:
						known = true
						break
			if not known:
				ghosts.append("%s 需要 %s" % [rid, iid])
	_check("没有幽灵原料", ghosts.is_empty(), str(ghosts))
	# 产出物品全部注册成食物
	var missing_out: Array = []
	for rid in ids:
		var item := String(KitchenManager.get_recipe(rid).get("item", ""))
		if InventoryManager.get_def(item).is_empty():
			missing_out.append(item)
	_check("成品全部注册为物品", missing_out.is_empty(), str(missing_out))
	_check("成品是食物类型",
		String(InventoryManager.get_def("food_apple_pie").get("type", "")) == "food")


func _test_facilities() -> void:
	_check("七台设备", KitchenManager.facility_ids().size() == 7, str(KitchenManager.facility_ids()))
	for fid in ["juicer", "teapot", "herb_drying_rack"]:
		_check("新设备 %s 有定义" % fid, not KitchenManager.facility_def(fid).is_empty())
		_check("新设备 %s 不需扩建" % fid, KitchenManager.is_built(fid))
		_check("新设备 %s 有出品口" % fid, KitchenManager.out_container(fid) != "")
	_check("榨汁机有 4 道饮品", KitchenManager.recipes_at("juicer").size() == 4,
		str(KitchenManager.recipes_at("juicer").size()))
	_check("茶壶有 4 道茶饮", KitchenManager.recipes_at("teapot").size() == 4,
		str(KitchenManager.recipes_at("teapot").size()))
	_check("干燥架有 6 道干香草", KitchenManager.recipes_at("herb_drying_rack").size() == 6,
		str(KitchenManager.recipes_at("herb_drying_rack").size()))


func _test_cook_new_facility() -> void:
	KitchenManager.set_facility("juicer")
	InventoryManager.add_item("fruit_apple", 4)
	# unlock=harvest 的菜要么收过一次苹果，要么由研究给：这里模拟收过一次
	KitchenManager.note_harvest("apple", 1)
	var rid := "recipe_apple_juice"
	_check("配方解锁", KitchenManager.is_unlocked(rid))
	var r := KitchenManager.craft(rid, 1)
	_check("榨汁机能开火", bool(r.get("ok", false)), String(r.get("message", "")))
	# 快进到出锅
	for i in 20:
		KitchenManager._on_minute_advanced(TimeManager.get_world_minutes_total() + i + 1)
	var has_out := KitchenManager.out_count("juicer") > 0
	_check("成品落进榨汁机取货口", has_out)
	var got := KitchenManager.collect_from("juicer")
	_check("能领到苹果汁", got > 0 and InventoryManager.get_count("food_apple_juice") == got,
		"领到 %d" % got)


func _test_mastery() -> void:
	var rid := "recipe_apple_juice"
	_check("未做过是 Lv.0", KitchenManager.mastery_level(rid) == 0)
	KitchenManager.codex[rid] = {"first_day": 1, "success": 3, "servings": 3}
	_check("做 3 锅到 Lv.2", KitchenManager.mastery_level(rid) == 2, str(KitchenManager.mastery_level(rid)))
	KitchenManager.codex[rid] = {"first_day": 1, "success": 16, "servings": 16}
	_check("做 16 锅到 Lv.4", KitchenManager.mastery_level(rid) == 4)
	_check("Lv.4 一锅多一份", KitchenManager.mastery_bonus_servings(rid, 1) == 1)
	var m4 := KitchenManager.minutes_for(rid, 1)
	KitchenManager.codex[rid] = {"first_day": 1, "success": 30, "servings": 30}
	_check("做 30 锅到 Lv.5", KitchenManager.mastery_level(rid) == 5)
	var m5 := KitchenManager.minutes_for(rid, 1)
	_check("Lv.5 时间更短", m5 < m4, "%d vs %d" % [m5, m4])
	# 真做一锅，验证多出的那一份
	_fresh()
	KitchenManager.set_facility("juicer")
	KitchenManager.codex["recipe_apple_juice"] = {"first_day": 1, "success": 20, "servings": 20}
	KitchenManager.note_harvest("apple", 1)
	InventoryManager.add_item("fruit_apple", 4)
	KitchenManager.craft("recipe_apple_juice", 1)
	for i in 30:
		KitchenManager._on_minute_advanced(TimeManager.get_world_minutes_total() + i + 1)
	_check("Lv.4 实际出 2 份", KitchenManager.out_count("juicer") == 2,
		str(KitchenManager.out_count("juicer")))


func _test_mastery_save() -> void:
	KitchenManager.codex["recipe_mint_tea"] = {"first_day": 3, "success": 9, "servings": 9}
	var data := KitchenManager.serialize()
	KitchenManager.deserialize(data)
	_check("熟练度随存档往返", KitchenManager.mastery_level("recipe_mint_tea") == 3,
		str(KitchenManager.mastery_level("recipe_mint_tea")))


func _test_vitality() -> void:
	_check("满精力开局", int(VitalityManager.energy) == 100)
	_check("扣 1 点成功", VitalityManager.spend(1.0))
	_check("精力变 99", int(VitalityManager.energy) == 99)
	VitalityManager.energy = 0.5
	_check("不够时扣不动", not VitalityManager.spend(1.0))
	_check("精力见底判为耗尽", VitalityManager.is_exhausted())
	VitalityManager.sleep_reset()
	_check("睡一觉回满", int(VitalityManager.energy) == 100)
	# 吃菜
	InventoryManager.add_item("food_apple_juice", 3)
	VitalityManager.energy = 50.0
	var r := VitalityManager.eat("food_apple_juice")
	_check("能吃一份", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("吃完精力涨了", VitalityManager.energy > 50.0, str(VitalityManager.energy))
	_check("吃掉后背包少一份", InventoryManager.get_count("food_apple_juice") == 2)
	# 吃非食物要拒绝
	InventoryManager.add_item("timber", 1)
	_check("木头不能吃", not bool(VitalityManager.eat("timber").get("ok", true)))
	# 满精力时不吃（避免浪费）
	VitalityManager.energy = 100.0
	_check("不饿时拒绝吃", not bool(VitalityManager.eat("food_apple_juice").get("ok", true)))


func _test_meal() -> void:
	InventoryManager.add_item("food_apple_pie", 5)
	VitalityManager.energy = 40.0
	var r := VitalityManager.family_meal("food_apple_pie", 3)
	_check("全家共餐能吃", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("共餐吃掉三份", InventoryManager.get_count("food_apple_pie") == 2)
	_check("上限提到 110", VitalityManager.max_energy() == 110, str(VitalityManager.max_energy()))
	_check("共餐也补精力", VitalityManager.energy > 40.0)
	# 上限最多 +20
	InventoryManager.add_item("food_apple_pie", 3)
	var r2 := VitalityManager.family_meal("food_apple_pie", 3)
	_check("第二次共餐上限 120", VitalityManager.max_energy() == 120)
	InventoryManager.add_item("food_apple_pie", 3)
	var r3 := VitalityManager.family_meal("food_apple_pie", 3)
	_check("第三次到顶被拒", not bool(r3.get("ok", true)))
	_check("上限封顶 120", VitalityManager.max_energy() == 120)
	# 份数不够要拒绝
	InventoryManager.add_item("food_cheese_bread", 1)
	_check("不足三人份被拒", not bool(VitalityManager.family_meal("food_cheese_bread", 3).get("ok", true)))
	# 存档
	var d := VitalityManager.serialize()
	VitalityManager.energy = 10.0
	VitalityManager.max_bonus = 0
	VitalityManager.deserialize(d)
	_check("精力随存档往返", int(VitalityManager.energy) > 10 and VitalityManager.max_bonus == 20,
		"%d/%d" % [int(VitalityManager.energy), VitalityManager.max_bonus])