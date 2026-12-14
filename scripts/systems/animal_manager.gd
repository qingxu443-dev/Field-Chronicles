extends Node
## AnimalManager —— P5 畜牧核心（面板式畜栏）。
## 一次购买一只动物；每天喂食后次日产蛋/产奶，饿一天掉精神，连续饿会停产。
## 场景层：AnimalWorld 按鸡舍/牛棚的落位生成动物实体；这里只做经济、产出、存档与 UI 权威数据。

signal animals_changed

const DATA_PATH := "res://data/animals.json"

var defs: Dictionary = {}
var order: Array = []
var animals: Array = []
var next_id := 1
var max_animals := 8
var feed_price := 10
var happiness_start := 72
var feed_bonus := 6
var missed_loss := 8
var produce_floor := 30

## P0-A：单机写操作请求去重。真正的跨读档事务记录在 P0-B/P2 接入。
const REQUEST_CACHE_CAP := 64
var _request_cache: Dictionary = {}
var _request_order: Array = []


func _ready() -> void:
	_load_defs()
	if not TimeManager.day_started.is_connected(_on_day_started):
		TimeManager.day_started.connect(_on_day_started)


func _load_defs() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("animals.json 无法解析")
		return
	var d: Dictionary = parsed
	max_animals = int(d.get("max_animals", 8))
	feed_price = int(d.get("feed_price", 10))
	happiness_start = int(d.get("happiness_start", 72))
	feed_bonus = int(d.get("happiness_feed_bonus", 6))
	missed_loss = int(d.get("happiness_missed_day_loss", 8))
	produce_floor = int(d.get("happiness_produce_floor", 30))
	order.clear()
	defs.clear()
	for s in d.get("species", []):
		var sp: Dictionary = s
		var id := String(sp.get("id", ""))
		sp["produce_amount"] = [int((sp.get("produce_amount", [1, 1]) as Array)[0]), int((sp.get("produce_amount", [1, 1]) as Array)[1])]
		defs[id] = sp
		order.append(id)


func get_def(species_id: String) -> Dictionary:
	return defs.get(species_id, {})


func reset_new_game() -> void:
	animals.clear()
	next_id = 1
	_request_cache.clear()
	_request_order.clear()
	animals_changed.emit()


func count_of(species_id: String) -> int:
	var n := 0
	for a in animals:
		if String((a as Dictionary).get("species", "")) == species_id:
			n += 1
	return n


## 畜舍状态：鸡舍/牛棚/羊舍是否建好、容量与已养数量。
## P0-A 容量权威统一到 animals.json 的 housing_capacity；圈舍建筑的 capacity 不参与判定。
## P1：可传 parcel_id 指定新地块；不传时按圈舍实际落位归到所属 Parcel。
func housing_status(species_id: String, parcel_id: String = "") -> Dictionary:
	var sp := get_def(species_id)
	var bid := String(sp.get("housing_building", ""))
	var cap := maxi(1, int(sp.get("housing_capacity", 4)))
	var built := bid != "" and BuildingManager != null and BuildingManager.is_placed(bid)
	var target := parcel_id
	if target == "":
		target = _housing_parcel(species_id)
	elif built:
		var actual := _housing_parcel(species_id)
		if actual != "" and actual != target:
			built = false
	var n := count_of_in(species_id, target)
	var occupied := occupied_cp(target)
	var parcel_cap := LandService.animal_capacity(target)
	return {
		"ok": built and n < cap,
		"built": built,
		"building_id": bid,
		"building_name": String(BuildingManager.defs.get(bid, {}).get("name", sp.get("housing", bid))),
		"capacity": cap,
		"count": n,
		"parcel_id": target,
		"parcel_capacity": parcel_cap,
		"parcel_used": occupied,
		"reason": "" if built else "housing_missing",
		"full": n >= cap,
	}


func _housing_parcel(species_id: String) -> String:
	var sp := get_def(species_id)
	var bid := String(sp.get("housing_building", ""))
	if bid == "" or not BuildingManager.is_placed(bid):
		return "parcel_home"
	var cell := BuildingManager.placed_cell(bid)
	var pid := LandService.parcel_at(cell)
	return pid if pid != "" else "parcel_home"


