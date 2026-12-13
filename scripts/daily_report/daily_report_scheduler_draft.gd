extends RefCounted
## Daily Report Scheduler Draft
## 将多日补生成拆成每次一个游戏日的协作式批次。
## 宿主应在不同帧调用 process_one_batch()；本类不创建 Timer/Node，也不接入 Autoload。
## 注意：单日报告内部 Adapter/Builder/Storage 仍同步执行，须经性能实测后决定是否进一步拆阶段。

const Coordinator = preload("res://scripts/daily_report/daily_report_coordinator_draft.gd")

var _coordinator = Coordinator.new()
var _pending_target_day_index: int = -1
var _next_day_index: int = -1
var _generated_at_world_minutes: int = 0
var _snapshot_provider: Callable
var _persist_callback: Callable
var _is_processing: bool = false
var _is_paused: bool = false


func restore(payload: Variant) -> Dictionary:
	if _is_processing:
		return _result(false, "already_processing")
	var restored := _coordinator.restore(payload)
	if not bool(restored.get("ok", false)):
		return restored
	_clear_pending()
	return {
		"ok": true,
		"reason": "restored",
		"last_generated_day_index": _coordinator.get_last_generated_day_index(),
	}


## 收到 day_settled 后登记目标日期，不在这里执行生成。
## new_day_index 表示同步结算完成的新游戏日，目标日报日为 new_day_index - 1。
## 多次登记会合并目标上限，不重复排入已完成日期。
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
	var watermark := _coordinator.get_last_generated_day_index()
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
		"pending_days": _pending_target_day_index - _next_day_index + 1,
	}


## 每帧最多调用一次。每次最多生成并持久化一份日报。
## 失败时保留当前日期，调用方可在后续帧/重试时再次调用。
func process_one_batch() -> Dictionary:
	if _is_processing:
		return _result(false, "already_processing")
	if _is_paused:
		return _result(true, "paused")
	if _pending_target_day_index < 0 or _next_day_index < 0:
		return _result(true, "idle")
	if not _snapshot_provider.is_valid() or not _persist_callback.is_valid():
		return _result(false, "invalid_callback")

	_is_processing = true
	var day_to_process := _next_day_index
	var result := _coordinator.process_day_settled(
		day_to_process + 1,
		_generated_at_world_minutes,
		_snapshot_provider,
		_persist_callback
	)
	_is_processing = false

	if bool(result.get("ok", false)):
		var watermark := _coordinator.get_last_generated_day_index()
		if watermark >= day_to_process:
			_next_day_index = watermark + 1
		if _next_day_index > _pending_target_day_index:
			_clear_pending()
			return {
				"ok": true,
				"reason": "completed",
				"processed_day_index": day_to_process,
				"last_generated_day_index": watermark,
				"pending_days": 0,
			}
		return {
			"ok": true,
			"reason": "batch_completed",
			"processed_day_index": day_to_process,
			"last_generated_day_index": watermark,
			"pending_days": _pending_target_day_index - _next_day_index + 1,
		}
	return {
		"ok": false,
		"reason": String(result.get("reason", "generation_failed")),
		"failed_day_index": day_to_process,
		"last_generated_day_index": _coordinator.get_last_generated_day_index(),
		"pending_days": _pending_target_day_index - _next_day_index + 1,
	}


func set_paused(paused: bool) -> void:
	_is_paused = paused


func is_paused() -> bool:
	return _is_paused


func has_pending_work() -> bool:
	return _pending_target_day_index >= 0 and _next_day_index >= 0


func get_last_generated_day_index() -> int:
	return _coordinator.get_last_generated_day_index()


func get_history() -> Array:
	return _coordinator.get_history()


func get_status() -> Dictionary:
	return {
		"paused": _is_paused,
		"is_processing": _is_processing,
		"has_pending_work": has_pending_work(),
		"next_day_index": _next_day_index,
		"target_day_index": _pending_target_day_index,
		"pending_days": maxi(0, _pending_target_day_index - _next_day_index + 1) if has_pending_work() else 0,
		"last_generated_day_index": _coordinator.get_last_generated_day_index(),
	}


func _clear_pending() -> void:
	_pending_target_day_index = -1
	_next_day_index = -1
	_snapshot_provider = Callable()
	_persist_callback = Callable()


func _result(ok: bool, reason: String) -> Dictionary:
	return {
		"ok": ok,
		"reason": reason,
		"last_generated_day_index": _coordinator.get_last_generated_day_index(),
		"pending_days": maxi(0, _pending_target_day_index - _next_day_index + 1) if has_pending_work() else 0,
	}
