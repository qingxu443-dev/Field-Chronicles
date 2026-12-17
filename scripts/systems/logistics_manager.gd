extends Node
## LogisticsManager —— 全局物流与仓储（v1.43.0 地基）
##
## 核心不变量：source + dest + in_transit + returned == 操作前的总数。
## 运输单在发货时把批次从源容器整笔扣走，成品只存在单子里；到货时整笔落进目标容器，
## 目标装不下就进「等待库位」，等玩家腾地方再签收，或者原路退回（运费不退）。
##
## 单子的生命周期：queued（备货中，可取消）→ in_transit（在路上，不可取消）→
## arrived（已签收）/ waiting（等待库位）/ returned（退回）/ cancelled（未发车取消）。

signal orders_changed
signal order_arrived(order: Dictionary)
signal order_returned(order: Dictionary)

const CONFIG_PATH := "res://data/logistics.json"
const HISTORY_CAP := 40

var config: Dictionary = {}
var orders: Array = []          # 未结束的单（queued / in_transit / waiting）
var history: Array = []         # 已结束的单（arrived / returned / cancelled）
var vehicles_owned: Dictionary = {}   # vehicle_id -> true
var schedules: Array = []       # 定时补货线 [{id, from, to, lines, vehicle, minute, last_day}]
var stats: Dictionary = {
	"dispatched": 0, "arrived": 0, "returned": 0, "cancelled": 0,
	"units_moved": 0, "fees_paid": 0, "fees_refunded": 0,
}
var _seq: int = 0
var _loaded := false


func _ready() -> void:
	ensure_loaded()


func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var f := FileAccess.open(CONFIG_PATH, FileAccess.READ)
	if f == null:
		push_error("无法读取 logistics.json")
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		return
	config = data


func reset_new_game() -> void:
	orders.clear()
	history.clear()
	vehicles_owned.clear()
	schedules.clear()
	stats = {"dispatched": 0, "arrived": 0, "returned": 0, "cancelled": 0,
		"units_moved": 0, "fees_paid": 0, "fees_refunded": 0}
	_seq = 0
	orders_changed.emit()


# ---------------------------------------------------------------- 载具
func vehicle_ids() -> Array:
	ensure_loaded()
	var out: Array = []
	for v in config.get("vehicles", []):
		out.append(String((v as Dictionary).get("id", "")))
	return out


func vehicle_def(vid: String) -> Dictionary:
	ensure_loaded()
	for v in config.get("vehicles", []):
		if String((v as Dictionary).get("id", "")) == vid:
			return (v as Dictionary).duplicate(true)
	return {}


func vehicle_name(vid: String) -> String:
	var d := vehicle_def(vid)
	return String(d.get("name", vid))


func vehicle_price(vid: String) -> int:
	return int(vehicle_def(vid).get("price", 0))


func vehicle_capacity(vid: String) -> Dictionary:
	var d := vehicle_def(vid)
	return {
		"slots": int(d.get("capacity_slots", 0)),
		"load": int(d.get("capacity_load", 0)),
		"cold": bool(d.get("allows_cold", false)),
	}


func owns_vehicle(vid: String) -> bool:
	return bool(vehicles_owned.get(vid, false))


func owned_vehicles() -> Array:
	var out: Array = []
	for vid in vehicle_ids():
		if owns_vehicle(String(vid)):
			out.append(String(vid))
	return out


func buy_vehicle(vid: String) -> Dictionary:
	ensure_loaded()
	var d := vehicle_def(vid)
	if d.is_empty():
		return {"ok": false, "message": "没有这种车"}
	if owns_vehicle(vid):
		return {"ok": false, "message": "已经有一辆%s了" % vehicle_name(vid)}
	var price := vehicle_price(vid)
	if not EconomyManager.can_afford(price):
		return {"ok": false, "message": "资金不足：%s要 %d 金" % [vehicle_name(vid), price]}
	if not EconomyManager.spend(price, "logistics_vehicle_%s" % vid):
		return {"ok": false, "message": "扣款失败"}
	vehicles_owned[vid] = true
	orders_changed.emit()
	return {"ok": true, "message": "买下了%s" % vehicle_name(vid), "price": price}


