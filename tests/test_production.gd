extends Node
## P3 加工生产内核测试（磨坊垂直切片）
## 覆盖：配方校验 / 原子扣料 / 队列上限 / 取消退料 / 世界时间推进 / 睡眠推进 / 存档往返 /
## 事务幂等 / 成品批次来源 / 设施存在性校验。
## 运行：godot --headless --path <project> res://tests/test_production.tscn

var passed := 0
var failed := 0
var lines: Array = []
var mill_id := ""

const WHEAT_FLOUR := "mill_wheat_flour"


func _ready() -> void:
	print("======== 沃野纪事 加工生产测试（P3）========")
	TimeManager.running = false
	_fresh()
	_test_recipes()
	_fresh()
	_test_enqueue_and_complete()
	_fresh()
	_test_queue_limit_and_cancel()
	_fresh()
	_test_save_roundtrip()
	_fresh()
	_test_sleep_advance()
	_fresh()
	_test_tx_idempotent()
	_fresh()
	_test_unknown_facility()
	_fresh()
	_test_output_blocking()
	_fresh()
	_test_wrong_facility()
	_fresh()
	_test_jam_workshop()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 加工生产通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _fresh() -> void:
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 6 * 60
	TimeManager.world_minutes_total = 6 * 60
	EconomyManager.reset()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	ProductionManager.reset_new_game()
	JournalManager.reset_new_game()
	# 清掉旧实例，放一台新的磨坊在空地
	for iid in BuildingManager.instance_ids():
		BuildingManager.remove_facility(String(iid))
	var res := BuildingManager.place_facility("mill", Vector2i(32, 15))
	mill_id = String(res.get("instance_id", ""))
	_check("磨坊实例可放置", bool(res.get("ok", false)) and mill_id != "", str(res))


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _wh(item: String) -> int:
	return InventoryManager.count_in("warehouse", item)


func _claim() -> Dictionary:
	return ProductionManager.claim(mill_id)


func _test_recipes() -> void:
	print("[P3-1] 配方与材料校验")
	var list := ProductionManager.recipes_for_facility("mill")
	# P3c 加了混合饲料，磨坊现在三道配方：面粉 / 玉米粉 / 混合饲料
	_check("五条磨坊配方（磨粉/玉米面/混合饲料/磨浆/点卤）", list.size() == 5, str(list.size()))
	var mill_ids: Array = []
	for raw in list:
		mill_ids.append(String((raw as Dictionary).get("id", "")))
	_check("磨坊含混合饲料配方", mill_ids.has("mill_mixed_feed"), str(mill_ids))
	var rv := ProductionManager.recipe_view(WHEAT_FLOUR)
	_check("配方字段齐备", String(rv.get("name", "")) != "" and int(rv.get("minutes", 0)) == 120, str(rv.get("minutes", 0)))
	_check("材料不足时 ready=false", not bool(rv.get("ready", true)))
	var before := _wh("crop_wheat")
	var r := ProductionManager.enqueue(mill_id, WHEAT_FLOUR, 1)
	_check("材料不足拒绝排产", not bool(r.get("ok", true)), String(r.get("message", "")))
	_check("拒绝排产不动库存", _wh("crop_wheat") == before)
	_check("拒绝排产不产生任务", int(ProductionManager.status(mill_id).get("tasks", []).size()) == 0)
	var bad := ProductionManager.enqueue(mill_id, "recipe_not_exist", 1)
	_check("未知配方被拒绝", not bool(bad.get("ok", true)))
	_fresh()


