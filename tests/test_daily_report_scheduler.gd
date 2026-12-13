extends SceneTree
## 独立测试：日报分帧调度器每次调用最多处理一个游戏日。

const Scheduler = preload("res://scripts/daily_report/daily_report_scheduler_draft.gd")

var passed := 0
var failed := 0
var provider_calls: Array = []
var persist_calls: Array = []
var provider_fail_day := -1
var persist_fail_day := -1


func _initialize() -> void:
	_test_multi_day_work_is_split()
	_test_pause_and_resume()
	_test_failure_keeps_current_day_for_retry()
	_test_persist_failure_keeps_current_day()
	_test_new_settlement_extends_queue()
	_test_duplicate_enqueue_is_safe()
	_test_restore_clears_pending_queue()
	_test_invalid_arguments()
	print("[daily-report-scheduler] PASS %d / FAIL %d" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, condition: bool) -> void:
	if condition:
		passed += 1
		print("[PASS] ", label)
	else:
		failed += 1
		printerr("[FAIL] ", label)


func _snapshots() -> Dictionary:
	return {
		"ledger_entries": [],
		"journal_entries": [],
		"market_trade_entries": [],
		"quote_history_entries": [],
		"order_views": [],
		"source_quality": {
			"ledger_entries": {"status": "complete", "count": 0},
			"journal_entries": {"status": "complete", "count": 0},
			"market_trade_entries": {"status": "complete", "count": 0},
			"quote_history_entries": {"status": "complete", "count": 0},
		},
	}


func _provide(day_index: int) -> Dictionary:
	provider_calls.append(day_index)
	if day_index == provider_fail_day:
		return {"ok": false, "reason": "fixture_provider_failure"}
	return {"ok": true, "snapshots": _snapshots()}


func _persist(payload: Dictionary) -> Dictionary:
	var day_index := int(payload.get("last_generated_day_index", -1))
	persist_calls.append(day_index)
	if day_index == persist_fail_day:
		return {"ok": false, "reason": "fixture_persist_failure"}
	return {"ok": true}


func _reset() -> void:
	provider_calls.clear()
	persist_calls.clear()
	provider_fail_day = -1
	persist_fail_day = -1


func _new_scheduler():
	return Scheduler.new()


func _enqueue(scheduler, new_day_index: int) -> Dictionary:
	return scheduler.enqueue_day_settled(
		new_day_index,
		new_day_index * 1440,
		Callable(self, "_provide"),
		Callable(self, "_persist")
	)


func _test_multi_day_work_is_split() -> void:
	_reset()
	var scheduler = _new_scheduler()
	var queued := _enqueue(scheduler, 4)
	_check("multi-day settlement is queued without immediate collection", bool(queued.ok) and provider_calls.is_empty() and persist_calls.is_empty())
	_check("queue reports four pending days", int(queued.pending_days) == 4)
	for expected_day in range(4):
		var result := scheduler.process_one_batch()
		_check("batch processes exactly day %d" % expected_day, bool(result.ok) and int(result.processed_day_index) == expected_day)
		_check("one batch adds at most one report", scheduler.get_history().size() == expected_day + 1)
	_check("all queued days processed in order", provider_calls == [0, 1, 2, 3] and persist_calls == [0, 1, 2, 3])
	_check("queue becomes idle after final batch", not scheduler.has_pending_work() and String(scheduler.process_one_batch().reason) == "idle")


func _test_pause_and_resume() -> void:
	_reset()
	var scheduler = _new_scheduler()
	_enqueue(scheduler, 3)
	scheduler.set_paused(true)
	var paused_result := scheduler.process_one_batch()
	_check("paused scheduler does not process data", String(paused_result.reason) == "paused" and provider_calls.is_empty())
	_check("paused scheduler retains pending work", scheduler.has_pending_work() and int(scheduler.get_status().pending_days) == 3)
	scheduler.set_paused(false)
	var resumed := scheduler.process_one_batch()
	_check("resumed scheduler processes next date", bool(resumed.ok) and int(resumed.processed_day_index) == 0)


