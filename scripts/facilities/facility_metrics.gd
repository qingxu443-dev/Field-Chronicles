class_name FacilityMetrics
extends RefCounted
## P4 设施调度埋点。只记录运行时可观测值，不进入存档。
## 采样有上限，避免长时间游玩时数组无限增长。

const MAX_SAMPLES := 512

var batch_count: int = 0
var facilities_simulated: int = 0
var facilities_skipped_sleeping: int = 0
var facilities_skipped_disabled: int = 0
var facilities_deferred: int = 0
var dirty_seen: int = 0
var due_seen: int = 0
var over_budget_count: int = 0
var last_batch_usec: int = 0
var max_batch_usec: int = 0
var _samples: Array = []


func reset() -> void:
	batch_count = 0
	facilities_simulated = 0
	facilities_skipped_sleeping = 0
	facilities_skipped_disabled = 0
	facilities_deferred = 0
	dirty_seen = 0
	due_seen = 0
	over_budget_count = 0
	last_batch_usec = 0
	max_batch_usec = 0
	_samples.clear()


func record_batch(usec: int, simulated: int, skipped_sleeping: int,
		skipped_disabled: int, deferred: int, dirty: int, due: int) -> void:
	batch_count += 1
	facilities_simulated += maxi(simulated, 0)
	facilities_skipped_sleeping += maxi(skipped_sleeping, 0)
	facilities_skipped_disabled += maxi(skipped_disabled, 0)
	facilities_deferred += maxi(deferred, 0)
	dirty_seen += maxi(dirty, 0)
	due_seen += maxi(due, 0)
	last_batch_usec = maxi(usec, 0)
	max_batch_usec = maxi(max_batch_usec, last_batch_usec)
	_samples.append(last_batch_usec)
	if _samples.size() > MAX_SAMPLES:
		_samples.pop_front()


func percentile(p: float) -> int:
	if _samples.is_empty():
		return 0
	var sorted := _samples.duplicate()
	sorted.sort()
	var idx := int(round(clampf(p, 0.0, 1.0) * float(sorted.size() - 1)))
	return int(sorted[clampi(idx, 0, sorted.size() - 1)])


func average_usec() -> float:
	if _samples.is_empty():
		return 0.0
	var total := 0
	for v in _samples:
		total += int(v)
	return float(total) / float(_samples.size())


func to_dict() -> Dictionary:
	return {
		"batch_count": batch_count,
		"facilities_simulated": facilities_simulated,
		"facilities_skipped_sleeping": facilities_skipped_sleeping,
		"facilities_skipped_disabled": facilities_skipped_disabled,
		"facilities_deferred": facilities_deferred,
		"dirty_seen": dirty_seen,
		"due_seen": due_seen,
		"over_budget_count": over_budget_count,
		"last_batch_usec": last_batch_usec,
		"max_batch_usec": max_batch_usec,
		"p50_usec": percentile(0.50),
		"p95_usec": percentile(0.95),
		"avg_usec": average_usec(),
		"sample_count": _samples.size(),
	}