## 默认载具：优先选装得下的最轻的一辆（手推车 → 马车 → 冷链箱）
func default_vehicle() -> String:
	for vid in ["handcart", "mule_wagon", "cold_box"]:
		if owns_vehicle(vid):
			return vid
	return ""


# ---------------------------------------------------------------- 节点
func node_defs() -> Array:
	ensure_loaded()
	var out: Array = []
	for raw in config.get("nodes", []):
		var n: Dictionary = raw
		if InventoryManager.has_container(String(n.get("container", ""))):
			out.append(n.duplicate(true))
	return out


func node_ids() -> Array:
	var out: Array = []
	for n in node_defs():
		out.append(String((n as Dictionary).get("container", "")))
	return out


func node_def(cid: String) -> Dictionary:
	for n in node_defs():
		if String((n as Dictionary).get("container", "")) == cid:
			return n
	return {}


func node_label(cid: String) -> String:
	var n := node_def(cid)
	return String(n.get("label", cid))


func node_zone(cid: String) -> String:
	return String(node_def(cid).get("zone", ""))


func node_movable(cid: String) -> bool:
	return bool(node_def(cid).get("movable", false))


func is_node(cid: String) -> bool:
	return not node_def(cid).is_empty()


func route_between(from_cid: String, to_cid: String) -> Dictionary:
	ensure_loaded()
	var a := node_zone(from_cid)
	var b := node_zone(to_cid)
	if a == "" or b == "":
		return {}
	for raw in config.get("routes", []):
		var r: Dictionary = raw
		if String(r.get("from_zone", "")) == a and String(r.get("to_zone", "")) == b:
			return r.duplicate(true)
	return {}


# ---------------------------------------------------------------- 报价与容量
func weather_multiplier() -> float:
	var table: Dictionary = config.get("weather_multiplier", {})
	var key := "晴"
	if WeatherManager != null:
		key = String(WeatherManager.get_weather_name())
	return float(table.get(key, 1.0))


func lines_load(lines: Array) -> int:
	var total := 0
	for raw in lines:
		total += int((raw as Dictionary).get("n", 0))
	return total


func lines_slots(lines: Array) -> int:
	var seen := {}
	for raw in lines:
		seen[String((raw as Dictionary).get("item", ""))] = true
	return seen.size()


func quote(from_cid: String, to_cid: String, lines: Array, vehicle_id: String) -> Dictionary:
	ensure_loaded()
	if not InventoryManager.has_container(from_cid) or not InventoryManager.has_container(to_cid):
		return {"ok": false, "message": "没有这个仓库节点"}
	if from_cid == to_cid:
		return {"ok": false, "message": "起点和终点是同一个仓库"}
	if not is_node(from_cid) or not is_node(to_cid):
		return {"ok": false, "message": "这个容器不参与物流调拨"}
	if lines.is_empty():
		return {"ok": false, "message": "没选要运的东西"}
	var vid := vehicle_id
	if vid == "":
		vid = default_vehicle()
	if vid == "":
		return {"ok": false, "message": "还没有任何载具，先去工坊后头买一辆手推车"}
	if not owns_vehicle(vid):
		return {"ok": false, "message": "还没有%s，先去买" % vehicle_name(vid)}
	var route := route_between(from_cid, to_cid)
	if route.is_empty():
		return {"ok": false, "message": "这两个仓库之间没有可走的路线"}
	var need_v := String(route.get("requires_vehicle", ""))
	if need_v != "" and not owns_vehicle(need_v):
		return {"ok": false, "message": "这条路要%s，你还没有" % vehicle_name(need_v)}
	var cap := vehicle_capacity(vid)
	var slots := lines_slots(lines)
	var load := lines_load(lines)
	if cap["slots"] > 0 and slots > cap["slots"]:
		return {"ok": false, "message": "%s一次只能装 %d 样，这次是 %d 样" % [vehicle_name(vid), cap["slots"], slots]}
	if cap["load"] > 0 and load > cap["load"]:
		return {"ok": false, "message": "%s一次只能装 %d 单位，这次是 %d" % [vehicle_name(vid), cap["load"], load]}
	# 逐项核库存，缺一件就整单不发
	var lack: Array = []
	for raw in lines:
		var l: Dictionary = raw
		var item := String(l.get("item", ""))
		var n := int(l.get("n", 0))
		if n <= 0:
			return {"ok": false, "message": "数量必须大于 0"}
		var have := InventoryManager.available_in(from_cid, item)
		if have < n:
			lack.append("%s %d/%d" % [InventoryManager.item_name(item), have, n])
	if not lack.is_empty():
		return {"ok": false, "message": "源仓库不够：%s" % "、".join(PackedStringArray(lack))}
	var base_minutes := maxi(1, int(route.get("minutes", 30)))
	var wf := weather_multiplier()
	var minutes := maxi(1, int(round(float(base_minutes) * wf)))
	var fee := int(route.get("fee", 0))
	var prep := maxi(0, int(route.get("prep_minutes", 0)))
	var now := int(TimeManager.world_minutes_total)
	return {
		"ok": true, "message": "可以发货", "route": String(route.get("id", "")),
		"route_name": String(route.get("name", "")), "vehicle": vid,
		"minutes": minutes, "fee": fee, "prep_minutes": prep,
		"depart_at": now + prep, "arrive_at": now + prep + minutes,
		"slots": slots, "load": load, "weather_factor": wf,
	}


