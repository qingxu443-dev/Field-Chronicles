extends SceneTree
## DR-14 staged processor tests.

const Adapter = preload("res://scripts/daily_report/daily_report_source_adapter_draft.gd")
const Builder = preload("res://scripts/daily_report/daily_report_builder_draft.gd")
const Staged = preload("res://scripts/daily_report/daily_report_staged_processor_draft.gd")

var passed := 0
var failed := 0


func _initialize() -> void:
	_test_matches_synchronous_pipeline()
	_test_batch_limit_and_resume()
	_test_quote_pairing_across_batches()
	_test_persist_failure_retry()
	_test_cancel_before_persist()
	_test_invalid_snapshot()
	print("[daily-report-staged] PASS %d / FAIL %d" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, condition: bool) -> void:
	if condition:
		passed += 1
		print("[PASS] ", label)
	else:
		failed += 1
		printerr("[FAIL] ", label)


func _snapshot(size: int = 24) -> Dictionary:
	var ledger: Array = []
	var journal: Array = []
	var trades: Array = []
	var quotes: Array = []
	var orders: Array = []
	for i in range(size):
		ledger.append({"day_index": 3, "delta_alf": 100 if i % 2 == 0 else -25, "tx_id": "tx_%d" % i, "reason": "test"})
		journal.append({
			"day_index": 3,
			"event_type": "harvest" if i % 2 == 0 else "farm_activity",
			"source_id": "crop_%d" % (i % 4),
			"summary_key": "event_%d" % i,
			"journal_event_id": "journal_%d" % i,
			"payload": {"count": 2, "index": i},
			"count_total": 2,
		})
		trades.append({
			"kind": "stall" if i % 3 != 0 else "market",
			"day_index": 3,
			"item": "crop_%d" % (i % 4),
			"count": 1,
			"money_delta": 30,
			"quote": {"unit": 30},
			"trade_id": "trade_%d" % i,
		})
		orders.append({
			"id": "order_%d" % i,
			"title": "Order %d" % i,
			"status": "IN_PROGRESS",
			"delivered": 1,
			"need": 3,
			"remaining": 2,
			"deadline_day": 5,
			"days_left": 2,
		})
		quotes.append({"day_index": 2, "item_id": "crop_%d" % i, "side": "sell", "unit": 20, "world_minutes": 200})
		quotes.append({"day_index": 3, "item_id": "crop_%d" % i, "side": "sell", "unit": 22, "world_minutes": 300})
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


func _run_to_completion(processor, batch_size: int = 7) -> Dictionary:
	var guard := 0
	var status: Dictionary = {}
	while processor.is_busy() and guard < 10000:
		status = processor.process_one_step(batch_size)
		guard += 1
		if not bool(status.get("ok", false)) and String(status.get("reason", "")) != "persist_failed":
			break
	return status


func _test_matches_synchronous_pipeline() -> void:
	var snapshots := _snapshot()
	var adapted := Adapter.adapt(3, snapshots)
	var expected := Builder.build_report(3, 4320, adapted.source)
	var persisted := {"payload": {}}
	var callback := func(payload: Dictionary) -> Dictionary:
		persisted.payload = payload.duplicate(true)
		return {"ok": true}
	var processor = Staged.new()
	var started := processor.begin(3, 4320, snapshots, [], callback)
	_check("valid staged task starts", bool(started.ok))
	_run_to_completion(processor, 5)
	_check("staged task reaches done", not processor.is_busy() and String(processor.get_status().stage) == "done")
	_check("staged report exactly matches synchronous builder", processor.get_report() == expected.report)
	_check("persisted payload contains one canonical report", persisted.payload.reports.size() == 1 and String(persisted.payload.reports[0].report_id) == "daily_report:3")


func _test_batch_limit_and_resume() -> void:
	var snapshots := _snapshot(37)
	var processor = Staged.new()
	var writes := {"count": 0}
	var callback := func(_payload: Dictionary) -> Dictionary:
		writes.count += 1
		return {"ok": true}
	processor.begin(3, 4320, snapshots, [], callback)
	var calls := 0
	while processor.is_busy() and calls < 10000:
		var status: Dictionary = processor.process_one_step(7)
		_check("step never processes more than configured batch", int(status.max_items_seen) <= 7)
		calls += 1
		if calls == 4:
			var before := processor.get_status().duplicate(true)
			var after := processor.get_status().duplicate(true)
			_check("processor can remain idle between frame calls", before.stage == after.stage and processor.is_busy())
	_check("all input batches eventually complete", not processor.is_busy())
	_check("exactly one persist occurs", int(writes.count) == 1)
	_check("multiple bounded steps were used", calls > 10)


func _test_quote_pairing_across_batches() -> void:
	var snapshots := _snapshot(18)
	# Alternating dates ensures each item's pair straddles several 3-entry batches.
	var quotes: Array = []
	for i in range(18):
		quotes.append({"day_index": 2, "item_id": "item_%d" % i, "side": "buy", "unit": 50, "world_minutes": 200})
		quotes.append({"day_index": 3, "item_id": "item_%d" % i, "side": "buy", "unit": 55, "world_minutes": 300})
	snapshots.quote_history_entries = quotes
	var expected_adapter := Adapter.adapt(3, snapshots)
	var expected := Builder.build_report(3, 4320, expected_adapter.source)
	var callback := func(_payload: Dictionary) -> bool: return true
	var processor = Staged.new()
	processor.begin(3, 4320, snapshots, [], callback)
	_run_to_completion(processor, 3)
	var actual: Dictionary = processor.get_report()
	_check("quote pairs spanning separate batches are retained", actual.sections.market_changes.size() == 18)
	_check("cross-batch quote results match synchronous adapter", actual == expected.report)


func _test_persist_failure_retry() -> void:
	var snapshots := _snapshot(5)
	var state := {"fail": true, "calls": 0}
	var callback := func(_payload: Dictionary) -> bool:
		state.calls += 1
		return not state.fail
	var processor = Staged.new()
	processor.begin(3, 4320, snapshots, [], callback)
	var guard := 0
	while processor.is_busy() and String(processor.get_status().stage) != "persist" and guard < 1000:
		processor.process_one_step(4)
		guard += 1
	var failed_step := processor.process_one_step(4)
	_check("persist failure is surfaced", not bool(failed_step.ok) and String(failed_step.reason) == "persist_failed")
	_check("failed persist leaves processor retryable", processor.is_busy())
	state.fail = false
	var retry := processor.retry()
	_check("retry clears failed state", bool(retry.ok))
	var completed := processor.process_one_step(4)
	_check("persist retry completes report", bool(completed.ok) and String(completed.reason) == "completed")
	_check("persist callback called twice only", int(state.calls) == 2)


func _test_cancel_before_persist() -> void:
	var snapshots := _snapshot(50)
	var writes := {"count": 0}
	var callback := func(_payload: Dictionary) -> bool:
		writes.count += 1
		return true
	var processor = Staged.new()
	processor.begin(3, 4320, snapshots, [], callback)
	processor.process_one_step(4)
	var cancelled := processor.cancel()
	_check("task can be cancelled before persist stage", bool(cancelled.ok) and not processor.is_busy())
	_check("cancel does not persist partial report", int(writes.count) == 0)


func _test_invalid_snapshot() -> void:
	var processor = Staged.new()
	var callback := func(_payload: Dictionary) -> bool: return true
	var result := processor.begin(3, 4320, {"ledger_entries": "bad"}, [], callback)
	_check("invalid snapshot is rejected before task starts", not bool(result.ok) and String(result.reason) == "invalid_snapshots")
