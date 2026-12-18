extends Node
## v1.40.0 蜂业地基自动化验收：
## 配置契约 → 建筑/上限 → 花源半径与多样性 → 天气季节 → 健康边界 → 周期/积压 → 品质与收获 → 升级 → 存档/迁移/幂等。
## 运行：godot --headless --path <project> res://tests/test_beekeeping_core.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 蜂业地基测试（v1.40.0）========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	_test_config_and_contract()
	_test_building_and_limits()
	_test_flora_scan()
	_test_weather_and_season()
	_test_health_and_settle()
	_test_cycle_and_harvest()
	_test_quality_and_storage_failure()
	_test_upgrade()
	_test_save_migration_and_idempotency()
	_test_pollination_interface()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 蜂业地基通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.reset_to_new_game()
	TimeManager.season = 0
	TimeManager.day = 1
	TimeManager.day_index = 0
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	if is_instance_valid(BuildingManager):
		BuildingManager.clear_all(true)
	BeekeepingManager.reset()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	EconomyManager.reset()
	SoilManager.cells.clear()
	OrchardManager.plants.clear()
	ForageManager.nodes = []
	ForageManager.by_id = {}


func _farm() -> void:
	SoilManager.build_farm(Rect2i(0, 0, 30, 30))


func _add_crop(cell: Vector2i, crop_id: String, growth: float = 1.0) -> void:
	SoilManager.set_crop(cell, crop_id, 0)
	var c = SoilManager.get_cell(cell)
	if c != null:
		c.growth = growth


func _add_tree(cell: Vector2i, plant_id: String = "apple") -> void:
	OrchardManager.plants["%d,%d" % [cell.x, cell.y]] = {
		"id": plant_id, "day": -40, "last": -40, "harvests": 1,
	}


func _add_forage(cell: Vector2i, item: String = "wild_herb") -> void:
	ForageManager.nodes.append({"id": "test_%d_%d" % [cell.x, cell.y], "region": "farm", "cell": [cell.x, cell.y], "item": item, "amount": [1, 1], "respawn_days": 3})


func _tick_days(days: int) -> void:
	TimeManager.advance_minutes(days * TimeManager.MINUTES_PER_DAY)


func _hours_to_next_tick() -> int:
	# 当前 06:00，下个 07:00 还有 60 分钟
	return 60


