extends RefCounted
## Daily Report Source Adapter Draft
## 将现有权威系统的只读快照转换为 Builder 输入；不读取 Autoload、不写回任何业务系统。
## DR-3 提案：必须等待 P1 数据契约确认后才能接入游戏运行时。

static func adapt(report_day_index: int, snapshots: Dictionary) -> Dictionary:
	if report_day_index < 0:
		return _failure("invalid_day_index")
	if not _validate_snapshots(snapshots):
		return _failure("invalid_snapshots")

	var ledger: Array = snapshots.get("ledger_entries", [])
	var journal: Array = snapshots.get("journal_entries", [])
	var trades: Array = snapshots.get("market_trade_entries", [])
	var quotes: Array = snapshots.get("quote_history_entries", [])
	var orders: Array = snapshots.get("order_views", [])

	var transactions := _map_transactions(ledger)
	var harvests := _map_harvests(journal, report_day_index)
	var stall_sales := _map_stall_sales(trades)
	var market_changes := _map_market_changes(quotes, report_day_index)
	var events := _map_journal_events(journal, snapshots.get("journal_descriptions", {}))

	return {
		"ok": true,
		"source": {
			"transactions": transactions,
			"harvests": harvests,
			"stall_sales": stall_sales,
			"market_changes": market_changes,
			"events": events,
			"orders": _map_orders(orders),
			"data_quality": _build_data_quality(snapshots.source_quality),
		},
		"reason": "adapted",
	}


static func _validate_snapshots(snapshots: Dictionary) -> bool:
	var keys := ["ledger_entries", "journal_entries", "market_trade_entries", "quote_history_entries", "order_views"]
	for key in keys:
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
		var status := String(snapshots.source_quality[key].get("status", ""))
		if status not in ["complete", "partial", "unknown"]:
			return false
		if snapshots.source_quality[key].has("count") and int(snapshots.source_quality[key].count) < 0:
			return false
	return true


static func _build_data_quality(source_quality: Dictionary) -> Dictionary:
	var sources: Dictionary = {}
	var warnings: Array = []
	var overall_status := "complete"
	for key in source_quality:
		var item: Dictionary = source_quality[key].duplicate(true)
		sources[key] = item
		if String(item.get("status", "unknown")) != "complete":
			overall_status = "partial"
			var warning := String(item.get("warning", ""))
			if warning == "":
				warning = "%s 数据来源未能确认完整性。" % String(key)
			warnings.append(warning)
	return {
		"status": overall_status,
		"sources": sources,
		"warnings": warnings,
	}


static func _map_transactions(entries: Array) -> Array:
	var out: Array = []
	for entry in entries:
		if not entry.has("day_index") or not entry.has("delta_alf"):
			continue
		out.append({
			"day_index": int(entry.day_index),
			"delta_alf": int(entry.delta_alf),
			"transaction_id": String(entry.get("tx_id", entry.get("ledger_id", ""))),
			"reason": String(entry.get("reason", "")),
			"ledger_id": String(entry.get("ledger_id", "")),
		})
	return out


static func _map_harvests(entries: Array, report_day_index: int) -> Array:
	var out: Array = []
	for entry in entries:
		if String(entry.get("event_type", "")) != "harvest":
			continue
		if not entry.has("day_index") or int(entry.day_index) != report_day_index:
			continue
		var payload: Dictionary = entry.get("payload", {}) if entry.get("payload", {}) is Dictionary else {}
		var quantity := int(entry.get("count_total", payload.get("count", entry.get("count", 1))))
		if quantity <= 0:
			continue
		out.append({
			"day_index": int(entry.day_index),
			"item_id": String(entry.get("source_id", "")),
			"quantity": quantity,
			"journal_event_id": String(entry.get("journal_event_id", entry.get("daily_key", ""))),
		})
	return out


