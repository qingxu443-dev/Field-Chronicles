extends Node
## D8 农场日记：只记录玩家真实做过的事（不根据界面展示推断完成）。
## 重要事件单条记录；高频事件按「天 + 类型 + 来源」汇总，避免每次浇水都写一条。
## 排序以世界时间 + 稳定事件 ID 为准；文本用 key + payload 存，不把长文本写进存档。

signal journal_changed

const SAVE_BLOCK_VERSION := 1
const PAYLOAD_VERSION := 1
const MAX_EVENTS := 400      # 单条事件上限（超出丢最旧）
const MAX_DAILY := 240       # 每日汇总上限（超出丢最旧）

var events: Array = []        # 单条重要事件
var daily: Dictionary = {}    # "day|type|source" -> 汇总事件
var _seq: int = 0


func _ready() -> void:
	call_deferred("_connect_sources")


func _connect_sources() -> void:
	if not TimeManager.season_started.is_connected(_on_season_started):
		TimeManager.season_started.connect(_on_season_started)
	if not NpcManager.dialogue_completed.is_connected(_on_dialogue_completed):
		NpcManager.dialogue_completed.connect(_on_dialogue_completed)
	if not NpcManager.quest_changed.is_connected(_on_quest_changed):
		NpcManager.quest_changed.connect(_on_quest_changed)


# ---------------------------------------------------------------- 写入
## 记录一条日记。important=false 时进「按日汇总」；dedupe_key 相同则只记一次。
func log_event(event_type: String, summary_key: String, payload: Dictionary = {},
		source_id: String = "", important: bool = true, dedupe_key: String = "") -> Dictionary:
	if dedupe_key != "":
		var old := find_dedupe(dedupe_key)
		if not old.is_empty():
			return old
	_seq += 1
	var entry := {
		"journal_event_id": "j_%06d" % _seq,
		"event_type": event_type,
		"world_minutes": int(TimeManager.world_minutes_total),
		"day_index": int(TimeManager.day_index),
		"season_id": int(TimeManager.season),
		"source_id": source_id,
		"summary_key": summary_key,
		"payload_version": PAYLOAD_VERSION,
		"dedupe_key": dedupe_key,
		"payload": payload.duplicate(true),
		"count": 1,
	}
	if important:
		events.append(entry)
		if events.size() > MAX_EVENTS:
			events = events.slice(events.size() - MAX_EVENTS, events.size())
	else:
		var key := "%d|%s|%s" % [int(TimeManager.day_index), event_type, source_id]
		if daily.has(key):
			var d: Dictionary = daily[key]
			d["count"] = int(d.get("count", 1)) + 1
			d["last_minutes"] = int(TimeManager.world_minutes_total)
			d["count_total"] = int(d.get("count_total", 1)) + int(payload.get("count", 1))
		else:
			entry["daily_key"] = key
			entry["count_total"] = int(payload.get("count", 1))
			entry["first_minutes"] = entry["world_minutes"]
			entry["last_minutes"] = entry["world_minutes"]
			daily[key] = entry
		_trim_daily()
	journal_changed.emit()
	return entry


func _trim_daily() -> void:
	if daily.size() <= MAX_DAILY:
		return
	var keys: Array = daily.keys()
	keys.sort_custom(func(a, b): return int(daily[a].get("last_minutes", 0)) < int(daily[b].get("last_minutes", 0)))
	for i in range(keys.size() - MAX_DAILY):
		daily.erase(keys[i])


func find_dedupe(dedupe_key: String) -> Dictionary:
	if dedupe_key == "":
		return {}
	for e in events:
		if String(e.get("dedupe_key", "")) == dedupe_key:
			return e
	for k in daily:
		if String(daily[k].get("dedupe_key", "")) == dedupe_key:
			return daily[k]
	return {}


func has_dedupe(dedupe_key: String) -> bool:
	return not find_dedupe(dedupe_key).is_empty()