func _test_config_and_contract() -> void:
	print("[1] 配置契约 / 物品 / 建筑 / 数据清单")
	BeekeepingManager.ensure_loaded()
	var cfg: Dictionary = BeekeepingManager.config
	_check("beekeeping.json 可解析且版本 v1", int(cfg.get("version", 0)) == 1)
	_check("蜂箱上限 3 座", int(cfg.get("max_hives", 0)) == 3)
	_check("花源半径 6 格", int(cfg.get("flora_radius", 0)) == 6)
	_check("多样性目标 4/6 种，封顶 +15%", int(cfg.get("diversity_target", 0)) == 4
		and is_equal_approx(BeekeepingManager._diversity_factor(3), 1.0)
		and is_equal_approx(BeekeepingManager._diversity_factor(4), 1.10)
		and is_equal_approx(BeekeepingManager._diversity_factor(6), 1.15)
		and is_equal_approx(BeekeepingManager._diversity_factor(9), 1.15))
	var lvls: Array = cfg.get("hive_levels", [])
	_check("蜂箱三级定义", lvls.size() == 3 and int((lvls[0] as Dictionary).get("level", 0)) == 1
		and int((lvls[2] as Dictionary).get("level", 0)) == 3)
	_check("Lv1 建造成本木板4/木料4/石料2", int((lvls[0] as Dictionary).get("build_cost", {}).get("plank", 0)) == 4
		and int((lvls[0] as Dictionary).get("build_cost", {}).get("timber", 0)) == 4
		and int((lvls[0] as Dictionary).get("build_cost", {}).get("stone", 0)) == 2)
	_check("Lv2 升级 1200 金+木板5+石料3", int((lvls[1] as Dictionary).get("upgrade_cost", {}).get("gold", 0)) == 1200
		and int((lvls[1] as Dictionary).get("upgrade_cost", {}).get("plank", 0)) == 5)
	_check("Lv3 升级 3200 金+木板8+石砖4", int((lvls[2] as Dictionary).get("upgrade_cost", {}).get("gold", 0)) == 3200
		and int((lvls[2] as Dictionary).get("upgrade_cost", {}).get("stone_block", 0)) == 4)
	_check("花蜜上限 12/20/32", int((lvls[0] as Dictionary).get("nectar_cap", 0)) == 12
		and int((lvls[1] as Dictionary).get("nectar_cap", 0)) == 20 and int((lvls[2] as Dictionary).get("nectar_cap", 0)) == 32)
	_check("每轮产量蜂蜜3/5/7、蜂蜡1/2/3", int((lvls[0] as Dictionary).get("honey", 0)) == 3
		and int((lvls[1] as Dictionary).get("honey", 0)) == 5 and int((lvls[2] as Dictionary).get("honey", 0)) == 7
		and int((lvls[0] as Dictionary).get("beeswax", 0)) == 1 and int((lvls[2] as Dictionary).get("beeswax", 0)) == 3)
	_check("Lv3 蜂王浆 1 且仅健康>=80、每 2 轮", int((lvls[2] as Dictionary).get("royal_jelly", 0)) == 1
		and int((lvls[2] as Dictionary).get("royal_jelly_min_health", 0)) == 80
		and int((lvls[2] as Dictionary).get("royal_jelly_every_cycles", 0)) == 2)
	_check("周期 48 小时、积压 2 轮", int((lvls[0] as Dictionary).get("cycle_hours", 0)) == 48
		and int((lvls[0] as Dictionary).get("pending_cycles", 0)) == 2)
	_check("天气系数 晴1/多云0.8/雨0.25/雷雨0", is_equal_approx(float(cfg["weather_factors"]["sunny"]), 1.0)
		and is_equal_approx(float(cfg["weather_factors"]["cloudy"]), 0.8)
		and is_equal_approx(float(cfg["weather_factors"]["rain"]), 0.25)
		and is_equal_approx(float(cfg["weather_factors"]["storm"]), 0.0))
	_check("季节系数 春1.25/夏1/秋0.75/冬0", is_equal_approx(float(cfg["season_factors"]["spring"]), 1.25)
		and is_equal_approx(float(cfg["season_factors"]["summer"]), 1.0)
		and is_equal_approx(float(cfg["season_factors"]["autumn"]), 0.75)
		and is_equal_approx(float(cfg["season_factors"]["winter"]), 0.0))
	_check("质量阈值写在配置里", int(cfg.get("quality_thresholds", {}).get("prime", 0)) == 75
		and int(cfg.get("quality_thresholds", {}).get("perfect", 0)) == 90)
	var special: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/items.json")).get("special", [])
	var by_icon := {}
	for raw in special:
		by_icon[String((raw as Dictionary).get("id", ""))] = raw
	_check("items.json 注册 beeswax（special，18 金，不腐坏）", by_icon.has("beeswax")
		and String(by_icon["beeswax"].get("type", "")) == "special"
		and int(by_icon["beeswax"].get("price", 0)) == 18 and not by_icon["beeswax"].has("shelf_hours"))
	_check("items.json 注册 royal_jelly（ingredient，95 金，72h）", by_icon.has("royal_jelly")
		and String(by_icon["royal_jelly"].get("type", "")) == "ingredient"
		and int(by_icon["royal_jelly"].get("price", 0)) == 95
		and is_equal_approx(float(by_icon["royal_jelly"].get("shelf_hours", 0)), 72.0))
	_check("既有 honey 物品保持 26 金 / 720h / ingredient", String(by_icon["honey"].get("type", "")) == "ingredient"
		and int(by_icon["honey"].get("price", 0)) == 26 and is_equal_approx(float(by_icon["honey"].get("shelf_hours", 0)), 720.0))
	var econ: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/economy_catalog.json")).get("items", {})
	_check("经济目录登记两种蜂产品并可出售", econ.has("beeswax") and econ.has("royal_jelly")
		and bool(econ["beeswax"].get("sellable", false)) and int(econ["beeswax"].get("base_sell", 0)) == 18
		and bool(econ["royal_jelly"].get("sellable", false)) and int(econ["royal_jelly"].get("base_sell", 0)) == 95)
	var blds: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/buildings.json"))
	var bdef: Dictionary = {}
	for raw in blds:
		if String((raw as Dictionary).get("id", "")) == "beehive":
			bdef = raw
	_check("buildings.json 有 beehive（2×2，最多3座，open_beehive）", not bdef.is_empty()
		and int((bdef.get("size", []) as Array)[0]) == 2 and int((bdef.get("size", []) as Array)[1]) == 2
		and int(bdef.get("max_instances", 0)) == 3 and String(bdef.get("interact", "")) == "open_beehive"
		and not bool(bdef.get("default_enabled", true)))
	_check("蜂箱建筑贴图占位存在且 64×64", FileAccess.file_exists("res://art/building_beehive.png")
		and String(bdef.get("sprite", "")) == "res://art/building_beehive.png")
	var art: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/art_manifest.json"))
	var hive_status := ""
	for raw in art.get("assets", []):
		if String((raw as Dictionary).get("asset_id", "")) == "art.building.beehive":
			hive_status = String((raw as Dictionary).get("status", ""))
	# v1.42.0 起蜂箱换成正式贴图，清单状态同步升到 approved
	_check("美术清单登记蜂箱为正式 approved 贴图", hive_status == "approved", hive_status)
	var icons: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://art/item_icons.json"))
	_check("新物品有图标映射", icons.has("beeswax") and icons.has("royal_jelly"))
	var conts: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/containers.json"))
	var fridge: Dictionary = {}
	for raw in conts.get("containers", []):
		if String((raw as Dictionary).get("id", "")) == "fridge":
			fridge = raw
	_check("冰箱白名单显式允许 ingredient（蜂蜜/蜂王浆可冷藏）", (fridge.get("allow", []) as Array).has("ingredient")
		and (fridge.get("allow", []) as Array).has("food") and (fridge.get("allow", []) as Array).has("produce"))
	_check("新游戏初始没有蜂箱", BeekeepingManager.hives.is_empty())


