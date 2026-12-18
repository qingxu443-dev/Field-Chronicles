extends Node
## 蜂业表现与授粉（v1.42.0）
## 覆盖：授粉半径/健康门槛/等级加成不叠加、作物收获成色、果园收获成色、
##      正式蜂箱贴图与清单、蜂业知识进图鉴、蜜蜂表现节点接线。
## 运行：godot --headless --path <project> res://tests/test_bee_pollination.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 蜂业授粉测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_data()
	_test_bonus_basic()
	_test_bonus_gates()
	_test_bonus_levels()
	_test_crop_grade()
	_test_orchard_grade()
	_test_codex_and_fx()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 蜂业授粉通过 %d / 失败 %d ========" % [passed, failed])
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
	TimeManager.season = 1
	TimeManager.day = 5
	TimeManager.total_minutes = 9 * 60
	TimeManager.world_minutes_total = 1440 + 5 * 1440 + 9 * 60
	EconomyManager.reset()
	EconomyManager.money = 8000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	BeekeepingManager.reset_new_game()
	OrchardManager.reset_new_game()
	LandService.reset_new_game()
	RegionManager.reset_new_game()
	SoilManager.cells.clear()
	BreedingManager.reset_new_game()
	SoilManager.build_farm(Rect2i(9, 30, 22, 14))
	InventoryManager._build_item_defs()


func _free_cells(n: int) -> Array:
	var out: Array = []
	for y in range(30, 46):
		for x in range(9, 32):
			if out.size() >= n:
				return out
			var c := Vector2i(x, y)
			var sc = SoilManager.get_cell(c)
			if sc != null and String(sc.crop_id) == "":
				out.append(c)
	return out


func _hive_with(hid: String, cell: Vector2i, level: int, health: int) -> void:
	BeekeepingManager.build_hive(hid, cell)
	var h: Dictionary = BeekeepingManager.hives.get(hid, {})
	h["level"] = clampi(level, 1, 3)
	h["health"] = health
	BeekeepingManager.hives[hid] = h


# ---------------------------------------------------------------- P1 数据
func _test_data() -> void:
	print("[P1] 授粉参数与贴图")
	_fresh()
	var cfg: Dictionary = (_json("res://data/beekeeping.json") as Dictionary).duplicate(true)
	_check("授粉健康门槛 60", int(cfg.get("pollination_health_min", 0)) == 60)
	var bonus: Dictionary = cfg.get("pollination_bonus", {})
	_check("三级加成 4%/8%/12%",
		is_equal_approx(float(bonus.get("1", 0)), 0.04)
		and is_equal_approx(float(bonus.get("2", 0)), 0.08)
		and is_equal_approx(float(bonus.get("3", 0)), 0.12), str(bonus))
	_check("授粉半径 6 格", int(cfg.get("flora_radius", 0)) == 6)
	var art: Dictionary = _json("res://data/art_manifest.json")
	var entry := {}
	for raw in art.get("assets", []):
		if String((raw as Dictionary).get("asset_id", "")) == "art.building.beehive":
			entry = raw
	_check("蜂箱贴图状态 approved", String(entry.get("status", "")) == "approved", String(entry.get("status", "")))
	var img := Image.new()
	var ok := img.load_png_from_buffer(FileAccess.get_file_as_bytes("res://art/building_beehive.png")) == OK
	_check("蜂箱贴图能解码且 64×64", ok and img.get_width() == 64 and img.get_height() == 64,
		"%d×%d" % [img.get_width(), img.get_height()])
	# 贴图必须真的有画东西：不透明像素要够多，不能是空块
	var solid := 0
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a > 0.5:
				solid += 1
	_check("蜂箱贴图不是空块（不透明像素 > 40%%）", solid > 64 * 64 * 0.4, str(solid))
	var note := String(entry.get("note", ""))
	_check("清单 note 带 SHA-256", note.contains("SHA-256"))


# ---------------------------------------------------------------- P2 基础授粉
func _test_bonus_basic() -> void:
	print("[P2] 半径内外的授粉加成")
	_fresh()
	var cells := _free_cells(3)
	_check("找到空地", cells.size() >= 3, str(cells.size()))
	if cells.size() < 3:
		return
	var target: Vector2i = cells[0]
	_check("没有蜂箱时没有加成", is_equal_approx(BeekeepingManager.pollination_quality_bonus(target), 0.0))
	_hive_with("hive_a", target + Vector2i(9, 0), 1, 95)
	_check("9 格外不算授粉", is_equal_approx(BeekeepingManager.pollination_quality_bonus(target), 0.0))
	var near := target + Vector2i(3, 2)
	_hive_with("hive_b", near, 1, 95)
	_check("3 格内 Lv1 加 4%%", is_equal_approx(BeekeepingManager.pollination_quality_bonus(target), 0.04),
		str(BeekeepingManager.pollination_quality_bonus(target)))
	_check("蜂箱自己脚下也算", BeekeepingManager.pollination_quality_bonus(near) > 0.0)


