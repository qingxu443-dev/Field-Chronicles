extends Node
## v1.7 每设备独立队列与取货口
## 语义：料理台与炉灶各自有工位、各自有取货口；成品先进取货口，玩家走到设备旁主动领取；
##      在烧的那锅可以倒掉，但材料不退；旧档没有 facility 字段的任务按菜谱归属补全。
## 运行：godot --headless --path <project> res://tests/test_kitchen_facilities.tscn

const SALAD := "recipe_lettuce_salad"        # 料理台菜
const ROAST_CORN := "recipe_roasted_corn"    # 炉灶菜

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 厨房设备队列与取货口测试（v1.7）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_fresh()
	_test_facility_split()
	_fresh()
	_test_parallel_across_devices()
	_fresh()
	_test_out_containers()
	_fresh()
	_test_collect_only_own()
	_fresh()
	_test_abandon()
	_fresh()
	_test_legacy_task()
	_fresh()
	_test_full_out_blocks()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 设备队列通过 %d / 失败 %d ========" % [passed, failed])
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
	TimeManager.year = 1
	TimeManager.total_minutes = 8 * 60
	TimeManager.world_minutes_total = 8 * 60
	EconomyManager.reset()
	EconomyManager.money = 6000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	ConstructionManager.reset()
	KitchenManager.reset_new_game()
	KitchenManager.set_facility("counter")


func _stock() -> void:
	InventoryManager.add_item("crop_lettuce", 40)
	InventoryManager.add_item("crop_corn", 40)
	# V1.8 起明火设备要烧柴：这一套测的是队列与取货口，先把柴备足，
	# 燃料规则本身在 test_kitchen_fuel 里单独验
	InventoryManager.add_item("firewood", 40)
	KitchenManager.note_harvest("corn", 1)


# ---------------------------------------------------------------- 设备归属
func _test_facility_split() -> void:
	print("[F1] 菜按设备归属，站错设备做不了")
	_stock()
	_check("两个设施都有一台自己的工位", KitchenManager.slots_of("counter") == 1 and KitchenManager.slots_of("stove") == 1)
	var r := KitchenManager.craft(ROAST_CORN, 1, "counter")
	_check("在料理台上做烤玉米被拒", not bool(r.get("ok", true)), String(r.get("message", "")))
	_check("被拒不扣料", InventoryManager.get_count("crop_corn") == 40, str(InventoryManager.get_count("crop_corn")))
	# 不传设施时按菜谱自动归属，测试与脚本调用不会因为没 set_facility 而串设备
	var r2 := KitchenManager.craft(ROAST_CORN, 1)
	_check("不传设施也能按菜谱落到炉灶", bool(r2.get("ok", false)), String(r2.get("message", "")))
	var q := KitchenManager.queue_of("stove")
	_check("任务记在炉灶上", q.size() == 1, str(q.size()))
	_check("料理台队列仍是空的", KitchenManager.queue_of("counter").is_empty())
	_check("烤玉米不占料理台工位", KitchenManager.free_slots_of("counter") == 1)


# ---------------------------------------------------------------- 两设备并行
func _test_parallel_across_devices() -> void:
	print("[F2] 两台设备各烧各的，互不阻断")
	_stock()
	var a := KitchenManager.craft(SALAD, 1, "counter")
	var b := KitchenManager.craft(ROAST_CORN, 1, "stove")
	_check("料理台开锅成功", bool(a.get("ok", false)), String(a.get("message", "")))
	_check("炉灶同时开锅成功", bool(b.get("ok", false)), String(b.get("message", "")))
	_check("两台设备各占一个工位",
		KitchenManager.busy_count("counter") == 1 and KitchenManager.busy_count("stove") == 1)
	_check("两台设备都满了",
		KitchenManager.free_slots_of("counter") == 0 and KitchenManager.free_slots_of("stove") == 0)
	var c := KitchenManager.craft(SALAD, 1, "counter")
	_check("料理台满了再开一锅被拒", not bool(c.get("ok", true)))
	# 沙拉与烤玉米时长不同：先出沙拉，炉灶不受影响。时长取自配置，别写死
	var salad_m := KitchenManager.minutes_for(SALAD, 1)
	var corn_m := KitchenManager.minutes_for(ROAST_CORN, 1)
	_check("两道菜时长不同（用于验证互不干扰）", salad_m != corn_m, "%d/%d" % [salad_m, corn_m])
	TimeManager.advance_minutes(salad_m)
	_check("沙拉先出锅", KitchenManager.out_count("counter") == 1, str(KitchenManager.out_count("counter")))
	_check("炉灶还在烧", KitchenManager.busy_count("stove") == 1)
	_check("料理台工位已释放", KitchenManager.free_slots_of("counter") == 1)
	TimeManager.advance_minutes(maxi(0, corn_m - salad_m))
	_check("烤玉米随后出锅", KitchenManager.out_count("stove") == 1, str(KitchenManager.out_count("stove")))
	_check("两支队列都空了", KitchenManager.task_list().is_empty())


