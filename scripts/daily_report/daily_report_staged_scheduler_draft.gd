extends RefCounted
## Daily Report Staged Scheduler — DR-15
## 将多日补生成与 DR-14 单日报表分块处理整合。
## 宿主每帧最多调用一次 process_one_step()；每次最多推进一个日报处理阶段中的一个有限批次。
## 不创建 Node/Timer/线程，不访问 Autoload / TimeManager / SaveManager / UIManager。

const StagedProcessor = preload("res://scripts/daily_report/daily_report_staged_processor_draft.gd")
const Storage = preload("res://scripts/daily_report/daily_report_storage_draft.gd")

var _history: Array = []
var _last_generated_day_index := -1
var _pending_target_day_index := -1
var _next_day_index := -1
var _generated_at_world_minutes := 0
var _snapshot_provider: Callable
var _persist_callback: Callable
var _processor = null
var _last_persisted_payload: Dictionary = {}
var _last_error := ""
var _awaiting_retry := false
var _is_paused := false
var _is_processing := false
var _last_step_usec := 0
var _max_step_usec := 0
var _total_steps := 0
var _completed_reports_this_queue := 0


## 恢复正式存档数据。恢复会清空内存待处理队列；宿主应根据当前结算日重新 enqueue。
func restore(payload: Variant) -> Dictionary:
	if _is_processing:
		return _result(false, "already_processing")
	var decoded := Storage.deserialize(payload)
	if not bool(decoded.get("ok", false)):
		return _result(false, String(decoded.get("reason", "restore_failed")))
	_history = decoded.history.duplicate(false)
	_last_generated_day_index = int(decoded.last_generated_day_index)
	_clear_pending()
	_last_error = ""
	_awaiting_retry = false
	return _result(true, "restored")


## 登记已完成同步结算的新游戏日。目标日报日 = new_day_index - 1。
## 多次调用只扩大目标上限，不重复登记已经完成的日期。
## snapshot_provider(day_index) 必须返回该历史日期的真实快照，不得用当前状态代替。
## persist_callback(payload) 必须原子写入完整 payload，并按 report_id 幂等处理重试。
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

	var target := new_day_index - 1
	if not has_pending_work():
		if target <= _last_generated_day_index:
			return _result(true, "already_generated")
		_next_day_index = _last_generated_day_index + 1
		_pending_target_day_index = target
	else:
		_pending_target_day_index = maxi(_pending_target_day_index, target)

	_generated_at_world_minutes = generated_at_world_minutes
	_snapshot_provider = snapshot_provider
	_persist_callback = persist_callback
	return _result(true, "queued")