# ---------------------------------------------------------------- P3 门槛
func _test_bonus_gates() -> void:
	print("[P3] 健康与季节门槛")
	_fresh()
	var cells := _free_cells(2)
	if cells.size() < 2:
		_check("找到空地（门槛）", false)
		return
	var target: Vector2i = cells[0]
	_hive_with("hive_weak", target + Vector2i(1, 1), 3, 45)
	_check("蜂群健康 45 低于 60，授粉不生效",
		is_equal_approx(BeekeepingManager.pollination_quality_bonus(target), 0.0))
	var h: Dictionary = BeekeepingManager.hives["hive_weak"]
	h["health"] = 60
	BeekeepingManager.hives["hive_weak"] = h
	_check("刚好 60 就算生效", is_equal_approx(BeekeepingManager.pollination_quality_bonus(target), 0.12))
	# 冬季蜂群不出巢：季节系数为 0 时不给加成
	TimeManager.season = 3
	_check("冬天不给授粉加成", is_equal_approx(BeekeepingManager.pollination_quality_bonus(target), 0.0))
	TimeManager.season = 1


# ---------------------------------------------------------------- P4 等级与叠加
func _test_bonus_levels() -> void:
	print("[P4] 等级加成与不叠加")
	_fresh()
	var cells := _free_cells(2)
	if cells.size() < 2:
		_check("找到空地（等级）", false)
		return
	var target: Vector2i = cells[0]
	_hive_with("hive_l1", target + Vector2i(1, 0), 1, 90)
	_check("Lv1 = 4%", is_equal_approx(BeekeepingManager.pollination_quality_bonus(target), 0.04))
	var h1: Dictionary = BeekeepingManager.hives["hive_l1"]
	h1["level"] = 2
	BeekeepingManager.hives["hive_l1"] = h1
	_check("Lv2 = 8%", is_equal_approx(BeekeepingManager.pollination_quality_bonus(target), 0.08))
	h1["level"] = 3
	BeekeepingManager.hives["hive_l1"] = h1
	_check("Lv3 = 12%", is_equal_approx(BeekeepingManager.pollination_quality_bonus(target), 0.12))
	_hive_with("hive_l2", target + Vector2i(0, 1), 1, 90)
	_check("两座蜂箱取最高不叠加（还是 12%）",
		is_equal_approx(BeekeepingManager.pollination_quality_bonus(target), 0.12),
		str(BeekeepingManager.pollination_quality_bonus(target)))
	var h2: Dictionary = BeekeepingManager.hives["hive_l2"]
	h2["level"] = 3
	BeekeepingManager.hives["hive_l2"] = h2
	_check("两座 Lv3 相加会超过 12%，实际仍是 12%",
		is_equal_approx(BeekeepingManager.pollination_quality_bonus(target), 0.12))


# ---------------------------------------------------------------- P5 作物成色
func _test_crop_grade() -> void:
	print("[P5] 作物收获成色")
	_fresh()
	var cells := _free_cells(2)
	if cells.size() < 2:
		_check("找到空地（作物）", false)
		return
	var plain: Vector2i = cells[0]
	var pollinated: Vector2i = cells[1]
	for c in [plain, pollinated]:
		SoilManager.set_crop(c, "carrot", TimeManager.day_index)
		var sc = SoilManager.get_cell(c)
		sc.growth = 1.0
		sc.fertility = 0.55
		sc.variety_yield_factor = 1.0
	var r_plain: Dictionary = CropManager.harvest(SoilManager.get_cell(plain), true)
	var grade_plain := String(r_plain.get("quality", ""))
	_check("无蜂箱胡萝卜收成 common", grade_plain == "common", grade_plain)
	_hive_with("hive_p", pollinated + Vector2i(1, 0), 3, 95)
	_check("授粉格拿到 12% 加成",
		is_equal_approx(BeekeepingManager.pollination_quality_bonus(pollinated), 0.12))
	SoilManager.set_crop(pollinated, "carrot", TimeManager.day_index)
	var sc2 = SoilManager.get_cell(pollinated)
	sc2.growth = 1.0
	sc2.fertility = 0.55
	sc2.variety_yield_factor = 1.0
	var r_bee: Dictionary = CropManager.harvest(SoilManager.get_cell(pollinated), true)
	var grade_bee := String(r_bee.get("quality", ""))
	_check("授粉后成色升到 fine", grade_bee == "fine", grade_bee)
	_check("成色排序 fine > common",
		InventoryManager.quality_rank(grade_bee) > InventoryManager.quality_rank(grade_plain))
	# 授粉只加成色、不加产量：收成数应仍落在品种基准产量区间内（胡萝卜 3–5，肥力/养分再缩放不算翻倍）
	var yield_def: Array = CropManager.get_def("carrot").get("yield", [3, 5])
	var yield_hi := int(yield_def[1])
	_check("产量没有因为授粉翻倍（只加品质）", int(r_bee.get("amount", 0)) <= yield_hi,
		"%d / 上限 %d" % [int(r_bee.get("amount", 0)), yield_hi])


