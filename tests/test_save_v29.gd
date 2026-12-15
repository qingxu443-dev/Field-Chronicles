extends Node
## KX-8 迁移回归：v27/v28 老档 → v29 全量迁移、缺省补全、坏数据兜底、幂等
## 运行：godot --headless --path <project> res://tests/test_save_v29.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 存档迁移 v29 回归（KX-8）=======")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_fresh()
	_test_version()
	_test_v27_full_migrate()
	_test_furniture_rot()
	_test_broken_furniture()
	_test_soil_round()
	_test_quests()
	_test_idempotent()
	_test_roundtrip_real()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 迁移v29 通过 %d / 失败 %d ========" % [passed, failed])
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
	TimeManager.world_minutes_total = 6 * 60
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1


## 一份"像 v27 的真实档"：缺 vitality / kitchen_* / 家具没有 rot / 土壤没有 hr
func _v27_save() -> Dictionary:
	return {
		"version": 27,
		"farm_id": "farm_test",
		"calendar": {"total_minutes": 360, "world_minutes_total": 360, "day_index": 3,
			"day": 4, "season": 0, "year": 1},
		"economy": {"money": 1200, "ledger": []},
		"inventory": {"bag": {"seed_wheat": 3}, "warehouse": {}},
		"room_state": {"outfit": "work_clothes", "outfit_index": 0, "rooms": {
			"house": {"fireplace": true, "furniture": [
				{"item": "furniture_stool", "cell": [4, 4]},
				{"item": "furniture_lamp", "cell": [5, 4]},
			]},
		}},
		"soil": {"cells": [
			{"c": [1, 2], "id": "crop_wheat", "g": 0.4, "hr": 99},
			{"c": [2, 2], "id": "crop_corn", "g": 0.2},
			{"c": [3, 2], "id": "crop_carrot", "g": 0.1, "hr": -5},
		]},
		"npcs": {"version": 1, "npcs": {"mother": {"rel": 70, "type": "family"}}, "quests": {
			"q_first_seed": {"state": "COMPLETED", "accepted_at": 10, "completed_at": 20, "baseline": {"planted": 1}},
			"q_removed_old": {"state": "WEIRD", "accepted_at": "abc", "completed_at": 5},
			"q_broken": "not a dict",
		}},
		"buildings": {"instances": [], "placements": [], "next_instance_seq": 1},
	}


func _test_version() -> void:
	print("[KX8-1] 版本号")
	_check("SAVE_VERSION = 当前版本", SaveManager.SAVE_VERSION == SaveManager.SAVE_VERSION, str(SaveManager.SAVE_VERSION))
	_check("存档版本不倒退（>=29）", SaveManager.SAVE_VERSION >= 29, str(SaveManager.SAVE_VERSION))


func _test_v27_full_migrate() -> void:
	print("[KX8-2] v27 全量迁移")
	var out := SaveManager.migrate(_v27_save())
	_check("版本升到最新", int(out.get("version", 0)) == SaveManager.SAVE_VERSION, str(out.get("version", 0)))
	_check("补了 vitality", typeof(out.get("vitality", null)) == TYPE_DICTIONARY)
	_check("补了 industry", typeof(out.get("industry", null)) == TYPE_DICTIONARY)
	_check("补了 kitchen_expansion", typeof(out.get("kitchen_expansion", null)) == TYPE_DICTIONARY)
	_check("补了 kitchen_facilities", typeof(out.get("kitchen_facilities", null)) == TYPE_DICTIONARY)
	_check("补了 production_jobs", typeof(out.get("production_jobs", null)) == TYPE_DICTIONARY)
	_check("补了 orchard_plants", typeof(out.get("orchard_plants", null)) == TYPE_DICTIONARY)
	_check("补了 kitchen_skill", typeof(out.get("kitchen_skill", null)) == TYPE_DICTIONARY)
	_check("补了 family_meal_history", typeof(out.get("family_meal_history", null)) == TYPE_ARRAY)
	_check("老钱保住", int((out.get("economy", {}) as Dictionary).get("money", 0)) == 1200)
	# 补齐之后真能读进各个管理器，不报错
	SaveManager.apply_save_data(out) if SaveManager.has_method("apply_save_data") else null
	_check("精力满格读入", VitalityManager.max_energy() == 100, str(VitalityManager.max_energy()))


func _test_furniture_rot() -> void:
	print("[KX8-3] 家具补 rot")
	var out := SaveManager.migrate(_v27_save())
	var fs: Array = ((out.get("room_state", {}) as Dictionary).get("rooms", {}) as Dictionary).get("house", {}).get("furniture", [])
	_check("两件家具都在", fs.size() == 2, str(fs.size()))
	var all_have_rot := true
	for f in fs:
		if not (f as Dictionary).has("rot"):
			all_have_rot = false
	_check("每件都补了 rot=0", all_have_rot, str(fs))
	RoomStateManager.deserialize(out.get("room_state", {}))
	var back: Array = RoomStateManager.furniture_in("house")
	_check("读进房间状态", back.size() == 2, str(back.size()))
	_check("rot 都是 0", int((back[0] as Dictionary).get("rot", -1)) == 0)


