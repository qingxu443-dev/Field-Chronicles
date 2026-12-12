extends Node
## EconomyManager —— 资金、统一报价、种子购买、农产品销售
## D10：报价统一从这里出（基准价 × 季节 × 供需 × 当日浮动 × 订单加成），带版本与有效期；
## UI 只展示这里返回的报价，不自己算价。库存 / 订单 / 交易日志在 MarketManager，
## 两边共用同一个资金与报价口径。

signal money_changed(amount: int)

const START_MONEY := 600
const QUOTE_VERSION := 1
const QUOTE_TTL_MINUTES := 30
const PRICE_FLOOR_RATIO := 0.60
const PRICE_CEIL_RATIO := 1.60

var money: int = START_MONEY


func reset() -> void:
	money = START_MONEY
	money_changed.emit(money)


func can_afford(n: int) -> bool:
	return money >= n


func spend(n: int) -> bool:
	if n <= 0:
		return false
	if money < n:
		return false
	money -= n
	money_changed.emit(money)
	return true


func earn(n: int) -> void:
	if n <= 0:
		return
	money += n
	money_changed.emit(money)


## 当日价格波动系数：0.92 ~ 1.08，按日期确定，读档后仍然一致
func _day_factor(item_id: String) -> float:
	var h := absi(hash(item_id) + TimeManager.day_index * 37) % 1000
	return 0.92 + 0.16 * (float(h) / 1000.0)


## 报价有效期按世界分钟分桶（默认 30 分钟一档）：跨桶即失效，确认前必须重新报价
func quote_bucket() -> int:
	return int(TimeManager.world_minutes_total / QUOTE_TTL_MINUTES)


func _market() -> Node:
	var loop := Engine.get_main_loop()
	if loop == null:
		return null
	return loop.root.get_node_or_null("MarketManager")


## 基准单价：种子用种子价，其余用物品标价；种子不回收
func _base_unit(item_id: String, side: String) -> float:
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
	var dayf := _day_factor(item_id + ":" + s)
	var unit_f := base * season * supply * bonus * dayf
	unit_f = clampf(unit_f, base * PRICE_FLOOR_RATIO, base * PRICE_CEIL_RATIO)
	var unit := maxi(1, int(round(unit_f)))
	var bucket := quote_bucket()
	return {
		"item": item_id,
		"side": s,
		"qty": n,
		"base": base,
		"day": dayf,
		"season": season,
		"supply": supply,
		"order": bonus,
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
	return {"money": money}


func deserialize(d: Dictionary) -> void:
	money = int(d.get("money", START_MONEY))
	money_changed.emit(money)