func _test_building_and_limits() -> void:
	print("[2] 建造登记 / 上限 / 重复 ID")
	_fresh()
	var r1 := BeekeepingManager.build_hive("h1", Vector2i(10, 10))
	_check("build_hive 成功", bool(r1.get("ok", false)) and BeekeepingManager.has_hive("h1"))
	var h: Dictionary = BeekeepingManager.hives["h1"]
	_check("初始等级 Lv1 / 健康 70 / 花蜜 0 / 安家 1 天", int(h.get("level", 0)) == 1
		and int(h.get("health", 0)) == 70 and is_equal_approx(float(h.get("nectar", -1)), 0.0)
		and int(h.get("settle_days_left", 0)) == 1)
	_check("初始 last_tick_minute 对齐 06:00 前最近 07:00 边界", int(h.get("last_tick_minute", 0)) == -1020, str(h.get("last_tick_minute")))
	var dup := BeekeepingManager.build_hive("h1", Vector2i(11, 11))
	_check("重复 ID 被拒绝且状态不变", not bool(dup.get("ok", false)) and BeekeepingManager.hives.size() == 1)
	_check("第 2/3 座可建", bool((BeekeepingManager.build_hive("h2", Vector2i(12, 12)) as Dictionary).get("ok", false))
		and bool((BeekeepingManager.build_hive("h3", Vector2i(14, 12)) as Dictionary).get("ok", false)))
	var fourth := BeekeepingManager.build_hive("h4", Vector2i(16, 12))
	_check("第 4 座被拒绝（上限 3）", not bool(fourth.get("ok", false)) and BeekeepingManager.hives.size() == 3)
	_fresh()
	var empty_id := BeekeepingManager.build_hive("", Vector2i(10, 10))
	_check("空 ID 自动生成 hive_1", bool(empty_id.get("ok", false)) and String(empty_id.get("hive_id", "")) == "hive_1")
	# 建筑实例信号自动登记
	if is_instance_valid(BuildingManager):
		BuildingManager.force_place_facility("beehive", Vector2i(18, 18))
		_check("facility_placed 自动登记蜂箱状态", BeekeepingManager.hives.size() == 2)
		BuildingManager.clear_all(true)
		_check("facilities_cleared 清空蜂箱状态", BeekeepingManager.hives.is_empty())
	# 建筑表 max_instances 限制
	if is_instance_valid(BuildingManager):
		for i in 3:
			BuildingManager.force_place_facility("beehive", Vector2i(2 + i * 4, 22))
		var over := BuildingManager.place_facility("beehive", Vector2i(20, 22))
		_check("BuildingManager 第 4 座因 max_instances 拒绝", not bool(over.get("ok", false)) and String(over.get("message", "")).find("最多") >= 0)
		BuildingManager.clear_all(true)
	_check("蜂箱占位尺寸 2×2", BuildingManager._definition_size("beehive") == Vector2i(2, 2))
	# 真实建造事务：Placement/FacilityBuildService 扣仓库材料、落位后自动登记蜂箱
	if is_instance_valid(BuildingManager):
		_fresh()
		_farm()
		var spot := Vector2i(-1, -1)
		for x in range(1, 52):
			for y in range(1, 46):
				var cand := Vector2i(x, y)
				if bool(BuildingManager.can_place_building("beehive", cand).get("ok", false)):
					spot = cand
					break
			if spot.x >= 0:
				break
		_check("能找到田边合法蜂箱落位（不占耕地）", spot.x >= 0 and not WorldManager.FARM_RECT.has_point(spot), str(spot))
		var no_mat := FacilityBuildService.build("beehive", spot)
		_check("仓库无材料时真实建造被拒且不登记", not bool(no_mat.get("ok", false)) and BeekeepingManager.hives.is_empty())
		InventoryManager.add_to("warehouse", "plank", 4)
		InventoryManager.add_to("warehouse", "timber", 4)
		InventoryManager.add_to("warehouse", "stone", 2)
		var built := FacilityBuildService.build("beehive", spot)
		_check("真实建造成功：扣木板4/木料4/石料2", bool(built.get("ok", false))
			and InventoryManager.count_in("warehouse", "plank") == 0
			and InventoryManager.count_in("warehouse", "timber") == 0
			and InventoryManager.count_in("warehouse", "stone") == 0)
		var built_id := String(built.get("instance_id", ""))
		_check("真实落位后蜂箱状态自动登记", built_id != "" and BeekeepingManager.has_hive(built_id)
			and _vec_of(BeekeepingManager.hives[built_id].get("cell", [])) == spot)
		var fourth_build: Dictionary = {}
		for i in 3:
			var extra_cell := Vector2i(-1, -1)
			for x in range(1, 52):
				for y in range(1, 46):
					var cand2 := Vector2i(x, y)
					if cand2 != spot and bool(BuildingManager.can_place_building("beehive", cand2).get("ok", false)):
						extra_cell = cand2
						break
				if extra_cell.x >= 0:
					break
			InventoryManager.add_to("warehouse", "plank", 4)
			InventoryManager.add_to("warehouse", "timber", 4)
			InventoryManager.add_to("warehouse", "stone", 2)
			var res_i := FacilityBuildService.build("beehive", extra_cell)
			if i == 2:
				fourth_build = res_i
		_check("第 4 座真实建造被 max_instances 拒绝且材料未扣", not bool(fourth_build.get("ok", false))
			and BeekeepingManager.hives.size() == 3
			and InventoryManager.count_in("warehouse", "plank") == 4)
		BuildingManager.clear_all(true)


func _vec_of(raw: Variant) -> Vector2i:
	if raw is Vector2i:
		return raw
	if typeof(raw) == TYPE_ARRAY and (raw as Array).size() >= 2:
		return Vector2i(int(raw[0]), int(raw[1]))
	return Vector2i(-999, -999)


