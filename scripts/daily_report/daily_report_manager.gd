extends Node
## 日报运行时协调器：在 day_settled 当刻冻结该日输入，随后逐帧生成并写入正式存档。
## 业务系统只读；跨日快进时每个日期都先留存自己的订单与数据快照，避免后续日期覆盖历史。

signal reports_changed
signal generation_error(reason: String)

const Processor = preload("res://scripts/daily_report/daily_report_staged_processor_draft.gd")
const Storage = preload("res://scripts/daily_report/daily_report_storage_draft.gd")

const LEDGER_LIMIT := 300
const JOURNAL_EVENT_LIMIT := 400
const JOURNAL_DAILY_LIMIT := 240
const MARKET_LOG_LIMIT := 200
const QUOTE_HISTORY_LIMIT := 512
const QUOTE_ITEM_HISTORY_LIMIT := 48
const PROCESS_BATCH_SIZE := 16

var _history: Array = []
var _last_generated_day_index := -1
## 每个条目都保存结算当刻的真实快照；生成中断后可从存档恢复并重新处理。
var _pending_jobs: Array = []
var _active_job: Dictionary = {}
var _processor = Processor.new()
var _retry_wait := 0.0
var _last_error := ""
var _error_notified := false


func _ready() -> void:
	var time_manager := _root_node("TimeManager")
	if time_manager != null and time_manager.has_signal("day_settled"):
		var callback := Callable(self, "_on_day_settled")
		if not time_manager.is_connected("day_settled", callback):
			time_manager.connect("day_settled", callback)


func _process(delta: float) -> void:
	if _pending_jobs.is_empty():
		return
	if _retry_wait > 0.0:
		_retry_wait = maxf(0.0, _retry_wait - delta)
		if _retry_wait > 0.0:
			return
		if _processor.is_busy():
			var retried: Dictionary = _processor.retry()
			if not bool(retried.get("ok", false)):
				_set_error(String(retried.get("reason", "retry_failed")))
				return
		else:
			_active_job.clear()

	if _active_job.is_empty():
		_active_job = (_pending_jobs[0] as Dictionary).duplicate(true)
		_processor = Processor.new()
		var started: Dictionary = _processor.begin(
			int(_active_job.get("day_index", -1)),
			int(_active_job.get("generated_at_world_minutes", -1)),
			_active_job.get("snapshots", {}),
			_history,
			Callable(self, "_persist_active_report")
		)
		if not bool(started.get("ok", false)):
			_set_error(String(started.get("reason", "processor_begin_failed")))
			return

	var step: Dictionary = _processor.process_one_step(PROCESS_BATCH_SIZE)
	if not bool(step.get("ok", false)):
		_set_error(String(step.get("reason", "report_processing_failed")))
		return
	if String(step.get("reason", "")) == "completed":
		_active_job.clear()
		_processor = Processor.new()
		_last_error = ""
		_error_notified = false
		reports_changed.emit()


func _on_day_settled(new_day_index: int) -> void:
	var game_manager := _root_node("GameManager")
	if game_manager == null or game_manager.get("world") == null or game_manager.get("player") == null:
		return
	if new_day_index <= 0:
		return
	var report_day_index := new_day_index - 1
	if report_day_index <= _last_generated_day_index or _has_pending_day(report_day_index):
		return
	var captured := _capture_snapshot(report_day_index)
	if not bool(captured.get("ok", false)):
		_set_error(String(captured.get("reason", "snapshot_capture_failed")))
		return
	var time_manager := _root_node("TimeManager")
	var generated_at := int(time_manager.call("get_world_minutes_total")) if time_manager.has_method("get_world_minutes_total") else int(time_manager.get("world_minutes_total"))
	_pending_jobs.append({
		"day_index": report_day_index,
		"generated_at_world_minutes": generated_at,
		"snapshots": captured.snapshots,
	})
	_pending_jobs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("day_index", -1)) < int(b.get("day_index", -1))
	)
	reports_changed.emit()
	# SaveManager 在 day_started 阶段已排入 call_deferred 自动存档；
	# day_settled 在同一调用栈中发出，因此 deferred 保存会包含本次冻结的 pending job。


