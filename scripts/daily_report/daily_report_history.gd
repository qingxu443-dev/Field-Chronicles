extends RefCounted
## Daily Report History
## 独立、纯内存的日报历史管理核心。当前不接入 Autoload / TimeManager / SaveManager。
## 持久化结构已由 Storage 与 SaveManager v18 日报块固定。

const MAX_REPORTS := 5


## 将一份已构建的日报快照加入历史。
## 报告必须携带累计游戏日 day_index；同一天重复提交时保持首份快照不变。
## 返回 {ok, inserted, history, removed_day_indices, reason}。
static func append_report(history: Array, report: Dictionary, limit: int = MAX_REPORTS) -> Dictionary:
	if limit <= 0:
		return _result(false, false, [], [], "invalid_limit")
	if not report.has("day_index"):
		return _result(false, false, _copy_history(history, limit), [], "missing_day_index")
	var day_index := int(report.get("day_index", -1))
	if day_index < 0:
		return _result(false, false, _copy_history(history, limit), [], "invalid_day_index")

	var next_history := _copy_history(history, 2147483647)
	for existing in next_history:
		if int(existing.get("day_index", -1)) == day_index:
			return _result(true, false, _copy_history(next_history, limit), [], "duplicate_day")

	var snapshot := report.duplicate(true)
	snapshot["day_index"] = day_index
	snapshot["is_read"] = bool(snapshot.get("is_read", false))
	next_history.append(snapshot)
	next_history.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("day_index", -1)) > int(b.get("day_index", -1))
	)

	var removed: Array = []
	while next_history.size() > limit:
		var old: Dictionary = next_history.pop_back()
		removed.append(int(old.get("day_index", -1)))
	return _result(true, true, next_history, removed, "inserted")


## 将指定日报标记为已读。重复标记不会覆盖第一次阅读时间。
static func mark_read(history: Array, day_index: int, read_at_world_minutes: int = -1) -> Dictionary:
	var next_history := _copy_history(history, 2147483647)
	for report in next_history:
		if int(report.get("day_index", -1)) != day_index:
			continue
		if bool(report.get("is_read", false)):
			return {"ok": true, "changed": false, "history": next_history, "reason": "already_read"}
		report["is_read"] = true
		if read_at_world_minutes >= 0:
			report["read_at_world_minutes"] = read_at_world_minutes
		return {"ok": true, "changed": true, "history": next_history, "reason": "marked_read"}
	return {"ok": false, "changed": false, "history": next_history, "reason": "report_not_found"}


## 返回指定日期的深拷贝，调用方不能通过返回值改写历史快照。
static func get_report(history: Array, day_index: int) -> Dictionary:
	for raw in history:
		if raw is Dictionary and int(raw.get("day_index", -1)) == day_index:
			return (raw as Dictionary).duplicate(true)
	return {}


static func unread_count(history: Array) -> int:
	var count := 0
	for raw in history:
		if raw is Dictionary and not bool(raw.get("is_read", false)):
			count += 1
	return count


static func _copy_history(history: Array, limit: int) -> Array:
	var out: Array = []
	var seen: Dictionary = {}
	for raw in history:
		if not raw is Dictionary or not raw.has("day_index"):
			continue
		var day_index := int(raw.get("day_index", -1))
		if day_index < 0 or seen.has(day_index):
			continue
		seen[day_index] = true
		out.append((raw as Dictionary).duplicate(true))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("day_index", -1)) > int(b.get("day_index", -1))
	)
	if limit >= 0 and out.size() > limit:
		out.resize(limit)
	return out


static func _result(ok: bool, inserted: bool, history: Array, removed: Array, reason: String) -> Dictionary:
	return {
		"ok": ok,
		"inserted": inserted,
		"history": history,
		"removed_day_indices": removed,
		"reason": reason,
	}
