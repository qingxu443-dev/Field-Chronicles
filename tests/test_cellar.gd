extends Node
## 地窖（house_cellar）测试
## 规格：《08｜室内环境、季节与住宅扩建规格》§9.3 地下室/地窖
## 语义：地窖只有在工程完工后才开放（容器配置 requires_construction），
##      且必须真的比储藏箱更能保鲜（fresh_factor 更小 + 批次时间按倍率折算）。
## 运行：godot --headless --path <project> res://tests/test_cellar.tscn

var passed := 0
var failed := 0
var lines: Array = []
var spy_modes: Array = []


func _ready() -> void:
	print("======== 沃野纪事 地窖测试 ========")
	TimeManager.running = false
	InteractionRouter.panel_spy = func(mode: String) -> void:
		spy_modes.append(mode)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_test_config()
	_fresh()
	_test_locked_before_build()
	_fresh()
	_test_after_build()
	_fresh()
	_test_preservation()
	_fresh()
	_test_router_and_save()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 地窖通过 %d / 失败 %d ========" % [passed, failed])
	InteractionRouter.panel_spy = Callable()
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


# ---------------------------------------------------------------- C1 配置
func _test_config() -> void:
	print("[C1] 配置")
	var def := InventoryManager.container_def("house_cellar")
	_check("地窖容器已注册", not def.is_empty())
	_check("24 格", int(def.get("slots", 0)) == 24, str(def.get("slots", 0)))
	_check("保鲜倍率 0.35", is_equal_approx(float(def.get("fresh_factor", 1.0)), 0.35),
		str(def.get("fresh_factor", 0)))
	_check("比储藏箱(0.9)更耐放", float(def.get("fresh_factor", 1.0)) < float(InventoryManager.container_def("house_storage").get("fresh_factor", 1.0)))
	_check("比冰箱(0.25)略差", float(def.get("fresh_factor", 1.0)) > float(InventoryManager.container_def("fridge").get("fresh_factor", 1.0)))
	var p := ConstructionManager.project("house_cellar")
	_check("工程已登记", not p.is_empty())
	_check("效果是 container_unlock", String(p.get("effect", {}).get("type", "")) == "container_unlock")
	_check("效果指向 house_cellar", String(p.get("effect", {}).get("container", "")) == "house_cellar")
	_check("依赖东厢", (p.get("requires", []) as Array).has("house_east_wing"))
	_check("成本 900", int(p.get("cost", 0)) == 900, str(p.get("cost", 0)))


# ---------------------------------------------------------------- C2 未建时关闭
func _test_locked_before_build() -> void:
	print("[C2] 没建好时打不开")
	_check("地窖未开放", not InventoryManager.is_container_open("house_cellar"))
	_check("整理柜不受影响", InventoryManager.is_container_open("house_cabinet"))
	InventoryManager.add_item("crop_lettuce", 6)
	_check("未开放时不能往里放", not InventoryManager.can_add_to("house_cellar", "crop_lettuce", 1))
	_check("未开放时转移是 0", InventoryManager.transfer("bag", "house_cellar", "crop_lettuce", 1) == 0)
	spy_modes.clear()
	var r: Dictionary = InteractionRouter.request("cellar_storage", {"room": "house_l2"})
	_check("未建好时掀不开盖板", not bool(r.get("ok", false)), String(r.get("message", "")))
	_check("没有弹出地窖面板", not spy_modes.has("container:house_cellar"), str(spy_modes))
	_check("储物总量没被偷偷搬进地窖", InventoryManager.count_in("house_cellar", "crop_lettuce") == 0)


