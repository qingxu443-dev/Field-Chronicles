extends SceneTree
## 独立 UI 组件测试：godot --headless --path . --script res://tests/test_daily_report_panel.gd

const PanelScript = preload("res://scripts/daily_report/daily_report_panel.gd")

var passed := 0
var failed := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var panel = PanelScript.new()
	root.add_child(panel)
	await process_frame
	_test_empty_state(panel)
	_test_history_limit_and_sort(panel)
	_test_selection_and_refresh(panel)
	_test_current_orders_are_live_separate_data(panel)
	_test_currency_format(panel)
	_test_event_text_and_mobile_scroll(panel)
	await _test_mobile_touch_layout(panel)
	_test_item_names_and_flat_market(panel)
	_test_transaction_signs(panel)
	_test_data_quality_warning(panel)
	await _test_processing_state(panel)
	_test_generation_order_snapshot(panel)
	panel.queue_free()
	print("[daily-report-panel] PASS %d / FAIL %d" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, condition: bool) -> void:
	if condition:
		passed += 1
		print("[PASS] ", label)
	else:
		failed += 1
		printerr("[FAIL] ", label)


func _sample_report(day: int, read: bool = false) -> Dictionary:
	return {
		"day_index": day,
		"is_read": read,
		"summary": {"income_alf": 120, "expense_alf": 30, "net_alf": 90, "harvest_quantity": 8, "stall_sold_quantity": 3},
		"sections": {
			"transactions": [{"reason": "stall_sale", "delta_alf": 90}],
			"harvests": [{"item_id": "tomato", "quantity": 8}],
			"market_changes": [{"item_id": "tomato", "previous_unit": 10, "current_unit": 12, "change": 2}],
			"stall_sales": [{"item_id": "tomato", "quantity": 3, "money_delta": 90}],
		},
		"highlights": [{"message_key": "harvest_first", "display_text": "首次收获番茄"}],
		"data_quality": {"status": "complete", "sources": {}, "warnings": []},
	}


func _test_empty_state(panel: Control) -> void:
	panel.set_reports([])
	_check("empty report list does not crash", panel.selected_day_index() == -1)
	_check("panel can open and close", true)
	panel.open()
	_check("open makes panel visible", panel.visible)
	panel.close()
	_check("close hides panel", not panel.visible)


func _test_history_limit_and_sort(panel: Control) -> void:
	var history: Array = []
	for day in range(7):
		history.append(_sample_report(day, day % 2 == 0))
	panel.set_reports(history)
	_check("history limited to five visible reports", panel._reports.size() == 5)
	_check("newest report selected by default", panel.selected_day_index() == 6)
	_check("history sorted newest first", int(panel._reports[0].day_index) == 6)


func _test_selection_and_refresh(panel: Control) -> void:
	_check("older report can be selected", panel.select_report(4))
	_check("selected report index updates", panel.selected_day_index() == 4)
	_check("missing report selection rejected", not panel.select_report(99))


func _test_current_orders_are_live_separate_data(panel: Control) -> void:
	panel.set_reports([_sample_report(6)], [
		{"id": "order_1", "title": "河湾磨坊", "status": "IN_PROGRESS", "delivered": 4, "need": 10, "days_left": 1},
	])
	_check("active order appears in current order data", panel._current_order_lines().size() == 1)
	panel.refresh_current_orders([
		{"id": "order_1", "title": "河湾磨坊", "status": "COMPLETED", "delivered": 10, "need": 10, "days_left": 0},
	])
	_check("current order panel refreshes without rewriting report", panel._current_order_lines().is_empty())
	_check("stored report summary remains unchanged", int(panel._get_report(6).summary.net_alf) == 90)


func _test_currency_format(panel: Control) -> void:
	_check("currency uses crowns and leaves consistently", panel._money(128) == "1 榆冠 28 榆叶")
	_check("whole crown omits zero leaves", panel._money(200) == "2 榆冠")
	_check("negative net cash flow keeps its minus sign", panel._money(-135) == "-1 榆冠 35 榆叶")


func _test_event_text_and_mobile_scroll(panel: Control) -> void:
	var lines: Array = panel._event_lines([
		{"message_key": "harvest_first", "display_text": "第一次收获番茄 ×4"},
		{"message_key": "research_done"},
	])
	_check("journal description is displayed as readable text", String(lines[0]) == "第一次收获番茄 ×4")
	_check("unknown event safely falls back to its message key", String(lines[1]) == "research_done")
	_check("report list has its own scroll container", panel._sidebar_scroll is ScrollContainer)
	_check("detail view has horizontal scrolling disabled", panel._detail_scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED)