func _capture_snapshot(report_day_index: int) -> Dictionary:
	var economy := _root_node("EconomyManager")
	var journal := _root_node("JournalManager")
	var market := _root_node("MarketManager")
	# ledger/log 是现有系统维护的有界只读数组；这里只传引用给 build_snapshot，
	# 由后者仅复制目标游戏日的记录，避免每次结算都深拷贝 300/200 条无关流水。
	var source_data := {
		"ledger_entries": economy.get("ledger") if economy != null and economy.get("ledger") is Array else [],
		"journal_entries": journal.call("timeline", {"day_index": report_day_index}) if journal != null and journal.has_method("timeline") else [],
		"market_trade_entries": market.get("log") if market != null and market.get("log") is Array else [],
		"quote_history_entries": _quote_entries(market, report_day_index),
		"order_views": _active_orders(market),
		"journal_descriptions": {},
		"source_quality": _source_quality(economy, journal, market),
	}
	if journal != null and journal.has_method("describe"):
		for entry in source_data.journal_entries:
			var event_id := String(entry.get("daily_key", entry.get("journal_event_id", "")))
			if event_id != "":
				source_data.journal_descriptions[event_id] = String(journal.call("describe", entry))
	return build_snapshot(report_day_index, source_data)


## 纯数据映射入口，供自动化测试使用；只保留目标日报日及其前一日所需的真实报价。
static func build_snapshot(report_day_index: int, source_data: Dictionary) -> Dictionary:
	if report_day_index < 0:
		return {"ok": false, "reason": "invalid_report_day"}
	var snapshots := {
		"ledger_entries": _entries_for_days(source_data.get("ledger_entries", []), [report_day_index]),
		"journal_entries": _entries_for_days(source_data.get("journal_entries", []), [report_day_index]),
		"market_trade_entries": _entries_for_days(source_data.get("market_trade_entries", []), [report_day_index]),
		"quote_history_entries": _entries_for_days(source_data.get("quote_history_entries", []), [report_day_index - 1, report_day_index]),
		"order_views": _copy_dicts(source_data.get("order_views", [])),
		"journal_descriptions": source_data.get("journal_descriptions", {}).duplicate(true) if source_data.get("journal_descriptions", {}) is Dictionary else {},
		"source_quality": source_data.get("source_quality", {}).duplicate(true) if source_data.get("source_quality", {}) is Dictionary else {},
	}
	return {"ok": true, "snapshots": snapshots, "reason": "captured"}


static func _entries_for_days(raw: Variant, days: Array) -> Array:
	var out: Array = []
	if not raw is Array:
		return out
	for entry in raw:
		if entry is Dictionary and days.has(int(entry.get("day_index", -1))):
			out.append((entry as Dictionary).duplicate(true))
	return out


static func _copy_dicts(raw: Variant) -> Array:
	var out: Array = []
	if not raw is Array:
		return out
	for entry in raw:
		if entry is Dictionary:
			out.append((entry as Dictionary).duplicate(true))
	return out


func _quote_entries(market: Node, report_day_index: int) -> Array:
	var out: Array = []
	if market == null:
		return out
	var history: Variant = market.get("quote_history")
	if not history is Dictionary:
		return out
	for item_id in history:
		var entries: Variant = history[item_id]
		if not entries is Array:
			continue
		for entry in entries:
			if entry is Dictionary and int(entry.get("day_index", -1)) in [report_day_index - 1, report_day_index]:
				var copy: Dictionary = (entry as Dictionary).duplicate(true)
				copy["item_id"] = String(item_id)
				var shop_id := String(copy.get("shop_id", ""))
				if shop_id != "" and market.has_method("shop_label"):
					copy["shop_name"] = String(market.call("shop_label", shop_id))
				out.append(copy)
	return out


func _active_orders(market: Node) -> Array:
	if market == null or not market.has_method("orders_view"):
		return []
	var view: Dictionary = market.call("orders_view")
	return _copy_dicts(view.get("active", []))


