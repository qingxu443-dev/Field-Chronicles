extends RefCounted
## Daily Report Staged Processor
## DR-14：单日报告分块处理器。每次 process_one_step 只处理一个有限批次。
## 不访问 Autoload、TimeManager、SaveManager 或 UIManager。
## 输入快照在任务完成前必须保持只读；处理器只保留数组引用，不做整份快照深拷贝。

const Adapter = preload("res://scripts/daily_report/daily_report_source_adapter_draft.gd")
const Builder = preload("res://scripts/daily_report/daily_report_builder_draft.gd")
const History = preload("res://scripts/daily_report/daily_report_history_draft.gd")
const Storage = preload("res://scripts/daily_report/daily_report_storage_draft.gd")

const SOURCE_STAGES := [
	{"name": "ledger", "input": "ledger_entries", "output": "transactions"},
	{"name": "journal", "input": "journal_entries", "output": "journal"},
	{"name": "trades", "input": "market_trade_entries", "output": "stall_sales"},
	{"name": "orders", "input": "order_views", "output": "orders"},
]

var _stage := "idle"
var _stage_index := 0
var _cursor := 0
var _report_day_index := -1
var _generated_at_world_minutes := -1
var _snapshots: Dictionary = {}
var _history: Array = []
var _persist_callback: Callable
var _source: Dictionary = {}
var _quote_latest: Dictionary = {}
var _quote_keys: Array = []
var _quote_finalize_cursor := 0
var _quote_changes: Array = []
var _section_keys := ["transactions", "harvests", "stall_sales", "market_changes", "events", "orders"]
var _build_index := 0
var _build_keys := ["transactions", "harvests", "stall_sales", "market_changes", "events", "orders"]
var _summary := {"income_alf": 0, "expense_alf": 0, "net_alf": 0, "harvest_quantity": 0, "stall_sold_quantity": 0}
var _highlights_seen: Dictionary = {}
var _highlight_candidates: Array = []
var _report: Dictionary = {}
var _pending_payload: Dictionary = {}
var _committed_history: Array = []
var _failed_reason := ""
var _is_busy := false
var _last_step_usec := 0
var _last_step_stage := "idle"
var _max_step_usec := 0
var _total_steps := 0
var _max_items_seen := 0


## 开始一个日报任务。快照数组在任务完成前必须保持不变。
## history 是现有日报历史；persist_callback 必须原子写入 payload，并按 report_id 幂等核验。
func begin(
	report_day_index: int,
	generated_at_world_minutes: int,
	snapshots: Dictionary,
	history: Array,
	persist_callback: Callable
) -> Dictionary:
	if _is_busy:
		return _status(false, "already_processing")
	if report_day_index < 0 or generated_at_world_minutes < 0:
		return _status(false, "invalid_time")
	if not persist_callback.is_valid():
		return _status(false, "invalid_persist_callback")
	if not _validate_snapshot_shape(snapshots):
		return _status(false, "invalid_snapshots")

	_report_day_index = report_day_index
	_generated_at_world_minutes = generated_at_world_minutes
	_snapshots = snapshots.duplicate(false)
	_history = history.duplicate(false)
	_persist_callback = persist_callback
	_source = {
		"transactions": [],
		"harvests": [],
		"stall_sales": [],
		"market_changes": [],
		"events": [],
		"orders": [],
		"data_quality": {},
	}
	_quote_latest.clear()
	_quote_keys.clear()
	_quote_finalize_cursor = 0
	_quote_changes.clear()
	_committed_history.clear()
	var quality_seed := Adapter.adapt(report_day_index, _empty_snapshot_for("", []))
	if not bool(quality_seed.get("ok", false)):
		return _status(false, "invalid_source_quality")
	_source.data_quality = quality_seed.source.data_quality.duplicate(true)
	_stage = "adapt"
	_stage_index = 0
	_cursor = 0
	_build_index = 0
	_summary = {"income_alf": 0, "expense_alf": 0, "net_alf": 0, "harvest_quantity": 0, "stall_sold_quantity": 0}
	_highlights_seen.clear()
	_highlight_candidates.clear()
	_report.clear()
	_pending_payload.clear()
	_failed_reason = ""
	_is_busy = true
	_last_step_usec = 0
	_max_step_usec = 0
	_total_steps = 0
	_max_items_seen = 0
	return _status(true, "started")


