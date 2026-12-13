extends Node
## HouseholdManager —— 居民家庭、工资与每日消费
##
## 守恒口径：
## · 家庭预算只能来自「村庄公账」的工资拨付；公账初始金额有限，付完即止。
## · 家庭买菜时预算流向商户/玩家摊位，商品从商户/摊位库存流向家庭并当日消耗。
## · 没有预算、没有库存或价格超过接受上限时，需求记为未满足，不凭空生成钱或货。
##
## 所有金额/需求/工资都来自 data/households.json，均为待平衡参数，不是最终设计。

signal households_changed

const DATA_PATH := "res://data/households.json"
const SAVE_VERSION := 1

var settings: Dictionary = {}
var households: Dictionary = {}      # id -> {id,name,adults,children,budget_alf,pantry,unmet_today,unmet_total,spent_total,earned_total}
var village_fund: int = 0
var last_day: int = -1
var wage_log: Array = []
var purchase_log: Array = []

var _config: Dictionary = {}
var _loaded := false


func _ready() -> void:
	ensure_loaded()
	if not TimeManager.day_started.is_connected(_on_day_started):
		TimeManager.day_started.connect(_on_day_started)


func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_load_config()
	reset()


func _load_config() -> void:
	_config = {}
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		push_error("[households] 读不到 %s" % DATA_PATH)
		settings = {}
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_error("[households] households.json 解析失败")
		settings = {}
		return
	_config = data
	settings = (data as Dictionary).get("settings", {}).duplicate(true)


func reset() -> void:
	if _config.is_empty():
		_load_config()
	households.clear()
	wage_log.clear()
	purchase_log.clear()
	last_day = -1
	var fund := maxi(0, int(settings.get("village_fund_alf", 0)))
	var start_budget := maxi(0, int(settings.get("starting_budget_alf", 0)))
	for raw in _config.get("households", []):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var cfg: Dictionary = raw
		var hid := String(cfg.get("id", ""))
		if hid == "":
			continue
		var budget := mini(start_budget, fund)
		fund -= budget
		var pantry: Dictionary = {}
		var p: Variant = cfg.get("pantry", {})
		if p is Dictionary:
			for iid in (p as Dictionary).keys():
				pantry[String(iid)] = maxi(0, int((p as Dictionary)[iid]))
		households[hid] = {
			"id": hid,
			"name": String(cfg.get("name", hid)),
			"adults": maxi(0, int(cfg.get("adults", 1))),
			"children": maxi(0, int(cfg.get("children", 0))),
			"budget_alf": budget,
			"pantry": pantry,
			"unmet_today": 0,
			"unmet_total": 0,
			"spent_total": 0,
			"earned_total": 0,
		}
	village_fund = fund
	households_changed.emit()


func household_ids() -> Array:
	var out: Array = households.keys()
	out.sort()
	return out


func household(id: String) -> Dictionary:
	return households.get(id, {})


func budget_of(id: String) -> int:
	return int((households.get(id, {}) as Dictionary).get("budget_alf", 0))


func pantry_of(id: String, item_id: String) -> int:
	var h: Dictionary = households.get(id, {})
	var p: Dictionary = h.get("pantry", {}) if h.get("pantry", {}) is Dictionary else {}
	return int(p.get(item_id, 0))


## 家庭可接受零售价：当日收购基准 × 配置溢价；至少 1 ALF。
func retail_unit(item_id: String) -> int:
	var q := EconomyManager.quote(item_id, 1, "sell")
	var base := int(q.get("unit", 0))
	if base <= 0:
		base = int(q.get("base", 0))
	var markup := float(settings.get("max_retail_markup", 1.5))
	return maxi(1, int(ceil(float(base) * markup)))


## 家庭侧货币总量：公账 + 所有家庭预算。
func money_total() -> int:
	var total := village_fund
	for hid in households.keys():
		total += int((households[hid] as Dictionary).get("budget_alf", 0))
	return total


func _on_day_started(day_index: int) -> void:
	simulate_day(day_index)