func _source_quality(economy: Node, journal: Node, market: Node) -> Dictionary:
	var ledger_count := 0
	var ledger_status := "unknown"
	var ledger_warning := "资金流水来源不可用。"
	if economy != null:
		var ledger: Variant = economy.get("ledger")
		ledger_count = ledger.size() if ledger is Array else 0
		ledger_status = "partial" if ledger_count >= LEDGER_LIMIT else "complete"
		ledger_warning = "资金流水达到 %d 条保留上限，日报可能缺少更早记录。" % LEDGER_LIMIT if ledger_status == "partial" else ""

	var journal_count := 0
	var journal_status := "unknown"
	var journal_warning := "农场日记来源不可用。"
	if journal != null:
		var events: Variant = journal.get("events")
		var daily: Variant = journal.get("daily")
		var event_count: int = events.size() if events is Array else 0
		var daily_count: int = daily.size() if daily is Dictionary else 0
		journal_count = event_count + daily_count
		journal_status = "partial" if event_count >= JOURNAL_EVENT_LIMIT or daily_count >= JOURNAL_DAILY_LIMIT else "complete"
		journal_warning = "农场日记达到保留上限，日报可能缺少较早事件。" if journal_status == "partial" else ""

	var trade_count := 0
	var trade_status := "unknown"
	var trade_warning := "市场交易记录来源不可用。"
	if market != null and market.has_method("trade_count"):
		trade_count = int(market.call("trade_count"))
		trade_status = "partial" if trade_count >= MARKET_LOG_LIMIT else "complete"
		trade_warning = "市场交易记录达到 %d 条保留上限，日报可能缺少较早交易。" % MARKET_LOG_LIMIT if trade_status == "partial" else ""

	var quote_count := 0
	var quote_status := "unknown"
	var quote_warning := "市场报价历史来源不可用。"
	if market != null:
		var history: Variant = market.get("quote_history")
		if history is Dictionary:
			quote_status = "complete"
			for item_id in history:
				var entries: Variant = history[item_id]
				if entries is Array:
					quote_count += entries.size()
					if entries.size() >= QUOTE_ITEM_HISTORY_LIMIT:
						quote_status = "partial"
			if quote_count >= QUOTE_HISTORY_LIMIT:
				quote_status = "partial"
			quote_warning = "市场报价历史达到保留上限，部分商品可能缺少前日对照价。" if quote_status == "partial" else ""

	return {
		"ledger_entries": _quality(ledger_status, ledger_count, ledger_warning),
		"journal_entries": _quality(journal_status, journal_count, journal_warning),
		"market_trade_entries": _quality(trade_status, trade_count, trade_warning),
		"quote_history_entries": _quality(quote_status, quote_count, quote_warning),
	}


static func _quality(status: String, count: int, warning: String) -> Dictionary:
	return {"status": status, "count": count, "warning": warning}


func _persist_active_report(payload: Dictionary) -> bool:
	if _pending_jobs.is_empty() or _active_job.is_empty():
		return false
	var candidate := {
		"storage_version": int(payload.get("storage_version", Storage.STORAGE_VERSION)),
		"last_generated_day_index": int(payload.get("last_generated_day_index", -1)),
		"reports": _copy_dicts(payload.get("reports", [])),
		"pending_jobs": _copy_jobs(_pending_jobs.slice(1)),
	}
	var save_manager := _root_node("SaveManager")
	if save_manager == null or not save_manager.has_method("save_daily_report_payload"):
		return false
	var saved: Dictionary = save_manager.call("save_daily_report_payload", candidate)
	if not bool(saved.get("ok", false)):
		return false
	_history = _copy_dicts(candidate.reports)
	_last_generated_day_index = int(candidate.last_generated_day_index)
	_pending_jobs.pop_front()
	_active_job.clear()
	return true


func _copy_jobs(raw: Array) -> Array:
	var out: Array = []
	for job in raw:
		if job is Dictionary:
			out.append((job as Dictionary).duplicate(true))
	return out


