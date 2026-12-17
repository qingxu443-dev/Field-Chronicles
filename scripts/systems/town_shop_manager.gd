extends Node
## TownShopManager —— v1.35.0/1.36.0 Hearth & Ladle 炉边小馆
## 买房（28,000 金一次买断）→ 6 格橱窗上架成品食物并选定价档 → 次日清晨按客流结算到收银台 → 玩家手动领取。
## v1.36.0 增加小馆升级：大橱窗（6→8 格）、暖灯招牌（客流 ×1.15）、堂食角（多样性加成提高）。
## v1.37.0 增加看店学徒：每日清晨自动收营业款（先扣日薪）并把背包成品自动补进橱窗。
## v1.38.0 增加套餐牌与今日促销：每日可切换促销倍率并挂一张套餐牌（需备齐套餐菜品）。
## 所有收入先进入 pending_cash（不计余额、不产生利息），领取时才 EconomyManager.earn 入账。
## 存档块 town_shop 可缺省（旧档按未购买），反序列化对所有字段做白名单清洗。

signal shop_changed
signal settled(summary: Dictionary)
signal cash_collected(amount: int)

const DATA_PATH := "res://data/town_shop.json"
const Q_ALIASES := {
	"优": "prime", "良": "fine", "普通": "common", "优良": "good",
	"精致": "fine", "卓越": "prime", "完美": "perfect", "未定": "UNKNOWN",
}
const Q_IDS := ["UNKNOWN", "common", "good", "fine", "prime", "perfect"]
const WEATHER_NAMES := ["晴", "多云", "小雨", "雷雨"]

var cfg: Dictionary = {}
var owned: bool = false
var trays: Array = []
var pending_cash: int = 0
var ledger: Array = []
var last_settled_day: int = -1
var total_sold: int = 0
var total_revenue: int = 0
var upgrades: Dictionary = {}   # v1.36.0 已购小馆升级（id -> true）
var staff_hired: bool = false   # v1.37.0 看店学徒是否已雇佣
var staff_total_collected: int = 0
var staff_total_wages: int = 0
var staff_total_restocked: int = 0
var last_staff_day: int = -1
var promo_mode: String = "none"   # v1.38.0 今日促销 id
var combo_id: String = ""         # v1.38.0 今日套餐牌 id（空=未挂）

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
		push_error("[town_shop] 读不到 %s" % DATA_PATH)
		cfg = {}
	else:
		var parsed: Variant = JSON.parse_string(f.get_as_text())
		f.close()
		if typeof(parsed) == TYPE_DICTIONARY:
			cfg = parsed
		else:
			push_error("[town_shop] town_shop.json 解析失败")
			cfg = {}
	if trays.is_empty():
		trays = _empty_trays()


func reset_new_game() -> void:
	ensure_loaded()
	owned = false
	upgrades = {}
	staff_hired = false
	staff_total_collected = 0
	staff_total_wages = 0
	staff_total_restocked = 0
	last_staff_day = -1
	promo_mode = "none"
	combo_id = ""
	trays = _empty_trays()
	pending_cash = 0
	ledger = []
	last_settled_day = -1
	total_sold = 0
	total_revenue = 0
	_day_snapshots.clear()
	_snapshot_day(TimeManager.day_index)
	shop_changed.emit()


func is_owned() -> bool:
	return owned


func shop_price() -> int:
	return int(cfg.get("price", 28000))


func slots_count() -> int:
	var n := int(cfg.get("slots", 6))
	if bool(upgrades.get("big_window", false)):
		n += int(upgrade_def("big_window").get("slot_bonus", 0))
	return n


# ---------------------------------------------------------------- v1.36.0 小馆升级
func upgrade_ids() -> Array:
	var out: Array = []
	for raw in cfg.get("upgrade_order", []):
		var id := String(raw)
		if (cfg.get("upgrades", {}) as Dictionary).has(id):
			out.append(id)
	if out.is_empty():
		out = (cfg.get("upgrades", {}) as Dictionary).keys()
	return out


func upgrade_def(id: String) -> Dictionary:
	var ud: Dictionary = cfg.get("upgrades", {})
	if ud.has(id) and typeof(ud[id]) == TYPE_DICTIONARY:
		return ud[id]
	return {}


func upgrade_owned(id: String) -> bool:
	return bool(upgrades.get(id, false))


func upgrade_cost(id: String) -> int:
	return maxi(0, int(upgrade_def(id).get("cost", 0)))


func upgrade_name(id: String) -> String:
	return String(upgrade_def(id).get("name", id))


func owned_upgrades() -> Array:
	var out: Array = []
	for id in upgrade_ids():
		if upgrade_owned(String(id)):
			out.append(String(id))
	return out


func buy_upgrade(id: String) -> Dictionary:
	ensure_loaded()
	if not owned:
		return {"ok": false, "reason": "not_owned", "message": "得先把炉边小馆买下来才能升级"}
	var def := upgrade_def(id)
	if def.is_empty():
		return {"ok": false, "reason": "unknown_upgrade", "message": "没有这项小馆升级"}
	if upgrade_owned(id):
		return {"ok": false, "reason": "already_owned", "message": "「%s」已经升级过了" % upgrade_name(id)}
	var cost := upgrade_cost(id)
	if not EconomyManager.can_afford(cost):
		return {"ok": false, "reason": "not_enough_money", "message": "升级「%s」要 %d 金，你现在只有 %d 金" % [upgrade_name(id), cost, int(EconomyManager.money)]}
	var paid := EconomyManager.spend(cost, "town_shop_upgrade:%s" % id)
	if not paid:
		return {"ok": false, "reason": "payment_failed", "message": "付款没成功，钱还没扣，稍后再试"}
	upgrades[id] = true
	if id == "big_window":
		while trays.size() < slots_count():
			trays.append(_new_tray())
	shop_changed.emit()
	return {"ok": true, "id": id, "cost": cost, "message": "小馆升级完成：「%s」" % upgrade_name(id)}


# ---------------------------------------------------------------- v1.38.0 套餐牌与今日促销
func promo_ids() -> Array:
	var out: Array = []
	for raw in cfg.get("promo_order", []):
		var id := String(raw)
		if (cfg.get("promotions", {}) as Dictionary).has(id):
			out.append(id)
	if out.is_empty():
		out = (cfg.get("promotions", {}) as Dictionary).keys()
	return out


func promo_def(id: String) -> Dictionary:
	var pd: Dictionary = cfg.get("promotions", {})
	if pd.has(id) and typeof(pd[id]) == TYPE_DICTIONARY:
		return pd[id]
	return {}


func promo_name(id: String) -> String:
	return String(promo_def(id).get("name", id))


func current_promo_id() -> String:
	return promo_mode if promo_ids().has(promo_mode) else "none"


func combo_ids() -> Array:
	var out: Array = []
	for raw in cfg.get("combo_order", []):
		var id := String(raw)
		if (cfg.get("combos", {}) as Dictionary).has(id):
			out.append(id)
	if out.is_empty():
		out = (cfg.get("combos", {}) as Dictionary).keys()
	return out


func combo_def(id: String) -> Dictionary:
	var cd: Dictionary = cfg.get("combos", {})
	if cd.has(id) and typeof(cd[id]) == TYPE_DICTIONARY:
		return cd[id]
	return {}


func combo_name(id: String) -> String:
	return String(combo_def(id).get("name", id))


func combo_items(id: String) -> Array:
	var out: Array = []
	for raw in combo_def(id).get("items", []):
		out.append(String(raw))
	return out


func combo_item_names(id: String) -> Array:
	var out: Array = []
	for raw in combo_items(id):
		var it := String(raw)
		out.append(String(InventoryManager.get_def(it).get("name", it)))
	return out


func current_combo_id() -> String:
	return combo_id if combo_ids().has(combo_id) else ""


func set_promo(id: String) -> Dictionary:
	ensure_loaded()
	if not owned:
		return {"ok": false, "reason": "not_owned", "message": "得先把炉边小馆买下来才能挂促销"}
	if promo_def(id).is_empty():
		return {"ok": false, "reason": "unknown_promo", "message": "没有这项小馆促销"}
	if current_promo_id() == id:
		return {"ok": true, "changed": false, "id": id, "message": "今日已经在用「%s」" % promo_name(id)}
	promo_mode = id
	shop_changed.emit()
	return {"ok": true, "changed": true, "id": id, "message": "今日促销已改为「%s」" % promo_name(id)}


