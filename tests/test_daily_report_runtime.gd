extends SceneTree

const RuntimeManager = preload("res://scripts/daily_report/daily_report_manager.gd")
const Processor = preload("res://scripts/daily_report/daily_report_staged_processor_draft.gd")

var passed := 0
var failed := 0


func _initialize() -> void:
	_test_snapshot_filters_to_own_day_and_quote_baseline()
	_test_snapshot_copies_orders_and_descriptions()
	_test_snapshot_to_staged_report_pipeline()
	_test_legacy_restore_does_not_fabricate_history()
	print("[daily-report-runtime] PASS %d / FAIL %d" % [passed, failed])
	quit(1 if failed > 0 else 0)


func _test_snapshot_filters_to_own_day_and_quote_baseline() -> void:
	var sources := _source_fixture()
	var result: Dictionary = RuntimeManager.build_snapshot(4, sources)
	_check("snapshot build succeeds", bool(result.get("ok", false)))
	var snapshot: Dictionary = result.get("snapshots", {})
	_check("ledger keeps only report day", snapshot.get("ledger_entries", []).size() == 2)
	_check("journal keeps only report day", snapshot.get("journal_entries", []).size() == 1)
	_check("market trades keep only report day", snapshot.get("market_trade_entries", []).size() == 1)
	_check("quotes keep previous and report day", snapshot.get("quote_history_entries", []).size() == 3)
	_check("order snapshot preserved", snapshot.get("order_views", []).size() == 1)


func _test_snapshot_copies_orders_and_descriptions() -> void:
	var sources := _source_fixture()
	var result: Dictionary = RuntimeManager.build_snapshot(4, sources)
	var snapshot: Dictionary = result.snapshots
	sources.order_views[0].title = "mutated after capture"
	sources.journal_descriptions.harvest_1 = "mutated after capture"
	_check("order snapshot is immutable copy", snapshot.order_views[0].title == "Order A")
	_check("journal descriptions are copied", snapshot.journal_descriptions.harvest_1 == "昨日收获小麦 ×3")
	_check("source quality is copied", snapshot.source_quality.ledger_entries.status == "complete")


func _test_snapshot_to_staged_report_pipeline() -> void:
	var result: Dictionary = RuntimeManager.build_snapshot(4, _source_fixture())
	var snapshots: Dictionary = result.snapshots
	var processor = Processor.new()
	var persisted: Array = []
	var persist := func(payload: Dictionary) -> bool:
		persisted.append(payload.duplicate(true))
		return true
	var started: Dictionary = processor.begin(4, 7000, snapshots, [], persist)
	_check("staged processor accepts captured snapshot", bool(started.get("ok", false)))
	var guard := 0
	while processor.is_busy() and guard < 100:
		processor.process_one_step(16)
		guard += 1
	var report: Dictionary = processor.get_report()
	_check("staged report completes", not report.is_empty())
	_check("one atomic payload persisted", persisted.size() == 1)
	var summary: Dictionary = report.get("summary", {})
	_check("cash income comes from ledger", int(summary.get("income_alf", -1)) == 100)
	_check("cash expense comes from ledger", int(summary.get("expense_alf", -1)) == 40)
	_check("harvest quantity is accurate", int(summary.get("harvest_quantity", -1)) == 3)
	_check("stall sales quantity is accurate", int(summary.get("stall_sold_quantity", -1)) == 2)
	var sections: Dictionary = report.get("sections", {})
	_check("historical order snapshot survives pipeline", sections.get("orders_at_generation", []).size() == 1)
	_check("market quote comparison survives pipeline", sections.get("market_changes", []).size() == 1)
	if sections.get("market_changes", []).size() == 1:
		var quote_change: Dictionary = sections.market_changes[0]
		_check("market quote comparison does not mix shops", int(quote_change.get("previous_unit", -1)) == 10 and int(quote_change.get("current_unit", -1)) == 12 and String(quote_change.get("shop_id", "")) == "seed_shop")
		_check("market quote comparison preserves shop label", String(quote_change.get("shop_name", "")) == "Seed Shop")
	_check("journal description appears in report", report.get("highlights", []).size() == 1 and report.highlights[0].display_text == "昨日收获小麦 ×3")