# ---------------------------------------------------------------- 发货
func _ok_order_id() -> String:
	_seq += 1
	return "lg_%d_%d" % [int(TimeManager.day_index), _seq]


func _deduct(from_cid: String, item: String, n: int) -> Array:
	## 按最老批次扣，扣出来的切片原样挂到单子上；返回实际扣到的切片
	var c = InventoryManager.get_container(from_cid)
	if c == null:
		return []
	var plan: Array = c.plan_consume(item, n)
	var taken: Array = []
	var left := n
	for raw in plan:
		var p: Dictionary = raw
		if left <= 0:
			break
		var slice_n := mini(int(p.get("count", 0)), left)
		if slice_n <= 0:
			continue
		var bid := String(p.get("batch_id", ""))
		var got := int(c.remove_batch_slice(item, bid, slice_n))
		if got <= 0:
			continue
		taken.append({
			"item": item, "n": got, "batch_id": bid,
			"created": int(p.get("created", TimeManager.get_world_minutes_total())),
			"quality": String(p.get("quality", InventoryManager.UNKNOWN)),
			"keeping": float(p.get("keeping", 1.0)),
			"source": String(p.get("source", "logistics")),
			"attributes": (p.get("attributes", {}) as Dictionary),
		})
		left -= got
	if left > 0:
		# 计划外的缺口（并发扣减等）：把已经拿走的塞回去，整单失败
		for raw in taken:
			var t: Dictionary = raw
			c.add_batch(String(t["item"]), int(t["n"]), int(t["created"]), String(t["source"]),
				String(t["quality"]), false, String(t["batch_id"]), float(t["keeping"]), (t["attributes"] as Dictionary))
		InventoryManager.container_changed.emit(from_cid)
		return []
	InventoryManager.container_changed.emit(from_cid)
	return taken