func set_combo(id: String) -> Dictionary:
	ensure_loaded()
	if not owned:
		return {"ok": false, "reason": "not_owned", "message": "得先把炉边小馆买下来才能挂套餐牌"}
	var cid := id if id != "none" else ""
	if cid != "" and combo_def(cid).is_empty():
		return {"ok": false, "reason": "unknown_combo", "message": "没有这张套餐牌"}
	if current_combo_id() == cid:
		return {"ok": true, "changed": false, "id": cid, "message": "套餐牌没有变化"}
	combo_id = cid
	shop_changed.emit()
	if cid == "":
		return {"ok": true, "changed": true, "id": "", "message": "已撤下今日套餐牌"}
	return {"ok": true, "changed": true, "id": cid, "message": "今日套餐牌已挂上「%s」" % combo_name(cid)}


func _stock_indices() -> Array:
	var out: Array = []
	for i in trays.size():
		if tray_qty(trays[i] as Dictionary) > 0:
			out.append(i)
	return out


## 套餐要求开卖时套餐里的每道菜都还有货（按 slots 里的 item_id 去重判断）
func combo_ready(id: String, stock_indices: Array = []) -> bool:
	var cid := id if id != "none" else ""
	var def := combo_def(cid)
	if def.is_empty():
		return false
	var items := combo_items(cid)
	if items.is_empty():
		return false
	var have: Dictionary = {}
	for raw in stock_indices:
		var i := int(raw)
		if i < 0 or i >= trays.size():
			continue
		var t: Dictionary = trays[i]
		if tray_qty(t) <= 0:
			continue
		have[String(t.get("item_id", ""))] = true
	for it in items:
		if not have.has(String(it)):
			return false
	return true


func selected_combo_ready() -> bool:
	var cid := current_combo_id()
	if cid == "":
		return false
	return combo_ready(cid, _stock_indices())


func is_combo_ready_now(id: String) -> bool:
	return combo_ready(id, _stock_indices())


func combo_missing_items(id: String) -> Array:
	var have: Dictionary = {}
	for i in _stock_indices():
		have[String((trays[i] as Dictionary).get("item_id", ""))] = true
	var out: Array = []
	for raw in combo_items(id):
		if not have.has(String(raw)):
			out.append(String(raw))
	return out


## 某格在「当前促销 + 当前套餐牌」下的成交预估价（不改基础 unit_price）
func effective_unit_price(item_id: String, quality: String, tier: String, combo_active: bool = false, combo_member: bool = false) -> int:
	var base := unit_price(item_id, quality, tier)
	if base <= 0:
		return 0
	var pf := float(promo_def(current_promo_id()).get("price_mult", 1.0))
	var cf := 1.0
	if combo_active and combo_member:
		cf = float(combo_def(current_combo_id()).get("price_mult", 1.0))
	return maxi(1, int(round(float(base) * pf * cf)))


# ---------------------------------------------------------------- v1.37.0 看店学徒
func staff_def() -> Dictionary:
	var sd: Variant = cfg.get("staff", {})
	return sd if typeof(sd) == TYPE_DICTIONARY else {}


func staff_name() -> String:
	return String(staff_def().get("name", "看店学徒"))


func staff_hire_cost() -> int:
	return maxi(0, int(staff_def().get("hire_cost", 9800)))


func staff_daily_wage() -> int:
	return maxi(0, int(staff_def().get("daily_wage", 160)))


func staff_desc() -> String:
	return String(staff_def().get("desc", ""))


func staff_default_tier() -> String:
	return _norm_tier(String(staff_def().get("default_tier", "market")))


func hire_staff() -> Dictionary:
	ensure_loaded()
	if not owned:
		return {"ok": false, "reason": "not_owned", "message": "得先把炉边小馆买下来才能雇看店学徒"}
	if staff_hired:
		return {"ok": false, "reason": "already_hired", "message": "%s已经在店里帮你看店了" % staff_name()}
	var cost := staff_hire_cost()
	if not EconomyManager.can_afford(cost):
		return {"ok": false, "reason": "not_enough_money", "message": "雇佣%s要 %d 金，你现在只有 %d 金" % [staff_name(), cost, int(EconomyManager.money)]}
	var paid := EconomyManager.spend(cost, "town_shop_hire:%s" % String(staff_def().get("id", "apprentice")))
	if not paid:
		return {"ok": false, "reason": "payment_failed", "message": "付款没成功，钱还没扣，稍后再试"}
	staff_hired = true
	shop_changed.emit()
	return {"ok": true, "cost": cost, "message": "花了 %d 金雇佣%s。明早开始会自动代收营业款并补货" % [cost, staff_name()]}


## 清晨看店流程：若待领 >= 日薪，先扣日薪再把净额存入钱袋；否则待领保留累计。随后自动补货。
## day_index >= 0 时同一天只执行一次（由 TimeManager.day_started 传入）。
func run_staff_routine(day_index: int = -1) -> Dictionary:
	ensure_loaded()
	if not owned or not staff_hired:
		return {"ok": false, "reason": "not_hired", "message": "还没有雇看店学徒", "collected_net": 0, "wage_paid": 0, "restocked": 0}
	if day_index >= 0 and last_staff_day == day_index:
		return {"ok": false, "skipped": true, "reason": "already_ran", "collected_net": 0, "wage_paid": 0, "restocked": 0}
	if day_index >= 0:
		last_staff_day = day_index
	var wage := staff_daily_wage()
	var pending_before := pending_cash
	var collected_net := 0
	var wage_paid := 0
	var collect_skipped := ""
	if pending_cash <= 0:
		collect_skipped = "no_pending"
	elif pending_cash < wage:
		collect_skipped = "pending_below_wage"
	else:
		wage_paid = wage
		collected_net = pending_cash - wage
		pending_cash = 0
		staff_total_wages += wage_paid
		staff_total_collected += collected_net
		if collected_net > 0:
			EconomyManager.earn(collected_net, "town_shop_staff_collect")
			cash_collected.emit(collected_net)
	var restock := _staff_auto_restock()
	var restocked := int(restock.get("placed", 0))
	staff_total_restocked += restocked
	shop_changed.emit()
	return {
		"ok": true, "day": day_index, "pending_before": pending_before, "pending_after": pending_cash,
		"collected_net": collected_net, "wage_paid": wage_paid, "collect_skipped": collect_skipped,
		"restocked": restocked, "slots_touched": restock.get("slots_touched", []),
	}


## 把背包里的成品按「快过期优先、同菜同品质补齐现有格优先」自动摆进橱窗；过期菜跳过。
func _staff_auto_restock() -> Dictionary:
	var placed_total := 0
	var slots_touched: Array = []
	# v1.44.0：先吃小馆后仓，再吃背包；同一份菜按后仓优先排在人前面
	var entries := food_entries_in("town_shop_back")
	entries.append_array(bag_food_entries())
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ca := String(a.get("container", "bag"))
		var cb := String(b.get("container", "bag"))
		if ca != cb:
			return ca == "town_shop_back"
		var ea := bool(a.get("expired", false))
		var eb := bool(b.get("expired", false))
		if ea != eb:
			return not ea
		var ha := float(a.get("hours_left", 999.0))
		var hb := float(b.get("hours_left", 999.0))
		if absf(ha - hb) > 0.0001:
			return ha < hb
		var ka := "%s|%s|%s" % [String(a.get("item_id", "")), String(a.get("quality", "")), String(a.get("batch_id", ""))]
		var kb := "%s|%s|%s" % [String(b.get("item_id", "")), String(b.get("quality", "")), String(b.get("batch_id", ""))]
		return ka < kb
	)
	var default_tier := staff_default_tier()
	var safety := 0
	for raw in entries:
		var e: Dictionary = raw
		if bool(e.get("expired", false)):
			continue
		var item_id := String(e.get("item_id", ""))
		var quality := String(e.get("quality", "UNKNOWN"))
		var batch_id := String(e.get("batch_id", ""))
		var remaining := maxi(0, int(e.get("count", 0)))
		while remaining > 0 and safety < 256:
			safety += 1
			var target := _find_tray_for(item_id, quality, -1)
			if target < 0:
				break
			var res := place_from(String(e.get("container", "bag")), item_id, quality, batch_id, default_tier, -1, target)
			if not bool(res.get("ok", false)):
				break
			var got := int(res.get("placed", 0))
			if got <= 0:
				break
			placed_total += got
			remaining -= got
			if not slots_touched.has(target):
				slots_touched.append(target)
	return {"ok": true, "placed": placed_total, "slots_touched": slots_touched}


