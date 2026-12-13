extends SceneTree
## DR-15：多日队列与单日报表阶段化处理的整合测试。

const Scheduler = preload("res://scripts/daily_report/daily_report_scheduler_draft.gd")

var passed := 0
var failed := 0
var provider_calls: Array = []
var persist_calls: Array = []
var provider_fail_day := -1
var persist_fail_day := -1
var persistent_reports: Dictionary = {}


func _initialize() -> void:
	_test_multi_day_work_is_staged()
	_test_pause_resume_mid_day()
	_test_provider_failure_retry()
	_test_persist_failure_retry()
	_test_new_settlement_extends_active_queue()
	_test_duplicate_enqueue_is_safe()
	_test_restore_clears_pending_queue()
	_test_restart_restores_watermark()
	_test_long_run_120_days()
	_test_persist_idempotency_after_ambiguous_failure()
	_test_reentrant_callbacks_are_rejected()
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


func _persist_idempotent(payload: Dictionary) -> Dictionary:
	var reports: Array = payload.get("reports", [])
	for report in reports:
		var report_id := String(report.get("report_id", ""))
		if report_id == "":
			continue
		if persistent_reports.has(report_id):
			if persistent_reports[report_id] != report:
				return {"ok": false, "reason": "conflicting_duplicate"}
		else:
			persistent_reports[report_id] = report.duplicate(true)
	persist_calls.append(int(payload.get("last_generated_day_index", -1)))
	return {"ok": true}


func _reset() -> void:
	provider_calls.clear()
	persist_calls.clear()
	provider_fail_day = -1
	persist_fail_day = -1
	persistent_reports.clear()


func _new_scheduler():
	return Scheduler.new()


func _enqueue(scheduler, new_day_index: int) -> Dictionary:
	return scheduler.enqueue_day_settled(
		new_day_index,
		new_day_index * 1440,
		Callable(self, "_provide"),
		Callable(self, "_persist")
	)


func _drain_until_day_complete(scheduler, expected_day: int, max_steps: int = 1000) -> Dictionary:
	var last: Dictionary = {}
	for i in range(max_steps):
		last = scheduler.process_one_batch(8)
		if not bool(last.get("ok", false)):
			return last
		if int(scheduler.get_last_generated_day_index()) >= expected_day:
			return last
	return {"ok": false, "reason": "step_guard_exceeded", "failed_day_index": expected_day}


func _test_multi_day_work_is_staged() -> void:
	_reset()
	var scheduler = _new_scheduler()
	var queued := _enqueue(scheduler, 4)
	_check("multi-day settlement queues without immediate collection", bool(queued.ok) and provider_calls.is_empty() and persist_calls.is_empty())
	_check("queue reports four pending days", int(queued.pending_days) == 4)
	for expected_day in range(4):
		var before := scheduler.get_last_generated_day_index()
		var first_step := scheduler.process_one_batch(8)
		_check("first call advances a stage, not a whole day", bool(first_step.ok) and int(scheduler.get_last_generated_day_index()) == before)
		var completed := _drain_until_day_complete(scheduler, expected_day)
		_check("day %d completes in staged steps" % expected_day, bool(completed.ok) and int(scheduler.get_last_generated_day_index()) == expected_day)
		_check("history retains at most five reports", scheduler.get_history().size() <= 5)
	_check("all dates collected and persisted once in order", provider_calls == [0, 1, 2, 3] and persist_calls == [0, 1, 2, 3])
	_check("queue becomes idle after final date", not scheduler.has_pending_work() and String(scheduler.process_one_batch().reason) == "idle")


func _test_pause_resume_mid_day() -> void:
	_reset()
	var scheduler = _new_scheduler()
	_enqueue(scheduler, 3)
	var progress := scheduler.process_one_batch(4)
	var status_before: Dictionary = scheduler.get_status()
	scheduler.set_paused(true)
	var paused := scheduler.process_one_batch(4)
	var status_after: Dictionary = scheduler.get_status()
	_check("pause can stop an in-progress report between stages", bool(progress.ok) and String(paused.reason) == "paused" and String(status_before.stage) == String(status_after.stage))
	_check("paused report keeps its active day and queue", bool(status_after.is_day_in_progress) and int(status_after.active_day_index) == 0 and int(status_after.pending_days) == 3)
	scheduler.set_paused(false)
	var completed := _drain_until_day_complete(scheduler, 0)
	_check("resume continues the same report rather than recollecting", bool(completed.ok) and provider_calls == [0])


