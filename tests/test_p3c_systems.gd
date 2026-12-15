extends Node
## P3c 测试：堆肥箱、混合饲料、自动照料台动力与耐久配置。
## 运行：godot --headless --path <project> res://tests/test_p3c_systems.tscn

var passed := 0
var failed := 0
var lines: Array = []
var bin_id := ""
const BIN_CELL := Vector2i(20, 30)
const COOP_CELL := Vector2i(16, 28)
const STATION_CELL := Vector2i(18, 29)
const WINDMILL_CELL := Vector2i(21, 29)


func _ready() -> void:
	print("======== 沃野纪事 P3c 堆肥与混合饲料测试 ========")
	TimeManager.running = false
	_fresh()
	_test_compost_definition()
	_test_compost_batch()
	_test_compost_short_manure()
	_test_compost_full_warehouse()
	_test_compost_faulted()
	_test_feed_mix_item()
	_test_feed_mix_recipe()
	_test_feed_mix_bonus()
	_test_auto_feed_prefers_mix()
	_test_maintenance_entries()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== P3c 通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _fresh() -> void:
	TimeManager.running = false
	TimeManager.day_index = 12
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 8 * 60
	TimeManager.world_minutes_total = 8 * 60
	EconomyManager.money = 5000
	BuildingManager.clear_all()
	AnimalManager.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	BuildingManager.force_place("chicken_coop", COOP_CELL)
	bin_id = BuildingManager.force_place_facility("compost_bin", BIN_CELL, 0)
	BuildingManager.force_place_facility("auto_care_station", STATION_CELL, 0)
	BuildingManager.force_place_facility("windmill", WINDMILL_CELL, 0)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _bin() -> FacilityInstance:
	return BuildingManager.get_instance(bin_id)


func _test_compost_definition() -> void:
	print("[C1] 堆肥箱定义与模块接入")
	var d: Dictionary = BuildingManager.defs.get("compost_bin", {})
	_check("堆肥箱定义存在", not d.is_empty())
	_check("占地 2×2", (d.get("size", []) as Array) == [2, 2], str(d.get("size", [])))
	_check("模块已注册", CompostService.is_registered())
	_check("不吃电力", not (d.get("farm_automation", {}) as Dictionary).has("power"))
	var profile: Dictionary = d.get("simulation_profile", {})
	_check("120 分钟一批", int(profile.get("interval_minutes", 0)) == 120, str(profile))


func _test_compost_batch() -> void:
	print("[C2] 3 份厩肥沤 1 份堆肥")
	InventoryManager.add_to_warehouse("manure", 7)
	var r := CompostService.run_once(_bin())
	_check("沤成 1 批", int(r.get("batches_last_tick", 0)) == 1, str(r))
	_check("仓库剩 4 份厩肥", InventoryManager.count_in("warehouse", "manure") == 4,
		str(InventoryManager.count_in("warehouse", "manure")))
	_check("仓库 1 份堆肥", InventoryManager.count_in("warehouse", "compost") == 1,
		str(InventoryManager.count_in("warehouse", "compost")))
	_check("有完成提示", String(r.get("reason", "")).contains("堆肥"), str(r))
	var r2 := CompostService.run_once(_bin())
	_check("再跑一批", int(r2.get("batches_last_tick", 0)) == 1, str(r2))
	_check("累计 2 批", int(r2.get("total_batches", 0)) == 2, str(r2))
	_check("剩下 1 份厩肥不够再沤", InventoryManager.count_in("warehouse", "manure") == 1,
		str(InventoryManager.count_in("warehouse", "manure")))


func _test_compost_short_manure() -> void:
	print("[C3] 厩肥不足")
	_fresh()
	InventoryManager.add_to_warehouse("manure", 2)
	var r := CompostService.run_once(_bin())
	_check("不足 3 份不沤", int(r.get("batches_last_tick", 0)) == 0, str(r))
	_check("厩肥没被扣掉", InventoryManager.count_in("warehouse", "manure") == 2,
		str(InventoryManager.count_in("warehouse", "manure")))
	_check("提示厩肥不足", String(r.get("reason", "")).contains("厩肥不足"), str(r))


func _test_compost_full_warehouse() -> void:
	print("[C4] 堆肥放不进仓库")
	_fresh()
	InventoryManager.add_to_warehouse("manure", 3)
	# 把仓库塞满，让堆肥没有格子可放
	# add_to 是「全有或全无」：一次塞 99 个，容量不够会直接返回 0，
	# 仓库根本没被填满（这是旧断言一直红的原因）。改成逐个塞到真的塞不进为止。
	# 仓库按「格 × 99」计容量，先整叠塞，塞不动了再逐个补齐最后几格
	var filled := 0
	for i in range(400):
		var got := InventoryManager.add_to("warehouse", "stone", 99)
		if got <= 0:
			break
		filled += got
	for i in range(200):
		if InventoryManager.add_to("warehouse", "stone", 1) <= 0:
			break
		filled += 1
	_check("仓库确实被填满", not InventoryManager.can_add_to("warehouse", "stone", 1), str(filled))
	var r := CompostService.run_once(_bin())
	_check("仓库满时不沤", int(r.get("batches_last_tick", 0)) == 0, str(r))
	_check("厩肥没被扣掉", InventoryManager.count_in("warehouse", "manure") == 3,
		str(InventoryManager.count_in("warehouse", "manure")))
	_check("提示放不进仓库", String(r.get("reason", "")).contains("放不进"), str(r))


