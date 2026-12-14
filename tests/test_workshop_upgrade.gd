extends Node
## 工坊升级（W0–W4）与工坊服务页签测试
## 覆盖：配置完整性、等级门槛、升级工程事务与完工、只前进、存档 v15 迁移与恢复、
##       UI 页签与状态映射（不发假按钮）。
## 运行：godot --headless --path <project> res://tests/test_workshop_upgrade.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 工坊升级测试（W0–W4）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_test_config()
	_fresh()
	_test_level_gate()
	_fresh()
	_test_upgrade_flow()
	_fresh()
	_test_monotonic()
	_fresh()
	_test_save()
	_fresh()
	_test_ui_mapping()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 工坊升级通过 %d / 失败 %d ========" % [passed, failed])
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
	JournalManager.reset_new_game()
	ConstructionManager.reset()
	CraftingManager.reset()
	WorkshopManager.reset()
	BuildingManager.deserialize({"placements": []})


# ---------------------------------------------------------------- W1 配置
func _test_config() -> void:
	print("[W1] 阶段配置与配方门槛")
	var list := WorkshopManager.stage_list()
	_check("登记了 5 个阶段（W0–W4）", list.size() == 5, str(list.size()))
	var levels: Array = []
	for raw in list:
		levels.append(int((raw as Dictionary).get("level", -1)))
	_check("等级从 0 连续到 4", levels == [0, 1, 2, 3, 4], str(levels))
	_check("W0 是建成后的基础阶段", bool(WorkshopManager.stage_enabled(0)))
	_check("W1 木工区已开放", bool(WorkshopManager.stage_enabled(1)))
	_check("W2 石材区未开放（缺石砖链）", not bool(WorkshopManager.stage_enabled(2)))
	_check("W3 金属区未开放（缺铁链）", not bool(WorkshopManager.stage_enabled(3)))
	_check("W4 精密工区未开放（缺玻璃/蓝图）", not bool(WorkshopManager.stage_enabled(4)))
	_check("未开放阶段都写了原因",
		WorkshopManager.disabled_reason(2) != "" and WorkshopManager.disabled_reason(3) != ""
		and WorkshopManager.disabled_reason(4) != "")
	_check("已开放阶段的配方都真实存在", _stage_recipes_exist())

	_check("刨木板是 W0 配方", int(CraftingManager.recipe("workshop_make_plank").get("requires_level", -1)) == 0)
	_check("钉木箱需要 W1", int(CraftingManager.recipe("workshop_make_crate").get("requires_level", -1)) == 1)
	_check("做木凳需要 W1", int(CraftingManager.recipe("workshop_make_stool").get("requires_level", -1)) == 1)
	_check("木凳产出家具物品", String(CraftingManager.recipe("workshop_make_stool").get("out", {}).get("item", "")) == "furniture_stool")
	_check("木凳是真实家具定义", InventoryManager.get_def("furniture_stool").size() > 0)

	var up := ConstructionManager.project("workshop_upgrade_w1")
	_check("升级工程 W1 已登记", not up.is_empty())
	_check("升级工程效果类型正确", String(up.get("effect", {}).get("type", "")) == "workshop_upgrade")
	_check("升级工程目标等级为 1", int(up.get("effect", {}).get("level", -1)) == 1)
	_check("升级工程依赖工坊", (up.get("requires", []) as Array).has("workshop_build"))
	_check("升级工程工期 1800 分钟（1 天 6 小时）", ConstructionManager.duration_minutes("workshop_upgrade_w1") == 1800,
		str(ConstructionManager.duration_minutes("workshop_upgrade_w1")))


func _stage_recipes_exist() -> bool:
	for raw in WorkshopManager.stage_list():
		var st: Dictionary = raw
		if not bool(st.get("enabled", false)):
			continue
		for rid in st.get("recipes", []):
			if CraftingManager.recipe(String(rid)).is_empty():
				return false
	return true