func _test_enqueue_and_complete() -> void:
	print("[P3-2] 扣料、按世界时间完成、只产出一次")
	InventoryManager.add_to("warehouse", "crop_wheat", 10)
	var r := ProductionManager.enqueue(mill_id, WHEAT_FLOUR, 1)
	_check("排产成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("立即开工", String(ProductionManager.status(mill_id).get("state", "")) == ProductionManager.STATE_RUNNING)
	_check("入队即锁定原料", _wh("crop_wheat") == 5, str(_wh("crop_wheat")))
	TimeManager.advance_minutes(60)
	_check("60 分钟未完成", _wh("flour") == 0)
	var mid := ProductionManager.status(mill_id)
	_check("剩余时间正确递减", int((mid.get("running", {}) as Dictionary).get("minutes_left", 0)) == 60,
		str((mid.get("running", {}) as Dictionary).get("minutes_left", 0)))
	TimeManager.advance_minutes(60)
	_check("120 分钟产出进输出槽 x4", int(ProductionManager.status(mill_id).get("buffer_units", 0)) == 4,
		str(ProductionManager.status(mill_id).get("buffer_units", 0)))
	_check("未领取时仓库没有成品", _wh("flour") == 0, str(_wh("flour")))
	var cl := _claim()
	_check("领取成功", bool(cl.get("ok", false)), str(cl))
	_check("领取后面粉进仓库", _wh("flour") == 4, str(_wh("flour")))
	_check("任务从活动队列移除", int(ProductionManager.status(mill_id).get("tasks", []).size()) == 0)
	_check("最近产出有记录", int(ProductionManager.status(mill_id).get("recent", []).size()) == 1)
	TimeManager.advance_minutes(120)
	_check("再推进时间不会重复产出", _wh("flour") == 4, str(_wh("flour")))


func _test_queue_limit_and_cancel() -> void:
	print("[P3-3] 队列上限与取消退料")
	InventoryManager.add_to("warehouse", "crop_wheat", 40)
	for i in 5:
		var r := ProductionManager.enqueue(mill_id, WHEAT_FLOUR, 1)
		_check("第 %d 单排入成功" % (i + 1), bool(r.get("ok", false)), String(r.get("message", "")))
	var sixth := ProductionManager.enqueue(mill_id, WHEAT_FLOUR, 1)
	_check("超过 5 单被拒绝", not bool(sixth.get("ok", true)), String(sixth.get("message", "")))
	var tasks: Array = ProductionManager.status(mill_id).get("tasks", [])
	_check("队列里是 5 单", tasks.size() == 5, str(tasks.size()))
	var queued_task: Dictionary = {}
	for raw in tasks:
		if String((raw as Dictionary).get("state", "")) == ProductionManager.STATE_QUEUED:
			queued_task = raw
			break
	_check("存在排队中任务", not queued_task.is_empty())
	var wheat_before := _wh("crop_wheat")
	var c := ProductionManager.cancel(mill_id, String(queued_task.get("task_id", "")))
	_check("取消未开始任务成功", bool(c.get("ok", false)), String(c.get("message", "")))
	_check("取消后原料退回", _wh("crop_wheat") == wheat_before + 5, "%d → %d" % [wheat_before, _wh("crop_wheat")])
	var running_id := ""
	for raw in ProductionManager.status(mill_id).get("tasks", []):
		if String((raw as Dictionary).get("state", "")) == ProductionManager.STATE_RUNNING:
			running_id = String((raw as Dictionary).get("task_id", ""))
	_check("运行中任务不能取消", not bool(ProductionManager.cancel(mill_id, running_id).get("ok", true)))


func _test_save_roundtrip() -> void:
	print("[P3-4] 生产队列随存档往返")
	InventoryManager.add_to("warehouse", "crop_wheat", 10)
	ProductionManager.enqueue(mill_id, WHEAT_FLOUR, 2)
	TimeManager.advance_minutes(100)
	var saved := ProductionManager.serialize()
	var left_before := int((ProductionManager.status(mill_id).get("running", {}) as Dictionary).get("minutes_left", 0))
	ProductionManager.reset_new_game()
	_check("重置后队列为空", int(ProductionManager.status(mill_id).get("tasks", []).size()) == 0)
	ProductionManager.deserialize(saved)
	var left_after := int((ProductionManager.status(mill_id).get("running", {}) as Dictionary).get("minutes_left", 0))
	_check("读档保留剩余时间", left_before == left_after and left_after == 140, "%d → %d" % [left_before, left_after])
	TimeManager.advance_minutes(140)
	_check("读档后继续完成（进输出槽）", int(ProductionManager.status(mill_id).get("buffer_units", 0)) == 8,
		str(ProductionManager.status(mill_id).get("buffer_units", 0)))
	ProductionManager.claim(mill_id)
	_check("读档后成品可领取", _wh("flour") == 8, str(_wh("flour")))


func _test_sleep_advance() -> void:
	print("[P3-5] 睡眠推进生产但不丢任务")
	InventoryManager.add_to("warehouse", "crop_wheat", 5)
	ProductionManager.enqueue(mill_id, WHEAT_FLOUR, 1)
	TimeManager.total_minutes = 22 * 60
	TimeManager.world_minutes_total = 22 * 60
	TimeManager.sleep_until_morning()
	ProductionManager.claim(mill_id)
	_check("睡一觉跨过 120 分钟生产", _wh("flour") == 4, str(_wh("flour")))
	_check("睡醒时间是次日 6:00", TimeManager.total_minutes == 6 * 60, str(TimeManager.total_minutes))
	_check("睡眠不会重复产出", _wh("flour") == 4, str(_wh("flour")))


func _test_tx_idempotent() -> void:
	print("[P3-6] 事务幂等")
	InventoryManager.add_to("warehouse", "crop_wheat", 10)
	var r1 := ProductionManager.enqueue(mill_id, WHEAT_FLOUR, 1, "prod-tx-1")
	var wheat_after := _wh("crop_wheat")
	var r2 := ProductionManager.enqueue(mill_id, WHEAT_FLOUR, 1, "prod-tx-1")
	_check("重复事务标记为重复", bool(r2.get("repeat", false)), str(r2))
	_check("重复事务不重复扣料", _wh("crop_wheat") == wheat_after, "%d / %d" % [_wh("crop_wheat"), wheat_after])
	_check("重复事务不重复入队", int(ProductionManager.status(mill_id).get("tasks", []).size()) == 1)
	_check("首次事务成功", bool(r1.get("ok", false)))


func _test_unknown_facility() -> void:
	print("[P3-7] 设施存在性校验")
	InventoryManager.add_to("warehouse", "crop_wheat", 5)
	var r := ProductionManager.enqueue("facility_not_exist", WHEAT_FLOUR, 1)
	_check("不存在的设施拒绝排产", not bool(r.get("ok", true)), String(r.get("message", "")))
	_check("拒绝时库存不变", _wh("crop_wheat") == 5)

# ---------------------------------------------------------------- P3-8 输出槽容量
func _test_output_blocking() -> void:
	print("[P3-8] 输出槽满：任务停在完成待取")
	InventoryManager.add_to("warehouse", "crop_wheat", 30)
	# 5 批 → 面粉 20，正好占满默认输出槽
	var r := ProductionManager.enqueue(mill_id, WHEAT_FLOUR, 5)
	_check("5 批排产成功", bool(r.get("ok", false)), String(r.get("message", "")))
	TimeManager.advance_minutes(600)
	var st := ProductionManager.status(mill_id)
	_check("输出槽刚好装满 20", int(st.get("buffer_units", 0)) == 20, str(st.get("buffer_units", 0)))
	_check("装满后没有待取任务", int(st.get("waiting", 0)) == 0, str(st.get("waiting", 0)))
	# 再来一单，完成后放不下
	ProductionManager.enqueue(mill_id, WHEAT_FLOUR, 1)
	TimeManager.advance_minutes(120)
	st = ProductionManager.status(mill_id)
	_check("输出槽满时任务停在完成待取", int(st.get("waiting", 0)) == 1, str(st.get("waiting", 0)))
	var tasks: Array = st.get("tasks", [])
	_check("待取任务状态正确", not tasks.is_empty() and String((tasks[0] as Dictionary).get("state", "")) == ProductionManager.STATE_WAITING_OUTPUT,
		str(tasks))
	_check("待取期间仓库仍没有成品", _wh("flour") == 0, str(_wh("flour")))
	_check("待取期间不再启动下一单", String(st.get("state", "")) == ProductionManager.STATE_WAITING_OUTPUT)
	var cl := _claim()
	_check("领取 20 袋", int(cl.get("moved", [])[0].get("n", 0)) == 20 if not (cl.get("moved", []) as Array).is_empty() else false, str(cl))
	_check("领取后仓库 20", _wh("flour") == 20, str(_wh("flour")))
	_check("腾空后待取任务自动落槽", int(ProductionManager.status(mill_id).get("buffer_units", 0)) == 4,
		str(ProductionManager.status(mill_id).get("buffer_units", 0)))
	ProductionManager.claim(mill_id)
	_check("再领取后总计 24 袋", _wh("flour") == 24, str(_wh("flour")))


# ---------------------------------------------------------------- P3-9 设施与配方匹配
func _test_wrong_facility() -> void:
	print("[P3-9] 配方必须匹配设施类型")
	InventoryManager.add_to("warehouse", "crop_strawberry", 5)
	var r := ProductionManager.enqueue(mill_id, "jam_strawberry", 1)
	_check("磨坊不能做果酱配方", not bool(r.get("ok", true)), String(r.get("message", "")))
	_check("拒绝时草莓未被扣", _wh("crop_strawberry") == 5, str(_wh("crop_strawberry")))


# ---------------------------------------------------------------- P3-10 果酱作坊
func _test_jam_workshop() -> void:
	print("[P3-10] 果酱作坊：新设施复用同一内核")
	var jam_id := ""
	for py in range(WorldManager.MAP_H):
		for px in range(WorldManager.MAP_W):
			if bool(BuildingManager.can_place_building("jam_workshop", Vector2i(px, py)).get("ok", false)):
				var res := BuildingManager.place_facility("jam_workshop", Vector2i(px, py))
				jam_id = String(res.get("instance_id", ""))
				break
		if jam_id != "":
			break
	_check("果酱作坊可放置", jam_id != "")
	InventoryManager.add_to("warehouse", "crop_strawberry", 5)
	var r := ProductionManager.enqueue(jam_id, "jam_strawberry", 1)
	_check("果酱排产成功", bool(r.get("ok", false)), String(r.get("message", "")))
	var mill_ids2: Array = []
	for raw2 in ProductionManager.recipes_for_facility("mill"):
		mill_ids2.append(String((raw2 as Dictionary).get("id", "")))
	_check("磨坊看不到果酱配方", not mill_ids2.has("jam_strawberry"), str(mill_ids2))
	_check("果酱作坊只看果酱配方", ProductionManager.recipes_for_facility("jam_workshop").size() == 2,
		str(ProductionManager.recipes_for_facility("jam_workshop").size()))
	TimeManager.advance_minutes(150)
	var st := ProductionManager.status(jam_id)
	_check("果酱完成后在输出槽", int(st.get("buffer_units", 0)) == 3, str(st.get("buffer_units", 0)))
	var cl := ProductionManager.claim(jam_id)
	_check("领取果酱成功", bool(cl.get("ok", false)), str(cl))
	_check("仓库得到草莓果酱 x3", _wh("food_strawberry_jam") == 3, str(_wh("food_strawberry_jam")))
	_check("果酱有保质期定义", float(InventoryManager.get_def("food_strawberry_jam").get("shelf_hours", 0.0)) > 0.0)
