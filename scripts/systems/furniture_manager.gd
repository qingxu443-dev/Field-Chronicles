extends Node
## FurnitureManager —— v1.53.0「屋里的陈设」通用解锁件
## 农舍 / 仓库 / 作坊各两件：没买时室内摆木箱围挡（box_wood），买下当场换真家具并生效。
## 数据在 data/furniture.json，uid 全局唯一（house_hearth / warehouse_rack 这种）。
## 效果只有三类，都接在真实系统上：
##   slots   → 容器格位（InventoryManager 建容器时加上，买完当场加）
##   comfort → 房间舒适度（RoomStateManager.comfort 加上，影响次日精力上限）
##   sell_mult → 市场卖价倍率（MarketManager.quote 卖出侧乘上）
## 存档块 furniture 可缺省（旧档按一件没买），反序列化只认数据里定义过的 uid 且只认 true。

signal furniture_changed(room_id: String)

const DATA_PATH := "res://data/furniture.json"

var cfg: Dictionary = {}
var rooms: Dictionary = {}
var purchased: Dictionary = {}

var _loaded := false


func _ready() -> void:
	ensure_loaded()


func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		push_error("[furniture] 读不到 %s" % DATA_PATH)
		cfg = {}
		rooms = {}
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("[furniture] furniture.json 解析失败")
		cfg = {}
		rooms = {}
		return
	cfg = parsed
	rooms = {}
	var raw: Variant = cfg.get("rooms", {})
	if typeof(raw) == TYPE_DICTIONARY:
		for rid in (raw as Dictionary).keys():
			var r: Variant = (raw as Dictionary)[rid]
			if typeof(r) != TYPE_DICTIONARY:
				continue
			var items: Array = []
			for it in (r as Dictionary).get("items", []):
				if typeof(it) == TYPE_DICTIONARY and String((it as Dictionary).get("id", "")) != "":
					items.append((it as Dictionary).duplicate(true))
			rooms[String(rid)] = {"name": String((r as Dictionary).get("name", rid)), "items": items}


func reset_new_game() -> void:
	ensure_loaded()
	purchased = {}


func room_ids() -> Array:
	ensure_loaded()
	return rooms.keys()


func room_name(room_id: String) -> String:
	ensure_loaded()
	return String((rooms.get(room_id, {}) as Dictionary).get("name", room_id))


## 这一间房全部可买的陈设（带 room 字段，方便 UI 直接遍历）
func items(room_id: String) -> Array:
	ensure_loaded()
	var out: Array = []
	for it in (rooms.get(room_id, {}) as Dictionary).get("items", []):
		var d: Dictionary = (it as Dictionary).duplicate(true)
		d["room"] = room_id
		out.append(d)
	return out


func all_items() -> Array:
	ensure_loaded()
	var out: Array = []
	for rid in rooms.keys():
		out.append_array(items(String(rid)))
	return out


func room_of(uid: String) -> String:
	ensure_loaded()
	for rid in rooms.keys():
		for it in (rooms[rid] as Dictionary).get("items", []):
			if String((it as Dictionary).get("id", "")) == uid:
				return String(rid)
	return ""


func knows(uid: String) -> bool:
	return room_of(uid) != ""


func def_by_uid(uid: String) -> Dictionary:
	ensure_loaded()
	var rid := room_of(uid)
	if rid == "":
		return {}
	for it in (rooms[rid] as Dictionary).get("items", []):
		if String((it as Dictionary).get("id", "")) == uid:
			var d: Dictionary = (it as Dictionary).duplicate(true)
			d["room"] = rid
			return d
	return {}


func has(uid: String) -> bool:
	return bool(purchased.get(uid, false))


func has_in_room(room_id: String, uid: String) -> bool:
	if not has(uid):
		return false
	return room_of(uid) == room_id


func ids_in_room(room_id: String) -> Array:
	var out: Array = []
	for it in items(room_id):
		var uid := String((it as Dictionary).get("id", ""))
		if has(uid):
			out.append(uid)
	return out