func dispatch(from_cid: String, to_cid: String, lines: Array, vehicle_id: String = "") -> Dictionary:
	ensure_loaded()
	var q := quote(from_cid, to_cid, lines, vehicle_id)
	if not bool(q.get("ok", false)):
		return q
	var max_orders := int((config.get("limits", {}) as Dictionary).get("max_active_orders", 8))
	if orders.size() >= max_orders:
		return {"ok": false, "message": "同时最多 %d 单在路上，等几单到了再发" % max_orders}
	var fee := int(q.get("fee", 0))
	if fee > 0 and not EconomyManager.can_afford(fee):
		return {"ok": false, "message": "运费 %d 金不够" % fee}
	var slices: Array = []
	for raw in lines:
		var l: Dictionary = raw
		var got := _deduct(from_cid, String(l.get("item", "")), int(l.get("n", 0)))
		if got.is_empty():
			# 扣到一半失败：把前面已经扣走的批次还回源仓库，整单不发
			for s in slices:
				var sd: Dictionary = s
				var c = InventoryManager.get_container(from_cid)
				if c != null:
					c.add_batch(String(sd["item"]), int(sd["n"]), int(sd["created"]), String(sd["source"]),
						String(sd["quality"]), false, String(sd["batch_id"]), float(sd["keeping"]), (sd["attributes"] as Dictionary))
			InventoryManager.container_changed.emit(from_cid)
			return {"ok": false, "message": "源仓库的货装不上车，整单没发"}
		slices.append_array(got)
	if fee > 0 and not EconomyManager.spend(fee, "logistics_fee"):
		# 钱不够（理论上前面已经拦过）：把货还回去
		for s in slices:
			var sd2: Dictionary = s
			var c2 = InventoryManager.get_container(from_cid)
			if c2 != null:
				c2.add_batch(String(sd2["item"]), int(sd2["n"]), int(sd2["created"]), String(sd2["source"]),
					String(sd2["quality"]), false, String(sd2["batch_id"]), float(sd2["keeping"]), (sd2["attributes"] as Dictionary))
		InventoryManager.container_changed.emit(from_cid)
		return {"ok": false, "message": "运费扣款失败"}
	var oid := _ok_order_id()
	var now := int(TimeManager.world_minutes_total)
	var order := {
		"id": oid,
		"from": from_cid,
		"to": to_cid,
		"vehicle": String(q.get("vehicle", "")),
		"route": String(q.get("route", "")),
		"slices": slices,
		"units": lines_load(lines),
		"fee": fee,
		"status": "queued",
		"created": now,
		"depart_at": int(q.get("depart_at", now)),
		"arrive_at": int(q.get("arrive_at", now)),
		"waiting_since": -1,
		"weather_factor": float(q.get("weather_factor", 1.0)),
		"note": "",
	}
	orders.append(order)
	stats["dispatched"] = int(stats.get("dispatched", 0)) + 1
	stats["units_moved"] = int(stats.get("units_moved", 0)) + int(order["units"])
	stats["fees_paid"] = int(stats.get("fees_paid", 0)) + fee
	orders_changed.emit()
	return {"ok": true, "message": "%s 已备货，%d 分钟后到" % [node_label(to_cid), int(order["arrive_at"]) - now],
		"order_id": oid, "order": order.duplicate(true)}


func order(order_id: String) -> Dictionary:
	for raw in orders:
		var o: Dictionary = raw
		if String(o.get("id", "")) == order_id:
			return o
	return {}


func active_orders() -> Array:
	return orders.duplicate(true)


func orders_to(node_id: String) -> Array:
	var out: Array = []
	for raw in orders:
		var o: Dictionary = raw
		if String(o.get("to", "")) == node_id:
			out.append(o.duplicate(true))
	return out


func incoming_units(node_id: String) -> int:
	var n := 0
	for raw in orders:
		var o: Dictionary = raw
		if String(o.get("to", "")) != node_id:
			continue
		n += int(o.get("units", 0))
	return n


func in_transit_units() -> int:
	var n := 0
	for raw in orders:
		n += int((raw as Dictionary).get("units", 0))
	return n


func units_of(item_id: String) -> int:
	var n := 0
	for raw in orders:
		var o: Dictionary = raw
		for s in o.get("slices", []):
			if String((s as Dictionary).get("item", "")) == item_id:
				n += int((s as Dictionary).get("n", 0))
	return n


# ---------------------------------------------------------------- 到货 / 退回
func _archive(o: Dictionary) -> void:
	history.append(o.duplicate(true))
	while history.size() > HISTORY_CAP:
		history.pop_front()


