extends SceneTree
## 最大容量合成快照压力基准。
## 该脚本只记录当前 CI 运行环境的耗时，不把桌面/Runner 数值当作 Android 性能验收。

const Adapter = preload("res://scripts/daily_report/daily_report_source_adapter_draft.gd")
const Builder = preload("res://scripts/daily_report/daily_report_builder_draft.gd")
const Coordinator = preload("res://scripts/daily_report/daily_report_coordinator_draft.gd")
const Staged = preload("res://scripts/daily_report/daily_report_staged_processor_draft.gd")
const StagedScheduler = preload("res://scripts/daily_report/daily_report_staged_scheduler_draft.gd")

var passed := 0
var failed := 0


func _initialize() -> void:
	var snapshots := _build_max_snapshot()
	var adapter_start := Time.get_ticks_usec()
	var adapted := Adapter.adapt(1, snapshots)
	var adapter_us := Time.get_ticks_usec() - adapter_start
	_check("maximum-volume snapshot adapts", bool(adapted.get("ok", false)))

	var builder_start := Time.get_ticks_usec()
	var built := Builder.build_report(1, 2880, adapted.source if bool(adapted.get("ok", false)) else {})
	var builder_us := Time.get_ticks_usec() - builder_start
	_check("maximum-volume source builds a report", bool(built.get("ok", false)))

	var coordinator := Coordinator.new()
	var persist := func(_payload: Dictionary) -> Dictionary:
		return {"ok": true}
	var seed_provider := func(_day_index: int) -> Dictionary:
		return {"ok": true, "snapshots": _build_empty_snapshot()}
	var seed_result := coordinator.process_day_settled(1, 1440, seed_provider, persist)
	_check("benchmark seeds the previous day before timing", bool(seed_result.get("ok", false)))
	var provider := func(_day_index: int) -> Dictionary:
		return {"ok": true, "snapshots": snapshots}
	var full_start := Time.get_ticks_usec()
	var full_result := coordinator.process_day_settled(2, 2880, provider, persist)
	var full_us := Time.get_ticks_usec() - full_start
	_check("maximum-volume end-to-end generation succeeds", bool(full_result.get("ok", false)) and int(full_result.get("created_count", 0)) == 1)
	_check("maximum-volume report history remains bounded", coordinator.get_history().size() == 2)
	_check("maximum-volume report has market comparison data", coordinator.get_history()[0].sections.market_changes.size() > 0)
	_check("maximum-volume report has selected highlights", coordinator.get_history()[0].highlights.size() == 3)

	var staged := Staged.new()
	var staged_persist := func(_payload: Dictionary) -> Dictionary:
		return {"ok": true}
	var staged_start := staged.begin(1, 2880, snapshots, [], staged_persist)
	_check("staged maximum-volume task starts", bool(staged_start.get("ok", false)))
	var staged_total_start := Time.get_ticks_usec()
	var staged_max_step_us := 0
	var staged_steps := 0
	var staged_last: Dictionary = {}
	while staged.is_busy() and staged_steps < 10000:
		staged_last = staged.process_one_step(16)
		staged_max_step_us = maxi(staged_max_step_us, int(staged_last.get("last_step_usec", 0)))
		staged_steps += 1
		if not bool(staged_last.get("ok", false)):
			break
	var staged_total_us := Time.get_ticks_usec() - staged_total_start
	_check("staged maximum-volume task completes", not staged.is_busy() and String(staged.get_status().stage) == "done")
	_check("staged output equals synchronous Builder output", staged.get_report() == built.report)
	_check("staged processor never exceeds batch size", int(staged.get_status().max_items_seen) <= 16)

	var multi_scheduler = StagedScheduler.new()
	var multi_provider := func(day_index: int) -> Dictionary:
		return {"ok": true, "snapshots": _build_max_snapshot_for_day(day_index)}
	var multi_persist := func(_payload: Dictionary) -> bool: return true
	var multi_queued := multi_scheduler.enqueue_day_settled(6, 6 * 1440, multi_provider, multi_persist)
	_check("five-day maximum-volume catch-up queues", bool(multi_queued.get("ok", false)))
	var multi_start := Time.get_ticks_usec()
	var multi_steps := 0
	var multi_max_step_us := 0
	var multi_stage_max: Dictionary = {}
	while multi_scheduler.has_pending_work() and multi_steps < 20000:
		var multi_result: Dictionary = multi_scheduler.process_one_step(16)
		var multi_status: Dictionary = multi_scheduler.get_status()
		var step_usec := int(multi_status.get("last_step_usec", 0))
		var step_stage := String(multi_status.get("last_step_stage", "unknown"))
		multi_max_step_us = maxi(multi_max_step_us, step_usec)
		multi_stage_max[step_stage] = maxi(int(multi_stage_max.get(step_stage, 0)), step_usec)
		multi_steps += 1
		if not bool(multi_result.get("ok", false)):
			break
	var multi_total_us := Time.get_ticks_usec() - multi_start
	_check("five-day maximum-volume catch-up completes", not multi_scheduler.has_pending_work() and multi_scheduler.get_last_generated_day_index() == 5)
	_check("five-day catch-up retains only five reports", multi_scheduler.get_history().size() == 5)
	_check("five-day catch-up yields over bounded frame steps", multi_steps > 5 and multi_steps < 20000)

	print("[daily-report-benchmark] ledger=300 journal=640 trades=200 quotes=512 orders=20")
	print("[daily-report-benchmark] sync_adapter_us=%d sync_builder_us=%d sync_end_to_end_us=%d" % [adapter_us, builder_us, full_us])
	print("[daily-report-benchmark] staged_total_us=%d staged_max_step_us=%d staged_steps=%d batch_size=16" % [staged_total_us, staged_max_step_us, staged_steps])
	print("[daily-report-benchmark] five_day_catchup_total_us=%d max_scheduler_step_us=%d steps=%d stage_max=%s" % [multi_total_us, multi_max_step_us, multi_steps, multi_stage_max])
	for catchup_days in [7, 30, 90]:
		var long_result := _run_max_volume_catchup(catchup_days, 16)
		_check("%d-day maximum-volume catch-up completes" % catchup_days, bool(long_result.get("ok", false)))
		_check("%d-day catch-up keeps exactly five newest reports" % catchup_days, int(long_result.get("history_count", 0)) == 5 and int(long_result.get("newest_day", -1)) == catchup_days - 1 and int(long_result.get("oldest_day", -1)) == catchup_days - 5)
		_check("%d-day catch-up stays within the 16-item batch limit" % catchup_days, int(long_result.get("max_items_seen", 999)) <= 16 and int(long_result.get("steps", 0)) > catchup_days)
		print("[daily-report-benchmark] catchup_days=%d total_us=%d max_step_us=%d steps=%d persisted=%d" % [catchup_days, int(long_result.get("total_us", 0)), int(long_result.get("max_step_usec", 0)), int(long_result.get("steps", 0)), int(long_result.get("persisted", 0))])
	for batch_size in [8, 4]:
		var tuned_result := _run_max_volume_catchup(90, batch_size)
		_check("90-day batch-%d catch-up completes" % batch_size, bool(tuned_result.get("ok", false)))
		_check("90-day batch-%d catch-up respects configured batch cap" % batch_size, int(tuned_result.get("max_items_seen", 999)) <= batch_size)
		print("[daily-report-benchmark] catchup_days=90 batch=%d total_us=%d max_step_us=%d steps=%d stage_max=%s" % [batch_size, int(tuned_result.get("total_us", 0)), int(tuned_result.get("max_step_usec", 0)), int(tuned_result.get("steps", 0)), tuned_result.get("stage_max", {})])
	print("[daily-report-benchmark] PASS %d / FAIL %d" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, condition: bool) -> void:
	if condition:
		passed += 1
		print("[PASS] ", label)
	else:
		failed += 1
		printerr("[FAIL] ", label)