func _test_compost_faulted() -> void:
	print("[C5] 故障与耐久")
	_fresh()
	InventoryManager.add_to_warehouse("manure", 6)
	BuildingManager.set_instance_state(bin_id, FacilityInstance.STATE_DISABLED)
	var r := CompostService.run_once(_bin())
	_check("停用时不做", int(r.get("batches_last_tick", 0)) == 0, str(r))
	_check("提示已停用", String(r.get("reason", "")).contains("停用"), str(r))
	BuildingManager.set_instance_state(bin_id, FacilityInstance.STATE_ACTIVE)
	BuildingManager.get_instance(bin_id).configuration["durability"] = 0
	var r2 := CompostService.run_once(_bin())
	_check("耐久为 0 不做", int(r2.get("batches_last_tick", 0)) == 0, str(r2))
	_check("提示耐久不足", String(r2.get("reason", "")).contains("耐久"), str(r2))


func _test_feed_mix_item() -> void:
	print("[F1] 混合饲料物品")
	var d := InventoryManager.get_def("feed_mix")
	_check("物品已登记", not d.is_empty(), str(d))
	_check("名称是混合饲料", String(d.get("name", "")) == "混合饲料", str(d.get("name", "")))
	_check("价格 22", int(d.get("price", 0)) == 22, str(d.get("price", 0)))
	var icons: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://art/item_icons.json"))
	_check("有图标映射", typeof(icons) == TYPE_DICTIONARY and (icons as Dictionary).has("feed_mix"))


func _test_feed_mix_recipe() -> void:
	print("[F2] 磨坊混合饲料配方")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/processing_recipes.json"))
	var found: Dictionary = {}
	for raw in (parsed as Dictionary).get("recipes", []):
		if String((raw as Dictionary).get("id", "")) == "mill_mixed_feed":
			found = raw
	_check("配方存在", not found.is_empty())
	_check("在磨坊加工", String(found.get("facility", "")) == "mill", str(found.get("facility", "")))
	var ins: Array = found.get("inputs", [])
	_check("要 2 玉米 + 1 小麦", ins.size() == 2, str(ins))
	_check("产出 3 份混合饲料", int(((found.get("outputs", []) as Array)[0] as Dictionary).get("n", 0)) == 3,
		str(found.get("outputs", [])))


func _test_feed_mix_bonus() -> void:
	print("[F3] 喂混合饲料精神加成")
	var sp: Dictionary = AnimalManager.get_def("chicken")
	var feed_list: Array = sp.get("feed_items", [])
	_check("鸡的饲料首选加工饲料（强化→混合）",
		not feed_list.is_empty() and ["feed_bone", "feed_mix"].has(String(feed_list[0])), str(feed_list))
	_check("鸡还能吃混合饲料", feed_list.has("feed_mix"), str(feed_list))
	var r := AnimalManager.buy("chicken")
	_check("买到鸡", bool(r.get("ok", false)), str(r))
	var a: Dictionary = AnimalManager.animals[0]
	a["last_fed_day"] = TimeManager.day_index - 1
	a["happiness"] = 50
	InventoryManager.add_item("feed_mix", 3)
	var f := AnimalManager.feed(String(a.get("id", "")))
	_check("喂食成功", bool(f.get("ok", false)), str(f))
	_check("用的就是混合饲料", String(f.get("item", "")) == "feed_mix", str(f.get("item", "")))
	var gained := int(a.get("happiness", 0)) - 50
	_check("精神 +10（6 基础 + 4 混合）", gained == 10, "实际 +%d" % gained)


func _test_auto_feed_prefers_mix() -> void:
	print("[F4] 自动照料优先用混合饲料")
	_fresh()
	for _i in range(2):
		AnimalManager.buy("chicken")
	for a2 in AnimalManager.animals:
		a2["last_fed_day"] = TimeManager.day_index - 1
		a2["last_water_day"] = TimeManager.day_index - 1
	InventoryManager.add_to_warehouse("feed_grain", 10)
	InventoryManager.add_to_warehouse("feed_mix", 10)
	var inst := BuildingManager.get_instance(String((BuildingManager.instances as Array).filter(
		func(x): return x is FacilityInstance and (x as FacilityInstance).definition_id == "auto_care_station")[0].instance_id))
	var r := LivestockCareService.run_once(inst)
	_check("自动喂 2 只", int(r.get("fed_last_tick", 0)) == 2, str(r))
	_check("仓库混合饲料被用掉 2 份", InventoryManager.count_in("warehouse", "feed_mix") == 8,
		str(InventoryManager.count_in("warehouse", "feed_mix")))
	_check("谷物饲料没动", InventoryManager.count_in("warehouse", "feed_grain") == 10,
		str(InventoryManager.count_in("warehouse", "feed_grain")))


func _test_maintenance_entries() -> void:
	print("[M1] 耐久配置")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/facility_maintenance.json"))
	var by: Dictionary = (parsed as Dictionary).get("by_definition", {})
	_check("自动照料台有耐久条目", by.has("auto_care_station"))
	_check("照料台日磨损 3", int((by.get("auto_care_station", {}) as Dictionary).get("wear_per_day", 0)) == 3,
		str(by.get("auto_care_station", {})))
	_check("堆肥箱有耐久条目", by.has("compost_bin"))
	var station: Dictionary = BuildingManager.defs.get("auto_care_station", {})
	_check("照料台有动力接口", ((station.get("ports", []) as Array).size() > 0), str(station.get("ports", [])))
	var power: Dictionary = (station.get("farm_automation", {}) as Dictionary).get("power", {})
	_check("照料台需求 2500 动力", int(power.get("demand_per_tick", 0)) == 2500, str(power))
	_check("动力半径 4 格", int(power.get("range_from_machine", 0)) == 4, str(power))