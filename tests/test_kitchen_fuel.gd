extends Node
## 四台设备 + 燃料（V1.8）
##
## 验收点：扩建前只有料理台与炉灶；扩建后烤炉与汤锅装得上；
## 明火设备没柴不开锅、开锅扣柴、倒掉不退柴；料理台永远不烧柴。

const COUNTER := "counter"
const STOVE := "stove"
const OVEN := "oven"
const KETTLE := "kettle"
const BAKED := "recipe_baked_potato"     # oven 20 分钟
const SOUP := "recipe_tomato_soup"       # kettle 18 分钟
const SALAD := "recipe_lettuce_salad"    # counter 5 分钟
const CORN := "recipe_roasted_corn"      # stove 8 分钟

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 厨房设备与燃料测试 ========")
	TimeManager.running = false
	_fresh()
	_test_defs()
	_fresh()
	_test_expansion_gate()
	_fresh()
	_test_fuel_rules()
	_fresh()
	_test_fuel_spend()
	_fresh()
	_test_abandon_keeps_fuel()
	_fresh()
	_test_new_recipes()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 厨房设备通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.total_minutes = 8 * 60
	TimeManager.world_minutes_total = 8 * 60
	EconomyManager.reset()
	EconomyManager.money = 9000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	ConstructionManager.reset()
	KitchenManager.reset_new_game()


func _stock_food() -> void:
	InventoryManager.add_item("crop_potato", 10)
	InventoryManager.add_item("crop_tomato", 10)
	InventoryManager.add_item("crop_lettuce", 10)
	InventoryManager.add_item("crop_corn", 10)
	InventoryManager.add_item("butter", 10)
	# 菜谱是"先收过一次这种作物才学会"，测试里直接补收获记录，
	# 否则断言会一直卡在"还没学会这道菜"上，看不出燃料逻辑对不对
	for c in ["potato", "tomato", "corn", "lettuce", "strawberry", "wheat", "pumpkin"]:
		KitchenManager.note_harvest(String(c), 1)


# ---------------------------------------------------------------- V1 定义
func _test_defs() -> void:
	print("[V1] 设施定义")
	_check("七台设备都在表里", KitchenManager.facility_ids().size() == 7, str(KitchenManager.facility_ids()))
	_check("料理台不烧柴", not KitchenManager.needs_fuel(COUNTER))
	_check("炉灶烧柴", KitchenManager.needs_fuel(STOVE))
	_check("烤炉烧柴", KitchenManager.needs_fuel(OVEN))
	_check("汤锅烧柴", KitchenManager.needs_fuel(KETTLE))
	_check("四台设备各有各的取货口",
		KitchenManager.out_container(COUNTER) == "kitchen_counter_out"
		and KitchenManager.out_container(STOVE) == "kitchen_stove_out"
		and KitchenManager.out_container(OVEN) == "kitchen_oven_out"
		and KitchenManager.out_container(KETTLE) == "kitchen_kettle_out")
	_check("烤炉取货口是可用的容器", InventoryManager.get_container("kitchen_oven_out") != null)
	_check("汤锅取货口是可用的容器", InventoryManager.get_container("kitchen_kettle_out") != null)
	# 燃料按文档冻结值：炉灶 30 / 烤炉 40 / 汤锅 20 分钟一根
	_check("炉灶 30 分钟一根柴", KitchenManager.fuel_cost(STOVE, 30) == 1)
	_check("炉灶 31 分钟要两根", KitchenManager.fuel_cost(STOVE, 31) == 2)
	_check("烤炉 40 分钟一根柴", KitchenManager.fuel_cost(OVEN, 40) == 1)
	_check("汤锅 20 分钟一根柴", KitchenManager.fuel_cost(KETTLE, 20) == 1)
	_check("料理台不耗柴", KitchenManager.fuel_cost(COUNTER, 999) == 0)


