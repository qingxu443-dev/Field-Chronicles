extends Node
## 无头集成测试：真实跑一遍种植/生长/收获/买卖/存档/季节循环/压力测试
## 运行：godot --headless --path <project> res://tests/test_runner.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 自动化测试 ========")
	TimeManager.running = false
	_test_data()
	_test_farm_basic()
	_test_growth_and_harvest()
	_test_seasons()
	_test_economy()
	_test_inventory_integrity()
	_test_save_load()
	_test_corrupt_save()
	_test_interiors()
	_test_sleep_and_season()
	_test_stress()

	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.total_minutes = 6 * 60
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	SoilManager.build_farm(WorldManager.FARM_RECT)
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	EconomyManager.reset()


func _first_cell() -> Vector2i:
	# 农田中部偏左：壤土（保水与透气最均衡）
	return WorldManager.FARM_RECT.position + Vector2i(11, 1)


# ---------------------------------------------------------------- 测试
func _test_data() -> void:
	print("[T1] 数据完整性")
	_check("作物定义 >= 10 个栽培品种", CropManager.order.size() >= 10, "实际 %d" % CropManager.order.size())
	var eight := ["wheat", "corn", "potato", "carrot", "tomato", "strawberry", "pumpkin", "lettuce"]
	var has_all := true
	for c in eight:
		if not CropManager.defs.has(c):
			has_all = false
	_check("八种基础作物齐全", has_all)
	var stages_ok := true
	for c in CropManager.order:
		var def := CropManager.get_def(c)
		if (def.get("stages", []) as Array).size() < 5:
			stages_ok = false
	_check("每种作物 >= 5 个生长阶段", stages_ok)
	_check("三种土壤类型", SoilManager.defs.size() == 3, "实际 %d" % SoilManager.defs.size())
	_check("工具 4 件", InventoryManager.tools.size() == 4, "实际 %d" % InventoryManager.tools.size())


func _test_farm_basic() -> void:
	print("[T2] 开垦 / 浇水 / 播种")
	_fresh()
	var cell := _first_cell()
	var c := SoilManager.get_cell(cell)
	_check("初始未开垦", not c.tilled)
	_check("开垦成功", SoilManager.till(cell) and c.tilled)
	var m0 := c.moisture
	SoilManager.water(cell, 0.4)
	_check("浇水提升湿度", c.moisture > m0)
	InventoryManager.add_item("seed_wheat", 2)
	InventoryManager.remove_item("seed_wheat", 1)
	SoilManager.set_crop(cell, "wheat", TimeManager.day_index)
	_check("播种后格子有作物", c.crop_id == "wheat")
	_check("非农田不能开垦", not SoilManager.till(Vector2i(0, 0)))


func _test_growth_and_harvest() -> void:
	print("[T3] 生长 / 阶段 / 收获")
	_fresh()
	var cell := _first_cell()
	SoilManager.till(cell)
	SoilManager.set_crop(cell, "wheat", 0)
	var c := SoilManager.get_cell(cell)
	var def := CropManager.get_def("wheat")
	var stage_before := CropManager.stage_index(c.growth, def)
	for d in 6:
		SoilManager.water(cell, 0.6)
		SimulationScheduler.simulate_days(1)
	var stage_after := CropManager.stage_index(c.growth, def)
	_check("作物随时间生长", c.growth > 0.0, "growth=%.2f" % c.growth)
	_check("阶段推进", stage_after > stage_before, "%d -> %d" % [stage_before, stage_after])
	_check("6 天后成熟", CropManager.is_mature(c), "growth=%.2f" % c.growth)
	var result := CropManager.harvest(c)
	_check("收获产出", not result.is_empty() and int(result.get("amount", 0)) > 0, str(result))
	_check("收获后田地清空", c.crop_id == "")
	_check("收获保留田间记录", c.last_crop == "wheat")

	# 缺水生长变慢（直接对比生长速率，排除降雨干扰）
	_fresh()
	var cell2 := _first_cell()
	SoilManager.till(cell2)
	SoilManager.set_crop(cell2, "wheat", 0)
	var c2 := SoilManager.get_cell(cell2)
	var def2 := CropManager.get_def("wheat")
	c2.moisture = 0.05
	var d_dry := CropManager.growth_delta(c2, def2, 1440.0, 20.0)
	c2.moisture = 0.9
	var d_wet := CropManager.growth_delta(c2, def2, 1440.0, 20.0)
	_check("缺水显著减慢生长", d_dry < d_wet * 0.5, "dry=%.4f wet=%.4f" % [d_dry, d_wet])
	var cold := CropManager.growth_delta(c2, def2, 1440.0, -8.0)
	_check("低温显著减慢生长", cold < d_wet * 0.5, "cold=%.4f" % cold)


