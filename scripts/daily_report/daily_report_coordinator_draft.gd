extends RefCounted
## Daily Report Coordinator Draft
## 串接只读采集、Adapter、Builder、History 与 Storage。
## 仅在持久化回调确认成功后推进生成水位；不依赖任何 Autoload / SaveManager。
## 正式运行时接入须等待 P1 数据契约和统一日结算事件冻结。

const Adapter = preload("res://scripts/daily_report/daily_report_source_adapter_draft.gd")
const Builder = preload("res://scripts/daily_report/daily_report_builder_draft.gd")
const History = preload("res://scripts/daily_report/daily_report_history_draft.gd")
const Storage = preload("res://scripts/daily_report/daily_report_storage_draft.gd")

var _history: Array = []
var _last_generated_day_index: int = -1
var _is_processing: bool = false


## 仅当 payload 成功解码时替换当前状态；失败时保留原状态。
func restore(payload: Variant) -> Dictionary:
	var decoded := Storage.deserialize(payload)
	if not bool(decoded.get("ok", false)):
		return {
			"ok": false,
			"reason": String(decoded.get("reason", "restore_failed")),
			"warnings": decoded.get("warnings", []),
		}
	_history = decoded.history.duplicate(true)
	_last_generated_day_index = int(decoded.last_generated_day_index)
	return {
		"ok": true,
		"history": _history.duplicate(true),
		"last_generated_day_index": _last_generated_day_index,
		"warnings": decoded.warnings.duplicate(true),
		"reason": "restored",
	}


## 由统一日结算屏障发出后调用。
## new_day_index 是已完成同步结算的新游戏日；日报目标日为 new_day_index - 1。
## snapshot_provider(day_index) 必须返回该报告日可用的只读快照：
## {ok:true, snapshots:Dictionary}。不得用当前数据伪造缺失的历史快照。
## persist_callback(payload) 必须原子写入完整日报 payload，成功后返回 true 或 {ok:true}。
## 若回调失败，当前日报不会推进内存历史/水位；此前已成功持久化的日报保留。
func process_day_settled(
	new_day_index: int,
	generated_at_world_minutes: int,
	snapshot_provider: Callable,
	persist_callback: Callable
) -> Dictionary:
	if _is_processing:
		return _result(false, 0, -1, "already_processing", _last_generated_day_index)
	_is_processing = true
	var result := _process_day_settled_internal(
		new_day_index,
		generated_at_world_minutes,
		snapshot_provider,
		persist_callback
	)
	_is_processing = false
	return result


func _process_day_settled_internal(
	new_day_index: int,
	generated_at_world_minutes: int,
	snapshot_provider: Callable,
	persist_callback: Callable
) -> Dictionary:
	if new_day_index <= 0:
		return _result(true, 0, -1, "no_completed_day", _last_generated_day_index)
	if generated_at_world_minutes < 0:
		return _result(false, 0, -1, "invalid_generated_time", _last_generated_day_index)
	if not snapshot_provider.is_valid() or not persist_callback.is_valid():
		return _result(false, 0, -1, "invalid_callback", _last_generated_day_index)

	var target_day_index := new_day_index - 1
	if target_day_index <= _last_generated_day_index:
		return _result(true, 0, -1, "already_generated", _last_generated_day_index)

	var created_count := 0
	var last_completed_day := _last_generated_day_index
	for day_index in range(_last_generated_day_index + 1, target_day_index + 1):
		var supplied: Variant = snapshot_provider.call(day_index)
		if not supplied is Dictionary or not bool(supplied.get("ok", false)):
			return _result(false, created_count, day_index, "snapshot_failed", last_completed_day)
		if not supplied.get("snapshots", null) is Dictionary:
			return _result(false, created_count, day_index, "invalid_snapshot_payload", last_completed_day)

		var adapted := Adapter.adapt(day_index, supplied.snapshots)
		if not bool(adapted.get("ok", false)):
			return _result(false, created_count, day_index, "adapt_failed", last_completed_day)
		var built := Builder.build_report(day_index, generated_at_world_minutes, adapted.source)
		if not bool(built.get("ok", false)):
			return _result(false, created_count, day_index, "build_failed", last_completed_day)

		var appended := History.append_report(_history, built.report)
		if not bool(appended.get("ok", false)):
			return _result(false, created_count, day_index, "history_append_failed", last_completed_day)
		var serialized := Storage.serialize(appended.history, day_index)
		if not bool(serialized.get("ok", false)):
			return _result(false, created_count, day_index, "serialize_failed", last_completed_day)

		var persisted: Variant = persist_callback.call(serialized.payload.duplicate(true))
		if not _persistence_succeeded(persisted):
			return _result(false, created_count, day_index, "persist_failed", last_completed_day)

		_history = serialized.payload.reports.duplicate(true)
		_last_generated_day_index = int(serialized.payload.last_generated_day_index)
		last_completed_day = day_index
		created_count += 1

	return _result(true, created_count, -1, "generated", last_completed_day)


func get_history() -> Array:
	return _history.duplicate(true)


func get_last_generated_day_index() -> int:
	return _last_generated_day_index


func get_storage_payload() -> Dictionary:
	var serialized := Storage.serialize(_history, _last_generated_day_index)
	return serialized.payload.duplicate(true) if bool(serialized.get("ok", false)) else {}


static func _persistence_succeeded(result: Variant) -> bool:
	if result is bool:
		return bool(result)
	if result is Dictionary:
		return bool(result.get("ok", false))
	return false


static func _result(
	ok: bool,
	created_count: int,
	failed_day_index: int,
	reason: String,
	completed_day_index: int = -1
) -> Dictionary:
	return {
		"ok": ok,
		"created_count": created_count,
		"failed_day_index": failed_day_index,
		"completed_day_index": completed_day_index,
		"last_generated_day_index": completed_day_index,
		"reason": reason,
	}
