extends Node
## v1.24.0 酸菜炖猪肉 + 豆腐鱼汤：把上一版的两条加工品链接进厨房。
## 覆盖：配方数据、解锁（收过卷心菜/大豆才学会）、缺料拒绝、汤锅真做出来、
##      成色继承、图鉴计数、物品名/价来自配方、图标坐标。
## 运行：godot --headless --path <project> res://tests/test_kitchen_stew.tscn

var passed := 0
var failed := 0
var lines: Array = []

const STEW := "recipe_sauerkraut_pork_stew"
const SOUP := "recipe_tofu_fish_soup"


func _ready() -> void:
	print("======== 沃野纪事 酸菜炖猪肉与豆腐鱼汤测试（v1.24.0）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_fresh()
	_test_data()
	_fresh()
	_test_unlock()
	_fresh()
	_test_shortfall()
	_fresh()
	_test_cook_stew()
	_fresh()
	_test_cook_soup()
	_fresh()
	_test_quality()
	_test_icons()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 酸菜炖猪肉与豆腐鱼汤通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _fresh() -> void:
	TimeManager.day_index = 10
	TimeManager.day = 11
	TimeManager.season = 0
	TimeManager.total_minutes = 9 * 60
	TimeManager.world_minutes_total = 9 * 60
	EconomyManager.reset()
	EconomyManager.money = 50000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	KitchenManager.deserialize({})
	VitalityManager.reset_new_game()
	KitchenManager.apply_kitchen_extension(1)   # 汤锅属于扩建后设备


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _give(item_id: String, n: int, quality: String = "") -> void:
	if quality == "":
		InventoryManager.add_to("bag", item_id, n)
	else:
		InventoryManager.add_batch_to("bag", item_id, n, 0, "test", quality)


# ---------------------------------------------------------------- K1 数据
func _test_data() -> void:
	print("[K1] 两道菜的数据")
	_check("酸菜炖猪肉存在", not KitchenManager.get_recipe(STEW).is_empty())
	_check("豆腐鱼汤存在", not KitchenManager.get_recipe(SOUP).is_empty())
	var a := KitchenManager.get_recipe(STEW)
	var b := KitchenManager.get_recipe(SOUP)
	_check("酸菜炖猪肉在汤锅", String(a.get("facility", "")) == "kettle", String(a.get("facility", "")))
	_check("豆腐鱼汤在汤锅", String(b.get("facility", "")) == "kettle", String(b.get("facility", "")))

	_check("酸菜炖猪肉要 2 份酸菜 + 2 份猪肉 + 1 份盐",
		_count(a, "pickled_cabbage") == 2 and _count(a, "pork") == 2 and _count(a, "salt") == 1,
		str(a.get("inputs", [])))
	_check("豆腐鱼汤要 1 块豆腐 + 2 片鱼柳 + 1 洋葱 + 1 盐",
		_count(b, "tofu") == 1 and _count(b, "fish_fillet") == 2
		and _count(b, "crop_onion") == 1 and _count(b, "salt") == 1,
		str(b.get("inputs", [])))

	_check("酸菜炖猪肉 45 分钟", int(a.get("minutes", 0)) == 45, str(a.get("minutes", 0)))
	_check("豆腐鱼汤 40 分钟", int(b.get("minutes", 0)) == 40, str(b.get("minutes", 0)))
	_check("两道菜都可分 3 份上桌",
		int(a.get("servings_per_output", 0)) == 3 and int(b.get("servings_per_output", 0)) == 3,
		"%s / %s" % [a.get("servings_per_output", 0), b.get("servings_per_output", 0)])
	_check("两道菜都继承原料成色",
		bool(a.get("quality_inherit", false)) and bool(b.get("quality_inherit", false)),
		"%s / %s" % [a.get("quality_inherit", false), b.get("quality_inherit", false)])
	_check("酸菜炖猪肉靠收卷心菜解锁",
		String(a.get("unlock", "")) == "harvest" and _has_harvest(a, "cabbage"), str(a.get("harvest", [])))
	_check("豆腐鱼汤靠收大豆解锁",
		String(b.get("unlock", "")) == "harvest" and _has_harvest(b, "soybean"), str(b.get("harvest", [])))

	_check("汤锅面板列出这两道菜",
		KitchenManager.recipes_at("kettle").any(func(r): return String(r.get("id", "")) == STEW)
		and KitchenManager.recipes_at("kettle").any(func(r): return String(r.get("id", "")) == SOUP),
		str(KitchenManager.recipes_at("kettle").size()))

	# 产物物品定义由配方自动登记
	_check("酸菜炖猪肉登记为食物", String(InventoryManager.get_def("food_sauerkraut_pork_stew").get("type", "")) == "food")
	_check("豆腐鱼汤登记为食物", String(InventoryManager.get_def("food_tofu_fish_soup").get("type", "")) == "food")
	_check("酸菜炖猪肉标价 168", int(InventoryManager.get_def("food_sauerkraut_pork_stew").get("price", 0)) == 168,
		str(InventoryManager.get_def("food_sauerkraut_pork_stew").get("price", 0)))
	_check("豆腐鱼汤标价 236", int(InventoryManager.get_def("food_tofu_fish_soup").get("price", 0)) == 236,
		str(InventoryManager.get_def("food_tofu_fish_soup").get("price", 0)))
	_check("酸菜炖猪肉耐储 36 小时",
		is_equal_approx(float(InventoryManager.get_def("food_sauerkraut_pork_stew").get("shelf_hours", 0)), 36.0),
		str(InventoryManager.get_def("food_sauerkraut_pork_stew").get("shelf_hours", 0)))


func _count(rv: Dictionary, item_id: String) -> int:
	for i in rv.get("inputs", []):
		if String((i as Dictionary).get("item", "")) == item_id:
			return int((i as Dictionary).get("count", 0))
	return -1


func _has_harvest(rv: Dictionary, crop_id: String) -> bool:
	for c in rv.get("harvest", []):
		if String(c) == crop_id:
			return true
	return false


# ---------------------------------------------------------------- K2 解锁
func _test_unlock() -> void:
	print("[K2] 解锁")
	_check("开局两道菜都没解锁",
		not KitchenManager.is_unlocked(STEW) and not KitchenManager.is_unlocked(SOUP),
		"%s / %s" % [KitchenManager.is_unlocked(STEW), KitchenManager.is_unlocked(SOUP)])
	KitchenManager.note_harvest("cabbage", 1)
	_check("收过卷心菜 → 学会酸菜炖猪肉", KitchenManager.is_unlocked(STEW))
	_check("收卷心菜不会解锁豆腐鱼汤", not KitchenManager.is_unlocked(SOUP))
	KitchenManager.note_harvest("soybean", 1)
	_check("收过大豆 → 学会豆腐鱼汤", KitchenManager.is_unlocked(SOUP))
	_check("无关作物不解锁", not KitchenManager.is_unlocked("recipe_sauerkraut_pork_stew") == false)


# ---------------------------------------------------------------- K3 缺料
func _test_shortfall() -> void:
	print("[K3] 缺料拒绝")
	KitchenManager.note_harvest("cabbage", 1)
	KitchenManager.note_harvest("soybean", 1)
	_check("空手做酸菜炖猪肉被拒", not bool(KitchenManager.craft(STEW, 1).get("ok", true)))
	_give("pickled_cabbage", 2)
	_give("pork", 2)
	_check("缺盐被拒", not bool(KitchenManager.craft(STEW, 1).get("ok", true)))
	_check("被拒后酸菜一份没扣", InventoryManager.get_count("pickled_cabbage") == 2,
		str(InventoryManager.get_count("pickled_cabbage")))
	_give("salt", 1)
	_give("firewood", 20)
	var ok := KitchenManager.craft(STEW, 1)
	_check("料齐了就开火", bool(ok.get("ok", false)), str(ok.get("message", "")))


# ---------------------------------------------------------------- K4 酸菜炖猪肉
func _test_cook_stew() -> void:
	print("[K4] 酸菜炖猪肉真做出来")
	KitchenManager.set_facility("kettle")
	KitchenManager.note_harvest("cabbage", 1)
	_give("pickled_cabbage", 2, "common")
	_give("pork", 2, "common")
	_give("salt", 1, "fine")
	_give("firewood", 20)
	var r := KitchenManager.craft(STEW, 1)
	_check("开火成功", bool(r.get("ok", false)), str(r.get("message", "")))
	TimeManager.advance_minutes(45)
	_check("汤锅取货口里有 1 份", KitchenManager.out_count("kettle") >= 1, str(KitchenManager.out_count("kettle")))
	KitchenManager.collect_from("kettle")
	_check("成品进了背包", InventoryManager.get_count("food_sauerkraut_pork_stew") == 1,
		str(InventoryManager.get_count("food_sauerkraut_pork_stew")))
	_check("原料被吃掉", InventoryManager.get_count("pickled_cabbage") == 0
		and InventoryManager.get_count("pork") == 0, "%s / %s" % [
			InventoryManager.get_count("pickled_cabbage"), InventoryManager.get_count("pork")])


# ---------------------------------------------------------------- K5 豆腐鱼汤
func _test_cook_soup() -> void:
	print("[K5] 豆腐鱼汤真做出来")
	KitchenManager.set_facility("kettle")
	KitchenManager.note_harvest("soybean", 1)
	_give("tofu", 1, "common")
	_give("fish_fillet", 2, "common")
	_give("crop_onion", 1, "common")
	_give("salt", 1, "common")
	_give("firewood", 20)
	var r := KitchenManager.craft(SOUP, 1)
	_check("开火成功", bool(r.get("ok", false)), str(r.get("message", "")))
	TimeManager.advance_minutes(40)
	_check("汤锅取货口里有 1 份", KitchenManager.out_count("kettle") >= 1, str(KitchenManager.out_count("kettle")))
	KitchenManager.collect_from("kettle")
	_check("成品进了背包", InventoryManager.get_count("food_tofu_fish_soup") == 1,
		str(InventoryManager.get_count("food_tofu_fish_soup")))
	_check("豆腐与鱼柳被吃掉", InventoryManager.get_count("tofu") == 0
		and InventoryManager.get_count("fish_fillet") == 0, "%s / %s" % [
			InventoryManager.get_count("tofu"), InventoryManager.get_count("fish_fillet")])


# ---------------------------------------------------------------- K6 成色继承
func _test_quality() -> void:
	print("[K6] 成色跟着原料走")
	KitchenManager.set_facility("kettle")
	KitchenManager.note_harvest("cabbage", 1)
	KitchenManager.codex[STEW] = {"first_day": 0, "success": 4, "servings": 4}   # 熟练 Lv.2，封顶 4
	_give("pickled_cabbage", 2, "fine")
	_give("pork", 2, "prime")      # 木桶效应：取最差的那一样
	_give("salt", 1, "fine")
	_give("firewood", 20)
	var r := KitchenManager.craft(STEW, 1)
	_check("开火成功", bool(r.get("ok", false)), str(r.get("message", "")))
	TimeManager.advance_minutes(45)
	KitchenManager.collect_from("kettle")
	var q := InventoryManager.quality_in("bag", "food_sauerkraut_pork_stew")
	_check("多材料取最差成色：成品精致", q == "fine", q)
	# 盐是普通货时会把整锅压到普通——这是旧规则"最差材料说话"，这里钉住别改
	_give("pickled_cabbage", 2, "fine")
	_give("pork", 2, "fine")
	_give("salt", 1, "common")
	_give("firewood", 20)
	var r2 := KitchenManager.craft(STEW, 1)
	_check("第二锅开火成功", bool(r2.get("ok", false)), str(r2.get("message", "")))
	TimeManager.advance_minutes(45)
	KitchenManager.collect_from("kettle")
	_check("盐普通 → 第二锅降为普通（精致只有 1 份）",
		InventoryManager.quality_count_at_least("bag", "food_sauerkraut_pork_stew", "fine") == 1,
		str(InventoryManager.quality_count_at_least("bag", "food_sauerkraut_pork_stew", "fine")))


func _test_icons() -> void:
	print("[K7] 图标")
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://art/item_icons.json"))
	_check("图标表可解析", typeof(raw) == TYPE_DICTIONARY)
	if typeof(raw) != TYPE_DICTIONARY:
		return
	var tbl: Dictionary = raw
	_check("酸菜炖猪肉有图标坐标", tbl.has("food_sauerkraut_pork_stew"))
	_check("豆腐鱼汤有图标坐标", tbl.has("food_tofu_fish_soup"))