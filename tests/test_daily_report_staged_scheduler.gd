extends SceneTree
## DR-15: multi-day + single-day staged scheduler tests.

const Adapter = preload("res://scripts/daily_report/daily_report_source_adapter_draft.gd")
const Builder = preload("res://scripts/daily_report/daily_report_builder_draft.gd")
const Scheduler = preload("res://scripts/daily_report/daily_report_staged_scheduler_draft.gd")

var passed := 0
var failed := 0
var provider_calls: Array = []
var persist_calls: Array = []
var fail_provider_day := -1
var fail_persist_day := -1


func _initialize() -> void:
	_test_multi_day_queue_runs_across_steps()
	_test_pause_resume_preserves_stage()
	_test_snapshot_failure_retry()
	_test_persist_failure_retry()
	_test_ambiguous_persist_is_idempotent()
	_test_reentrant_callbacks_are_rejected()
	_test_restart_resumes_from_saved_watermark()
	_test_queue_extension_and_duplicate_enqueue()
	_test_restore_clears_runtime_queue()
	_test_five_report_retention()
	_test_staged_output_matches_sync_builder()
	_test_long_backlog_stress()
	_test_invalid_inputs()
	print("[daily-report-staged-scheduler] PASS %d / FAIL %d" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, condition: bool) -> void:
	if condition:
		passed += 1
		print("[PASS] ", label)
	else:
		failed += 1
		printerr("[FAIL] ", label)


func _snapshot(day_index: int, size: int = 6) -> Dictionary:
	var ledger: Array = []
	var journal: Array = []
	var trades: Array = []
	var quotes: Array = []
	var orders: Array = []
	for i in range(size):
		ledger.append({"day_index": day_index, "delta_alf": 40 if i % 2 == 0 else -10, "tx_id": "tx_%d_%d" % [day_index, i], "reason": "stress"})
		journal.append({
			"day_index": day_index,
			"event_type": "harvest" if i % 2 == 0 else "farm_activity",
			"source_id": "crop_%d" % (i % 3),
			"summary_key": "event_%d" % i,
			"journal_event_id": "journal_%d_%d" % [day_index, i],
			"payload": {"count": 2},
			"count_total": 2,
		})
		trades.append({"kind": "stall", "day_index": day_index, "item": "crop_%d" % i, "count": 1, "money_delta": 20, "quote": {"unit": 20}, "trade_id": "trade_%d_%d" % [day_index, i]})
		orders.append({"id": "order_%d" % i, "title": "Order", "status": "IN_PROGRESS", "delivered": 1, "need": 3, "remaining": 2, "deadline_day": day_index + 2, "days_left": 2})
		quotes.append({"day_index": maxi(0, day_index - 1), "item_id": "crop_%d" % i, "side": "sell", "unit": 18, "world_minutes": maxi(0, day_index - 1) * 1440 + 100})
		quotes.append({"day_index": day_index, "item_id": "crop_%d" % i, "side": "sell", "unit": 20, "world_minutes": day_index * 1440 + 100})
	return {
		"ledger_entries": ledger,
		"journal_entries": journal,
		"market_trade_entries": trades,
		"quote_history_entries": quotes,
		"order_views": orders,
		"journal_descriptions": {},
		"source_quality": {
			"ledger_entries": {"status": "complete", "count": size},
			"journal_entries": {"status": "complete", "count": size},
			"market_trade_entries": {"status": "complete", "count": size},
			"quote_history_entries": {"status": "complete", "count": size * 2},
		},
	}


func _provide(day_index: int) -> Dictionary:
	provider_calls.append(day_index)
	if day_index == fail_provider_day:
		return {"ok": false, "reason": "fixture_snapshot_failure"}
	return {"ok": true, "snapshots": _snapshot(day_index)}


func _persist(payload: Dictionary) -> Dictionary:
	var day_index := int(payload.get("last_generated_day_index", -1))
	persist_calls.append(day_index)
	if day_index == fail_persist_day:
		return {"ok": false, "reason": "fixture_persist_failure"}
	return {"ok": true}


func _reset_fixtures() -> void:
	provider_calls.clear()
	persist_calls.clear()
	fail_provider_day = -1
	fail_persist_day = -1


func _scheduler():
	return Scheduler.new()


func _enqueue(scheduler, new_day_index: int) -> Dictionary:
	return scheduler.enqueue_day_settled(new_day_index, new_day_index * 1440, Callable(self, "_provide"), Callable(self, "_persist"))