func _test_seasons() -> void:
	print("[T4] 季节循环")
	_fresh()
	var start_year := TimeManager.year
	TimeManager.advance_minutes(1440 * 45)
	_check("45 天后季节推进", TimeManager.season > 0 or TimeManager.year > start_year, "season=%d year=%d" % [TimeManager.season, TimeManager.year])
	_check("季节循环回到合法范围", TimeManager.season >= 0 and TimeManager.season <= 3)
	_check("日期在季节内", TimeManager.day >= 1 and TimeManager.day <= TimeManager.DAYS_PER_SEASON)
	var winter_ok := true
	for c in CropManager.order:
		var seasons: Array = CropManager.get_def(c).get("season", [])
		if seasons.is_empty():
			winter_ok = false
	_check("每种作物都有种植季节", winter_ok)


func _test_economy() -> void:
	print("[T5] 经济系统")
	_fresh()
	var money0 := EconomyManager.money
	_check("初始资金 600", money0 == 600, "实际 %d" % money0)
	var price := EconomyManager.seed_price("wheat")
	var ok := EconomyManager.buy_seed("wheat", 2)
	_check("购买种子成功", ok)
	_check("资金扣除", EconomyManager.money == money0 - price * 2, "money=%d" % EconomyManager.money)
	_check("种子进入背包", InventoryManager.get_count("seed_wheat") == 2)
	var before := EconomyManager.money
	InventoryManager.add_item("crop_wheat", 3)
	var gained := EconomyManager.sell_item("crop_wheat", 3)
	_check("出售获得资金", gained > 0 and EconomyManager.money == before + gained)
	_check("售出后背包清空", InventoryManager.get_count("crop_wheat") == 0)
	EconomyManager.money = 5
	_check("资金不足不能购买", not EconomyManager.buy_seed("pumpkin", 1))
	_check("非农产品不能出售", EconomyManager.sell_item("seed_wheat", 1) == 0)


func _test_inventory_integrity() -> void:
	print("[T6] 库存一致性")
	_fresh()
	InventoryManager.add_item("crop_corn", 5)
	InventoryManager.store_to_warehouse("crop_corn", 5)
	_check("存入仓库后背包为空", InventoryManager.get_count("crop_corn") == 0)
	_check("仓库数量正确", int(InventoryManager.warehouse.get("crop_corn", 0)) == 5)
	InventoryManager.take_from_warehouse("crop_corn", 2)
	_check("取出后数量正确", InventoryManager.get_count("crop_corn") == 2 and int(InventoryManager.warehouse.get("crop_corn", 0)) == 3)
	var total := 0
	for e in InventoryManager.list_bag():
		total += int(e["count"])
	_check("背包条目数量一致", total == 2, "total=%d" % total)
	# 背包格上限：全部 22 种物品都放得下，且不超过 24 格
	for id in InventoryManager.item_defs.keys():
		var d: Dictionary = InventoryManager.item_defs[id]
		if String(d.get("type", "")) == "tool" or String(d.get("type", "")) == "special":
			continue
		InventoryManager.add_item(String(id), 1)
	_check("背包不超过 24 格", InventoryManager.bag.size() <= InventoryManager.BAG_SLOTS, "size=%d" % InventoryManager.bag.size())
	_check("所有农产品/种子均可入包", InventoryManager.bag.size() >= 20, "size=%d" % InventoryManager.bag.size())


