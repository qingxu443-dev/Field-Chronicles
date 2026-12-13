extends SceneTree
## 独立测试：godot --headless --path . --script res://tests/test_daily_report_builder.gd

const Builder = preload("res://scripts/daily_report/daily_report_builder_draft.gd")

var passed := 0
var failed := 0


func _initialize() -> void:
	_test_financial_totals_use_actual_ledger_deltas()
	_test_day_filtering()
	_test_sections_are_snapshots()
	_test_order_snapshot_is_preserved()
	_test_highlights_are_real_deduped_and_limited()
	_test_invalid_inputs_rejected()
	print("[daily-report-builder] PASS %d / FAIL %d" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, condition: bool) -> void:
	if condition:
		passed += 1
		print("[PASS] ", label)
	else:
		failed += 1
		printerr("[FAIL] ", label)


func _source() -> Dictionary:
	return {
		"transactions": [
			{"day_index": 4, "delta_alf": 120, "category": "stall_sale"},
			{"day_index": 4, "delta_alf": -35, "category": "seed_purchase"},
			{"day_index": 3, "delta_alf": 999, "category": "old_day"},
		],
		"harvests": [
			{"day_index": 4, "item_id": "tomato", "quantity": 6},
			{"day_index": 4, "item_id": "corn", "quantity": 2},
			{"day_index": 3, "item_id": "potato", "quantity": 100},
		],
		"stall_sales": [
			{"day_index": 4, "item_id": "tomato", "quantity": 3},
			{"day_index": 3, "item_id": "corn", "quantity": 90},
		],
		"market_changes": [{"day_index": 4, "item_id": "tomato", "previous_unit": 10, "current_unit": 12}],
		"orders": [{"order_id": "order_a", "status": "IN_PROGRESS", "delivered": 2}],
		"data_quality": {"status": "complete", "sources": {}, "warnings": []},
		"events": [
			{"day_index": 4, "event_id": "e1", "message_key": "report.harvest_first", "priority": 5, "params": {"item": "tomato"}},
			{"day_index": 4, "event_id": "e1", "message_key": "report.duplicate", "priority": 99},
			{"day_index": 4, "event_id": "e2", "message_key": "report.order_progress", "display_text": "交付订单：河湾磨坊", "priority": 8},
			{"day_index": 4, "event_id": "e3", "message_key": "report.weather", "priority": 2},
			{"day_index": 4, "event_id": "e4", "message_key": "report.market", "priority": 1},
			{"day_index": 3, "event_id": "old", "message_key": "report.old", "priority": 100},
		],
	}


func _test_financial_totals_use_actual_ledger_deltas() -> void:
	var result := Builder.build_report(4, 6000, _source())
	var report: Dictionary = result.report
	_check("build succeeds", bool(result.ok))
	_check("income uses positive completed ledger delta", int(report.summary.income_alf) == 120)
	_check("expense uses absolute negative ledger delta", int(report.summary.expense_alf) == 35)
	_check("net cash flow is income minus expense", int(report.summary.net_alf) == 85)


func _test_day_filtering() -> void:
	var result := Builder.build_report(4, 6000, _source())
	_check("harvest only includes requested game day", int(result.report.sections.harvests.size()) == 2)
	_check("harvest total excludes other days", int(result.report.summary.harvest_quantity) == 8)
	_check("stall sales only include requested day", int(result.report.summary.stall_sold_quantity) == 3)
	_check("market changes only include requested day", int(result.report.sections.market_changes.size()) == 1)
	_check("events only include requested day", int(result.report.sections.events.size()) == 5)


func _test_sections_are_snapshots() -> void:
	var source := _source()
	var result := Builder.build_report(4, 6000, source)
	source.harvests[0].quantity = 999
	_check("source mutation cannot rewrite report snapshot", int(result.report.sections.harvests[0].quantity) == 6)


func _test_order_snapshot_is_preserved() -> void:
	var source := _source()
	var result := Builder.build_report(4, 6000, source)
	source.orders[0].status = "COMPLETED"
	_check("order state copied at report generation", String(result.report.sections.orders_at_generation[0].status) == "IN_PROGRESS")


func _test_highlights_are_real_deduped_and_limited() -> void:
	var result := Builder.build_report(4, 6000, _source())
	var highlights: Array = result.report.highlights
	_check("highlights limited to three", highlights.size() == 3)
	_check("duplicate event ids removed", highlights.filter(func(h): return String(h.event_id) == "e1").size() == 1)
	_check("highest priority highlight selected", String(highlights[0].event_id) == "e2")
	_check("highlight preserves readable journal description", String(highlights[0].display_text) == "交付订单：河湾磨坊")
	_check("highlight keeps source event id", String(highlights[0].event_id) == "e2")


func _test_invalid_inputs_rejected() -> void:
	var negative_day := Builder.build_report(-1, 100, {})
	var negative_time := Builder.build_report(1, -1, {})
	var missing_source := Builder.build_report(1, 100, {})
	var missing_quality_source := _source()
	missing_quality_source.erase("data_quality")
	var invalid_array := Builder.build_report(1, 100, {"transactions": "not_array"})
	var incomplete_transaction := Builder.build_report(1, 100, {
		"transactions": [{"day_index": 1, "category": "sale"}],
	})
	var invalid_entry := Builder.build_report(1, 100, {
		"harvests": ["not_a_dictionary"],
	})
	_check("negative day index rejected", not bool(negative_day.ok))
	_check("negative generated time rejected", not bool(negative_time.ok))
	_check("missing source sections are not mistaken for zero activity", not bool(missing_source.ok))
	_check("missing source quality metadata rejected", not bool(Builder.build_report(4, 6000, missing_quality_source).ok))
	_check("invalid source collection rejected", not bool(invalid_array.ok))
	_check("transaction without ledger delta rejected", not bool(incomplete_transaction.ok))
	_check("non-dictionary source entry rejected", not bool(invalid_entry.ok))
