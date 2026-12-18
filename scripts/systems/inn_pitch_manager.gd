extends Node
## InnPitchManager —— v1.56.0「上门推销」
##
## Fox & Thistle 是老板娘自己开的店：她每天按市价的固定折扣收几份**成菜与酒**，
## 量很小（一次最多 3 件、同一种最多 2 件），一天只收一次，钱当场结清。
## 玩法上是两步：第一次搭话听她要什么（报价），第二次搭话才成交——避免手滑。
##
## 只卖玩家手里的东西：背包（bag）与农场仓库（warehouse）。不改市场报价、不影响酒馆杯卖。
## 存档块 inn_pitch 可缺省（旧档按「今天还没推销过」读）。

signal pitch_changed

const DATA_PATH := "res://data/inn_pitch.json"
const CONTAINERS := ["bag", "warehouse"]

var cfg: Dictionary = {}
var total_units: int = 0
var total_revenue: int = 0

var _loaded := false
var _talk_day: int = -1
var _pitched_day: int = -1


func _ready() -> void:
	ensure_loaded()


func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		push_error("[inn_pitch] 读不到 %s" % DATA_PATH)
		cfg = {}
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("[inn_pitch] inn_pitch.json 解析失败")
		cfg = {}
		return
	cfg = parsed


func reset_new_game() -> void:
	ensure_loaded()
	_talk_day = -1
	_pitched_day = -1
	total_units = 0
	total_revenue = 0
	pitch_changed.emit()


# ---------------------------------------------------------------- 配置
func price_mult() -> float:
	return float(cfg.get("price_mult", 0.85))


func max_units() -> int:
	return maxi(1, int(cfg.get("max_units", 3)))


func max_per_kind() -> int:
	return maxi(1, int(cfg.get("max_per_kind", 2)))


func min_unit_price() -> int:
	return maxi(1, int(cfg.get("min_unit_price", 4)))


## 旅店营业时段：07:00–22:00（旅店 24 小时有灯，但老板娘只在白天收货）
func is_open_now() -> bool:
	var oh: Dictionary = cfg.get("open_hours", {})
	if oh.is_empty():
		return true
	var f := int(oh.get("from", 420))
	var t := int(oh.get("to", 1320))
	var now := TimeManager.total_minutes
	if t > 1440:
		return now >= f or now < (t - 1440)
	if f <= t:
		return now >= f and now < t
	return now >= f or now < t


# ---------------------------------------------------------------- 货
func is_dish(item_id: String) -> bool:
	return item_id.begins_with("food_")


func is_wine(item_id: String) -> bool:
	if TavernManager != null and TavernManager.has_method("is_wine"):
		return bool(TavernManager.is_wine(item_id))
	return item_id.begins_with("wine_")


func unit_price(item_id: String) -> int:
	var base := 0
	if EconomyManager != null and EconomyManager.has_method("sell_price"):
		base = int(EconomyManager.sell_price(item_id))
	if base <= 0:
		base = int(InventoryManager.get_def(item_id).get("price", 0))
	return maxi(min_unit_price(), int(round(float(base) * price_mult())))


## 背包与仓库里所有能拿去推销的成菜与酒（同一种合并计数）
func candidates() -> Array:
	var out: Array = []
	var seen := {}
	for cid in CONTAINERS:
		for raw in InventoryManager.list_container(String(cid)):
			var e: Dictionary = raw
			var id := String(e.get("id", ""))
			if seen.has(id):
				continue
			if not (is_dish(id) or is_wine(id)):
				continue
			var n := 0
			for c in CONTAINERS:
				n += int(InventoryManager.count_in(String(c), id))
			if n <= 0:
				continue
			seen[id] = true
			out.append({
				"item_id": id,
				"name": InventoryManager.item_name(id),
				"count": n,
				"unit_price": unit_price(id),
				"kind": "wine" if is_wine(id) else "dish",
			})
	out.sort_custom(func(a, b): return String(a.get("item_id", "")) < String(b.get("item_id", "")))
	return out


