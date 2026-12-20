extends Node
## LivestockTradeService —— P4 牲畜市场与运输（第一片）
##
## 边界：
## - 只负责「下单 → 在途 → 到货」这一段；动物落地仍由 AnimalManager.receive() 做容量权威。
## - 下单即扣款，按 species 的 delivery_minutes 到货；在途订单占用地块载畜量，
##   所以连着下两单不会把羊舍挤爆。
## - 畜舍被拆、地块被退、到货时已经满了：这单转 failed 并原价退款，不吞钱。
## - 取消在途订单退 90%（车已经出发，扣一点运费），货退回供应商库存。
## - 每日清晨补货到 daily_stock，不累积。

signal orders_changed
signal order_delivered(order_id: String, species: String, count: int, parcel_id: String)
signal order_failed(order_id: String, reason: String)

const DATA_PATH := "res://data/livestock_market.json"
const STATE_IN_TRANSIT := "in_transit"
const STATE_DELIVERED := "delivered"
const STATE_PARTIAL := "partial"
const STATE_FAILED := "failed"
const STATE_CANCELLED := "cancelled"

var suppliers: Dictionary = {}       # species -> {supplier, daily_stock, delivery_minutes, note}
var species_order: Array = []
var stock: Dictionary = {}           # species -> 今日剩余
var vehicles: Array = []             # [{id,name,capacity_cp,order_id}] order_id 空 = 空闲
var orders: Array = []
var next_order_id := 1
var cancel_refund_ratio := 0.9
var open_minute := 480
var close_minute := 1080
var closed_weekdays: Array = []
var market_name := "牲畜市场"

var _loaded := false
var _connected := false


func _ready() -> void:
	_load_defs()
	_connect_time()


func _load_defs() -> void:
	suppliers.clear()
	species_order.clear()
	vehicles.clear()
	var txt := FileAccess.get_file_as_string(DATA_PATH)
	var parsed: Variant = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("livestock_market.json 解析失败")
		return
	var data: Dictionary = parsed
	cancel_refund_ratio = float(data.get("cancel_refund_ratio", 0.9))
	market_name = String(data.get("name", "牲畜市场"))
	open_minute = int(data.get("open_minute", 480))
	close_minute = int(data.get("close_minute", 1080))
	closed_weekdays = []
	for raw in data.get("closed_weekdays", []):
		closed_weekdays.append(int(raw))
	for raw in data.get("suppliers", []):
		var row: Dictionary = raw
		var sid := String(row.get("species", ""))
		if sid == "":
			continue
		suppliers[sid] = {
			"species": sid,
			"supplier": String(row.get("supplier", "牲畜商行")),
			"daily_stock": maxi(0, int(row.get("daily_stock", 1))),
			"delivery_minutes": maxi(1, int(row.get("delivery_minutes", 45))),
			"note": String(row.get("note", "")),
		}
		species_order.append(sid)
		if not stock.has(sid):
			stock[sid] = int(suppliers[sid].get("daily_stock", 0))
	for raw_v in data.get("vehicles", []):
		var v: Dictionary = raw_v
		var vid := String(v.get("id", ""))
		if vid == "":
			continue
		vehicles.append({
			"id": vid,
			"name": String(v.get("name", vid)),
			"capacity_cp": maxi(1, int(v.get("capacity_cp", 4))),
			"note": String(v.get("note", "")),
			"order_id": "",
		})
	_loaded = true


func _connect_time() -> void:
	if _connected or not is_instance_valid(TimeManager):
		return
	TimeManager.minute_advanced.connect(_on_minute_advanced)
	TimeManager.day_started.connect(_on_day_started)
	_connected = true


func reset_new_game() -> void:
	stock.clear()
	orders.clear()
	for v in vehicles:
		(v as Dictionary)["order_id"] = ""
	next_order_id = 1
	for sid in species_order:
		stock[sid] = int((suppliers.get(sid, {}) as Dictionary).get("daily_stock", 0))


## 公开给 UI 读供应商信息，避免面板去碰下划线内部。
func supplier_of(species_id: String) -> Dictionary:
	return _supplier(species_id)