## 买一件：钱不够 / 已买 / 不认识都明确拒绝，且不扣钱
func buy(uid: String) -> Dictionary:
	ensure_loaded()
	var d := def_by_uid(uid)
	if d.is_empty():
		return {"ok": false, "message": "没有这件东西"}
	if has(uid):
		return {"ok": false, "message": "「%s」已经摆在这儿了" % String(d.get("name", uid))}
	var price := int(d.get("price", 0))
	if not EconomyManager.can_afford(price):
		return {"ok": false, "message": "「%s」要 %d 金，你现在不够" % [String(d.get("name", uid)), price]}
	EconomyManager.spend(price, "furniture_%s" % uid)
	purchased[uid] = true
	_apply_slots(d)
	furniture_changed.emit(String(d.get("room", "")))
	return {"ok": true, "message": "「%s」摆好了：%s" % [String(d.get("name", uid)), String(d.get("desc", ""))],
		"price": price, "room": String(d.get("room", ""))}


## 格位类效果买完当场生效（否则要退房再进才看得到）
func _apply_slots(d: Dictionary) -> void:
	if String(d.get("effect", "")) != "slots":
		return
	var cid := String(d.get("container", ""))
	var add := int(d.get("value", 0))
	if cid == "" or add <= 0:
		return
	if InventoryManager != null and InventoryManager.has_method("add_container_slots"):
		InventoryManager.add_container_slots(cid, add)


# ---------------------------------------------------------------- 效果查询
func effect_total(effect: String) -> float:
	ensure_loaded()
	var sum := 0.0
	for uid in purchased.keys():
		if not bool(purchased[uid]):
			continue
		var d := def_by_uid(String(uid))
		if d.is_empty():
			continue
		if String(d.get("effect", "")) != effect:
			continue
		sum += float(d.get("value", 0.0))
	return sum


## 某类容器的格位加成
func slots_bonus(cid: String) -> int:
	ensure_loaded()
	var n := 0
	for uid in purchased.keys():
		if not bool(purchased[uid]):
			continue
		var d := def_by_uid(String(uid))
		if d.is_empty() or String(d.get("effect", "")) != "slots":
			continue
		if String(d.get("container", "")) == cid:
			n += int(d.get("value", 0))
	return n


## 某间房的舒适度加成
func comfort_bonus(room_id: String) -> float:
	ensure_loaded()
	var sum := 0.0
	for uid in purchased.keys():
		if not bool(purchased[uid]):
			continue
		var d := def_by_uid(String(uid))
		if d.is_empty() or String(d.get("room", "")) != room_id:
			continue
		if String(d.get("effect", "")) != "comfort":
			continue
		sum += float(d.get("value", 0.0))
	return sum


## 市场卖价倍率：1.0 + 全部 sell_mult 加成（每件给的是百分比，如 0.03）
func sell_mult() -> float:
	return 1.0 + effect_total("sell_mult")


func total_spent_value() -> int:
	var sum := 0
	for uid in purchased.keys():
		if not bool(purchased[uid]):
			continue
		sum += int(def_by_uid(String(uid)).get("price", 0))
	return sum


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {"purchased": purchased.duplicate(true)}


func deserialize(data: Variant) -> void:
	ensure_loaded()
	purchased = {}
	if typeof(data) != TYPE_DICTIONARY:
		return
	var raw: Variant = (data as Dictionary).get("purchased", {})
	if typeof(raw) != TYPE_DICTIONARY:
		return
	for k in (raw as Dictionary).keys():
		var uid := String(k)
		# 只认数据里定义过的 uid，且只认真正的 true：脏档（"yes"、1、null）一律当没买，不炸档
		if not knows(uid):
			continue
		var v: Variant = (raw as Dictionary)[uid]
		if typeof(v) == TYPE_BOOL and bool(v):
			purchased[uid] = true