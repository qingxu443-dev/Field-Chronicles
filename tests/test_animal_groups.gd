extends Node
## P2.5 畜群与配种测试：自动建群、分群、合并、用途、配种、产仔、存档与旧档回填。
## 运行：godot --headless --path <project> res://tests/test_animal_groups.tscn

var passed := 0
var failed := 0
var lines: Array = []
const PEN_CELL := Vector2i(32, 15)


func _ready() -> void:
	print("======== 沃野纪事 畜群与配种测试（P2.5）========")
	TimeManager.running = false
	_fresh()
	_test_group_creation()
	_fresh()
	_test_split_merge_purpose()
	_fresh()
	_test_breeding()
	_fresh()
	_test_capacity_gate()
	_fresh()
	_test_save_roundtrip()
	_fresh()
	_test_pregnancy_save()
	_test_legacy_migration()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 畜群与配种通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _fresh() -> void:
	TimeManager.day_index = 10
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 6 * 60
	TimeManager.world_minutes_total = 6 * 60
	EconomyManager.money = 10000
	BuildingManager.clear_all()
	AnimalManager.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	BuildingManager.force_place("sheep_pen", PEN_CELL)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _buy_sheep(n: int) -> void:
	for _i in range(n):
		var r := AnimalManager.buy("sheep")
		if not bool(r.get("ok", false)):
			_check("买羊成功", false, str(r))
			return


func _first_group_id() -> String:
	var gs := AnimalManager.groups_snapshot()
	return String((gs[0] as Dictionary).get("id", "")) if not gs.is_empty() else ""


func _test_group_creation() -> void:
	print("[G1] 自动建群与归属")
	_buy_sheep(2)
	_check("买到两只羊", AnimalManager.animals.size() == 2, str(AnimalManager.animals.size()))
	_check("自动形成一个畜群", AnimalManager.groups.size() == 1, str(AnimalManager.groups.size()))
	var gid := _first_group_id()
	var g := AnimalManager.animal_group(gid)
	_check("畜群包含两只", (g.get("animal_ids", []) as Array).size() == 2, str(g))
	_check("动物写回 group_id", String(AnimalManager.animals[0].get("group_id", "")) == gid)
	_check("畜群状态有成年数", int(AnimalManager.group_status(gid).get("adult_count", 0)) == 2)
	var tr := AnimalManager.transfer_group(gid, "parcel_home")
	_check("原地转场被拒", String(tr.get("reason", "")) == "same_parcel", str(tr))


func _test_split_merge_purpose() -> void:
	print("[G2] 分群、合并、用途")
	_buy_sheep(4)
	var gid := _first_group_id()
	var r := AnimalManager.split_group(gid, 2)
	_check("分群成功", bool(r.get("ok", false)), str(r))
	_check("分成两个群", AnimalManager.groups.size() == 2, str(AnimalManager.groups.size()))
	var counts: Array = []
	for raw in AnimalManager.groups_snapshot():
		counts.append(int((raw as Dictionary).get("count", 0)))
	counts.sort()
	_check("分群数量 2+2", counts == [2, 2], str(counts))
	var other := AnimalManager.merge_candidate(gid)
	_check("存在合并候选", other != "", other)
	var m := AnimalManager.merge_groups(gid, other)
	_check("合并成功", bool(m.get("ok", false)), str(m))
	_check("合并后一个群四只", AnimalManager.groups.size() == 1 and int(AnimalManager.group_status(gid).get("count", 0)) == 4)
	var p := AnimalManager.set_group_purpose(gid, "wool")
	_check("用途切换为剪毛", bool(p.get("ok", false)) and String(p.get("purpose", "")) == "wool")
	for a0 in (AnimalManager.animal_group(gid).get("animal_ids", []) as Array):
		AnimalManager.find(String(a0))["last_fed_day"] = TimeManager.day_index - 1
	InventoryManager.add_item("feed_grain", 10)
	var fg := AnimalManager.feed_group(gid)
	_check("整群喂食成功", bool(fg.get("ok", false)), str(fg))
	var fed_all := true
	for aid in (AnimalManager.animal_group(gid).get("animal_ids", []) as Array):
		var a: Dictionary = AnimalManager.find(String(aid))
		if int(a.get("last_fed_day", -99)) != TimeManager.day_index:
			fed_all = false
	_check("整群都吃到饲料", fed_all)