func _supplier(species_id: String) -> Dictionary:
	var raw: Variant = suppliers.get(species_id, {})
	return raw if raw is Dictionary else {}


func stock_of(species_id: String) -> int:
	return int(stock.get(species_id, 0))


func price_of(species_id: String) -> int:
	# 价格权威在 animals.json，市场只是转发，避免两处调价打架。
	if not is_instance_valid(AnimalManager):
		return 0
	return int(AnimalManager.get_def(species_id).get("buy_price", 0))


func delivery_minutes_of(species_id: String) -> int:
	return int(_supplier(species_id).get("delivery_minutes", 45))


## 车队快照，UI 用。
func fleet_snapshot() -> Array:
	var out: Array = []
	for raw in vehicles:
		var v: Dictionary = raw
		out.append({
			"id": String(v.get("id", "")),
			"name": String(v.get("name", "")),
			"capacity_cp": int(v.get("capacity_cp", 0)),
			"order_id": String(v.get("order_id", "")),
			"busy": String(v.get("order_id", "")) != "",
		})
	return out


## 找一台能装下 need_cp 的空闲车；没有就返回空字典。
func _pick_vehicle(need_cp: int) -> Dictionary:
	for raw in vehicles:
		var v: Dictionary = raw
		if String(v.get("order_id", "")) != "":
			continue
		if int(v.get("capacity_cp", 0)) < need_cp:
			continue
		return v
	return {}


func idle_vehicle_count() -> int:
	var n := 0
	for raw in vehicles:
		if String((raw as Dictionary).get("order_id", "")) == "":
			n += 1
	return n


## 某地块被在途订单占住的载畜量（按 capacity_weight 折算）。
func pending_reserved(parcel_id: String) -> int:
	var total := 0
	for raw in orders:
		var o: Dictionary = raw
		if String(o.get("status", "")) != STATE_IN_TRANSIT:
			continue
		if String(o.get("parcel_id", "")) != parcel_id:
			continue
		var sp := AnimalManager.get_def(String(o.get("species", "")))
		total += int(o.get("count", 0)) * maxi(1, int(sp.get("capacity_weight", 1)))
	return total


func pending_species_in(parcel_id: String, species_id: String) -> int:
	var n := 0
	for raw in orders:
		var o: Dictionary = raw
		if String(o.get("status", "")) != STATE_IN_TRANSIT:
			continue
		if String(o.get("parcel_id", "")) != parcel_id:
			continue
		if String(o.get("species", "")) != species_id:
			continue
		n += int(o.get("count", 0))
	return n


## 下单前校验。UI 只展示这个结果，order() 会再跑一遍同样的规则。
## 世界星期：0=周一 … 6=周日（与 MarketManager 同一口径）
func world_weekday() -> int:
	return posmod(int(TimeManager.day_index) + 1, 7)


## 牲畜市场营业状态：08:00–18:00，周六休市
func market_status() -> Dictionary:
	var wd := world_weekday()
	if closed_weekdays.has(wd):
		return {"open": false, "reason": "今日休市"}
	var now := posmod(int(TimeManager.total_minutes), 1440)
	var o := posmod(open_minute, 1440)
	var c := posmod(close_minute, 1440)
	if o == c:
		return {"open": true, "reason": "营业中"}
	var is_open := (now >= o and now < c) if o < c else (now >= o or now < c)
	if is_open:
		return {"open": true, "reason": "营业中"}
	return {"open": false, "reason": "尚未开市" if now < o else "已收市"}