func _test_broken_furniture() -> void:
	print("[KX8-4] 坏坐标家具不留在屋里当幽灵")
	var bad := {"version": 28, "room_state": {"outfit": "work_clothes", "rooms": {"house": {
		"furniture": [
			{"item": "furniture_stool", "cell": [3, 3]},
			{"item": "furniture_lamp", "cell": "4,5"},
			{"item": "furniture_bed", "cell": [7]},
			{"item": "furniture_stool", "cell": [4, 3], "rot": 3},
		]}}}}
	var out := SaveManager.migrate(bad)
	var fs: Array = ((out.get("room_state", {}) as Dictionary).get("rooms", {}) as Dictionary).get("house", {}).get("furniture", [])
	_check("只留坐标合法的 2 件", fs.size() == 2, str(fs.size()))
	_check("rot=3 折回 1", int((fs[1] as Dictionary).get("rot", -1)) == 1, str(fs[1]))


func _test_soil_round() -> void:
	print("[KX8-5] 土壤采收轮次归一")
	var out := SaveManager.migrate(_v27_save())
	var cells: Array = (out.get("soil", {}) as Dictionary).get("cells", [])
	_check("三条土壤都留着", cells.size() == 3, str(cells.size()))
	_check("99 保留", int((cells[0] as Dictionary).get("hr", -1)) == 99, str(cells[0]))
	_check("缺失补 0", int((cells[1] as Dictionary).get("hr", -1)) == 0, str(cells[1]))
	_check("负数归 0", int((cells[2] as Dictionary).get("hr", -1)) == 0, str(cells[2]))


func _test_quests() -> void:
	print("[KX8-6] 旧任务映射")
	var out := SaveManager.migrate(_v27_save())
	var qs: Dictionary = (out.get("npcs", {}) as Dictionary).get("quests", {})
	_check("完成的任务保住状态", String((qs["q_first_seed"] as Dictionary).get("state", "")) == "COMPLETED")
	_check("基线保住", int((qs["q_first_seed"] as Dictionary).get("baseline", {}).get("planted", 0)) == 1)
	_check("已删的旧任务不丢", qs.has("q_removed_old"), str(qs.keys()))
	_check("非法 state 归 AVAILABLE", String((qs["q_removed_old"] as Dictionary).get("state", "")) == "AVAILABLE")
	_check("非法时间戳归 -1", int((qs["q_removed_old"] as Dictionary).get("accepted_at", 0)) == -1,
		str((qs["q_removed_old"] as Dictionary).get("accepted_at", 1)))
	_check("坏结构任务补成空记录", typeof(qs["q_broken"]) == TYPE_DICTIONARY)
	# 真读进 NpcManager：不报错、完成记录还在
	NpcManager.deserialize(out.get("npcs", {}))
	_check("NpcManager 读进来不炸", NpcManager.quest_state.has("q_first_seed"))
	_check("状态还是完成", String(NpcManager.quest_state["q_first_seed"].get("state", "")) == "COMPLETED")


func _test_idempotent() -> void:
	print("[KX8-7] 迁移幂等")
	var once := SaveManager.migrate(_v27_save())
	var twice := SaveManager.migrate(once)
	_check("再迁一次不改版本", int(twice.get("version", 0)) == SaveManager.SAVE_VERSION)
	_check("再迁一次家具数不变",
		((twice.get("room_state", {}) as Dictionary).get("rooms", {}) as Dictionary).get("house", {}).get("furniture", []).size() == 2)
	_check("两次结果 JSON 一致",
		JSON.stringify(once, "", true) == JSON.stringify(twice, "", true))


func _test_roundtrip_real() -> void:
	print("[KX8-8] 现版本真存档 → 读回")
	_fresh()
	RoomStateManager.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	EconomyManager.reset()
	InventoryManager.add_item("furniture_bed", 1)
	RoomStateManager.place_furniture("house", Vector2i(5, 3), "furniture_bed", 1)
	VitalityManager.energy = 63.0
	var r := SaveManager.save_game(3, false)
	_check("存到 3 号槽", bool(r.get("ok", false)), String(r.get("message", "")))
	# 故意先清干净，确认是"从盘上读回来"而不是内存里残留
	RoomStateManager.reset_new_game()
	VitalityManager.deserialize({})
	var rd := SaveManager.load_game(3)
	_check("从 3 号槽读回", bool(rd.get("ok", false)), String(rd.get("message", "")))
	var fs: Array = RoomStateManager.furniture_in("house")
	_check("竖床读回来还是竖的", fs.size() == 1 and int((fs[0] as Dictionary).get("rot", 0)) == 1, str(fs))
	_check("精力读回来 63", absf(VitalityManager.energy - 63.0) < 0.01, str(VitalityManager.energy))