# ---------------------------------------------------------------- W2 等级门槛
func _test_level_gate() -> void:
	print("[W2] 等级门槛")
	BuildingManager.force_place("workshop", Vector2i(35, 18))
	WorkshopManager.reset()
	_check("工坊建成但等级 W0", WorkshopManager.level == 0, str(WorkshopManager.level))
	_check("W0 能刨木板", CraftingManager.is_unlocked("workshop_make_plank"))
	_check("W0 做不了木箱", not CraftingManager.is_unlocked("workshop_make_crate"))
	var blocked := CraftingManager.can_start("workshop_make_crate")
	_check("木箱被拒且说明需要 W1", not bool(blocked.get("ok", true))
		and String(blocked.get("message", "")).contains("W1"), String(blocked.get("message", "")))
	InventoryManager.add_item("plank", 8)
	_check("材料足够也不能越级做木箱", not bool(CraftingManager.start("workshop_make_crate").get("ok", true)))
	_check("背包木板未被扣（失败不扣料）", InventoryManager.count_in("bag", "plank") == 8)

	WorkshopManager.apply_upgrade(1)
	_check("升到 W1 后木箱解锁", CraftingManager.is_unlocked("workshop_make_crate"))
	_check("升到 W1 后木凳解锁", CraftingManager.is_unlocked("workshop_make_stool"))
	_check("W1 已解锁木工台设备", WorkshopManager.has_station("wood_bench"))
	_check("W1 仍保留规划桌", WorkshopManager.has_station("planning_desk"))
	var ok := CraftingManager.start("workshop_make_stool")
	_check("W1 能做木凳", bool(ok.get("ok", false)), String(ok.get("message", "")))
	TimeManager.advance_minutes(90)
	_check("木凳进待领取", CraftingManager.outputs.size() == 1)
	CraftingManager.collect()
	_check("木凳进背包", InventoryManager.count_in("bag", "furniture_stool") == 1)


# ---------------------------------------------------------------- W3 升级工程
func _test_upgrade_flow() -> void:
	print("[W3] 升级工程：接单 → 交料 → 开工 → 完工")
	_check("工坊没建时升级工程被锁", ConstructionManager.status_of("workshop_upgrade_w1") == "locked")
	InventoryManager.add_item("timber", 20)
	InventoryManager.add_item("plank", 6)
	var order := ConstructionManager.create_order("workshop_upgrade_w1")
	_check("工坊没建时接单失败", not bool(order.get("ok", true)), String(order.get("message", "")))

	BuildingManager.force_place("workshop", Vector2i(35, 18))
	# 工坊本体在图上，但施工记录里没有 workshop_build，需要补记
	ConstructionManager.reconcile()
	_check("工坊落位后升级工程可接", ConstructionManager.status_of("workshop_upgrade_w1") == "available",
		ConstructionManager.status_of("workshop_upgrade_w1"))
	var o := ConstructionManager.create_order("workshop_upgrade_w1")
	_check("接单成功", bool(o.get("ok", false)), String(o.get("message", "")))
	var oid := String(o.get("order_id", ""))
	var d := ConstructionManager.deliver(oid, "timber")
	_check("交木料 10 件", bool(d.get("ok", false)), String(d.get("message", "")))
	ConstructionManager.deliver(oid, "plank")
	_check("材料齐", ConstructionManager.materials_ready(oid))
	var money0 := int(EconomyManager.money)
	var s := ConstructionManager.start(oid)
	_check("开工成功", bool(s.get("ok", false)), String(s.get("message", "")))
	_check("开工扣 800", int(EconomyManager.money) == money0 - 800, "%d→%d" % [money0, int(EconomyManager.money)])
	_check("升级前仍是 W0", WorkshopManager.level == 0)

	TimeManager.advance_minutes(1799)
	_check("差 1 分钟不升级", WorkshopManager.level == 0)
	TimeManager.advance_minutes(1)
	_check("1800 分钟后升到 W1", WorkshopManager.level == 1, str(WorkshopManager.level))
	_check("升级工程记为已完工", ConstructionManager.completed.has("workshop_upgrade_w1"))
	_check("升级工程状态为已建成", ConstructionManager.status_of("workshop_upgrade_w1") == "built")
	_check("完工后不能重复接单", not bool(ConstructionManager.create_order("workshop_upgrade_w1").get("ok", true)))
	_check("重复完工事件不重复升级", _repeat_complete_is_idempotent())


func _repeat_complete_is_idempotent() -> bool:
	var before := WorkshopManager.level
	for oid in ConstructionManager.orders.keys():
		ConstructionManager._complete(String(oid))
	return WorkshopManager.level == before


