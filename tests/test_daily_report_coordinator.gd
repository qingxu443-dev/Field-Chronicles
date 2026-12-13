extends SceneTree
## 独立测试：godot --headless --path . --script res://tests/test_daily_report_coordinator.gd

const Coordinator = preload("res://scripts/daily_report/daily_report_coordinator_draft.gd")

var passed := 0
var failed := 0
var provider_fail_day := -1
var persist_fail_day := -1
var provider_calls: Array = []
var persist_calls: Array = []
var persisted_payload: Dictionary = {}
var reentrant_coordinator
var reentrant_result: Dictionary = {}


func _initialize() -> void:
	_test_first_day_generation()
	_test_duplicate_signal_is_idempotent()
	_test_reentrant_settlement_is_blocked()
	_test_multi_day_catch_up()
	_test_snapshot_failure_can_retry()
	_test_persist_failure_does_not_advance_watermark()
	_test_invalid_snapshot_is_rejected()
	_test_restore_is_transactional()
	_test_five_day_history_limit()
	_test_persist_payload_isolated()
	_test_invalid_arguments()
	print("[daily-report-coordinator] PASS %d / FAIL %d" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, condition: bool) -> void:
	if condition:
		passed += 1
		print("[PASS] ", label)
	else:
		failed += 1
		printerr("[FAIL] ", label)


func _new_coordinator():
	var coordinator := Coordinator.new()
	var restored := coordinator.restore({})
	_check("empty payload restores as empty history", bool(restored.ok))
	return coordinator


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
	persisted_payload = payload.duplicate(true)
	return {"ok": true}


func _persist_with_reentry(payload: Dictionary) -> Dictionary:
	reentrant_result = reentrant_coordinator.process_day_settled(
		2,
		200,
		Callable(self, "_provide"),
		Callable(self, "_persist")
	)
	return _persist(payload)


func _reset_fixtures() -> void:
	provider_fail_day = -1
	persist_fail_day = -1
	provider_calls.clear()
	persist_calls.clear()
	persisted_payload = {}
	reentrant_coordinator = null
	reentrant_result = {}


func _run(coordinator, new_day_index: int) -> Dictionary:
	return coordinator.process_day_settled(
		new_day_index,
		new_day_index * 1440,
		Callable(self, "_provide"),
		Callable(self, "_persist")
	)


func _test_first_day_generation() -> void:
	_reset_fixtures()
	var coordinator = _new_coordinator()
	var result := _run(coordinator, 1)
	_check("first settled day generates day zero", bool(result.ok) and int(result.created_count) == 1)
	_check("generation watermark advances after persist", coordinator.get_last_generated_day_index() == 0)
	_check("persisted payload contains report zero", persisted_payload.reports.size() == 1 and int(persisted_payload.reports[0].day_index) == 0)
	_check("report generation timestamp is recorded", int(coordinator.get_history()[0].generated_at_world_minutes) == 1440)


func _test_duplicate_signal_is_idempotent() -> void:
	_reset_fixtures()
	var coordinator = _new_coordinator()
	_run(coordinator, 2)
	var persist_count := persist_calls.size()
	var provider_count := provider_calls.size()
	var repeated := _run(coordinator, 2)
	_check("duplicate settled signal is a no-op", bool(repeated.ok) and int(repeated.created_count) == 0 and String(repeated.reason) == "already_generated")
	_check("duplicate signal does not recollect source data", provider_calls.size() == provider_count)
	_check("duplicate signal does not write storage again", persist_calls.size() == persist_count)
	_check("duplicate signal leaves one report", coordinator.get_history().size() == 2)


func _test_reentrant_settlement_is_blocked() -> void:
	_reset_fixtures()
	var coordinator = _new_coordinator()
	reentrant_coordinator = coordinator
	var result := coordinator.process_day_settled(
		2,
		2880,
		Callable(self, "_provide"),
		Callable(self, "_persist_with_reentry")
	)
	_check("outer settlement completes despite nested signal", bool(result.ok) and int(result.created_count) == 2)
	_check("nested settlement is rejected while processing", not bool(reentrant_result.ok) and String(reentrant_result.reason) == "already_processing")
	_check("reentrant signal does not duplicate source collection", provider_calls == [0, 1])
	_check("reentrant signal does not duplicate persistence", persist_calls == [0, 1])
	_check("processing guard is released after completion", String(_run(coordinator, 2).reason) == "already_generated")


func _test_multi_day_catch_up() -> void:
	_reset_fixtures()
	var coordinator = _new_coordinator()
	var result := _run(coordinator, 4)
	_check("multi-day catch-up creates every missing day", bool(result.ok) and int(result.created_count) == 4)
	_check("provider called in chronological order", provider_calls == [0, 1, 2, 3])
	_check("each day is persisted separately", persist_calls == [0, 1, 2, 3])
	_check("catch-up watermark reaches latest completed day", coordinator.get_last_generated_day_index() == 3)
	_check("history remains newest first", int(coordinator.get_history()[0].day_index) == 3)