## 每次调用最多处理 max_items 条输入记录，或执行一个最终提交阶段。
func process_one_step(max_items: int = 16) -> Dictionary:
	if not _is_busy:
		return _status(false, "not_running")
	if _failed_reason != "":
		return _status(false, _failed_reason)
	var batch_size := clampi(max_items, 1, 256)
	var started := Time.get_ticks_usec()
	_last_step_stage = _stage
	var processed := 0
	var result_reason := "progress"

	match _stage:
		"adapt":
			processed = _process_adapt_batch(batch_size)
		"quotes":
			processed = _process_quote_batch(batch_size)
		"quote_finalize":
			processed = _process_quote_finalize_batch(batch_size)
		"build":
			processed = _process_build_batch(batch_size)
		"assemble":
			_assemble_report()
		"persist":
			if not _persist_report():
				result_reason = _failed_reason
			else:
				result_reason = "completed"
		_:
			_failed_reason = "invalid_stage"
			result_reason = _failed_reason

	if _failed_reason != "" and result_reason == "progress":
		result_reason = _failed_reason

	_last_step_usec = Time.get_ticks_usec() - started
	_max_step_usec = maxi(_max_step_usec, _last_step_usec)
	_total_steps += 1
	_max_items_seen = maxi(_max_items_seen, processed)
	if result_reason == "completed":
		_is_busy = false
	return _status(result_reason == "completed" or _failed_reason == "", result_reason)


## 允许失败后显式重试当前阶段。持久化阶段重试必须由 report_id 幂等回调保障。
func retry() -> Dictionary:
	if not _is_busy or _failed_reason == "":
		return _status(false, "nothing_to_retry")
	_failed_reason = ""
	return _status(true, "retry_ready")


## 仅允许在持久化阶段之前取消；不会修改外部历史或存档。
func cancel() -> Dictionary:
	if not _is_busy:
		return _status(false, "not_running")
	if _stage == "persist":
		return _status(false, "cannot_cancel_during_persist")
	_is_busy = false
	_stage = "cancelled"
	_failed_reason = ""
	return _status(true, "cancelled")


func is_busy() -> bool:
	return _is_busy


func get_status() -> Dictionary:
	return _status(_failed_reason == "", _failed_reason if _failed_reason != "" else _stage)


func get_report() -> Dictionary:
	return _report.duplicate(true) if _stage == "done" else {}


func _validate_snapshot_shape(snapshots: Dictionary) -> bool:
	var required_arrays := ["ledger_entries", "journal_entries", "market_trade_entries", "quote_history_entries", "order_views"]
	for key in required_arrays:
		if not snapshots.has(key) or not snapshots[key] is Array:
			return false
		for entry in snapshots[key]:
			if not entry is Dictionary:
				return false
	if not snapshots.has("source_quality") or not snapshots.source_quality is Dictionary:
		return false
	var quality_keys := ["ledger_entries", "journal_entries", "market_trade_entries", "quote_history_entries"]
	for key in quality_keys:
		if not snapshots.source_quality.has(key) or not snapshots.source_quality[key] is Dictionary:
			return false
		var item: Dictionary = snapshots.source_quality[key]
		if String(item.get("status", "")) not in ["complete", "partial", "unknown"]:
			return false
		if item.has("count") and int(item.count) < 0:
			return false
	return true


func _empty_snapshot_for(input_key: String, batch: Array) -> Dictionary:
	var snapshot := {
		"ledger_entries": [],
		"journal_entries": [],
		"market_trade_entries": [],
		"quote_history_entries": [],
		"order_views": [],
		"source_quality": _snapshots.source_quality,
		"journal_descriptions": _snapshots.get("journal_descriptions", {}),
	}
	snapshot[input_key] = batch
	return snapshot


