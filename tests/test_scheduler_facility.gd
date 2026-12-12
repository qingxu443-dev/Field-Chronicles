extends Node
## P4 设施调度测试
## 覆盖：唯一调度器接入、dirty set、睡眠/唤醒、禁用跳过、预算截断、静态扫描、指标。
## 运行：godot --headless --path <project> res://tests/test_scheduler_facility.tscn

var passed := 0
var failed := 0
var lines: Array = []
var module: TestModule


class TestModule extends RefCounted:
	var batch_calls: int = 0
	var entities_seen: int = 0
	var last_context: Dictionary = {}
	var last_states: Array = []

	func simulate_batch(context: Dictionary, entities: Array) -> void:
		batch_calls += 1
		entities_seen += entities.size()
		last_context = context.duplicate(true)
		last_states.clear()
		for raw in entities:
			var inst: FacilityInstance = (raw as Dictionary).get("instance", null)
			if inst != null:
				last_states.append(inst.state)


func _ready() -> void:
	print("======== 沃野纪事 设施调度测试（P4）========")
	TimeManager.running = false
	module = TestModule.new()
	FacilitySimulationService.register_module("test", module)
	_register_test_defs()
	_test_no_facility_baseline()
	_test_dirty_sleep_and_wake()
	_test_disabled_skip()
	_test_low_frequency_wake()
	_test_budget_defer()
	_test_static_scan()
	_test_metrics()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 设施调度通过 %d / 失败 %d ========" % [passed, failed])
	BuildingManager.clear_all()
	FacilitySimulationService.unregister_module("test")
	FacilitySimulationService.reset_runtime()
	module = null
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _register_test_defs() -> void:
	FacilityRegistry.register_definition({
		"id": "test_tick_facility",
		"name": "测试周期设施",
		"category": "test",
		"size": [1, 1],
		"rotation_policy": "free",
		"max_instances": 0,
		"simulation_profile": {
			"module": "test",
			"update": "tick",
			"interval_minutes": 10,
			"priority": 1,
			"sleepable": false,
			"batch": true,
		},
	}, true)
	FacilityRegistry.register_definition({
		"id": "test_low_facility",
		"name": "测试低频设施",
		"category": "test",
		"size": [1, 1],
		"rotation_policy": "free",
		"max_instances": 0,
		"simulation_profile": {
			"module": "test",
			"update": "low_frequency",
			"interval_minutes": 20,
			"priority": 3,
			"sleepable": true,
			"batch": true,
		},
	}, true)
	FacilityRegistry.register_definition({
		"id": "test_event_facility",
		"name": "测试事件设施",
		"category": "test",
		"size": [1, 1],
		"rotation_policy": "free",
		"max_instances": 0,
		"simulation_profile": {
			"module": "test",
			"update": "event",
			"interval_minutes": 10,
			"priority": 2,
			"sleepable": true,
			"batch": true,
		},
	}, true)
	BuildingManager.reload_defs()


func _reset_world() -> void:
	TimeManager.reset_to_new_game()
	TimeManager.running = false
	BuildingManager.clear_all()
	FacilitySimulationService.reset_runtime()
	FacilitySimulationService.max_batch_instances = 0
	FacilitySimulationService.warn_batch_usec = 0
	module.batch_calls = 0
	module.entities_seen = 0
	module.last_context.clear()
	module.last_states.clear()


func _test_no_facility_baseline() -> void:
	print("[P4-1] 无设施时保持 P1 调度语义")
	_reset_world()
	var before := int(FacilitySimulationService.metrics.batch_count)
	SimulationScheduler.simulate_days(1)
	_check("无设施仍由唯一调度器推进 144 个 tick",
		int(FacilitySimulationService.metrics.batch_count) - before == 144,
		str(int(FacilitySimulationService.metrics.batch_count) - before))
	_check("无设施时设施结算数为 0", FacilitySimulationService.last_batch_processed == 0)
	_check("无设施时 P1 最后 tick 仍为 10 分钟", SimulationScheduler.last_tick_minutes == 10,
		str(SimulationScheduler.last_tick_minutes))
	_check("无设施时世界时间完整推进一天",
		TimeManager.get_world_minutes_total() == 6 * 60 + TimeManager.MINUTES_PER_DAY,
		str(TimeManager.get_world_minutes_total()))