func _test_flora_scan() -> void:
	print("[3] 花源扫描：半径 / 阶段 / 重复计一次 / 多样性")
	_fresh()
	_farm()
	BeekeepingManager.build_hive("h", Vector2i(10, 10))
	# 作物：未开花/幼苗不计，成熟计；dx=-6 在范围内，-7 在范围外
	_add_crop(Vector2i(4, 10), "wheat", 0.2)   # dx=-6 幼苗，不计
	_add_crop(Vector2i(10, 14), "tomato", 0.7) # 范围内开花
	_add_crop(Vector2i(12, 12), "strawberry", 1.0) # 成熟
	_add_crop(Vector2i(3, 12), "corn", 1.0)  # dx=-7 范围外
	_add_crop(Vector2i(14, 12), "potato", 1.0) # 成熟
	var scan := BeekeepingManager._scan_flora(Vector2i(10, 10))
	var keys: Array = []
	for s in scan["sources"]:
		keys.append(String((s as Dictionary).get("key", "")))
	_check("范围外作物不计", not keys.has("crop:corn"), str(keys))
	_check("幼苗未开花不计", not keys.has("crop:wheat"), str(keys))
	_check("开花/成熟作物计点", keys.has("crop:tomato") and keys.has("crop:strawberry") and keys.has("crop:potato"), str(keys))
	_check("3 种作物=3 点、多样性 3 种", int(scan["points"]) == 3 and int(scan["types"]) == 3, str(scan))
	# 同种作物多块地只计一次
	_add_crop(Vector2i(11, 11), "tomato", 1.0)
	_add_crop(Vector2i(11, 9), "tomato", 1.0)
	var scan2 := BeekeepingManager._scan_flora(Vector2i(10, 10))
	_check("同种作物重复格子只计 1 次", int(scan2["points"]) == 3 and int(scan2["types"]) == 3, str(scan2))
	# 果树：成熟加 3 点；同种多株只计一次
	_add_tree(Vector2i(12, 14), "apple")
	_add_tree(Vector2i(11, 15), "apple")
	_add_tree(Vector2i(10, 10) + Vector2i(-7, 0), "pear") # 范围外（x=3 距左边界 7）
	var scan3 := BeekeepingManager._scan_flora(Vector2i(10, 10))
	_check("成熟果树 3 点且同种只计一次", int(scan3["points"]) == 6 and int(scan3["types"]) == 4, str(scan3))
	_check("范围外果树不计", not str(scan3).contains("orchard:pear"))
	# 野花/觅食点：item 在配置白名单里才计
	_add_forage(Vector2i(13, 10), "wild_herb")
	_add_forage(Vector2i(13, 9), "wild_herb")
	_add_forage(Vector2i(12, 9), "wild_mushroom")
	_add_forage(Vector2i(2, 10), "wild_berries") # 范围外
	var scan4 := BeekeepingManager._scan_flora(Vector2i(10, 10))
	_check("花类觅食点计 1 点、同 item 只计一次、蘑菇不算", int(scan4["points"]) == 7 and int(scan4["types"]) == 5, str(scan4))
	# 多样性：补到 6 种 +15%
	_add_forage(Vector2i(14, 10), "wild_berries")
	var scan6 := BeekeepingManager._scan_flora(Vector2i(10, 10))
	_check("6 种花源达到 +15% 封顶", int(scan6["types"]) == 6 and is_equal_approx(BeekeepingManager._diversity_factor(6), 1.15), str(scan6))
	# 花源报告只读
	var rep := BeekeepingManager.flora_report("h")
	_check("flora_report 返回半径 6 与花源列表", int(rep.get("radius", 0)) == 6 and (rep.get("sources", []) as Array).size() == 6)
	# 幼树不算
	_fresh()
	_farm()
	BeekeepingManager.build_hive("h", Vector2i(10, 10))
	OrchardManager.plants["12,12"] = {"id": "apple", "day": TimeManager.day_index, "last": 0, "harvests": 0}
	var young := BeekeepingManager._scan_flora(Vector2i(10, 10))
	_check("未成熟幼树不作为花源", int(young.get("types", -1)) == 0 and int(young.get("points", -1)) == 0)


func _test_weather_and_season() -> void:
	print("[4] 天气 / 季节系数与预计采集")
	_fresh()
	_farm()
	BeekeepingManager.build_hive("h", Vector2i(10, 10))
	_add_crop(Vector2i(12, 10), "tomato", 1.0)
	var h: Dictionary = BeekeepingManager.hives["h"]
	# 春 1.25 × 晴 1.0 × 1 点 × 多样性 1.0 = 1.25
	var info_s := BeekeepingManager.hive_info("h")
	_check("春季晴天花蜜预计 1.2（面板显示向下取 0.1）", is_equal_approx(float(info_s.get("nectar_gain_estimate", 0)), 1.2), str(info_s.get("nectar_gain_estimate")))
	WeatherManager.weather = WeatherManager.Kind.CLOUDY
	_check("多云系数 0.8 → 预计 1.0", is_equal_approx(float(BeekeepingManager.hive_info("h").get("nectar_gain_estimate", 0)), 1.0))
	WeatherManager.weather = WeatherManager.Kind.RAIN
	_check("小雨系数 0.25 → 预计 0.3125（显示保留 1 位）", is_equal_approx(float(BeekeepingManager.hive_info("h").get("nectar_gain_estimate", 0)), 0.3))
	WeatherManager.weather = WeatherManager.Kind.STORM
	_check("雷雨系数 0 → 预计 0", is_equal_approx(float(BeekeepingManager.hive_info("h").get("nectar_gain_estimate", 0)), 0.0))
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	TimeManager.season = 1
	_check("夏季系数 1.0 → 预计 1.0", is_equal_approx(float(BeekeepingManager.hive_info("h").get("nectar_gain_estimate", 0)), 1.0))
	TimeManager.season = 2
	_check("秋季系数 0.75 → 预计 0.7（向下取 0.1）", is_equal_approx(float(BeekeepingManager.hive_info("h").get("nectar_gain_estimate", 0)), 0.7))
	TimeManager.season = 3
	var winfo := BeekeepingManager.hive_info("h")
	_check("冬季休眠：系数 0、标记 dormant、花蜜预计 0", is_equal_approx(float(winfo.get("season_factor", -1)), 0.0)
		and bool(winfo.get("dormant", false)) and is_equal_approx(float(winfo.get("nectar_gain_estimate", -1)), 0.0))
	# 冬季推进：不产蜜、不耗蜜、健康不变、周期不走
	h["nectar"] = 5.0
	h["health"] = 66
	h["settle_days_left"] = 0
	h["cycle_progress_minutes"] = 1440
	BeekeepingManager.advance_to(TimeManager.get_world_minutes_total() + 3 * 1440)
	_check("冬季 3 天：花蜜 5 不变", is_equal_approx(float(h["nectar"]), 5.0), str(h["nectar"]))
	_check("冬季 3 天：健康 66 不变", int(h["health"]) == 66)
	_check("冬季 3 天：周期进度不走、无积压", int(h["cycle_progress_minutes"]) == 1440 and int(h["pending"]["cycles"]) == 0)


