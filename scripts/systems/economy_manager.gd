extends Node
## EconomyManager —— 资金、统一报价、种子购买、农产品销售
## D10：报价统一从这里出（基准价 × 季节 × 供需 × 当日浮动 × 订单加成），带版本与有效期；
## UI 只展示这里返回的报价，不自己算价。库存 / 订单 / 交易日志在 MarketManager，
## 两边共用同一个资金与报价口径。

signal money_changed(amount: int)

## ACR / ALF：1 榆冠 = 100 榆叶；权威金额统一保存为整数 ALF。
const ALF_PER_ACR := 100
const START_MONEY_ALF := 600
const START_MONEY := START_MONEY_ALF
const LEGACY_COIN_TO_ALF := 1
const CATALOG_PATH := "res://data/economy_catalog.json"
const LEDGER_CAP := 300
const QUOTE_VERSION := 1
const QUOTE_TTL_MINUTES := 30
const PRICE_FLOOR_RATIO := 0.60
const PRICE_CEIL_RATIO := 1.60

var money: int = START_MONEY
var ledger: Array = []
var _ledger_seq: int = 0
var _tx_cache: Dictionary = {}
var _tx_order: Array = []
var _catalog: Dictionary = {}
var _catalog_ready := false


func _ready() -> void:
	_load_catalog()


func reset() -> void:
	money = START_MONEY
	ledger.clear()
	_ledger_seq = 0
	_tx_cache.clear()
	_tx_order.clear()
	money_changed.emit(money)


func can_afford(n: int) -> bool:
	return n >= 0 and money >= n


## 资金支出。金额单位为 ALF；tx_id 非空时同一请求重放不会重复扣款。
func spend(n: int, reason: String = "", tx_id: String = "") -> bool:
	return bool(debit(n, reason, tx_id).get("ok", false))


## 资金收入。金额单位为 ALF；tx_id 非空时同一请求重放不会重复入账。
func earn(n: int, reason: String = "", tx_id: String = "") -> void:
	credit(n, reason, tx_id)


func debit(n: int, reason: String = "", tx_id: String = "") -> Dictionary:
	if n <= 0:
		return {"ok": false, "error": "invalid_amount", "balance": money}
	var cached := _tx_lookup(tx_id)
	if not cached.is_empty():
		return cached
	if money < n:
		return {"ok": false, "error": "insufficient_funds", "balance": money, "need": n}
	money -= n
	var entry := _record_ledger(-n, reason, tx_id)
	var result := {"ok": true, "delta": -n, "balance": money, "ledger": entry}
	_tx_store(tx_id, result)
	money_changed.emit(money)
	return result


func credit(n: int, reason: String = "", tx_id: String = "") -> Dictionary:
	if n <= 0:
		return {"ok": false, "error": "invalid_amount", "balance": money}
	var cached := _tx_lookup(tx_id)
	if not cached.is_empty():
		return cached
	money += n
	var entry := _record_ledger(n, reason, tx_id)
	var result := {"ok": true, "delta": n, "balance": money, "ledger": entry}
	_tx_store(tx_id, result)
	money_changed.emit(money)
	return result


func format_money(amount_alf: int = -2147483648) -> String:
	var v := money if amount_alf == -2147483648 else amount_alf
	var negative := v < 0
	var abs_v := absi(v)
	var acr := abs_v / ALF_PER_ACR
	var alf := abs_v % ALF_PER_ACR
	var text := ""
	if acr > 0 and alf > 0:
		text = "%d 榆冠 %02d 榆叶" % [acr, alf]
	elif acr > 0:
		text = "%d 榆冠" % acr
	else:
		text = "%d 榆叶" % alf
	return ("-" + text) if negative else text


func ledger_entries(n: int = 20) -> Array:
	var out: Array = []
	var i := ledger.size() - 1
	while i >= 0 and out.size() < n:
		out.append((ledger[i] as Dictionary).duplicate(true))
		i -= 1
	return out


func _record_ledger(delta: int, reason: String, tx_id: String) -> Dictionary:
	_ledger_seq += 1
	var entry := {
		"ledger_id": "led_%06d" % _ledger_seq,
		"delta_alf": delta,
		"balance_after": money,
		"world_minutes": int(TimeManager.world_minutes_total),
		"day_index": int(TimeManager.day_index),
		"reason": reason,
		"tx_id": tx_id,
	}
	ledger.append(entry)
	if ledger.size() > LEDGER_CAP:
		ledger = ledger.slice(ledger.size() - LEDGER_CAP, ledger.size())
	return entry.duplicate(true)


func _tx_lookup(tx_id: String) -> Dictionary:
	if tx_id == "":
		return {}
	var cached: Dictionary = _tx_cache.get(tx_id, {})
	if cached.is_empty():
		return {}
	var out := cached.duplicate(true)
	out["repeat"] = true
	return out


