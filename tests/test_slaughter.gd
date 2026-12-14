extends Node
## P5 测试：屠宰场（待宰队列 / 日额度 / 出肉与副产品 / 仓库与资金闸门 / 存档）。
## 运行：godot --headless --path <project> res://tests/test_slaughter.tscn

var passed := 0
var failed := 0
var lines: Array = []

const PEN_CELL := Vector2i(19, 20)
const COOP_CELL := Vector2i(14, 18)
const HOUSE_CELL := Vector2i(24, 13)


func _ready() -> void:
	print("======== 沃野纪事 P5 屠宰线测试 ========")
	TimeManager.running = false
	_test_defs()
	_test_requires_building()
	_test_enqueue()
	_test_process_one()
	_test_daily_cap()
	_test_warehouse_gate()
	_test_money_gate()
	_test_unsupported_species()
	_test_pending_gate()
	_test_serialize_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== P5 屠宰线通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s%s" % [name, (" · " + extra) if extra != "" else ""])
	else:
		failed += 1
		lines.append("  [FAIL] %s%s" % [name, (" · " + extra) if extra != "" else ""])


func _fresh(with_house: bool = true) -> void:
	TimeManager.running = false
	TimeManager.day_index = 20
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 8 * 60
	TimeManager.world_minutes_total = 8 * 60
	EconomyManager.money = 4000
	BuildingManager.clear_all()
	AnimalManager.reset_new_game()
	SlaughterService.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	BuildingManager.force_place("sheep_pen", PEN_CELL)
	BuildingManager.force_place("chicken_coop", COOP_CELL)
	if with_house:
		BuildingManager.force_place_facility("slaughterhouse", HOUSE_CELL, 0)


func _house() -> FacilityInstance:
	for inst in BuildingManager.instances:
		if inst is FacilityInstance and inst.definition_id == "slaughterhouse":
			return inst
	return null


func _add_sheep(n: int = 1) -> Array:
	var out: Array = []
	for _i in range(n):
		var r := AnimalManager.buy("sheep")
		if bool(r.get("ok", false)):
			out.append(String((r.get("animal", {}) as Dictionary).get("id", "")))
	return out


func _test_defs() -> void:
	_fresh()
	_check("羊可屠宰", SlaughterService.can_slaughter("sheep"))
	_check("猪可屠宰", SlaughterService.can_slaughter("pig"))
	_check("奶牛不进屠宰线", not SlaughterService.can_slaughter("cow"))
	_check("日额度 12 载重", SlaughterService.daily_limit_cp == 12, str(SlaughterService.daily_limit_cp))
	var d := SlaughterService.species_def("sheep")
	_check("羊出 6 份羊肉", int(d.get("meat_count", 0)) == 6, str(d.get("meat_count", 0)))
	_check("羊出 1 张生皮", (d.get("byproducts", []) as Array).size() == 2)


func _test_requires_building() -> void:
	_fresh(false)
	var ids := _add_sheep(1)
	var r := SlaughterService.enqueue(String(ids[0]) if not ids.is_empty() else "")
	_check("没屠宰场不能送宰", not bool(r.get("ok", false))
		and String(r.get("reason", "")) == "no_slaughterhouse", String(r.get("reason", "")))
	_check("动物没被吞掉", AnimalManager.animals.size() == 1, str(AnimalManager.animals.size()))


func _test_enqueue() -> void:
	_fresh()
	var ids := _add_sheep(1)
	var r := SlaughterService.enqueue(String(ids[0]))
	_check("送宰成功", bool(r.get("ok", false)), String(r.get("reason", "")))
	_check("动物离开畜群", AnimalManager.animals.size() == 0, str(AnimalManager.animals.size()))
	_check("队列 1 头", SlaughterService.queue.size() == 1, str(SlaughterService.queue.size()))
	_check("队列权重 2", SlaughterService.queue_weight() == 2, str(SlaughterService.queue_weight()))
	_check("队列条目带物种", String(SlaughterService.queue_view()[0].get("meat", "")) == "mutton")


func _test_process_one() -> void:
	_fresh()
	var ids := _add_sheep(1)
	SlaughterService.enqueue(String(ids[0]))
	var before := EconomyManager.money
	var st := SlaughterService.run_once(_house())
	_check("处理完队列清空", SlaughterService.queue.size() == 0, str(SlaughterService.queue.size()))
	_check("仓库进 6 份羊肉", InventoryManager.count_in("warehouse", "mutton") == 6,
		str(InventoryManager.count_in("warehouse", "mutton")))
	_check("仓库进 1 张生皮", InventoryManager.count_in("warehouse", "hide") == 1,
		str(InventoryManager.count_in("warehouse", "hide")))
	_check("仓库进 2 根骨头", InventoryManager.count_in("warehouse", "bone") == 2,
		str(InventoryManager.count_in("warehouse", "bone")))
	_check("扣人工费 12", EconomyManager.money == before - 12, str(before - EconomyManager.money))
	_check("今日已用 2 载重", int(st.get("processed_cp", 0)) == 2, str(st.get("processed_cp", 0)))
	_check("肉按批次入库（会过期）", InventoryManager.batches_in("warehouse", "mutton").size() >= 1)
	var state := InventoryManager.item_state("warehouse", "mutton")
	_check("刚出的肉是新鲜的", state == "fresh", state)