func _animal_parcel(a: Dictionary) -> String:
	var pid := String(a.get("parcel_id", ""))
	return pid if pid != "" else "parcel_home"


func animals_in_parcel(parcel_id: String) -> Array:
	var out: Array = []
	for raw in animals:
		if _animal_parcel(raw as Dictionary) == parcel_id:
			out.append(raw)
	return out


func count_of_in(species_id: String, parcel_id: String) -> int:
	var n := 0
	for raw in animals:
		var a: Dictionary = raw
		if String(a.get("species", "")) == species_id and _animal_parcel(a) == parcel_id:
			n += 1
	return n


func occupied_cp(parcel_id: String) -> int:
	var total := 0
	for raw in animals:
		var a: Dictionary = raw
		if _animal_parcel(a) != parcel_id:
			continue
		var sp := get_def(String(a.get("species", "")))
		total += maxi(1, int(sp.get("capacity_weight", 1)))
	return total


## 买动物前的统一校验。UI 只能展示这个结果，最终 buy() 会再次执行同一套规则。
func _validate_buy(species_id: String, parcel_id: String = "") -> Dictionary:
	var sp := get_def(species_id)
	if sp.is_empty():
		return {"ok": false, "reason": "unknown_species"}
	var h := housing_status(species_id, parcel_id)
	var target := String(h.get("parcel_id", parcel_id))
	if target != "" and not bool(LandService.parcel(target).get("owned", false)):
		return {"ok": false, "reason": "land_not_owned", "housing": h, "parcel_id": target}
	if not bool(h.get("built", false)):
		return {"ok": false, "reason": "housing_missing", "housing": h, "parcel_id": target}
	if bool(h.get("full", false)):
		return {"ok": false, "reason": "housing_full", "housing": h, "parcel_id": target}
	var weight := maxi(1, int(sp.get("capacity_weight", 1)))
	var parcel_cap := int(h.get("parcel_capacity", 0))
	if parcel_cap > 0 and int(h.get("parcel_used", 0)) + weight > parcel_cap:
		return {"ok": false, "reason": "parcel_full", "housing": h, "parcel_id": target,
			"need": int(h.get("parcel_used", 0)) + weight, "capacity": parcel_cap}
	if animals.size() >= max_animals:
		return {"ok": false, "reason": "pen_full", "housing": h, "parcel_id": target}
	if not EconomyManager.can_afford(int(sp.get("buy_price", 0))):
		return {"ok": false, "reason": "no_money", "housing": h, "parcel_id": target}
	return {"ok": true, "housing": h, "def": sp, "parcel_id": target}


## 买动物。最终容量/资金校验在业务层完成，不能只靠 UI 的 can_buy。
func buy(species_id: String, request_id: String = "", parcel_id: String = "") -> Dictionary:
	var key := "buy:%s:%s" % [species_id, parcel_id]
	var cached := _request_lookup(key, request_id)
	if bool(cached.get("hit", false)):
		return (cached.get("result", {}) as Dictionary).duplicate(true)
	var gate := _validate_buy(species_id, parcel_id)
	if not bool(gate.get("ok", false)):
		return _request_store(key, request_id, gate)
	var target := String(gate.get("parcel_id", "parcel_home"))
	var sp: Dictionary = gate.get("def", {})
	var price := int(sp.get("buy_price", 0))
	if not EconomyManager.spend(price, "买%s" % String(sp.get("name", species_id)), request_id):
		return _request_store(key, request_id,
			{"ok": false, "reason": "no_money"})
	var animal := {
		"id": "animal_%d" % next_id,
		"species": species_id,
		"name": "%s %d" % [String(sp.get("name", species_id)), count_of(species_id) + 1],
		"happiness": happiness_start,
		"last_fed_day": TimeManager.day_index,
		"pending": 0,
		"born_day": TimeManager.day_index,
		"parcel_id": target,
	}
	next_id += 1
	animals.append(animal)
	animals_changed.emit()
	return _request_store(key, request_id,
		{"ok": true, "animal": animal.duplicate(true)})


func can_buy(species_id: String, parcel_id: String = "") -> Dictionary:
	return _validate_buy(species_id, parcel_id)


