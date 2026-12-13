extends Node
## D12 施工订单 + 工坊加工测试
## 覆盖：建筑占用校验与落位、工期公式、备料/开工/完工、撤单退料、木工台配方、
##       存档 v9 迁移与读档恢复。
## 运行：godot --headless --path <project> res://tests/test_construction.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 施工与工坊测试（D12）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_test_placement()
	_fresh()
	_test_durations()
	_fresh()
	_test_order_flow()
	_fresh()
	_test_cancel()
	_fresh()
	_test_crafting()
	_fresh()
	_test_save()
	_fresh()
	_test_world_objects()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 施工通过 %d / 失败 %d ========" % [passed, failed])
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
	BuildingManager.deserialize({"placements": []})


func _money() -> int:
	return int(EconomyManager.money)


func _bag(item: String) -> int:
	return InventoryManager.count_in("bag", item)


# ---------------------------------------------------------------- C1
func _test_placement() -> void:
	print("[C1] 建筑占用校验与落位")
	_fresh()
	var default_ids: Array = BuildingManager.placed_ids()
	_check("开局默认建筑与加工设施共 6 个", default_ids.size() == 6,
		str(default_ids))
	_check("开局包含农舍/仓库/种子商店",
		default_ids.has("house") and default_ids.has("warehouse") and default_ids.has("shop"), str(default_ids))
	_check("开局包含磨坊/果酱作坊/干燥机",
		default_ids.has("mill") and default_ids.has("jam_workshop") and default_ids.has("dryer"), str(default_ids))
	_check("工坊默认不在图上", not BuildingManager.is_placed("workshop"))
	_check("未放置建筑返回空足迹", BuildingManager.footprint_of("workshop") == Rect2i())

	var ok: Dictionary = BuildingManager.can_place_building("workshop", Vector2i(35, 18))
	_check("东边空地 [35,18] 可建工坊", bool(ok.get("ok", false)), String(ok.get("reason", "")))
	_check("耕地内禁止建造", not bool(BuildingManager.can_place_building("workshop", Vector2i(9, 10)).get("ok", true)))
	_check("主路禁止建造", not bool(BuildingManager.can_place_building("workshop", Vector2i(10, 24)).get("ok", true)))
	_check("河面禁止建造", not bool(BuildingManager.can_place_building("workshop", Vector2i(47, 12)).get("ok", true)))
	_check("出生点旁禁止建造", not bool(BuildingManager.can_place_building("workshop", Vector2i(4, 10)).get("ok", true)))
	_check("与农舍重叠禁止建造", not bool(BuildingManager.can_place_building("workshop", Vector2i(4, 5)).get("ok", true)))
	_check("森林区禁止建造", not bool(BuildingManager.can_place_building("workshop", Vector2i(36, 4)).get("ok", true)))

	var placed: Dictionary = BuildingManager.place_building("workshop", Vector2i(35, 18))
	_check("工坊落位成功", bool(placed.get("ok", false)), String(placed.get("message", "")))
	_check("落位后可查到足迹", BuildingManager.footprint_of("workshop") == Rect2i(35, 18, 5, 4))
	_check("重复落位被拒绝", not bool(BuildingManager.place_building("workshop", Vector2i(35, 18)).get("ok", true)))
	_check("储藏室与工作间候选点可建",
		bool(BuildingManager.can_place_building("storage", Vector2i(40, 10)).get("ok", false))
		and bool(BuildingManager.can_place_building("workroom", Vector2i(35, 13)).get("ok", false)))
	BuildingManager.remove_building("workshop")
	_check("移除后恢复未放置", not BuildingManager.is_placed("workshop"))


# ---------------------------------------------------------------- C2
func _test_durations() -> void:
	print("[C2] 工期公式")
	_check("工坊 3240 分钟（2 天 6 小时）", ConstructionManager.duration_minutes("workshop_build") == 3240,
		str(ConstructionManager.duration_minutes("workshop_build")))
	_check("储藏室 3600 分钟（2 天 12 小时）", ConstructionManager.duration_minutes("house_storage_room") == 3600,
		str(ConstructionManager.duration_minutes("house_storage_room")))
	_check("工作间 3960 分钟（2 天 18 小时）", ConstructionManager.duration_minutes("house_workroom") == 3960,
		str(ConstructionManager.duration_minutes("house_workroom")))
	_check("东厢 1440 分钟（1 天）", ConstructionManager.duration_minutes("house_east_wing") == 1440,
		str(ConstructionManager.duration_minutes("house_east_wing")))
	_check("工期文案", ConstructionManager.duration_text("workshop_build") == "2 天 6 小时",
		ConstructionManager.duration_text("workshop_build"))
	_check("解锁顺序：储藏室依赖工坊",
		ConstructionManager.status_of("house_storage_room") == "locked")
	_check("工坊一开始可接单", ConstructionManager.status_of("workshop_build") == "available")