func _deliver(o: Dictionary, world_minutes: int = -1) -> Dictionary:
	var to_cid := String(o.get("to", ""))
	var c = InventoryManager.get_container(to_cid)
	if c == null:
		return {"ok": false, "message": "目标仓库不见了"}
	# 先整体预检，任一样装不下就整单进等待，不做半单
	var need := {}
	for raw in o.get("slices", []):
		var s: Dictionary = raw
		var item := String(s.get("item", ""))
		need[item] = int(need.get(item, 0)) + int(s.get("n", 0))
	for item in need.keys():
		if not InventoryManager.can_add_to(to_cid, String(item), int(need[item])):
			return {"ok": false, "message": "%s放不下 %s ×%d" % [
				node_label(to_cid), InventoryManager.item_name(String(item)), int(need[item])]}
	var now := world_minutes if world_minutes >= 0 else int(TimeManager.world_minutes_total)
	# 冷链箱：路上按冷藏系数算年龄，鲜货不老得那么快（v1.44.0）
	var cold_factor := 1.0
	if String(o.get("vehicle", "")) == "cold_box":
		cold_factor = float((config.get("cold", {}) as Dictionary).get("fresh_factor", 0.25))
	for raw in o.get("slices", []):
		var s2: Dictionary = raw
		var created := int(s2.get("created", now))
		if cold_factor < 1.0 and created < now:
			var age := float(now - created) * cold_factor
			created = now - int(round(age))
		c.add_batch(String(s2.get("item", "")), int(s2.get("n", 0)), created,
			"logistics", String(s2.get("quality", InventoryManager.UNKNOWN)), false,
			String(s2.get("batch_id", "")), float(s2.get("keeping", 1.0)), (s2.get("attributes", {}) as Dictionary))
	InventoryManager.container_changed.emit(to_cid)
	return {"ok": true, "message": "已签收"}


func _return_to_source(o: Dictionary) -> Dictionary:
	var from_cid := String(o.get("from", ""))
	var c = InventoryManager.get_container(from_cid)
	if c == null:
		return {"ok": false, "message": "源仓库不见了，货暂时挂在物流站"}
	var now := int(TimeManager.world_minutes_total)
	for raw in o.get("slices", []):
		var s: Dictionary = raw
		c.add_batch(String(s.get("item", "")), int(s.get("n", 0)), int(s.get("created", now)),
			"logistics_return", String(s.get("quality", InventoryManager.UNKNOWN)), false,
			String(s.get("batch_id", "")), float(s.get("keeping", 1.0)), (s.get("attributes", {}) as Dictionary))
	InventoryManager.container_changed.emit(from_cid)
	return {"ok": true, "message": "已退回 %s" % node_label(from_cid)}


func _finish(o: Dictionary, status: String, note: String) -> void:
	o["status"] = status
	o["note"] = note
	o["finished_at"] = int(TimeManager.world_minutes_total)
	orders.erase(o)
	_archive(o)
	if status == "arrived":
		stats["arrived"] = int(stats.get("arrived", 0)) + 1
		order_arrived.emit(o.duplicate(true))
	elif status == "returned":
		stats["returned"] = int(stats.get("returned", 0)) + 1
		order_returned.emit(o.duplicate(true))


