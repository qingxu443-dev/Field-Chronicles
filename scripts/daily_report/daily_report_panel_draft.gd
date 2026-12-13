extends Control
## Daily Report Panel Draft
## 独立 UI 组件：只展示调用方传入的日报历史和当前订单快照。
## 不访问 Autoload，不修改日报历史，不负责存档或生成报告。

signal close_requested
signal report_selected(day_index: int)

const MAX_VISIBLE_REPORTS := 5

var _reports: Array = []
var _current_orders: Array = []
var _pending_count := 0
var _selected_day_index: int = -1
var _frame: PanelContainer
var _sidebar: VBoxContainer
var _sidebar_scroll: ScrollContainer
var _detail: VBoxContainer
var _detail_scroll: ScrollContainer
var _report_list: VBoxContainer
var _empty_label: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_shell()
	_render_all()


func set_reports(history: Array, current_orders: Array = []) -> void:
	_reports = _copy_dicts(history, MAX_VISIBLE_REPORTS)
	_current_orders = _copy_dicts(current_orders, 100)
	if not _has_day(_selected_day_index):
		_selected_day_index = int(_reports[0].get("day_index", -1)) if not _reports.is_empty() else -1
	_render_all()


func set_processing_status(status: Dictionary) -> void:
	_pending_count = maxi(0, int(status.get("pending_count", 0)))
	_render_all()


## 打开旧日报时调用：只刷新“当前订单”，不改写历史报告快照。
func refresh_current_orders(current_orders: Array) -> void:
	_current_orders = _copy_dicts(current_orders, 100)
	_render_detail()


func open() -> void:
	visible = true
	if _selected_day_index >= 0:
		report_selected.emit(_selected_day_index)


func close() -> void:
	visible = false
	close_requested.emit()


func select_report(day_index: int) -> bool:
	if not _has_day(day_index):
		return false
	_selected_day_index = day_index
	_render_all()
	report_selected.emit(day_index)
	return true


func selected_day_index() -> int:
	return _selected_day_index


func _build_shell() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0.035, 0.045, 0.04, 0.72)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	_frame = PanelContainer.new()
	_frame.anchor_left = 0.035
	_frame.anchor_top = 0.045
	_frame.anchor_right = 0.965
	_frame.anchor_bottom = 0.955
	_frame.offset_left = 0
	_frame.offset_top = 0
	_frame.offset_right = 0
	_frame.offset_bottom = 0
	_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_frame)

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 10)
	_frame.add_child(outer)

	var header := HBoxContainer.new()
	outer.add_child(header)
	var heading := Label.new()
	heading.text = "农场日志 · 每日报表"
	heading.add_theme_font_size_override("font_size", 22)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(heading)
	var close_button := Button.new()
	close_button.text = "关闭"
	close_button.pressed.connect(close)
	header.add_child(close_button)

	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 12)
	outer.add_child(split)

	var side_panel := PanelContainer.new()
	side_panel.custom_minimum_size = Vector2(160, 0)
	side_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(side_panel)
	_sidebar_scroll = ScrollContainer.new()
	_sidebar_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_sidebar_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sidebar_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side_panel.add_child(_sidebar_scroll)
	_sidebar = VBoxContainer.new()
	_sidebar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sidebar.add_theme_constant_override("separation", 6)
	_sidebar_scroll.add_child(_sidebar)

	var detail_panel := PanelContainer.new()
	detail_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(detail_panel)
	_detail_scroll = ScrollContainer.new()
	_detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_detail_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail_panel.add_child(_detail_scroll)
	_detail = VBoxContainer.new()
	_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail.add_theme_constant_override("separation", 10)
	_detail_scroll.add_child(_detail)


func _render_all() -> void:
	if _sidebar == null or _detail == null:
		return
	_render_sidebar()
	_render_detail()


func _render_sidebar() -> void:
	for child in _sidebar.get_children():
		child.queue_free()
	var title := Label.new()
	title.text = "最近五天"
	title.add_theme_font_size_override("font_size", 17)
	_sidebar.add_child(title)
	if _reports.is_empty():
		var empty := Label.new()
		empty.text = "日报正在整理中，完成后会自动出现在这里。" if _pending_count > 0 else "还没有日报。\n跨过一天后，这里会出现第一份报告。"
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_sidebar.add_child(empty)
		return
	for report in _reports:
		var day := int(report.get("day_index", -1))
		var read_mark := "已读" if bool(report.get("is_read", false)) else "未读 · 新"
		var button := Button.new()
		button.text = "第 %d 日\n%s" % [day + 1, read_mark]
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.custom_minimum_size = Vector2(0, 58)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.toggle_mode = true
		button.button_pressed = day == _selected_day_index
		button.pressed.connect(select_report.bind(day))
		_sidebar.add_child(button)


