extends Node
## TavernManager —— v1.51.0「橡木塞酒馆 · The Cork & Cask」
## 流程：买旧屋（32,000 金）→ 装修（6,000 金）→ 把装瓶的酒摆上 12 格酒墙并选定价档
##      → 每日 00:00 按夜间客流结算（每位客人 1 杯 = 1/6 瓶）→ 收入进收银台 pending_cash → 玩家手动领取。
## 酒窖 24 格只做存放（不衰减风味），酒墙 12 格每格最多 12 瓶，同格必须同酒款同品质。
## 售价 = 酒款基础价 × 品质系数 × 瓶陈适饮系数（来自 WineryManager.bottle_appraisal）× 定价档乘数。
## 存档块 tavern 可缺省（旧档按未买房），反序列化对所有字段做白名单清洗。

signal tavern_changed
signal settled(summary: Dictionary)
signal cash_collected(amount: int)

const DATA_PATH := "res://data/tavern.json"
const Q_IDS := ["UNKNOWN", "common", "good", "fine", "prime", "perfect"]
const TIER_IDS := ["budget", "market", "premium"]
const WEATHER_NAMES := ["晴", "多云", "小雨", "雷雨"]

var cfg: Dictionary = {}
var owned: bool = false
var decorated: bool = false
var wall: Array = []
var cellar: Array = []
var tier: String = "market"
var pending_cash: int = 0
var ledger: Array = []
var last_settled_day: int = -1
var total_cups: int = 0
var total_bottles: int = 0
var total_revenue: int = 0
## v1.53.0：商人客群累计（整瓶卖的酒不入杯数统计）
var total_merchant_bottles: int = 0
var total_merchant_revenue: int = 0
## v1.52.0：店内独立交互物（壁炉 / 音乐角 / 长条卡座 / 后窖酒桶架）
var interior: Dictionary = {}
## v1.55.0：议价。_talk_day/_bargain_day 记「哪一晚聊过 / 哪一晚谈过价」，跟着存档走
var _talk_day: int = -1
var _bargain_day: int = -1
var _bargain_ok: bool = false

var _loaded := false
var _day_snapshots: Dictionary = {}


func _ready() -> void:
	ensure_loaded()
	reset_new_game()
	if not TimeManager.day_started.is_connected(_on_day_started):
		TimeManager.day_started.connect(_on_day_started)
	_snapshot_day(TimeManager.day_index)


func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		push_error("[tavern] 读不到 %s" % DATA_PATH)
		cfg = {}
	else:
		var parsed: Variant = JSON.parse_string(f.get_as_text())
		f.close()
		if typeof(parsed) == TYPE_DICTIONARY:
			cfg = parsed
		else:
			push_error("[tavern] tavern.json 解析失败")
			cfg = {}
	if wall.is_empty():
		wall = _empty_slots(int(cfg.get("wall_slots", 12)))
	if cellar.is_empty():
		cellar = _empty_slots(int(cfg.get("cellar_slots", 24)))


func reset_new_game() -> void:
	ensure_loaded()
	owned = false
	decorated = false
	wall = _empty_slots(int(cfg.get("wall_slots", 12)))
	cellar = _empty_slots(int(cfg.get("cellar_slots", 24)))
	tier = "market"
	pending_cash = 0
	ledger = []
	last_settled_day = -1
	total_cups = 0
	total_bottles = 0
	total_revenue = 0
	total_merchant_bottles = 0
	total_merchant_revenue = 0
	_talk_day = -1
	_bargain_day = -1
	_bargain_ok = false
	interior = {}
	_day_snapshots.clear()
	_snapshot_day(TimeManager.day_index)
	tavern_changed.emit()