func _drain(scheduler, max_items: int = 4, limit: int = 20000) -> int:
	var calls := 0
	while scheduler.has_pending_work() and calls < limit:
		var result: Dictionary = scheduler.process_one_step(max_items)
		calls += 1
		if not bool(result.get("ok", false)):
			break
	return calls


func _test_multi_day_queue_runs_across_steps() -> void:
	_reset_fixtures()
	var scheduler = _scheduler()
	var queued := _enqueue(scheduler, 5)
	_check("multi-day backlog is queued without reading snapshots", bool(queued.ok) and provider_calls.is_empty())
	_check("five completed dates are pending", int(queued.pending_days) == 5)
	var calls := _drain(scheduler, 3)
	_check("all dates complete using many staged steps", not scheduler.has_pending_work() and calls > 5)
	_check("historical snapshots requested in chronological order", provider_calls == [0, 1, 2, 3, 4])
	_check("exactly one atomic persistence per report date", persist_calls == [0, 1, 2, 3, 4])
	_check("watermark reaches final generated date", scheduler.get_last_generated_day_index() == 4)
	_check("five reports are retained", scheduler.get_history().size() == 5)


func _test_pause_resume_preserves_stage() -> void:
	_reset_fixtures()
	var scheduler = _scheduler()
	_enqueue(scheduler, 3)
	var first := scheduler.process_one_step(2)
	var before := scheduler.get_status()
	scheduler.set_paused(true)
	var paused := scheduler.process_one_step(2)
	var after := scheduler.get_status()
	_check("pause stops further staged work", bool(first.ok) and String(paused.reason) == "paused" and before.total_steps == after.total_steps)
	_check("pause retains active processor and queue", scheduler.has_pending_work() and String(after.processor_stage) != "idle")
	scheduler.set_paused(false)
	var calls := _drain(scheduler, 2)
	_check("resume finishes backlog without restarting completed stages", calls > 1 and scheduler.get_last_generated_day_index() == 2)


func _test_snapshot_failure_retry() -> void:
	_reset_fixtures()
	var scheduler = _scheduler()
	_enqueue(scheduler, 3)
	fail_provider_day = 1
	var calls := _drain(scheduler, 4)
	var status := scheduler.get_status()
	_check("snapshot failure stops at failed date", calls > 0 and int(status.next_day_index) == 1 and bool(status.awaiting_retry))
	_check("earlier date remains committed exactly once", persist_calls == [0])
	fail_provider_day = -1
	var retry := scheduler.retry()
	var retry_calls := _drain(scheduler, 4)
	_check("snapshot failure can be retried explicitly", bool(retry.ok) and retry_calls > 0 and scheduler.get_last_generated_day_index() == 2)
	_check("retry does not repeat the earlier successful date", provider_calls == [0, 1, 1, 2])


func _test_persist_failure_retry() -> void:
	_reset_fixtures()
	var scheduler = _scheduler()
	_enqueue(scheduler, 2)
	fail_persist_day = 0
	var calls := 0
	while scheduler.has_pending_work() and not bool(scheduler.get_status().awaiting_retry) and calls < 1000:
		scheduler.process_one_step(16)
		calls += 1
	var failed := scheduler.get_status()
	_check("failed atomic write holds current day", bool(failed.awaiting_retry) and int(failed.next_day_index) == 0 and scheduler.get_history().is_empty())
	fail_persist_day = -1
	var retry := scheduler.retry()
	var resumed := scheduler.process_one_step(16)
	var tail_calls := _drain(scheduler, 16)
	_check("persist failure retry resumes staged persist phase", bool(retry.ok) and bool(resumed.ok) and tail_calls >= 0 and scheduler.get_last_generated_day_index() == 1)
	_check("failed report is retried idempotently before next date", persist_calls == [0, 0, 1])