## 推进到某一世界分钟：备货中的到点发车，在路上的到点签收，装不下就转等待
func advance_to(world_minutes: int) -> Dictionary:
	ensure_loaded()
	var scheduled := run_due_schedules(world_minutes)
	var arrived: Array = []
	var waiting: Array = []
	for raw in orders.duplicate(true):
		var o: Dictionary = raw
		var live := order(String(o.get("id", "")))
		if live.is_empty():
			continue
		var st := String(live.get("status", ""))
		if st == "queued" and world_minutes >= int(live.get("depart_at", 0)):
			live["status"] = "in_transit"
			st = "in_transit"
		if st == "in_transit" and world_minutes >= int(live.get("arrive_at", 0)):
			var r := _deliver(live, world_minutes)
			if bool(r.get("ok", false)):
				arrived.append(String(live.get("id", "")))
				_finish(live, "arrived", String(r.get("message", "")))
			else:
				live["status"] = "waiting"
				if int(live.get("waiting_since", -1)) < 0:
					live["waiting_since"] = world_minutes
				live["note"] = String(r.get("message", ""))
				waiting.append(String(live.get("id", "")))
	# 等待太久的自动退回，别把货永久卡死
	var limit_days := int((config.get("limits", {}) as Dictionary).get("waiting_days_before_return", 2))
	var now_day := int(TimeManager.day_index)
	var waiting_ids: Array = []
	for raw in orders:
		var probe: Dictionary = raw
		if String(probe.get("status", "")) == "waiting":
			waiting_ids.append(String(probe.get("id", "")))
	for wid in waiting_ids:
		var o2 := order(String(wid))
		if o2.is_empty():
			continue
		var since := int(o2.get("waiting_since", -1))
		if since < 0:
			continue
		if now_day - (since / 1440) >= limit_days:
			var rr := _return_to_source(o2)
			if bool(rr.get("ok", false)):
				_finish(o2, "returned", "等待库位超时，已退回")
	if not arrived.is_empty() or not waiting.is_empty():
		orders_changed.emit()
	return {"arrived": arrived, "waiting": waiting, "scheduled": scheduled}


## 等到了地方但装不下：腾出地方后手动签收
func receive_waiting(order_id: String) -> Dictionary:
	ensure_loaded()
	var o := order(order_id)
	if o.is_empty():
		return {"ok": false, "message": "没有这单"}
	if String(o.get("status", "")) != "waiting":
		return {"ok": false, "message": "这单不在等待库位"}
	var r := _deliver(o)
	if not bool(r.get("ok", false)):
		return {"ok": false, "message": String(r.get("message", "还是放不下"))}
	_finish(o, "arrived", "等待后签收")
	orders_changed.emit()
	return {"ok": true, "message": "签收了 %s" % node_label(String(o.get("to", "")))}


## 等待中的单原路退回（运费不退）
func return_waiting(order_id: String) -> Dictionary:
	ensure_loaded()
	var o := order(order_id)
	if o.is_empty():
		return {"ok": false, "message": "没有这单"}
	if String(o.get("status", "")) != "waiting":
		return {"ok": false, "message": "只有等待库位的单能退回"}
	var r := _return_to_source(o)
	if not bool(r.get("ok", false)):
		return r
	_finish(o, "returned", "玩家手动退回")
	orders_changed.emit()
	return {"ok": true, "message": "已退回源仓库（运费不退）"}


## 备货中（还没发车）可取消，运费全退、货回原处
func cancel(order_id: String) -> Dictionary:
	ensure_loaded()
	var o := order(order_id)
	if o.is_empty():
		return {"ok": false, "message": "没有这单"}
	var st := String(o.get("status", ""))
	if st != "queued":
		return {"ok": false, "message": "车已经上路了，取消不了（可以等到了再退回）"}
	var limits: Dictionary = config.get("limits", {})
	if not bool(limits.get("cancel_before_prep_done", true)):
		return {"ok": false, "message": "这趟不支持取消"}
	var now := int(TimeManager.world_minutes_total)
	if now >= int(o.get("depart_at", 0)):
		return {"ok": false, "message": "已经到发车时间，取消不了"}
	var r := _return_to_source(o)
	if not bool(r.get("ok", false)):
		return r
	var fee := int(o.get("fee", 0))
	if fee > 0 and bool(limits.get("fee_refund_on_cancel", true)):
		EconomyManager.earn(fee, "logistics_cancel_refund")
		stats["fees_refunded"] = int(stats.get("fees_refunded", 0)) + fee
	stats["cancelled"] = int(stats.get("cancelled", 0)) + 1
	_finish(o, "cancelled", "发车前取消")
	orders_changed.emit()
	return {"ok": true, "message": "已取消，货回到%s%s" % [node_label(String(o.get("from", ""))),
		"，运费已退" if fee > 0 else ""]}


func history_rows() -> Array:
	return history.duplicate(true)


