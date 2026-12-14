extends Node
## 农场历程账本（MilestoneLedger，FarmSave 级）。
##
## 只记"这座农场发生过什么"：第一次收获、第一笔订单、第一次剪毛、鱼塘第一次起鱼……
## 条目一旦解锁不会消失，也不随重复操作重复追加（按 id 去重）。
## 声望经验由 ReputationManager 负责，这里不参与数值结算。

signal milestone_unlocked(id: String, title: String)

const VERSION := 1

var entries: Dictionary = {}

func reset_new_game() -> void:
	entries = {}

## 解锁一条历程。返回 true 表示这次是新解锁（可用于触发声望/提示）。
func unlock(id: String, title: String, detail: String = "", kind: String = "general") -> bool:
	if id == "" or entries.has(id):
		return false
	entries[id] = {
		"id": id,
		"title": title,
		"detail": detail,
		"kind": kind,
		"day": int(TimeManager.day_index),
		"year": int(TimeManager.year),
		"season": int(TimeManager.season),
		"world_minutes": int(TimeManager.world_minutes_total)
	}
	milestone_unlocked.emit(id, title)
	return true

func has(id: String) -> bool:
	return entries.has(id)

func count() -> int:
	return entries.size()

## 按时间顺序（最早的在前）给 UI。
func ordered() -> Array:
	var arr: Array = []
	for k in entries.keys():
		arr.append((entries[k] as Dictionary).duplicate(true))
	arr.sort_custom(func(a, b):
		return int(a.get("world_minutes", 0)) < int(b.get("world_minutes", 0)))
	return arr

func serialize() -> Dictionary:
	return {"version": VERSION, "entries": entries.duplicate(true)}

func deserialize(d: Dictionary) -> void:
	if d.is_empty():
		reset_new_game()
		return
	var raw = d.get("entries", {})
	entries = (raw as Dictionary).duplicate(true) if typeof(raw) == TYPE_DICTIONARY else {}