func _tx_store(tx_id: String, result: Dictionary) -> void:
	if tx_id == "":
		return
	_tx_cache[tx_id] = result.duplicate(true)
	_tx_order.append(tx_id)
	while _tx_order.size() > 128:
		var old := String(_tx_order.pop_front())
		_tx_cache.erase(old)


func _load_catalog() -> void:
	_catalog = {}
	_catalog_ready = false
	var f := FileAccess.open(CATALOG_PATH, FileAccess.READ)
	if f == null:
		push_warning("[economy] 读不到 %s，回退旧价格配置" % CATALOG_PATH)
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("[economy] economy_catalog.json 解析失败")
		return
	_catalog = data.get("items", {}) if typeof(data.get("items", {})) == TYPE_DICTIONARY else {}
	_catalog_ready = true


func catalog_entry(item_id: String) -> Dictionary:
	if not _catalog_ready:
		_load_catalog()
	var raw: Variant = _catalog.get(item_id, {})
	return raw if raw is Dictionary else {}


func is_registered(item_id: String) -> bool:
	return not catalog_entry(item_id).is_empty()


func is_tradeable(item_id: String, side: String = "buy") -> bool:
	var entry := catalog_entry(item_id)
	if entry.is_empty():
		return false
	if not bool(entry.get("enabled", true)) or not bool(entry.get("tradeable", false)):
		return false
	return bool(entry.get("buyable", false)) if side == "buy" else bool(entry.get("sellable", false))


## 当日价格波动系数：按日期确定，读档后仍然一致。
## 波动区间由 TownEventsManager.day_span() 决定：平日 ±8%（0.92~1.08），广场集市日 ±14%（0.86~1.14）。
func _day_factor(item_id: String) -> float:
	var h := absi(hash(item_id) + TimeManager.day_index * 37) % 1000
	var span := 0.08
	if TownEventsManager != null:
		span = TownEventsManager.day_span()
	return 1.0 - span + 2.0 * span * (float(h) / 1000.0)


## 报价有效期按世界分钟分桶（默认 30 分钟一档）：跨桶即失效，确认前必须重新报价
func quote_bucket() -> int:
	return int(TimeManager.world_minutes_total / QUOTE_TTL_MINUTES)


func _market() -> Node:
	var loop := Engine.get_main_loop()
	if loop == null:
		return null
	return loop.root.get_node_or_null("MarketManager")


## 基准单价：统一经济目录优先；目录未登记的旧物品回退到作物/物品配置。
func _base_unit(item_id: String, side: String) -> float:
	var entry := catalog_entry(item_id)
	if not entry.is_empty():
		var key := "base_buy" if side == "buy" else "base_sell"
		return maxf(0.0, float(entry.get(key, entry.get("base", 0.0))))
	if item_id.begins_with("seed_"):
		if side == "sell":
			return 0.0
		var crop_id := item_id.trim_prefix("seed_")
		var crop := CropManager.get_def(crop_id)
		if crop.is_empty():
			return 0.0
		return float(crop.get("seed_price", 10))
	var d := InventoryManager.get_def(item_id)
	return float(d.get("price", 0))


## 季节系数：种子不随季节变价；农产品当季略便宜、反季节溢价（沿用旧口径 1.3）
func _season_mult(item_id: String, side: String) -> float:
	if item_id.begins_with("seed_"):
		return 1.0
	var d := InventoryManager.get_def(item_id)
	var crop_id := String(d.get("crop", ""))
	if crop_id == "":
		return 1.0
	var def := CropManager.get_def(crop_id)
	var seasons: Array = def.get("season", [])
	if seasons.is_empty():
		return 1.0
	if seasons.has(TimeManager.season):
		return 0.94 if side == "buy" else 1.0
	return 1.3