# ---------------------------------------------------------------- C3
func _test_order_flow() -> void:
	print("[C3] 备料 → 开工 → 完工")
	InventoryManager.add_item("timber", 40)
	var order: Dictionary = ConstructionManager.create_order("workshop_build")
	_check("接单成功", bool(order.get("ok", false)), String(order.get("message", "")))
	var oid := String(order.get("order_id", ""))
	_check("接单后进入备料", ConstructionManager.order(oid).get("status", "") == "collecting")
	_check("未备料不能开工", not bool(ConstructionManager.start(oid).get("ok", true)))

	var d1: Dictionary = ConstructionManager.deliver(oid, "timber", 10)
	_check("部分交料 10 件", bool(d1.get("ok", false)) and int(d1.get("delivered", 0)) == 10,
		String(d1.get("message", "")))
	_check("背包装木料减少 10", _bag("timber") == 30, str(_bag("timber")))
	ConstructionManager.deliver(oid, "timber")
	_check("补料后材料齐", ConstructionManager.materials_ready(oid))
	_check("材料齐状态为 ready", ConstructionManager.order(oid).get("status", "") == "ready")

	var money0 := _money()
	var started: Dictionary = ConstructionManager.start(oid)
	_check("开工成功", bool(started.get("ok", false)), String(started.get("message", "")))
	_check("开工扣 1500 金币", _money() == money0 - 1500, "%d→%d" % [money0, _money()])
	_check("状态进入施工", ConstructionManager.order(oid).get("status", "") == "building")
	_check("施工中不能撤单", not bool(ConstructionManager.cancel(oid).get("ok", true)))
	_check("施工中工坊还没落位", not BuildingManager.is_placed("workshop"))

	TimeManager.advance_minutes(3239)
	_check("差 1 分钟不完工", not BuildingManager.is_placed("workshop"))
	TimeManager.advance_minutes(1)
	_check("推进 3240 分钟后工坊落位", BuildingManager.is_placed("workshop"))
	_check("完工记录写入", ConstructionManager.completed.has("workshop_build"))
	_check("工坊工程状态为已建成", ConstructionManager.status_of("workshop_build") == "built")
	_check("工坊建成后储藏室解锁", ConstructionManager.status_of("house_storage_room") == "available")

	# 东厢扩建走施工，不再即时扣款
	var eo: Dictionary = ConstructionManager.create_order("house_east_wing")
	var eid := String(eo.get("order_id", ""))
	ConstructionManager.deliver(eid, "timber")
	var before := _money()
	ConstructionManager.start(eid)
	_check("东厢开工扣 900", _money() == before - 900)
	TimeManager.advance_minutes(1440)
	_check("东厢完工后农舍升级", int(InteriorEnvironment.house_level) == 1, str(InteriorEnvironment.house_level))
	_check("东厢完工记录写入", ConstructionManager.completed.has("house_east_wing"))


