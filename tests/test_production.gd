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
	var res := BuildingManager.place_facility("mill", Vector2i(54, 16))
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


func _test_recipes() -> void:
	print("[P3-1] 配方与材料校验")
	var list := ProductionManager.recipe_list()
	_check("两条磨坊配方", list.size() == 2, str(list.size()))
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
	_check("120 分钟产出面粉 x4", _wh("flour") == 4, str(_wh("flour")))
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
	_check("读档后继续完成", _wh("flour") == 8, str(_wh("flour")))


func _test_sleep_advance() -> void:
	print("[P3-5] 睡眠推进生产但不丢任务")
	InventoryManager.add_to("warehouse", "crop_wheat", 5)
	ProductionManager.enqueue(mill_id, WHEAT_FLOUR, 1)
	TimeManager.total_minutes = 22 * 60
	TimeManager.world_minutes_total = 22 * 60
	TimeManager.sleep_until_morning()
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