func _test_save_load() -> void:
	print("[T7] 存档 / 读档")
	_fresh()
	var cell := _first_cell()
	SoilManager.till(cell)
	SoilManager.set_crop(cell, "tomato", 3)
	var c := SoilManager.get_cell(cell)
	c.growth = 0.42
	InventoryManager.add_item("crop_potato", 4)
	InventoryManager.add_item("seed_corn", 2)
	EconomyManager.money = 777
	TimeManager.season = 1
	TimeManager.day = 5
	TimeManager.year = 2
	var save_result := SaveManager.save_game(2, true)
	_check("保存成功", bool(save_result.get("ok", false)), str(save_result))

	# 打乱状态
	_fresh()
	EconomyManager.money = 1
	c.growth = 0.0
	c.crop_id = ""

	var load_result := SaveManager.load_game(2)
	_check("读取成功", bool(load_result.get("ok", false)), str(load_result))
	var c2 := SoilManager.get_cell(cell)
	_check("作物恢复", c2.crop_id == "tomato" and absf(c2.growth - 0.42) < 0.001, "%s %.3f" % [c2.crop_id, c2.growth])
	_check("土地开垦状态恢复", c2.tilled)
	_check("资金恢复", EconomyManager.money == 777, "money=%d" % EconomyManager.money)
	_check("背包恢复", InventoryManager.get_count("crop_potato") == 4)
	_check("日历恢复", TimeManager.season == 1 and TimeManager.day == 5 and TimeManager.year == 2)
	var info := SaveManager.slot_info(2)
	_check("槽位摘要可读", bool(info.get("exists", false)) and not bool(info.get("corrupt", false)))
	_check("存档带版本号", int(info.get("version", 0)) == SaveManager.SAVE_VERSION)


func _test_corrupt_save() -> void:
	print("[T8] 损坏存档保护")
	var path := SaveManager.slot_path(3)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("{ this is not json ")
	f.close()
	var r := SaveManager.load_game(3)
	_check("损坏存档被拒绝", not bool(r.get("ok", false)))
	_check("损坏存档未被覆盖删除", FileAccess.file_exists(path))
	var info := SaveManager.slot_info(3)
	_check("损坏存档被标记", bool(info.get("corrupt", false)))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _test_interiors() -> void:
	print("[T10] 室内场景")
	var f := FileAccess.open("res://data/interiors.json", FileAccess.READ)
	var data: Variant = JSON.parse_string(f.get_as_text()) if f != null else null
	_check("interiors.json 可读", typeof(data) == TYPE_DICTIONARY)
	if typeof(data) != TYPE_DICTIONARY:
		return

	var bf := FileAccess.open("res://data/buildings.json", FileAccess.READ)
	var bdata: Variant = JSON.parse_string(bf.get_as_text()) if bf != null else null
	var enters := 0
	if typeof(bdata) == TYPE_ARRAY:
		for b in bdata:
			if String(b.get("interact", "")) == "enter":
				enters += 1
	_check("三栋建筑的交互点都改成“进入”", enters == 3, "enter=%d" % enters)

	var interior = preload("res://scripts/world/interior_world.gd").new()
	var exited := [false]
	interior.exit_requested.connect(func() -> void: exited[0] = true)

	for id in ["house", "warehouse", "shop"]:
		_check("%s 有房间定义" % id, (data as Dictionary).has(id))
		var room: Dictionary = data[id]
		var w := int(room["size"][0])
		var h := int(room["size"][1])
		var door: Array = room["door"]
		var out_of_bounds := 0
		for p in room.get("props", []):
			var c: Array = p["cell"]
			if int(c[0]) < 1 or int(c[0]) > w - 2 or int(c[1]) < 1 or int(c[1]) > h - 1:
				out_of_bounds += 1
		var door_ok: bool = int(door[1]) == h - 1 and int(door[0]) >= 1 and int(door[0]) <= w - 3
		_check("%s 门在家具/墙体边界内" % id, door_ok and out_of_bounds == 0, "越界 %d 个" % out_of_bounds)
		_check("%s 房间可构建" % id, interior.build(id))
		var near: Dictionary = interior.get_nearest_interactable(interior.spawn_position(), 400.0)
		_check("%s 有可交互物件" % id, not near.is_empty())

	interior.build("house")
	exited[0] = false
	interior.activate("exit")
	_check("门口能离开回到农场", exited[0])
	_check("房间尺寸为 20×11 格", interior.size_px() == Vector2(20 * 32, 11 * 32))
	_check("默认状态在室外", not GameManager.is_inside())
	interior.queue_free()