func _test_daily_cap() -> void:
	_fresh()
	SlaughterService.stock["sheep"] = 99
	var ids := _add_sheep(7)
	for i in ids:
		SlaughterService.enqueue(String(i))
	SlaughterService.run_once(_house())
	_check("一天最多处理 6 只羊（12 载重）", SlaughterService.queue.size() == 1,
		str(SlaughterService.queue.size()))
	_check("今日额度归零", SlaughterService.remaining_cp() == 0, str(SlaughterService.remaining_cp()))
	var st2 := SlaughterService.run_once(_house())
	_check("额度用完不再吃队列", SlaughterService.queue.size() == 1)
	_check("给出额度用完原因", String(st2.get("reason", "")).contains("额度") or String(st2.get("reason", "")).contains("用完"),
		String(st2.get("reason", "")))
	TimeManager.advance_minutes(24 * 60)
	_check("第二天额度恢复", SlaughterService.remaining_cp() == 12, str(SlaughterService.remaining_cp()))
	SlaughterService.run_once(_house())
	_check("第二天把剩下那只处理掉", SlaughterService.queue.size() == 0, str(SlaughterService.queue.size()))


func _test_warehouse_gate() -> void:
	_fresh()
	var ids := _add_sheep(1)
	SlaughterService.enqueue(String(ids[0]))
	# 把仓库塞满，让羊肉放不进去
	var cap := 0
	var c = InventoryManager.get_container("warehouse")
	if c != null:
		cap = int(c.slots())
	for _i in range(cap + 4):
		InventoryManager.add_to("warehouse", "timber", 1)
	var before := EconomyManager.money
	SlaughterService.run_once(_house())
	_check("仓库满时不处理", SlaughterService.queue.size() == 1, str(SlaughterService.queue.size()))
	_check("仓库满时不扣钱", EconomyManager.money == before, str(before - EconomyManager.money))
	_check("给出放不下原因", String(SlaughterService.status().get("reason", "")).contains("放不下"),
		String(SlaughterService.status().get("reason", "")))


func _test_money_gate() -> void:
	_fresh()
	var ids := _add_sheep(1)
	SlaughterService.enqueue(String(ids[0]))
	EconomyManager.money = 5
	SlaughterService.run_once(_house())
	_check("没钱不动刀", SlaughterService.queue.size() == 1, str(SlaughterService.queue.size()))
	_check("动物留在队列里不丢", InventoryManager.count_in("warehouse", "mutton") == 0)


func _test_unsupported_species() -> void:
	_fresh()
	var r := AnimalManager.buy("chicken")
	var cid := String((r.get("animal", {}) as Dictionary).get("id", ""))
	var res := SlaughterService.enqueue(cid)
	_check("鸡不进屠宰线", not bool(res.get("ok", false))
		and String(res.get("reason", "")) == "species_unsupported", String(res.get("reason", "")))
	_check("鸡被放回畜群", AnimalManager.animals.size() == 1, str(AnimalManager.animals.size()))


func _test_pending_gate() -> void:
	_fresh()
	var ids := _add_sheep(1)
	var aid := String(ids[0])
	for a in AnimalManager.animals:
		if String((a as Dictionary).get("id", "")) == aid:
			(a as Dictionary)["pending"] = 2
	var res := SlaughterService.enqueue(aid)
	_check("有未收产物不能送宰", not bool(res.get("ok", false))
		and String(res.get("reason", "")) == "pending_uncollected", String(res.get("reason", "")))


func _test_serialize_roundtrip() -> void:
	_fresh()
	SlaughterService.daily_limit_cp = 2   # 临时压低额度，只处理一只
	var ids := _add_sheep(4)
	for i in ids:
		SlaughterService.enqueue(String(i))
	SlaughterService.run_once(_house())   # 只处理 1 只，剩 3 只留在队列
	var snap := SlaughterService.serialize()
	SlaughterService.reset_new_game()
	_check("重置清空队列", SlaughterService.queue.size() == 0)
	SlaughterService.deserialize(snap)
	_check("存档恢复队列", SlaughterService.queue.size() == 3, str(SlaughterService.queue.size()))
	_check("存档恢复当日额度", int(SlaughterService.serialize().get("processed_cp", 0)) == 2,
		str(SlaughterService.serialize().get("processed_cp", 0)))
	SlaughterService.daily_limit_cp = 12
	_check("存档恢复累计处理数", int(SlaughterService.serialize().get("total_processed", 0)) == 1,
		str(SlaughterService.serialize().get("total_processed", 0)))