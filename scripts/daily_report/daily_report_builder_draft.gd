extends RefCounted
## Daily Report Builder Draft
## 纯函数式日报快照构建器。输入必须是适配层整理后的真实数据；不访问任何 Autoload 或业务管理器。
## 此输入契约仍是 DR-1 提案，不代表 P1 已冻结。

const SCHEMA_VERSION := 1
const MAX_HIGHLIGHTS := 3


static func build_report(report_day_index: int, generated_at_world_minutes: int, source: Dictionary) -> Dictionary:
	if report_day_index < 0 or generated_at_world_minutes < 0:
		return _failure("invalid_time")
	if not _valid_source_arrays(source):
		return _failure("invalid_source")

	var transactions := _entries_for_day(source.get("transactions", []), report_day_index)
	var harvests := _entries_for_day(source.get("harvests", []), report_day_index)
	var stall_sales := _entries_for_day(source.get("stall_sales", []), report_day_index)
	var market_changes := _entries_for_day(source.get("market_changes", []), report_day_index)
	var events := _entries_for_day(source.get("events", []), report_day_index)
	var orders := _copy_dict_entries(source.get("orders", []))

	var income := 0
	var expense := 0
	for entry in transactions:
		var delta := int(entry.get("delta_alf", 0))
		if delta > 0:
			income += delta
		elif delta < 0:
			expense += absi(delta)

	var harvest_quantity := 0
	for entry in harvests:
		harvest_quantity += maxi(0, int(entry.get("quantity", 0)))

	var sold_quantity := 0
	for entry in stall_sales:
		sold_quantity += maxi(0, int(entry.get("quantity", 0)))

	var report := {
		"schema_version": SCHEMA_VERSION,
		"day_index": report_day_index,
		"generated_at_world_minutes": generated_at_world_minutes,
		"summary": {
			"income_alf": income,
			"expense_alf": expense,
			"net_alf": income - expense,
			"harvest_quantity": harvest_quantity,
			"stall_sold_quantity": sold_quantity,
		},
		"sections": {
			"transactions": transactions,
			"harvests": harvests,
			"orders_at_generation": orders,
			"market_changes": market_changes,
			"stall_sales": stall_sales,
			"events": events,
		},
		"highlights": _build_highlights(events, report_day_index),
		"data_quality": source.data_quality.duplicate(true),
		"is_read": false,
	}
	return {"ok": true, "report": report, "reason": "built"}


static func _valid_source_arrays(source: Dictionary) -> bool:
	var required_fields := {
		"transactions": ["day_index", "delta_alf"],
		"harvests": ["day_index", "quantity"],
		"stall_sales": ["day_index", "quantity"],
		"market_changes": ["day_index", "item_id", "previous_unit", "current_unit"],
		"events": ["day_index", "event_id", "message_key"],
		"orders": ["order_id"],
	}
	for key in required_fields:
		if not source.has(key):
			return false
		var collection: Variant = source[key]
		if not collection is Array:
			return false
		for raw_entry in collection:
			if not raw_entry is Dictionary:
				return false
			for field in required_fields[key]:
				if not (raw_entry as Dictionary).has(field):
					return false
	if not source.has("data_quality") or not source.data_quality is Dictionary:
		return false
	var quality: Dictionary = source.data_quality
	if String(quality.get("status", "")) not in ["complete", "partial"]:
		return false
	if not quality.get("sources", {}) is Dictionary or not quality.get("warnings", []) is Array:
		return false
	return true


static func _entries_for_day(raw: Variant, day_index: int) -> Array:
	var out: Array = []
	if not raw is Array:
		return out
	for value in raw:
		if not value is Dictionary:
			continue
		if int(value.get("day_index", -1)) != day_index:
			continue
		out.append((value as Dictionary).duplicate(true))
	return out


static func _copy_dict_entries(raw: Variant) -> Array:
	var out: Array = []
	if not raw is Array:
		return out
	for value in raw:
		if value is Dictionary:
			out.append((value as Dictionary).duplicate(true))
	return out


static func _build_highlights(events: Array, day_index: int) -> Array:
	var candidates: Array = []
	var seen: Dictionary = {}
	for event in events:
		var event_id := String(event.get("event_id", ""))
		var message_key := String(event.get("message_key", ""))
		if event_id == "" or message_key == "" or seen.has(event_id):
			continue
		seen[event_id] = true
		candidates.append({
			"event_id": event_id,
			"message_key": message_key,
			"display_text": String(event.get("display_text", "")),
			"params": (event.get("params", {}) as Dictionary).duplicate(true) if event.get("params", {}) is Dictionary else {},
			"priority": int(event.get("priority", 0)),
			"selection_key": hash("%d:%s" % [day_index, event_id]),
		})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.priority) != int(b.priority):
			return int(a.priority) > int(b.priority)
		return int(a.selection_key) < int(b.selection_key)
	)
	if candidates.size() > MAX_HIGHLIGHTS:
		candidates.resize(MAX_HIGHLIGHTS)
	return candidates


static func _failure(reason: String) -> Dictionary:
	return {"ok": false, "report": {}, "reason": reason}
