extends Node
## D4 批次与食品保鲜测试：批次字段 / 新旧批次隔离 / 环境结算 / 迁移 / 存档
## 运行：godot --headless --path <project> res://tests/test_batches.tscn

var passed := 0
var failed := 0
var lines: Array = []

const FOOD := "food_roasted_corn"
const RECIPE := "recipe_roasted_corn"
const HOUR := 60


func _ready() -> void:
	print("======== 沃野纪事 批次与保鲜测试（D4）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_fresh()
	_test_profiles()
	_fresh()
	_test_cook_batch()
	_fresh()
	_test_batch_isolation()
	_fresh()
	_test_fifo_consume()
	_fresh()
	_test_legacy_untracked()
	_fresh()
	_test_legacy_made_at()
	_fresh()
	_test_transfer_rebase()
	_fresh()
	_test_transfer_conserved()
	_fresh()
	_test_fridge_delays()
	_fresh()
	_test_serialize_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 批次通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


# ---------------------------------------------------------------- 工具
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
	KitchenManager.set_facility("stove")
	EconomyManager.reset()
	SaveManager.fail_next_write = false


func _now() -> int:
	return int(TimeManager.get_world_minutes_total())


## 做 n 份烤玉米并推进到出锅
func _cook(n: int) -> bool:
	InventoryManager.add_item("crop_corn", n * 2)
	# V1.8 起炉灶要烧柴：本套测的是批次切片，不是燃料，先把柴备足
	InventoryManager.add_item("firewood", 20)
	KitchenManager.note_harvest("corn", 1)
	var r := KitchenManager.craft(RECIPE, n)
	if not bool(r.get("ok", false)):
		return false
	# 厨房改造后一个厨房可能有多个灶位，这里只做一锅，取第一锅的时长
	var tasks := KitchenManager.task_list()
	if tasks.is_empty():
		return false
	TimeManager.advance_minutes(int((tasks[0] as Dictionary).get("minutes_total", 0)))
	# v1.7：成品先进设备取货口，这里领取到背包后再按原口径统计
	KitchenManager.collect_from("stove")
	return InventoryManager.get_count(FOOD) >= n


# ---------------------------------------------------------------- B1 保鲜环境定义
func _test_profiles() -> void:
	print("[B1] 保鲜环境倍率与容器开放")
	var fridge = InventoryManager.get_container("fridge")
	var bin = InventoryManager.get_container("grain_bin")
	var bag = InventoryManager.get_container("bag")
	_check("冰箱倍率 0.25", is_equal_approx(float(fridge.fresh_factor), 0.25), str(fridge.fresh_factor))
	_check("粮桶倍率 0.5", is_equal_approx(float(bin.fresh_factor), 0.5), str(bin.fresh_factor))
	_check("背包常温 1.0", is_equal_approx(float(bag.fresh_factor), 1.0), str(bag.fresh_factor))
	_check("冰箱/粮桶在结算测试通过的版本里开放",
		InventoryManager.is_container_open("fridge") and InventoryManager.is_container_open("grain_bin"))
	_check("商店侧容器仍然关闭", not InventoryManager.is_container_open("shop_stock"))


# ---------------------------------------------------------------- B2 出锅生成批次
func _test_cook_batch() -> void:
	print("[B2] 出锅即批次")
	var before := _now()
	_check("先能做出一份料理", _cook(2))
	var arr: Array = InventoryManager.batches_in("bag", FOOD)
	_check("产出记了一个批次", arr.size() == 1, str(arr.size()))
	if arr.size() == 1:
		var s: Dictionary = arr[0]
		_check("批次带 batch_id", String(s.get("batch_id", "")) != "")
		_check("批次数量等于份数", int(s.get("count", 0)) == 2, str(s.get("count")))
		_check("批次带真实世界分钟", int(s.get("created", -1)) >= before and int(s.get("created", -1)) <= _now(),
			"%s (now=%d)" % [str(s.get("created")), _now()])
		_check("批次来源标记为 cook", String(s.get("source", "")) == "cook", String(s.get("source")))
		_check("批次不是旧数据", not bool(s.get("legacy", true)))
	_check("没有未追踪的余量", InventoryManager.untracked_in("bag", FOOD) == 0)
	_check("刚出锅是新鲜的", KitchenManager.state_of(FOOD) == "fresh")


# ---------------------------------------------------------------- B3 新旧批次隔离
func _test_batch_isolation() -> void:
	print("[B3] 新旧批次互不污染")
	_check("第一批出锅", _cook(2))
	TimeManager.advance_minutes(20 * HOUR)
	_check("第二批出锅", _cook(1))
	var arr: Array = InventoryManager.batches_in("bag", FOOD)
	_check("两批各自独立", arr.size() == 2, str(arr.size()))
	if arr.size() == 2:
		var sorted := arr.duplicate()
		sorted.sort_custom(func(a, b): return int(a["created"]) < int(b["created"]))
		_check("老批次 20 小时已变陈", _ratio_of(sorted[0]) >= 0.75 and _ratio_of(sorted[0]) < 1.0,
			"r=%.2f" % _ratio_of(sorted[0]))
		_check("新批次仍然新鲜", _ratio_of(sorted[1]) < 0.1, "r=%.2f" % _ratio_of(sorted[1]))
	_check("整体状态取最差的那批", KitchenManager.state_of(FOOD) == "stale", KitchenManager.state_of(FOOD))
	_check("还没腐坏时丢不掉", KitchenManager.discard(FOOD) == 0)
	TimeManager.advance_minutes(5 * HOUR)
	_check("老批次过了保质期变腐坏", KitchenManager.state_of(FOOD) == "spoiled", KitchenManager.state_of(FOOD))
	var dumped := KitchenManager.discard(FOOD)
	_check("只丢腐坏批次，新批次留下", dumped == 2 and InventoryManager.get_count(FOOD) == 1,
		"%d / %d" % [dumped, InventoryManager.get_count(FOOD)])
	_check("丢掉老批次后剩下的又是新鲜", KitchenManager.state_of(FOOD) == "fresh", KitchenManager.state_of(FOOD))


func _ratio_of(slice: Dictionary) -> float:
	var shelf := InventoryManager.shelf_minutes(FOOD)
	if shelf <= 0.0:
		return 0.0
	var age: float = float(_now() - int(slice["created"])) * float(InventoryManager.get_container("bag").fresh_factor)
	return age / shelf


# ---------------------------------------------------------------- B4 扣减顺序
func _test_fifo_consume() -> void:
	print("[B4] 扣减先动最老批次")
	_check("做一批", _cook(2))
	TimeManager.advance_minutes(10 * HOUR)
	_check("再做一批", _cook(1))
	var arr: Array = InventoryManager.batches_in("bag", FOOD)
	_check("总共两批共 3 份", arr.size() == 2 and InventoryManager.get_count(FOOD) == 3)
	InventoryManager.remove_item(FOOD, 1)
	var after: Array = InventoryManager.batches_in("bag", FOOD)
	var total := 0
	for s in after:
		total += int(s["count"])
	_check("扣掉 1 份后批次合计仍是 2", total == 2, str(total))
	_check("扣的是老批次（老批次 2 → 1）",
		after.size() == 2 and int(after[0].get("count", 0)) == 1, str(after))


# ---------------------------------------------------------------- B5 无批次旧库存
func _test_legacy_untracked() -> void:
	print("[B5] 没有批次信息的旧库存不衰减")
	InventoryManager.add_item(FOOD, 2)
	_check("旧库存没有批次", InventoryManager.batches_in("bag", FOOD).is_empty())
	_check("旧库存被记为未追踪", InventoryManager.untracked_in("bag", FOOD) == 2)
	TimeManager.advance_minutes(48 * HOUR)
	_check("旧库存不参与衰减计算", KitchenManager.state_of(FOOD) == "fresh", KitchenManager.state_of(FOOD))
	_check("旧库存也丢不掉（不是腐坏）", KitchenManager.discard(FOOD) == 0)


# ---------------------------------------------------------------- B6 made_at 迁移
func _test_legacy_made_at() -> void:
	print("[B6] 老档 made_at 迁移为 legacy 批次")
	InventoryManager.add_item(FOOD, 1)
	KitchenManager.made_at[FOOD] = _now() - 30 * HOUR
	var tagged := InventoryManager.apply_legacy_made_at(KitchenManager.made_at)
	var arr: Array = InventoryManager.batches_in("bag", FOOD)
	_check("迁移补了一条批次", tagged == 1 and arr.size() == 1, "%d / %d" % [tagged, arr.size()])
	if arr.size() == 1:
		var s: Dictionary = arr[0]
		_check("created 沿用旧记录（不伪造）", int(s.get("created", 0)) == _now() - 30 * HOUR,
			str(s.get("created")))
		_check("来源标记 legacy_made_at", String(s.get("source", "")) == "legacy_made_at", String(s.get("source")))
		_check("标为旧批次", bool(s.get("legacy", false)))
	_check("30 小时的旧料理是腐坏的", KitchenManager.state_of(FOOD) == "spoiled", KitchenManager.state_of(FOOD))
	_check("重复迁移不会再加一条", InventoryManager.apply_legacy_made_at(KitchenManager.made_at) == 0
		and InventoryManager.batches_in("bag", FOOD).size() == 1)


# ---------------------------------------------------------------- B7 转移先结算旧环境
func _test_transfer_rebase() -> void:
	print("[B7] 容器转移先结算旧环境再应用新环境")
	_check("做一批", _cook(2))
	TimeManager.advance_minutes(12 * HOUR)
	var left_before := KitchenManager.hours_left(FOOD)
	var moved := InventoryManager.transfer("bag", "fridge", FOOD, 2)
	_check("整批搬进冰箱", moved == 2 and InventoryManager.count_in("fridge", FOOD) == 2)
	var fridge_arr: Array = InventoryManager.batches_in("fridge", FOOD)
	_check("冰箱里带上了批次", fridge_arr.size() == 1, str(fridge_arr.size()))
	if fridge_arr.size() == 1:
		# 12 小时常温 = 48 小时冰箱等效时间
		var age_std := float(_now() - int(fridge_arr[0]["created"]))
		_check("等效常温年龄被放大到约 48 小时", absf(age_std - 48.0 * HOUR) <= 2.0,
			"%.0f 分钟" % age_std)
	var left_after := KitchenManager.hours_left(FOOD)
	_check("换环境后剩余保质期基本不变", absf(left_before - left_after) <= 0.1,
		"%.2f → %.2f 小时" % [left_before, left_after])
	_check("冷却后的状态仍是同一档", KitchenManager.state_of(FOOD) == "aging", KitchenManager.state_of(FOOD))


# ---------------------------------------------------------------- B8 转移守恒
func _test_transfer_conserved() -> void:
	print("[B8] 转移的数量与批次守恒")
	_check("做一批 3 份", _cook(3))
	var moved := InventoryManager.transfer("bag", "fridge", FOOD, 1)
	_check("转移 1 份", moved == 1)
	_check("背包剩 2 份", InventoryManager.get_count(FOOD) == 2, str(InventoryManager.get_count(FOOD)))
	_check("冰箱 1 份", InventoryManager.count_in("fridge", FOOD) == 1)
	var sum := 0
	for s in InventoryManager.batches_in("bag", FOOD):
		sum += int(s["count"])
	for s in InventoryManager.batches_in("fridge", FOOD):
		sum += int(s["count"])
	_check("批次合计等于总数 3", sum == 3, str(sum))
	_check("两边都没有未追踪余量",
		InventoryManager.untracked_in("bag", FOOD) == 0 and InventoryManager.untracked_in("fridge", FOOD) == 0)


# ---------------------------------------------------------------- B9 冰箱延迟腐坏
func _test_fridge_delays() -> void:
	print("[B9] 冰箱真的延长保质期")
	_check("做一批 4 份", _cook(4))
	InventoryManager.transfer("bag", "fridge", FOOD, 2)
	TimeManager.advance_minutes(60 * HOUR)
	_check("常温那 2 份已经腐坏", InventoryManager.item_state("bag", FOOD) == "spoiled",
		InventoryManager.item_state("bag", FOOD))
	_check("冰箱那 2 份只是变陈", InventoryManager.item_state("fridge", FOOD) == "aging",
		InventoryManager.item_state("fridge", FOOD))
	_check("整体显示最差状态", KitchenManager.state_of(FOOD) == "spoiled", KitchenManager.state_of(FOOD))
	var gone := KitchenManager.discard(FOOD)
	_check("丢掉的只有常温那 2 份", gone == 2 and InventoryManager.count_in("fridge", FOOD) == 2,
		"%d 份 / 冰箱 %d 份" % [gone, InventoryManager.count_in("fridge", FOOD)])
	_check("冰箱里的批次没被牵连", KitchenManager.state_of(FOOD) == "aging", KitchenManager.state_of(FOOD))


# ---------------------------------------------------------------- B10 存档往返
func _test_serialize_roundtrip() -> void:
	print("[B10] 批次随容器块存档往返")
	_check("做一批", _cook(2))
	InventoryManager.transfer("bag", "fridge", FOOD, 1)
	var created_bag := -1
	var arr_bag: Array = InventoryManager.batches_in("bag", FOOD)
	if not arr_bag.is_empty():
		created_bag = int(arr_bag[0]["created"])
	var snap := InventoryManager.serialize_containers()
	var inv := InventoryManager.serialize()
	_check("容器块里带批次", int(snap.get("bag", {}).get("batches", {}).size()) == 1, str(snap.get("bag", {}).keys()))
	InventoryManager.deserialize(inv)
	InventoryManager.deserialize_containers(snap)
	var arr2: Array = InventoryManager.batches_in("bag", FOOD)
	_check("读档后批次还在", arr2.size() == 1, str(arr2.size()))
	if arr2.size() == 1:
		_check("created 未被改写", int(arr2[0]["created"]) == created_bag, "%s vs %s" % [str(arr2[0]["created"]), str(created_bag)])
		_check("来源未被改写", String(arr2[0]["source"]) == "cook", String(arr2[0]["source"]))
	_check("读档后总数守恒", InventoryManager.get_count(FOOD) == 1 and InventoryManager.count_in("fridge", FOOD) == 1)
	_check("读档后保鲜状态仍可计算", KitchenManager.state_of(FOOD) == "fresh", KitchenManager.state_of(FOOD))
	_check("存档 _collect 仍写容器块（批次在里面）",
		SaveManager.call("_collect").get("containers", {}).has("fridge"))