func _process_adapt_batch(batch_size: int) -> int:
	var definition: Dictionary = SOURCE_STAGES[_stage_index]
	var input_key := String(definition.input)
	var output_key := String(definition.output)
	var entries: Array = _snapshots[input_key]
	if _cursor >= entries.size():
		_stage_index += 1
		_cursor = 0
		if _stage_index >= SOURCE_STAGES.size():
			_stage = "quotes"
		return 0

	var end_index := mini(_cursor + batch_size, entries.size())
	var batch: Array = entries.slice(_cursor, end_index)
	var adapted := Adapter.adapt(_report_day_index, _empty_snapshot_for(input_key, batch))
	if not bool(adapted.get("ok", false)):
		_failed_reason = "adapt_%s_failed" % String(definition.name)
		return 0
	if _source.data_quality.is_empty():
		_source.data_quality = adapted.source.data_quality.duplicate(true)
	match String(definition.name):
		"ledger":
			_source.transactions.append_array(adapted.source.transactions)
		"journal":
			_source.harvests.append_array(adapted.source.harvests)
			_source.events.append_array(adapted.source.events)
		"trades":
			_source.stall_sales.append_array(adapted.source.stall_sales)
		"orders":
			_source.orders.append_array(adapted.source.orders)
	_cursor = end_index
	return batch.size()


func _process_quote_batch(batch_size: int) -> int:
	var entries: Array = _snapshots.quote_history_entries
	if _cursor >= entries.size():
		# Dictionary traversal order is irrelevant: finalized market_changes are sorted below.
		_quote_keys = _quote_latest.keys()
		_quote_finalize_cursor = 0
		_quote_changes.clear()
		_stage = "quote_finalize"
		_cursor = 0
		return 0
	var end_index := mini(_cursor + batch_size, entries.size())
	var processed := end_index - _cursor
	for i in range(_cursor, end_index):
		var entry: Dictionary = entries[i]
		if not entry.has("day_index") or not entry.has("item_id") or not entry.has("unit"):
			continue
		var day := int(entry.day_index)
		if day != _report_day_index and day != _report_day_index - 1:
			continue
		var shop_id := String(entry.get("shop_id", ""))
		var item_id := String(entry.item_id)
		var side := String(entry.get("side", "sell"))
		var key := "%s|%s|%s|%d" % [shop_id, item_id, side, day]
		var old: Dictionary = _quote_latest.get(key, {})
		if old.is_empty() or int(entry.get("world_minutes", 0)) > int(old.get("world_minutes", 0)):
			_quote_latest[key] = entry.duplicate(true)
	_cursor = end_index
	return processed


