extends Node
## 蜂产品加工与销路（v1.41.0）
## 覆盖：配方/物品/家具/经济/委托/节庆数据登记、作坊浇蜡烛与熬膏、
##      厨房蜂蜜吐司与蜂王浆蜜饮、蜂蜡膏等级门槛、蜡烛家具舒适度、市场售价。
## 运行：godot --headless --path <project> res://tests/test_bee_products.tscn

var passed := 0
var failed := 0
var lines: Array = []

const CANDLE_RECIPE := "workshop_make_candle"
const SALVE_RECIPE := "workshop_make_salve"
const TOAST_RECIPE := "recipe_honey_toast"
const RJ_DRINK_RECIPE := "recipe_royal_jelly_drink"


func _ready() -> void:
	print("======== 沃野纪事 蜂产品加工测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_data()
	_test_workshop_candle()
	_test_workshop_salve_gate()
	_test_kitchen_toast()
	_test_kitchen_royal_jelly_drink()
	_test_market_and_offers()
	_test_furniture_comfort()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 蜂产品加工通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))


func _fresh() -> void:
	TimeManager.year = 1
	TimeManager.season = 0
	TimeManager.day = 3
	TimeManager.total_minutes = 9 * 60
	TimeManager.world_minutes_total = 3 * 1440 + 9 * 60
	EconomyManager.reset()
	EconomyManager.money = 5000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	ConstructionManager.reset()
	KitchenManager.reset_new_game()
	CraftingManager.tasks.clear()
	CraftingManager.outputs.clear()
	CraftingManager.mastery.clear()


# ---------------------------------------------------------------- B1 数据
func _test_data() -> void:
	print("[B1] 配方与物品登记")
	_fresh()
	var craft: Dictionary = _json("res://data/crafting_recipes.json")
	var ids := {}
	for raw in craft.get("recipes", []):
		ids[String((raw as Dictionary).get("id", ""))] = raw
	_check("作坊有浇蜡烛配方", ids.has(CANDLE_RECIPE))
	_check("作坊有熬蜂蜡膏配方", ids.has(SALVE_RECIPE))
	var candle: Dictionary = ids.get(CANDLE_RECIPE, {})
	_check("浇蜡烛扣 3 蜂蜡、出 1 支蜡烛、45 分钟",
		int((candle.get("cost", [{}]) as Array)[0].get("need", 0)) == 3
		and String(candle.get("out", {}).get("item", "")) == "furniture_candle"
		and int(candle.get("out", {}).get("n", 0)) == 1
		and int(candle.get("minutes", 0)) == 45)
	_check("浇蜡烛在木工台、需要 W1",
		String(candle.get("station", "")) == "workbench" and int(candle.get("requires_level", 0)) == 1)
	var salve: Dictionary = ids.get(SALVE_RECIPE, {})
	var cost_names := []
	for c in salve.get("cost", []):
		cost_names.append(String((c as Dictionary).get("item", "")))
	_check("熬膏要蜂蜡+蜂蜜+野香草，出 2 份",
		cost_names.has("beeswax") and cost_names.has("honey") and cost_names.has("wild_herb")
		and int(salve.get("out", {}).get("n", 0)) == 2)
	_check("熬膏要 W2 工坊", int(salve.get("requires_level", 0)) == 2)

	var kitchen: Dictionary = _json("res://data/recipes.json")
	var kids := {}
	for raw in kitchen.get("recipes", []):
		kids[String((raw as Dictionary).get("id", ""))] = raw
	_check("厨房有蜂蜜黄油吐司", kids.has(TOAST_RECIPE))
	_check("厨房有蜂王浆蜜饮", kids.has(RJ_DRINK_RECIPE))
	var toast: Dictionary = kids.get(TOAST_RECIPE, {})
	var toast_in := []
	for i in toast.get("inputs", []):
		toast_in.append(String((i as Dictionary).get("item", "")))
	_check("吐司要面包+蜂蜜+黄油，68 金/36h",
		toast_in.has("bread") and toast_in.has("honey") and toast_in.has("butter")
		and int(toast.get("price", 0)) == 68 and int(toast.get("shelf_hours", 0)) == 36)
	_check("吐司靠收蜂蜜解锁", String(toast.get("unlock", "")) == "harvest"
		and (toast.get("harvest", []) as Array).has("honey"))
	var rj: Dictionary = kids.get(RJ_DRINK_RECIPE, {})
	var rj_in := []
	for i in rj.get("inputs", []):
		rj_in.append(String((i as Dictionary).get("item", "")))
	_check("蜜饮要蜂王浆+蜂蜜+牛奶，138 金/24h",
		rj_in.has("royal_jelly") and rj_in.has("honey") and rj_in.has("milk")
		and int(rj.get("price", 0)) == 138 and int(rj.get("shelf_hours", 0)) == 24)

	var items: Variant = _json("res://data/items.json")
	var special := {}
	var furniture := {}
	for raw in (items as Dictionary).get("special", []):
		special[String((raw as Dictionary).get("id", ""))] = raw
	for raw in (items as Dictionary).get("furniture", []):
		furniture[String((raw as Dictionary).get("id", ""))] = raw
	_check("蜂蜡膏登记为 special / 48 金 / 不腐坏", special.has("beeswax_salve")
		and String(special["beeswax_salve"].get("type", "")) == "special"
		and int(special["beeswax_salve"].get("price", 0)) == 48
		and not special["beeswax_salve"].has("shelf_hours"))
	_check("蜂蜡烛登记为家具 / 120 金 / 1 格", furniture.has("furniture_candle")
		and int(furniture["furniture_candle"].get("price", 0)) == 120
		and String(furniture["furniture_candle"].get("sprite", "")) == "candle_bee")
	var icons: Dictionary = _json("res://art/item_icons.json")
	_check("蜂蜡膏有图标映射", icons.has("beeswax_salve"))
	var interior: Dictionary = _json("res://art/interior.json")
	_check("室内图集有蜡烛帧", interior.has("candle_bee"))