# ---------------------------------------------------------------- C4
func _test_cancel() -> void:
	print("[C4] 撤单退料")
	InventoryManager.add_item("timber", 10)
	var o: Dictionary = ConstructionManager.create_order("workshop_build")
	var oid := String(o.get("order_id", ""))
	ConstructionManager.deliver(oid, "timber", 4)
	_check("交料后背包 6 木料", _bag("timber") == 6, str(_bag("timber")))
	var r: Dictionary = ConstructionManager.cancel(oid)
	_check("撤单成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("材料全部退回", _bag("timber") == 10, str(_bag("timber")))
	_check("撤单后没有活动订单", ConstructionManager.active_order_of("workshop_build").is_empty())
	_check("撤单后可重新接单", bool(ConstructionManager.create_order("workshop_build").get("ok", false)))


# ---------------------------------------------------------------- C5
func _test_crafting() -> void:
	print("[C5] 木工台加工")
	InventoryManager.add_item("timber", 5)
	_check("工坊没建好时配方未解锁", not CraftingManager.is_unlocked("workshop_make_plank"))
	_check("未解锁不能开工", not bool(CraftingManager.start("workshop_make_plank").get("ok", true)))
	BuildingManager.force_place("workshop", Vector2i(35, 18))
	_check("工坊建好后配方解锁", CraftingManager.is_unlocked("workshop_make_plank"))

	var r: Dictionary = CraftingManager.start("workshop_make_plank")
	_check("开始刨木板", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("开工扣 2 木料", _bag("timber") == 3, str(_bag("timber")))
	_check("队列里有 1 单", CraftingManager.queue_size() == 1)
	TimeManager.advance_minutes(119)
	_check("未到时间没有成品", CraftingManager.outputs.is_empty())
	TimeManager.advance_minutes(1)
	_check("120 分钟后产出 1 块木板", CraftingManager.outputs.size() == 1
		and int((CraftingManager.outputs[0] as Dictionary).get("n", 0)) == 1)
	var c: Dictionary = CraftingManager.collect()
	_check("取走成品", bool(c.get("ok", false)), String(c.get("message", "")))
	_check("木板进背包", _bag("plank") == 1, str(_bag("plank")))
	_check("待领取清空", CraftingManager.outputs.is_empty())


# ---------------------------------------------------------------- C6
func _test_save() -> void:
	print("[C6] 存档 v10 与读档恢复")
	_check("存档版本不低于 11", SaveManager.SAVE_VERSION >= 11, str(SaveManager.SAVE_VERSION))
	InventoryManager.add_item("timber", 20)
	var o: Dictionary = ConstructionManager.create_order("workshop_build")
	var oid := String(o.get("order_id", ""))
	ConstructionManager.deliver(oid, "timber", 5)
	var snap: Dictionary = ConstructionManager.serialize()
	_check("施工块含订单/完工/退料", snap.has("orders") and snap.has("completed") and snap.has("refunds"))
	var data := SaveManager._collect()
	_check("_collect 带 construction 块", data.has("construction"))
	_check("_collect 带 crafting 块", data.has("crafting"))
	_check("_collect 带 world_objects 块", data.has("world_objects"))

	ConstructionManager.reset()
	_check("重置后订单清空", ConstructionManager.order_list().is_empty())
	ConstructionManager.deserialize(snap)
	_check("读档恢复备料进度", int(ConstructionManager.order(oid).get("delivered", {}).get("timber", 0)) == 5)
	_check("读档后仍是备料状态", ConstructionManager.order(oid).get("status", "") == "collecting")

	var old := {"version": 8, "calendar": {}, "economy": {}, "inventory": {}, "soil": {}, "buildings": {}}
	var migrated := SaveManager.migrate(old)
	_check("v8 → v9 迁移补 construction", migrated.has("construction"))
	_check("v8 → v9 迁移补 crafting", migrated.has("crafting"))
	_check("v9 → v10 迁移补 world_objects", migrated.has("world_objects"))
	_check("迁移后版本为当前版本", int(migrated.get("version", 0)) == SaveManager.SAVE_VERSION, str(migrated.get("version", 0)))
	var v9 := {"version": 9, "calendar": {}, "economy": {}, "inventory": {}, "soil": {}, "buildings": {}, "construction": {}, "crafting": {}}
	_check("v9 老档已清理清单为空", (SaveManager.migrate(v9).get("world_objects", {}) as Dictionary).get("cleared", []) == [])

	InteriorEnvironment.house_level = 1
	ConstructionManager.reset()
	ConstructionManager.reconcile()
	_check("已扩建的老档补记东厢完工", ConstructionManager.completed.has("house_east_wing"))


# ---------------------------------------------------------------- C7
func _test_world_objects() -> void:
	print("[C7] 碎石采集 / 树桩回收 / 工地清障")
	WorldObjectManager.reset()
	_check("碎石可采集（石材×1）", String(WorldObjectManager.loot_for(4).get("item", "")) == "stone")
	_check("大树不可徒手采集", not WorldObjectManager.is_harvestable(0))
	_check("树桩可回收木料", String(WorldObjectManager.loot_for(5).get("item", "")) == "timber")

	WorldObjectManager.mark_cleared(Vector2i(3, 3))
	_check("已清理格子记账", WorldObjectManager.is_cleared(Vector2i(3, 3)))
	var snap := WorldObjectManager.serialize()
	WorldObjectManager.reset()
	_check("重置后清空", not WorldObjectManager.is_cleared(Vector2i(3, 3)))
	WorldObjectManager.deserialize(snap)
	_check("读档恢复已清理格子", WorldObjectManager.is_cleared(Vector2i(3, 3)))

	# 清掉工坊工地上的树石后，原本被挡的接单应该能过
	var info := ConstructionManager.site_info("workshop_build")
	_check("工地清障信息可查", info.has("count") and info.has("cost"))
	var blocked := ConstructionManager.create_order("workshop_build")
	for cell in info.get("cells", []):
		WorldObjectManager.mark_cleared(cell)
	ConstructionManager.reset()
	var ok := ConstructionManager.create_order("workshop_build")
	if int(info.get("count", 0)) > 0:
		_check("清障前被树石挡住", not bool(blocked.get("ok", false)), String(blocked.get("message", "")))
		_check("清障后可接单", bool(ok.get("ok", false)), String(ok.get("message", "")))
	else:
		_check("该工地本就无树石", true)
	var no_site := ConstructionManager.clear_site("house_east_wing")
	_check("非建筑工地无需清障", not bool(no_site.get("ok", false)))

	# 木箱配方
	var r: Dictionary = CraftingManager.recipe("workshop_make_crate")
	_check("木箱配方存在", not r.is_empty())
	_check("木箱耗木板 3", int((r.get("cost", [])[0] as Dictionary).get("need", 0)) == 3)