func stack_limit() -> int:
	return int(cfg.get("stack_limit", 12))


func _empty_trays() -> Array:
	var arr: Array = []
	for _i in slots_count():
		arr.append(_new_tray())
	return arr


func _new_tray(tier: String = "") -> Dictionary:
	var t := tier if tier != "" else String(cfg.get("default_tier", "market"))
	if not (cfg.get("tiers", {}) as Dictionary).has(t):
		t = "market"
	return {"item_id": "", "quality": "", "tier": t, "batches": []}


func tier_ids() -> Array:
	var keys: Array = (cfg.get("tiers", {}) as Dictionary).keys()
	if keys.is_empty():
		return ["budget", "market", "premium"]
	return keys


func tier_def(tier: String) -> Dictionary:
	var td: Dictionary = cfg.get("tiers", {})
	if td.has(tier) and typeof(td[tier]) == TYPE_DICTIONARY:
		return td[tier]
	return td.get("market", {"name": "市价", "price_mult": 1.0, "traffic_mult": 1.0})


func tier_name(tier: String) -> String:
	return String(tier_def(tier).get("name", tier))


func _norm_quality(q: String) -> String:
	var s := q.strip_edges()
	if Q_IDS.has(s):
		return s
	if Q_ALIASES.has(s):
		return String(Q_ALIASES[s])
	return "UNKNOWN"


func _norm_tier(tier: String) -> String:
	return tier if (cfg.get("tiers", {}) as Dictionary).has(tier) else String(cfg.get("default_tier", "market"))


## 只收成品食物：type == food 且有正售价值（排除生食材、材料、工具）
func item_allowed(item_id: String) -> bool:
	if item_id == "":
		return false
	var d := InventoryManager.get_def(item_id)
	if d.is_empty():
		return false
	if String(d.get("type", "")) != "food":
		return false
	return int(d.get("price", 0)) > 0


func food_base_price(item_id: String) -> int:
	var d := InventoryManager.get_def(item_id)
	if String(d.get("type", "")) != "food":
		return 0
	return maxi(0, int(d.get("price", 0)))


## 基准价 × 品质系数 × 档位倍率（四舍五入，最低 1 金）
func unit_price(item_id: String, quality: String, tier: String) -> int:
	var base := food_base_price(item_id)
	if base <= 0:
		return 0
	var qf := float(InventoryManager.quality_price_factor(_norm_quality(quality)))
	var pf := float(tier_def(_norm_tier(tier)).get("price_mult", 1.0))
	return maxi(1, int(round(float(base) * qf * pf)))


func dish_category(item_id: String) -> String:
	var low := item_id.to_lower()
	for raw in cfg.get("category_rules", []):
		var r: Dictionary = raw
		for kw in r.get("keywords", []):
			if low.find(String(kw).to_lower()) >= 0:
				return String(r.get("category", "主食"))
	return String(cfg.get("fallback_category", "主食"))


func tray_qty(tray: Dictionary) -> int:
	var n := 0
	for raw in tray.get("batches", []):
		n += int((raw as Dictionary).get("qty", 0))
	return n


func total_inventory() -> int:
	var n := 0
	for t in trays:
		n += tray_qty(t as Dictionary)
	return n


## 单批保鲜：返回 ratio（0~1+）、expired、factor（0.6~1.0）、percent、hours_left
func batch_freshness(item_id: String, quality: String, created: int, keeping: float, now: int = -1) -> Dictionary:
	var t := now if now >= 0 else int(TimeManager.world_minutes_total)
	var bs := float(InventoryManager.batch_shelf_minutes(item_id, {
		"created": created, "keeping": keeping, "quality": _norm_quality(quality),
	}))
	if bs <= 0.0:
		return {"ratio": 0.0, "expired": false, "factor": 1.0, "percent": 100, "hours_left": 999.0}
	var age := maxf(0.0, float(t - created))
	var ratio := age / bs
	var fresh: Dictionary = cfg.get("freshness", {})
	var fmin := float(fresh.get("min_factor", 0.60))
	var span := float(fresh.get("span", 0.40))
	var factor := clampf(1.0 - span * ratio, fmin, 1.0)
	var percent := clampi(int(round((1.0 - clampf(ratio, 0.0, 1.0)) * 100.0)), 0, 100)
	var hours_left := maxf(0.0, (bs - age) / 60.0)
	return {"ratio": ratio, "expired": ratio >= 1.0, "factor": factor, "percent": percent, "hours_left": hours_left}


func tray_freshness(tray: Dictionary, now: int = -1) -> Dictionary:
	var item_id := String(tray.get("item_id", ""))
	var quality := String(tray.get("quality", ""))
	var qty := 0
	var expired_n := 0
	var weighted := 0.0
	var worst_percent := 100
	var soonest_hours := 999.0
	for raw in tray.get("batches", []):
		var b: Dictionary = raw
		var n := int(b.get("qty", 0))
		if n <= 0:
			continue
		var f := batch_freshness(item_id, quality, int(b.get("created", 0)), float(b.get("keeping", 1.0)), now)
		qty += n
		if bool(f.expired):
			expired_n += n
		weighted += float(f.factor) * float(n)
		worst_percent = mini(worst_percent, int(f.percent))
		soonest_hours = minf(soonest_hours, float(f.hours_left))
	return {
		"factor": weighted / float(qty) if qty > 0 else 0.0,
		"percent": worst_percent if qty > 0 else 100,
		"expired": expired_n,
		"hours_left": soonest_hours if qty > 0 else 999.0,
	}


func tray_view(index: int) -> Dictionary:
	if index < 0 or index >= trays.size():
		return {}
	var tray: Dictionary = trays[index]
	var item_id := String(tray.get("item_id", ""))
	var qty := tray_qty(tray)
	var empty := item_id == "" or qty <= 0
	var quality := String(tray.get("quality", ""))
	var tier := _norm_tier(String(tray.get("tier", "")))
	var fr := tray_freshness(tray) if not empty else {"percent": 100, "factor": 0.0, "expired": 0, "hours_left": 999.0}
	var def := InventoryManager.get_def(item_id) if not empty else {}
	var cid := current_combo_id()
	var c_ready := cid != "" and combo_ready(cid, _stock_indices())
	var c_member := c_ready and combo_items(cid).has(item_id)
	return {
		"index": index, "empty": empty, "item_id": item_id,
		"name": String(def.get("name", item_id)),
		"quality": quality, "quality_name": InventoryManager.quality_display(quality) if quality != "" else "",
		"tier": tier, "tier_name": tier_name(tier), "qty": qty, "cap": stack_limit(),
		"unit_price": unit_price(item_id, quality, tier) if not empty else 0,
		"sale_price": effective_unit_price(item_id, quality, tier, c_ready, c_member) if not empty else 0,
		"combo_member": c_member,
		"fresh_percent": int(fr.percent), "expired": int(fr.expired),
		"batches": (tray.get("batches", []) as Array).duplicate(true),
	}


## 背包中可上架的成品列表（含批次、保鲜与过期状态），给 UI 选择面板用
func bag_food_entries() -> Array:
	return food_entries_in("bag")