func quote(species_id: String, count: int = 1, parcel_id: String = "") -> Dictionary:
	if not bool(market_status().get("open", true)):
		return {"ok": false, "reason": "closed", "message": "%s%s，暂不受理订单" % [
			market_name, String(market_status().get("reason", "未营业"))]}
	if not _loaded:
		_load_defs()
	count = maxi(1, count)
	var sp: Dictionary = {}
	if is_instance_valid(AnimalManager):
		sp = AnimalManager.get_def(species_id)
	if sp.is_empty():
		return {"ok": false, "reason": "unknown_species"}
	var sup := _supplier(species_id)
	if sup.is_empty():
		return {"ok": false, "reason": "no_supplier"}
	if stock_of(species_id) < count:
		return {"ok": false, "reason": "stock_short", "stock": stock_of(species_id),
			"want": count, "species": species_id}

	var housing: Dictionary = AnimalManager.housing_status(species_id, parcel_id)
	var target := String(housing.get("parcel_id", parcel_id))
	if String(housing.get("reason", "")) == "housing_missing":
		return {"ok": false, "reason": "housing_missing", "housing": housing, "parcel_id": target}
	if not bool(housing.get("built", false)):
		return {"ok": false, "reason": "housing_missing", "housing": housing, "parcel_id": target}
	if target != "" and not bool(LandService.parcel(target).get("owned", false)):
		return {"ok": false, "reason": "land_not_owned", "housing": housing, "parcel_id": target}

	var weight := maxi(1, int(sp.get("capacity_weight", 1)))
	var reserved := pending_reserved(target)
	var used := int(housing.get("parcel_used", 0))
	var parcel_cap := int(housing.get("parcel_capacity", 0))
	if parcel_cap > 0 and used + reserved + weight * count > parcel_cap:
		return {"ok": false, "reason": "parcel_full", "housing": housing, "parcel_id": target,
			"used": used, "reserved": reserved, "need": used + reserved + weight * count,
			"capacity": parcel_cap}

	var cap := int(housing.get("capacity", 0))
	var have := int(housing.get("count", 0)) + pending_species_in(target, species_id)
	if cap > 0 and have + count > cap:
		return {"ok": false, "reason": "housing_full", "housing": housing, "parcel_id": target,
			"count": have, "capacity": cap, "reserved": pending_species_in(target, species_id)}

	var need_cp := weight * count
	if _pick_vehicle(need_cp).is_empty():
		var biggest := 0
		for raw_v2 in vehicles:
			biggest = maxi(biggest, int((raw_v2 as Dictionary).get("capacity_cp", 0)))
		if biggest < need_cp:
			return {"ok": false, "reason": "vehicle_too_small", "need_cp": need_cp, "capacity_cp": biggest}
		return {"ok": false, "reason": "no_vehicle", "need_cp": need_cp, "idle": idle_vehicle_count()}

	var unit := price_of(species_id)
	var total := unit * count
	if is_instance_valid(EconomyManager) and not EconomyManager.can_afford(total):
		return {"ok": false, "reason": "no_money", "cost": total, "housing": housing, "parcel_id": target}

	var arrive := TimeManager.get_world_minutes_total() + delivery_minutes_of(species_id)
	return {
		"ok": true,
		"species": species_id,
		"count": count,
		"unit_price": unit,
		"cost": total,
		"parcel_id": target,
		"delivery_minutes": delivery_minutes_of(species_id),
		"arrive_at": arrive,
		"supplier": String(sup.get("supplier", "")),
	}


func order(species_id: String, count: int = 1, parcel_id: String = "", request_id: String = "") -> Dictionary:
	if not _loaded:
		_load_defs()
	count = maxi(1, count)
	var q := quote(species_id, count, parcel_id)
	if not bool(q.get("ok", false)):
		return q
	var cost := int(q.get("cost", 0))
	var sp_def := AnimalManager.get_def(species_id)
	var need_cp := maxi(1, int(sp_def.get("capacity_weight", 1))) * count
	var vehicle := _pick_vehicle(need_cp)
	if vehicle.is_empty():
		return {"ok": false, "reason": "no_vehicle"}
	var label := "买%s ×%d" % [String(sp_def.get("name", species_id)), count]
	if not EconomyManager.spend(cost, label, request_id):
		return {"ok": false, "reason": "no_money", "cost": cost}
	stock[species_id] = maxi(0, stock_of(species_id) - count)
	var o := {
		"id": "lot_%d" % next_order_id,
		"species": species_id,
		"count": count,
		"unit_price": int(q.get("unit_price", 0)),
		"cost": cost,
		"parcel_id": String(q.get("parcel_id", "parcel_home")),
		"supplier": String(q.get("supplier", "")),
		"ordered_at": TimeManager.get_world_minutes_total(),
		"arrive_at": int(q.get("arrive_at", 0)),
		"status": STATE_IN_TRANSIT,
		"reason": "",
		"vehicle_id": String(vehicle.get("id", "")),
		"vehicle_name": String(vehicle.get("name", "")),
	}
	vehicle["order_id"] = String(o.get("id", ""))
	next_order_id += 1
	orders.append(o)
	orders_changed.emit()
	GameManager.notify("%s 已下单：%s ×%d，%d 分钟后送到" % [
		String(o.get("supplier", "牲畜商行")), String(AnimalManager.get_def(species_id).get("name", species_id)),
		count, delivery_minutes_of(species_id)])
	return {"ok": true, "order": o.duplicate(true)}