func _build_max_snapshot() -> Dictionary:
	var ledger: Array = []
	for i in range(300):
		ledger.append({
			"day_index": 1,
			"delta_alf": 100 if i % 2 == 0 else -50,
			"tx_id": "tx_%d" % i,
			"reason": "benchmark",
		})

	var journal: Array = []
	for i in range(640):
		journal.append({
			"day_index": 1,
			"event_type": "harvest" if i % 2 == 0 else "farm_activity",
			"source_id": "crop_%d" % (i % 12),
			"summary_key": "benchmark_event",
			"daily_key": "daily_%d" % i,
			"payload": {"count": 1, "sequence": i},
			"count_total": 1,
		})

	var trades: Array = []
	for i in range(200):
		trades.append({
			"kind": "stall",
			"day_index": 1,
			"item": "crop_%d" % (i % 12),
			"count": 1,
			"money_delta": 25,
			"quote": {"unit": 25},
			"trade_id": "trade_%d" % i,
		})

	var quotes: Array = []
	for i in range(256):
		var item_id := "crop_%d" % i
		quotes.append({"day_index": 0, "item_id": item_id, "side": "sell", "unit": 20, "world_minutes": 100})
		quotes.append({"day_index": 1, "item_id": item_id, "side": "sell", "unit": 21, "world_minutes": 200})

	var orders: Array = []
	for i in range(20):
		orders.append({
			"id": "order_%d" % i,
			"title": "Benchmark order",
			"status": "IN_PROGRESS",
			"delivered": 1,
			"need": 5,
			"remaining": 4,
			"deadline_day": 4,
			"days_left": 3,
		})

	return {
		"ledger_entries": ledger,
		"journal_entries": journal,
		"market_trade_entries": trades,
		"quote_history_entries": quotes,
		"order_views": orders,
		"journal_descriptions": {},
		"source_quality": {
			"ledger_entries": {"status": "complete", "count": 300},
			"journal_entries": {"status": "complete", "count": 640},
			"market_trade_entries": {"status": "complete", "count": 200},
			"quote_history_entries": {"status": "complete", "count": 512},
		},
	}