## 某个容器里能上架的成品菜（背包 / 小馆后仓共用一套成色与新鲜度算法）
func food_entries_in(cid: String) -> Array:
	var out: Array = []
	var c = InventoryManager.get_container(cid)
	if c == null:
		return out
	var seen: Dictionary = {}
	for entry in InventoryManager.list_container(cid):
		var e: Dictionary = entry
		var item_id := String(e.get("id", ""))
		if seen.has(item_id) or not item_allowed(item_id):
			continue
		seen[item_id] = true
		var def := InventoryManager.get_def(item_id)
		var sname := String(def.get("name", item_id))
		for raw in InventoryManager.batches_in(cid, item_id):
			var sl: Dictionary = raw
			var n := int(sl.get("count", 0))
			if n <= 0:
				continue
			var q := _norm_quality(String(sl.get("quality", "UNKNOWN")))
			var created := int(sl.get("created", 0))
			var keeping := float(sl.get("keeping", 1.0))
			var fresh := batch_freshness(item_id, q, created, keeping)
			var shelf_base := InventoryManager.batch_shelf_minutes(item_id, {"created": created, "keeping": keeping, "quality": q})
			out.append({
				"container": cid,
				"key": "%s|%s|%s" % [item_id, String(sl.get("batch_id", "")), q],
				"item_id": item_id, "name": sname, "quality": q,
				"quality_name": InventoryManager.quality_display(q),
				"batch_id": String(sl.get("batch_id", "")), "count": n,
				"created": created, "keeping": keeping,
				"expired": bool(fresh.expired), "fresh_percent": int(fresh.percent),
				"hours_left": float(fresh.hours_left), "shelf_minutes": shelf_base,
				"created_text": _world_minutes_text(created),
				"category": dish_category(item_id),
			})
		var untracked := InventoryManager.untracked_in("bag", item_id)
		if untracked > 0:
			out.append({
				"key": "%s|__untracked__|UNKNOWN" % item_id,
				"item_id": item_id, "name": sname, "quality": "UNKNOWN", "quality_name": InventoryManager.quality_display("UNKNOWN"),
				"batch_id": "__untracked__", "count": untracked,
				"created": int(TimeManager.world_minutes_total), "keeping": 1.0,
				"expired": false, "fresh_percent": 100, "hours_left": 999.0, "shelf_minutes": -1.0,
				"created_text": "旧批次", "category": dish_category(item_id),
			})
	return out


func _world_minutes_text(total: int) -> String:
	var d := int(total / 1440)
	var m := int(total % 1440)
	return "%s %02d:%02d" % [TownEventsManager.date_text(d), int(m / 60), m % 60]


# ---------------------------------------------------------------- 购买
func buy_shop() -> Dictionary:
	ensure_loaded()
	if owned:
		return {"ok": false, "reason": "already_owned", "message": "炉边小馆已经是你的了，直接推门进去吧"}
	var price := shop_price()
	if not EconomyManager.can_afford(price):
		return {"ok": false, "reason": "not_enough_money", "message": "买下炉边小馆要 %d 金，你现在只有 %d 金" % [price, int(EconomyManager.money)]}
	var paid := EconomyManager.spend(price, "town_shop_purchase:%s" % String(cfg.get("id", "hearth_and_ladle")))
	if not paid:
		return {"ok": false, "reason": "payment_failed", "message": "付款没成功，钱还没扣，稍后再试"}
	owned = true
	shop_changed.emit()
	return {"ok": true, "price": price, "message": "花了 %d 金买下炉边小馆！橱窗、陈列台和收银台都归你用了" % price}


# ---------------------------------------------------------------- 上架 / 改价 / 取出
func _find_tray_for(item_id: String, quality: String, slot_index: int) -> int:
	if slot_index >= 0:
		if slot_index >= trays.size():
			return -1
		var t: Dictionary = trays[slot_index]
		if tray_qty(t) <= 0:
			return slot_index
		if String(t.get("item_id", "")) == item_id and _norm_quality(String(t.get("quality", ""))) == quality:
			return slot_index
		return -1
	var empty_idx := -1
	for i in trays.size():
		var t: Dictionary = trays[i]
		var q := tray_qty(t)
		if q <= 0:
			if empty_idx < 0:
				empty_idx = i
		elif String(t.get("item_id", "")) == item_id and _norm_quality(String(t.get("quality", ""))) == quality and q < stack_limit():
			return i
	if empty_idx >= 0:
		return empty_idx
	return -1


func place_from_bag(item_id: String, quality: String = "", batch_id: String = "", tier: String = "market", count: int = -1, slot_index: int = -1) -> Dictionary:
	return place_from("bag", item_id, quality, batch_id, tier, count, slot_index)


## v1.44.0：从任意容器上架（背包 / 小馆后仓）。逻辑与旧 place_from_bag 完全一致，
## 只是把「从哪拿」参数化，学徒补货就能先吃后仓、再吃背包。
func place_from(cid: String, item_id: String, quality: String = "", batch_id: String = "", tier: String = "market", count: int = -1, slot_index: int = -1) -> Dictionary:
	ensure_loaded()
	if not owned:
		return {"ok": false, "reason": "not_owned", "message": "得先把炉边小馆买下来"}
	if not item_allowed(item_id):
		return {"ok": false, "reason": "not_food", "message": "这里只收做好的成品食物，生食材和材料不能上架"}
	var now := int(TimeManager.world_minutes_total)
	var chosen_slice: Dictionary = {}
	if batch_id == "__untracked__":
		var un := InventoryManager.untracked_in(cid, item_id)
		if un <= 0:
			return {"ok": false, "reason": "not_in_bag", "message": "这一仓里已经没有这份菜了"}
		chosen_slice = {"batch_id": "__untracked__", "count": un, "created": now,
			"keeping": 1.0, "quality": "UNKNOWN"}
	else:
		for raw in InventoryManager.batches_in(cid, item_id):
			var sl: Dictionary = raw
			if int(sl.get("count", 0)) <= 0:
				continue
			if batch_id != "" and String(sl.get("batch_id", "")) != batch_id:
				continue
			chosen_slice = sl.duplicate(true)
			if batch_id == "" and quality != "" and _norm_quality(String(sl.get("quality", "UNKNOWN"))) != _norm_quality(quality):
				chosen_slice = {}
				continue
			break
	if chosen_slice.is_empty():
		return {"ok": false, "reason": "not_in_bag", "message": "这一仓里找不到这一批菜"}
	if batch_id == "" and String(chosen_slice.get("batch_id", "")) != "__untracked__":
		batch_id = String(chosen_slice.get("batch_id", ""))
	var q := _norm_quality(String(chosen_slice.get("quality", "UNKNOWN")))
	if quality != "" and _norm_quality(quality) != q:
		return {"ok": false, "reason": "quality_mismatch", "message": "这批菜的成色对不上"}
	var created := int(chosen_slice.get("created", now))
	var keeping := float(chosen_slice.get("keeping", 1.0))
	var fresh := batch_freshness(item_id, q, created, keeping, now)
	if bool(fresh.expired):
		return {"ok": false, "reason": "expired", "message": "这份菜已经放坏了，不能再上架卖"}
	if slot_index >= trays.size():
		return {"ok": false, "reason": "bad_slot", "message": "没有这一格橱窗"}
	var idx := _find_tray_for(item_id, q, slot_index)
	if idx < 0:
		if slot_index >= 0:
			return {"ok": false, "reason": "slot_mismatch", "message": "这一格只能放同菜品、同品质的成品"}
		return {"ok": false, "reason": "no_space", "message": "%d 格橱窗已经满了（或没有空格）" % slots_count()}
	var tray: Dictionary = trays[idx]
	var cur_qty := tray_qty(tray)
	var cap_left := maxi(0, stack_limit() - cur_qty)
	var slice_count := int(chosen_slice.get("count", 0))
	var want := slice_count if count < 0 else mini(count, slice_count)
	var take := mini(want, cap_left)
	if take <= 0:
		return {"ok": false, "reason": "tray_full", "message": "这一格已经放满 %d 份了" % stack_limit()}
	var got := 0
	if batch_id == "__untracked__":
		got = InventoryManager.remove_from(cid, item_id, take)
	else:
		got = InventoryManager.remove_batch_from(cid, item_id, batch_id, take)
	if got <= 0:
		return {"ok": false, "reason": "remove_failed", "message": "从仓库取菜失败"}
	if cur_qty <= 0:
		tray = _new_tray(_norm_tier(tier))
		tray["item_id"] = item_id
		tray["quality"] = q
		trays[idx] = tray
	# 同批（同 created/keeping）合并，否则追加为新批次
	var merged := false
	for raw in tray.get("batches", []):
		var b: Dictionary = raw
		if int(b.get("created", 0)) == created and absf(float(b.get("keeping", 1.0)) - keeping) < 0.0001:
			b["qty"] = int(b.get("qty", 0)) + got
			merged = true
			break
	if not merged:
		(tray.get("batches", []) as Array).append({"created": created, "keeping": keeping, "qty": got})
	shop_changed.emit()
	return {"ok": true, "slot": idx, "placed": got, "message": "上架 %s ×%d（%s · %s）" % [
		String(InventoryManager.get_def(item_id).get("name", item_id)), got,
		InventoryManager.quality_display(q), tier_name(String(tray.get("tier", "market")))]}