func _test_provider_failure_retry() -> void:
	_reset()
	var scheduler = _new_scheduler()
	_enqueue(scheduler, 3)
	provider_fail_day = 1
	_drain_until_day_complete(scheduler, 0)
	var failed_result := scheduler.process_one_batch()
	_check("snapshot provider failure is reported for current day", not bool(failed_result.ok) and int(failed_result.failed_day_index) == 1)
	_check("failed provider date remains queued", int(scheduler.get_status().next_day_index) == 1 and int(scheduler.get_status().pending_days) == 2)
	provider_fail_day = -1
	var retry_ready := scheduler.retry()
	var retried := _drain_until_day_complete(scheduler, 1)
	_check("provider failure enters explicit retry state", bool(retry_ready.ok))
	_check("provider failure can retry without repeating earlier day", bool(retried.ok) and provider_calls == [0, 1, 1])


func _test_persist_failure_retry() -> void:
	_reset()
	var scheduler = _new_scheduler()
	_enqueue(scheduler, 3)
	_drain_until_day_complete(scheduler, 0)
	persist_fail_day = 1
	var failed_result: Dictionary = {}
	for i in range(100):
		failed_result = scheduler.process_one_batch()
		if not bool(failed_result.get("ok", false)):
			break
	_check("persist failure is reported for active date", not bool(failed_result.get("ok", false)) and int(failed_result.get("failed_day_index", -1)) == 1)
	_check("persist failure does not advance watermark", int(scheduler.get_last_generated_day_index()) == 0 and int(scheduler.get_status().next_day_index) == 1)
	persist_fail_day = -1
	var retry_ready := scheduler.retry()
	var retried := _drain_until_day_complete(scheduler, 1)
	_check("persist failure enters explicit retry state", bool(retry_ready.ok))
	_check("persist retry completes same report without recollecting", bool(retried.ok) and provider_calls == [0, 1] and persist_calls == [0, 1, 1])


func _test_new_settlement_extends_active_queue() -> void:
	_reset()
	var scheduler = _new_scheduler()
	_enqueue(scheduler, 2)
	scheduler.process_one_batch(4)
	var extended := _enqueue(scheduler, 5)
	_check("new settlement extends a queue while a report is active", bool(extended.ok) and int(extended.target_day_index) == 4 and int(extended.pending_days) == 5)
	var first := _drain_until_day_complete(scheduler, 0)
	var second := _drain_until_day_complete(scheduler, 1)
	_check("extended queue continues chronologically", bool(first.ok) and bool(second.ok) and provider_calls == [0, 1])


func _test_duplicate_enqueue_is_safe() -> void:
	_reset()
	var scheduler = _new_scheduler()
	_enqueue(scheduler, 2)
	_enqueue(scheduler, 2)
	_drain_until_day_complete(scheduler, 0)
	_drain_until_day_complete(scheduler, 1)
	_check("duplicate target does not duplicate queued reports", provider_calls == [0, 1] and persist_calls == [0, 1])


func _test_restore_clears_pending_queue() -> void:
	_reset()
	var scheduler = _new_scheduler()
	_enqueue(scheduler, 3)
	var restored := scheduler.restore({})
	_check("restore succeeds with empty legacy payload", bool(restored.ok))
	_check("restore clears stale in-memory pending work", not scheduler.has_pending_work() and not scheduler.is_day_in_progress())


func _test_restart_restores_watermark() -> void:
	_reset()
	var first = _new_scheduler()
	_enqueue(first, 4)
	_drain_until_day_complete(first, 0)
	_drain_until_day_complete(first, 1)
	var storage := {"storage_version": 1, "last_generated_day_index": 1, "reports": first.get_history()}
	var restarted = _new_scheduler()
	var restored := restarted.restore(storage)
	_check("restart restores persisted history and watermark", bool(restored.ok) and int(restarted.get_last_generated_day_index()) == 1)
	_enqueue(restarted, 4)
	var completed := _drain_until_day_complete(restarted, 2)
	_check("restart resumes from next missing day only", bool(completed.ok) and provider_calls == [0, 1, 2])