func restore(payload: Variant, current_day_index: int = 0) -> Dictionary:
	if not payload is Dictionary:
		return {"ok": false, "reason": "invalid_daily_report_payload"}
	var raw: Dictionary = (payload as Dictionary).duplicate(true)
	var pending: Variant = raw.get("pending_jobs", [])
	raw.erase("pending_jobs")
	var decoded: Dictionary = Storage.deserialize(raw)
	if not bool(decoded.get("ok", false)):
		_history.clear()
		_pending_jobs.clear()
		_active_job.clear()
		_last_generated_day_index = maxi(current_day_index - 1, -1)
		_processor = Processor.new()
		return {"ok": false, "reason": String(decoded.get("reason", "daily_report_restore_failed"))}
	_history = _copy_dicts(decoded.get("history", []))
	_last_generated_day_index = int(decoded.get("last_generated_day_index", -1))
	if _history.is_empty() and _last_generated_day_index < 0 and current_day_index > 0 and (not pending is Array or pending.is_empty()):
		# 旧存档没有日报数据：从当前已结束的前一日建立水位，不伪造历史报告。
		_last_generated_day_index = current_day_index - 1
	_pending_jobs = []
	if pending is Array:
		for job in pending:
			if not job is Dictionary:
				continue
			var day_index := int(job.get("day_index", -1))
			var snapshots: Variant = job.get("snapshots", null)
			if day_index <= _last_generated_day_index or day_index < 0 or not snapshots is Dictionary:
				continue
			_pending_jobs.append((job as Dictionary).duplicate(true))
	_pending_jobs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("day_index", -1)) < int(b.get("day_index", -1))
	)
	_active_job.clear()
	_processor = Processor.new()
	_retry_wait = 0.0
	_last_error = ""
	_error_notified = false
	return {"ok": true, "reason": "restored", "history_count": _history.size(),
		"pending_count": _pending_jobs.size(), "last_generated_day_index": _last_generated_day_index}


func serialize() -> Dictionary:
	var encoded: Dictionary = Storage.serialize(_history, _last_generated_day_index)
	if not bool(encoded.get("ok", false)):
		return {"storage_version": Storage.STORAGE_VERSION, "last_generated_day_index": _last_generated_day_index,
			"reports": [], "pending_jobs": _copy_jobs(_pending_jobs)}
	var payload: Dictionary = encoded.payload
	payload["pending_jobs"] = _copy_jobs(_pending_jobs)
	return payload


func reset_new_game() -> void:
	_history.clear()
	_pending_jobs.clear()
	_active_job.clear()
	_last_generated_day_index = -1
	_processor = Processor.new()
	_retry_wait = 0.0
	_last_error = ""
	_error_notified = false
	reports_changed.emit()


func get_history() -> Array:
	return _copy_dicts(_history)


func unread_count() -> int:
	var count := 0
	for report in _history:
		if not bool(report.get("is_read", false)):
			count += 1
	return count


func mark_read(day_index: int) -> bool:
	for report in _history:
		if int(report.get("day_index", -1)) != day_index or bool(report.get("is_read", false)):
			continue
		report["is_read"] = true
		report["read_at_world_minutes"] = _current_world_minutes()
		var save_manager := _root_node("SaveManager")
		if save_manager == null or not save_manager.has_method("save_game"):
			report["is_read"] = false
			report.erase("read_at_world_minutes")
			return false
		var saved: Dictionary = save_manager.call("save_game", 0, true)
		if not bool(saved.get("ok", false)):
			report["is_read"] = false
			report.erase("read_at_world_minutes")
			return false
		reports_changed.emit()
		return true
	return false


func current_orders() -> Array:
	return _active_orders(_root_node("MarketManager"))


func processing_status() -> Dictionary:
	return {"pending_count": _pending_jobs.size(), "active_day_index": int(_active_job.get("day_index", -1)),
		"last_generated_day_index": _last_generated_day_index, "last_error": _last_error}


func _has_pending_day(day_index: int) -> bool:
	for job in _pending_jobs:
		if int(job.get("day_index", -1)) == day_index:
			return true
	return false


func _set_error(reason: String) -> void:
	_last_error = reason
	_retry_wait = 2.0
	if not _error_notified:
		_error_notified = true
		generation_error.emit(reason)
		var game_manager := _root_node("GameManager")
		if game_manager != null and game_manager.has_method("notify"):
			game_manager.call("notify", "昨日农场日报生成暂时失败，将在稍后重试。")


func _current_world_minutes() -> int:
	var time_manager := _root_node("TimeManager")
	if time_manager == null:
		return 0
	return int(time_manager.call("get_world_minutes_total")) if time_manager.has_method("get_world_minutes_total") else int(time_manager.get("world_minutes_total"))


func _root_node(node_name: String) -> Node:
	return get_node_or_null("/root/" + node_name)
