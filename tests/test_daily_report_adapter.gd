extends SceneTree
## 独立测试：godot --headless --path . --script res://tests/test_daily_report_adapter.gd

const Adapter = preload("res://scripts/daily_report/daily_report_source_adapter_draft.gd")
const Builder = preload("res://scripts/daily_report/daily_report_builder_draft.gd")

var passed := 0
var failed := 0


func _initialize() -> void:
	_test_existing_ledger_mapping()
	_test_journal_harvest_and_event_mapping()
	_test_stall_trade_mapping()
	_test_market_quote_comparison()
	_test_order_snapshot_mapping()
	_test_bad_snapshot_rejected()
	_test_adapter_output_builds_report()
	print("[daily-report-adapter] PASS %d / FAIL %d" % [passed, failed])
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
		"ledger_entries": [
			{"ledger_id": "led_1", "day_index": 8, "delta_alf": 130, "tx_id": "tx_sale", "reason": "stall_sale"},
			{"ledger_id": "led_2", "day_index": 8, "delta_alf": -20, "tx_id": "tx_seed", "reason": "seed_purchase"},
			{"ledger_id": "led_3", "day_index": 7, "delta_alf": 500, "tx_id": "old", "reason": "old"},
		],
		"journal_descriptions": {"j_1": "第一次收获番茄 ×4", "8|harvest|corn": "收获玉米 ×6"},
		"journal_entries": [
			{"journal_event_id": "j_1", "event_type": "harvest", "day_index": 8, "source_id": "tomato", "summary_key": "harvest", "payload": {"count": 4}, "count": 1},
			{"journal_event_id": "j_agg", "daily_key": "8|harvest|corn", "event_type": "harvest", "day_index": 8, "source_id": "corn", "summary_key": "harvest", "payload": {"count": 2}, "count": 1, "count_total": 6},
			{"journal_event_id": "j_2", "event_type": "order", "day_index": 8, "source_id": "order_wheat", "summary_key": "order_done", "payload": {"a": "River Mill"}, "count": 1},
			{"journal_event_id": "j_old", "event_type": "harvest", "day_index": 7, "source_id": "potato", "summary_key": "harvest", "payload": {"count": 99}, "count": 1},
		],
		"market_trade_entries": [
			{"trade_id": "tr_1", "kind": "stall", "day_index": 8, "item": "tomato", "count": 3, "money_delta": 90, "quote": {"unit": 30}},
			{"trade_id": "tr_2", "kind": "shop", "day_index": 8, "item": "corn", "count": 5, "money_delta": -25, "quote": {"unit": 5}},
		],
		"quote_history_entries": [
			{"item_id": "tomato", "day_index": 7, "world_minutes": 10000, "unit": 10, "side": "sell"},
			{"item_id": "tomato", "day_index": 8, "world_minutes": 11000, "unit": 12, "side": "sell"},
			{"item_id": "tomato", "day_index": 8, "world_minutes": 11200, "unit": 11, "side": "sell"},
			{"item_id": "corn", "day_index": 8, "world_minutes": 11200, "unit": 8, "side": "sell"},
		],
		"order_views": [
			{"id": "order_wheat", "title": "River Mill", "status": "IN_PROGRESS", "delivered": 4, "need": 10, "remaining": 6, "deadline_day": 10, "days_left": 2, "reward_paid": 60},
		],
		"source_quality": {
			"ledger_entries": {"status": "complete", "count": 3},
			"journal_entries": {"status": "complete", "count": 4},
			"market_trade_entries": {"status": "complete", "count": 2},
			"quote_history_entries": {"status": "complete", "count": 4},
		},
	}


func _test_existing_ledger_mapping() -> void:
	var result := Adapter.adapt(8, _snapshots())
	var tx: Array = result.source.transactions
	_check("ledger rows are mapped", tx.size() == 3)
	_check("ledger delta is preserved", int(tx[0].delta_alf) == 130)
	_check("ledger transaction reason is preserved", String(tx[0].reason) == "stall_sale")