# ---------------------------------------------------------------- 仓库扩容（v1.44.0）
func expansion_defs() -> Array:
	ensure_loaded()
	return (config.get("expansions", []) as Array).duplicate(true)


func expansion_def(node_id: String) -> Dictionary:
	for raw in expansion_defs():
		var e: Dictionary = raw
		if String(e.get("node", "")) == node_id:
			return e
	return {}


func expansion_cost(node_id: String) -> int:
	return int(expansion_def(node_id).get("cost", 0))


func expand_node(node_id: String) -> Dictionary:
	ensure_loaded()
	var e := expansion_def(node_id)
	if e.is_empty():
		return {"ok": false, "message": "这个仓库不能扩建"}
	var cost := int(e.get("cost", 0))
	var c = InventoryManager.get_container(node_id)
	if c == null:
		return {"ok": false, "message": "没有这个仓库"}
	var max_slots := int(e.get("max_slots", 0))
	if max_slots > 0 and int(c.slots) >= max_slots:
		return {"ok": false, "message": "%s已经扩到顶了（%d 格）" % [node_label(node_id), int(c.slots)]}
	if not EconomyManager.can_afford(cost):
		return {"ok": false, "message": "资金不足：扩建要 %d 金" % cost}
	if not EconomyManager.spend(cost, "logistics_expand_%s" % node_id):
		return {"ok": false, "message": "扣款失败"}
	var r := InventoryManager.expand_container(node_id, int(e.get("step", 10)), max_slots)
	orders_changed.emit()
	return {"ok": bool(r.get("ok", false)), "message": "%s扩到 %d 格" % [node_label(node_id), int(r.get("slots", 0))],
		"slots": int(r.get("slots", 0)), "added": int(r.get("added", 0)), "cost": cost}


# ---------------------------------------------------------------- 定时补货线（v1.44.0）
func schedule_ids() -> Array:
	var out: Array = []
	for raw in schedules:
		out.append(String((raw as Dictionary).get("id", "")))
	return out


func schedule(sid: String) -> Dictionary:
	for raw in schedules:
		if String((raw as Dictionary).get("id", "")) == sid:
			return raw
	return {}


func make_schedule(from_cid: String, to_cid: String, lines: Array, vehicle_id: String = "", minute_of_day: int = 360) -> Dictionary:
	ensure_loaded()
	if not is_node(from_cid) or not is_node(to_cid):
		return {"ok": false, "message": "起点或终点不是物流节点"}
	if lines.is_empty():
		return {"ok": false, "message": "补货线得选至少一样东西"}
	var max_n := int((config.get("limits", {}) as Dictionary).get("max_schedules", 4))
	if schedules.size() >= max_n:
		return {"ok": false, "message": "最多 %d 条补货线，先删一条" % max_n}
	var vid := vehicle_id
	if vid == "":
		vid = default_vehicle()
	if vid == "":
		return {"ok": false, "message": "还没有载具"}
	if not owns_vehicle(vid):
		return {"ok": false, "message": "还没有%s" % vehicle_name(vid)}
	var mot := clampi(minute_of_day, 0, 1439)
	var sid := "sch_%d" % (schedules.size() + 1)
	schedules.append({
		"id": sid, "from": from_cid, "to": to_cid,
		"lines": (lines as Array).duplicate(true), "vehicle": vid,
		"minute": mot, "last_day": -1, "dispatch_count": 0,
	})
	orders_changed.emit()
	return {"ok": true, "message": "补货线已建（每天 %02d:%02d）" % [mot / 60, mot % 60], "schedule_id": sid}


func remove_schedule(sid: String) -> Dictionary:
	for i in range(schedules.size()):
		if String((schedules[i] as Dictionary).get("id", "")) == sid:
			schedules.remove_at(i)
			orders_changed.emit()
			return {"ok": true, "message": "补货线已删除"}
	return {"ok": false, "message": "没有这条补货线"}