# ---------------------------------------------------------------- B2 作坊：浇蜡烛
func _test_workshop_candle() -> void:
	print("[B2] 作坊浇蜂蜡烛")
	_fresh()
	var no_mat := CraftingManager.start(CANDLE_RECIPE)
	_check("没有蜂蜡开不了工", not bool(no_mat.get("ok", false)))
	WorkshopManager.apply_upgrade(1)
	_check("工坊升到 W1 才能做木工活", int(WorkshopManager.level) >= 1)
	InventoryManager.add_to("warehouse", "beeswax", 5)
	_check("仓库里的蜂蜡算作料", int(InventoryManager.count_in("warehouse", "beeswax")) >= 5)
	var start := CraftingManager.start(CANDLE_RECIPE)
	_check("有蜂蜡就能开工", bool(start.get("ok", false)), String(start.get("message", "")))
	_check("开工扣 3 份蜂蜡（仓库优先）", InventoryManager.count_in("warehouse", "beeswax") == 2)
	_check("任务进队 1 单", CraftingManager.tasks.size() == 1)
	var task: Dictionary = CraftingManager.tasks[0]
	_check("任务挂的是蜡烛配方", String(task.get("recipe", "")) == CANDLE_RECIPE)
	_check("剩余 45 分钟", int(task.get("remaining", 0)) == 45)
	_check("成品还没进背包", InventoryManager.get_count("furniture_candle") == 0)
	# 推进 44 分钟还没好，第 45 分钟才落成品
	TimeManager.advance_minutes(44)
	_check("不到时间没有成品", CraftingManager.outputs.is_empty())
	TimeManager.advance_minutes(1)
	_check("到点产出一支蜂蜡烛", CraftingManager.outputs.size() == 1
		and String((CraftingManager.outputs[0] as Dictionary).get("item", "")) == "furniture_candle")
	var col := CraftingManager.collect()
	_check("取货拿到蜂蜡烛", bool(col.get("ok", false)) and InventoryManager.get_count("furniture_candle") == 1)
	_check("取完队列清空", CraftingManager.outputs.is_empty())
	# 再补 3 份蜂蜡正好够第二支（原先剩 2，补后 5，扣完剩 2）；第三支必然被拒
	InventoryManager.add_to("warehouse", "beeswax", 3)
	CraftingManager.start(CANDLE_RECIPE)
	_check("第二次开工后再扣 3 份蜂蜡", InventoryManager.count_in("warehouse", "beeswax") == 2,
		str(InventoryManager.count_in("warehouse", "beeswax")))
	var third := CraftingManager.start(CANDLE_RECIPE)
	_check("蜂蜡见底后不能空手浇蜡烛", not bool(third.get("ok", false)))