func _render_detail() -> void:
	if _detail == null:
		return
	for child in _detail.get_children():
		child.queue_free()
	var report := _get_report(_selected_day_index)
	if report.is_empty():
		var empty := Label.new()
		empty.text = "日报正在整理中，稍后即可查看。" if _pending_count > 0 else "选择左侧的一份日报查看详情。"
		empty.add_theme_font_size_override("font_size", 18)
		_detail.add_child(empty)
		return

	var heading := Label.new()
	heading.text = "第 %d 日 · 昨日农场报告" % (int(report.get("day_index", 0)) + 1)
	heading.add_theme_font_size_override("font_size", 22)
	_detail.add_child(heading)

	var summary: Dictionary = report.get("summary", {}) if report.get("summary", {}) is Dictionary else {}
	var stats := GridContainer.new()
	stats.columns = 2
	stats.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stats.add_theme_constant_override("h_separation", 8)
	stats.add_theme_constant_override("v_separation", 8)
	_detail.add_child(stats)
	_add_stat(stats, "实际收入", _money(int(summary.get("income_alf", 0))))
	_add_stat(stats, "实际支出", _money(int(summary.get("expense_alf", 0))))
	_add_stat(stats, "净现金流", _money(int(summary.get("net_alf", 0))))
	_add_stat(stats, "昨日收获", "%d 份" % int(summary.get("harvest_quantity", 0)))
	_add_stat(stats, "摊位售出", "%d 份" % int(summary.get("stall_sold_quantity", 0)))

	var sections: Dictionary = report.get("sections", {}) if report.get("sections", {}) is Dictionary else {}
	_add_section("生成时订单快照", _generation_order_lines(sections.get("orders_at_generation", [])))
	_add_section("当前订单提醒", _current_order_lines())
	_add_section("昨日收获", _harvest_lines(sections.get("harvests", [])))
	_add_section("市场报价变化", _market_lines(sections.get("market_changes", [])))
	_add_section("摊位销售", _stall_lines(sections.get("stall_sales", [])))
	_add_section("农场事件", _event_lines(report.get("highlights", [])))
	_add_section("昨日交易记录", _transaction_lines(sections.get("transactions", [])))
	_add_section("数据完整性", _data_quality_lines(report.get("data_quality", {})))


func _add_stat(parent: GridContainer, label_text: String, value_text: String) -> void:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(card)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 2)
	card.add_child(column)
	var label := Label.new()
	label.text = label_text
	label.add_theme_font_size_override("font_size", 13)
	column.add_child(label)
	var value := Label.new()
	value.text = value_text
	value.add_theme_font_size_override("font_size", 18)
	column.add_child(value)


func _add_section(section_title: String, lines: Array) -> void:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 4)
	panel.add_child(column)
	var heading := Label.new()
	heading.text = section_title
	heading.add_theme_font_size_override("font_size", 16)
	column.add_child(heading)
	if lines.is_empty():
		var none := Label.new()
		none.text = "暂无记录"
		none.modulate = Color(0.68, 0.68, 0.68)
		column.add_child(none)
		return
	for line in lines:
		var label := Label.new()
		label.text = String(line)
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		column.add_child(label)


func _generation_order_lines(raw: Variant) -> Array:
	var out: Array = []
	if not raw is Array:
		return out
	for order in raw:
		var status := String(order.get("status", ""))
		if status != "ACCEPTED" and status != "IN_PROGRESS":
			continue
		var days_left := int(order.get("days_left", -1))
		var time_text := "今日到期" if days_left == 0 else ("剩余 %d 天" % days_left if days_left > 0 else "已过期")
		out.append("%s · %d/%d · %s" % [
			String(order.get("title", order.get("order_id", "未命名订单"))),
			int(order.get("delivered", 0)),
			int(order.get("need", 0)),
			time_text,
		])
	return out


func _current_order_lines() -> Array:
	var out: Array = []
	for order in _current_orders:
		var status := String(order.get("status", ""))
		if status != "ACCEPTED" and status != "IN_PROGRESS":
			continue
		var days_left := int(order.get("days_left", -1))
		var time_text := "今日到期" if days_left == 0 else ("剩余 %d 天" % days_left if days_left > 0 else "已过期")
		out.append("%s · %d/%d · %s" % [
			String(order.get("title", order.get("id", "未命名订单"))),
			int(order.get("delivered", 0)),
			int(order.get("need", 0)),
			time_text,
		])
	return out