func _build_empty_snapshot() -> Dictionary:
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


func _build_max_snapshot_for_day(day_index: int) -> Dictionary:
	var snapshot := _build_max_snapshot().duplicate(true)
	for key in ["ledger_entries", "journal_entries", "market_trade_entries"]:
		for entry in snapshot[key]:
			entry["day_index"] = day_index
	for entry in snapshot.order_views:
		entry["deadline_day"] = day_index + 3
		entry["days_left"] = 3
	var quotes: Array = []
	for i in range(256):
		var item_id := "crop_%d" % i
		var previous_day := maxi(0, day_index - 1)
		quotes.append({"day_index": previous_day, "item_id": item_id, "side": "sell", "unit": 20, "world_minutes": previous_day * 1440 + 100})
		quotes.append({"day_index": day_index, "item_id": item_id, "side": "sell", "unit": 21, "world_minutes": day_index * 1440 + 200})
	snapshot["quote_history_entries"] = quotes
	return snapshot


func _run_max_volume_catchup(days: int, batch_size: int = 16) -> Dictionary:
	var scheduler = StagedScheduler.new()
	var persisted := {"count": 0}
	var provider := func(day_index: int) -> Dictionary:
		return {"ok": true, "snapshots": _build_max_snapshot_for_day(day_index)}
	var persist := func(_payload: Dictionary) -> bool:
		persisted.count += 1
		return true
	var queued := scheduler.enqueue_day_settled(days, days * 1440, provider, persist)
	if not bool(queued.get("ok", false)):
		return {"ok": false, "reason": "enqueue_failed"}
	var started := Time.get_ticks_usec()
	var max_step_usec := 0
	var steps := 0
	var max_items_seen := 0
	var stage_max: Dictionary = {}
	while scheduler.has_pending_work() and steps < 100000:
		var result: Dictionary = scheduler.process_one_step(batch_size)
		var status: Dictionary = scheduler.get_status()
		var step_usec := int(status.get("last_step_usec", 0))
		var stage_name := String(status.get("last_step_stage", "unknown"))
		max_step_usec = maxi(max_step_usec, step_usec)
		stage_max[stage_name] = maxi(int(stage_max.get(stage_name, 0)), step_usec)
		max_items_seen = maxi(max_items_seen, int(status.get("max_items_seen", 0)))
		steps += 1
		if not bool(result.get("ok", false)):
			return {"ok": false, "reason": String(result.get("reason", "step_failed")), "steps": steps}
	var total_us := Time.get_ticks_usec() - started
	var history := scheduler.get_history()
	var completed: bool = not scheduler.has_pending_work() and scheduler.get_last_generated_day_index() == days - 1 and persisted.count == days
	return {
		"ok": completed,
		"total_us": total_us,
		"max_step_usec": max_step_usec,
		"steps": steps,
		"max_items_seen": max_items_seen,
		"stage_max": stage_max,
		"persisted": persisted.count,
		"history_count": history.size(),
		"newest_day": int(history[0].get("day_index", -1)) if not history.is_empty() else -1,
		"oldest_day": int(history[history.size() - 1].get("day_index", -1)) if not history.is_empty() else -1,
	}