# ---------------------------------------------------------------- B3 作坊：熬膏等级门槛
func _test_workshop_salve_gate() -> void:
	print("[B3] 熬蜂蜡膏的工坊等级")
	_fresh()
	InventoryManager.add_to("warehouse", "beeswax", 4)
	InventoryManager.add_to("warehouse", "honey", 4)
	InventoryManager.add_to("warehouse", "wild_herb", 4)
	var reason := CraftingManager.lock_reason(SALVE_RECIPE)
	var lvl := 0
	if WorkshopManager != null:
		lvl = int(WorkshopManager.level)
	if lvl < 2:
		_check("工坊不到 W2 时提示等级门槛", reason.contains("W2"), reason)
		_check("工坊不到 W2 时开不了熬膏", not bool(CraftingManager.can_start(SALVE_RECIPE).get("ok", false)))
	else:
		_check("工坊已到 W2，可以熬膏", bool(CraftingManager.can_start(SALVE_RECIPE).get("ok", false)), reason)
	# 蜂蜡膏本身是可卖的手工货，材料不够时也要能说清缺什么
	InventoryManager.remove_from("warehouse", "wild_herb", 4)
	var chk := CraftingManager.can_start(SALVE_RECIPE)
	if lvl >= 2:
		_check("缺野香草时提示材料不够", not bool(chk.get("ok", false))
			and String(chk.get("message", "")).contains("野香草"), String(chk.get("message", "")))


# ---------------------------------------------------------------- B4 厨房：蜂蜜吐司
func _test_kitchen_toast() -> void:
	print("[B4] 蜂蜜黄油吐司")
	_fresh()
	_check("没采过蜂蜜时吐司没解锁", not KitchenManager.is_unlocked(TOAST_RECIPE))
	KitchenManager.note_harvest("honey", 2)
	_check("采过蜂蜜后解锁吐司", KitchenManager.is_unlocked(TOAST_RECIPE))
	InventoryManager.add_item("bread", 2)
	InventoryManager.add_item("honey", 2)
	InventoryManager.add_item("butter", 2)
	InventoryManager.add_item("firewood", 10)
	var can := KitchenManager.can_craft(TOAST_RECIPE, 1, "stove")
	_check("材料齐了能开锅", bool(can.get("ok", false)), String(can.get("reason", "")))
	var res := KitchenManager.craft(TOAST_RECIPE, 1, "stove")
	_check("开工成功", bool(res.get("ok", false)), String(res.get("message", "")))
	_check("面包/蜂蜜/黄油各扣 1", InventoryManager.get_count("bread") == 1
		and InventoryManager.get_count("honey") == 1 and InventoryManager.get_count("butter") == 1)
	TimeManager.advance_minutes(KitchenManager.minutes_for(TOAST_RECIPE, 1))
	var got := KitchenManager.collect_from("stove")
	_check("取到蜂蜜黄油吐司", got >= 1)
	var in_bag := InventoryManager.get_count("food_honey_toast") + InventoryManager.count_in("bag", "food_honey_toast")
	_check("吐司进了背包", in_bag >= 1, str(in_bag))


# ---------------------------------------------------------------- B5 厨房：蜂王浆蜜饮
func _test_kitchen_royal_jelly_drink() -> void:
	print("[B5] 蜂王浆蜜饮")
	_fresh()
	KitchenManager.note_harvest("royal_jelly", 1)
	_check("拿到蜂王浆后解锁蜜饮", KitchenManager.is_unlocked(RJ_DRINK_RECIPE))
	InventoryManager.add_item("royal_jelly", 2)
	InventoryManager.add_item("honey", 2)
	InventoryManager.add_item("milk", 2)
	InventoryManager.add_item("firewood", 10)
	var blocked := KitchenManager.can_craft(RJ_DRINK_RECIPE, 1, "kettle")
	_check("没扩建时汤锅没装、做不了蜜饮", not bool(blocked.get("ok", false))
		and String(blocked.get("reason", "")).contains("还没装"), String(blocked.get("reason", "")))
	KitchenManager.apply_kitchen_extension(1)
	var can := KitchenManager.can_craft(RJ_DRINK_RECIPE, 1, "kettle")
	_check("扩建后汤锅能煮蜜饮", bool(can.get("ok", false)), String(can.get("reason", "")))
	var res := KitchenManager.craft(RJ_DRINK_RECIPE, 1, "kettle")
	_check("蜜饮开工成功", bool(res.get("ok", false)), String(res.get("message", "")))
	_check("蜂王浆/蜂蜜/牛奶各扣 1", InventoryManager.get_count("royal_jelly") == 1
		and InventoryManager.get_count("honey") == 1 and InventoryManager.get_count("milk") == 1)
	TimeManager.advance_minutes(KitchenManager.minutes_for(RJ_DRINK_RECIPE, 1))
	var got := KitchenManager.collect_from("kettle")
	_check("取到蜂王浆蜜饮", got >= 1)
	_check("蜜饮进了背包", InventoryManager.get_count("food_royal_jelly_drink") >= 1)