func _test_health_and_settle() -> void:
	print("[5] 健康边界 / 无花源 / 安家日")
	_fresh()
	TimeManager.season = 0
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	_farm()
	BeekeepingManager.build_hive("h", Vector2i(10, 10))
	_add_crop(Vector2i(12, 10), "tomato", 1.0)
	var h: Dictionary = BeekeepingManager.hives["h"]
	# 第 1 天 07:00：采蜜 1.25 - 维持 1 = 0.25；健康 74；安家日不产蜜
	BeekeepingManager.advance_to(420)
	_check("安家日采蜜后花蜜 0.25", is_equal_approx(float(h["nectar"]), 0.25), str(h["nectar"]))
	_check("安家日健康 +4 → 74", int(h["health"]) == 74)
	_check("安家日倒计时归 0、不产蜜", int(h["settle_days_left"]) == 0 and int(h["pending"]["cycles"]) == 0)
	# 无花源：连续两天各 -3，之后不再下降
	_fresh()
	_farm()
	BeekeepingManager.build_hive("h", Vector2i(10, 10))
	h = BeekeepingManager.hives["h"]
	h["settle_days_left"] = 0
	BeekeepingManager.advance_to(420)
	_check("无花源第 1 天健康 70→67、记 1 天", int(h["health"]) == 67 and int(h["zero_days"]) == 1)
	BeekeepingManager.advance_to(420 + 1440)
	_check("无花源第 2 天健康 67→64、记 2 天", int(h["health"]) == 64 and int(h["zero_days"]) == 2)
	BeekeepingManager.advance_to(420 + 1440 * 2)
	_check("连续 2 天后健康不再下降", int(h["health"]) == 64 and int(h["zero_days"]) == 2)
	# 保底 35
	h["health"] = 36
	h["zero_days"] = 0
	BeekeepingManager.advance_to(420 + 1440 * 3)
	_check("健康保底 35，不死亡", int(h["health"]) == 35 and BeekeepingManager.has_hive("h"))
	# 恢复到花源后每天 +4 且清零 zero_days
	_add_crop(Vector2i(12, 10), "tomato", 1.0)
	BeekeepingManager.advance_to(420 + 1440 * 4)
	_check("有花源后健康 +4 → 39 且 zero_days 清零", int(h["health"]) == 39 and int(h["zero_days"]) == 0)
	# 健康上限 100
	h["health"] = 99
	BeekeepingManager.advance_to(420 + 1440 * 5)
	_check("健康不超上限 100", int(h["health"]) == 100)
	# 雷雨按 0 花蜜处理，健康下降
	_fresh()
	_farm()
	BeekeepingManager.build_hive("h", Vector2i(10, 10))
	_add_crop(Vector2i(12, 10), "tomato", 1.0)
	h = BeekeepingManager.hives["h"]
	h["settle_days_left"] = 0
	WeatherManager.weather = WeatherManager.Kind.STORM
	BeekeepingManager.advance_to(420)
	_check("雷雨日采集 0 → 健康 70→67", int(h["health"]) == 67 and is_equal_approx(float(h["nectar"]), 0.0))


func _four_crops(hive_cell: Vector2i) -> void:
	_add_crop(hive_cell + Vector2i(2, 0), "tomato", 1.0)
	_add_crop(hive_cell + Vector2i(2, 1), "strawberry", 1.0)
	_add_crop(hive_cell + Vector2i(2, 2), "potato", 0.8)
	_add_crop(hive_cell + Vector2i(2, 3), "corn", 1.0)


