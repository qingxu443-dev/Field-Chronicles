extends Node
## 村镇节庆（Alderbrook 04 号规格的节庆部分，最小闭环）
## 只做「当天限定、广场开摊、交祭品、给回礼」这一条线：
## 节庆不是每天都能碰上的商店，错过了就得等明年——这是它和委托最大的区别。
## 祭品的成色判定复用委托那套批次口径，不另造规则。

const FESTIVALS_PATH := "res://data/festivals.json"

var festivals: Array = []
var _by_id: Dictionary = {}
var _loaded := false

## {festival_id: {year: {"delivered": {item: n}, "rewarded": bool}}}
var state: Dictionary = {}

var festival_changed := Signal()


func _ready() -> void:
	ensure_loaded()


func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var f := FileAccess.open(FESTIVALS_PATH, FileAccess.READ)
	if f == null:
		push_error("[festival] 读不到 %s" % FESTIVALS_PATH)
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var raw: Dictionary = parsed
	var list: Array = raw.get("festivals", [])
	for e in list:
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = e
		var id := String(d.get("id", ""))
		if id == "":
			continue
		festivals.append(d)
		_by_id[id] = d


func ids() -> Array:
	ensure_loaded()
	return _by_id.keys()


func get_def(festival_id: String) -> Dictionary:
	ensure_loaded()
	return (_by_id.get(festival_id, {}) as Dictionary).duplicate(true)


## 今天是不是这个节庆的日子（只看季节与季节内第几天，不看钟点）
func is_today(festival_id: String) -> bool:
	var d := get_def(festival_id)
	if d.is_empty():
		return false
	return int(d.get("season", -1)) == int(TimeManager.season) and int(d.get("day", -1)) == int(TimeManager.day)


## 今天有哪个节庆（没有就返回空字典）
func today() -> Dictionary:
	for e in festivals:
		var d: Dictionary = e
		if is_today(String(d.get("id", ""))):
			return d.duplicate(true)
	return {}


## 摊子开了没有：得是当天，还得在开放时段内。收摊以后当天不能补交
func is_open(festival_id: String) -> bool:
	var d := get_def(festival_id)
	if d.is_empty() or not is_today(festival_id):
		return false
	var minute := int(TimeManager.total_minutes)
	return minute >= int(d.get("open_minute", 480)) and minute < int(d.get("close_minute", 1140))


## 今天还有没有能摆的摊（村镇场景据此生成交互点）
func has_stall_today() -> bool:
	var t := today()
	if t.is_empty():
		return false
	return is_open(String(t.get("id", "")))


func _year_state(festival_id: String) -> Dictionary:
	ensure_loaded()
	var year := int(TimeManager.year)
	if not state.has(festival_id):
		state[festival_id] = {}
	var by_year: Dictionary = state[festival_id]
	if not by_year.has(year):
		by_year[year] = {"delivered": {}, "rewarded": false}
	return by_year[year]


func delivered(festival_id: String, item_id: String) -> int:
	var st := _year_state(festival_id)
	return int((st.get("delivered", {}) as Dictionary).get(item_id, 0))


func rewarded(festival_id: String) -> bool:
	return bool(_year_state(festival_id).get("rewarded", false))


## 祭品清单的一行：要多少、交了多少、够不够（带成色门槛的写明门槛）
func offering_lines(festival_id: String) -> Array:
	var d := get_def(festival_id)
	var need: Dictionary = d.get("offering", {})
	var qs: Dictionary = d.get("min_quality", {})
	var out: Array = []
	for item_id in need.keys():
		var want := int(need[item_id])
		var got := delivered(festival_id, String(item_id))
		var minq := String(qs.get(String(item_id), ""))
		out.append({
			"item": String(item_id),
			"name": InventoryManager.item_name(String(item_id)),
			"want": want,
			"got": got,
			"min_quality": minq,
			"min_quality_name": InventoryManager.quality_display(minq) if minq != "" else "",
			"done": got >= want,
			"have": InventoryManager.get_count(String(item_id)),
		})
	return out