func _finalize_quote_changes() -> void:
	var out: Array = []
	for key in _quote_latest:
		var parts := String(key).split("|")
		if parts.size() != 4 or int(parts[3]) != _report_day_index:
			continue
		var previous_key := "%s|%s|%s|%d" % [parts[0], parts[1], parts[2], _report_day_index - 1]
		var current_key := "%s|%s|%s|%d" % [parts[0], parts[1], parts[2], _report_day_index]
		if not _quote_latest.has(previous_key) or not _quote_latest.has(current_key):
			continue
		var previous: Dictionary = _quote_latest[previous_key]
		var current: Dictionary = _quote_latest[current_key]
		var previous_unit := int(previous.get("unit", 0))
		var current_unit := int(current.get("unit", 0))
		if previous_unit == current_unit:
			continue
		out.append({
			"day_index": _report_day_index,
			"shop_id": parts[0],
			"shop_name": String(current.get("shop_name", parts[0])),
			"item_id": parts[1],
			"side": parts[2],
			"previous_unit": previous_unit,
			"current_unit": current_unit,
			"change": current_unit - previous_unit,
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if String(a.shop_id) != String(b.shop_id):
			return String(a.shop_id) < String(b.shop_id)
		if String(a.item_id) != String(b.item_id):
			return String(a.item_id) < String(b.item_id)
		return String(a.side) < String(b.side)
	)
	_source.market_changes = out


func _process_build_batch(batch_size: int) -> int:
	if _build_index >= _build_keys.size():
		_stage = "assemble"
		return 0
	var key := String(_build_keys[_build_index])
	var entries: Array = _source[key]
	if _cursor >= entries.size():
		_build_index += 1
		_cursor = 0
		return 0
	var end_index := mini(_cursor + batch_size, entries.size())
	var processed := end_index - _cursor
	for i in range(_cursor, end_index):
		var entry: Dictionary = entries[i]
		if key != "orders" and int(entry.get("day_index", -1)) != _report_day_index:
			continue
		match key:
			"transactions":
				var transaction := entry.duplicate(true)
				_report_append_section("transactions", transaction)
				var delta := int(transaction.get("delta_alf", 0))
				if delta > 0:
					_summary.income_alf += delta
				elif delta < 0:
					_summary.expense_alf += absi(delta)
			"harvests":
				_report_append_section("harvests", entry.duplicate(true))
				_summary.harvest_quantity += maxi(0, int(entry.get("quantity", 0)))
			"stall_sales":
				_report_append_section("stall_sales", entry.duplicate(true))
				_summary.stall_sold_quantity += maxi(0, int(entry.get("quantity", 0)))
			"market_changes":
				_report_append_section("market_changes", entry.duplicate(true))
			"events":
				_report_append_section("events", entry.duplicate(true))
				_add_highlight_candidate(entry)
			"orders":
				_report_append_section("orders_at_generation", entry.duplicate(true))
	_cursor = end_index
	return processed


func _report_append_section(section: String, entry: Dictionary) -> void:
	if not _report.has("_sections_work"):
		_report["_sections_work"] = {
			"transactions": [],
			"harvests": [],
			"stall_sales": [],
			"market_changes": [],
			"events": [],
			"orders_at_generation": [],
		}
	_report["_sections_work"][section].append(entry)


func _add_highlight_candidate(event: Dictionary) -> void:
	var event_id := String(event.get("event_id", ""))
	var message_key := String(event.get("message_key", ""))
	if event_id == "" or message_key == "" or _highlights_seen.has(event_id):
		return
	_highlights_seen[event_id] = true
	_highlight_candidates.append({
		"event_id": event_id,
		"message_key": message_key,
		"display_text": String(event.get("display_text", "")),
		"params": (event.get("params", {}) as Dictionary).duplicate(true) if event.get("params", {}) is Dictionary else {},
		"priority": int(event.get("priority", 0)),
		"selection_key": hash("%d:%s" % [_report_day_index, event_id]),
	})
	_highlight_candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.priority) != int(b.priority):
			return int(a.priority) > int(b.priority)
		return int(a.selection_key) < int(b.selection_key)
	)
	if _highlight_candidates.size() > Builder.MAX_HIGHLIGHTS:
		_highlight_candidates.resize(Builder.MAX_HIGHLIGHTS)


func _assemble_report() -> void:
	var sections: Dictionary = _report.get("_sections_work", {})
	_summary.net_alf = int(_summary.income_alf) - int(_summary.expense_alf)
	_report = {
		"schema_version": Builder.SCHEMA_VERSION,
		"day_index": _report_day_index,
		"generated_at_world_minutes": _generated_at_world_minutes,
		"summary": _summary.duplicate(true),
		"sections": {
			"transactions": sections.get("transactions", []),
			"harvests": sections.get("harvests", []),
			"orders_at_generation": sections.get("orders_at_generation", []),
			"market_changes": sections.get("market_changes", []),
			"stall_sales": sections.get("stall_sales", []),
			"events": sections.get("events", []),
		},
		"highlights": _highlight_candidates.duplicate(true),
		"data_quality": _source.data_quality.duplicate(true),
		"is_read": false,
	}
	var stored_report := _report.duplicate(false)
	stored_report["report_id"] = "daily_report:%d" % _report_day_index
	var next_history := _history.duplicate(false)
	for existing in next_history:
		if existing is Dictionary and int(existing.get("day_index", -1)) == _report_day_index:
			_failed_reason = "duplicate_day"
			return
	next_history.append(stored_report)
	next_history.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("day_index", -1)) > int(b.get("day_index", -1))
	)
	if next_history.size() > Storage.MAX_REPORTS:
		next_history.resize(Storage.MAX_REPORTS)
	var newest_day := int(next_history[0].get("day_index", -1)) if not next_history.is_empty() else -1
	_pending_payload = {
		"storage_version": Storage.STORAGE_VERSION,
		"last_generated_day_index": maxi(_report_day_index, newest_day),
		"reports": next_history.duplicate(false),
	}
	_committed_history = next_history
	_stage = "persist"


