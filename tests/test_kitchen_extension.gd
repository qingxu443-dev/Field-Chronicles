extends Node
## 厨房扩展（house_kitchen_extension）测试
## 规格：《08｜室内环境、季节与住宅扩建规格》§9.3 厨房扩展（复用 KitchenManager）
## 语义：扩展只增加并行灶位（1→2），不凭空送菜、不改食谱成本；旧存档单任务要能读进来。
## 运行：godot --headless --path <project> res://tests/test_kitchen_extension.tscn

const SALAD := "recipe_lettuce_salad"

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 厨房扩展测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_test_config()
	_fresh()
	_test_single_slot()
	_fresh()
	_test_extension_slots()
	_fresh()
	_test_construction()
	_fresh()
	_test_save_compat()
	_fresh()
	_test_ui()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 厨房扩展通过 %d / 失败 %d ========" % [passed, failed])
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
	InteriorEnvironment.reset()
	ConstructionManager.reset()
	KitchenManager.reset_new_game()
	BuildingManager.deserialize({"placements": []})


func _stock() -> void:
	InventoryManager.add_item("crop_lettuce", 20)


# ---------------------------------------------------------------- K1 配置
func _test_config() -> void:
	print("[K1] 工程配置")
	var p := ConstructionManager.project("house_kitchen_extension")
	_check("厨房扩展工程已登记", not p.is_empty())
	_check("效果类型是 kitchen_extension", String(p.get("effect", {}).get("type", "")) == "kitchen_extension")
	_check("效果只加 1 个灶位", int(p.get("effect", {}).get("slots", 0)) == 1)
	_check("依赖东厢扩建", (p.get("requires", []) as Array).has("house_east_wing"))
	_check("成本按冻结包定为 12000", int(p.get("cost", 0)) == 12000, str(p.get("cost", 0)))
	var mats: Array = p.get("materials", [])
	var want := {"timber": 100, "stone": 80, "plank": 80}
	var got := {}
	for m in mats:
		got[String((m as Dictionary).get("item", ""))] = int((m as Dictionary).get("need", 0))
	_check("材料是木料 100 + 石料 80 + 板条 80", got == want, str(got))
	_check("工期落在 2–4 天区间", ConstructionManager.duration_minutes("house_kitchen_extension") >= 2 * 1440
		and ConstructionManager.duration_minutes("house_kitchen_extension") <= 4 * 1440,
		str(ConstructionManager.duration_minutes("house_kitchen_extension")))