func sell(animal_id: String, request_id: String = "") -> Dictionary:
	var key := "sell:%s" % animal_id
	var cached := _request_lookup(key, request_id)
	if bool(cached.get("hit", false)):
		return (cached.get("result", {}) as Dictionary).duplicate(true)
	for i in animals.size():
		var a: Dictionary = animals[i]
		if String(a.get("id", "")) != animal_id:
			continue
		var sp := get_def(String(a.get("species", "")))
		var price := int(sp.get("sell_price", 0))
		if int(a.get("pending", 0)) > 0:
			return _request_store(key, request_id, {"ok": false, "reason": "pending_uncollected"})
		EconomyManager.earn(price, "卖%s" % String(a.get("name", animal_id)), request_id)
		animals.remove_at(i)
		animals_changed.emit()
		return _request_store(key, request_id, {"ok": true, "price": price})
	return _request_store(key, request_id, {"ok": false, "reason": "unknown_animal"})


func feed(animal_id: String, request_id: String = "") -> Dictionary:
	var key := "feed:%s:%d" % [animal_id, TimeManager.day_index]
	var cached := _request_lookup(key, request_id)
	if bool(cached.get("hit", false)):
		return (cached.get("result", {}) as Dictionary).duplicate(true)
	var a := _find(animal_id)
	if a.is_empty():
		return _request_store(key, request_id, {"ok": false, "reason": "unknown_animal"})
	var sp := get_def(String(a.get("species", "")))
	var need := maxi(int(sp.get("feed_per_day", 1)), 1)
	if int(a.get("last_fed_day", -1)) == TimeManager.day_index:
		return _request_store(key, request_id, {"ok": false, "reason": "already_fed"})
	var item := _pick_feed_item(sp, need)
	if item == "":
		return _request_store(key, request_id, {"ok": false, "reason": "feed_short", "need": need})
	var removed := InventoryManager.remove_item(item, need)
	if removed < need:
		if removed > 0:
			InventoryManager.add_item(item, removed)
		return _request_store(key, request_id, {"ok": false, "reason": "feed_short", "need": need})
	a["last_fed_day"] = TimeManager.day_index
	a["happiness"] = mini(100, int(a.get("happiness", happiness_start)) + feed_bonus)
	animals_changed.emit()
	return _request_store(key, request_id, {"ok": true, "animal": a.duplicate(true), "item": item})


func collect(animal_id: String) -> Dictionary:
	var a := _find(animal_id)
	if a.is_empty():
		return {"ok": false, "reason": "unknown_animal"}
	var pending := int(a.get("pending", 0))
	if pending <= 0:
		return {"ok": false, "reason": "nothing_to_collect"}
	var sp := get_def(String(a.get("species", "")))
	var item := String(sp.get("produce_item", ""))
	var added := InventoryManager.add_item(item, pending)
	if added <= 0:
		return {"ok": false, "reason": "bag_full"}
	a["pending"] = pending - added
	animals_changed.emit()
	return {"ok": true, "item": item, "amount": added, "remaining": int(a.get("pending", 0))}


func buy_feed(amount: int = 1, request_id: String = "") -> Dictionary:
	var n := maxi(amount, 1)
	var key := "buy_feed:%d" % n
	var cached := _request_lookup(key, request_id)
	if bool(cached.get("hit", false)):
		return (cached.get("result", {}) as Dictionary).duplicate(true)
	var cost := feed_price * n
	if not EconomyManager.can_afford(cost):
		return _request_store(key, request_id, {"ok": false, "reason": "no_money"})
	if not InventoryManager.can_add_to("bag", "feed_grain", n):
		return _request_store(key, request_id, {"ok": false, "reason": "bag_full", "need": n})
	if not EconomyManager.spend(cost, "买饲料", request_id):
		return _request_store(key, request_id, {"ok": false, "reason": "no_money"})
	var added := InventoryManager.add_item("feed_grain", n)
	if added < n:
		EconomyManager.earn(feed_price * (n - added), "买饲料退回", request_id + ":refund" if request_id != "" else "")
		if added <= 0:
			return _request_store(key, request_id, {"ok": false, "reason": "bag_full", "need": n})
	return _request_store(key, request_id,
		{"ok": true, "amount": added, "cost": feed_price * added})