# ---------------------------------------------------------------- W4 只前进
func _test_monotonic() -> void:
	print("[W4] 等级只前进")
	WorkshopManager.apply_upgrade(1)
	var back := WorkshopManager.apply_upgrade(0)
	_check("降级请求不改等级", WorkshopManager.level == 1, str(WorkshopManager.level))
	_check("降级请求返回 changed=false", not bool(back.get("changed", true)))
	var same := WorkshopManager.apply_upgrade(1)
	_check("重复升到同级幂等", bool(same.get("ok", false)) and not bool(same.get("changed", true)))
	var bad := WorkshopManager.apply_upgrade(9)
	_check("不存在的阶段被拒绝", not bool(bad.get("ok", true)))
	_check("未开放阶段不会凭等级自动可用", not WorkshopManager.stage_enabled(2))
	_check("未开放阶段没有对应配方", (WorkshopManager.stage_def(2).get("recipes", []) as Array).is_empty())


# ---------------------------------------------------------------- W5 存档
func _test_save() -> void:
	print("[W5] 存档版本与读档恢复")
	_check("存档版本为最新", SaveManager.SAVE_VERSION >= 21, str(SaveManager.SAVE_VERSION))
	BuildingManager.force_place("workshop", Vector2i(35, 18))
	ConstructionManager.reconcile()
	WorkshopManager.apply_upgrade(1)
	var block := WorkshopManager.serialize()
	_check("序列化含等级", int(block.get("level", -1)) == 1)

	WorkshopManager.reset()
	_check("重置回到 W0", WorkshopManager.level == 0)
	WorkshopManager.deserialize(block)
	_check("读档恢复 W1", WorkshopManager.level == 1)

	# 老档只有 completed 记录、没有 workshop 块 → 迁移后等级补上
	WorkshopManager.reset()
	ConstructionManager.completed["workshop_upgrade_w1"] = {"day": 0, "at": 0, "order": "migrated"}
	ConstructionManager.reconcile()
	_check("只有完工记录时等级被补齐", WorkshopManager.level == 1, str(WorkshopManager.level))

	# 迁移函数：v14 老档补 workshop 块
	var old: Dictionary = SaveManager._collect()
	old.erase("workshop")
	old["version"] = 14
	var migrated := SaveManager.migrate(old)
	_check("v14 迁移到最新", int(migrated.get("version", 0)) == SaveManager.SAVE_VERSION, str(migrated.get("version")))
	_check("迁移补出 workshop 块", (migrated.get("workshop", {}) as Dictionary).has("level"))
	_check("迁移得到 W0 而不是乱数", int((migrated.get("workshop", {}) as Dictionary).get("level", -1)) == 0)
	_check("迁移不破坏原有字段", int((migrated.get("calendar", {}) as Dictionary).get("day_index", -1))
		== int((old.get("calendar", {}) as Dictionary).get("day_index", -2)))
	_check("迁移幂等", int(SaveManager.migrate(migrated).get("version", 0)) == SaveManager.SAVE_VERSION)

	_check("存档校验接受 workshop 块", bool(SaveManager.validate_save_data(migrated).get("ok", false)))
	var broken := migrated.duplicate(true)
	broken["workshop"] = "oops"
	_check("workshop 块类型错误被拦住", not bool(SaveManager.validate_save_data(broken).get("ok", true)))


# ---------------------------------------------------------------- W6 UI 映射
func _test_ui_mapping() -> void:
	print("[W6] UI 页签与状态映射")
	var panel_script := load("res://scripts/ui/ui_panels.gd")
	_check("面板脚本可加载", panel_script != null)
	var src := FileAccess.get_file_as_string("res://scripts/ui/ui_panels.gd")
	_check("管理站有工坊升级页签", src.contains("_build_workshop_upgrade"))
	_check("管理站有材料加工页签", src.contains("_build_workshop_craft"))
	_check("页签按钮指向真实模式", src.contains("\"workshop_upgrade\"") and src.contains("\"workshop_craft\""))
	_check("升级页复用施工卡片（不另造第二套订单 UI）", src.contains("_project_card(String(pid))"))
	_check("材料加工与工坊面板共用主体", src.contains("_craft_body(v)"))
	_check("未开放阶段显示原因", src.contains("locked_reason"))

	BuildingManager.force_place("workshop", Vector2i(35, 18))
	ConstructionManager.reconcile()
	WorkshopManager.reset()
	var label := WorkshopManager.level_label()
	_check("阶段文案含 W0", label.contains("W0"), label)
	WorkshopManager.apply_upgrade(1)
	_check("阶段文案随等级更新", WorkshopManager.level_label().contains("W1"), WorkshopManager.level_label())
	var reason := CraftingManager.lock_reason("workshop_make_crate")
	_check("W1 时木箱无锁定原因", reason == "", reason)
	WorkshopManager.reset()
	_check("W0 时木箱给出锁定原因", CraftingManager.lock_reason("workshop_make_crate").contains("W1"))