func change_tier(index: int, tier: String) -> Dictionary:
	ensure_loaded()
	if not owned:
		return {"ok": false, "reason": "not_owned", "message": "还没买下炉边小馆"}
	if index < 0 or index >= trays.size():
		return {"ok": false, "reason": "bad_slot", "message": "没有这一格"}
	var t: Dictionary = trays[index]
	if tray_qty(t) <= 0:
		return {"ok": false, "reason": "empty", "message": "这一格还空着，先上架再定价"}
	var nt := _norm_tier(tier)
	t["tier"] = nt
	shop_changed.emit()
	return {"ok": true, "message": "第 %d 格改为「%s」定价" % [index + 1, tier_name(nt)]}


## 取出整格。若含过期批次且 discard_expired=false，先返回 expired_confirm 让 UI 二次确认；
## 确认后过期批次直接丢弃、不背包、不产生收入。背包容量不足时整次拒绝、不动库存。
func remove_tray(index: int, discard_expired: bool = false) -> Dictionary:
	ensure_loaded()
	if not owned:
		return {"ok": false, "reason": "not_owned", "message": "还没买下炉边小馆"}
	if index < 0 or index >= trays.size():
		return {"ok": false, "reason": "bad_slot", "message": "没有这一格"}
	var tray: Dictionary = trays[index]
	var qty := tray_qty(tray)
	if qty <= 0:
		return {"ok": false, "reason": "empty", "message": "这一格本来就是空的"}
	var item_id := String(tray.get("item_id", ""))
	var quality := _norm_quality(String(tray.get("quality", "")))
	var now := int(TimeManager.world_minutes_total)
	var keep_batches: Array = []
	var discarded := 0
	for raw in tray.get("batches", []):
		var b: Dictionary = raw
		var n := int(b.get("qty", 0))
		if n <= 0:
			continue
		var fr := batch_freshness(item_id, quality, int(b.get("created", 0)), float(b.get("keeping", 1.0)), now)
		if bool(fr.expired):
			discarded += n
		else:
			keep_batches.append({"created": int(b.get("created", 0)), "keeping": float(b.get("keeping", 1.0)), "qty": n})
	if discarded > 0 and not discard_expired:
		return {"ok": false, "reason": "expired_confirm", "discarded": discarded,
			"message": "这一格里有 %d 份已经变质，取出将直接丢弃，确认吗？" % discarded}
	var to_bag := qty - discarded
	var c = InventoryManager.get_container("bag")
	if to_bag > 0 and (c == null or not c.can_accept(item_id, "food", to_bag)):
		return {"ok": false, "reason": "bag_full", "message": "背包腾不出 %d 份的位置，这次取出取消（橱窗未动）" % to_bag}
	var added := 0
	var added_records: Array = []
	for b in keep_batches:
		var bd: Dictionary = b
		var before_ids: Dictionary = {}
		for raw in InventoryManager.batches_in("bag", item_id):
			before_ids[String((raw as Dictionary).get("batch_id", ""))] = true
		var got := InventoryManager.add_batch_to("bag", item_id, int(bd.qty), int(bd.created), "town_shop_return", quality, false, float(bd.keeping), {})
		if got <= 0:
			break
		added += got
		# 记下本次新增的背包批次 id，异常回滚时按 id 精确撤回，不误删用户已有批次
		for raw in InventoryManager.batches_in("bag", item_id):
			var sl: Dictionary = raw
			var bid := String(sl.get("batch_id", ""))
			if not before_ids.has(bid):
				added_records.append({"batch_id": bid, "qty": got})
				break
	if added < to_bag:
		for rec in added_records:
			var rr: Dictionary = rec
			InventoryManager.remove_batch_from("bag", item_id, String(rr.batch_id), int(rr.qty))
		# 橱窗批次这一段从未改动，回滚后仍是原样
		return {"ok": false, "reason": "bag_full", "message": "背包装不下，取出取消（橱窗未动）"}
	trays[index] = _new_tray(_norm_tier(String(tray.get("tier", "market"))))
	shop_changed.emit()
	var msg := "取回 %s ×%d 到背包" % [String(InventoryManager.get_def(item_id).get("name", item_id)), added]
	if discarded > 0:
		msg += "；另有 %d 份变质菜已丢弃" % discarded
	return {"ok": true, "returned": added, "discarded": discarded, "message": msg}


# ---------------------------------------------------------------- 客流与日切结算
func _snapshot_day(day_index: int) -> Dictionary:
	var d := maxi(0, day_index)
	var season := int(d / 14) % 4
	var day_in_season := d % 14 + 1
	var weather := int(WeatherManager.weather) if d == int(TimeManager.day_index) else 0
	var fest_id := ""
	var fest_name := ""
	for raw in FestivalManager.festivals:
		var f: Dictionary = raw
		if int(f.get("season", -1)) == season and int(f.get("day", -1)) == day_in_season:
			fest_id = String(f.get("id", ""))
			fest_name = String(f.get("name", ""))
			break
	var fair := bool(TownEventsManager.is_fair_day(d))
	var events: Array = []
	if TownEventsManager.has_method("events_for_day"):
		for raw in TownEventsManager.events_for_day(d, season, weather):
			var e: Dictionary = raw
			events.append(String(e.get("title", "")))
	var snap := {
		"day": d, "season": season, "day_in_season": day_in_season,
		"weather": weather, "weather_name": String(WEATHER_NAMES[clampi(weather, 0, 3)]),
		"fair": fair, "festival_id": fest_id, "festival_name": fest_name,
		"events": events, "date_text": TownEventsManager.date_text(d),
	}
	_day_snapshots[d] = snap
	return snap


func _snap_for(day_index: int) -> Dictionary:
	if _day_snapshots.has(day_index):
		return (_day_snapshots[day_index] as Dictionary).duplicate(true)
	# 读档/测试直接设定日期时兜底：天气按当前或晴，事件与集市日仍按世界日确定性重算
	return _snapshot_day(day_index)


func _on_day_started(day_index: int) -> void:
	_snapshot_day(day_index)
	if day_index > 0:
		settle_day(day_index - 1)
		if owned and staff_hired:
			run_staff_routine(day_index)