func _test_mobile_touch_layout(panel: Control) -> void:
	_check("date selector uses horizontal scrolling on narrow screens", panel._sidebar_scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_AUTO)
	_check("date selector does not consume vertical report space", panel._sidebar_scroll.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED)
	_check("date selector is a horizontal row", panel._sidebar is HBoxContainer)
	panel.set_reports([_sample_report(6), _sample_report(5), _sample_report(4)])
	await process_frame
	var date_button: Button = panel._sidebar.get_child(0)
	_check("date buttons have at least 48 logical pixels of touch height", date_button.custom_minimum_size.y >= 72.0)
	_check("date buttons have a generous touch width", date_button.custom_minimum_size.x >= 120.0)
	var outer: VBoxContainer = panel._frame.get_child(0).get_child(0)
	var header: HBoxContainer = outer.get_child(0)
	var close_button: Button = header.get_child(1)
	_check("close button has a phone-friendly touch target", close_button.custom_minimum_size.x >= 100.0 and close_button.custom_minimum_size.y >= 56.0)
	_check("detail area keeps horizontal scrolling disabled", panel._detail_scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED)


func _test_item_names_and_flat_market(panel: Control) -> void:
	var display_name: String = String(panel._display_item_name("crop_tomato", "未知作物"))
	_check("item display resolves to a player-readable name", display_name != "" and display_name != "crop_tomato" and not display_name.begins_with("crop_"))
	var lines: Array = panel._market_lines([
		{"item_id": "crop_tomato", "previous_unit": 12, "current_unit": 12, "change": 0},
	])
	_check("unchanged market quote is labeled flat rather than down", lines.size() == 1 and String(lines[0]).contains("持平"))


func _test_data_quality_warning(panel: Control) -> void:
	var lines: Array = panel._data_quality_lines({
		"status": "partial",
		"sources": {
			"market_trade_entries": {"status": "partial", "count": 200, "warning": "市场交易日志达到容量上限，较早记录可能缺失。"},
		},
		"warnings": ["市场交易日志达到容量上限，较早记录可能缺失。"],
	})
	_check("capacity warning is visible in report data quality section", lines.size() == 1 and String(lines[0]).contains("较早记录可能缺失"))
	_check("unknown data quality never claims no missing data", String(panel._data_quality_lines({})[0]).contains("未知"))


func _test_transaction_signs(panel: Control) -> void:
	var lines: Array = panel._transaction_lines([
		{"reason": "stall_sale", "delta_alf": 128},
		{"reason": "seed_purchase", "delta_alf": -35},
		{"reason": "facility_power", "delta_alf": -12},
		{"reason": "", "delta_alf": 70},
	])
	_check("positive ledger transaction is displayed as income", String(lines[0]).contains("+1 榆冠 28 榆叶"))
	_check("negative ledger transaction is displayed as expense", String(lines[1]).contains("-35 榆叶"))
	_check("power cost uses a player-readable label", String(lines[2]).contains("加工电费") and not String(lines[2]).contains("facility"))
	_check("empty ledger reason falls back to a readable label", String(lines[3]).contains("其他收支"))


func _test_processing_state(panel: Control) -> void:
	panel.set_reports([])
	panel.set_processing_status({"pending_count": 2})
	await process_frame
	var found := false
	for child in panel._sidebar.get_children():
		if child is Label and String(child.text).contains("日报正在整理中"):
			found = true
	_check("empty report view explains pending generation", found and int(panel._pending_count) == 2)
	panel.set_processing_status({"pending_count": 1, "last_error": "persist_failed"})
	await process_frame
	found = false
	for child in panel._sidebar.get_children():
		if child is Label and String(child.text).contains("遇到问题"):
			found = true
	_check("failed report generation is explained to the player", found and int(panel._pending_count) == 1)
	panel.set_processing_status({"pending_count": 0})
	await process_frame
	found = false
	for child in panel._sidebar.get_children():
		if child is Label and String(child.text).contains("还没有日报"):
			found = true
	_check("empty report view returns to no-history state", found)


func _test_generation_order_snapshot(panel: Control) -> void:
	var report := _sample_report(6)
	report["sections"]["orders_at_generation"] = [
		{"title": "河湾磨坊", "status": "IN_PROGRESS", "delivered": 4, "need": 10, "days_left": 0},
	]
	panel.set_reports([report])
	var lines: Array = panel._generation_order_lines(panel._get_report(6).sections.orders_at_generation)
	_check("generation order snapshot preserves its saved deadline", lines.size() == 1 and String(lines[0]).contains("今日到期"))
	_check("generation order snapshot remains separate from live orders", panel._current_order_lines().is_empty())