## 每日结算：先发工资，再消费。同一天重复调用只结算一次。
func simulate_day(day_index: int = -1) -> Dictionary:
	var day := day_index if day_index >= 0 else int(TimeManager.day_index)
	if last_day >= day:
		return {"ok": false, "reason": "already_settled", "day": day}
	last_day = day
	var wages := pay_wages(day)
	for hid in households.keys():
		consume_household(String(hid), day)
	households_changed.emit()
	return {"ok": true, "day": day, "wages": wages, "village_fund": village_fund}


## 工资从公账拨付，公账不足时按剩余金额支付，不发行货币。
func pay_wages(day: int) -> int:
	var paid_total := 0
	var adult_wage := maxi(0, int(settings.get("wage_adult_alf", 0)))
	var child_wage := maxi(0, int(settings.get("wage_child_alf", 0)))
	for hid in households.keys():
		var h: Dictionary = households[hid]
		var want := int(h.get("adults", 0)) * adult_wage + int(h.get("children", 0)) * child_wage
		var paid := mini(want, village_fund)
		if paid <= 0:
			continue
		village_fund -= paid
		h["budget_alf"] = int(h.get("budget_alf", 0)) + paid
		h["earned_total"] = int(h.get("earned_total", 0)) + paid
		paid_total += paid
		wage_log.append({"day": day, "household": hid, "want": want, "paid": paid})
	while wage_log.size() > 256:
		wage_log.pop_front()
	return paid_total


func consume_household(hid: String, day: int) -> Dictionary:
	var h: Dictionary = households.get(hid, {})
	if h.is_empty():
		return {"ok": false}
	var cfg := _household_config(hid)
	h["unmet_today"] = 0
	var bought := 0
	var consumed := 0
	var spent := 0
	for raw in cfg.get("daily_demand", []):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = raw
		var item := String(d.get("item", ""))
		var need := maxi(0, int(d.get("qty", 0)))
		if item == "" or need <= 0:
			continue
		var pantry: Dictionary = h.get("pantry", {})
		var have := int(pantry.get(item, 0))
		var eat := mini(have, need)
		if eat > 0:
			pantry[item] = have - eat
			consumed += eat
			need -= eat
		if need > 0:
			var got := _buy_for_household(h, item, need, day)
			bought += int(got.get("qty", 0))
			spent += int(got.get("total", 0))
			var got_qty := int(got.get("qty", 0))
			if got_qty > 0:
				pantry[item] = int(pantry.get(item, 0)) + got_qty
				pantry[item] = int(pantry[item]) - got_qty
				consumed += got_qty
				need -= got_qty
		if need > 0:
			h["unmet_today"] = int(h.get("unmet_today", 0)) + need
			h["unmet_total"] = int(h.get("unmet_total", 0)) + need
		h["pantry"] = pantry
	h["spent_total"] = int(h.get("spent_total", 0)) + spent
	if bought > 0 or spent > 0:
		purchase_log.append({"day": day, "household": hid, "bought": bought, "spent": spent,
			"unmet": int(h.get("unmet_today", 0))})
	while purchase_log.size() > 256:
		purchase_log.pop_front()
	return {"ok": true, "bought": bought, "spent": spent, "unmet": int(h.get("unmet_today", 0))}


func _household_config(hid: String) -> Dictionary:
	for raw in _config.get("households", []):
		if typeof(raw) == TYPE_DICTIONARY and String((raw as Dictionary).get("id", "")) == hid:
			return raw as Dictionary
	return {}