# ---------------------------------------------------------------- K2 基础单灶
func _test_single_slot() -> void:
	print("[K2] 默认只有一个灶位")
	_check("基础 1 个灶位", KitchenManager.slots() == 1, str(KitchenManager.slots()))
	_stock()
	var r := KitchenManager.craft(SALAD, 1)
	_check("第一道能上灶", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("占住唯一灶位", KitchenManager.is_busy())
	_check("台面上有 1 道活", KitchenManager.task_list().size() == 1)
	var before := InventoryManager.get_count("crop_lettuce")
	var r2 := KitchenManager.craft(SALAD, 1)
	_check("第二道被拒（灶位占满）", not bool(r2.get("ok", true)), String(r2.get("message", "")))
	_check("被拒不扣料", InventoryManager.get_count("crop_lettuce") == before, str(InventoryManager.get_count("crop_lettuce")))
	TimeManager.advance_minutes(5)
	_check("5 分钟后出锅", KitchenManager.task_list().is_empty())
	# v1.7：成品不再直接塞背包，先进该设备自己的取货口，玩家主动领取
	_check("成品先进料理台取货口", InventoryManager.count_in("kitchen_counter_out", "food_lettuce_salad") == 1,
		str(InventoryManager.count_in("kitchen_counter_out", "food_lettuce_salad")))
	_check("没领取前背包里没有料理", InventoryManager.count_in("bag", "food_lettuce_salad") == 0)
	_check("取货口能报出数量", KitchenManager.out_count("counter") == 1, str(KitchenManager.out_count("counter")))
	_check("收取后进背包", KitchenManager.collect_from("counter") == 1)
	_check("收取后取货口空了", KitchenManager.out_count("counter") == 0)
	_check("出锅后灶位空出来", KitchenManager.free_slots() == 1)


# ---------------------------------------------------------------- K3 双灶位
func _test_extension_slots() -> void:
	print("[K3] 扩展后两个灶位并行")
	KitchenManager.apply_kitchen_extension(1)
	_check("灶位变成 2", KitchenManager.slots() == 2, str(KitchenManager.slots()))
	_check("空灶位 2 个", KitchenManager.free_slots() == 2)
	_stock()
	var a := KitchenManager.craft(SALAD, 1)
	var b := KitchenManager.craft(SALAD, 2)
	_check("两道能同时上灶", bool(a.get("ok", false)) and bool(b.get("ok", false)),
		"%s / %s" % [a.get("message", ""), b.get("message", "")])
	_check("两道活都在", KitchenManager.task_list().size() == 2)
	var c := KitchenManager.craft(SALAD, 1)
	_check("第三道仍被拒", not bool(c.get("ok", true)))
	TimeManager.advance_minutes(4)
	_check("4 分钟时都还没好", KitchenManager.out_count("counter") == 0)
	TimeManager.advance_minutes(1)
	_check("5 分钟的 1 份先出锅", KitchenManager.out_count("counter") == 1,
		str(KitchenManager.out_count("counter")))
	_check("2 份的还在灶上", KitchenManager.task_list().size() == 1)
	TimeManager.advance_minutes(5)
	_check("第二道也出锅", KitchenManager.out_count("counter") == 3,
		str(KitchenManager.out_count("counter")))
	KitchenManager.collect_from("counter")
	_check("领完之后背包拿到 3 份", InventoryManager.count_in("bag", "food_lettuce_salad") == 3,
		str(InventoryManager.count_in("bag", "food_lettuce_salad")))
	_check("两口锅都空了", KitchenManager.task_list().is_empty())
	_check("重复扩展不会无限加灶", _cap_test())


func _cap_test() -> bool:
	for i in 5:
		KitchenManager.apply_kitchen_extension(1)
	return KitchenManager.slots() <= 3


# ---------------------------------------------------------------- K4 走施工
func _test_construction() -> void:
	print("[K4] 厨房扩展走施工订单")
	EconomyManager.money = 30000
	InventoryManager.add_item("timber", 120)
	InventoryManager.add_item("stone", 100)
	InventoryManager.add_item("plank", 100)
	InteriorEnvironment.apply_expansion(1)
	ConstructionManager.reconcile()
	_check("东厢建好后厨房扩展可接", ConstructionManager.status_of("house_kitchen_extension") == "available",
		ConstructionManager.status_of("house_kitchen_extension"))
	var o := ConstructionManager.create_order("house_kitchen_extension")
	_check("接单成功", bool(o.get("ok", false)), String(o.get("message", "")))
	var oid := String(o.get("order_id", ""))
	ConstructionManager.deliver(oid, "timber")
	ConstructionManager.deliver(oid, "stone")
	ConstructionManager.deliver(oid, "plank")
	_check("材料齐", ConstructionManager.materials_ready(oid))
	var money0 := int(EconomyManager.money)
	var s := ConstructionManager.start(oid)
	_check("开工成功", bool(s.get("ok", false)), String(s.get("message", "")))
	_check("开工扣 12000", int(EconomyManager.money) == money0 - 12000, "%d→%d" % [money0, int(EconomyManager.money)])
	_check("施工中还是 1 个灶位", KitchenManager.slots() == 1)
	var mins := ConstructionManager.duration_minutes("house_kitchen_extension")
	TimeManager.advance_minutes(mins - 1)
	_check("差 1 分钟不加灶位", KitchenManager.slots() == 1)
	TimeManager.advance_minutes(1)
	_check("完工后 2 个灶位", KitchenManager.slots() == 2, str(KitchenManager.slots()))
	_check("完工记录写入", ConstructionManager.completed.has("house_kitchen_extension"))
	_check("完工后不能重复接单", not bool(ConstructionManager.create_order("house_kitchen_extension").get("ok", true)))

	# 老档：只有完工记录、没有 slots_bonus → reconcile 补上
	KitchenManager.reset_new_game()
	_check("重置后回到 1 个灶位", KitchenManager.slots() == 1)
	ConstructionManager.reconcile()
	_check("只有完工记录时补出 2 个灶位", KitchenManager.slots() == 2, str(KitchenManager.slots()))


# ---------------------------------------------------------------- K5 存档
func _test_save_compat() -> void:
	print("[K5] 存档兼容")
	KitchenManager.apply_kitchen_extension(1)
	_stock()
	KitchenManager.craft(SALAD, 1)
	KitchenManager.craft(SALAD, 2)
	var block := KitchenManager.serialize()
	_check("序列化含 tasks", (block as Dictionary).has("tasks") and (block.get("tasks", []) as Array).size() == 2)
	_check("序列化含 slots_bonus", int(block.get("slots_bonus", -1)) == 1)
	_check("不再写旧 task 字段", not (block as Dictionary).has("task"))

	KitchenManager.reset_new_game()
	_check("重置清空灶位加成", KitchenManager.slots() == 1)
	KitchenManager.deserialize(block)
	_check("读档恢复两道活", KitchenManager.task_list().size() == 2)
	_check("读档恢复灶位加成", KitchenManager.slots() == 2)

	# 旧存档：只有一个 task 字典
	KitchenManager.reset_new_game()
	KitchenManager.deserialize({"task": {"recipe_id": SALAD, "batches": 1, "minutes_left": 3, "minutes_total": 5}})
	_check("旧档单任务读成 1 道活", KitchenManager.task_list().size() == 1)
	_check("旧档任务数据保留", int((KitchenManager.task_list()[0] as Dictionary).get("minutes_left", 0)) == 3)
	_check("旧档没有灶位加成", KitchenManager.slots() == 1)
	_check("旧档任务仍能收尾", _legacy_finishes())

	# 全量存档往返
	KitchenManager.reset_new_game()
	KitchenManager.apply_kitchen_extension(1)
	var data: Dictionary = SaveManager._collect()
	_check("总存档 kitchen 块含 tasks", (data.get("kitchen", {}) as Dictionary).has("tasks"))
	KitchenManager.reset_new_game()
	KitchenManager.deserialize(data.get("kitchen", {}))
	_check("整档读回灶位加成", KitchenManager.slots() == 2, str(KitchenManager.slots()))


func _legacy_finishes() -> bool:
	_stock()
	TimeManager.advance_minutes(5)
	return KitchenManager.task_list().is_empty()


# ---------------------------------------------------------------- K6 UI
func _test_ui() -> void:
	print("[K6] 厨房面板文案")
	var src := FileAccess.get_file_as_string("res://scripts/ui/ui_panels.gd")
	_check("面板显示本设备工位数", src.contains("%d/%d 工位"))
	_check("面板按设施列活", src.contains("KitchenManager.queue_of("))
	_check("面板提供取货口收取入口", src.contains("KitchenManager.collect_from("))
	_check("面板提供倒掉在烧的锅", src.contains('_btn("倒掉")'))
	_check("面板可切换设备", src.contains("KitchenManager.built_facilities()"))
	_check("面板列出未装设备", src.contains("还没装："))
	_check("面板不再直接读旧 task 字段", not src.contains("KitchenManager.task\n"))