## 她要的这一趟：按营业日定种子，挑 1–2 种、总数不超过 max_units，同种不超过 max_per_kind
func plan(day: int) -> Dictionary:
	ensure_loaded()
	var empty := {"count": 0, "lines": [], "units": 0, "revenue": 0, "candidates": 0}
	if day < 0:
		return empty
	var pool := candidates()
	if pool.is_empty():
		return empty
	var rng := RandomNumberGenerator.new()
	rng.seed = day * 10007 + int(cfg.get("seed_salt", 4409))
	# 洗牌：同一天读档重算顺序一致
	var order := pool.duplicate()
	for i in range(order.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp: Variant = order[i]
		order[i] = order[j]
		order[j] = tmp
	var lines: Array = []
	var units := 0
	var revenue := 0
	var cap := max_units()
	for raw in order:
		if units >= cap:
			break
		var e: Dictionary = raw
		var want := rng.randi_range(1, max_per_kind())
		want = mini(want, mini(int(e.get("count", 0)), cap - units))
		if want <= 0:
			continue
		var unit := int(e.get("unit_price", 0))
		lines.append({
			"item_id": String(e.get("item_id", "")), "name": String(e.get("name", "")),
			"kind": String(e.get("kind", "dish")), "qty": want,
			"unit_price": unit, "revenue": unit * want,
		})
		units += want
		revenue += unit * want
	return {"count": lines.size(), "lines": lines, "units": units,
		"revenue": revenue, "candidates": pool.size()}


func preview() -> Dictionary:
	return plan(int(TimeManager.day_index))


func pitched_today() -> bool:
	return _pitched_day == int(TimeManager.day_index)


func talked_today() -> bool:
	return _talk_day == int(TimeManager.day_index)


# ---------------------------------------------------------------- 搭话
## 第一次听她报需求，第二次才成交（一天一次）
func talk() -> Dictionary:
	ensure_loaded()
	if not is_open_now():
		return {"ok": false, "stage": "closed", "text": "旅店的门开着，柜台后没人——老板娘这会儿不在。"}
	if pitched_today():
		return {"ok": false, "stage": "done",
			"text": "老板娘把账本合上：「今天这一趟已经收了，明天再来吧。」"}
	var p := preview()
	if int(p.get("units", 0)) <= 0:
		return {"ok": false, "stage": "empty",
			"text": "她看了看你的篮子：「得有做好的菜，或者一瓶像样的酒，我才好跟客人开口。」"}
	var day := int(TimeManager.day_index)
	if not talked_today():
		_talk_day = day
		pitch_changed.emit()
		return {"ok": true, "stage": "offer", "plan": p,
			"text": "%s\n她擦着手：「这几样我留给我家客人，按市价的 %d%% 收，一共 %d 金。要卖就再跟我说一声。」" % [
				_plan_text(p), int(round(price_mult() * 100.0)), int(p.get("revenue", 0))]}
	return _close(p)


func _plan_text(p: Dictionary) -> String:
	var parts: Array = []
	for raw in p.get("lines", []):
		var l: Dictionary = raw
		parts.append("%s ×%d" % [String(l.get("name", "")), int(l.get("qty", 0))])
	return "「%s」" % "、".join(parts)


## 成交：扣货、给钱、记账
func _close(p: Dictionary) -> Dictionary:
	var day := int(TimeManager.day_index)
	var got := 0
	var taken: Array = []
	for raw in p.get("lines", []):
		var l: Dictionary = raw
		var id := String(l.get("item_id", ""))
		var need := int(l.get("qty", 0))
		var got_n := 0
		for cid in CONTAINERS:
			if need <= 0:
				break
			var took := int(InventoryManager.remove_from(String(cid), id, need))
			need -= took
			got_n += took
		if got_n <= 0:
			continue
		got += got_n * int(l.get("unit_price", 0))
		taken.append({"item_id": id, "name": String(l.get("name", "")), "qty": got_n})
	if taken.is_empty():
		return {"ok": false, "stage": "empty", "text": "篮子里的东西已经不在手边了。"}
	_pitched_day = day
	total_units += got_n_total(taken)
	total_revenue += got
	EconomyManager.earn(got, "inn_pitch")
	pitch_changed.emit()
	var parts: Array = []
	for raw in taken:
		var t: Dictionary = raw
		parts.append("%s ×%d" % [String(t.get("name", "")), int(t.get("qty", 0))])
	return {"ok": true, "stage": "sold", "revenue": got, "lines": taken,
		"text": "她把%s收进后厨，数出 %d 金放在柜台上。\n「明天要是还有，再给我送一趟。」" % ["、".join(parts), got]}


func got_n_total(rows: Array) -> int:
	var n := 0
	for raw in rows:
		n += int((raw as Dictionary).get("qty", 0))
	return n


## 面板/提示用的一句话
func summary_text() -> String:
	ensure_loaded()
	if pitched_today():
		return "今天已经给旅店送过一趟了（累计 %d 件 / %d 金）" % [total_units, total_revenue]
	var p := preview()
	if int(p.get("units", 0)) <= 0:
		return "手里没有能卖给旅店的成菜或酒"
	return "旅店今天想收 %d 件，约 %d 金" % [int(p.get("units", 0)), int(p.get("revenue", 0))]


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"version": 1,
		"talk_day": _talk_day,
		"pitched_day": _pitched_day,
		"total_units": total_units,
		"total_revenue": total_revenue,
	}


func deserialize(data: Variant) -> void:
	ensure_loaded()
	_talk_day = -1
	_pitched_day = -1
	total_units = 0
	total_revenue = 0
	if typeof(data) != TYPE_DICTIONARY:
		return
	var d: Dictionary = data
	_talk_day = int(d.get("talk_day", -1))
	_pitched_day = int(d.get("pitched_day", -1))
	total_units = maxi(0, int(d.get("total_units", 0)))
	total_revenue = maxi(0, int(d.get("total_revenue", 0)))
	pitch_changed.emit()