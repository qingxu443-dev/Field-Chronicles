extends RefCounted
## Daily Report Scheduler
## DR-15：把多日补生成与单日报告阶段化处理合并。
## 宿主每帧调用 process_one_batch() 一次；每次只推进当前日报的一个有限阶段。
## 不创建 Node/Timer/线程，不访问 Autoload、TimeManager、SaveManager 或 UIManager。

const StagedProcessor = preload("res://scripts/daily_report/daily_report_staged_processor_draft.gd")
const Storage = preload("res://scripts/daily_report/daily_report_storage_draft.gd")

var _processor = StagedProcessor.new()
var _history: Array = []
var _last_generated_day_index := -1
var _pending_target_day_index := -1
var _next_day_index := -1
var _generated_at_world_minutes := 0
var _snapshot_provider: Callable
var _persist_callback: Callable
var _active_persist_callback: Callable
var _is_paused := false
var _is_processing := false
var _active_day_index := -1
var _last_error := ""
var _awaiting_retry := false


func restore(payload: Variant) -> Dictionary:
	if _is_processing or (_processor.is_busy() and _active_day_index >= 0):
		return _result(false, "already_processing")
	var decoded := Storage.deserialize(payload)
	if not bool(decoded.get("ok", false)):
		return _result(false, String(decoded.get("reason", "restore_failed")))
	_history = decoded.history.duplicate(true)
	_last_generated_day_index = int(decoded.last_generated_day_index)
	_clear_pending()
	_processor = StagedProcessor.new()
	_last_error = ""
	return {
		"ok": true,
		"reason": "restored",
		"last_generated_day_index": _last_generated_day_index,
		"history_count": _history.size(),
		"warnings": decoded.get("warnings", []).duplicate(true),
	}


## 收到 day_settled 后只登记目标，不读取快照、不生成报告。
## new_day_index 表示同步结算完成的新游戏日，目标日报日为 new_day_index - 1。
func enqueue_day_settled(
	new_day_index: int,
	generated_at_world_minutes: int,
	snapshot_provider: Callable,
	persist_callback: Callable
) -> Dictionary:
	if _is_processing:
		return _result(false, "already_processing")
	if new_day_index <= 0:
		return _result(true, "no_completed_day")
	if generated_at_world_minutes < 0:
		return _result(false, "invalid_generated_time")
	if not snapshot_provider.is_valid() or not persist_callback.is_valid():
		return _result(false, "invalid_callback")

	var target_day_index := new_day_index - 1
	var watermark := _last_generated_day_index
	if _pending_target_day_index < 0:
		if target_day_index <= watermark:
			return _result(true, "already_generated")
		_next_day_index = watermark + 1
		_pending_target_day_index = target_day_index
	else:
		_pending_target_day_index = maxi(_pending_target_day_index, target_day_index)

	_generated_at_world_minutes = generated_at_world_minutes
	_snapshot_provider = snapshot_provider
	_persist_callback = persist_callback
	return {
		"ok": true,
		"reason": "queued",
		"next_day_index": _next_day_index,
		"target_day_index": _pending_target_day_index,
		"pending_days": maxi(0, _pending_target_day_index - _next_day_index + 1),
		"last_generated_day_index": _last_generated_day_index,
	}


## 每帧调用一次。每次最多推进当前日报的一个处理阶段。
## 当前日报持久化确认成功后，后续调用才会开始下一游戏日。
func process_one_batch(max_items: int = 16) -> Dictionary:
	if _is_processing:
		return _result(false, "already_processing")
	if _is_paused:
		return _result(true, "paused")
	if _awaiting_retry:
		return _failed_result(_last_error if _last_error != "" else "retry_required")
	if not has_pending_work():
		return _result(true, "idle")
	_is_processing = true
	if not _processor.is_busy():
		var supplied: Variant = _snapshot_provider.call(_next_day_index)
		if not supplied is Dictionary or not bool(supplied.get("ok", false)):
			_last_error = String(supplied.get("reason", "snapshot_failed")) if supplied is Dictionary else "snapshot_failed"
			_awaiting_retry = true
			_is_processing = false
			return _failed_result(_last_error)
		if not supplied.get("snapshots", null) is Dictionary:
			_last_error = "invalid_snapshot_payload"
			_awaiting_retry = true
			_is_processing = false
			return _failed_result(_last_error)
		_active_day_index = _next_day_index
		_active_persist_callback = _persist_callback
		var started := _processor.begin(
			_active_day_index,
			_generated_at_world_minutes,
			supplied.snapshots,
			_history,
			Callable(self, "_persist_active_payload")
		)
		if not bool(started.get("ok", false)):
			_active_day_index = -1
			_active_persist_callback = Callable()
			_last_error = String(started.get("reason", "processor_begin_failed"))
			_awaiting_retry = true
			_is_processing = false
			return _failed_result(_last_error)

	var step_result := _processor.process_one_step(max_items)
	_is_processing = false
	if not bool(step_result.get("ok", false)):
		_last_error = String(step_result.get("reason", "generation_failed"))
		_awaiting_retry = true
		return _failed_result(_last_error)

	if String(step_result.get("stage", "")) == "done":
		var completed_day := _active_day_index
		_last_generated_day_index = _processor.get_last_generated_day_index()
		_history = _processor.get_history()
		_active_day_index = -1
		_active_persist_callback = Callable()
		_last_error = ""
		_awaiting_retry = false
		_next_day_index = _last_generated_day_index + 1
		if _next_day_index > _pending_target_day_index:
			_clear_pending()
			return {
				"ok": true,
				"reason": "completed",
				"processed_day_index": completed_day,
				"last_generated_day_index": _last_generated_day_index,
				"pending_days": 0,
				"stage": "done",
				"last_step_usec": int(step_result.get("last_step_usec", 0)),
			}
		return {
			"ok": true,
			"reason": "day_completed",
			"processed_day_index": completed_day,
			"last_generated_day_index": _last_generated_day_index,
			"pending_days": _pending_target_day_index - _next_day_index + 1,
			"stage": "done",
			"last_step_usec": int(step_result.get("last_step_usec", 0)),
		}

	return {
		"ok": true,
		"reason": "stage_progress",
		"processed_day_index": _active_day_index,
		"last_generated_day_index": _last_generated_day_index,
		"pending_days": _pending_target_day_index - _next_day_index + 1,
		"stage": String(step_result.get("stage", "")),
		"last_step_usec": int(step_result.get("last_step_usec", 0)),
		"max_step_usec": int(step_result.get("max_step_usec", 0)),
		"total_steps": int(step_result.get("total_steps", 0)),
		"max_items_seen": int(step_result.get("max_items_seen", 0)),
	}