func _test_snapshot_failure_can_retry() -> void:
	_reset_fixtures()
	var coordinator = _new_coordinator()
	provider_fail_day = 1
	var failed_result := _run(coordinator, 3)
	_check("snapshot failure stops catch-up", not bool(failed_result.ok) and int(failed_result.failed_day_index) == 1)
	_check("earlier successful day remains committed", coordinator.get_last_generated_day_index() == 0 and coordinator.get_history().size() == 1)
	provider_fail_day = -1
	var retry := _run(coordinator, 3)
	_check("retry completes remaining days", bool(retry.ok) and int(retry.created_count) == 2)
	_check("retry does not duplicate committed day", coordinator.get_history().size() == 3)
	_check("retry advances watermark to final day", coordinator.get_last_generated_day_index() == 2)


func _test_persist_failure_does_not_advance_watermark() -> void:
	_reset_fixtures()
	var coordinator = _new_coordinator()
	persist_fail_day = 1
	var failed_result := _run(coordinator, 3)
	_check("persistence failure is surfaced", not bool(failed_result.ok) and String(failed_result.reason) == "persist_failed")
	_check("failed day is not added to memory history", coordinator.get_history().size() == 1 and coordinator.get_last_generated_day_index() == 0)
	_check("last successful payload remains at previous day", int(persisted_payload.last_generated_day_index) == 0)
	persist_fail_day = -1
	var retry := _run(coordinator, 3)
	_check("persistence retry succeeds", bool(retry.ok) and int(retry.created_count) == 2)
	_check("retry persists the previously failed day", int(persisted_payload.last_generated_day_index) == 2)


func _test_invalid_snapshot_is_rejected() -> void:
	_reset_fixtures()
	var coordinator = _new_coordinator()
	var bad_provider := func(_day_index: int) -> Dictionary:
		return {"ok": true, "snapshots": {"ledger_entries": "not_array"}}
	var result := coordinator.process_day_settled(2, 3000, bad_provider, Callable(self, "_persist"))
	_check("invalid source snapshot is rejected", not bool(result.ok) and String(result.reason) == "adapt_failed")
	_check("invalid source snapshot does not advance watermark", coordinator.get_last_generated_day_index() == -1)
	var no_payload_provider := func(_day_index: int) -> Dictionary:
		return {"ok": true}
	var missing := coordinator.process_day_settled(2, 3000, no_payload_provider, Callable(self, "_persist"))
	_check("missing snapshot payload is rejected", not bool(missing.ok) and String(missing.reason) == "invalid_snapshot_payload")


func _test_restore_is_transactional() -> void:
	_reset_fixtures()
	var coordinator = _new_coordinator()
	_run(coordinator, 2)
	var previous_history := coordinator.get_history()
	var previous_watermark := coordinator.get_last_generated_day_index()
	var failed_restore := coordinator.restore({"storage_version": 999, "reports": []})
	_check("unknown save version is rejected", not bool(failed_restore.ok))
	_check("failed restore preserves previous history", coordinator.get_history() == previous_history)
	_check("failed restore preserves previous watermark", coordinator.get_last_generated_day_index() == previous_watermark)
	var valid_restore := Coordinator.new()
	var restored := valid_restore.restore(persisted_payload)
	_check("persisted payload can restore new coordinator", bool(restored.ok) and valid_restore.get_last_generated_day_index() == 1)


func _test_five_day_history_limit() -> void:
	_reset_fixtures()
	var coordinator = _new_coordinator()
	for new_day in range(1, 8):
		var result := _run(coordinator, new_day)
		_check("sequential day %d settles" % new_day, bool(result.ok))
	var history := coordinator.get_history()
	_check("coordinator retains at most five reports", history.size() == 5)
	_check("coordinator evicts oldest report", int(history[history.size() - 1].day_index) == 2)
	_check("coordinator retains newest report", int(history[0].day_index) == 6)


func _test_persist_payload_isolated() -> void:
	_reset_fixtures()
	var coordinator = _new_coordinator()
	_run(coordinator, 2)
	persisted_payload.reports[0].summary.income_alf = -100
	_check("persist callback cannot mutate coordinator history", int(coordinator.get_history()[0].summary.income_alf) == 0)
	var exported := coordinator.get_storage_payload()
	exported.reports.clear()
	_check("exported payload cannot mutate coordinator history", coordinator.get_history().size() == 2)


func _test_invalid_arguments() -> void:
	_reset_fixtures()
	var coordinator = _new_coordinator()
	_run(coordinator, 1)
	var invalid_time := coordinator.process_day_settled(2, -1, Callable(self, "_provide"), Callable(self, "_persist"))
	_check("negative generation time rejected", not bool(invalid_time.ok) and String(invalid_time.reason) == "invalid_generated_time")
	_check("invalid time response preserves existing watermark", int(invalid_time.last_generated_day_index) == 0)
	var invalid_callbacks := coordinator.process_day_settled(2, 100, Callable(), Callable())
	_check("invalid callbacks rejected", not bool(invalid_callbacks.ok) and String(invalid_callbacks.reason) == "invalid_callback")
	_check("invalid callback response preserves existing watermark", int(invalid_callbacks.last_generated_day_index) == 0)
	var no_completed_day := coordinator.process_day_settled(0, 100, Callable(), Callable())
	_check("day zero has no completed previous day", bool(no_completed_day.ok) and String(no_completed_day.reason) == "no_completed_day")
	_check("no-op response preserves existing watermark", int(no_completed_day.last_generated_day_index) == 0)