func _test_ambiguous_persist_is_idempotent() -> void:
	_reset_fixtures()
	var scheduler = _scheduler()
	var durable_ids: Dictionary = {}
	var call_state := {"count": 0}
	var persist := func(payload: Dictionary) -> Dictionary:
		call_state.count += 1
		var reports: Array = payload.get("reports", [])
		var report_id := String(reports[0].get("report_id", "")) if not reports.is_empty() else ""
		if not durable_ids.has(report_id):
			durable_ids[report_id] = true
			if int(call_state.count) == 1:
				# 模拟存档已落盘，但调用方未收到成功确认。
				return {"ok": false, "reason": "ack_lost"}
		return {"ok": true}
	scheduler.enqueue_day_settled(1, 1440, Callable(self, "_provide"), persist)
	var guard := 0
	while not bool(scheduler.get_status().awaiting_retry) and guard < 1000:
		scheduler.process_one_step(16)
		guard += 1
	var retry := scheduler.retry()
	var result := scheduler.process_one_step(16)
	_check("ambiguous persistence acknowledgement requires explicit retry", bool(retry.ok) and bool(result.ok) and String(result.reason) == "completed")
	_check("idempotent persistence stores one stable report id", durable_ids.size() == 1 and durable_ids.has("daily_report:0"))
	_check("ambiguous persistence safely repeats callback once", int(call_state.count) == 2 and scheduler.get_last_generated_day_index() == 0)


func _test_reentrant_callbacks_are_rejected() -> void:
	_reset_fixtures()
	var scheduler = _scheduler()
	var reentry := {"provider_process": {}, "provider_enqueue": {}, "persist_process": {}}
	var provider := func(day_index: int) -> Dictionary:
		reentry.provider_process = scheduler.process_one_step(2)
		reentry.provider_enqueue = scheduler.enqueue_day_settled(2, 2880, Callable(self, "_provide"), Callable(self, "_persist"))
		return {"ok": true, "snapshots": _snapshot(day_index, 2)}
	var persist := func(_payload: Dictionary) -> Dictionary:
		reentry.persist_process = scheduler.process_one_step(2)
		return {"ok": true}
	scheduler.enqueue_day_settled(1, 1440, provider, persist)
	var guard := 0
	while scheduler.has_pending_work() and guard < 1000:
		var step: Dictionary = scheduler.process_one_step(2)
		guard += 1
		if not bool(step.get("ok", false)):
			break
	_check("reentrant process call from snapshot provider is rejected", String(reentry.provider_process.get("reason", "")) == "already_processing")
	_check("reentrant enqueue from snapshot provider is rejected", String(reentry.provider_enqueue.get("reason", "")) == "already_processing")
	_check("reentrant process call from persist callback is rejected", String(reentry.persist_process.get("reason", "")) == "already_processing")
	_check("reentrant callback attempts do not duplicate report dates", scheduler.get_last_generated_day_index() == 0 and scheduler.get_history().size() == 1)


func _test_restart_resumes_from_saved_watermark() -> void:
	_reset_fixtures()
	var first_scheduler = _scheduler()
	var saved := {"payload": {}}
	var persist := func(payload: Dictionary) -> Dictionary:
		saved.payload = payload
		persist_calls.append(int(payload.get("last_generated_day_index", -1)))
		return {"ok": true}
	first_scheduler.enqueue_day_settled(3, 4320, Callable(self, "_provide"), persist)
	var guard := 0
	while first_scheduler.get_last_generated_day_index() < 0 and guard < 1000:
		first_scheduler.process_one_step(16)
		guard += 1
	var restored_scheduler = _scheduler()
	var restored := restored_scheduler.restore(saved.payload)
	var queued := restored_scheduler.enqueue_day_settled(3, 4320, Callable(self, "_provide"), Callable(self, "_persist"))
	_drain(restored_scheduler, 16)
	_check("saved payload restores completed watermark", bool(restored.ok) and restored_scheduler.get_last_generated_day_index() == 2)
	_check("restart only regenerates dates after durable watermark", bool(queued.ok) and provider_calls == [0, 1, 2] and persist_calls == [0, 1, 2])
	_check("restart leaves exactly one report per day", restored_scheduler.get_history().size() == 3)

func _test_queue_extension_and_duplicate_enqueue() -> void:
	_reset_fixtures()
	var scheduler = _scheduler()
	_enqueue(scheduler, 2)
	scheduler.process_one_step(2)
	var duplicate := _enqueue(scheduler, 2)
	var extended := _enqueue(scheduler, 5)
	_check("duplicate enqueue does not expand or duplicate dates", bool(duplicate.ok) and int(duplicate.pending_days) == 2)
	_check("new settlement extends target without restarting active date", bool(extended.ok) and int(extended.target_day_index) == 4)
	_drain(scheduler, 3)
	_check("extended queue processes each day once", provider_calls == [0, 1, 2, 3, 4] and persist_calls == [0, 1, 2, 3, 4])