func cancel(order_id: String, request_id: String = "") -> Dictionary:
	var o := _find_order(order_id)
	if o.is_empty():
		return {"ok": false, "reason": "unknown_order"}
	if String(o.get("status", "")) != STATE_IN_TRANSIT:
		return {"ok": false, "reason": "not_in_transit"}
	var refund := int(floor(float(o.get("cost", 0)) * cancel_refund_ratio))
	o["status"] = STATE_CANCELLED
	o["reason"] = "玩家取消"
	o["refund"] = refund
	var sid := String(o.get("species", ""))
	stock[sid] = stock_of(sid) + int(o.get("count", 0))
	_release_vehicle(String(o.get("id", "")))
	if refund > 0:
		EconomyManager.earn(refund, "取消运输退款", request_id)
	orders_changed.emit()
	GameManager.notify("订单已取消，退回 %d 金（扣运费）" % refund)
	return {"ok": true, "refund": refund, "order": o.duplicate(true)}


func _release_vehicle(order_id: String) -> void:
	if order_id == "":
		return
	for raw in vehicles:
		var v: Dictionary = raw
		if String(v.get("order_id", "")) == order_id:
			v["order_id"] = ""


## 重派失败/部分送达的订单：不重复收费，重新占车、重新计时。
func redispatch(order_id: String) -> Dictionary:
	var o := _find_order(order_id)
	if o.is_empty():
		return {"ok": false, "reason": "unknown_order"}
	var st := String(o.get("status", ""))
	if st != STATE_FAILED and st != STATE_PARTIAL:
		return {"ok": false, "reason": "not_redispatchable"}
	var count := int(o.get("count", 0))
	var sp := AnimalManager.get_def(String(o.get("species", "")))
	var need_cp := maxi(1, int(sp.get("capacity_weight", 1))) * count
	var vehicle := _pick_vehicle(need_cp)
	if vehicle.is_empty():
		return {"ok": false, "reason": "no_vehicle"}
	# 到货校验交给 _deliver，重派前先确认畜舍还在，否则白跑一趟
	var parcel := String(o.get("parcel_id", "parcel_home"))
	var housing := AnimalManager.housing_status(String(o.get("species", "")), parcel)
	if not bool(housing.get("built", false)):
		return {"ok": false, "reason": "housing_missing"}
	o["status"] = STATE_IN_TRANSIT
	o["reason"] = ""
	o["refund"] = 0
	o["arrive_at"] = TimeManager.get_world_minutes_total() + delivery_minutes_of(String(o.get("species", "")))
	o["vehicle_id"] = String(vehicle.get("id", ""))
	o["vehicle_name"] = String(vehicle.get("name", ""))
	vehicle["order_id"] = order_id
	orders_changed.emit()
	GameManager.notify("%s 重新出发，%d 分钟后送到" % [String(o.get("vehicle_name", "车")),
		delivery_minutes_of(String(o.get("species", "")))])
	return {"ok": true, "order": o.duplicate(true)}


func _find_order(order_id: String) -> Dictionary:
	for raw in orders:
		var o: Dictionary = raw
		if String(o.get("id", "")) == order_id:
			return o
	return {}


func in_transit_orders() -> Array:
	var out: Array = []
	for raw in orders:
		var o: Dictionary = raw
		if String(o.get("status", "")) == STATE_IN_TRANSIT:
			out.append(o.duplicate(true))
	return out


func minutes_left(order_id: String) -> int:
	var o := _find_order(order_id)
	if o.is_empty():
		return 0
	return maxi(0, int(o.get("arrive_at", 0)) - TimeManager.get_world_minutes_total())