func _pick_feed_item(sp: Dictionary, need: int) -> String:
	var candidates: Array = sp.get("feed_items", [])
	if candidates.is_empty():
		candidates = [String(sp.get("feed_item", "feed_grain"))]
	for raw in candidates:
		var item := String(raw)
		if item != "" and InventoryManager.has_item(item, need):
			return item
	return ""


func status_text(animal_id: String) -> String:
	var a := _find(animal_id)
	if a.is_empty():
		return "-"
	if int(a.get("pending", 0)) > 0:
		return "待收取 %d" % int(a.get("pending", 0))
	if int(a.get("last_fed_day", -1)) == TimeManager.day_index:
		return "今天已喂"
	if int(a.get("last_fed_day", -1)) == TimeManager.day_index - 1:
		return "今天待喂"
	if int(a.get("happiness", 0)) < produce_floor:
		return "饥饿，停产"
	return "饿了一天"


func _request_lookup(key: String, request_id: String) -> Dictionary:
	if request_id == "":
		return {"hit": false}
	var k := "%s|%s" % [key, request_id]
	if _request_cache.has(k):
		return {"hit": true, "result": (_request_cache[k] as Dictionary).duplicate(true)}
	return {"hit": false}


func _request_store(key: String, request_id: String, result: Dictionary) -> Dictionary:
	var copy := result.duplicate(true)
	if request_id == "":
		return copy
	var k := "%s|%s" % [key, request_id]
	if not _request_cache.has(k):
		_request_order.append(k)
		while _request_order.size() > REQUEST_CACHE_CAP:
			var old := String(_request_order.pop_front())
			_request_cache.erase(old)
	_request_cache[k] = copy
	return copy.duplicate(true)


func _find(animal_id: String) -> Dictionary:
	for a in animals:
		if String((a as Dictionary).get("id", "")) == animal_id:
			return a
	return {}


func _on_day_started(day_index: int) -> void:
	for raw in animals:
		var a: Dictionary = raw
		var sp := get_def(String(a.get("species", "")))
		var last_fed := int(a.get("last_fed_day", -999))
		var missed := maxi(day_index - last_fed - 1, 0)
		if missed > 0:
			a["happiness"] = maxi(0, int(a.get("happiness", happiness_start)) - mini(missed, 5) * missed_loss)
		var happy := int(a.get("happiness", 0))
		var produce_item := String(sp.get("produce_item", ""))
		if produce_item == "":
			continue
		var cycle := maxi(1, int(sp.get("produce_days", 1)))
		if cycle > 1:
			var last_prod := int(a.get("last_produce_day", int(a.get("born_day", 0)) - cycle))
			if day_index - last_prod < cycle:
				continue
		if last_fed == day_index - 1 and happy >= produce_floor:
			var range_in: Array = sp.get("produce_amount", [1, 1])
			var lo := int(range_in[0])
			var hi := int(range_in[1])
			var base := randi_range(lo, hi)
			var factor := 0.6 + 0.4 * float(happy) * 0.01
			a["pending"] = int(a.get("pending", 0)) + maxi(1, int(round(float(base) * factor)))
			a["last_produce_day"] = day_index
	if not animals.is_empty():
		animals_changed.emit()


func serialize() -> Dictionary:
	var arr: Array = []
	for a in animals:
		arr.append((a as Dictionary).duplicate(true))
	return {"version": 1, "next_id": next_id, "animals": arr}


func deserialize(d: Dictionary) -> void:
	animals.clear()
	next_id = maxi(int(d.get("next_id", 1)), 1)
	var arr: Array = d.get("animals", [])
	for e in arr:
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var a: Dictionary = (e as Dictionary).duplicate(true)
		if String(a.get("id", "")) == "" or get_def(String(a.get("species", ""))).is_empty():
			continue
		a["happiness"] = clampi(int(a.get("happiness", happiness_start)), 0, 100)
		a["pending"] = maxi(int(a.get("pending", 0)), 0)
		animals.append(a)
	animals_changed.emit()