func _test_restore_clears_runtime_queue() -> void:
	_reset_fixtures()
	var scheduler = _scheduler()
	_enqueue(scheduler, 3)
	var restored := scheduler.restore({})
	_check("empty legacy payload restores safely", bool(restored.ok))
	_check("restore clears stale pending queue and processor", not scheduler.has_pending_work() and String(scheduler.get_status().processor_stage) == "idle")
	var requeued := _enqueue(scheduler, 2)
	_check("host can re-register after restore", bool(requeued.ok) and int(requeued.pending_days) == 2)


func _test_five_report_retention() -> void:
	_reset_fixtures()
	var scheduler = _scheduler()
	_enqueue(scheduler, 9)
	_drain(scheduler, 32)
	var history := scheduler.get_history()
	_check("ten-day catch-up completes", scheduler.get_last_generated_day_index() == 8)
	_check("only latest five reports remain", history.size() == 5)
	_check("retained reports are newest-first and consecutive", int(history[0].day_index) == 8 and int(history[4].day_index) == 4)


func _test_staged_output_matches_sync_builder() -> void:
	_reset_fixtures()
	var scheduler = _scheduler()
	var snapshot := _snapshot(0)
	var adapted := Adapter.adapt(0, snapshot)
	var expected := Builder.build_report(0, 1440, adapted.source)
	var provider := func(_day_index: int) -> Dictionary: return {"ok": true, "snapshots": snapshot}
	var persisted := {"payload": {}}
	var persist := func(payload: Dictionary) -> Dictionary:
		persisted.payload = payload
		return {"ok": true}
	scheduler.enqueue_day_settled(1, 1440, provider, persist)
	_drain(scheduler, 3)
	var actual: Dictionary = scheduler.get_history()[0]
	_check("scheduled report preserves synchronous builder content", actual.get("summary", {}) == expected.report.get("summary", {}) and actual.get("sections", {}) == expected.report.get("sections", {}))
	_check("stored report has stable daily id", String(actual.get("report_id", "")) == "daily_report:0")
	_check("storage payload uses current version and watermark", int(persisted.payload.get("storage_version", -1)) == 1 and int(persisted.payload.get("last_generated_day_index", -1)) == 0)


func _test_long_backlog_stress() -> void:
	_reset_fixtures()
	var scheduler = _scheduler()
	var provider := func(day_index: int) -> Dictionary:
		provider_calls.append(day_index)
		return {"ok": true, "snapshots": _snapshot(day_index, 40)}
	var persist := func(payload: Dictionary) -> bool:
		persist_calls.append(int(payload.get("last_generated_day_index", -1)))
		return true
	scheduler.enqueue_day_settled(30, 30 * 1440, provider, persist)
	var calls := 0
	var max_seen := 0
	while scheduler.has_pending_work() and calls < 50000:
		var result: Dictionary = scheduler.process_one_step(8)
		max_seen = maxi(max_seen, int(result.get("max_items_seen", result.get("max_items_seen", 0))))
		calls += 1
		if not bool(result.ok):
			break
	_check("30-day backlog finishes without losing dates", not scheduler.has_pending_work() and scheduler.get_last_generated_day_index() == 29)
	_check("30-day backlog visits each historical snapshot once", provider_calls.size() == 30 and persist_calls.size() == 30)
	_check("long backlog remains bounded to latest five reports", scheduler.get_history().size() == 5)
	_check("long backlog yields across many bounded steps", calls > 30 and calls < 50000)
	_check("configured batch cap is honored", max_seen <= 8)


func _test_invalid_inputs() -> void:
	_reset_fixtures()
	var scheduler = _scheduler()
	var bad_time := scheduler.enqueue_day_settled(2, -1, Callable(self, "_provide"), Callable(self, "_persist"))
	_check("negative generation timestamp rejected", not bool(bad_time.ok) and String(bad_time.reason) == "invalid_generated_time")
	var bad_callbacks := scheduler.enqueue_day_settled(2, 10, Callable(), Callable())
	_check("missing callbacks rejected", not bool(bad_callbacks.ok) and String(bad_callbacks.reason) == "invalid_callback")
	var no_day := scheduler.enqueue_day_settled(0, 0, Callable(), Callable())
	_check("day zero does not enqueue a report", bool(no_day.ok) and String(no_day.reason) == "no_completed_day")