func _test_dirty_sleep_and_wake() -> void:
	print("[P4-2] dirty set / 睡眠 / 唤醒")
	_reset_world()
	var tick_res := BuildingManager.place_facility("test_tick_facility", Vector2i(56, 10))
	var event_res := BuildingManager.place_facility("test_event_facility", Vector2i(54, 10))
	var tick_id := String(tick_res.get("instance_id", ""))
	var event_id := String(event_res.get("instance_id", ""))
	_check("周期设施放置成功", bool(tick_res.get("ok", false)), String(tick_res.get("message", "")))
	_check("事件设施放置成功", bool(event_res.get("ok", false)), String(event_res.get("message", "")))
	_check("放置后两台都进入 dirty set",
		FacilitySimulationService.snapshot().dirty_count == 2,
		str(FacilitySimulationService.snapshot().dirty_count))

	SimulationScheduler.simulate(10)
	_check("首个 tick 只调用一次模块批处理", module.batch_calls == 1, str(module.batch_calls))
	_check("首个 tick 批量收到两台设施", module.entities_seen == 2, str(module.entities_seen))
	_check("事件设施无变化后睡眠", FacilitySimulationService.is_sleeping(event_id))
	_check("周期设施不会睡眠", not FacilitySimulationService.is_sleeping(tick_id))
	_check("首个 tick 后 dirty set 清空", FacilitySimulationService.snapshot().dirty_count == 0)

	SimulationScheduler.simulate(10)
	_check("同一世界分钟没有到期/脏对象时不重复结算", module.batch_calls == 1, str(module.batch_calls))

	TimeManager.advance_minutes(10)
	_check("跨越 10 分钟后周期设施结算一次", module.batch_calls == 2, str(module.batch_calls))
	_check("睡眠的事件设施不被周期扫描", module.entities_seen == 3, str(module.entities_seen))
	_check("周期设施仍在运行", not FacilitySimulationService.is_sleeping(tick_id))

	_check("mark_dirty 可唤醒事件设施", FacilitySimulationService.mark_dirty(event_id))
	_check("唤醒后不再睡眠", not FacilitySimulationService.is_sleeping(event_id))
	var calls_before := module.batch_calls
	SimulationScheduler.simulate(10)
	_check("事件到达后下一 tick 结算一次", module.batch_calls == calls_before + 1,
		"%d -> %d" % [calls_before, module.batch_calls])
	_check("处理完再次睡眠", FacilitySimulationService.is_sleeping(event_id))

	var rec: Dictionary = FacilitySimulationService.records.get(tick_id, {})
	_check("周期设施按 10 分钟排期", int(rec.get("next_due", 0)) == TimeManager.get_world_minutes_total() + 10,
		str(rec.get("next_due", 0)))


func _test_disabled_skip() -> void:
	print("[P4-3] 禁用设施不参与结算")
	_reset_world()
	var res := BuildingManager.place_facility("test_tick_facility", Vector2i(56, 12))
	var iid := String(res.get("instance_id", ""))
	BuildingManager.set_instance_state(iid, FacilityInstance.STATE_DISABLED)
	FacilitySimulationService.mark_dirty(iid)
	var calls_before := module.batch_calls
	SimulationScheduler.simulate(10)
	_check("禁用设施不调用模块", module.batch_calls == calls_before,
		"%d -> %d" % [calls_before, module.batch_calls])
	_check("禁用跳过有指标", FacilitySimulationService.metrics.facilities_skipped_disabled >= 1,
		str(FacilitySimulationService.metrics.facilities_skipped_disabled))


