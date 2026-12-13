extends SceneTree
## 独立测试：godot --headless --path . --script res://tests/test_daily_report_storage.gd

const Storage = preload("res://scripts/daily_report/daily_report_storage_draft.gd")

var passed := 0
var failed := 0


func _initialize() -> void:
	_test_round_trip()
	_test_read_state_round_trip()
	_test_five_report_retention()
	_test_duplicate_day_and_report_id()
	_test_watermark()
	_test_legacy_migration()
	_test_invalid_payloads()
	_test_future_version_rejected()
	_test_input_isolation()
	print("[daily-report-storage] PASS %d / FAIL %d" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, condition: bool) -> void:
	if condition:
		passed += 1
		print("[PASS] ", label)
	else:
		failed += 1
		printerr("[FAIL] ", label)


func _report(day_index: int, is_read: bool = false) -> Dictionary:
	return {
		"schema_version": 1,
		"day_index": day_index,
		"generated_at_world_minutes": day_index * 1440,
		"summary": {"income_alf": day_index * 100, "expense_alf": 20},
		"sections": {"events": [{"event_id": "event_%d" % day_index}]},
		"is_read": is_read,
	}


func _test_round_trip() -> void:
	var source: Array = [_report(8), _report(7), _report(6)]
	var encoded := Storage.serialize(source, 8)
	var decoded := Storage.deserialize(encoded.payload)
	_check("serialize succeeds", bool(encoded.ok))
	_check("deserialize succeeds", bool(decoded.ok))
	_check("round trip preserves report count", decoded.history.size() == 3)
	_check("round trip preserves summary", int(decoded.history[0].summary.income_alf) == 800)
	_check("round trip restores canonical report id", String(decoded.history[0].report_id) == "daily_report:8")


func _test_read_state_round_trip() -> void:
	var source: Array = [_report(12, true), _report(11, false)]
	var decoded := Storage.deserialize(Storage.serialize(source, 12).payload)
	_check("read state survives round trip", bool(decoded.history[0].is_read))
	_check("unread state survives round trip", not bool(decoded.history[1].is_read))


func _test_five_report_retention() -> void:
	var source: Array = []
	for day_index in range(1, 8):
		source.append(_report(day_index))
	var encoded := Storage.serialize(source, 7)
	var decoded := Storage.deserialize(encoded.payload)
	_check("serialization retains at most five reports", encoded.payload.reports.size() == 5)
	_check("deserialization retains at most five reports", decoded.history.size() == 5)
	_check("oldest reports are removed", int(decoded.history[4].day_index) == 3)
	_check("newest report remains", int(decoded.history[0].day_index) == 7)


func _test_duplicate_day_and_report_id() -> void:
	var duplicate := _report(4)
	duplicate["summary"]["income_alf"] = 999
	var source: Array = [_report(4), duplicate, _report(3)]
	var decoded := Storage.deserialize({"storage_version": 1, "reports": source})
	_check("duplicate day is removed", decoded.history.size() == 2)
	_check("first report for day wins", int(decoded.history[0].summary.income_alf) == 400)
	var mismatch := _report(9)
	mismatch["report_id"] = "daily_report:8"
	var mismatch_result := Storage.deserialize({"storage_version": 1, "reports": [mismatch]})
	_check("mismatched report id is skipped", mismatch_result.history.is_empty() and mismatch_result.warnings.has("skipped_mismatched_report_id"))


func _test_watermark() -> void:
	var encoded := Storage.serialize([_report(15), _report(14)], 13)
	_check("watermark never falls behind newest report", int(encoded.payload.last_generated_day_index) == 15)
	var decoded := Storage.deserialize({"storage_version": 1, "last_generated_day_index": 18, "reports": [_report(15)]})
	_check("watermark ahead of history is preserved", int(decoded.last_generated_day_index) == 18)
	var invalid := Storage.serialize([], -2)
	_check("invalid watermark is rejected", not bool(invalid.ok))


func _test_legacy_migration() -> void:
	var legacy := {"reports": [_report(2, true), _report(1, false)]}
	var migrated := Storage.deserialize(legacy)
	_check("unversioned v0 payload migrates", bool(migrated.ok) and migrated.history.size() == 2)
	_check("legacy read state is preserved", bool(migrated.history[0].is_read))
	_check("legacy watermark is derived", int(migrated.last_generated_day_index) == 2)
	var empty_legacy := Storage.deserialize({})
	_check("empty legacy payload becomes empty history", bool(empty_legacy.ok) and empty_legacy.history.is_empty())


func _test_invalid_payloads() -> void:
	var not_dict := Storage.deserialize([])
	_check("non-dictionary payload rejected", not bool(not_dict.ok) and String(not_dict.reason) == "invalid_payload")
	var missing_reports := Storage.deserialize({"storage_version": 1})
	_check("missing reports rejected", not bool(missing_reports.ok) and String(missing_reports.reason) == "invalid_reports")
	var wrong_reports := Storage.deserialize({"storage_version": 1, "reports": "not-an-array"})
	_check("wrong reports type rejected", not bool(wrong_reports.ok))
	var invalid_watermark := Storage.deserialize({"storage_version": 1, "last_generated_day_index": -4, "reports": []})
	_check("negative watermark rejected", not bool(invalid_watermark.ok))
	var invalid_day := Storage.deserialize({"storage_version": 1, "reports": [{"day_index": -1}]})
	_check("invalid report day skipped with warning", bool(invalid_day.ok) and invalid_day.history.is_empty() and not invalid_day.warnings.is_empty())


func _test_future_version_rejected() -> void:
	var future := Storage.deserialize({"storage_version": 999, "reports": []})
	_check("unknown future version is rejected", not bool(future.ok) and String(future.reason) == "unsupported_future_version")
	_check("future version does not silently fabricate history", future.history.is_empty())


func _test_input_isolation() -> void:
	var source: Array = [_report(20)]
	var encoded := Storage.serialize(source, 20)
	source[0].summary.income_alf = -1
	_check("serialization does not mutate source", int(encoded.payload.reports[0].summary.income_alf) == 2000)
	var decoded := Storage.deserialize(encoded.payload)
	encoded.payload.reports[0].summary.income_alf = -2
	_check("deserialization isolates restored history", int(decoded.history[0].summary.income_alf) == 2000)