func _persist_report() -> bool:
	var persisted: Variant = _persist_callback.call(_pending_payload)
	var success := false
	if persisted is bool:
		success = bool(persisted)
	elif persisted is Dictionary:
		success = bool(persisted.get("ok", false))
	if not success:
		_failed_reason = "persist_failed"
		return false
	_history = _committed_history.duplicate(false)
	_stage = "done"
	_is_busy = false
	return true


func _status(ok: bool, reason: String) -> Dictionary:
	return {
		"ok": ok,
		"reason": reason,
		"stage": _stage,
		"cursor": _cursor,
		"source_stage_index": _stage_index,
		"build_stage_index": _build_index,
		"last_step_usec": _last_step_usec,
		"last_step_stage": _last_step_stage,
		"max_step_usec": _max_step_usec,
		"total_steps": _total_steps,
		"max_items_seen": _max_items_seen,
	}

func _process_quote_finalize_batch(batch_size: int) -> int:
	if _quote_finalize_cursor >= _quote_keys.size():
		_quote_changes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if String(a.shop_id) != String(b.shop_id):
				return String(a.shop_id) < String(b.shop_id)
			if String(a.item_id) != String(b.item_id):
				return String(a.item_id) < String(b.item_id)
			return String(a.side) < String(b.side)
		)
		_source.market_changes = _quote_changes
		_stage = "build"
		_cursor = 0
		_build_index = 0
		return 0
	var end_index := mini(_quote_finalize_cursor + batch_size, _quote_keys.size())
	var processed := end_index - _quote_finalize_cursor
	for i in range(_quote_finalize_cursor, end_index):
		var parts := String(_quote_keys[i]).split("|")
		if parts.size() != 4 or int(parts[3]) != _report_day_index:
			continue
		var previous_key := "%s|%s|%s|%d" % [parts[0], parts[1], parts[2], _report_day_index - 1]
		var current_key := "%s|%s|%s|%d" % [parts[0], parts[1], parts[2], _report_day_index]
		if not _quote_latest.has(previous_key) or not _quote_latest.has(current_key):
			continue
		var previous: Dictionary = _quote_latest[previous_key]
		var current: Dictionary = _quote_latest[current_key]
		var previous_unit := int(previous.get("unit", 0))
		var current_unit := int(current.get("unit", 0))
		if previous_unit == current_unit:
			continue
		_quote_changes.append({
			"day_index": _report_day_index,
			"shop_id": parts[0],
			"shop_name": String(current.get("shop_name", parts[0])),
			"item_id": parts[1],
			"side": parts[2],
			"previous_unit": previous_unit,
			"current_unit": current_unit,
			"change": current_unit - previous_unit,
		})
	_quote_finalize_cursor = end_index
	return processed


func get_history() -> Array:
	return _history.duplicate(true)


func get_last_generated_day_index() -> int:
	return int(_pending_payload.get("last_generated_day_index", -1)) if _stage == "done" else _history_watermark()


func _history_watermark() -> int:
	var newest := -1
	for report in _history:
		if report is Dictionary:
			newest = maxi(newest, int(report.get("day_index", -1)))
	return newest
