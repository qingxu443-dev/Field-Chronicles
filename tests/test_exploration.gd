extends Node
## P5 探索/区域/采集测试：走进区域解锁、前置校验、采集刷新、存档迁移。
## 运行：godot --headless --path <project> res://tests/test_exploration.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 探索采集测试（P5）========")
	TimeManager.running = false
	SaveManager.start_new_game()
	TimeManager.day_index = 5
	_test_regions()
	_test_forage()
	_test_save()
	_test_migration()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 探索采集通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		passed += 1
		lines.append("  [PASS] " + label)
	else:
		failed += 1
		lines.append("  [FAIL] " + label + (" | " + detail if detail != "" else ""))


func _test_regions() -> void:
	print("[P5] 区域解锁")
	_check("四个区域已加载", RegionManager.order.size() == 4, str(RegionManager.order))
	_check("开局只发现农场", RegionManager.discovered_regions() == ["farm"], str(RegionManager.discovered_regions()))
	var r := RegionManager.note_position(WorldManager.cell_to_world(Vector2i(12, 35)))
	_check("走进北面林地解锁", bool(r.get("ok", false)) and RegionManager.is_discovered("forest"))
	var locked := RegionManager.note_position(WorldManager.cell_to_world(Vector2i(55, 10)))
	_check("未去河岸时山坡锁住", not bool(locked.get("ok", true)) and not RegionManager.is_discovered("hills"), str(locked))
	RegionManager.note_position(WorldManager.cell_to_world(Vector2i(42, 12)))
	_check("发现林地后河岸解锁", RegionManager.is_discovered("riverbank"))
	RegionManager.note_position(WorldManager.cell_to_world(Vector2i(55, 10)))
	_check("发现河岸后山坡解锁", RegionManager.is_discovered("hills"))
	_check("农场仍是默认区域", RegionManager.region_at(Vector2i(5, 9)) == "farm", RegionManager.region_at(Vector2i(5, 9)))


func _test_forage() -> void:
	print("[P5] 野外采集")
	var forest := ForageManager.region_ready_count("forest")
	_check("林地有 6 个采集点", int(forest.get("total", 0)) == 6, str(forest))
	_check("林地采集点全部可采", int(forest.get("ripe", 0)) == 6, str(forest))
	var pick := ForageManager.pick("forest_mushroom_1")
	_check("采到野蘑菇", bool(pick.get("ok", false)) and String(pick.get("item", "")) == "wild_mushroom", str(pick))
	_check("采完当天不可再采", not ForageManager.is_ripe("forest_mushroom_1"))
	TimeManager.day_index += 3
	_check("三天后重新长出来", ForageManager.is_ripe("forest_mushroom_1"))
	var bank := ForageManager.region_ready_count("riverbank")
	_check("河岸采集点只算已解锁区域", int(bank.get("ripe", 0)) == 6, str(bank))
	_check("野莓/香草物品已登记", InventoryManager.get_def("wild_berries").get("name", "") == "野莓"
		and InventoryManager.get_def("wild_herb").get("name", "") == "野香草")


func _test_save() -> void:
	print("[P5] 探索存档往返")
	var saved := SaveManager.save_game(3, true)
	_check("存档成功", bool(saved.get("ok", false)), str(saved))
	RegionManager.reset_new_game()
	ForageManager.reset_new_game()
	var loaded := SaveManager.load_game(3)
	_check("读档成功", bool(loaded.get("ok", false)), str(loaded))
	_check("区域恢复", RegionManager.is_discovered("hills") and RegionManager.is_discovered("riverbank"))
	_check("采集日期恢复", int(ForageManager.picked_day.get("forest_mushroom_1", -1)) == 5,
		str(ForageManager.picked_day.get("forest_mushroom_1", -1)))


func _test_migration() -> void:
	print("[P5] v20→v21 迁移")
	var old := {"version": 20, "calendar": {}, "economy": {}, "inventory": {}, "soil": {}, "buildings": {}}
	var out := SaveManager.migrate(old)
	_check("版本升到最新 v%d" % SaveManager.SAVE_VERSION, int(out.get("version", 0)) == SaveManager.SAVE_VERSION, str(out.get("version", 0)))
	_check("补区域块", out.has("regions") and bool((out.get("regions", {}) as Dictionary).get("discovered", {}).get("farm", false)))
	_check("补采集块", out.has("forage"))