# ---------------------------------------------------------------- V2 扩建门槛
func _test_expansion_gate() -> void:
	print("[V2] 扩建才装得上新设备")
	_check("没扩建只有五台不需扩建的设备", KitchenManager.built_facilities().size() == 5,
		str(KitchenManager.built_facilities().size()))
	_check("没扩建时烤炉没装", not KitchenManager.is_built(OVEN))
	_check("没扩建时汤锅没装", not KitchenManager.is_built(KETTLE))
	_stock_food()
	InventoryManager.add_item("firewood", 20)
	var r := KitchenManager.craft(BAKED, 1, OVEN)
	_check("没扩建不能开烤炉", not bool(r.get("ok", true)), String(r.get("message", "")))
	_check("被拒也不扣料", InventoryManager.get_count("crop_potato") == 10,
		str(InventoryManager.get_count("crop_potato")))
	_check("被拒也不扣柴", KitchenManager.fuel_stock(OVEN) == 20, str(KitchenManager.fuel_stock(OVEN)))
	KitchenManager.apply_kitchen_extension(1)
	_check("扩建后七台设备都能用", KitchenManager.built_facilities().size() == 7,
		str(KitchenManager.built_facilities().size()))
	_check("扩建后烤炉装上了", KitchenManager.is_built(OVEN))
	_check("扩建后汤锅装上了", KitchenManager.is_built(KETTLE))


# ---------------------------------------------------------------- V3 燃料规则
func _test_fuel_rules() -> void:
	print("[V3] 没柴不开锅")
	KitchenManager.apply_kitchen_extension(1)
	_stock_food()
	_check("手上没有柴", KitchenManager.fuel_stock(STOVE) == 0, str(KitchenManager.fuel_stock(STOVE)))
	var r := KitchenManager.can_craft(CORN, 1, STOVE)
	_check("没柴时炉灶开不了锅", not bool(r.get("ok", true)), String(r.get("reason", "")))
	_check("拒绝理由提到柴", String(r.get("reason", "")).contains("柴"), String(r.get("reason", "")))
	var r2 := KitchenManager.craft(CORN, 1, STOVE)
	_check("真开锅也被拦", not bool(r2.get("ok", true)))
	_check("被拦后没扣玉米", InventoryManager.get_count("crop_corn") == 10,
		str(InventoryManager.get_count("crop_corn")))
	# 料理台不用火，没柴照样能拌沙拉
	var r3 := KitchenManager.craft(SALAD, 1, COUNTER)
	_check("没柴也能用料理台", bool(r3.get("ok", false)), String(r3.get("message", "")))
	# 柴放在仓库也算数，不逼玩家先搬进背包
	InventoryManager.add_to("warehouse", "firewood", 3)
	_check("仓库里的柴也算", KitchenManager.fuel_stock(STOVE) == 3, str(KitchenManager.fuel_stock(STOVE)))
	_check("有柴就能开锅", bool(KitchenManager.can_craft(CORN, 1, STOVE).get("ok", false)))


# ---------------------------------------------------------------- V4 扣柴
func _test_fuel_spend() -> void:
	print("[V4] 开锅扣柴")
	KitchenManager.apply_kitchen_extension(1)
	_stock_food()
	InventoryManager.add_item("firewood", 10)
	var before := KitchenManager.fuel_stock(STOVE)
	var r := KitchenManager.craft(CORN, 3, STOVE)
	_check("三份烤玉米开锅成功", bool(r.get("ok", false)), String(r.get("message", "")))
	# 烤玉米 8 分钟/份 × 3 = 24 分钟，24 ≤ 30 → 还是 1 根
	var used := before - KitchenManager.fuel_stock(STOVE)
	_check("24 分钟只烧 1 根", used == 1, str(used))
	_check("扣的是同一批柴", KitchenManager.fuel_stock(STOVE) == before - 1,
		"%d→%d" % [before, KitchenManager.fuel_stock(STOVE)])
	# 5 份 × 8 = 40 分钟 → 40/30 上取整 = 2 根
	var before2 := KitchenManager.fuel_stock(STOVE)
	KitchenManager.apply_kitchen_extension(1)
	KitchenManager.abandon(CORN, STOVE)
	InventoryManager.add_item("crop_corn", 10)
	var r2 := KitchenManager.craft(CORN, 5, STOVE)
	_check("五份开锅成功", bool(r2.get("ok", false)), String(r2.get("message", "")))
	var used2 := before2 - KitchenManager.fuel_stock(STOVE)
	_check("40 分钟烧 2 根", used2 == 2, str(used2))
	# 柴不够就不开锅，不能"先做后欠"
	InventoryManager.remove_from("bag", "firewood", InventoryManager.count_in("bag", "firewood"))
	InventoryManager.remove_from("warehouse", "firewood", InventoryManager.count_in("warehouse", "firewood"))
	KitchenManager.abandon(CORN, STOVE)
	var r3 := KitchenManager.craft(CORN, 5, STOVE)
	_check("柴光了一件也开不了", not bool(r3.get("ok", true)), String(r3.get("message", "")))