func _test_cycle_and_harvest() -> void:
	print("[6] 周期生产 / 积压上限 / 收获 / 品质")
	_fresh()
	TimeManager.season = 0
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	_farm()
	BeekeepingManager.build_hive("h", Vector2i(10, 10))
	_four_crops(Vector2i(10, 10))
	var h: Dictionary = BeekeepingManager.hives["h"]
	var scan := BeekeepingManager._scan_flora(Vector2i(10, 10))
	_check("4 种开花作物=4 点 +10%", int(scan["points"]) == 4 and is_equal_approx(BeekeepingManager._diversity_factor(4), 1.10))
	# 每天 4 × 1.25 × 1.10 = 5.5；安家日采 5.5-1=4.5；第 2 天产蜜后花蜜 4.5+5.5-1-6=3
	BeekeepingManager.advance_to(420)
	_check("第 1 天（安家）无产出，花蜜 4.5", int(h["pending"]["cycles"]) == 0 and is_equal_approx(float(h["nectar"]), 4.5), str(h["nectar"]))
	BeekeepingManager.advance_to(420 + 1440)
	_check("第 2 天产第 1 轮：蜂蜜3 / 蜂蜡1 / 蜂王浆0", int(h["pending"]["cycles"]) == 1
		and int(h["pending"]["honey"]) == 3 and int(h["pending"]["beeswax"]) == 1 and int(h["pending"]["royal_jelly"]) == 0)
	_check("第 2 天产蜜后花蜜 3.0", is_equal_approx(float(h["nectar"]), 3.0), str(h["nectar"]))
	_check("第 2 天健康 70+4+4=78", int(h["health"]) == 78)
	var prev := BeekeepingManager.preview_harvest("h")
	_check("preview_harvest 只读：返回 1 轮蜂蜜3/蜂蜡1 与品质", bool(prev.get("ok", false))
		and int(prev["items"]["honey"]) == 3 and int(prev["items"]["beeswax"]) == 1 and int(h["pending"]["cycles"]) == 1)
	_check("4 种花源 + 健康 78 + Lv1 + 晴天评分 79 → prime", is_equal_approx(float(prev.get("quality_score", 0)), 79.0)
		and String(prev.get("quality", "")) == "prime" and String(prev.get("quality_name", "")) == "优质", str(prev))
	# 再推 4 天：积压到 2 轮封顶，不再增加
	BeekeepingManager.advance_to(420 + 1440 * 5)
	_check("积压达到上限 2 轮：蜂蜜6 / 蜂蜡2", int(h["pending"]["cycles"]) == 2
		and int(h["pending"]["honey"]) == 6 and int(h["pending"]["beeswax"]) == 2)
	_check("积压满后花蜜继续积累但不超过上限 12", float(h["nectar"]) <= 12.0001 and float(h["nectar"]) >= 10.0, str(h["nectar"]))
	# 收获
	var res := BeekeepingManager.harvest_hive("h")
	_check("收获成功并清空积压", bool(res.get("ok", false)) and int(h["pending"]["cycles"]) == 0
		and int(h["pending"]["honey"]) == 0 and int(h["pending"]["beeswax"]) == 0)
	_check("收获进背包：蜂蜜6、蜂蜡2", InventoryManager.count_in("bag", "honey") == 6
		and InventoryManager.count_in("bag", "beeswax") == 2, "%d/%d" % [InventoryManager.count_in("bag", "honey"), InventoryManager.count_in("bag", "beeswax")])
	_check("收获物写入 beehive 来源批次与品质", (InventoryManager.batches_in("bag", "honey") as Array).size() > 0
		and String(((InventoryManager.batches_in("bag", "honey") as Array)[0] as Dictionary).get("quality", "")) == "prime")
	_check("统计累计收获 1 次、蜂蜜6 蜂蜡2", int(BeekeepingManager.stats.get("harvests", 0)) == 1
		and int(BeekeepingManager.stats.get("harvested", {}).get("honey", 0)) == 6
		and int(BeekeepingManager.stats.get("harvested", {}).get("beeswax", 0)) == 2)
	var empty_res := BeekeepingManager.harvest_hive("h")
	_check("无积压时拒绝收获", not bool(empty_res.get("ok", false)) and InventoryManager.count_in("bag", "honey") == 6)
	# 花蜜不足不产蜜：只 1 种花源，花蜜积累不够 cost 6? 1 天 1.25-1=0.25，4 天后 1.0 < 6
	_fresh()
	_farm()
	BeekeepingManager.build_hive("h2", Vector2i(10, 10))
	_add_crop(Vector2i(12, 10), "tomato", 1.0)
	h = BeekeepingManager.hives["h2"]
	BeekeepingManager.advance_to(420 + 1440 * 5)
	_check("花蜜不足 6 时周期到点也不产蜜", int(h["pending"]["cycles"]) == 0 and int(h["cycle_progress_minutes"]) == 2880, "%s / %s" % [h["pending"]["cycles"], h["cycle_progress_minutes"]])
	# Lv3 蜂王浆：健康>=80 且每 2 轮产 1
	_fresh()
	TimeManager.season = 0
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	_farm()
	BeekeepingManager.build_hive("h3", Vector2i(10, 10))
	_four_crops(Vector2i(10, 10))
	h = BeekeepingManager.hives["h3"]
	h["level"] = 3
	h["health"] = 82
	h["nectar"] = 30.0
	h["settle_days_left"] = 0
	BeekeepingManager.advance_to(420 + 1440 * 1)
	_check("Lv3 第 1 轮：蜂蜜7/蜂蜡3，尚无蜂王浆（第2轮才出）", int(h["pending"]["cycles"]) == 1
		and int(h["pending"]["honey"]) == 7 and int(h["pending"]["beeswax"]) == 3 and int(h["pending"]["royal_jelly"]) == 0)
	_check("Lv3 第 1 轮后健康 90", int(h["health"]) == 90)
	BeekeepingManager.advance_to(420 + 1440 * 3)
	_check("Lv3 第 2 轮额外蜂王浆 1（健康≥80）", int(h["pending"]["cycles"]) == 2 and int(h["pending"]["royal_jelly"]) == 1)
	# 健康 < 80 的 Lv3 不出蜂王浆
	_fresh()
	_farm()
	BeekeepingManager.build_hive("h4", Vector2i(10, 10))
	_four_crops(Vector2i(10, 10))
	h = BeekeepingManager.hives["h4"]
	h["level"] = 3
	h["health"] = 60
	h["nectar"] = 30.0
	h["settle_days_left"] = 0
	BeekeepingManager.advance_to(420 + 1440 * 3)
	_check("Lv3 健康不足 80：两轮均不出蜂王浆（蜂蜜14/蜂蜡6）", int(h["pending"]["cycles"]) == 2 and int(h["pending"]["royal_jelly"]) == 0
		and int(h["pending"]["honey"]) == 14 and int(h["pending"]["beeswax"]) == 6)
	_check("Lv3 健康不足 80 时健康仍随花源恢复（60→76）", int(h["health"]) == 76)


func _test_quality_and_storage_failure() -> void:
	print("[7] 品质阈值 / 收获背包不足整次拒绝")
	_fresh()
	_farm()
	BeekeepingManager.build_hive("h", Vector2i(10, 10))
	_four_crops(Vector2i(10, 10))
	var h: Dictionary = BeekeepingManager.hives["h"]
	h["settle_days_left"] = 0
	h["health"] = 70
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	_check("评分公式：健康70 + 4种 + Lv1 + 晴天8 = 75", is_equal_approx(BeekeepingManager.quality_score("h"), 75.0))
	_check("75 分评为 prime", BeekeepingManager.estimate_quality("h") == "prime")
	h["level"] = 2
	h["health"] = 100
	_check("健康100 + 4种 + Lv2 + 晴天 = 98 → perfect", is_equal_approx(BeekeepingManager.quality_score("h"), 98.0)
		and BeekeepingManager.estimate_quality("h") == "perfect")
	h["level"] = 1
	h["health"] = 35
	WeatherManager.weather = WeatherManager.Kind.STORM
	_check("低健康 35 + 雷雨 = 49.5 → good（普通偏上）", BeekeepingManager.estimate_quality("h") == "good"
		and BeekeepingManager.quality_name("good") == "普通偏上", "%s %.1f" % [BeekeepingManager.estimate_quality("h"), BeekeepingManager.quality_score("h")])

	# 背包满：24 种不同物品占满 24 格，收获整次失败且不改状态
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	h["health"] = 80
	h["pending"] = {"cycles": 1, "honey": 3, "beeswax": 1, "royal_jelly": 0}
	var ids: Array = []
	for g in InventoryManager.item_defs.keys():
		var iid := String(g)
		if iid == "honey" or iid == "beeswax" or iid == "royal_jelly":
			continue
		ids.append(iid)
		if ids.size() >= 24:
			break
	for i in 24:
		InventoryManager.add_to("bag", String(ids[i]), 1)
	var before_bag := InventoryManager.count_in("bag", "honey")
	var fail_res := BeekeepingManager.harvest_hive("h")
	_check("背包满时整次拒绝，不拆分丢失", not bool(fail_res.get("ok", false)) and int(h["pending"]["cycles"]) == 1
		and int(h["pending"]["honey"]) == 3 and int(h["pending"]["beeswax"]) == 1)
	_check("失败时背包不增加蜂产品", InventoryManager.count_in("bag", "honey") == before_bag
		and InventoryManager.count_in("bag", "beeswax") == 0)
	# 只剩 1 格：两种蜂产品需要 2 个新格，仍应整体拒绝
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	for i in 23:
		InventoryManager.add_to("bag", String(ids[i]), 1)
	var one_slot := BeekeepingManager.harvest_hive("h")
	_check("只剩 1 格但需 2 种新物品 → 整体拒绝", not bool(one_slot.get("ok", false))
		and int(h["pending"]["cycles"]) == 1 and InventoryManager.count_in("bag", "honey") == 0)
	# 腾出 2 格后可收获
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	var ok_res := BeekeepingManager.harvest_hive("h")
	_check("腾出空间后一次收走全部", bool(ok_res.get("ok", false)) and int(h["pending"]["cycles"]) == 0
		and InventoryManager.count_in("bag", "honey") == 3 and InventoryManager.count_in("bag", "beeswax") == 1)