func _test_sleep_and_season() -> void:
	print("[T11] 四季地表与作息限制")
	# 四季地形图集：四张都要存在，尺寸统一 8×3 格，换季只换纹理不换坐标
	var all_ok := true
	var size_ok := true
	for k in ["spring", "summer", "autumn", "winter"]:
		var path := "res://art/terrain_%s.png" % k
		if not ResourceLoader.exists(path):
			all_ok = false
			continue
		var img := Image.load_from_file(ProjectSettings.globalize_path(path))
		if img == null or img.get_size() != Vector2i(8 * 32, 3 * 32):
			size_ok = false
	_check("四季地形图集齐全", all_ok)
	_check("四季地形图集尺寸一致（8×3 格）", size_ok)

	var fw = preload("res://scripts/world/farm_world.gd").new()
	var tex_autumn := fw.call("_season_terrain", 2) as Texture2D
	var tex_winter := fw.call("_season_terrain", 3) as Texture2D
	_check("换季取到对应季节纹理", tex_autumn != null and String(tex_autumn.resource_path).contains("autumn")
		and tex_winter != null and String(tex_winter.resource_path).contains("winter"))
	_check("非法季节回退到合法纹理", fw.call("_season_terrain", 9) != null)
	fw.free()

	# 作息限制：只有农舍的床能睡
	var interior = preload("res://scripts/world/interior_world.gd").new()
	interior.build("warehouse")
	TimeManager.total_minutes = 23 * 60
	var before := TimeManager.total_minutes
	interior.activate("sleep")
	_check("仓库不能睡觉", TimeManager.total_minutes == before, "minutes=%d" % TimeManager.total_minutes)
	interior.build("house")
	interior.activate("sleep")
	_check("农舍可以睡觉并推进到清晨", TimeManager.total_minutes == TimeManager.START_CLOCK,
		"minutes=%d" % TimeManager.total_minutes)
	interior.queue_free()
	_fresh()


func _test_stress() -> void:
	print("[T9] 规模压力（300 株）")
	_fresh()
	var rect := WorldManager.FARM_RECT
	var planted := 0
	for y in range(rect.position.y, rect.position.y + rect.size.y):
		for x in range(rect.position.x, rect.position.x + rect.size.x):
			if planted >= 300:
				break
			var cell := Vector2i(x, y)
			SoilManager.till(cell)
			var crop: String = CropManager.order[planted % CropManager.order.size()]
			SoilManager.set_crop(cell, crop, 0)
			var c := SoilManager.get_cell(cell)
			c.growth = 0.1
			planted += 1
	_check("成功种下 300 株", planted == 300, "planted=%d" % planted)
	var t0 := Time.get_ticks_msec()
	SimulationScheduler.simulate_days(10)
	var elapsed := Time.get_ticks_msec() - t0
	print("  300 株 × 10 天模拟耗时 %d ms" % elapsed)
	_check("模拟性能可接受（< 5000ms）", elapsed < 5000, "%d ms" % elapsed)
	var any_growth := 0
	for c in SoilManager.cells.values():
		if c.growth > 0.1:
			any_growth += 1
	_check("作物在生长", any_growth > 200, "生长中 %d" % any_growth)