func _persist_active_payload(payload: Dictionary) -> Dictionary:
	if not _active_persist_callback.is_valid():
		return {"ok": false, "reason": "invalid_persist_callback"}
	var persisted: Variant = _active_persist_callback.call(payload)
	var success := false
	if persisted is bool:
		success = bool(persisted)
	elif persisted is Dictionary:
		success = bool(persisted.get("ok", false))
	if success:
		_history = payload.get("reports", []).duplicate(false)
		_last_generated_day_index = int(payload.get("last_generated_day_index", _last_generated_day_index))
	return {"ok": success, "reason": "persist_failed" if not success else "persisted"}


func retry() -> Dictionary:
	if _is_processing:
		return _result(false, "already_processing")
	if not _awaiting_retry:
		return _result(false, "nothing_to_retry")
	if _processor.is_busy() and _active_day_index >= 0:
		var retried := _processor.retry()
		if not bool(retried.get("ok", false)):
			return retried
	_last_error = ""
	_awaiting_retry = false
	return _result(true, "retry_ready")


func process_one_step(max_items: int = 16) -> Dictionary:
	return process_one_batch(max_items)


func cancel_current_day() -> Dictionary:
	if _is_processing:
		return _result(false, "already_processing")
	if not _processor.is_busy() or _active_day_index < 0:
		return _result(false, "no_active_day")
	var cancelled := _processor.cancel()
	if bool(cancelled.get("ok", false)):
		_active_day_index = -1
		_active_persist_callback = Callable()
		_last_error = ""
		_awaiting_retry = false
	return cancelled


func set_paused(paused: bool) -> void:
	_is_paused = paused


func is_paused() -> bool:
	return _is_paused


func has_pending_work() -> bool:
	return _pending_target_day_index >= 0 and _next_day_index >= 0


func is_day_in_progress() -> bool:
	return _active_day_index >= 0 and _processor.is_busy()


func get_last_generated_day_index() -> int:
	return _last_generated_day_index


func get_history() -> Array:
	return _history.duplicate(true)


func get_status() -> Dictionary:
	var processor_status := _processor.get_status()
	return {
		"paused": _is_paused,
		"is_processing": _is_processing,
		"is_day_in_progress": is_day_in_progress(),
		"active_day_index": _active_day_index,
		"stage": String(processor_status.get("stage", "idle")),
		"has_pending_work": has_pending_work(),
		"next_day_index": _next_day_index,
		"target_day_index": _pending_target_day_index,
		"pending_days": maxi(0, _pending_target_day_index - _next_day_index + 1) if has_pending_work() else 0,
		"last_generated_day_index": _last_generated_day_index,
		"last_error": _last_error,
		"awaiting_retry": _awaiting_retry,
		"processor_stage": String(processor_status.get("stage", "idle")),
		"last_step_usec": int(processor_status.get("last_step_usec", 0)),
		"last_step_stage": String(processor_status.get("last_step_stage", "idle")),
		"max_step_usec": int(processor_status.get("max_step_usec", 0)),
		"total_steps": int(processor_status.get("total_steps", 0)),
		"max_items_seen": int(processor_status.get("max_items_seen", 0)),
	}


func _clear_pending() -> void:
	_pending_target_day_index = -1
	_next_day_index = -1
	_snapshot_provider = Callable()
	_persist_callback = Callable()
	_active_persist_callback = Callable()
	_active_day_index = -1
	_awaiting_retry = false


func _failed_result(reason: String) -> Dictionary:
	return {
		"ok": false,
		"reason": reason,
		"failed_day_index": _active_day_index if _active_day_index >= 0 else _next_day_index,
		"last_generated_day_index": _last_generated_day_index,
		"pending_days": maxi(0, _pending_target_day_index - _next_day_index + 1) if has_pending_work() else 0,
		"stage": String(_processor.get_status().get("stage", "idle")),
	}


func _result(ok: bool, reason: String) -> Dictionary:
	return {
		"ok": ok,
		"reason": reason,
		"last_generated_day_index": _last_generated_day_index,
		"pending_days": maxi(0, _pending_target_day_index - _next_day_index + 1) if has_pending_work() else 0,
	}


func get_storage_payload() -> Dictionary:
	var serialized := Storage.serialize(_history, _last_generated_day_index)
	return serialized.payload.duplicate(true) if bool(serialized.get("ok", false)) else {}