func _test_legacy_restore_does_not_fabricate_history() -> void:
	var manager = RuntimeManager.new()
	var restored: Dictionary = manager.restore({}, 12)
	_check("legacy save restores safely", bool(restored.get("ok", false)))
	var payload: Dictionary = manager.serialize()
	_check("legacy save advances watermark without fake reports", int(payload.get("last_generated_day_index", -1)) == 11 and payload.get("reports", []).is_empty())
	_check("legacy restore leaves no fake pending jobs", payload.get("pending_jobs", []).is_empty())
	manager.free()

	var pending_manager = RuntimeManager.new()
	var pending_payload := {
		"storage_version": 1,
		"last_generated_day_index": -1,
		"reports": [],
		"pending_jobs": [{
			"day_index": 0,
			"generated_at_world_minutes": 1440,
			"snapshots": _source_fixture(),
		}],
	}
	var pending_restore: Dictionary = pending_manager.restore(pending_payload, 1)
	var pending_encoded: Dictionary = pending_manager.serialize()
	_check("restore does not discard first pending report", bool(pending_restore.get("ok", false)) and int(pending_encoded.get("last_generated_day_index", -1)) == -1 and pending_encoded.get("pending_jobs", []).size() == 1)
	pending_manager.free()


func _source_fixture() -> Dictionary:
	return {
		"ledger_entries": [
			{"day_index": 3, "delta_alf": 999, "tx_id": "old"},
			{"day_index": 4, "delta_alf": 100, "tx_id": "income", "reason": "sale"},
			{"day_index": 4, "delta_alf": -40, "tx_id": "expense", "reason": "seed"},
		],
		"journal_entries": [
			{"day_index": 4, "event_type": "harvest", "journal_event_id": "harvest_1",
				"summary_key": "harvest_first", "source_id": "wheat", "count_total": 3,
				"payload": {"count": 3}},
			{"day_index": 3, "event_type": "plant", "journal_event_id": "plant_1",
				"summary_key": "plant_first", "source_id": "wheat", "payload": {}},
		],
		"market_trade_entries": [
			{"day_index": 4, "kind": "stall", "item": "wheat", "count": 2, "money_delta": 70, "trade_id": "stall_1"},
			{"day_index": 3, "kind": "stall", "item": "carrot", "count": 5, "money_delta": 50},
		],
		"quote_history_entries": [
			{"day_index": 3, "item_id": "wheat", "shop_id": "seed_shop", "shop_name": "Seed Shop", "side": "sell", "unit": 10, "world_minutes": 5000},
			{"day_index": 3, "item_id": "wheat", "shop_id": "grain_exchange", "shop_name": "Grain Exchange", "side": "sell", "unit": 99, "world_minutes": 5500},
			{"day_index": 4, "item_id": "wheat", "shop_id": "seed_shop", "shop_name": "Seed Shop", "side": "sell", "unit": 12, "world_minutes": 6500},
			{"day_index": 2, "item_id": "wheat", "shop_id": "seed_shop", "shop_name": "Seed Shop", "side": "sell", "unit": 8, "world_minutes": 3000},
		],
		"order_views": [
			{"id": "order_a", "title": "Order A", "status": "IN_PROGRESS", "delivered": 2,
				"need": 5, "remaining": 3, "deadline_day": 6, "days_left": 2},
		],
		"journal_descriptions": {"harvest_1": "昨日收获小麦 ×3"},
		"source_quality": {
			"ledger_entries": {"status": "complete", "count": 2, "warning": ""},
			"journal_entries": {"status": "complete", "count": 1, "warning": ""},
			"market_trade_entries": {"status": "complete", "count": 1, "warning": ""},
			"quote_history_entries": {"status": "complete", "count": 4, "warning": ""},
		},
	}


func _check(label: String, condition: bool) -> void:
	if condition:
		passed += 1
	else:
		failed += 1
		push_error("[daily-report-runtime] FAIL: " + label)