func _test_long_run_120_days() -> void:
	_reset()
	var scheduler = _new_scheduler()
	_enqueue(scheduler, 120)
	var max_step_usec := 0
	var steps := 0
	while scheduler.has_pending_work() and steps < 10000:
		var result := scheduler.process_one_batch(16)
		if not bool(result.get("ok", false)):
			break
		max_step_usec = maxi(max_step_usec, int(result.get("max_step_usec", 0)))
		steps += 1
	_check("120-day catch-up completes without a failure", not scheduler.has_pending_work() and int(scheduler.get_last_generated_day_index()) == 119)
	_check("120-day catch-up collects and persists each date exactly once", provider_calls.size() == 120 and persist_calls.size() == 120)
	_check("120-day catch-up retains only the latest five reports", scheduler.get_history().size() == 5 and int(scheduler.get_history()[0].day_index) == 119 and int(scheduler.get_history()[4].day_index) == 115)
	_check("long-run queue advances through many bounded stages", steps > 120 and int(scheduler.get_status().max_items_seen) <= 16)
	print("[daily-report-scheduler-stress] days=120 steps=%d max_step_usec=%d" % [steps, max_step_usec])


func _test_persist_idempotency_after_ambiguous_failure() -> void:
	_reset()
	var scheduler = _new_scheduler()
	var ambiguous := {"first": true}
	var persist_with_lost_ack := func(payload: Dictionary) -> Dictionary:
		if ambiguous.first:
			ambiguous.first = false
			_persist_idempotent(payload)
			return {"ok": false, "reason": "simulated_ack_lost"}
		return _persist_idempotent(payload)
	scheduler.enqueue_day_settled(2, 2880, Callable(self, "_provide"), persist_with_lost_ack)
	var failed: Dictionary = {}
	for i in range(100):
		failed = scheduler.process_one_batch()
		if not bool(failed.get("ok", false)):
			break
	_check("ambiguous persistence acknowledgement is surfaced", not bool(failed.get("ok", false)))
	var retry := scheduler.retry()
	var completed := _drain_until_day_complete(scheduler, 0)
	_check("idempotent retry succeeds after first write may already exist", bool(retry.ok) and bool(completed.ok) and persistent_reports.size() == 1 and persist_calls.size() == 2)



func _test_reentrant_callbacks_are_rejected() -> void:
	_reset()
	var scheduler = _new_scheduler()
	var nested := {"process": {}, "enqueue": {}}
	var provider := func(_day_index: int) -> Dictionary:
		nested.process = scheduler.process_one_batch()
		nested.enqueue = scheduler.enqueue_day_settled(2, 2880, Callable(self, "_provide"), Callable(self, "_persist"))
		return {"ok": true, "snapshots": _snapshots()}
	scheduler.enqueue_day_settled(1, 1440, provider, Callable(self, "_persist"))
	var outer := scheduler.process_one_batch()
	_check("nested process call is rejected while snapshot provider runs", bool(outer.ok) and String(nested.process.get("reason", "")) == "already_processing")
	_check("nested queue mutation is rejected while snapshot provider runs", String(nested.enqueue.get("reason", "")) == "already_processing")
	_check("outer snapshot transaction continues normally", bool(outer.ok) and scheduler.is_day_in_progress())

func _test_invalid_arguments() -> void:
	_reset()
	var scheduler = _new_scheduler()
	var bad_time := scheduler.enqueue_day_settled(2, -1, Callable(self, "_provide"), Callable(self, "_persist"))
	_check("negative generation time is rejected", not bool(bad_time.ok) and String(bad_time.reason) == "invalid_generated_time")
	var bad_callbacks := scheduler.enqueue_day_settled(2, 100, Callable(), Callable())
	_check("invalid callbacks are rejected", not bool(bad_callbacks.ok) and String(bad_callbacks.reason) == "invalid_callback")