func _calc_traffic(snap: Dictionary, stock_indices: Array) -> Dictionary:
	var tc: Dictionary = cfg.get("traffic", {})
	var rep_level := 0
	if ReputationManager.has_method("current_level"):
		rep_level = int(ReputationManager.current_level())
	var base := float(int(tc.get("base", 6)) + int(floor(float(rep_level) / float(maxi(1, int(tc.get("reputation_levels_per_guest", 2)))))))
	var weather_adj := 0
	var w := int(snap.get("weather", 0))
	if w == 2:
		weather_adj = int(tc.get("rain_penalty", -1))
	elif w == 3:
		weather_adj = int(tc.get("storm_penalty", -2))
	var fair_bonus := int(tc.get("fair_bonus", 2)) if bool(snap.get("fair", false)) else 0
	var festival_bonus := int(tc.get("festival_bonus", 4)) if String(snap.get("festival_id", "")) != "" else 0
	var sign_mult := float(upgrade_def("signboard").get("traffic_mult", 1.0)) if upgrade_owned("signboard") else 1.0
	var promo := promo_def(current_promo_id())
	var promo_tm := float(promo.get("traffic_mult", 1.0))
	var raw_adjusted := maxf(float(int(tc.get("min_guests", 3))), base + float(weather_adj + fair_bonus + festival_bonus))
	var adjusted := maxf(float(int(tc.get("min_guests", 3))), raw_adjusted * sign_mult * promo_tm)
	var weighted := 0.0
	var total_qty := 0
	var cats: Dictionary = {}
	for raw in stock_indices:
		var i := int(raw)
		var tray: Dictionary = trays[i]
		var qty := tray_qty(tray)
		if qty <= 0:
			continue
		total_qty += qty
		weighted += float(qty) * float(tier_def(String(tray.get("tier", "market"))).get("traffic_mult", 1.0))
		cats[dish_category(String(tray.get("item_id", "")))] = true
	var tier_mult := weighted / float(total_qty) if total_qty > 0 else 1.0
	var div_count := cats.size()
	var per_cat := float(tc.get("diversity_per_category", 0.08))
	var div_cap := float(tc.get("diversity_cap", 0.32))
	if upgrade_owned("dining_corner"):
		per_cat += float(upgrade_def("dining_corner").get("diversity_per_category_bonus", 0.0))
		div_cap += float(upgrade_def("dining_corner").get("diversity_cap_bonus", 0.0))
	var div_bonus := minf(div_cap, per_cat * float(maxi(0, div_count - 1)))
	var cid := current_combo_id()
	var cdef := combo_def(cid)
	var combo_active := cid != "" and combo_ready(cid, stock_indices)
	var combo_bonus := int(cdef.get("traffic_bonus", 0)) if combo_active else 0
	var combo_pm := float(cdef.get("price_mult", 1.0)) if combo_active else 1.0
	var guests := maxi(1, int(round(adjusted * tier_mult * (1.0 + div_bonus) + float(combo_bonus))))
	return {
		"guests": guests, "base": base, "rep_level": rep_level,
		"weather_adj": weather_adj, "fair_bonus": fair_bonus, "festival_bonus": festival_bonus,
		"adjusted": adjusted, "raw_adjusted": raw_adjusted, "sign_mult": sign_mult,
		"promo_id": current_promo_id(), "promo_name": String(promo.get("name", "")),
		"promo_traffic_mult": promo_tm, "promo_price_mult": float(promo.get("price_mult", 1.0)),
		"combo_selected_id": cid, "combo_id": cid if combo_active else "",
		"combo_name": String(cdef.get("name", "")) if combo_active else "",
		"combo_active": combo_active, "combo_bonus_guests": combo_bonus, "combo_price_mult": combo_pm,
		"tier_mult": tier_mult, "diversity_count": div_count,
		"diversity_bonus": div_bonus, "categories": cats.keys(),
	}


func preview_traffic(snap: Dictionary = {}) -> Dictionary:
	ensure_loaded()
	var use_snap := snap if not snap.is_empty() else _snap_for(int(TimeManager.day_index))
	var idxs: Array = []
	var rep_level := int(ReputationManager.current_level()) if ReputationManager.has_method("current_level") else 0
	for i in trays.size():
		if tray_qty(trays[i] as Dictionary) > 0:
			idxs.append(i)
	if idxs.is_empty():
		# 空店也给出今日基准客流（UI 顶部展示），不乘档位/多样性
		var tc: Dictionary = cfg.get("traffic", {})
		var base := float(int(tc.get("base", 6)) + int(floor(float(rep_level) / float(maxi(1, int(tc.get("reputation_levels_per_guest", 2)))))))
		var adj := base
		if int(use_snap.get("weather", 0)) == 2:
			adj += float(tc.get("rain_penalty", -1))
		elif int(use_snap.get("weather", 0)) == 3:
			adj += float(tc.get("storm_penalty", -2))
		if bool(use_snap.get("fair", false)):
			adj += float(tc.get("fair_bonus", 2))
		if String(use_snap.get("festival_id", "")) != "":
			adj += float(tc.get("festival_bonus", 4))
		adj = maxf(float(tc.get("min_guests", 3)), adj)
		var sign_mult := float(upgrade_def("signboard").get("traffic_mult", 1.0)) if upgrade_owned("signboard") else 1.0
		var promo := promo_def(current_promo_id())
		var promo_tm := float(promo.get("traffic_mult", 1.0))
		adj = maxf(float(tc.get("min_guests", 3)), adj * sign_mult * promo_tm)
		return {"guests": int(round(adj)), "base": base, "adjusted": adj, "raw_adjusted": adj / maxf(0.01, sign_mult * promo_tm), "sign_mult": sign_mult, "tier_mult": 1.0,
			"promo_id": current_promo_id(), "promo_name": String(promo.get("name", "")),
			"promo_traffic_mult": promo_tm, "promo_price_mult": float(promo.get("price_mult", 1.0)),
			"combo_selected_id": current_combo_id(), "combo_id": "", "combo_name": "", "combo_active": false,
			"combo_bonus_guests": 0, "combo_price_mult": 1.0,
			"diversity_count": 0, "diversity_bonus": 0.0, "empty": true, "snap": use_snap}
	var res := _calc_traffic(use_snap, idxs)
	res["empty"] = false
	res["snap"] = use_snap
	return res


