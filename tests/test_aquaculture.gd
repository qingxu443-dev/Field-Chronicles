extends Node
## P7 水产养殖测试：鱼塘账本 / 容量 / 投喂 / 成长 / 环境惩罚 / 捕捞守恒 / 存档
## 运行：godot --headless --path <project> res://tests/test_aquaculture.tscn

var passed := 0
var failed := 0
var lines: Array = []

const HOUR := 60
const POND := "pond_natural"


func _ready() -> void:
	print("======== 沃野纪事 水产养殖测试（P7）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_fresh()
	_test_defs()
	_fresh()
	_test_place_registers()
	_fresh()
	_test_capacity()
	_fresh()
	_test_buy_fry_charges()
	_fresh()
	_test_feed_consumes()
	_fresh()
	_test_growth_and_stage()
	_fresh()
	_test_idempotent_day()
	_fresh()
	_test_no_death_when_dry()
	_fresh()
	_test_harvest_conservation()
	_fresh()
	_test_harvest_quality_attributes()
	_fresh()
	_test_cannot_harvest_fry()
	_fresh()
	_test_species_lock()
	_fresh()
	_test_transfer_keeps_progress()
	_fresh()
	_test_serialize_roundtrip()
	_fresh()
	_test_old_save_migrates()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 水产通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.total_minutes = 6 * HOUR
	TimeManager.world_minutes_total = 6 * HOUR
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	KitchenManager.deserialize({})
	EconomyManager.reset()
	EconomyManager.money = 100000
	PondManager.reset_new_game()
	BuildingManager.clear_all()
	SaveManager.fail_next_write = false


func _pond() -> String:
	return BuildingManager.force_place_facility(POND, Vector2i(4, 4), 0)


func _fill(pid: String) -> void:
	PondManager.fill_water(pid, 9999.0)


# ---------------------------------------------------------------- 数据与设施
func _test_defs() -> void:
	_check("fish.json 载入两种鱼", PondManager.species_ids().size() >= 2, str(PondManager.species_ids()))
	_check("鲤鱼有商品 id", String(PondManager.species("carp").get("item", "")) == "fish_carp")
	_check("鲫鱼有商品 id", String(PondManager.species("crucian").get("item", "")) == "fish_crucian")
	_check("鱼饲料在物品表", InventoryManager.get_def("fish_feed") != null or not InventoryManager.get_def("fish_feed").is_empty())
	_check("buildings.json 有自然鱼塘", FacilityRegistry.has(POND))
	_check("buildings.json 有专业池", FacilityRegistry.has("pond_pro"))
	var def := FacilityRegistry.definition(POND)
	_check("鱼塘尺寸 3×3", int(def.get("size", [0, 0])[0]) == 3)
	_check("鱼塘交互是 open_pond", String(def.get("interact", "")) == "open_pond")


func _test_place_registers() -> void:
	var pid := _pond()
	_check("放置后能建账", PondManager.is_pond(pid))
	var p := PondManager.get_pond(pid)
	_check("初始水位满", PondManager.water_ratio(pid) > 0.99)
	_check("初始存鱼为 0", PondManager.fish_count(pid) == 0)


func _test_capacity() -> void:
	var pid := _pond()
	_fill(pid)
	_check("3×3 鲤鱼容量 18", PondManager.capacity(pid) == 18, str(PondManager.capacity(pid)))
	PondManager.assign_species(pid, "crucian")
	_check("换鲫鱼容量变大 27", PondManager.capacity(pid) == 27, str(PondManager.capacity(pid)))


func _test_buy_fry_charges() -> void:
	var pid := _pond()
	_fill(pid)
	var before := EconomyManager.money
	var r := PondManager.buy_fry(pid, "carp", 10)
	_check("买苗成功", bool(r.get("ok", false)), str(r))
	_check("扣了 450", EconomyManager.money == before - 450, "%d -> %d" % [before, EconomyManager.money])
	_check("塘里有 10 条", PondManager.fish_count(pid) == 10)
	var r2 := PondManager.buy_fry(pid, "carp", 20)
	_check("超容量被拒", not bool(r2.get("ok", false)), str(r2))
	_check("超容量不扣钱", EconomyManager.money == before - 450)


func _test_feed_consumes() -> void:
	var pid := _pond()
	_fill(pid)
	PondManager.buy_fry(pid, "carp", 10)
	var need := PondManager.feed_need(pid)
	_check("10 条鱼需 1 份饲料", need == 1, str(need))
	var r := PondManager.feed(pid)
	_check("没饲料时投喂失败", not bool(r.get("ok", false)), str(r))
	InventoryManager.add_item("fish_feed", 5)
	var r2 := PondManager.feed(pid)
	_check("有饲料投喂成功", bool(r2.get("ok", false)), str(r2))
	_check("扣了 1 份", InventoryManager.get_count("fish_feed") == 4, str(InventoryManager.get_count("fish_feed")))
	var b: Dictionary = PondManager.get_pond(pid)["batches"][0]
	_check("批次记了 7 天料", int(b.get("feed_days", 0)) == 7, str(b.get("feed_days")))


func _test_growth_and_stage() -> void:
	var pid := _pond()
	_fill(pid)
	PondManager.buy_fry(pid, "carp", 10)
	InventoryManager.add_item("fish_feed", 20)
	PondManager.feed(pid)
	# 温水 + 有料，按满效率推 36 天
	for i in range(36):
		TimeManager.day_index = i + 1
		PondManager.settle_day(i + 1)
		if i % 9 == 0:
			PondManager.feed(pid)
	var b: Dictionary = PondManager.get_pond(pid)["batches"][0]
	_check("成长进度 >= 30 天", float(b.get("grow", 0.0)) >= 30.0, str(b.get("grow")))
	_check("阶段升到成鱼", int(b.get("stage", -1)) == 2, str(b.get("stage")))
	_check("有可捕捞成鱼", PondManager.harvestable(pid, 2) == 10, str(PondManager.harvestable(pid, 2)))


func _test_idempotent_day() -> void:
	var pid := _pond()
	_fill(pid)
	PondManager.buy_fry(pid, "carp", 5)
	InventoryManager.add_item("fish_feed", 10)
	PondManager.feed(pid)
	PondManager.settle_day(3)
	var g1 := float(PondManager.get_pond(pid)["batches"][0].get("grow", 0.0))
	PondManager.settle_day(3)
	var g2 := float(PondManager.get_pond(pid)["batches"][0].get("grow", 0.0))
	_check("同一天重复结算不重复成长", is_equal_approx(g1, g2), "%f vs %f" % [g1, g2])


func _test_no_death_when_dry() -> void:
	var pid := _pond()
	_fill(pid)
	PondManager.buy_fry(pid, "carp", 6)
	# 断水断食连推 20 天
	for i in range(20):
		PondManager.settle_day(100 + i)
	_check("缺水也不死鱼", PondManager.fish_count(pid) == 6, str(PondManager.fish_count(pid)))
	var eff := PondManager.efficiency_of(pid)
	_check("缺水时效率下降", float(eff.get("eff", 1.0)) < 1.0, str(eff))
	_check("缺水原因可读", String(eff.get("reason", "")) != "", str(eff.get("reason")))


func _test_harvest_conservation() -> void:
	var pid := _pond()
	_fill(pid)
	PondManager.buy_fry(pid, "carp", 8)
	InventoryManager.add_item("fish_feed", 30)
	PondManager.feed(pid)
	for i in range(40):
		TimeManager.day_index = i + 1
		PondManager.settle_day(i + 1)
		if i % 8 == 0:
			PondManager.feed(pid)
	var before := PondManager.fish_count(pid)
	var r := PondManager.harvest(pid, 3)
	_check("捕捞成功", bool(r.get("ok", false)), str(r))
	_check("塘里少了 3 条", PondManager.fish_count(pid) == before - 3, "%d vs %d" % [before, PondManager.fish_count(pid)])
	_check("背包多了 3 条鲤鱼", InventoryManager.get_count("fish_carp") == 3, str(InventoryManager.get_count("fish_carp")))
	var total := PondManager.fish_count(pid) + InventoryManager.get_count("fish_carp")
	_check("活鱼 + 库存守恒", total == before, "%d vs %d" % [total, before])


func _test_harvest_quality_attributes() -> void:
	var pid := _pond()
	_fill(pid)
	PondManager.buy_fry(pid, "carp", 4)
	InventoryManager.add_item("fish_feed", 30)
	PondManager.feed(pid)
	for i in range(40):
		TimeManager.day_index = i + 1
		PondManager.settle_day(i + 1)
		if i % 8 == 0:
			PondManager.feed(pid)
	PondManager.harvest(pid, 1)
	var slice := InventoryManager.find_batch_by_attributes("bag", "fish_carp", {})
	var attrs: Dictionary = slice.get("attributes", {})
	_check("鱼批次带 species 属性", String(attrs.get("species", "")) == "carp", str(attrs))
	_check("鱼批次带 source=aquaculture", String(attrs.get("source", "")) == "aquaculture")
	_check("鱼批次带品质档", String(attrs.get("quality", "")) in ["poor", "normal", "premium"], str(attrs.get("quality")))


func _test_cannot_harvest_fry() -> void:
	var pid := _pond()
	_fill(pid)
	PondManager.buy_fry(pid, "carp", 5)
	var r := PondManager.harvest(pid, 5)
	_check("鱼苗捞不上来", not bool(r.get("ok", false)), str(r))
	_check("拒绝时不动鱼", PondManager.fish_count(pid) == 5)


func _test_species_lock() -> void:
	var pid := _pond()
	_fill(pid)
	PondManager.buy_fry(pid, "carp", 5)
	var r := PondManager.buy_fry(pid, "crucian", 5)
	_check("一池只能一种鱼", not bool(r.get("ok", false)), str(r))


func _test_transfer_keeps_progress() -> void:
	var a := _pond()
	var b := BuildingManager.force_place_facility("pond_pro", Vector2i(10, 4), 0)
	_fill(a)
	_fill(b)
	PondManager.buy_fry(a, "carp", 6)
	InventoryManager.add_item("fish_feed", 30)
	PondManager.feed(a)
	for i in range(12):
		TimeManager.day_index = i + 1
		PondManager.settle_day(i + 1)
	var grow := float(PondManager.get_pond(a)["batches"][0].get("grow", 0.0))
	var r := PondManager.transfer(a, b, 6)
	_check("转塘成功", bool(r.get("ok", false)), str(r))
	_check("源塘空了", PondManager.fish_count(a) == 0, str(PondManager.fish_count(a)))
	_check("目标塘有 6 条", PondManager.fish_count(b) == 6)
	var g2 := float(PondManager.get_pond(b)["batches"][0].get("grow", 0.0))
	_check("成长进度跟着走", is_equal_approx(grow, g2), "%f vs %f" % [grow, g2])


func _test_serialize_roundtrip() -> void:
	var pid := _pond()
	_fill(pid)
	PondManager.buy_fry(pid, "carp", 9)
	var data := PondManager.serialize()
	PondManager.reset_new_game()
	_check("重置后账本为空", PondManager.pond_ids().is_empty())
	PondManager.deserialize(data)
	_check("读档恢复鱼塘", PondManager.pond_ids().size() == 1)
	_check("读档恢复鱼数", PondManager.fish_count(pid) == 9, str(PondManager.fish_count(pid)))
	_check("读档恢复鱼种", String(PondManager.get_pond(pid).get("species", "")) == "carp")


func _test_old_save_migrates() -> void:
	var out := SaveManager._migrate_24_to_25({"version": 24})
	_check("v24→v25 补 aquaculture 块", out.has("aquaculture"))
	_check("迁移后版本 25", int(out.get("version", 0)) == 25)
	_check("迁移后 ponds 是空字典", typeof(out.get("aquaculture", {}).get("ponds")) == TYPE_DICTIONARY)