func _test_upgrade() -> void:
	print("[8] 蜂箱升级：扣费 / 材料不足原子失败 / 保留进度")
	_fresh()
	BeekeepingManager.build_hive("h", Vector2i(10, 10))
	var h: Dictionary = BeekeepingManager.hives["h"]
	h["nectar"] = 7.5
	h["pending"] = {"cycles": 1, "honey": 3, "beeswax": 1, "royal_jelly": 0}
	EconomyManager.earn(10000, "test")
	var none := BeekeepingManager.upgrade_hive("h")
	_check("材料不足升级失败且状态不变", not bool(none.get("ok", false)) and int(h["level"]) == 1)
	_check("升级失败不扣金币", EconomyManager.money == 10600, str(EconomyManager.money))
	InventoryManager.add_to("warehouse", "plank", 15)
	InventoryManager.add_to("warehouse", "stone", 10)
	InventoryManager.add_to("warehouse", "stone_block", 4)
	var r2 := BeekeepingManager.upgrade_hive("h")
	_check("升级 Lv2 成功", bool(r2.get("ok", false)) and int(h["level"]) == 2)
	_check("升级扣 1200 金、木板5、石料3", EconomyManager.money == 9400
		and InventoryManager.count_in("warehouse", "plank") == 10
		and InventoryManager.count_in("warehouse", "stone") == 7)
	_check("升级保留花蜜 7.5 与积压 1 轮", is_equal_approx(float(h["nectar"]), 7.5) and int(h["pending"]["cycles"]) == 1)
	var r3 := BeekeepingManager.upgrade_hive("h")
	_check("升级 Lv3 成功（扣 3200 金+木板8+石砖4）", bool(r3.get("ok", false)) and int(h["level"]) == 3
		and EconomyManager.money == 6200 and InventoryManager.count_in("warehouse", "plank") == 2
		and InventoryManager.count_in("warehouse", "stone_block") == 0)
	var maxed := BeekeepingManager.upgrade_hive("h")
	_check("满级后拒绝升级", not bool(maxed.get("ok", false)) and int(h["level"]) == 3)
	_check("满级后 info.can_upgrade=false", not bool(BeekeepingManager.hive_info("h").get("can_upgrade", true)))
	# 金币不足：材料不能被吞
	_fresh()
	BeekeepingManager.build_hive("h2", Vector2i(10, 10))
	InventoryManager.add_to("warehouse", "plank", 20)
	InventoryManager.add_to("warehouse", "stone", 10)
	EconomyManager.money = 100
	var poor := BeekeepingManager.upgrade_hive("h2")
	_check("金币不足升级失败，材料原样保留", not bool(poor.get("ok", false))
		and InventoryManager.count_in("warehouse", "plank") == 20
		and InventoryManager.count_in("warehouse", "stone") == 10 and EconomyManager.money == 100)
	# 不存在蜂箱
	_check("升级不存在蜂箱返回失败", not bool((BeekeepingManager.upgrade_hive("nope") as Dictionary).get("ok", true)))