func settle_day(business_day: int) -> Dictionary:
	ensure_loaded()
	if not owned:
		return {"ok": false, "skipped": true, "reason": "not_owned"}
	if business_day < 0:
		return {"ok": false, "skipped": true, "reason": "bad_day"}
	if last_settled_day == business_day:
		return {"ok": false, "skipped": true, "reason": "already_settled"}
	var had_stock := total_inventory()
	last_settled_day = business_day
	if had_stock <= 0:
		return {"ok": true, "empty": true, "skipped": false, "sold": 0, "revenue": 0, "lost": 0}
	var snap := _snap_for(business_day)
	var now := int(TimeManager.world_minutes_total)
	var lines: Array = []
	var active: Array = []
	var total_lost := 0
	var total_lost_value := 0
	# 第一步：过期下架（记损耗），剩余批次继续保鲜并参与当晚销售
	for i in trays.size():
		var tray: Dictionary = trays[i]
		if tray_qty(tray) <= 0:
			continue
		var item_id := String(tray.get("item_id", ""))
		var quality := _norm_quality(String(tray.get("quality", "")))
		var tier := _norm_tier(String(tray.get("tier", "market")))
		var fresh_batches: Array = []
		var lost_here := 0
		for raw in tray.get("batches", []):
			var b: Dictionary = raw
			var n := int(b.get("qty", 0))
			if n <= 0:
				continue
			var fr := batch_freshness(item_id, quality, int(b.get("created", 0)), float(b.get("keeping", 1.0)), now)
			if bool(fr.expired):
				lost_here += n
			else:
				fresh_batches.append({"created": int(b.get("created", 0)), "keeping": float(b.get("keeping", 1.0)), "qty": n})
		tray["batches"] = fresh_batches
		var remaining_before_sale := tray_qty(tray)
		var lost_value := lost_here * unit_price(item_id, quality, tier)
		total_lost += lost_here
		total_lost_value += lost_value
		if remaining_before_sale > 0:
			active.append(i)
		lines.append({
			"slot": i, "item_id": item_id, "name": String(InventoryManager.get_def(item_id).get("name", item_id)),
			"quality": quality, "quality_name": InventoryManager.quality_display(quality),
			"tier": tier, "tier_name": tier_name(tier), "category": dish_category(item_id),
			"unit_price": unit_price(item_id, quality, tier),
			"shelved": remaining_before_sale + lost_here, "available": remaining_before_sale,
			"sold": 0, "subtotal": 0, "remaining": remaining_before_sale,
			"lost": lost_here, "lost_value": lost_value,
		})
	var p_id := current_promo_id()
	var p_def := promo_def(p_id)
	var p_tm := float(p_def.get("traffic_mult", 1.0))
	var p_pm := float(p_def.get("price_mult", 1.0))
	var c_sel := current_combo_id()
	var c_def := combo_def(c_sel)
	var c_active := c_sel != "" and combo_ready(c_sel, active)
	var c_pm := float(c_def.get("price_mult", 1.0)) if c_active else 1.0
	var c_bonus_g := int(c_def.get("traffic_bonus", 0)) if c_active else 0
	if active.is_empty():
		# 全部过期：仍然记一笔损耗账，收银台能看到
		if lines.is_empty():
			return {"ok": true, "empty": true, "skipped": false, "sold": 0, "revenue": 0, "lost": 0}
		var loss_entry := {
			"day": business_day, "date_text": String(snap.date_text), "weather": int(snap.weather),
			"weather_name": String(snap.weather_name), "fair": bool(snap.fair),
			"festival_id": String(snap.festival_id), "festival_name": String(snap.festival_name),
			"guests": 0, "sold": 0, "revenue": 0, "lost": total_lost, "lost_value": total_lost_value,
			"lines": lines, "base": 0.0, "tier_mult": 1.0, "diversity_count": 0, "diversity_bonus": 0.0,
			"promo_id": p_id, "promo_name": String(p_def.get("name", "")),
			"promo_traffic_mult": p_tm, "promo_price_mult": p_pm,
			"combo_selected_id": c_sel, "combo_id": "", "combo_name": "", "combo_active": false,
			"combo_bonus_guests": 0, "combo_price_mult": 1.0, "combo_bonus_revenue": 0,
		}
		ledger.append(loss_entry)
		_trim_ledger()
		shop_changed.emit()
		settled.emit(loss_entry)
		var loss_ret := loss_entry.duplicate(true)
		loss_ret["ok"] = true
		return loss_ret
	var tr := _calc_traffic(snap, active)
	var guests := int(tr.guests)
	var combo_members: Dictionary = {}
	if c_active:
		for it in combo_items(c_sel):
			combo_members[String(it)] = true
	for raw in lines:
		var ln: Dictionary = raw
		var b_unit := int(ln.get("unit_price", 0))
		var ln_item := String(ln.get("item_id", ""))
		var is_member := c_active and combo_members.has(ln_item)
		var eff := effective_unit_price(ln_item, String(ln.get("quality", "")), String(ln.get("tier", "market")), c_active, is_member)
		ln["base_unit_price"] = b_unit
		ln["unit_price"] = eff
		ln["combo_member"] = is_member
		ln["combo_bonus"] = 0
	# 第二步：按品质 × 保鲜 × 同菜重复衰减算每格权重，最大余数法分配客人
	var weights: Array = []
	var caps: Array = []
	var exacts: Array = []
	var alloc: Array = []
	var total_w := 0.0
	var seen_items: Dictionary = {}
	var decay := float(cfg.get("repeat_decay", 0.75))
	for raw in active:
		var i := int(raw)
		var tray: Dictionary = trays[i]
		var item_id := String(tray.get("item_id", ""))
		var quality := _norm_quality(String(tray.get("quality", "")))
		var qty := tray_qty(tray)
		var fr := tray_freshness(tray, now)
		var rep := int(seen_items.get(item_id, 0))
		seen_items[item_id] = rep + 1
		var w := float(InventoryManager.quality_price_factor(quality)) * float(fr.factor) * pow(decay, float(rep))
		w = maxf(0.0001, w)
		weights.append(w)
		caps.append(qty)
		total_w += w
	var allocated := 0
	for k in active.size():
		var ex := float(guests) * float(weights[k]) / total_w
		exacts.append(ex)
		var a := mini(int(caps[k]), int(floor(ex)))
		alloc.append(a)
		allocated += a
	var left := maxi(0, guests - allocated)
	var guard := 0
	while left > 0 and guard < 10000:
		guard += 1
		var best := -1
		var best_rem := -1.0
		var best_w := -1.0
		for k in active.size():
			if int(alloc[k]) >= int(caps[k]):
				continue
			var rem: float = float(exacts[k]) - float(floor(float(exacts[k])))
			if rem > best_rem + 0.000001 or (absf(rem - best_rem) <= 0.000001 and float(weights[k]) > best_w):
				best = k
				best_rem = rem
				best_w = float(weights[k])
		if best < 0:
			break
		alloc[best] = int(alloc[best]) + 1
		left -= 1
	# 第三步：按分配结果扣库存（同格内按最早批次先卖），累计收入进待领
	var total_sold := 0
	var total_revenue := 0
	var combo_bonus_revenue := 0
	for k in active.size():
		var i := int(active[k])
		var sold := int(alloc[k])
		var line: Dictionary = {}
		for raw in lines:
			if int((raw as Dictionary).slot) == i:
				line = raw
				break
		if line.is_empty():
			continue
		var unit := int(line.unit_price)
		var base_unit := int(line.get("base_unit_price", unit))
		var subtotal := sold * unit
		line["sold"] = sold
		line["subtotal"] = subtotal
		if bool(line.get("combo_member", false)):
			line["combo_bonus"] = maxi(0, (unit - base_unit) * sold)
			combo_bonus_revenue += int(line["combo_bonus"])
		total_sold += sold
		total_revenue += subtotal
		if sold > 0:
			var tray: Dictionary = trays[i]
			var bleft := sold
			var bnew: Array = []
			for raw in tray.get("batches", []):
				var b: Dictionary = raw
				var n := int(b.get("qty", 0))
				if bleft > 0 and n > 0:
					var take := mini(bleft, n)
					n -= take
					bleft -= take
				if n > 0:
					bnew.append({"created": int(b.get("created", 0)), "keeping": float(b.get("keeping", 1.0)), "qty": n})
			tray["batches"] = bnew
			if tray_qty(tray) <= 0:
				trays[i] = _new_tray(String(tray.get("tier", "market")))
			else:
				trays[i] = tray
			line["remaining"] = tray_qty(trays[i])
	pending_cash += total_revenue
	self.total_sold += total_sold
	self.total_revenue += total_revenue
	var entry := {
		"day": business_day, "date_text": String(snap.date_text),
		"weather": int(snap.weather), "weather_name": String(snap.weather_name),
		"fair": bool(snap.fair), "festival_id": String(snap.festival_id),
		"festival_name": String(snap.festival_name),
		"guests": guests, "sold": total_sold, "revenue": total_revenue,
		"lost": total_lost, "lost_value": total_lost_value,
		"lines": lines, "base": float(tr.base), "adjusted": float(tr.adjusted),
		"tier_mult": float(tr.tier_mult), "diversity_count": int(tr.diversity_count),
		"diversity_bonus": float(tr.diversity_bonus),
		"promo_id": String(tr.get("promo_id", "none")), "promo_name": String(tr.get("promo_name", "")),
		"promo_traffic_mult": float(tr.get("promo_traffic_mult", 1.0)), "promo_price_mult": float(tr.get("promo_price_mult", 1.0)),
		"combo_selected_id": String(tr.get("combo_selected_id", "")),
		"combo_id": String(tr.get("combo_id", "")), "combo_name": String(tr.get("combo_name", "")),
		"combo_active": c_active, "combo_bonus_guests": c_bonus_g,
		"combo_price_mult": c_pm, "combo_bonus_revenue": combo_bonus_revenue,
	}
	ledger.append(entry)
	_trim_ledger()
	shop_changed.emit()
	settled.emit(entry)
	var entry_ret := entry.duplicate(true)
	entry_ret["ok"] = true
	return entry_ret


func _trim_ledger() -> void:
	var keep := maxi(1, int(cfg.get("ledger_keep", 14)))
	while ledger.size() > keep:
		ledger.pop_front()


func ledger_recent(limit: int = -1) -> Array:
	var n := limit if limit > 0 else int(cfg.get("ledger_show", 7))
	var out: Array = []
	var start := maxi(0, ledger.size() - n)
	for i in range(start, ledger.size()):
		out.append((ledger[i] as Dictionary).duplicate(true))
	return out


func collect_cash() -> Dictionary:
	ensure_loaded()
	if not owned:
		return {"ok": false, "amount": 0, "message": "还没买下炉边小馆"}
	if pending_cash <= 0:
		return {"ok": false, "amount": 0, "message": "收银台里还没有待领的钱"}
	var amount := pending_cash
	pending_cash = 0
	EconomyManager.earn(amount, "town_shop_cash")
	cash_collected.emit(amount)
	shop_changed.emit()
	# 领取立即落档；测试/无场景环境（或显式禁止自动存档）只更新内存
	if not SaveManager.suppress_auto_save and GameManager.world != null and GameManager.player != null:
		SaveManager.save_game(0, true)
	return {"ok": true, "amount": amount, "message": "从收银台领取 %d 金，已放进钱袋" % amount}