## 先买玩家摊位，再买集市收购站；预算、价格上限、库存三者任一不足就少买或不买。
func _buy_for_household(h: Dictionary, item: String, need: int, day: int) -> Dictionary:
	var hid := String(h.get("id", ""))
	var max_unit := retail_unit(item)
	var budget := int(h.get("budget_alf", 0))
	var remaining := need
	var total_qty := 0
	var total_cost := 0
	# 1) 玩家摊位：价格由玩家设定，家庭只接受不高于上限的价格
	var stall_price := MarketManager.stall_price(item)
	var stall_have := int(MarketManager.stall_stock.get(item, 0))
	if stall_price > 0 and stall_price <= max_unit and stall_have > 0 and budget > 0:
		var n := mini(remaining, mini(stall_have, int(budget / stall_price)))
		if n > 0:
			var r := MarketManager.buy_from_stall(item, n, max_unit,
				"hh_stall_%s_%d_%s" % [hid, day, item])
			if bool(r.get("ok", false)):
				var got := int(r.get("qty", 0))
				var cost := int(r.get("total", 0))
				budget -= cost
				total_qty += got
				total_cost += cost
				remaining -= got
	# 2) 集市收购站：按家庭零售上限与预算购买
	if remaining > 0 and budget > 0:
		var unit := retail_unit(item)
		var shop_have := MarketManager.stock_of(item)
		if shop_have > 0 and unit <= max_unit:
			var n2 := mini(remaining, mini(shop_have, int(budget / unit)))
			if n2 > 0:
				var r2 := MarketManager.sell_to_household("grain_exchange", item, n2, max_unit,
					"hh_shop_%s_%d_%s" % [hid, day, item], unit)
				if bool(r2.get("ok", false)):
					var got2 := int(r2.get("qty", 0))
					var cost2 := int(r2.get("total", 0))
					budget -= cost2
					total_qty += got2
					total_cost += cost2
	h["budget_alf"] = maxi(0, budget)
	return {"qty": total_qty, "total": total_cost}


func serialize() -> Dictionary:
	var hh: Dictionary = {}
	for hid in households.keys():
		var h: Dictionary = households[hid]
		hh[hid] = {
			"budget_alf": int(h.get("budget_alf", 0)),
			"pantry": (h.get("pantry", {}) as Dictionary).duplicate(true),
			"unmet_today": int(h.get("unmet_today", 0)),
			"unmet_total": int(h.get("unmet_total", 0)),
			"spent_total": int(h.get("spent_total", 0)),
			"earned_total": int(h.get("earned_total", 0)),
		}
	return {"version": SAVE_VERSION, "village_fund": village_fund, "last_day": last_day,
		"households": hh, "wage_log": wage_log.duplicate(true),
		"purchase_log": purchase_log.duplicate(true)}


func deserialize(d: Dictionary) -> void:
	if _config.is_empty():
		_load_config()
	if households.is_empty():
		reset()
	if typeof(d) != TYPE_DICTIONARY or (d as Dictionary).is_empty():
		return
	village_fund = maxi(0, int((d as Dictionary).get("village_fund", village_fund)))
	last_day = int((d as Dictionary).get("last_day", -1))
	var saved: Variant = (d as Dictionary).get("households", {})
	if saved is Dictionary:
		for hid in (saved as Dictionary).keys():
			if not households.has(String(hid)):
				continue
			var raw: Variant = (saved as Dictionary)[hid]
			if raw is not Dictionary:
				continue
			var h: Dictionary = households[String(hid)]
			var sd: Dictionary = raw
			h["budget_alf"] = maxi(0, int(sd.get("budget_alf", h.get("budget_alf", 0))))
			var p: Variant = sd.get("pantry", {})
			if p is Dictionary:
				var np: Dictionary = {}
				for iid in (p as Dictionary).keys():
					np[String(iid)] = maxi(0, int((p as Dictionary)[iid]))
				h["pantry"] = np
			h["unmet_today"] = maxi(0, int(sd.get("unmet_today", 0)))
			h["unmet_total"] = maxi(0, int(sd.get("unmet_total", 0)))
			h["spent_total"] = maxi(0, int(sd.get("spent_total", 0)))
			h["earned_total"] = maxi(0, int(sd.get("earned_total", 0)))
			households[String(hid)] = h
	wage_log.clear()
	for e in d.get("wage_log", []):
		if typeof(e) == TYPE_DICTIONARY:
			wage_log.append((e as Dictionary).duplicate(true))
	purchase_log.clear()
	for e in d.get("purchase_log", []):
		if typeof(e) == TYPE_DICTIONARY:
			purchase_log.append((e as Dictionary).duplicate(true))
	households_changed.emit()