## 统一报价：返回明细，UI 只读这里的结果
func quote(item_id: String, qty: int = 1, side: String = "sell", extra: Dictionary = {}) -> Dictionary:
	var n := maxi(1, qty)
	var s := "buy" if side == "buy" else "sell"
	var base := _base_unit(item_id, s)
	if base <= 0.0:
		return {}
	var season := _season_mult(item_id, s)
	var supply := 1.0
	var mm := _market()
	if mm != null and mm.has_method("supply_factor"):
		supply = float(mm.call("supply_factor", item_id, s))
	var bonus := float(extra.get("order_bonus", 1.0))
	# 品质溢价：由调用方给出乘数（默认 1.0，不影响未定级商品）
	var qmul := clampf(float(extra.get("quality_mult", 1.0)), 1.0, 1.5)
	var dayf := _day_factor(item_id + ":" + s)
	# 当日村镇事件（行商收菜 / 河鲜贩子等）给出的品类乘数；没有事件就是 1.0
	var eventf := 1.0
	if TownEventsManager != null:
		eventf = TownEventsManager.price_mult(item_id, s)
	var unit_f := base * season * supply * bonus * dayf * qmul * eventf
	unit_f = clampf(unit_f, base * PRICE_FLOOR_RATIO, base * PRICE_CEIL_RATIO)
	var unit := maxi(1, int(round(unit_f)))
	var bucket := quote_bucket()
	return {
		"item": item_id,
		"side": s,
		"qty": n,
		"base": base,
		"day": dayf,
		"event": eventf,
		"season": season,
		"supply": supply,
		"order": bonus,
		"quality": qmul,
		"unit": unit,
		"total": unit * n,
		"version": QUOTE_VERSION,
		"bucket": bucket,
		"valid_until_minutes": (bucket + 1) * QUOTE_TTL_MINUTES,
		"quote_id": "q%d:%s:%s:%d:%d" % [QUOTE_VERSION, item_id, s, bucket, unit],
	}


## 报价是否仍然有效（跨过有效期或价格已变都算失效，确认前必须重新报价）
func is_quote_valid(q: Dictionary) -> bool:
	if q.is_empty():
		return false
	var fresh := quote(String(q.get("item", "")), int(q.get("qty", 1)), String(q.get("side", "sell")))
	if fresh.is_empty():
		return false
	return String(fresh.get("quote_id", "")) == String(q.get("quote_id", ""))


func seed_price(crop_id: String) -> int:
	var q := quote(CropManager.get_seed_item(crop_id), 1, "buy")
	if q.is_empty():
		var def := CropManager.get_def(crop_id)
		return maxi(1, int(def.get("seed_price", 10)))
	return int(q.get("unit", 0))


func sell_price(item_id: String) -> int:
	var q := quote(item_id, 1, "sell")
	if q.is_empty():
		var d := InventoryManager.get_def(item_id)
		return maxi(1, int(d.get("price", 1)))
	return int(q.get("unit", 0))


## 买种子：走 MarketManager 的库存事务（资金、库存、背包任一步失败都不产生部分交易）
func buy_seed(crop_id: String, qty: int = 1) -> bool:
	var mm := _market()
	if mm == null:
		return false
	var r: Dictionary = mm.call("buy", CropManager.get_seed_item(crop_id), qty)
	return bool(r.get("ok", false))


## 卖农产品：走 MarketManager 的统一报价与交易事务
func sell_item(item_id: String, qty: int = 1) -> int:
	var mm := _market()
	if mm == null:
		return 0
	var r: Dictionary = mm.call("sell", item_id, qty)
	return int(r.get("gained", 0))


## 全部出售背包内所有农产品
func sell_all_produce() -> int:
	var total := 0
	for entry in InventoryManager.list_bag():
		if String(entry["def"].get("type", "")) == "produce":
			total += sell_item(String(entry["id"]), int(entry["count"]))
	return total


## 买一件普通商品（家具 / 宠物用品）：同样走统一报价与库存事务
func buy_goods(item_id: String, qty: int = 1) -> Dictionary:
	var mm := _market()
	if mm == null:
		return {"ok": false, "message": "市场服务未就绪"}
	return mm.call("buy", item_id, qty)


func serialize() -> Dictionary:
	return {
		"money": money,
		"currency": "ALF",
		"alf_per_acr": ALF_PER_ACR,
		"legacy_coin_to_alf": LEGACY_COIN_TO_ALF,
		"legacy_migrated": true,
		"ledger": ledger.duplicate(true),
		"ledger_seq": _ledger_seq,
		"tx_cache": _tx_cache.duplicate(true),
		"tx_order": _tx_order.duplicate(true),
	}


func deserialize(d: Dictionary) -> void:
	money = maxi(int(d.get("money", START_MONEY)), 0)
	ledger = []
	for raw in d.get("ledger", []):
		if raw is Dictionary:
			ledger.append((raw as Dictionary).duplicate(true))
	if ledger.size() > LEDGER_CAP:
		ledger = ledger.slice(ledger.size() - LEDGER_CAP, ledger.size())
	_ledger_seq = maxi(int(d.get("ledger_seq", ledger.size())), 0)
	_tx_cache = {}
	_tx_order = []
	var cached: Variant = d.get("tx_cache", {})
	if cached is Dictionary:
		for key in (cached as Dictionary).keys():
			var value: Variant = (cached as Dictionary)[key]
			if value is Dictionary:
				_tx_cache[String(key)] = (value as Dictionary).duplicate(true)
	for raw_tx in d.get("tx_order", []):
		_tx_order.append(String(raw_tx))
	money_changed.emit(money)