func _on_minute_advanced(total: int) -> void:
	var due: Array = []
	for raw in orders:
		var o: Dictionary = raw
		if String(o.get("status", "")) != STATE_IN_TRANSIT:
			continue
		if int(o.get("arrive_at", 0)) <= total:
			due.append(o)
	for o in due:
		_deliver(o as Dictionary)


func _deliver(o: Dictionary) -> void:
	var sid := String(o.get("species", ""))
	var parcel := String(o.get("parcel_id", "parcel_home"))
	var want := int(o.get("count", 0))
	var got := 0
	var fail_reason := ""
	for i in range(want):
		var r: Dictionary = AnimalManager.receive(sid, parcel)
		if not bool(r.get("ok", false)):
			fail_reason = String(r.get("reason", ""))
			break
		got += 1
	_release_vehicle(String(o.get("id", "")))
	var name := String(AnimalManager.get_def(sid).get("name", sid))
	if got >= want:
		o["status"] = STATE_DELIVERED
		o["reason"] = ""
		order_delivered.emit(String(o.get("id", "")), sid, got, parcel)
		GameManager.notify("%s 到了：%s ×%d" % [String(o.get("supplier", "牲畜商行")), name, got])
	else:
		var refund := int(o.get("unit_price", 0)) * (want - got)
		o["refund"] = refund
		o["status"] = STATE_PARTIAL if got > 0 else STATE_FAILED
		o["reason"] = fail_reason
		if refund > 0:
			EconomyManager.earn(refund, "运输未送达退款")
		order_failed.emit(String(o.get("id", "")), fail_reason)
		var why_map := {
			"housing_full": "畜舍满了",
			"parcel_full": "地块载畜量不够",
			"housing_missing": "畜舍不在了",
			"land_not_owned": "地块不是你的了",
		}
		var why := String(why_map.get(fail_reason, fail_reason))
		GameManager.notify("%s：送到 %d/%d 只，退回 %d 金（%s）" % [name, got, want, refund, why])
	orders_changed.emit()


func _on_day_started(_day_index: int) -> void:
	for sid in species_order:
		stock[sid] = int((suppliers.get(sid, {}) as Dictionary).get("daily_stock", 0))
	orders_changed.emit()


func serialize() -> Dictionary:
	return {
		"version": 2,
		"next_id": next_order_id,
		"stock": stock.duplicate(true),
		"orders": orders.duplicate(true),
		"vehicles": vehicles.duplicate(true),
	}


func deserialize(d: Dictionary) -> void:
	if d.is_empty():
		reset_new_game()
		return
	next_order_id = maxi(1, int(d.get("next_id", 1)))
	var raw_stock: Variant = d.get("stock", {})
	stock = (raw_stock as Dictionary).duplicate(true) if raw_stock is Dictionary else {}
	for sid in species_order:
		if not stock.has(sid):
			stock[sid] = int((suppliers.get(sid, {}) as Dictionary).get("daily_stock", 0))
	orders.clear()
	for raw in d.get("orders", []):
		var o: Dictionary = raw
		orders.append(o.duplicate(true))
	# 老档没有 vehicles：保留默认车队，并按在途订单回填占用
	var raw_v: Variant = d.get("vehicles", [])
	if raw_v is Array and not (raw_v as Array).is_empty():
		vehicles.clear()
		for raw_vv in raw_v:
			vehicles.append((raw_vv as Dictionary).duplicate(true))
	_sync_vehicle_occupancy()


## 读档后按在途订单回填车辆占用，避免存档里车辆表与订单表打架。
func _sync_vehicle_occupancy() -> void:
	for v in vehicles:
		(v as Dictionary)["order_id"] = ""
	for raw in orders:
		var o: Dictionary = raw
		if String(o.get("status", "")) != STATE_IN_TRANSIT:
			continue
		var vid := String(o.get("vehicle_id", ""))
		for v2 in vehicles:
			var vv: Dictionary = v2
			if String(vv.get("id", "")) == vid and String(vv.get("order_id", "")) == "":
				vv["order_id"] = String(o.get("id", ""))
				break