func _harvest_lines(raw: Variant) -> Array:
	var out: Array = []
	if not raw is Array:
		return out
	for entry in raw:
		out.append("%s ×%d" % [String(entry.get("item_id", "未知作物")), int(entry.get("quantity", 0))])
	return out


func _market_lines(raw: Variant) -> Array:
	var out: Array = []
	if not raw is Array:
		return out
	for entry in raw:
		var direction := "上涨" if int(entry.get("change", 0)) > 0 else "下跌"
		var shop_name := String(entry.get("shop_name", ""))
		var item_label := String(entry.get("item_id", "未知商品"))
		if shop_name != "":
			item_label = "%s · %s" % [shop_name, item_label]
		out.append("%s：%d → %d（%s）" % [
			item_label,
			int(entry.get("previous_unit", 0)),
			int(entry.get("current_unit", 0)),
			direction,
		])
	return out


func _stall_lines(raw: Variant) -> Array:
	var out: Array = []
	if not raw is Array:
		return out
	for entry in raw:
		out.append("%s ×%d · 收入 %s" % [
			String(entry.get("item_id", "未知商品")),
			int(entry.get("quantity", 0)),
			_money(int(entry.get("money_delta", 0))),
		])
	return out


func _event_lines(raw: Variant) -> Array:
	var out: Array = []
	if not raw is Array:
		return out
	for entry in raw:
		var display := String(entry.get("display_text", ""))
		if display == "":
			display = String(entry.get("message_key", "农场事件"))
		out.append(display)
	return out


func _transaction_lines(raw: Variant) -> Array:
	var out: Array = []
	if not raw is Array:
		return out
	for entry in raw:
		var delta := int(entry.get("delta_alf", 0))
		var sign := "+" if delta >= 0 else "-"
		out.append("%s · %s%s" % [String(entry.get("reason", "交易")), sign, _money(absi(delta))])
	return out


func _data_quality_lines(raw: Variant) -> Array:
	if not raw is Dictionary:
		return ["数据来源完整性未知，请谨慎参考本日报。"]
	var quality: Dictionary = raw
	if String(quality.get("status", "unknown")) == "complete":
		return ["所有已登记的数据来源均完整。"]
	var source_names := {
		"ledger_entries": "资金流水",
		"journal_entries": "农场日记",
		"market_trade_entries": "市场交易记录",
		"quote_history_entries": "市场报价历史",
	}
	var out: Array = []
	var sources: Dictionary = quality.get("sources", {}) if quality.get("sources", {}) is Dictionary else {}
	for key in sources:
		var source: Dictionary = sources[key] if sources[key] is Dictionary else {}
		if String(source.get("status", "unknown")) == "complete":
			continue
		var label := String(source_names.get(key, key))
		var warning := String(source.get("warning", ""))
		if warning == "":
			warning = "%s完整性未知或存在缺失。" % label
		out.append(warning)
	var warnings: Array = quality.get("warnings", []) if quality.get("warnings", []) is Array else []
	for warning in warnings:
		if not out.has(String(warning)):
			out.append(String(warning))
	if out.is_empty():
		out.append("部分数据来源完整性未知，可能存在缺失。")
	return out


func _money(amount: int) -> String:
	var sign := "-" if amount < 0 else ""
	var value := absi(amount)
	var crowns := int(value / 100)
	var leaves := value % 100
	if crowns > 0 and leaves > 0:
		return "%s%d 榆冠 %02d 榆叶" % [sign, crowns, leaves]
	if crowns > 0:
		return "%s%d 榆冠" % [sign, crowns]
	return "%s%d 榆叶" % [sign, leaves]


func _copy_dicts(raw: Array, limit: int) -> Array:
	var out: Array = []
	for value in raw:
		if value is Dictionary:
			out.append((value as Dictionary).duplicate(true))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("day_index", -1)) > int(b.get("day_index", -1))
	)
	if out.size() > limit:
		out.resize(limit)
	return out


func _get_report(day_index: int) -> Dictionary:
	for report in _reports:
		if int(report.get("day_index", -1)) == day_index:
			return report
	return {}


func _has_day(day_index: int) -> bool:
	return not _get_report(day_index).is_empty()