# ---------------------------------------------------------------- C3 完工后开放
func _test_after_build() -> void:
	print("[C3] 完工后开放")
	InventoryManager.add_item("stone", 30)
	InventoryManager.add_item("timber", 20)
	InteriorEnvironment.apply_expansion(1)
	ConstructionManager.reconcile()
	_check("东厢建好后可接单", ConstructionManager.status_of("house_cellar") == "available",
		ConstructionManager.status_of("house_cellar"))
	var o := ConstructionManager.create_order("house_cellar")
	_check("接单成功", bool(o.get("ok", false)), String(o.get("message", "")))
	var oid := String(o.get("order_id", ""))
	ConstructionManager.deliver(oid, "stone")
	ConstructionManager.deliver(oid, "timber")
	_check("材料齐", ConstructionManager.materials_ready(oid))
	var money0 := int(EconomyManager.money)
	_check("开工成功", bool(ConstructionManager.start(oid).get("ok", false)))
	_check("开工扣 900", int(EconomyManager.money) == money0 - 900)
	var mins := ConstructionManager.duration_minutes("house_cellar")
	TimeManager.advance_minutes(mins - 1)
	_check("差 1 分钟仍打不开", not InventoryManager.is_container_open("house_cellar"))
	TimeManager.advance_minutes(1)
	_check("完工后开放", InventoryManager.is_container_open("house_cellar"))
	InventoryManager.add_item("crop_lettuce", 6)
	var moved := InventoryManager.transfer("bag", "house_cellar", "crop_lettuce", 4)
	_check("能放进去 4 件", moved == 4, str(moved))
	_check("背包剩 2 件", InventoryManager.count_in("bag", "crop_lettuce") == 2)
	_check("总量守恒 6 件", InventoryManager.count_in("bag", "crop_lettuce") + InventoryManager.count_in("house_cellar", "crop_lettuce") == 6)


# ---------------------------------------------------------------- C4 保鲜
func _test_preservation() -> void:
	print("[C4] 保鲜确实更好")
	ConstructionManager.completed["house_cellar"] = {"day": 0, "at": 0, "order": "migrated"}
	InventoryManager.add_batch_to("house_storage", "food_lettuce_salad", 1, TimeManager.get_world_minutes_total(), "cook")
	InventoryManager.add_batch_to("house_cellar", "food_lettuce_salad", 1, TimeManager.get_world_minutes_total(), "cook")
	var shelf := maxf(1.0, InventoryManager.shelf_minutes("food_lettuce_salad") / 60.0)
	TimeManager.advance_minutes(int(shelf * 60.0 * 0.5))
	var left_store := InventoryManager.hours_left_in("house_storage", "food_lettuce_salad")
	var left_cellar := InventoryManager.hours_left_in("house_cellar", "food_lettuce_salad")
	_check("储藏箱里的沙拉时间在掉", left_store < shelf, "%.2f" % left_store)
	_check("地窖里的沙拉掉得慢", left_cellar > left_store, "%.2f vs %.2f" % [left_cellar, left_store])
	# 放到储藏箱会坏的时间点，地窖里还没坏
	var t0 := TimeManager.get_world_minutes_total()
	TimeManager.advance_minutes(int(shelf * 60.0 * 1.2))
	_check("储藏箱里的沙拉坏了", InventoryManager.item_state("house_storage", "food_lettuce_salad") == "spoiled",
		InventoryManager.item_state("house_storage", "food_lettuce_salad"))
	_check("地窖里的还能吃", InventoryManager.item_state("house_cellar", "food_lettuce_salad") != "spoiled",
		InventoryManager.item_state("house_cellar", "food_lettuce_salad"))
	_check("时间真的推进了", TimeManager.get_world_minutes_total() > t0)


# ---------------------------------------------------------------- C5 路由与存档
func _test_router_and_save() -> void:
	print("[C5] 路由与存档")
	ConstructionManager.completed["house_cellar"] = {"day": 0, "at": 0, "order": "migrated"}
	InteractionRouter.reload()
	_check("盖板目标已登记", InteractionRouter.has("cellar_storage"))
	_check("盖板映射到 house_cellar", String(InteractionRouter.definition("cellar_storage").get("container", "")) == "house_cellar")
	spy_modes.clear()
	var r: Dictionary = InteractionRouter.request("cellar_storage", {"room": "house_l2"})
	_check("掀盖板成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("打开的是地窖容器", spy_modes.has("container:house_cellar"), str(spy_modes))

	InventoryManager.add_item("crop_lettuce", 5)
	InventoryManager.transfer("bag", "house_cellar", "crop_lettuce", 3)
	var block := InventoryManager.serialize_containers()
	_check("序列化包含地窖", (block as Dictionary).has("house_cellar"))
	InventoryManager.deserialize_containers({"house_cellar": {"items": {}}})
	_check("清空后地窖没东西", InventoryManager.count_in("house_cellar", "crop_lettuce") == 0)
	InventoryManager.deserialize_containers(block)
	_check("读档恢复 3 件", InventoryManager.count_in("house_cellar", "crop_lettuce") == 3)
	_check("读档后仍然开放", InventoryManager.is_container_open("house_cellar"))