func _test_journal_harvest_and_event_mapping() -> void:
	var result := Adapter.adapt(8, _snapshots())
	var harvests: Array = result.source.harvests
	var events: Array = result.source.events
	_check("harvest events mapped", harvests.size() == 2)
	_check("daily aggregate harvest quantity preserved", int(harvests[1].quantity) == 6)
	_check("journal event key preserved", String(events[0].message_key) == "harvest")
	_check("important events have higher priority", int(events[0].priority) > int(events[1].priority))
	_check("daily aggregate is not mistaken for important single event", int(events[1].priority) == 10)
	_check("important journal description is carried into report", String(events[0].display_text) == "第一次收获番茄 ×4")
	_check("daily aggregate description uses daily key", String(events[1].display_text) == "收获玉米 ×6")


func _test_stall_trade_mapping() -> void:
	var result := Adapter.adapt(8, _snapshots())
	var sales: Array = result.source.stall_sales
	_check("only stall trades map to stall sales", sales.size() == 1)
	_check("stall quantity preserved", int(sales[0].quantity) == 3)
	_check("stall sale money preserved", int(sales[0].money_delta) == 90)


func _test_market_quote_comparison() -> void:
	var result := Adapter.adapt(8, _snapshots())
	var changes: Array = result.source.market_changes
	_check("price changes require previous-day quote", changes.size() == 1)
	_check("latest quote of the day is selected", int(changes[0].current_unit) == 11)
	_check("previous-day quote is comparison baseline", int(changes[0].previous_unit) == 10)
	_check("price direction is calculated", int(changes[0].change) == 1)


func _test_order_snapshot_mapping() -> void:
	var result := Adapter.adapt(8, _snapshots())
	var orders: Array = result.source.orders
	_check("active order view mapped", orders.size() == 1)
	_check("deadline day preserved", int(orders[0].deadline_day) == 10)
	_check("remaining days preserved", int(orders[0].days_left) == 2)


func _test_bad_snapshot_rejected() -> void:
	var bad := Adapter.adapt(8, {"ledger_entries": "not_array"})
	var missing := Adapter.adapt(8, {})
	var missing_quality := _snapshots()
	missing_quality.erase("source_quality")
	var invalid_quality := _snapshots()
	invalid_quality.source_quality.ledger_entries.status = "maybe"
	_check("invalid snapshot collection rejected", not bool(bad.ok))
	_check("missing snapshot collections are not mistaken for zero activity", not bool(missing.ok))
	_check("missing source quality metadata rejected", not bool(Adapter.adapt(8, missing_quality).ok))
	_check("invalid source quality status rejected", not bool(Adapter.adapt(8, invalid_quality).ok))


func _test_adapter_output_builds_report() -> void:
	var adapted := Adapter.adapt(8, _snapshots())
	var built := Builder.build_report(8, 12000, adapted.source)
	_check("adapted data is accepted by report builder", bool(built.ok))
	_check("complete source metadata stays complete", String(built.report.data_quality.status) == "complete")
	_check("report cash flow uses ledger only", int(built.report.summary.net_alf) == 110)
	var partial_snapshots := _snapshots()
	partial_snapshots.source_quality.market_trade_entries = {"status": "partial", "count": 200, "warning": "市场交易日志达到容量上限，较早记录可能缺失。"}
	var partial_adapted := Adapter.adapt(8, partial_snapshots)
	var partial_report := Builder.build_report(8, 12000, partial_adapted.source)
	_check("capacity-limited source marks report partial", String(partial_report.report.data_quality.status) == "partial")
	_check("capacity warning is preserved", partial_report.report.data_quality.warnings.size() == 1)
	_check("report contains mapped harvest quantity", int(built.report.summary.harvest_quantity) == 10)
	_check("report contains mapped stall sales quantity", int(built.report.summary.stall_sold_quantity) == 3)