# ---------------------------------------------------------------- 真实行为入口
func note_planted(crop_id: String) -> void:
	if crop_id == "":
		return
	var nm := _crop_name(crop_id)
	var first_key := "plant_first:%s" % crop_id
	if not has_dedupe(first_key):
		log_event("plant", "plant_first", {"a": nm}, crop_id, true, first_key)
	else:
		log_event("plant", "plant", {"a": nm}, crop_id, false)
	CodexManager.discover("crop", crop_id, "播种")


func note_harvested(crop_id: String, amount: int = 1) -> void:
	if crop_id == "":
		return
	var nm := _crop_name(crop_id)
	var first_key := "harvest_first:%s" % crop_id
	if not has_dedupe(first_key):
		log_event("harvest", "harvest_first", {"a": nm, "count": amount}, crop_id, true, first_key)
	else:
		log_event("harvest", "harvest", {"a": nm, "count": amount}, crop_id, false)
	CodexManager.discover("crop", crop_id, "收获")
	CodexManager.add_fact("crop", crop_id, "harvest_count", amount)


func note_research(project_title: String, project_id: String) -> void:
	log_event("research", "research_done", {"a": project_title}, project_id, true, "research:%s" % project_id)


## 事件计数：给研究的前置「行为记录」用，只数真实发生过的事件
func count_of_type(event_type: String) -> int:
	var total := 0
	for e in events:
		if String(e.get("event_type", "")) == event_type:
			total += int(e.get("count", 1))
	for k in daily:
		var d: Dictionary = daily[k]
		if String(d.get("event_type", "")) == event_type:
			total += int(d.get("count", 1))
	return total


# ---------------------------------------------------------------- 查询
## 过滤条件：season / day_index / event_type / important；按世界时间 + 事件 ID 升序
func timeline(filters: Dictionary = {}) -> Array:
	var out: Array = []
	for e in events:
		if _match(e, filters):
			out.append(e)
	for k in daily:
		var d: Dictionary = daily[k]
		if _match(d, filters):
			out.append(d)
	out.sort_custom(_sort_before)
	return out


func _match(e: Dictionary, f: Dictionary) -> bool:
	if f.has("season") and int(e.get("season_id", -1)) != int(f["season"]):
		return false
	if f.has("day_index") and int(e.get("day_index", -1)) != int(f["day_index"]):
		return false
	if f.has("event_type") and String(e.get("event_type", "")) != String(f["event_type"]):
		return false
	if f.has("important"):
		var is_single := e.has("journal_event_id") and not e.has("daily_key")
		if bool(f["important"]) != is_single:
			return false
	return true


func _sort_before(a: Dictionary, b: Dictionary) -> bool:
	var ta := int(a.get("world_minutes", 0))
	var tb := int(b.get("world_minutes", 0))
	if ta != tb:
		return ta < tb
	return String(a.get("journal_event_id", "")) < String(b.get("journal_event_id", ""))


func recent(n: int = 12) -> Array:
	var all := timeline({})
	if all.size() <= n:
		all.reverse()
		return all
	var tail: Array = all.slice(all.size() - n, all.size())
	tail.reverse()
	return tail


func describe(e: Dictionary) -> String:
	var p: Dictionary = e.get("payload", {})
	var a := String(p.get("a", ""))
	var n := int(e.get("count_total", p.get("count", 1)))
	var text := ""
	match String(e.get("summary_key", "")):
		"plant_first":
			text = "第一次种下%s" % a
		"plant":
			text = "播种%s" % a
		"harvest_first":
			text = "第一次收获%s ×%d" % [a, n]
		"harvest":
			text = "收获%s ×%d" % [a, n]
		"season_started":
			text = "进入%s季" % a
		"research_done":
			text = "完成研究「%s」" % a
		"dialogue_important":
			text = "和%s有了一次重要的交谈" % a
		"quest_done":
			text = "完成委托「%s」" % a
		"order_accepted":
			text = "接下了收购订单「%s」" % a
		"order_done":
			text = "交付收购订单「%s」，拿到 %s" % [a, EconomyManager.format_money(int(p.get("b", 0)))]
		"production_done":
			text = "加工完成「%s」" % a
		"order_expired":
			text = "收购订单「%s」到期作废" % a
		"order_cancelled":
			text = "取消了收购订单「%s」" % a
		"pet_met":
			text = "第一次和%s打了招呼" % a
		"pet_fed_first":
			text = "第一次喂%s吃东西" % a
		"pet_fed":
			text = "喂了%s" % a
		"pet_pet":
			text = "陪%s待了一会儿" % a
		"pet_played":
			text = "陪%s玩了一阵" % a
		"build_done":
			text = "建成或升级了%s" % a
		_:
			text = String(e.get("summary_key", "事件"))
	var c := int(e.get("count", 1))
	if c > 1:
		text = "%s（当日 %d 次）" % [text, c]
	return text