func _empty_slots(n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append({})
	return out


# ---------------------------------------------------------------- 房子
func is_owned() -> bool:
	return owned


func is_decorated() -> bool:
	return decorated


func house_price() -> int:
	return int(cfg.get("house_price", 32000))


func decor_price() -> int:
	return int(cfg.get("decor_price", 6000))


func buy_house() -> Dictionary:
	ensure_loaded()
	if owned:
		return {"ok": false, "message": "这栋屋子已经是你的了"}
	var cost := house_price()
	if not EconomyManager.can_afford(cost):
		return {"ok": false, "message": "买下旧屋要 %d 金，钱不够" % cost}
	EconomyManager.spend(cost, "tavern_house")
	owned = true
	tavern_changed.emit()
	return {"ok": true, "message": "买下炉边巷尽头的旧屋，门轴吱呀一声"}


func decorate() -> Dictionary:
	ensure_loaded()
	if not owned:
		return {"ok": false, "message": "先买下旧屋再说装修"}
	if decorated:
		return {"ok": false, "message": "已经装修过了"}
	var cost := decor_price()
	if not EconomyManager.can_afford(cost):
		return {"ok": false, "message": "装修要 %d 金，钱不够" % cost}
	EconomyManager.spend(cost, "tavern_decor")
	decorated = true
	tavern_changed.emit()
	return {"ok": true, "message": "吧台、酒墙、四张卡座都装好了，可以开张"}


func can_open() -> bool:
	return owned and decorated


# ---------------------------------------------------------------- 定价
func tier_def(id: String) -> Dictionary:
	var p: Dictionary = cfg.get("pricing", {})
	return p.get(id, {})


func tier_name(id: String) -> String:
	return String(tier_def(id).get("name", id))


func current_tier() -> String:
	return tier if TIER_IDS.has(tier) else "market"


func set_tier(id: String) -> Dictionary:
	if not TIER_IDS.has(id):
		return {"ok": false, "message": "没有这个定价档"}
	if id == current_tier():
		return {"ok": true, "message": "已经是「%s」档" % tier_name(id)}
	tier = id
	tavern_changed.emit()
	return {"ok": true, "message": "今晚按「%s」卖" % tier_name(id)}


# ---------------------------------------------------------------- 酒
func wine_ids() -> Array:
	var out: Array = []
	for raw in cfg.get("wines", []):
		out.append(String(raw))
	return out


func is_wine(item_id: String) -> bool:
	return wine_ids().has(item_id)


func wine_name(item_id: String) -> String:
	if WineryManager != null and WineryManager.cfg.get("styles", {}).has(item_id):
		return String((WineryManager.cfg["styles"][item_id] as Dictionary).get("name", item_id))
	return String(InventoryManager.get_def(item_id).get("name", item_id))


func quality_factor(quality: String) -> float:
	var m: Dictionary = cfg.get("quality_mult", {})
	var q := String(quality)
	if m.has(q):
		return float(m[q])
	return 1.0


## 基础价（不含品质与瓶陈）
func base_price(item_id: String) -> int:
	return int(InventoryManager.get_def(item_id).get("price", 0))


## 单瓶实际售价（品质 × 瓶陈 × 定价档）
func bottle_price(item_id: String, quality: String, created: int = -1) -> int:
	var p := float(base_price(item_id)) * quality_factor(quality)
	if created >= 0 and WineryManager != null:
		var ap := WineryManager.bottle_appraisal(item_id, {"created": created})
		p *= float(ap.get("factor", 1.0))
	p *= float(tier_def(current_tier()).get("price_mult", 1.0))
	return maxi(1, int(round(p)))


## 单杯价（1/6 瓶，取整只用于显示/预估）
func cup_price(item_id: String, quality: String, created: int = -1) -> int:
	var div := maxi(1, int(cfg.get("pour_divisor", 6)))
	return maxi(1, int(round(float(bottle_price(item_id, quality, created)) / float(div))))


func pricing_tier() -> String:
	return current_tier()


# ---------------------------------------------------------------- 槽位基础
func wall_slots() -> int:
	return int(cfg.get("wall_slots", 12))


func cellar_slots() -> int:
	return int(cfg.get("cellar_slots", 24)) + interior_slots_add()


# ---------------------------------------------------------------- v1.52.0 店内陈设（可解锁独立交互物）
func interior_defs() -> Array:
	ensure_loaded()
	return cfg.get("interior", {}).get("items", [])


func interior_def(uid: String) -> Dictionary:
	for raw in interior_defs():
		if String((raw as Dictionary).get("id", "")) == uid:
			return raw
	return {}


func has_interior(uid: String) -> bool:
	return bool(interior.get(uid, false))


func interior_ids() -> Array:
	var out: Array = []
	for raw in interior_defs():
		out.append(String((raw as Dictionary).get("id", "")))
	return out


func interior_effect(uid: String, effect: String, fallback: float = 0.0) -> float:
	if not has_interior(uid):
		return fallback
	var d := interior_def(uid)
	if String(d.get("effect", "")) != effect:
		return fallback
	return float(d.get("value", fallback))


func interior_traffic_flat() -> int:
	return int(round(interior_effect("fireplace", "traffic_flat", 0.0)))


func interior_traffic_mult() -> float:
	return interior_effect("music_corner", "traffic_mult", 1.0)


func interior_seats_add() -> int:
	return int(round(interior_effect("long_booth", "seats", 0.0)))


func interior_slots_add() -> int:
	return int(round(interior_effect("barrel_rack", "cellar_slots", 0.0)))


## 买一件店内陈设：原子扣钱 + 立刻把酒窖格数补齐（后窖酒桶架）
func buy_interior(uid: String) -> Dictionary:
	ensure_loaded()
	if not can_open():
		return {"ok": false, "message": "酒馆还没开张，先买屋装修"}
	var d := interior_def(uid)
	if d.is_empty():
		return {"ok": false, "message": "没有这件东西"}
	if has_interior(uid):
		return {"ok": false, "message": "「%s」已经摆在店里了" % String(d.get("name", uid))}
	var price := int(d.get("price", 0))
	if not EconomyManager.can_afford(price):
		return {"ok": false, "message": "「%s」要 %d 金，你现在不够" % [String(d.get("name", uid)), price]}
	EconomyManager.spend(price, "tavern_interior_%s" % uid)
	interior[uid] = true
	_ensure_cellar_size()
	tavern_changed.emit()
	return {"ok": true, "message": "「%s」摆好了：%s" % [String(d.get("name", uid)), String(d.get("desc", ""))],
		"price": price}


func _ensure_cellar_size() -> void:
	var want := cellar_slots()
	while cellar.size() < want:
		cellar.append({})
	while cellar.size() > want:
		var tail: Dictionary = cellar[cellar.size() - 1]
		if slot_qty(tail) > 0:
			break
		cellar.remove_at(cellar.size() - 1)


func wall_capacity() -> int:
	return int(cfg.get("wall_capacity", 12))


func wall_slot(i: int) -> Dictionary:
	if i < 0 or i >= wall.size():
		return {}
	return wall[i]


func cellar_slot(i: int) -> Dictionary:
	if i < 0 or i >= cellar.size():
		return {}
	return cellar[i]


func slot_qty(slot: Dictionary) -> int:
	var n := 0
	for raw in slot.get("batches", []):
		n += int((raw as Dictionary).get("qty", 0))
	return n


func slot_cups(slot: Dictionary) -> int:
	if slot.is_empty():
		return 0
	return slot_qty(slot) * int(cfg.get("pour_divisor", 6)) + int(slot.get("open", 0))


func total_wall_bottles() -> int:
	var n := 0
	for s in wall:
		n += slot_qty(s)
	return n


func total_cellar_bottles() -> int:
	var n := 0
	for s in cellar:
		n += slot_qty(s)
	return n


## 酒墙上的酒款种类（多样性用）
func wall_styles() -> Array:
	var out: Array = []
	for s in wall:
		var slot: Dictionary = s
		var id := String(slot.get("item_id", ""))
		if id != "" and slot_qty(slot) + int(slot.get("open", 0)) > 0 and not out.has(id):
			out.append(id)
	return out


func _norm_quality(q: String) -> String:
	var s := String(q)
	if Q_IDS.has(s):
		return s
	return "UNKNOWN"


## 背包/仓库 → 酒墙
func place_to_wall(cid: String, item_id: String, quality: String, batch_id: String,
		count: int = -1, slot_index: int = -1) -> Dictionary:
	if not can_open():
		return {"ok": false, "message": "酒馆还没开张"}
	if not is_wine(item_id):
		return {"ok": false, "message": "这个不是酒，酒墙只收装瓶的酒"}
	var q := _norm_quality(quality)
	var have := 0
	var created := 0
	var keep := 1.0
	for raw in InventoryManager.batches_in(cid, item_id):
		var b: Dictionary = raw
		if String(b.get("batch_id", "")) != batch_id:
			continue
		if q != "UNKNOWN" and _norm_quality(String(b.get("quality", ""))) != q:
			continue
		have = int(b.get("count", 0))
		created = int(b.get("created", 0))
		keep = float(b.get("keeping", 1.0))
		break
	if have <= 0:
		return {"ok": false, "message": "背包里没有这批酒"}
	var want := have if count < 0 else mini(count, have)
	# 找目标格：指定格 → 同款同品质同批次未满格 → 空格
	var target := -1
	if slot_index >= 0 and slot_index < wall.size():
		var s: Dictionary = wall[slot_index]
		if slot_qty(s) == 0 or (String(s.get("item_id", "")) == item_id
				and _norm_quality(String(s.get("quality", ""))) == q
				and slot_qty(s) < wall_capacity()):
			target = slot_index
		else:
			return {"ok": false, "message": "这格放的是别的酒，换个格"}
	if target < 0:
		for i in wall.size():
			var s2: Dictionary = wall[i]
			if slot_qty(s2) > 0 and String(s2.get("item_id", "")) == item_id \
					and _norm_quality(String(s2.get("quality", ""))) == q \
					and slot_qty(s2) < wall_capacity():
				target = i
				break
	if target < 0:
		for i in wall.size():
			if slot_qty(wall[i]) == 0:
				target = i
				break
	if target < 0:
		return {"ok": false, "message": "酒墙 12 格都满了，先取几瓶下来"}
	var room := wall_capacity() - slot_qty(wall[target])
	want = mini(want, room)
	var got := InventoryManager.remove_batch_from(cid, item_id, batch_id, want)
	if got <= 0:
		return {"ok": false, "message": "取酒失败"}
	var slot: Dictionary = wall[target]
	if slot_qty(slot) == 0:
		slot = {"item_id": item_id, "quality": q, "tier": current_tier(), "batches": [], "open": 0}
	var batches: Array = slot.get("batches", [])
	var placed := false
	for raw in batches:
		var bb: Dictionary = raw
		if int(bb.get("created", 0)) == created:
			bb["qty"] = int(bb.get("qty", 0)) + got
			placed = true
			break
	if not placed:
		batches.append({"created": created, "keeping": keep, "qty": got})
	slot["batches"] = batches
	slot["tier"] = current_tier()
	wall[target] = slot
	tavern_changed.emit()
	return {"ok": true, "slot": target, "count": got,
		"message": "上架 %s ×%d（第 %d 格）" % [wine_name(item_id), got, target + 1]}


## 背包/仓库 → 酒窖
func place_to_cellar(cid: String, item_id: String, quality: String, batch_id: String,
		count: int = -1, slot_index: int = -1) -> Dictionary:
	if not can_open():
		return {"ok": false, "message": "酒馆还没开张"}
	if not is_wine(item_id):
		return {"ok": false, "message": "酒窖只存装瓶的酒"}
	var q := _norm_quality(quality)
	var have := 0
	var created := 0
	var keep := 1.0
	for raw in InventoryManager.batches_in(cid, item_id):
		var b: Dictionary = raw
		if String(b.get("batch_id", "")) != batch_id:
			continue
		have = int(b.get("count", 0))
		created = int(b.get("created", 0))
		keep = float(b.get("keeping", 1.0))
		break
	if have <= 0:
		return {"ok": false, "message": "背包里没有这批酒"}
	var want := have if count < 0 else mini(count, have)
	var target := -1
	if slot_index >= 0 and slot_index < cellar.size():
		if slot_qty(cellar[slot_index]) == 0:
			target = slot_index
		else:
			return {"ok": false, "message": "这格酒窖已经有酒了"}
	if target < 0:
		for i in cellar.size():
			var s: Dictionary = cellar[i]
			if slot_qty(s) > 0 and String(s.get("item_id", "")) == item_id \
					and _norm_quality(String(s.get("quality", ""))) == q \
					and slot_qty(s) < wall_capacity():
				target = i
				break
	if target < 0:
		for i in cellar.size():
			if slot_qty(cellar[i]) == 0:
				target = i
				break
	if target < 0:
		return {"ok": false, "message": "酒窖 24 格也满了"}
	var room := wall_capacity() - slot_qty(cellar[target])
	want = mini(want, room)
	var got := InventoryManager.remove_batch_from(cid, item_id, batch_id, want)
	if got <= 0:
		return {"ok": false, "message": "存酒失败"}
	var slot: Dictionary = cellar[target]
	if slot_qty(slot) == 0:
		slot = {"item_id": item_id, "quality": q, "batches": [], "open": 0}
	var batches: Array = slot.get("batches", [])
	var placed := false
	for raw in batches:
		var bb: Dictionary = raw
		if int(bb.get("created", 0)) == created:
			bb["qty"] = int(bb.get("qty", 0)) + got
			placed = true
			break
	if not placed:
		batches.append({"created": created, "keeping": keep, "qty": got})
	slot["batches"] = batches
	cellar[target] = slot
	tavern_changed.emit()
	return {"ok": true, "slot": target, "count": got,
		"message": "存进酒窖 %s ×%d（第 %d 格）" % [wine_name(item_id), got, target + 1]}


## 酒墙 → 酒窖
func wall_to_cellar(i: int) -> Dictionary:
	var slot: Dictionary = wall_slot(i)
	if slot_qty(slot) <= 0:
		return {"ok": false, "message": "这格没酒"}
	if slot_cups(slot) != slot_qty(slot) * int(cfg.get("pour_divisor", 6)):
		return {"ok": false, "message": "这格有开过的瓶，先卖完再挪"}
	var moved := 0
	for k in cellar.size():
		if slot_qty(cellar[k]) > 0:
			continue
		cellar[k] = slot.duplicate(true)
		wall[i] = {}
		moved = slot_qty(slot)
		break
	if moved <= 0:
		return {"ok": false, "message": "酒窖没有空格"}
	tavern_changed.emit()
	return {"ok": true, "count": moved, "message": "挪进酒窖 %d 瓶" % moved}


## 酒窖 → 酒墙
func cellar_to_wall(i: int) -> Dictionary:
	var slot: Dictionary = cellar_slot(i)
	if slot_qty(slot) <= 0:
		return {"ok": false, "message": "这格酒窖是空的"}
	for k in wall.size():
		if slot_qty(wall[k]) > 0:
			continue
		var cp: Dictionary = slot.duplicate(true)
		cp["tier"] = current_tier()
		wall[k] = cp
		cellar[i] = {}
		tavern_changed.emit()
		return {"ok": true, "count": slot_qty(slot), "message": "摆上酒墙 %d 瓶" % slot_qty(slot)}
	return {"ok": false, "message": "酒墙没有空格"}


## 酒墙 → 背包
func take_from_wall(i: int, count: int = -1) -> Dictionary:
	var slot: Dictionary = wall_slot(i)
	var qty := slot_qty(slot)
	if qty <= 0:
		return {"ok": false, "message": "这格没酒"}
	var want := qty if count < 0 else mini(count, qty)
	var item_id := String(slot.get("item_id", ""))
	var quality := String(slot.get("quality", ""))
	var moved := 0
	var left := want
	var batches: Array = slot.get("batches", [])
	var keep_batches: Array = []
	for raw in batches:
		if left <= 0:
			keep_batches.append(raw)
			continue
		var b: Dictionary = raw
		var n := int(b.get("qty", 0))
		var take := mini(n, left)
		var got := InventoryManager.add_batch_to("bag", item_id, take, int(b.get("created", 0)),
			"tavern", quality, false, float(b.get("keeping", 1.0)))
		var overflow := take - got
		if overflow > 0:
			InventoryManager.add_to("warehouse", item_id, overflow)
		left -= take
		moved += take
		if n - take > 0:
			b["qty"] = n - take
			keep_batches.append(b)
	if left > 0:
		return {"ok": false, "message": "背包放不下这些酒"}
	slot["batches"] = keep_batches
	if slot_qty(slot) == 0:
		wall[i] = {}
	else:
		wall[i] = slot
	tavern_changed.emit()
	return {"ok": true, "count": moved, "message": "取回 %s ×%d" % [wine_name(item_id), moved]}


## 酒窖 → 背包
func take_from_cellar(i: int, count: int = -1) -> Dictionary:
	var slot: Dictionary = cellar_slot(i)
	var qty := slot_qty(slot)
	if qty <= 0:
		return {"ok": false, "message": "这格酒窖是空的"}
	var want := qty if count < 0 else mini(count, qty)
	var item_id := String(slot.get("item_id", ""))
	var quality := String(slot.get("quality", ""))
	var moved := 0
	var left := want
	var keep_batches: Array = []
	for raw in slot.get("batches", []):
		if left <= 0:
			keep_batches.append(raw)
			continue
		var b: Dictionary = raw
		var n := int(b.get("qty", 0))
		var take := mini(n, left)
		var got := InventoryManager.add_batch_to("bag", item_id, take, int(b.get("created", 0)),
			"tavern", quality, false, float(b.get("keeping", 1.0)))
		var overflow := take - got
		if overflow > 0:
			InventoryManager.add_to("warehouse", item_id, overflow)
		left -= take
		moved += take
		if n - take > 0:
			b["qty"] = n - take
			keep_batches.append(b)
	if left > 0:
		return {"ok": false, "message": "背包放不下这些酒"}
	slot["batches"] = keep_batches
	cellar[i] = {} if slot_qty(slot) == 0 else slot
	tavern_changed.emit()
	return {"ok": true, "count": moved, "message": "从酒窖取回 %s ×%d" % [wine_name(item_id), moved]}


# ---------------------------------------------------------------- 客流与结算
func _snapshot_day(day: int) -> void:
	var w := int(WeatherManager.weather) if WeatherManager != null else 0
	var fair := false
	if TownEventsManager != null and TownEventsManager.has_method("is_fair_day"):
		fair = bool(TownEventsManager.is_fair_day())
	var fest_id := ""
	var fest_name := ""
	if FestivalManager != null:
		var f: Dictionary = FestivalManager.today()
		if not f.is_empty():
			fest_id = String(f.get("id", ""))
			fest_name = String(f.get("name", ""))
	_day_snapshots[day] = {
		"date_text": "第 %d 天" % (day + 1),
		"weather": w, "weather_name": String(WEATHER_NAMES[clampi(w, 0, 3)]),
		"fair": fair, "festival_id": fest_id, "festival_name": fest_name,
	}


func _snap_for(day: int) -> Dictionary:
	if _day_snapshots.has(day):
		return _day_snapshots[day]
	_snapshot_day(day)
	return _day_snapshots[day]


func _on_day_started(day: int) -> void:
	if not can_open():
		_snapshot_day(day)
		return
	settle_day(day - 1)
	_snapshot_day(day)


func calc_traffic(snap: Dictionary = {}) -> Dictionary:
	var tc: Dictionary = cfg.get("traffic", {})
	var rep_level := 0
	if ReputationManager.has_method("current_level"):
		rep_level = int(ReputationManager.current_level())
	var per := maxi(1, int(tc.get("reputation_levels_per_guest", 2)))
	var base := float(int(tc.get("base", 8)) + int(floor(float(rep_level) / float(per))))
	var w := int(snap.get("weather", 0))
	var weather_adj := 0
	if w == 2:
		weather_adj = int(tc.get("rain_penalty", -1))
	elif w == 3:
		weather_adj = int(tc.get("storm_penalty", -2))
	var fair_bonus := int(tc.get("fair_bonus", 2)) if bool(snap.get("fair", false)) else 0
	var fest_bonus := int(tc.get("festival_bonus", 4)) if String(snap.get("festival_id", "")) != "" else 0
	var styles := wall_styles()
	var per_style := float(tc.get("diversity_per_style", 0.10))
	var div_cap := float(tc.get("diversity_cap", 0.35))
	var div_bonus := minf(div_cap, per_style * float(maxi(0, styles.size() - 1)))
	var seat_cap := int(cfg.get("seats", 4)) * int(cfg.get("seats_per_guest", 2)) * 2 + interior_seats_add()
	var tmult := float(tier_def(current_tier()).get("traffic_mult", 1.0))
	var interior_adj := interior_traffic_flat()
	var interior_mult := interior_traffic_mult()
	var adjusted := maxf(float(int(tc.get("min_guests", 2))),
		base + float(weather_adj + fair_bonus + fest_bonus) + float(interior_adj))
	var guests := maxi(1, int(round(adjusted * tmult * interior_mult * (1.0 + div_bonus))))
	var capped := mini(guests, seat_cap)
	return {
		"guests": capped, "raw_guests": guests, "seat_cap": seat_cap,
		"base": base, "rep_level": rep_level, "weather_adj": weather_adj,
		"fair_bonus": fair_bonus, "festival_bonus": fest_bonus,
		"adjusted": adjusted, "tier_mult": tmult,
		"interior_adj": interior_adj, "interior_mult": interior_mult,
		"diversity_count": styles.size(), "diversity_bonus": div_bonus,
		"styles": styles,
	}


# ---------------------------------------------------------------- v1.53.0 商人客群
func merchant_cfg() -> Dictionary:
	return cfg.get("merchant", {})


# ---------------------------------------------------------------- v1.55.0 讨价还价
func bargain_cfg() -> Dictionary:
	return cfg.get("merchant", {}).get("bargain", {})


## 账号级声望等级（老主顾行情看这个）
func rep_level() -> int:
	if ReputationManager != null and ReputationManager.has_method("current_level"):
		return int(ReputationManager.current_level())
	return 1


## 老主顾加成：base_level 之上每级 +per_level，封顶 max_bonus
func rep_price_bonus() -> float:
	var b := bargain_cfg()
	if b.is_empty():
		return 0.0
	var base := int(b.get("base_level", 3))
	var per := float(b.get("per_level", 0.02))
	var cap := float(b.get("max_bonus", 0.12))
	var lv := rep_level()
	if lv <= base:
		return 0.0
	return minf(cap, float(lv - base) * per)


## 某一晚谈成的那一档加价：只有谈过的那一晚有效，次日自动作废
func bargain_bonus(day: int) -> float:
	var b := bargain_cfg()
	if b.is_empty() or not _bargain_ok:
		return 0.0
	if _bargain_day != day:
		return 0.0
	return float(b.get("bargain_gain", 0.06))


## 还价成功率：声望越高越容易谈成，封顶 max_chance
func bargain_chance() -> float:
	var b := bargain_cfg()
	if b.is_empty():
		return 0.0
	var base := float(b.get("chance_base", 0.3))
	var per := float(b.get("chance_per_level", 0.06))
	var cap := float(b.get("max_chance", 0.85))
	var base_lv := int(b.get("base_level", 3))
	return clampf(base + float(maxi(0, rep_level() - base_lv)) * per, 0.0, cap)


func talked_tonight() -> bool:
	return _talk_day == int(TimeManager.day_index)


func bargained_tonight() -> bool:
	return _bargain_day == int(TimeManager.day_index)


## 今晚这一单的单价总倍率（牌价 × 声望 × 谈成的那一档）
func merchant_markup(day: int) -> float:
	return 1.0 + rep_price_bonus() + bargain_bonus(day)


## 酒墙上有几瓶能整瓶卖的（开过的那瓶不算，open 只是杯卖进度）
func _sealed_bottles(slot: Dictionary) -> int:
	if slot.is_empty():
		return 0
	return maxi(0, slot_qty(slot))


func _quality_rank(q: String) -> int:
	return maxi(0, Q_IDS.find(_norm_quality(q)))


## 哪些格子够格让商人整瓶买（fine 及以上，且有未开封的瓶）
func merchant_eligible() -> Array:
	var min_rank := int(merchant_cfg().get("min_quality_rank", 3))
	var out: Array = []
	for i in wall.size():
		var slot: Dictionary = wall[i]
		if slot.is_empty():
			continue
		if _quality_rank(String(slot.get("quality", ""))) < min_rank:
			continue
		if _sealed_bottles(slot) <= 0:
			continue
		out.append(i)
	return out


## 这一晚的商人计划：按营业日定种子，同一晚怎么读档重算都一样
func merchant_plan(business_day: int, snap: Dictionary = {}) -> Dictionary:
	ensure_loaded()
	var mc := merchant_cfg()
	var empty := {"count": 0, "lines": [], "bottles": 0, "revenue": 0, "eligible": 0}
	if mc.is_empty() or business_day < 0:
		return empty
	var eligible := merchant_eligible()
	if eligible.is_empty():
		return empty
	var s: Dictionary = snap if not snap.is_empty() else _snap_for(business_day)
	if bool(mc.get("storm_block", true)) and int(s.get("weather", 0)) == 3:
		return {"count": 0, "lines": [], "bottles": 0, "revenue": 0,
			"eligible": eligible.size(), "blocked": "storm"}
	var rng := RandomNumberGenerator.new()
	rng.seed = business_day * 100003 + int(mc.get("seed_salt", 7919))
	var maxg := maxi(0, int(mc.get("max_guests", 2)))
	var count := rng.randi_range(0, maxg)
	# 精品档更招商人：概率上多来一位
	if count < maxg and count > 0 and rng.randf() < float(mc.get("premium_bonus_chance", 0.35)):
		count += 1
	if count <= 0:
		return {"count": 0, "lines": [], "bottles": 0, "revenue": 0, "eligible": eligible.size()}
	var qmin := maxi(1, int(mc.get("qty_min", 1)))
	var qmax := maxi(qmin, int(mc.get("qty_max", 2)))
	var cap := maxi(1, int(mc.get("nightly_cap", 6)))
	var pmult := float(mc.get("price_mult", 1.35))
	# v1.55.0：声望带来的老主顾加价，加上当晚谈成的那一档
	var markup := merchant_markup(business_day)
	var avail: Dictionary = {}
	for i in eligible:
		avail[i] = _sealed_bottles(wall[i])
	var lines: Array = []
	var bottles := 0
	var revenue := 0
	for g in count:
		var pool: Array = []
		for i in eligible:
			if int(avail.get(i, 0)) > 0:
				pool.append(i)
		if pool.is_empty() or bottles >= cap:
			break
		var pick: int = int(pool[rng.randi_range(0, pool.size() - 1)])
		var slot: Dictionary = wall[pick]
		var item_id := String(slot.get("item_id", ""))
		var quality := String(slot.get("quality", ""))
		var created := 0
		var bs: Array = slot.get("batches", [])
		if not bs.is_empty():
			created = int((bs[0] as Dictionary).get("created", 0))
		var want := rng.randi_range(qmin, qmax)
		want = mini(want, mini(int(avail.get(pick, 0)), cap - bottles))
		if want <= 0:
			continue
		avail[pick] = int(avail.get(pick, 0)) - want
		var unit := int(round(float(bottle_price(item_id, quality, created)) * pmult * markup))
		var line_rev := unit * want
		lines.append({
			"slot": pick, "item_id": item_id, "name": wine_name(item_id),
			"quality": quality, "quality_name": InventoryManager.quality_display(quality),
			"bottles": want, "unit_price": unit, "revenue": line_rev,
		})
		bottles += want
		revenue += line_rev
	return {"count": lines.size(), "lines": lines, "bottles": bottles,
		"revenue": revenue, "eligible": eligible.size()}


## 从这一格扣掉 n 瓶未开封的酒（不碰 open）
func _take_sealed(slot: Dictionary, n: int) -> int:
	var left := n
	var batches: Array = slot.get("batches", [])
	var taken := 0
	while left > 0 and not batches.is_empty():
		var b: Dictionary = batches[0]
		var qty := int(b.get("qty", 0))
		if qty <= 0:
			batches.pop_front()
			continue
		qty -= 1
		left -= 1
		taken += 1
		if qty <= 0:
			batches.pop_front()
		else:
			b["qty"] = qty
			batches[0] = b
	slot["batches"] = batches
	return taken


func preview_merchant() -> Dictionary:
	ensure_loaded()
	return merchant_plan(TimeManager.day_index, _snap_for(TimeManager.day_index))


# ---------------------------------------------------------------- v1.54.0 商人是个人
## 现在是不是营业时段（open_hours 支持跨零点，如 18:00–02:00）
func is_open_now() -> bool:
	var oh: Dictionary = cfg.get("open_hours", {})
	if oh.is_empty():
		return true
	var f := int(oh.get("from", 0))
	var t := int(oh.get("to", 1440))
	var now := TimeManager.total_minutes
	# to 超过 24:00（如 18:00–02:00）就是跨零点：前半段到午夜，后半段是 to-1440 之前
	if t > 1440:
		return now >= f or now < (t - 1440)
	if f <= t:
		return now >= f and now < t
	return now >= f or now < t


## 商人此刻站在店里吗：店开张 + 在营业时段 + 今晚这单不是空的
func merchant_visiting() -> bool:
	ensure_loaded()
	if not can_open():
		return false
	if not is_open_now():
		return false
	return int(preview_merchant().get("count", 0)) > 0


## 进店站位（室内格子）：从门口一路走到这里
func merchant_spot() -> Vector2i:
	return Vector2i(6, 9)


## 商人进出店的一条走位（门 → 站位），用于入场动画
func merchant_path() -> Array:
	var door := Vector2i(8, 10)
	for p in (cfg.get("interior", {}).get("path", []) as Array):
		var c: Array = p
		if c.size() == 2:
			door = Vector2i(int(c[0]), int(c[1]))
			break
	return [door, Vector2i(6, 10), merchant_spot()]


## 跟他聊的内容：先说来意，再说今晚打算收什么
func merchant_brief() -> Dictionary:
	ensure_loaded()
	var plan := preview_merchant()
	if not can_open():
		return {"ok": false, "text": "门口的黑影在打烊的酒馆前站了站，又走了。"}
	if not is_open_now():
		return {"ok": false, "text": "现在还不到开门的时候，门口没有商人。"}
	if int(plan.get("count", 0)) <= 0:
		var why := ""
		if String(plan.get("blocked", "")) == "storm":
			why = "外面雷雨，他说这天气上路要赔本，今晚不来了。"
		elif int(plan.get("eligible", 0)) <= 0:
			why = "他扫了一眼酒墙：「瓶上没个名号，我不敢整箱带走。」"
		else:
			why = "他今晚没打算收货。"
		return {"ok": false, "text": "「%s」" % why}
	var lines: Array = plan.get("lines", [])
	var parts: Array = []
	for l in lines:
		var d: Dictionary = l
		parts.append("%s（%s）×%d" % [d.get("name", ""), d.get("quality_name", ""), int(d.get("bottles", 0))])
	var body := "「我这一趟专收整瓶的。」他拍了拍肩上的钱袋，报了个数：\n"
	body += "、".join(parts)
	body += "\n一共 %d 瓶，约 %d 金，比你按杯卖划算。" % [int(plan.get("bottles", 0)), int(plan.get("revenue", 0))]
	var rb := rep_price_bonus()
	if rb > 0.0:
		var ttl := "Lv.%d" % rep_level()
		if ReputationManager != null and ReputationManager.has_method("title_of"):
			ttl = "Lv.%d %s" % [rep_level(), ReputationManager.title_of(rep_level())]
		body += "\n他认得你（%s），每瓶照牌价再多给 %d%%。" % [ttl, int(round(rb * 100.0))]
	body += "\n打烊后他自己来结，钱进收银台，记得去取。"
	return {"ok": true, "text": body, "plan": plan}


## v1.55.0：跟商人搭话。第一次只说行情，再搭一次就能还价（一晚一次）
func merchant_talk() -> Dictionary:
	ensure_loaded()
	var brief := merchant_brief()
	if not bool(brief.get("ok", false)):
		return brief
	var day := int(TimeManager.day_index)
	if _talk_day != day:
		_talk_day = day
		var t := String(brief.get("text", ""))
		if _bargain_day != day:
			t += "\n他压低声音：「熟人好说话——想再争两个铜板，就再跟我搭一次话。」"
		return {"ok": true, "text": t, "plan": brief.get("plan", {}), "stage": "brief"}
	if _bargain_day != day:
		return _bargain(day)
	var t2 := String(brief.get("text", ""))
	if _bargain_ok:
		t2 += "\n「价说定了，多给你的那几个铜板记在账上。」"
	else:
		t2 += "\n「价已经说定了，就按这个数。」"
	return {"ok": true, "text": t2, "plan": brief.get("plan", {}), "stage": "done"}


## 掷一次还价：按当晚定种子，同一晚读档重算结果不变
func _bargain(day: int) -> Dictionary:
	_bargain_day = day
	var rng := RandomNumberGenerator.new()
	rng.seed = day * 100003 + rep_level() * 31 + 991
	_bargain_ok = rng.randf() < bargain_chance()
	tavern_changed.emit()
	var plan := preview_merchant()
	if _bargain_ok:
		return {"ok": true, "stage": "bargain_ok", "bargain": true, "plan": plan,
			"text": "你把话绕回价上。他想了想，把算盘珠子往你这边拨了一格：\n「成了，今晚每瓶再给你加 %d%%，一共 %d 金。」\n（打烊后照旧进收银台）" % [
				int(round(bargain_bonus(day) * 100.0)), int(plan.get("revenue", 0))]}
	return {"ok": true, "stage": "bargain_no", "bargain": false, "plan": plan,
		"text": "你试着把价往上抬了抬。他笑着摇头：\n「小本生意，就这个数，今晚我不赚你第二次。」\n（今晚不能再谈了）"}


func preview_traffic() -> Dictionary:
	ensure_loaded()
	return calc_traffic(_snap_for(TimeManager.day_index))


## 昨日的预估（结算后再看历史用）
func preview_revenue() -> Dictionary:
	var tr := preview_traffic()
	var cups := 0
	for s in wall:
		cups += slot_cups(s)
	var servings := mini(int(tr.get("guests", 0)), cups)
	var revenue := 0
	var div := maxi(1, int(cfg.get("pour_divisor", 6)))
	for s in wall:
		var slot: Dictionary = s
		if slot.is_empty():
			continue
		var item_id := String(slot.get("item_id", ""))
		var quality := String(slot.get("quality", ""))
		var created := 0
		var bs: Array = slot.get("batches", [])
		if not bs.is_empty():
			created = int((bs[0] as Dictionary).get("created", 0))
		revenue += int(round(float(cup_price(item_id, quality, created)) * float(slot_cups(slot)) / float(maxi(1, cups))))
	return {"guests": int(tr.get("guests", 0)), "servings": servings,
		"revenue_est": revenue, "cups": cups, "divisor": div, "traffic": tr}


## 消耗 n 杯：先用开过的那瓶，喝干了再开一瓶（一瓶 6 杯）
func _consume_cups(slot: Dictionary, n: int) -> int:
	var left := n
	var open := int(slot.get("open", 0))
	var div := maxi(1, int(cfg.get("pour_divisor", 6)))
	var batches: Array = slot.get("batches", [])
	var taken := 0
	while left > 0:
		if open <= 0:
			# 开新瓶：从最老的一批里扣一瓶
			if batches.is_empty():
				break
			var b: Dictionary = batches[0]
			var qty := int(b.get("qty", 0))
			if qty <= 0:
				batches.pop_front()
				continue
			qty -= 1
			if qty <= 0:
				batches.pop_front()
			else:
				b["qty"] = qty
				batches[0] = b
			open = div
		open -= 1
		left -= 1
		taken += 1
	slot["batches"] = batches
	slot["open"] = maxi(0, open)
	return taken


func settle_day(business_day: int) -> Dictionary:
	ensure_loaded()
	if not can_open():
		return {"ok": false, "skipped": true, "reason": "not_open"}
	if business_day < 0:
		return {"ok": false, "skipped": true, "reason": "bad_day"}
	if last_settled_day == business_day:
		return {"ok": false, "skipped": true, "reason": "already_settled"}
	last_settled_day = business_day
	var cups_avail := 0
	for s in wall:
		cups_avail += slot_cups(s)
	var snap := _snap_for(business_day)
	# v1.53.0：酒墙上一杯都没有时，只要还有商人肯整瓶买，这一晚也照常结
	var mplan := merchant_plan(business_day, snap)
	if cups_avail <= 0 and int(mplan.get("bottles", 0)) <= 0:
		return {"ok": true, "empty": true, "skipped": false, "sold": 0, "revenue": 0}
	var tr := calc_traffic(snap)
	var div := maxi(1, int(cfg.get("pour_divisor", 6)))
	var guests := int(tr.get("guests", 0))
	var to_serve := mini(guests, cups_avail)
	var stockout := cups_avail < guests
	var lines: Array = []
	var revenue := 0
	var cups_sold := 0
	var bottles_used := 0
	# 按「剩余杯数 × 每杯价」权重分配这一晚的杯数
	var weights: Array = []
	var total_w := 0.0
	for s in wall:
		var slot: Dictionary = s
		var c := slot_cups(slot)
		if c <= 0:
			weights.append(0.0)
			continue
		var item_id := String(slot.get("item_id", ""))
		var quality := String(slot.get("quality", ""))
		var created := 0
		var bs: Array = slot.get("batches", [])
		if not bs.is_empty():
			created = int((bs[0] as Dictionary).get("created", 0))
		var wgt := float(c) * float(maxi(1, cup_price(item_id, quality, created)))
		weights.append(wgt)
		total_w += wgt
	var alloc: Array = []
	var sum_alloc := 0
	for i in weights.size():
		var v := 0
		if total_w > 0.0:
			v = int(floor(float(to_serve) * float(weights[i]) / total_w))
		alloc.append(v)
		sum_alloc += v
	var idx := 0
	while sum_alloc < to_serve and not alloc.is_empty():
		alloc[idx % alloc.size()] = int(alloc[idx % alloc.size()]) + 1
		sum_alloc += 1
		idx += 1
	for i in wall.size():
		var slot2: Dictionary = wall[i]
		if slot2.is_empty():
			continue
		var item_id2 := String(slot2.get("item_id", ""))
		var quality2 := String(slot2.get("quality", ""))
		var created2 := 0
		var bs2: Array = slot2.get("batches", [])
		if not bs2.is_empty():
			created2 = int((bs2[0] as Dictionary).get("created", 0))
		var want := int(alloc[i]) if i < alloc.size() else 0
		want = mini(want, slot_cups(slot2))
		var got := _consume_cups(slot2, want)
		var cups_before := slot_cups(slot2) + got
		var unit_b := bottle_price(item_id2, quality2, created2)
		var line_rev := int(round(float(unit_b) * float(got) / float(div)))
		var ap := {}
		if WineryManager != null:
			ap = WineryManager.bottle_appraisal(item_id2, {"created": created2})
		lines.append({
			"slot": i, "item_id": item_id2, "name": wine_name(item_id2),
			"quality": quality2, "quality_name": InventoryManager.quality_display(quality2),
			"cups_before": cups_before, "cups_sold": got,
			"bottles_sold": int(ceil(float(got) / float(div))),
			"bottle_price": unit_b, "cup_price": int(round(float(unit_b) / float(div))),
			"aging_stage": String(ap.get("stage", "")),
			"revenue": line_rev, "cups_left": slot_cups(slot2),
		})
		revenue += line_rev
		cups_sold += got
		bottles_used += int(ceil(float(got) / float(div)))
		if slot_qty(slot2) == 0 and int(slot2.get("open", 0)) == 0:
			wall[i] = {}
	# v1.53.0：散场前来的商人在门口收货，整瓶买走高端酒（不占杯数，也不动开过的那瓶）
	var m_lines: Array = []
	var m_bottles := 0
	var m_revenue := 0
	for raw_line in mplan.get("lines", []):
		var ml: Dictionary = raw_line
		var si := int(ml.get("slot", -1))
		if si < 0 or si >= wall.size():
			continue
		var slot3: Dictionary = wall[si]
		if slot3.is_empty():
			continue
		var got_b := _take_sealed(slot3, int(ml.get("bottles", 0)))
		if got_b <= 0:
			continue
		var line3 := ml.duplicate(true)
		line3["bottles"] = got_b
		line3["revenue"] = int(ml.get("unit_price", 0)) * got_b
		line3["cups_left"] = slot_cups(slot3)
		m_lines.append(line3)
		m_bottles += got_b
		m_revenue += int(line3.get("revenue", 0))
		if slot_qty(slot3) == 0 and int(slot3.get("open", 0)) == 0:
			wall[si] = {}
	revenue += m_revenue
	bottles_used += m_bottles
	var entry := {
		"day": business_day, "date_text": String(snap.get("date_text", "")),
		"weather": int(snap.get("weather", 0)), "weather_name": String(snap.get("weather_name", "")),
		"fair": bool(snap.get("fair", false)),
		"festival_id": String(snap.get("festival_id", "")), "festival_name": String(snap.get("festival_name", "")),
		"guests": to_serve, "guests_raw": guests, "stockout": stockout,
		"cups_sold": cups_sold, "bottles_used": bottles_used,
		"merchant_guests": int(m_lines.size()), "merchant_bottles": m_bottles,
		"merchant_revenue": m_revenue, "merchant_lines": m_lines,
		"revenue": revenue, "lines": lines,
		"base": float(tr.get("base", 0)), "tier": current_tier(),
		"tier_name": tier_name(current_tier()), "tier_mult": float(tr.get("tier_mult", 1.0)),
		"diversity_count": int(tr.get("diversity_count", 0)),
		"diversity_bonus": float(tr.get("diversity_bonus", 0.0)),
	}
	ledger.append(entry)
	_trim_ledger()
	pending_cash += revenue
	total_cups += cups_sold
	total_bottles += bottles_used
	total_revenue += revenue
	total_merchant_bottles += m_bottles
	total_merchant_revenue += m_revenue
	tavern_changed.emit()
	settled.emit(entry)
	var ret := entry.duplicate(true)
	ret["ok"] = true
	return ret


func _trim_ledger() -> void:
	var limit := int((cfg.get("settle", {}) as Dictionary).get("ledger_limit", 14))
	while ledger.size() > limit:
		ledger.pop_front()


func collect_cash() -> Dictionary:
	if pending_cash <= 0:
		return {"ok": false, "message": "收银台里没有待领的钱"}
	var amount := pending_cash
	pending_cash = 0
	EconomyManager.earn(amount, "tavern_cash")
	cash_collected.emit(amount)
	tavern_changed.emit()
	return {"ok": true, "amount": amount, "message": "收银台入账 %d 金" % amount}


func ledger_entries(count: int = 14) -> Array:
	var out: Array = []
	var start := maxi(0, ledger.size() - count)
	for i in range(start, ledger.size()):
		out.append(ledger[i])
	return out


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	ensure_loaded()
	return {
		"version": 3,
		"owned": owned, "decorated": decorated, "tier": current_tier(),
		"interior": interior.duplicate(true),
		"wall": wall.duplicate(true), "cellar": cellar.duplicate(true),
		"pending_cash": pending_cash, "ledger": ledger.duplicate(true),
		"last_settled_day": last_settled_day,
		"total_cups": total_cups, "total_bottles": total_bottles, "total_revenue": total_revenue,
		"total_merchant_bottles": total_merchant_bottles, "total_merchant_revenue": total_merchant_revenue,
		"talk_day": _talk_day, "bargain_day": _bargain_day, "bargain_ok": _bargain_ok,
	}


func _clean_slot(raw: Variant) -> Dictionary:
	if typeof(raw) != TYPE_DICTIONARY:
		return {}
	var d: Dictionary = raw
	var item_id := String(d.get("item_id", ""))
	if not is_wine(item_id):
		return {}
	var q := _norm_quality(String(d.get("quality", "")))
	var batches: Array = []
	for braw in d.get("batches", []):
		if typeof(braw) != TYPE_DICTIONARY:
			continue
		var b: Dictionary = braw
		var n := int(b.get("qty", 0))
		if n <= 0:
			continue
		batches.append({
			"created": maxi(0, int(b.get("created", 0))),
			"keeping": clampf(float(b.get("keeping", 1.0)), 0.1, 4.0),
			"qty": mini(n, wall_capacity()),
		})
	if batches.is_empty() and int(d.get("open", 0)) <= 0:
		return {}
	return {"item_id": item_id, "quality": q, "tier": String(d.get("tier", "market")),
		"batches": batches, "open": clampi(int(d.get("open", 0)), 0, 5)}


func deserialize(data: Variant) -> void:
	ensure_loaded()
	reset_new_game()
	if typeof(data) != TYPE_DICTIONARY:
		return
	var d: Dictionary = data
	owned = bool(d.get("owned", false))
	decorated = bool(d.get("decorated", false))
	var t := String(d.get("tier", "market"))
	tier = t if TIER_IDS.has(t) else "market"
	interior = {}
	var raw_interior: Variant = d.get("interior", {})
	if typeof(raw_interior) == TYPE_DICTIONARY:
		for uid in interior_ids():
			if bool((raw_interior as Dictionary).get(uid, false)):
				interior[uid] = true
	_ensure_cellar_size()
	var w: Array = d.get("wall", [])
	for i in mini(w.size(), wall.size()):
		wall[i] = _clean_slot(w[i])
	var c: Array = d.get("cellar", [])
	for i in mini(c.size(), cellar.size()):
		cellar[i] = _clean_slot(c[i])
	pending_cash = maxi(0, int(d.get("pending_cash", 0)))
	ledger = []
	for raw in d.get("ledger", []):
		if typeof(raw) == TYPE_DICTIONARY:
			ledger.append(raw)
	_trim_ledger()
	last_settled_day = int(d.get("last_settled_day", -1))
	total_cups = maxi(0, int(d.get("total_cups", 0)))
	total_bottles = maxi(0, int(d.get("total_bottles", 0)))
	total_revenue = maxi(0, int(d.get("total_revenue", 0)))
	total_merchant_bottles = maxi(0, int(d.get("total_merchant_bottles", 0)))
	total_merchant_revenue = maxi(0, int(d.get("total_merchant_revenue", 0)))
	_talk_day = int(d.get("talk_day", -1))
	_bargain_day = int(d.get("bargain_day", -1))
	_bargain_ok = bool(d.get("bargain_ok", false))
	_snapshot_day(TimeManager.day_index)
	tavern_changed.emit()


## 测试与面板用：把当前状态拼成一句人话
func summary_text() -> String:
	if not owned:
		return "炉边巷尽头的旧屋还挂着待售的木牌。"
	if not decorated:
		return "屋子买下了，还是空的，得先装修。"
	var s := "酒墙 %d/%d 瓶 · 酒窖 %d 瓶 · 定价「%s」" % [
		total_wall_bottles(), wall_slots() * wall_capacity(), total_cellar_bottles(), tier_name(current_tier())]
	if not interior.is_empty():
		s += " · 店里陈设 %d 件" % interior.size()
	if pending_cash > 0:
		s += " · 待收 %d 金" % pending_cash
	return s