# ---------------------------------------------------------------- P6 果园成色
func _test_orchard_grade() -> void:
	print("[P6] 果园收获成色")
	_fresh()
	var cells := _free_cells(2)
	if cells.size() < 2:
		_check("找到空地（果园）", false)
		return
	var cell: Vector2i = cells[0]
	var key := "%d,%d" % [cell.x, cell.y]
	OrchardManager.plants[key] = {"id": "apple", "day": 0, "last": 0, "harvests": 0}
	var plant_ids := OrchardManager.plant_ids()
	if plant_ids.is_empty():
		_check("有果树定义", false)
		return
	var pid := String(plant_ids[0])
	OrchardManager.plants[key] = {"id": pid, "day": TimeManager.day_index - 60,
		"last": TimeManager.day_index - 60, "harvests": 0}
	var item := OrchardManager.produce_item(pid)
	_hive_with("hive_o", cell + Vector2i(1, 1), 2, 95)
	var r := OrchardManager.harvest(cell)
	_check("果园能采下来", bool(r.get("ok", false)), String(r.get("message", "")))
	var batches: Array = InventoryManager.batches_in("bag", item)
	var best := "UNKNOWN"
	for raw in batches:
		var q := String((raw as Dictionary).get("quality", "UNKNOWN"))
		if InventoryManager.quality_rank(q) > InventoryManager.quality_rank(best):
			best = q
	_check("果园果子带授粉成色（good 以上）", InventoryManager.quality_rank(best) >= InventoryManager.quality_rank("good"), best)


# ---------------------------------------------------------------- P7 图鉴与表现
func _test_codex_and_fx() -> void:
	print("[P7] 图鉴与蜜蜂表现")
	_fresh()
	_check("图鉴里有蜂群知识", CodexManager.ids_of("knowledge").has("knowledge_apiary_basics"))
	_check("图鉴里有蜂产品知识", CodexManager.ids_of("knowledge").has("knowledge_bee_products"))
	var cells := _free_cells(1)
	if cells.is_empty():
		_check("找到空地（图鉴）", false)
		return
	BeekeepingManager.build_hive("hive_codex", cells[0])
	_check("建蜂箱解锁蜂群知识", CodexManager.is_discovered("knowledge", "knowledge_apiary_basics"))
	_check("还没取蜜时蜂产品知识未解锁", not CodexManager.is_discovered("knowledge", "knowledge_bee_products"))
	var h: Dictionary = BeekeepingManager.hives["hive_codex"]
	h["pending"] = {"cycles": 1, "honey": 2, "beeswax": 1, "royal_jelly": 0}
	BeekeepingManager.hives["hive_codex"] = h
	var got := BeekeepingManager.harvest_hive("hive_codex")
	_check("取蜜成功", bool(got.get("ok", false)), String(got.get("message", "")))
	_check("取蜜后蜂产品知识进图鉴", CodexManager.is_discovered("knowledge", "knowledge_bee_products"))
	_check("取蜜顺带解锁厨房食谱（蜂蜜记录）", KitchenManager.harvested.get("honey", 0) >= 2,
		str(KitchenManager.harvested.get("honey", 0)))
	_check("蜜蜂表现脚本存在", FileAccess.file_exists("res://scripts/world/bee_hive_fx.gd"))
	var fw_script := FileAccess.get_file_as_string("res://scripts/world/farm_world.gd")
	_check("农场世界挂上 BeeFx 节点", fw_script.contains("BeeFx") and fw_script.contains("bee_hive_fx.gd"))