static func _map_stall_sales(entries: Array) -> Array:
	var out: Array = []
	for entry in entries:
		if String(entry.get("kind", "")) != "stall":
			continue
		if not entry.has("day_index") or int(entry.get("count", 0)) <= 0:
			continue
		out.append({
			"day_index": int(entry.day_index),
			"item_id": String(entry.get("item", "")),
			"quantity": int(entry.get("count", 0)),
			"money_delta": int(entry.get("money_delta", 0)),
			"unit_price": int(entry.get("quote", {}).get("unit", 0)) if entry.get("quote", {}) is Dictionary else 0,
			"trade_id": String(entry.get("trade_id", "")),
		})
	return out


static func _map_market_changes(entries: Array, report_day_index: int) -> Array:
	var latest_by_day: Dictionary = {}
	for entry in entries:
		if not entry.has("day_index") or not entry.has("item_id") or not entry.has("unit"):
			continue
		var day := int(entry.day_index)
		if day != report_day_index and day != report_day_index - 1:
			continue
		var shop_id := String(entry.get("shop_id", ""))
		var item_id := String(entry.item_id)
		var side := String(entry.get("side", "sell"))
		var key := "%s|%s|%s|%d" % [shop_id, item_id, side, day]
		var old: Dictionary = latest_by_day.get(key, {})
		if old.is_empty() or int(entry.get("world_minutes", 0)) > int(old.get("world_minutes", 0)):
			latest_by_day[key] = entry.duplicate(true)

	var out: Array = []
	for key in latest_by_day:
		var parts := String(key).split("|")
		if parts.size() != 4 or int(parts[3]) != report_day_index:
			continue
		var shop_id := parts[0]
		var item_id := parts[1]
		var side := parts[2]
		var current: Dictionary = latest_by_day[key]
		var previous_key := "%s|%s|%s|%d" % [shop_id, item_id, side, report_day_index - 1]
		if not latest_by_day.has(previous_key):
			continue
		var previous: Dictionary = latest_by_day[previous_key]
		var previous_unit := int(previous.get("unit", 0))
		var current_unit := int(current.get("unit", 0))
		if previous_unit == current_unit:
			continue
		out.append({
			"day_index": report_day_index,
			"shop_id": shop_id,
			"shop_name": String(current.get("shop_name", shop_id)),
			"item_id": item_id,
			"side": side,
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
	return out


static func _map_journal_events(entries: Array, descriptions: Variant) -> Array:
	var description_map: Dictionary = descriptions if descriptions is Dictionary else {}
	var out: Array = []
	for entry in entries:
		if not entry.has("day_index"):
			continue
		var event_id := String(entry.get("daily_key", entry.get("journal_event_id", "")))
		var message_key := String(entry.get("summary_key", ""))
		if event_id == "" or message_key == "":
			continue
		var payload: Dictionary = entry.get("payload", {}) if entry.get("payload", {}) is Dictionary else {}
		out.append({
			"day_index": int(entry.day_index),
			"event_id": event_id,
			"message_key": message_key,
			"params": payload.duplicate(true),
			"priority": 100 if entry.has("journal_event_id") and not entry.has("daily_key") else 10,
			"display_text": String(description_map.get(event_id, description_map.get(String(entry.get("daily_key", "")), ""))),
			"event_type": String(entry.get("event_type", "")),
			"source_id": String(entry.get("source_id", "")),
			"count": int(entry.get("count_total", entry.get("count", 1))),
		})
	return out


static func _map_orders(entries: Array) -> Array:
	var out: Array = []
	for entry in entries:
		var order_id := String(entry.get("id", entry.get("order_id", "")))
		if order_id == "":
			continue
		out.append({
			"order_id": order_id,
			"title": String(entry.get("title", "")),
			"status": String(entry.get("status", "")),
			"delivered": int(entry.get("delivered", 0)),
			"need": int(entry.get("need", 0)),
			"remaining": int(entry.get("remaining", 0)),
			"deadline_day": int(entry.get("deadline_day", -1)),
			"days_left": int(entry.get("days_left", -1)),
			"reward_paid": int(entry.get("reward_paid", 0)),
		})
	return out


static func _failure(reason: String) -> Dictionary:
	return {"ok": false, "source": {}, "reason": reason}
