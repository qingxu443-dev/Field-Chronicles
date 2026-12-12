extends Node
## P4 设施规模基准（无头）
## 覆盖 50/200/500/1000/2000 台周期设施各 144 个 10 分钟 tick（1 游戏日），
## 以及 2000 台事件设施全部睡眠后的空转成本。
## 运行：godot --headless --path <project> res://tests/bench_facility_scale.tscn
##
## 注意：这里是 Linux VM headless 的设施调度成本，不是 Windows/Android 实机 P95，
## 也不能据此宣称达到 2ms 目标；实机数据在 P10 复跑。

var passed := 0
var failed := 0
var lines: Array = []
var module: BenchModule


class BenchModule extends RefCounted:
	var calls: int = 0
	var entities: int = 0

	func simulate_batch(_context: Dictionary, batch: Array) -> void:
		calls += 1
		entities += batch.size()


func _ready() -> void:
	print("======== 沃野纪事 设施规模基准（P4）========")
	TimeManager.running = false
	module = BenchModule.new()
	FacilitySimulationService.register_module("bench_tick", module)
	FacilitySimulationService.register_module("bench_event", module)
	_register_defs()
	TestTable.print_header()
	for count in [50, 200, 500, 1000, 2000]:
		_run_scale(count, "bench_tick_facility")
	_run_sleeping(2000)
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 设施基准通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _register_defs() -> void:
	FacilityRegistry.register_definition({
		"id": "bench_tick_facility",
		"name": "基准周期设施",
		"category": "test",
		"size": [1, 1],
		"max_instances": 0,
		"simulation_profile": {
			"module": "bench_tick", "update": "tick", "interval_minutes": 10,
			"priority": 3, "sleepable": false, "batch": true,
		},
	}, true)
	FacilityRegistry.register_definition({
		"id": "bench_event_facility",
		"name": "基准事件设施",
		"category": "test",
		"size": [1, 1],
		"max_instances": 0,
		"simulation_profile": {
			"module": "bench_event", "update": "event", "interval_minutes": 10,
			"priority": 3, "sleepable": true, "batch": true,
		},
	}, true)
	BuildingManager.reload_defs()


func _populate(count: int, definition_id: String) -> void:
	BuildingManager.clear_all()
	BuildingManager.instances.clear()
	BuildingManager.spatial.clear()
	for i in count:
		var inst := FacilityInstance.new()
		inst.setup("bench_%05d" % i, definition_id, Vector2i(1 + i % 50, 1 + int(i / 50) % 30), 0)
		BuildingManager.instances.append(inst)
	FacilitySimulationService.sync_all()
	FacilitySimulationService.max_batch_instances = 0
	FacilitySimulationService.warn_batch_usec = 0
	module.calls = 0
	module.entities = 0


func _run_scale(count: int, definition_id: String) -> void:
	_populate(count, definition_id)
	var now := TimeManager.get_world_minutes_total()
	var t0 := Time.get_ticks_usec()
	for i in 144:
		FacilitySimulationService.simulate_tick(10, now + i * 10)
	var elapsed_usec := Time.get_ticks_usec() - t0
	var m := FacilitySimulationService.metrics
	var total_ms := elapsed_usec / 1000.0
	TestTable.print_row(count, total_ms, m.percentile(0.50), m.percentile(0.95),
		m.max_batch_usec, module.entities)
	_check("%d 台设施完成 144 tick" % count, m.batch_count == 144,
		str(m.batch_count))
	_check("%d 台设施每 tick 的批次不被截断" % count,
		m.facilities_deferred == 0, str(m.facilities_deferred))
	_check("%d 台设施 P95 < 500ms（VM headless 粗阈值）" % count,
		m.percentile(0.95) < 500000, "%d us" % m.percentile(0.95))


func _run_sleeping(count: int) -> void:
	_populate(count, "bench_event_facility")
	var now := TimeManager.get_world_minutes_total()
	FacilitySimulationService.simulate_tick(10, now)
	FacilitySimulationService.metrics.reset()
	module.calls = 0
	module.entities = 0
	var t0 := Time.get_ticks_usec()
	for i in 144:
		FacilitySimulationService.simulate_tick(10, now + 10 + i * 10)
	var elapsed_usec := Time.get_ticks_usec() - t0
	TestTable.print_row(count, elapsed_usec / 1000.0,
		FacilitySimulationService.metrics.percentile(0.50),
		FacilitySimulationService.metrics.percentile(0.95),
		FacilitySimulationService.metrics.max_batch_usec, module.entities)
	_check("%d 台睡眠设施不再结算" % count, module.entities == 0, str(module.entities))
	_check("%d 台睡眠设施保持睡眠快照" % count,
		FacilitySimulationService.snapshot().sleeping_count == count,
		str(FacilitySimulationService.snapshot().sleeping_count))


class TestTable:
	static func print_header() -> void:
		print("  scale | total_ms | p50_us | p95_us | max_us | entities")

	static func print_row(scale: int, total_ms: float, p50: int, p95: int,
			max_us: int, entities: int) -> void:
		print("  %5d | %8.2f | %6d | %6d | %6d | %8d" % [
			scale, total_ms, p50, p95, max_us, entities])