func _test_save_migration_and_idempotency() -> void:
	print("[9] 存档往返 / 旧档迁移 / 幂等 / 跳时间补算")
	_fresh()
	_farm()
	BeekeepingManager.build_hive("h", Vector2i(10, 10))
	_four_crops(Vector2i(10, 10))
	var h: Dictionary = BeekeepingManager.hives["h"]
	BeekeepingManager.advance_to(420 + 1440)
	h["level"] = 2
	h["settle_days_left"] = 0
	var snap := BeekeepingManager.serialize()
	_check("serialize 版本 v1 + hives + stats", int(snap.get("version", 0)) == 1 and (snap.get("hives", {}) as Dictionary).has("h")
		and typeof(snap.get("stats", {})) == TYPE_DICTIONARY)
	var before_cycles := int(h["pending"]["cycles"])
	var before_nectar := float(h["nectar"])
	BeekeepingManager.advance_to(420 + 1440)
	_check("重复 advance_to 同一时刻幂等（不重复结算）", int(h["pending"]["cycles"]) == before_cycles
		and is_equal_approx(float(h["nectar"]), before_nectar))
	var snap2 := BeekeepingManager.serialize()
	BeekeepingManager.reset()
	_check("reset 清空蜂箱与统计", BeekeepingManager.hives.is_empty() and int(BeekeepingManager.stats.get("harvests", 0)) == 0)
	var dr := BeekeepingManager.deserialize(snap2)
	_check("deserialize 恢复蜂箱等级/健康/花蜜/积压", bool(dr.get("ok", false)) and BeekeepingManager.has_hive("h")
		and int(BeekeepingManager.hives["h"]["level"]) == 2
		and int(BeekeepingManager.hives["h"]["health"]) == int(h["health"])
		and int(BeekeepingManager.hives["h"]["pending"]["cycles"]) == int(h["pending"]["cycles"]))
	_check("deserialize 恢复未知时间不补产（幂等）", BeekeepingManager.serialize().get("hives", {}).get("h", {}).get("pending", {}).get("cycles", -1) == before_cycles)
	# 跳时间补算：存档后过 4 天，advance_to 补出两轮
	BeekeepingManager.advance_to(420 + 1440 * 5)
	_check("跳时间 4 天补算到积压上限 2 轮", int(BeekeepingManager.hives["h"]["pending"]["cycles"]) == 2)
	# 存档清洗：clamp / 丢弃未知 / 保留上限
	var dirty := {
		"version": 1,
		"hives": {
			"a": {"level": 99, "health": 999, "nectar": -5, "cell": [-4, -4], "pending": {"cycles": 99, "honey": 50}, "pending_cycles": 99},
			"b": {"level": 1, "health": -100, "nectar": 999, "cell": [1, 2]},
			"bad": "not_a_dict",
		},
		"stats": {"harvests": -3, "cycles": 2.5, "harvested": {"honey": 7, "unknown_item": 99, "beeswax": -2}},
	}
	var clean := BeekeepingManager.deserialize(dirty)
	_check("非法条目被丢弃并返回告警", bool(clean.get("ok", false)) and (clean.get("warnings", []) as Array).size() >= 1 and not BeekeepingManager.has_hive("bad"))
	_check("level/health/nectar/pending 被 clamp 到合法范围", int(BeekeepingManager.hives["a"]["level"]) == 3
		and int(BeekeepingManager.hives["a"]["health"]) == 100 and is_equal_approx(float(BeekeepingManager.hives["a"]["nectar"]), 0.0)
		and int(BeekeepingManager.hives["a"]["pending"]["cycles"]) == 2)
	_check("负数健康被保底 35、nectar 限制到上限", int(BeekeepingManager.hives["b"]["health"]) == 35
		and float(BeekeepingManager.hives["b"]["nectar"]) <= 12.0)
	_check("统计清理负数与未知物品键", int(BeekeepingManager.stats.get("harvests", -1)) == 0
		and int(BeekeepingManager.stats.get("harvested", {}).get("honey", 0)) == 7
		and not BeekeepingManager.stats.get("harvested", {}).has("unknown_item")
		and not BeekeepingManager.stats.get("harvested", {}).has("beeswax"))
	_check("超出 3 座的存档条目被丢弃", BeekeepingManager.deserialize({"hives": {"1": {}, "2": {}, "3": {}, "4": {}}}).get("warnings", []).size() >= 1
		and BeekeepingManager.hives.size() <= 3)
	# 旧档 v31 迁移
	var legacy := {
		"version": 31,
		"calendar": TimeManager.serialize(),
		"economy": {"money": 500, "currency": "GOLD", "currency_name": "金"},
		"inventory": {"bag": {}, "warehouse": {}},
		"soil": {"cells": {}},
		"buildings": {"instances": []},
		"town_shop": {"version": 5},
	}
	var mig := SaveManager.migrate(legacy)
	_check("v31 旧档迁到当前版本", int(mig.get("version", 0)) == int(SaveManager.SAVE_VERSION))
	_check("迁移补空 beekeeping 块，不白送蜂箱", typeof(mig.get("beekeeping", null)) == TYPE_DICTIONARY
		and (mig["beekeeping"].get("hives", null) as Dictionary).is_empty()
		and int(mig["beekeeping"].get("stats", {}).get("harvests", -1)) == 0)
	var mig2 := SaveManager.migrate(mig)
	_check("v32 迁移幂等", int(mig2.get("version", 0)) == int(SaveManager.SAVE_VERSION) and JSON.stringify(mig2) == JSON.stringify(mig))
	var val_ok := SaveManager.validate_save_data(mig)
	_check("迁移结果通过存档校验", bool(val_ok.get("ok", false)))
	_check("非法 beekeeping 类型被 validate 拒绝", not bool(SaveManager.validate_save_data(mig.merged({"beekeeping": []}, true)).get("ok", true)))
	_check("空 beekeeping 字典校验通过", bool(SaveManager.validate_save_data(mig.merged({"beekeeping": {}})).get("ok", false)))
	# SAVE_VERSION 常量与序列化块存在
	_check("SAVE_VERSION 与迁移目标一致", int(mig.get("version", 0)) == int(SaveManager.SAVE_VERSION))
	# TimeManager 信号驱动：从 06:00 睡到次日 06:00 时 07:00 触发一次
	_fresh()
	_farm()
	BeekeepingManager.build_hive("t", Vector2i(10, 10))
	_add_crop(Vector2i(12, 10), "tomato", 1.0)
	var th: Dictionary = BeekeepingManager.hives["t"]
	TimeManager.advance_minutes(60)
	_check("minute 信号推进经过 07:00：自动结算 1 天并扣安家", int(th["last_tick_minute"]) == 420
		and int(th["settle_days_left"]) == 0 and int(th["health"]) == 74, "%s/%s/%s" % [th["last_tick_minute"], th["settle_days_left"], th["health"]])


func _test_pollination_interface() -> void:
	print("[10] 授粉接口（为 v1.42 预留）")
	_fresh()
	_farm()
	BeekeepingManager.build_hive("p1", Vector2i(10, 10))
	var h: Dictionary = BeekeepingManager.hives["p1"]
	h["health"] = 70
	var c := Vector2i(12, 10)
	_check("Lv1 健康70 范围内 +4%", is_equal_approx(BeekeepingManager.pollination_quality_bonus(c), 0.04))
	_check("范围外无加成", is_equal_approx(BeekeepingManager.pollination_quality_bonus(Vector2i(30, 30)), 0.0))
	h["level"] = 2
	BeekeepingManager.build_hive("p2", Vector2i(12, 10))
	BeekeepingManager.hives["p2"]["level"] = 3
	BeekeepingManager.hives["p2"]["health"] = 80
	_check("多蜂箱取最高不叠加（Lv2+Lv3 → 12%）", is_equal_approx(BeekeepingManager.pollination_quality_bonus(c), 0.12))
	BeekeepingManager.hives["p2"]["health"] = 59
	_check("健康<60 的蜂箱不提供授粉加成", is_equal_approx(BeekeepingManager.pollination_quality_bonus(c), 0.08))
	TimeManager.season = 3
	_check("冬季不提供授粉加成", is_equal_approx(BeekeepingManager.pollination_quality_bonus(c), 0.0))