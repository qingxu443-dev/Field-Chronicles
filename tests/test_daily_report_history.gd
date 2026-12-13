extends SceneTree
## 独立测试：godot --headless --path . --script res://tests/test_daily_report_history.gd

const History = preload("res://scripts/daily_report/daily_report_history_draft.gd")

var passed := 0
var failed := 0


func _initialize() -> void:
	_test_insert_and_sort()
	_test_duplicate_day_is_idempotent()
	_test_five_day_retention()
	_test_snapshot_isolation()
	_test_read_state()
	_test_invalid_input()
	print("[daily-report] PASS %d / FAIL %d" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, condition: bool) -> void:
	if condition:
		passed += 1
		print("[PASS] ", label)
	else:
		failed += 1
		printerr("[FAIL] ", label)


func _report(day_index: int, read: bool = false) -> Dictionary:
	return {
		"day_index": day_index,
		"summary": {"income": day_index * 10, "expense": day_index},
		"is_read": read,
	}


func _test_insert_and_sort() -> void:
	var a := History.append_report([], _report(3))
	var b := History.append_report(a.history, _report(5))
	var c := History.append_report(b.history, _report(4))
	_check("insert succeeds", bool(a.ok) and bool(a.inserted))
	_check("history sorted newest first", int(c.history[0].day_index) == 5 and int(c.history[1].day_index) == 4 and int(c.history[2].day_index) == 3)


func _test_duplicate_day_is_idempotent() -> void:
	var first := History.append_report([], _report(7))
	var duplicate_report := _report(7)
	duplicate_report["summary"]["income"] = 99999
	var second := History.append_report(first.history, duplicate_report)
	_check("same day does not append twice", not bool(second.inserted) and second.history.size() == 1)
	_check("duplicate does not rewrite original snapshot", int(second.history[0].summary.income) == 70)


func _test_five_day_retention() -> void:
	var history: Array = []
	for day_index in range(1, 7):
		var result := History.append_report(history, _report(day_index))
		history = result.history
	_check("history keeps at most five reports", history.size() == 5)
	_check("oldest report is evicted", int(history[history.size() - 1].day_index) == 2)
	_check("newest report is retained", int(history[0].day_index) == 6)


func _test_snapshot_isolation() -> void:
	var source := _report(10)
	var inserted := History.append_report([], source)
	source.summary.income = -1
	var copy := History.get_report(inserted.history, 10)
	copy.summary.income = -2
	_check("source mutation cannot alter saved snapshot", int(inserted.history[0].summary.income) == 100)
	_check("query returns a deep copy", int(History.get_report(inserted.history, 10).summary.income) == 100)


func _test_read_state() -> void:
	var inserted := History.append_report([], _report(11))
	_check("new report starts unread", History.unread_count(inserted.history) == 1)
	var marked := History.mark_read(inserted.history, 11, 12345)
	_check("report can be marked read", bool(marked.changed) and History.unread_count(marked.history) == 0)
	_check("read timestamp stored", int(marked.history[0].read_at_world_minutes) == 12345)
	var repeated := History.mark_read(marked.history, 11, 99999)
	_check("repeated read is idempotent", not bool(repeated.changed) and int(repeated.history[0].read_at_world_minutes) == 12345)


func _test_invalid_input() -> void:
	var missing := History.append_report([], {"summary": {}})
	var negative := History.append_report([], {"day_index": -1})
	_check("missing day index rejected", not bool(missing.ok) and String(missing.reason) == "missing_day_index")
	_check("negative day index rejected", not bool(negative.ok) and String(negative.reason) == "invalid_day_index")
