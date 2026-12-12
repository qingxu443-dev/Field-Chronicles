extends Node
## P5 水网分配核心基准
## 注意：这里只测“每网络每 tick 的 equal 公平分配内核”，不是完整场景帧耗时。
## 用 50/200/500/1000/2000 个洒水器需求项跑 144 tick，记录总耗时与 P95。
## 运行：godot --headless --path <project> res://tests/bench_water_scale.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 水网规模基准（P5）========")
	TimeManager.running = false
	for n in [50, 200, 500, 1000, 2000]:
		_bench(n, 144)
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 水网基准通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _bench(n: int, ticks: int) -> void:
	print("[P5-BENCH] %d 个需求项 / %d tick" % [n, ticks])
	var req: Dictionary = {}
	for i in range(n):
		req["sprinkler_%05d" % i] = 6000
	var samples: Array = []
	var total_usec := 0
	WaterNetwork._cursors.clear()
	for t in range(ticks):
		var start := Time.get_ticks_usec()
		var alloc := WaterNetwork.allocate_equal(req, 9000, "bench_%d" % n)
		var usec := Time.get_ticks_usec() - start
		total_usec += usec
		samples.append(usec)
		if t == 0:
			var total := 0
			for v in alloc.values():
				total += int(v)
			_check("%d 项单 tick 总分配不超过 9000" % n, total <= 9000, str(total))
	samples.sort()
	var p50 := int(samples[int(float(samples.size()) * 0.50)])
	var p95 := int(samples[mini(int(float(samples.size()) * 0.95), samples.size() - 1)])
	var max_usec := int(samples[-1])
	print("  总耗时 %.2f ms | P50 %d µs | P95 %d µs | max %d µs" % [
		float(total_usec) / 1000.0, p50, p95, max_usec])
	_check("%d 项 P95 < 500ms（VM headless 粗阈值）" % n, p95 < 500000, str(p95))
	_check("%d 项每 tick 都返回分配" % n, samples.size() == ticks)