# ---------------------------------------------------------------- V5 倒掉不退柴
func _test_abandon_keeps_fuel() -> void:
	print("[V5] 倒掉不退柴")
	KitchenManager.apply_kitchen_extension(1)
	_stock_food()
	InventoryManager.add_item("firewood", 5)
	var before := KitchenManager.fuel_stock(STOVE)
	KitchenManager.craft(CORN, 1, STOVE)
	var after_cook := KitchenManager.fuel_stock(STOVE)
	_check("开锅时已经烧掉一根", after_cook == before - 1, "%d→%d" % [before, after_cook])
	KitchenManager.abandon(CORN, STOVE)
	_check("倒掉后柴不回来", KitchenManager.fuel_stock(STOVE) == after_cook,
		str(KitchenManager.fuel_stock(STOVE)))
	_check("倒掉后工位空出来", KitchenManager.free_slots_of(STOVE) == 2,
		str(KitchenManager.free_slots_of(STOVE)))


# ---------------------------------------------------------------- V6 新菜
func _test_new_recipes() -> void:
	print("[V6] 新设备的新菜")
	KitchenManager.apply_kitchen_extension(1)
	_stock_food()
	InventoryManager.add_item("firewood", 20)
	InventoryManager.add_item("cream", 5)
	InventoryManager.add_item("honey", 5)
	InventoryManager.add_item("sugar", 5)
	InventoryManager.add_item("crop_strawberry", 10)
	InventoryManager.add_item("crop_wheat", 10)
	InventoryManager.add_item("crop_pumpkin", 5)
	_check("烤炉有十五道菜", KitchenManager.recipes_at(OVEN).size() == 15, str(KitchenManager.recipes_at(OVEN).size()))
	_check("汤锅有十一道菜", KitchenManager.recipes_at(KETTLE).size() == 11, str(KitchenManager.recipes_at(KETTLE).size()))
	var r := KitchenManager.craft(BAKED, 1, OVEN)
	_check("烤炉能开锅", bool(r.get("ok", false)), String(r.get("message", "")))
	TimeManager.advance_minutes(KitchenManager.minutes_for(BAKED, 1))
	_check("烤好的土豆落进烤炉取货口", KitchenManager.out_count(OVEN) == 1,
		str(KitchenManager.out_count(OVEN)))
	_check("炉灶取货口没被污染", KitchenManager.out_count(STOVE) == 0)
	_check("领取进背包", KitchenManager.collect_from(OVEN) == 1)
	var r2 := KitchenManager.craft(SOUP, 1, KETTLE)
	_check("汤锅能开锅", bool(r2.get("ok", false)), String(r2.get("message", "")))
	TimeManager.advance_minutes(KitchenManager.minutes_for(SOUP, 1))
	_check("汤落进汤锅取货口", KitchenManager.out_count(KETTLE) == 1, str(KitchenManager.out_count(KETTLE)))
	# 新菜也能进图鉴
	_check("图鉴记下了新菜", int(KitchenManager.codex.get(BAKED, {}).get("success", 0)) == 1,
		str(KitchenManager.codex.get(BAKED, {})))
	# 配方表整体没被写坏
	_check("配方总数 66", KitchenManager.recipe_ids().size() == 66, str(KitchenManager.recipe_ids().size()))
	var counter_has_new := false
	for d in KitchenManager.recipes_at(COUNTER):
		if String((d as Dictionary).get("facility", "")) != COUNTER:
			counter_has_new = true
	_check("料理台没混进别的设备的菜", not counter_has_new)
	_check("料理台至少还有原来那几道", KitchenManager.recipes_at(COUNTER).size() >= 3,
		str(KitchenManager.recipes_at(COUNTER).size()))