func _test_failure_keeps_current_day_for_retry() -> void:
	_reset()
	var scheduler = _new_scheduler()
	_enqueue(scheduler, 3)
	provider_fail_day = 1
	var first := scheduler.process_one_batch()
	var second := scheduler.process_one_batch()
	_check("first date succeeds before later failure", bool(first.ok) and int(first.processed_day_index) == 0)
	_check("failed date is reported", not bool(second.ok) and int(second.failed_day_index) == 1)
	_check("failed date remains queued for retry", int(scheduler.get_status().next_day_index) == 1 and int(scheduler.get_status().pending_days) == 2)
	provider_fail_day = -1
	var retry := scheduler.process_one_batch()
	_check("retry resumes from failed date", bool(retry.ok) and int(retry.processed_day_index) == 1)
	_check("retry does not repeat earlier successful date", provider_calls == [0, 1, 1])


func _test_new_settlement_extends_queue() -> void:
	_reset()
	var scheduler = _new_scheduler()
	_enqueue(scheduler, 2)
	var first := scheduler.process_one_batch()
	var extended := _enqueue(scheduler, 5)
	_check("new settlement extends existing queue", bool(first.ok) and bool(extended.ok) and int(extended.target_day_index) == 4)
	_check("remaining queue includes all not-yet-generated days", int(extended.pending_days) == 4)
	var next := scheduler.process_one_batch()
	_check("extended queue continues chronologically", bool(next.ok) and int(next.processed_day_index) == 1)


func _test_duplicate_enqueue_is_safe() -> void:
	_reset()
	var scheduler = _new_scheduler()
	_enqueue(scheduler, 2)
	var duplicate := _enqueue(scheduler, 2)
	_check("duplicate target does not duplicate queue entries", bool(duplicate.ok) and int(duplicate.pending_days) == 2)
	var first := scheduler.process_one_batch()
	var second := scheduler.process_one_batch()
	_check("duplicate enqueue still creates one report per date", bool(first.ok) and bool(second.ok) and provider_calls == [0, 1])


func _test_restore_clears_pending_queue() -> void:
	_reset()
	var scheduler = _new_scheduler()
	_enqueue(scheduler, 3)
	var restored := scheduler.restore({})
	_check("restore succeeds with empty history", bool(restored.ok))
	_check("restore clears stale in-memory pending work", not scheduler.has_pending_work())


func _test_invalid_arguments() -> void:
	_reset()
	var scheduler = _new_scheduler()
	var bad_time := scheduler.enqueue_day_settled(2, -1, Callable(self, "_provide"), Callable(self, "_persist"))
	_check("negative generation time is rejected", not bool(bad_time.ok) and String(bad_time.reason) == "invalid_generated_time")
	var bad_callbacks := scheduler.enqueue_day_settled(2, 100, Callable(), Callable())
	_check("invalid callbacks are rejected", not bool(bad_callbacks.ok) and String(bad_callbacks.reason) == "invalid_callback")


func _test_persist_failure_keeps_current_day() -> void:
	_reset()
	var scheduler = _new_scheduler()
	_enqueue(scheduler, 3)
	var first := scheduler.process_one_batch()
	persist_fail_day = 1
	var failed_result := scheduler.process_one_batch()
	_check("persist failure is reported for current date", bool(first.ok) and not bool(failed_result.ok) and int(failed_result.failed_day_index) == 1)
	_check("persist failure does not advance scheduler cursor", int(scheduler.get_status().next_day_index) == 1)
	persist_fail_day = -1
	var retry := scheduler.process_one_batch()
	_check("persist failure can retry without repeating earlier date", bool(retry.ok) and int(retry.processed_day_index) == 1 and persist_calls == [0, 1, 1])