## 每帧最多调用一次。单次调用最多处理一个批次，不会自动跳到下一份日报。
func process_one_step(max_items: int = 16) -> Dictionary:
	if _is_processing:
		return _result(false, "already_processing")
	if _is_paused:
		return _result(true, "paused")
	if not has_pending_work():
		return _result(true, "idle")
	if _awaiting_retry:
		return _result(false, _last_error if _last_error != "" else "retry_required")
	if not _snapshot_provider.is_valid() or not _persist_callback.is_valid():
		return _fail("invalid_callback")

	_is_processing = true
	var started := Time.get_ticks_usec()
	if _processor == null:
		var supplied: Variant = _snapshot_provider.call(_next_day_index)
		if not supplied is Dictionary or not bool(supplied.get("ok", false)):
			_is_processing = false
			return _fail("snapshot_failed")
		if not supplied.get("snapshots", null) is Dictionary:
			_is_processing = false
			return _fail("invalid_snapshot_payload")
		_processor = StagedProcessor.new()
		_last_persisted_payload.clear()
		var persist_wrapper := func(payload: Dictionary) -> Variant:
			var result: Variant = _persist_callback.call(payload)
			if _persistence_succeeded(result):
				_last_persisted_payload = payload
			return result
		var begun := _processor.begin(
			_next_day_index,
			_generated_at_world_minutes,
			supplied.snapshots,
			_history,
			persist_wrapper
		)
		if not bool(begun.get("ok", false)):
			_processor = null
			_is_processing = false
			return _fail(String(begun.get("reason", "processor_begin_failed")))

	var step_result: Dictionary = _processor.process_one_step(max_items)
	_last_step_usec = Time.get_ticks_usec() - started
	_max_step_usec = maxi(_max_step_usec, _last_step_usec)
	_total_steps += 1
	if not bool(step_result.get("ok", false)):
		_is_processing = false
		return _fail(String(step_result.get("reason", "generation_failed")))

	if not _processor.is_busy() and String(_processor.get_status().stage) == "done":
		if _last_persisted_payload.is_empty():
			_is_processing = false
			return _fail("persist_payload_missing")
		_history = _last_persisted_payload.get("reports", []).duplicate(false)
		_last_generated_day_index = int(_last_persisted_payload.get("last_generated_day_index", _last_generated_day_index))
		var completed_day := _next_day_index
		_next_day_index += 1
		_completed_reports_this_queue += 1
		_processor = null
		_last_persisted_payload.clear()
		_last_error = ""
		_awaiting_retry = false
		if _next_day_index > _pending_target_day_index:
			_clear_pending()
			_is_processing = false
			return _result(true, "completed", completed_day)
		_is_processing = false
		return _result(true, "day_completed", completed_day)

	_is_processing = false
	var status := _processor.get_status()
	var out := _result(true, "progress")
	out["stage"] = String(status.get("stage", ""))
	out["processor_step_usec"] = int(status.get("last_step_usec", 0))
	out["processor_max_step_usec"] = int(status.get("max_step_usec", 0))
	out["processor_steps"] = int(status.get("total_steps", 0))
	out["max_items_seen"] = int(status.get("max_items_seen", 0))
	return out


## 失败后显式重试。持久化阶段由回调按 report_id 幂等，避免“写入成功但结果丢失”造成重复。
func retry() -> Dictionary:
	if _is_processing:
		return _result(false, "already_processing")
	if not _awaiting_retry:
		return _result(false, "nothing_to_retry")
	if _processor != null:
		var resumed := _processor.retry()
		if not bool(resumed.get("ok", false)):
			return _result(false, String(resumed.get("reason", "retry_failed")))
	_last_error = ""
	_awaiting_retry = false
	return _result(true, "retry_ready")


func set_paused(paused: bool) -> void:
	_is_paused = paused


func is_paused() -> bool:
	return _is_paused


func has_pending_work() -> bool:
	return _pending_target_day_index >= 0 and _next_day_index >= 0


func get_history() -> Array:
	return _history.duplicate(true)


func get_last_generated_day_index() -> int:
	return _last_generated_day_index


func get_status() -> Dictionary:
	var out := _result(true, _last_error if _awaiting_retry else "ready")
	out["paused"] = _is_paused
	out["is_processing"] = _is_processing
	out["awaiting_retry"] = _awaiting_retry
	out["last_error"] = _last_error
	out["last_step_usec"] = _last_step_usec
	out["max_step_usec"] = _max_step_usec
	out["total_steps"] = _total_steps
	out["completed_reports_this_queue"] = _completed_reports_this_queue
	out["processor_stage"] = String(_processor.get_status().get("stage", "")) if _processor != null else "idle"
	return out


func _fail(reason: String) -> Dictionary:
	_last_error = reason
	_awaiting_retry = true
	return _result(false, reason)


func _clear_pending() -> void:
	_pending_target_day_index = -1
	_next_day_index = -1
	_snapshot_provider = Callable()
	_persist_callback = Callable()
	_processor = null
	_last_persisted_payload.clear()
	_completed_reports_this_queue = 0


func _result(ok: bool, reason: String, processed_day_index: int = -1) -> Dictionary:
	return {
		"ok": ok,
		"reason": reason,
		"processed_day_index": processed_day_index,
		"next_day_index": _next_day_index,
		"target_day_index": _pending_target_day_index,
		"pending_days": maxi(0, _pending_target_day_index - _next_day_index + 1) if has_pending_work() else 0,
		"last_generated_day_index": _last_generated_day_index,
	}


static func _persistence_succeeded(result: Variant) -> bool:
	if result is bool:
		return bool(result)
	if result is Dictionary:
		return bool(result.get("ok", false))
	return false
