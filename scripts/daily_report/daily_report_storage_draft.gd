extends RefCounted
## Daily Report Storage Draft
## 独立版本化存档转换层；只处理日报 payload，不访问 SaveManager / Autoload。
## 正式接入结构须等待 P1 数据契约与 SaveManager 版本冻结。

const STORAGE_VERSION := 1
const MAX_REPORTS := 5


## 将日报历史转换为可交给未来 SaveManager 的纯 Dictionary。
## 不写文件、不写存档，也不改变输入历史。
static func serialize(history: Array, last_generated_day_index: int = -1) -> Dictionary:
	if last_generated_day_index < -1:
		return _failure("invalid_last_generated_day")
	var normalized := _normalize_reports(history)
	var reports: Array = normalized.reports
	var newest_day := int(reports[0].get("day_index", -1)) if not reports.is_empty() else -1
	var watermark := maxi(last_generated_day_index, newest_day)
	var encoded: Array = []
	for report in reports:
		var snapshot: Dictionary = report.duplicate(true)
		snapshot["report_id"] = _report_id(int(snapshot.day_index))
		encoded.append(snapshot)
	return {
		"ok": true,
		"payload": {
			"storage_version": STORAGE_VERSION,
			"last_generated_day_index": watermark,
			"reports": encoded,
		},
		"warnings": normalized.warnings,
		"reason": "serialized",
	}


## 从 payload 恢复日报历史。
## 支持无 storage_version 的早期草案 payload（v0）；未来版本拒绝降级读取。
static func deserialize(payload: Variant) -> Dictionary:
	if not payload is Dictionary:
		return _failure("invalid_payload")
	var raw: Dictionary = payload
	if raw.is_empty():
		return _success([], -1, ["empty_payload"])
	var version := int(raw.get("storage_version", 0))
	if version > STORAGE_VERSION:
		return _failure("unsupported_future_version")
	if version < 0:
		return _failure("invalid_storage_version")
	if version == 0 and not raw.has("reports"):
		return _success([], -1, ["legacy_payload_without_reports"])
	if not raw.has("reports") or not raw.reports is Array:
		return _failure("invalid_reports")
	var raw_watermark: Variant = raw.get("last_generated_day_index", -1)
	if not (raw_watermark is int) or int(raw_watermark) < -1:
		return _failure("invalid_last_generated_day")
	var normalized := _normalize_reports(raw.reports)
	var reports: Array = normalized.reports
	var newest_day := int(reports[0].get("day_index", -1)) if not reports.is_empty() else -1
	var watermark := maxi(int(raw_watermark), newest_day)
	return _success(reports, watermark, normalized.warnings)


static func _normalize_reports(raw_reports: Array) -> Dictionary:
	var by_day: Dictionary = {}
	var warnings: Array = []
	for raw in raw_reports:
		if not raw is Dictionary or not raw.has("day_index"):
			warnings.append("skipped_invalid_report")
			continue
		var day_value: Variant = raw.day_index
		if not (day_value is int) or int(day_value) < 0:
			warnings.append("skipped_invalid_day_index")
			continue
		var day_index := int(day_value)
		var expected_id := _report_id(day_index)
		if raw.has("report_id") and String(raw.report_id) != expected_id:
			warnings.append("skipped_mismatched_report_id")
			continue
		if by_day.has(day_index):
			warnings.append("skipped_duplicate_day")
			continue
		var snapshot: Dictionary = raw.duplicate(true)
		snapshot["day_index"] = day_index
		snapshot["report_id"] = expected_id
		snapshot["is_read"] = bool(snapshot.get("is_read", false))
		by_day[day_index] = snapshot
	var reports: Array = by_day.values()
	reports.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.day_index) > int(b.day_index)
	)
	if reports.size() > MAX_REPORTS:
		reports.resize(MAX_REPORTS)
		warnings.append("trimmed_to_five_reports")
	return {"reports": reports, "warnings": warnings}


static func _report_id(day_index: int) -> String:
	return "daily_report:%d" % day_index


static func _success(reports: Array, watermark: int, warnings: Array) -> Dictionary:
	return {
		"ok": true,
		"history": reports,
		"last_generated_day_index": watermark,
		"warnings": warnings,
		"reason": "deserialized",
	}


static func _failure(reason: String) -> Dictionary:
	return {
		"ok": false,
		"history": [],
		"last_generated_day_index": -1,
		"warnings": [reason],
		"reason": reason,
	}