# ---------------------------------------------------------------- B6 市场与委托
func _test_market_and_offers() -> void:
	print("[B6] 市场售价 / 村镇委托 / 节庆需求")
	_fresh()
	InventoryManager.add_item("honey", 10)
	InventoryManager.add_item("beeswax_salve", 4)
	var honey_entry := EconomyManager.catalog_entry("honey")
	_check("蜂蜜进了经济目录且可卖", not honey_entry.is_empty()
		and bool(honey_entry.get("sellable", false)) and int(honey_entry.get("base_sell", 0)) == 26)
	var honey_q := MarketManager.quote("honey", 1, "sell")
	_check("蜂蜜有市场报价（26 金上下浮动）", int(honey_q.get("unit", 0)) >= 20 and int(honey_q.get("unit", 0)) <= 30,
		str(honey_q.get("unit", 0)))
	var salve_entry := EconomyManager.catalog_entry("beeswax_salve")
	_check("蜂蜡膏进了经济目录且 48 金可卖", bool(salve_entry.get("sellable", false))
		and int(salve_entry.get("base_sell", 0)) == 48)
	var toast_entry := EconomyManager.catalog_entry("food_honey_toast")
	_check("蜂蜜吐司有市场价 68 金", int(toast_entry.get("base_sell", 0)) == 68)
	var rj_entry := EconomyManager.catalog_entry("food_royal_jelly_drink")
	_check("蜂王浆蜜饮有市场价 138 金", int(rj_entry.get("base_sell", 0)) == 138)
	_check("蜂蜡烛可以在家具店买到", bool(EconomyManager.catalog_entry("furniture_candle").get("buyable", false)))

	var comm: Dictionary = (_json("res://data/town_commissions.json") as Dictionary).get("templates", {})
	_check("广场灯座委托仍在", comm.has("apiary_wax_order"))
	_check("杂货铺蜡烛委托仍在", comm.has("pantry_candles"))
	var wax: Dictionary = comm.get("apiary_wax_order", {})
	var wax_pool: Array = wax.get("pool", [])
	var has_wax := false
	for raw in wax_pool:
		var e: Dictionary = raw
		if String(e.get("id", "")) == "beeswax" and int(e.get("unit", 0)) == 42:
			has_wax = true
	_check("蜂蜡进了委托池且单价 42", has_wax, str(wax_pool))
	var candle: Dictionary = comm.get("pantry_candles", {})
	var candle_pool: Array = candle.get("pool", [])
	var has_candle := false
	for raw in candle_pool:
		var e: Dictionary = raw
		if String(e.get("id", "")) == "furniture_candle" and int(e.get("unit", 0)) == 120:
			has_candle = true
	_check("蜂蜡烛进了委托池且单价 120", has_candle, str(candle_pool))

	var fest: Dictionary = FestivalManager.get_def("honey_fair")
	_check("新增早春蜂蜜集", not fest.is_empty())
	_check("蜂蜜集在春 7 日", int(fest.get("season", -1)) == 0 and int(fest.get("day", -1)) == 7)
	var offering: Dictionary = fest.get("offering", {})
	_check("蜂蜜集收 3 蜂蜜 + 1 支蜡烛", int(offering.get("honey", 0)) == 3
		and int(offering.get("furniture_candle", 0)) == 1)
	_check("蜂蜜要 fine 以上", String((fest.get("min_quality", {}) as Dictionary).get("honey", "")) == "fine")
	_check("祭品行读得出两条", FestivalManager.offering_lines("honey_fair").size() == 2)


# ---------------------------------------------------------------- B7 蜡烛家具
func _test_furniture_comfort() -> void:
	print("[B7] 蜂蜡烛当家具")
	_check("蜡烛算家具", RoomStateManager.is_furniture("furniture_candle"))
	var fdef := RoomStateManager.furniture_def("furniture_candle")
	_check("家具定义 1 格 / 120 金", int((fdef.get("size", [0]) as Array)[0]) == 1
		and int(fdef.get("price", 0)) == 120)
	var c := RoomStateManager.furniture_comfort("furniture_candle", "common")
	_check("摆一支普通成色蜡烛就有舒适度", c >= 1, str(c))
	var c2 := RoomStateManager.furniture_comfort("furniture_candle", "perfect")
	_check("成色好的蜡烛舒适度不低于普通", c2 >= c, "%d vs %d" % [c2, c])