# ---------------------------------------------------------------- 取货口独立
func _test_out_containers() -> void:
	print("[F3] 成品进各自取货口，不串也不直接进背包")
	_stock()
	KitchenManager.craft(SALAD, 2, "counter")
	TimeManager.advance_minutes(10)
	_check("沙拉落进料理台取货口", InventoryManager.count_in("kitchen_counter_out", "food_lettuce_salad") == 2,
		str(InventoryManager.count_in("kitchen_counter_out", "food_lettuce_salad")))
	_check("炉灶取货口没有沙拉", InventoryManager.count_in("kitchen_stove_out", "food_lettuce_salad") == 0)
	_check("背包里也没有沙拉", InventoryManager.count_in("bag", "food_lettuce_salad") == 0)
	KitchenManager.craft(ROAST_CORN, 1, "stove")
	TimeManager.advance_minutes(KitchenManager.minutes_for(ROAST_CORN, 1))
	_check("烤玉米落进炉灶取货口", InventoryManager.count_in("kitchen_stove_out", "food_roasted_corn") == 1,
		str(InventoryManager.count_in("kitchen_stove_out", "food_roasted_corn")))
	_check("料理台取货口没有烤玉米", InventoryManager.count_in("kitchen_counter_out", "food_roasted_corn") == 0)
	_check("取货口计数分开统计",
		KitchenManager.out_count("counter") == 2 and KitchenManager.out_count("stove") == 1)


# ---------------------------------------------------------------- 只领自己
func _test_collect_only_own() -> void:
	print("[F4] 在料理台只能收料理台的取货口")
	_stock()
	KitchenManager.craft(SALAD, 1, "counter")
	KitchenManager.craft(ROAST_CORN, 1, "stove")
	TimeManager.advance_minutes(maxi(KitchenManager.minutes_for(SALAD, 1), KitchenManager.minutes_for(ROAST_CORN, 1)))
	var got := KitchenManager.collect_from("counter")
	_check("收取的是沙拉 1 份", got == 1, str(got))
	_check("背包拿到沙拉", InventoryManager.count_in("bag", "food_lettuce_salad") == 1)
	_check("烤玉米还在炉灶取货口", KitchenManager.out_count("stove") == 1)
	_check("背包没拿到烤玉米", InventoryManager.count_in("bag", "food_roasted_corn") == 0)
	var got2 := KitchenManager.collect_from("stove")
	_check("再收炉灶拿到烤玉米", got2 == 1, str(got2))
	_check("两个取货口都空了",
		KitchenManager.out_count("counter") == 0 and KitchenManager.out_count("stove") == 0)


# ---------------------------------------------------------------- 倒掉
func _test_abandon() -> void:
	print("[F5] 在烧的那锅可以倒掉，材料不退")
	_stock()
	KitchenManager.craft(ROAST_CORN, 2, "stove")
	var before := InventoryManager.get_count("crop_corn")
	_check("玉米已扣料", before == 36, str(before))
	var r := KitchenManager.abandon(ROAST_CORN, "stove")
	_check("倒掉成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("队列清空", KitchenManager.queue_of("stove").is_empty())
	_check("工位立刻释放", KitchenManager.free_slots_of("stove") == 1)
	_check("材料不返还", InventoryManager.get_count("crop_corn") == 36, str(InventoryManager.get_count("crop_corn")))
	_check("倒掉的锅不产出成品", KitchenManager.out_count("stove") == 0)
	var bad := KitchenManager.abandon(ROAST_CORN, "stove")
	_check("重复倒掉返回失败", not bool(bad.get("ok", true)))


# ---------------------------------------------------------------- 旧档兼容
func _test_legacy_task() -> void:
	print("[F6] 旧档任务没有设施字段也能继续烧")
	_stock()
	# 手写一条 v27 时代的任务：只有菜谱/份数/分钟，没有 facility
	var legacy := {
		"unlocked": ["recipe_lettuce_salad"],
		"harvested": {},
		"tasks": [{"recipe_id": ROAST_CORN, "batches": 1, "minutes_left": 3, "minutes_total": 6}],
	}
	KitchenManager.deserialize(legacy)
	_check("旧任务读进来了", KitchenManager.task_list().size() == 1)
	_check("按菜谱归到炉灶", KitchenManager.busy_count("stove") == 1, str(KitchenManager.busy_count("stove")))
	_check("不占料理台", KitchenManager.busy_count("counter") == 0)
	TimeManager.advance_minutes(3)
	_check("旧任务照样出锅", KitchenManager.out_count("stove") == 1, str(KitchenManager.out_count("stove")))
	_check("旧任务成品也进取货口",
		InventoryManager.count_in("bag", "food_roasted_corn") == 0)


# ---------------------------------------------------------------- 取货口满
func _test_full_out_blocks() -> void:
	print("[F7] 取货口塞满后不让开锅，避免做好无处放")
	_stock()
	# 取货口 8 格：用 8 种不同食物占满（每种一格）
	# 必须用「沙拉以外」的 8 种食物占满 8 格：同种物品可以在自己那格继续叠加，
	# 只有占满 8 种才真正触发 can_accept 拒绝
	var filler := [
		"food_tomato_lettuce_salad", "food_roasted_corn", "food_roasted_potato",
		"food_carrot_potato_pan", "food_pumpkin_mash", "food_strawberry_bowl",
		"food_farm_vegetable_stew", "food_mutton_stew",
	]
	for it in filler:
		InventoryManager.add_to("kitchen_counter_out", String(it), 1, "test")
	var c = InventoryManager.get_container("kitchen_counter_out")
	_check("取货口已占 8 格", c.used_slots() == 8, str(c.used_slots()))
	KitchenManager.set_facility("counter")
	var r := KitchenManager.craft(SALAD, 1, "counter")
	_check("取货口满时拒绝开锅", not bool(r.get("ok", true)), String(r.get("message", "")))
	_check("被拒不扣料", InventoryManager.get_count("crop_lettuce") == 40)
	KitchenManager.collect_from("counter")
	var r2 := KitchenManager.craft(SALAD, 1, "counter")
	_check("收走之后能继续做", bool(r2.get("ok", false)), String(r2.get("message", "")))