func time_label(e: Dictionary) -> String:
	var wm := int(e.get("world_minutes", 0))
	var season := clampi(int(e.get("season_id", 0)), 0, 3)
	var season_span := TimeManager.DAYS_PER_SEASON * TimeManager.MINUTES_PER_DAY
	var day_of_season := int(floor(float(wm % season_span) / float(TimeManager.MINUTES_PER_DAY))) + 1
	var minute_of_day := wm % TimeManager.MINUTES_PER_DAY
	return "%s季第%d天 %02d:%02d" % [TimeManager.SEASON_NAMES[season], day_of_season,
		int(minute_of_day / 60), minute_of_day % 60]


func _crop_name(crop_id: String) -> String:
	var def := CropManager.get_def(crop_id)
	return String(def.get("name", crop_id))


# ---------------------------------------------------------------- 信号源（真实事件）
func _on_season_started(season: int) -> void:
	var nm := String(TimeManager.SEASON_NAMES[clampi(season, 0, 3)])
	log_event("season", "season_started", {"a": nm}, "season_%d" % season, true,
		"season:%d:%d" % [int(TimeManager.day_index), season])


func _on_dialogue_completed(npc_id: String, dialogue_id: String) -> void:
	log_event("dialogue", "dialogue_important", {"a": NpcManager.display_name(npc_id)}, npc_id, true,
		"dialogue:%s:%s" % [npc_id, dialogue_id])


func _on_quest_changed(quest_id: String, state: String) -> void:
	if state != "COMPLETED":
		return
	var title := String(NpcManager.quest_def(quest_id).get("title", quest_id))
	log_event("quest", "quest_done", {"a": title}, quest_id, true, "quest:%s" % quest_id)


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"version": SAVE_BLOCK_VERSION,
		"seq": _seq,
		"events": events.duplicate(true),
		"daily": daily.duplicate(true),
	}


func deserialize(d: Dictionary) -> void:
	events = []
	daily = {}
	_seq = 0
	if typeof(d) != TYPE_DICTIONARY:
		journal_changed.emit()
		return
	for e in d.get("events", []):
		if typeof(e) == TYPE_DICTIONARY:
			events.append(_sanitize(e))
	var dd: Dictionary = d.get("daily", {}) if typeof(d.get("daily", {})) == TYPE_DICTIONARY else {}
	for k in dd:
		if typeof(dd[k]) == TYPE_DICTIONARY:
			daily[String(k)] = _sanitize(dd[k])
	_seq = int(d.get("seq", events.size()))
	journal_changed.emit()


func _sanitize(e: Dictionary) -> Dictionary:
	var out := e.duplicate(true)
	out["journal_event_id"] = String(out.get("journal_event_id", "j_000000"))
	out["event_type"] = String(out.get("event_type", ""))
	out["world_minutes"] = int(out.get("world_minutes", 0))
	out["day_index"] = int(out.get("day_index", 0))
	out["season_id"] = int(out.get("season_id", 0))
	out["source_id"] = String(out.get("source_id", ""))
	out["summary_key"] = String(out.get("summary_key", ""))
	out["payload_version"] = int(out.get("payload_version", 1))
	out["dedupe_key"] = String(out.get("dedupe_key", ""))
	out["count"] = int(out.get("count", 1))
	if typeof(out.get("payload", {})) != TYPE_DICTIONARY:
		out["payload"] = {}
	return out


func reset_new_game() -> void:
	events = []
	daily = {}
	_seq = 0
	journal_changed.emit()