## 交一家的祭品：数量按需求一次交齐；带门槛的只认达标批次，低档货不算数也不会被扣
func deliver(festival_id: String, item_id: String) -> Dictionary:
	var d := get_def(festival_id)
	if d.is_empty():
		return {"ok": false, "code": "FESTIVAL_UNKNOWN", "message": "没有这个节庆"}
	if not is_today(festival_id):
		return {"ok": false, "code": "FESTIVAL_NOT_TODAY", "message": "%s不在今天" % String(d.get("name", festival_id))}
	if not is_open(festival_id):
		return {"ok": false, "code": "FESTIVAL_CLOSED", "message": "摊子已经收了，明年再来"}
	if rewarded(festival_id):
		return {"ok": false, "code": "FESTIVAL_DONE", "message": "今年的席已经开了，你的那份摆上去了"}
	var need: Dictionary = d.get("offering", {})
	if not need.has(item_id):
		return {"ok": false, "code": "NOT_OFFERING", "message": "这一样不收"}
	var want := int(need[item_id])
	var got := delivered(festival_id, item_id)
	if got >= want:
		return {"ok": false, "code": "ALREADY", "message": "这一样已经交齐了"}
	var lack := want - got
	var qs: Dictionary = d.get("min_quality", {})
	var minq := String(qs.get(item_id, ""))
	var have := 0
	if minq == "":
		have = InventoryManager.get_count(item_id)
	else:
		have = InventoryManager.quality_count_at_least("bag", item_id, minq)
	if have < lack:
		var extra := ""
		if minq != "":
			extra = "（要%s以上，够档的只有 %d）" % [InventoryManager.quality_display(minq), have]
		return {"ok": false, "code": "SHORT", "message": "还差 %d 份%s%s" % [lack, InventoryManager.item_name(item_id), extra]}
	var removed := 0
	if minq == "":
		removed = InventoryManager.remove_item(item_id, lack)
	else:
		removed = InventoryManager.remove_at_least("bag", item_id, lack, minq)
	if removed != lack:
		# 理论上不会：上面已经确认过数量；真发生就补回去，绝不吃东西
		if removed > 0:
			InventoryManager.add_item(item_id, removed)
		return {"ok": false, "code": "ATOMIC_FAILED", "message": "没交成，东西退回去了"}
	var st := _year_state(festival_id)
	var dl: Dictionary = st.get("delivered", {})
	dl[item_id] = got + lack
	st["delivered"] = dl
	state[festival_id][int(TimeManager.year)] = st
	festival_changed.emit()
	var rmsg := "%s 交齐了 %d 份%s" % [String(d.get("name", festival_id)), lack, InventoryManager.item_name(item_id)]
	if _all_delivered(festival_id):
		var grant := _grant_reward(festival_id, d)
		if bool(grant.get("ok", false)):
			rmsg = "%s，长桌开席了——%s" % [rmsg, String(grant.get("message", ""))]
		else:
			rmsg = "%s，但回礼没发成：%s" % [rmsg, String(grant.get("message", ""))]
	return {"ok": true, "code": "OK", "message": rmsg}


func _all_delivered(festival_id: String) -> bool:
	var need: Dictionary = get_def(festival_id).get("offering", {})
	for item_id in need.keys():
		if delivered(festival_id, String(item_id)) < int(need[item_id]):
			return false
	return true


func _grant_reward(festival_id: String, d: Dictionary) -> Dictionary:
	var st := _year_state(festival_id)
	if bool(st.get("rewarded", false)):
		return {"ok": false, "message": "已经发过了"}
	var reward: Dictionary = d.get("reward", {})
	var money := int(reward.get("money", 0))
	var rep := int(reward.get("reputation", 0))
	if money > 0:
		EconomyManager.earn(money)
	if rep > 0:
		# 事件按"节庆:年份"记一次，换年再办还能再拿；同一年重复调用会被账本挡掉
		ReputationManager.award("festival:%s:%d" % [festival_id, int(TimeManager.year)],
			"节庆：%s" % String(d.get("name", festival_id)), rep)
	var got_items: Array = []
	var items: Dictionary = reward.get("items", {})
	for item_id in items.keys():
		var n := InventoryManager.add_item(String(item_id), int(items[item_id]))
		if n > 0:
			got_items.append("%s×%d" % [InventoryManager.item_name(String(item_id)), n])
	st["rewarded"] = true
	state[festival_id][int(TimeManager.year)] = st
	festival_changed.emit()
	var parts: Array = []
	if money > 0:
		parts.append("%d 金" % money)
	if rep > 0:
		parts.append("声望 +%d" % rep)
	if not got_items.is_empty():
		parts.append("、".join(PackedStringArray(got_items)))
	return {"ok": true, "message": "回礼：%s" % "，".join(PackedStringArray(parts))}


func reset_new_game() -> void:
	state.clear()
	festival_changed.emit()


func serialize() -> Dictionary:
	return {"state": state.duplicate(true)}


func deserialize(d: Dictionary) -> void:
	state.clear()
	if typeof(d) != TYPE_DICTIONARY:
		return
	var raw: Variant = d.get("state", {})
	if typeof(raw) != TYPE_DICTIONARY:
		return
	for fid in (raw as Dictionary).keys():
		var by_year: Variant = (raw as Dictionary)[fid]
		if typeof(by_year) != TYPE_DICTIONARY:
			continue
		state[String(fid)] = (by_year as Dictionary).duplicate(true)
	festival_changed.emit()