func _test_breeding() -> void:
	print("[G3] 配种、妊娠与产仔")
	_buy_sheep(2)
	InventoryManager.add_item("crop_wheat", 10)
	var gid := _first_group_id()
	var gate := AnimalManager.breeding_status(gid)
	_check("两只成年羊可配种", bool(gate.get("ok", false)), str(gate))
	var wheat_before := InventoryManager.get_count("crop_wheat")
	var r := AnimalManager.breed(gid)
	_check("配种成功", bool(r.get("ok", false)), str(r))
	_check("配种消耗 2 份小麦", InventoryManager.get_count("crop_wheat") == wheat_before - 2,
		str(InventoryManager.get_count("crop_wheat")))
	var g := AnimalManager.animal_group(gid)
	_check("畜群进入孕期", bool(g.get("pregnant", false)))
	_check("孕期 4 天", int(g.get("due_day", 0)) - TimeManager.day_index == 4,
		str(int(g.get("due_day", 0)) - TimeManager.day_index))
	var again := AnimalManager.breed(gid)
	_check("孕期不能重复配种", String(again.get("reason", "")) == "already_pregnant", str(again))
	var sp := AnimalManager.split_group(gid, 1)
	_check("孕期不能分群", String(sp.get("reason", "")) == "group_pregnant", str(sp))
	var count_before := AnimalManager.animals.size()
	for _i in range(4):
		TimeManager.day_index += 1
		TimeManager.day_started.emit(TimeManager.day_index)
	_check("到日产下幼崽", AnimalManager.animals.size() > count_before,
		"%d -> %d" % [count_before, AnimalManager.animals.size()])
	_check("幼崽归入同一畜群", AnimalManager.group_status(gid).get("count", 0) > 2,
		str(AnimalManager.group_status(gid)))
	_check("产仔后退出孕期", not bool(AnimalManager.animal_group(gid).get("pregnant", false)))


func _test_capacity_gate() -> void:
	print("[G4] 畜舍容量挡住配种")
	_buy_sheep(10)
	InventoryManager.add_item("crop_wheat", 10)
	var gate := AnimalManager.breeding_status(_first_group_id())
	_check("10/10 满舍时配种被拒", not bool(gate.get("ok", false)), str(gate))
	_check("拒绝原因是畜舍满", String(gate.get("reason", "")) == "housing_full", str(gate))


func _test_save_roundtrip() -> void:
	print("[G5] 畜群存档")
	_buy_sheep(4)
	var gid := _first_group_id()
	AnimalManager.split_group(gid, 2)
	var saved := AnimalManager.serialize()
	_check("存档含两个畜群", (saved.get("groups", []) as Array).size() == 2, str(saved.keys()))
	AnimalManager.reset_new_game()
	AnimalManager.deserialize(saved)
	_check("读档恢复两个畜群", AnimalManager.groups.size() == 2, str(AnimalManager.groups.size()))
	_check("读档保留动物归属", String(AnimalManager.animals[0].get("group_id", "")) != "")


func _test_pregnancy_save() -> void:
	print("[G5b] 孕期存档")
	_buy_sheep(2)
	InventoryManager.add_item("crop_wheat", 10)
	var gid := _first_group_id()
	var br := AnimalManager.breed(gid)
	_check("存档前配种成功", bool(br.get("ok", false)), str(br))
	var due := int(AnimalManager.animal_group(gid).get("due_day", -1))
	var saved := AnimalManager.serialize()
	AnimalManager.reset_new_game()
	AnimalManager.deserialize(saved)
	var restored := AnimalManager.animal_group(gid)
	_check("读档保留孕期", bool(restored.get("pregnant", false)), str(restored))
	_check("读档保留产仔日", int(restored.get("due_day", -1)) == due, "%d / %d" % [int(restored.get("due_day", -1)), due])


func _test_legacy_migration() -> void:
	print("[G6] 旧档没有 groups 时自动回填")
	_fresh()
	_buy_sheep(2)
	var animals_only := AnimalManager.serialize()
	var old := {"version": 1, "next_id": animals_only.get("next_id", 1),
		"animals": animals_only.get("animals", [])}
	AnimalManager.reset_new_game()
	AnimalManager.deserialize(old)
	_check("旧档读入后自动建群", AnimalManager.groups.size() == 1, str(AnimalManager.groups.size()))
	_check("旧档动物仍有归属", String(AnimalManager.animals[0].get("group_id", "")) != "")