func serialize() -> Dictionary:
	return {
		"version": 1,
		"owned": owned,
		"trays": (trays as Array).duplicate(true),
		"pending_cash": pending_cash,
		"ledger": (ledger as Array).duplicate(true),
		"last_settled_day": last_settled_day,
		"total_sold": total_sold,
		"total_revenue": total_revenue,
		"upgrades": _upgrades_snapshot(),
		"staff_hired": staff_hired,
		"staff_total_collected": staff_total_collected,
		"staff_total_wages": staff_total_wages,
		"staff_total_restocked": staff_total_restocked,
		"last_staff_day": last_staff_day,
		"promo_mode": promo_mode,
		"combo_id": combo_id,
	}


func _upgrades_snapshot() -> Dictionary:
	var out: Dictionary = {}
	for id in upgrade_ids():
		out[String(id)] = bool(upgrades.get(String(id), false))
	return out


func _normalize_loaded_tray(raw: Variant) -> Dictionary:
	if typeof(raw) != TYPE_DICTIONARY:
		return _new_tray()
	var d: Dictionary = raw
	var item_id := String(d.get("item_id", ""))
	var tier := _norm_tier(String(d.get("tier", "")))
	if item_id == "" or not item_allowed(item_id):
		return _new_tray(tier)
	var quality := _norm_quality(String(d.get("quality", "UNKNOWN")))
	var batches: Array = []
	var total := 0
	for rb in d.get("batches", []):
		if typeof(rb) != TYPE_DICTIONARY:
			continue
		var b: Dictionary = rb
		var n := int(b.get("qty", 0))
		if n <= 0:
			continue
		var room := mini(n, stack_limit() - total)
		if room <= 0:
			break
		var created := maxi(0, int(b.get("created", 0)))
		var keeping := clampf(float(b.get("keeping", 1.0)), 0.2, 5.0)
		batches.append({"created": created, "keeping": keeping, "qty": room})
		total += room
	if total <= 0:
		return _new_tray(tier)
	return {"item_id": item_id, "quality": quality, "tier": tier, "batches": batches}


func deserialize(data: Dictionary) -> void:
	ensure_loaded()
	owned = bool(data.get("owned", false)) if typeof(data.get("owned", false)) == TYPE_BOOL else false
	pending_cash = maxi(0, int(data.get("pending_cash", 0)))
	last_settled_day = int(data.get("last_settled_day", -1))
	total_sold = maxi(0, int(data.get("total_sold", 0)))
	total_revenue = maxi(0, int(data.get("total_revenue", 0)))
	upgrades = {}
	var raw_up: Variant = data.get("upgrades", {})
	if typeof(raw_up) == TYPE_DICTIONARY:
		for id in upgrade_ids():
			upgrades[String(id)] = bool((raw_up as Dictionary).get(id, false)) if typeof((raw_up as Dictionary).get(id, false)) == TYPE_BOOL else false
	staff_hired = bool(data.get("staff_hired", false)) if typeof(data.get("staff_hired", false)) == TYPE_BOOL else false
	staff_total_collected = maxi(0, int(data.get("staff_total_collected", 0)))
	staff_total_wages = maxi(0, int(data.get("staff_total_wages", 0)))
	staff_total_restocked = maxi(0, int(data.get("staff_total_restocked", 0)))
	last_staff_day = int(data.get("last_staff_day", -1))
	var raw_promo: Variant = data.get("promo_mode", "none")
	var pmode := String(raw_promo) if typeof(raw_promo) == TYPE_STRING else "none"
	promo_mode = pmode if promo_ids().has(pmode) else "none"
	var raw_combo: Variant = data.get("combo_id", "")
	var cid_load := String(raw_combo) if typeof(raw_combo) == TYPE_STRING else ""
	combo_id = cid_load if cid_load != "" and combo_ids().has(cid_load) else ""
	trays = []
	var raw_trays: Variant = data.get("trays", [])
	if typeof(raw_trays) != TYPE_ARRAY:
		raw_trays = []
	for i in slots_count():
		var raw: Variant = (raw_trays as Array)[i] if i < (raw_trays as Array).size() else {}
		trays.append(_normalize_loaded_tray(raw))
	ledger = []
	var raw_ledger: Variant = data.get("ledger", [])
	if typeof(raw_ledger) == TYPE_ARRAY:
		for raw in raw_ledger:
			if typeof(raw) != TYPE_DICTIONARY:
				continue
			var e: Dictionary = (raw as Dictionary).duplicate(true)
			# 只保留 UI 需要的白名单字段，防止旧/坏档塞入异常数据
			var lines: Array = []
			for rl in e.get("lines", []):
				if typeof(rl) != TYPE_DICTIONARY:
					continue
				var l: Dictionary = rl
				lines.append({
					"slot": int(l.get("slot", 0)), "item_id": String(l.get("item_id", "")),
					"name": String(l.get("name", "")), "quality": String(l.get("quality", "")),
					"quality_name": String(l.get("quality_name", "")),
					"tier": String(l.get("tier", "market")), "tier_name": String(l.get("tier_name", "")),
					"category": String(l.get("category", "")),
					"unit_price": maxi(0, int(l.get("unit_price", 0))),
					"base_unit_price": maxi(0, int(l.get("base_unit_price", l.get("unit_price", 0)))),
					"combo_member": bool(l.get("combo_member", false)),
					"combo_bonus": maxi(0, int(l.get("combo_bonus", 0))),
					"shelved": maxi(0, int(l.get("shelved", 0))), "available": maxi(0, int(l.get("available", 0))),
					"sold": maxi(0, int(l.get("sold", 0))), "subtotal": maxi(0, int(l.get("subtotal", 0))),
					"remaining": maxi(0, int(l.get("remaining", 0))),
					"lost": maxi(0, int(l.get("lost", 0))), "lost_value": maxi(0, int(l.get("lost_value", 0))),
				})
			var cleaned := {
				"day": int(e.get("day", 0)), "date_text": String(e.get("date_text", "")),
				"weather": int(e.get("weather", 0)), "weather_name": String(e.get("weather_name", "")),
				"fair": bool(e.get("fair", false)), "festival_id": String(e.get("festival_id", "")),
				"festival_name": String(e.get("festival_name", "")),
				"guests": maxi(0, int(e.get("guests", 0))),
				"sold": maxi(0, int(e.get("sold", 0))),
				"revenue": maxi(0, int(e.get("revenue", 0))),
				"lost": maxi(0, int(e.get("lost", 0))), "lost_value": maxi(0, int(e.get("lost_value", 0))),
				"lines": lines, "base": float(e.get("base", 0.0)),
				"adjusted": float(e.get("adjusted", 0.0)), "tier_mult": float(e.get("tier_mult", 1.0)),
				"diversity_count": maxi(0, int(e.get("diversity_count", 0))),
				"diversity_bonus": float(e.get("diversity_bonus", 0.0)),
				"promo_id": String(e.get("promo_id", "none")), "promo_name": String(e.get("promo_name", "")),
				"promo_traffic_mult": float(e.get("promo_traffic_mult", 1.0)),
				"promo_price_mult": float(e.get("promo_price_mult", 1.0)),
				"combo_selected_id": String(e.get("combo_selected_id", "")),
				"combo_id": String(e.get("combo_id", "")), "combo_name": String(e.get("combo_name", "")),
				"combo_active": bool(e.get("combo_active", false)),
				"combo_bonus_guests": maxi(0, int(e.get("combo_bonus_guests", 0))),
				"combo_price_mult": float(e.get("combo_price_mult", 1.0)),
				"combo_bonus_revenue": maxi(0, int(e.get("combo_bonus_revenue", 0))),
			}
			ledger.append(cleaned)
	_trim_ledger()
	_day_snapshots.clear()
	_snapshot_day(int(TimeManager.day_index))
	shop_changed.emit()