func _test_low_frequency_wake() -> void:
	print("[P4-4] 低频设施到期唤醒")
	_reset_world()
	var res := BuildingManager.place_facility("test_low_facility", Vector2i(56, 14))
	var iid := String(res.get("instance_id", ""))
	_check("低频设施放置成功", bool(res.get("ok", false)), String(res.get("message", "")))
	SimulationScheduler.simulate(10)
	_check("低频设施首次结算后睡眠", FacilitySimulationService.is_sleeping(iid))
	var calls_before := module.batch_calls
	TimeManager.advance_minutes(10)
	_check("未到 20 分钟不结算", module.batch_calls == calls_before,
		"%d -> %d" % [calls_before, module.batch_calls])
	TimeManager.advance_minutes(10)
	_check("到期结算一次", module.batch_calls == calls_before + 1,
		"%d -> %d" % [calls_before, module.batch_calls])
	_check("结算时已从睡眠恢复", not module.last_states.has(FacilityInstance.STATE_SLEEPING),
		str(module.last_states))
	_check("结算后再次睡眠", FacilitySimulationService.is_sleeping(iid))


func _test_budget_defer() -> void:
	print("[P4-5] 批次预算不丢结算")
	_reset_world()
	FacilitySimulationService.max_batch_instances = 1
	var ids: Array = []
	for cell in [Vector2i(52, 14), Vector2i(54, 14), Vector2i(56, 14)]:
		var res := BuildingManager.place_facility("test_event_facility", cell)
		ids.append(String(res.get("instance_id", "")))
	_check("三台事件设施放置成功", ids.size() == 3 and not ids.has(""))
	_check("三台都处于 dirty", FacilitySimulationService.snapshot().dirty_count == 3,
		str(FacilitySimulationService.snapshot().dirty_count))
	var calls_before := module.batch_calls
	SimulationScheduler.simulate(10)
	_check("预算限制首轮只结算 1 台", module.batch_calls == calls_before + 1
		and module.entities_seen == 1, "%d / %d" % [module.batch_calls, module.entities_seen])
	_check("剩余 2 台保留在 dirty set", FacilitySimulationService.snapshot().dirty_count == 2,
		str(FacilitySimulationService.snapshot().dirty_count))
	_check("预算截断被记录", FacilitySimulationService.last_batch_deferred == 2,
		str(FacilitySimulationService.last_batch_deferred))
	SimulationScheduler.simulate(10)
	SimulationScheduler.simulate(10)
	_check("后续批次补完三台", module.entities_seen == 3, str(module.entities_seen))
	_check("补完后 dirty set 清空", FacilitySimulationService.snapshot().dirty_count == 0,
		str(FacilitySimulationService.snapshot().dirty_count))


func _test_static_scan() -> void:
	print("[P4-6] 禁止逐设施高频循环")
	var bad: Array = []
	for path in [
		"res://scripts/facilities/facility_instance.gd",
		"res://scripts/facilities/facility_simulation_service.gd",
		"res://scripts/world/building.gd",
	]:
		var text := _read_text(path)
		if text.contains("func _process(") or text.contains("Timer.new(") \
				or text.contains("create_timer(") or text.contains("minute_advanced.connect("):
			bad.append(path)
	_check("设施数据/服务/建筑节点没有逐实例循环或 Timer", bad.is_empty(), str(bad))
	var svc_text := _read_text("res://scripts/facilities/facility_simulation_service.gd")
	_check("设施服务不订阅分钟事件", not svc_text.contains("minute_advanced.connect("))

	var scheduler_text := _read_text("res://scripts/core/simulation_scheduler.gd")
	_check("设施阶段挂在唯一 SimulationScheduler 内",
		scheduler_text.contains("FacilitySimulationService.simulate_tick"))
	_check("没有第二套设施总调度器文件",
		not FileAccess.file_exists("res://scripts/facilities/facility_scheduler.gd"))


func _test_metrics() -> void:
	print("[P4-7] 指标快照")
	var snap := FacilitySimulationService.snapshot()
	_check("快照包含设施数与模块数",
		snap.has("facility_count") and snap.has("registered_modules"))
	_check("批次指标已记录", FacilitySimulationService.metrics.batch_count > 0,
		str(FacilitySimulationService.metrics.batch_count))
	_check("批次耗时采样存在", FacilitySimulationService.metrics.percentile(0.95) >= 0)
	_check("快照包含 P50/P95",
		(snap.get("metrics", {}) as Dictionary).has("p50_usec")
		and (snap.get("metrics", {}) as Dictionary).has("p95_usec"))


func _read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	return f.get_as_text()