## 到点就跑：同一天只跑一次；货不够或车不在就跳过，不报错也不扣钱
func run_due_schedules(world_minutes: int) -> Dictionary:
	ensure_loaded()
	var day := int(world_minutes / 1440)
	var minute_of_day := int(world_minutes) % 1440
	var fired: Array = []
	var skipped: Array = []
	for raw in schedules:
		var sch: Dictionary = raw
		if int(sch.get("last_day", -1)) == day:
			continue
		if minute_of_day < int(sch.get("minute", 0)):
			continue
		var lines: Array = []
		for l in sch.get("lines", []):
			lines.append({"item": String((l as Dictionary).get("item", "")), "n": int((l as Dictionary).get("n", 0))})
		var r := dispatch(String(sch.get("from", "")), String(sch.get("to", "")), lines,
			String(sch.get("vehicle", "")))
		sch["last_day"] = day
		if bool(r.get("ok", false)):
			sch["dispatch_count"] = int(sch.get("dispatch_count", 0)) + 1
			fired.append(String(sch.get("id", "")))
		else:
			skipped.append({"id": String(sch.get("id", "")), "reason": String(r.get("message", ""))})
	if not fired.is_empty():
		orders_changed.emit()
	return {"fired": fired, "skipped": skipped}


# ---------------------------------------------------------------- 物流日报（v1.44.0）
func daily_report(day_index: int = -1) -> Dictionary:
	var day := day_index
	if day < 0:
		day = int(TimeManager.day_index)
	var start := day * 1440
	var end := start + 1440
	var rows: Array = []
	var units := 0
	var fees := 0
	var arrived_n := 0
	for raw in history:
		var h: Dictionary = raw
		var finished := int(h.get("finished_at", -1))
		if finished < start or finished >= end:
			continue
		rows.append({
			"id": String(h.get("id", "")),
			"from": node_label(String(h.get("from", ""))),
			"to": node_label(String(h.get("to", ""))),
			"status": String(h.get("status", "")),
			"units": int(h.get("units", 0)),
			"fee": int(h.get("fee", 0)),
		})
		units += int(h.get("units", 0))
		fees += int(h.get("fee", 0))
		if String(h.get("status", "")) == "arrived":
			arrived_n += 1
	var line := "今日物流：%d 单到货，%d 单位入库，运费 %d 金" % [arrived_n, units, fees]
	if rows.is_empty():
		line = "今日物流：没有进出货"
	return {"day": day, "rows": rows, "units": units, "fees": fees,
		"arrived": arrived_n, "line": line}


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"version": 1,
		"orders": orders.duplicate(true),
		"history": history.duplicate(true),
		"vehicles": vehicles_owned.duplicate(true),
		"schedules": schedules.duplicate(true),
		"stats": stats.duplicate(true),
		"seq": _seq,
	}


func deserialize(d: Dictionary) -> void:
	ensure_loaded()
	if typeof(d) != TYPE_DICTIONARY or d.is_empty():
		reset_new_game()
		return
	orders.clear()
	for raw in d.get("orders", []):
		if typeof(raw) == TYPE_DICTIONARY:
			orders.append((raw as Dictionary).duplicate(true))
	history.clear()
	for raw2 in d.get("history", []):
		if typeof(raw2) == TYPE_DICTIONARY:
			history.append((raw2 as Dictionary).duplicate(true))
	schedules.clear()
	for raw3 in d.get("schedules", []):
		if typeof(raw3) == TYPE_DICTIONARY:
			schedules.append((raw3 as Dictionary).duplicate(true))
	vehicles_owned = {}
	var v: Variant = d.get("vehicles", {})
	if typeof(v) == TYPE_DICTIONARY:
		for k in (v as Dictionary).keys():
			if bool((v as Dictionary)[k]):
				vehicles_owned[String(k)] = true
	var s: Variant = d.get("stats", {})
	stats = (s as Dictionary).duplicate(true) if typeof(s) == TYPE_DICTIONARY else stats
	for k in ["dispatched", "arrived", "returned", "cancelled", "units_moved", "fees_paid", "fees_refunded"]:
		stats[k] = int(stats.get(k, 0))
	_seq = int(d.get("seq", orders.size() + history.size()))
	orders_changed.emit()