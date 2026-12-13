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
	animals_changed.emit()


func count_of(species_id: String) -> int:
	var n := 0
	for a in animals:
		if String((a as Dictionary).get("species", "")) == species_id:
			n += 1
	return n


## 畜舍状态：鸡舍/牛棚是否建好、容量与已养数量。UI 买动物前先看这里。
func housing_status(species_id: String) -> Dictionary:
	var sp := get_def(species_id)
	var bid := String(sp.get("housing_building", ""))
	var cap := maxi(1, int(sp.get("housing_capacity", 4)))
	var built := bid != "" and BuildingManager != null and BuildingManager.is_placed(bid)
	var n := count_of(species_id)
	return {
		"ok": built and n < cap,
		"built": built,
		"building_id": bid,
		"building_name": String(BuildingManager.defs.get(bid, {}).get("name", sp.get("housing", bid))),
		"capacity": cap,
		"count": n,
		"reason": "" if built else "housing_missing",
		"full": n >= cap,
	}


## 买动物：默认不检查畜舍（迁移/测试/调试可直调）；HUD 走 can_buy。
func buy(species_id: String) -> Dictionary:
	var sp := get_def(species_id)
	if sp.is_empty():
		return {"ok": false, "reason": "unknown_species"}
	if animals.size() >= max_animals:
		return {"ok": false, "reason": "pen_full"}
	var price := int(sp.get("buy_price", 0))
	if not EconomyManager.can_afford(price):
		return {"ok": false, "reason": "no_money"}
	EconomyManager.spend(price, "买%s" % String(sp.get("name", species_id)))
	var animal := {
		"id": "animal_%d" % next_id,
		"species": species_id,
		"name": "%s %d" % [String(sp.get("name", species_id)), count_of(species_id) + 1],
		"happiness": happiness_start,
		"last_fed_day": TimeManager.day_index,
		"pending": 0,
		"born_day": TimeManager.day_index,
	}
	next_id += 1
	animals.append(animal)
	animals_changed.emit()
	return {"ok": true, "animal": animal.duplicate(true)}


func can_buy(species_id: String) -> Dictionary:
	var sp := get_def(species_id)
	if sp.is_empty():
		return {"ok": false, "reason": "unknown_species"}
	var h := housing_status(species_id)
	if not bool(h.get("built", false)):
		return {"ok": false, "reason": "housing_missing", "housing": h}
	if bool(h.get("full", false)):
		return {"ok": false, "reason": "housing_full", "housing": h}
	if animals.size() >= max_animals:
		return {"ok": false, "reason": "pen_full", "housing": h}
	if not EconomyManager.can_afford(int(sp.get("buy_price", 0))):
		return {"ok": false, "reason": "no_money", "housing": h}
	return {"ok": true, "housing": h}


func sell(animal_id: String) -> Dictionary:
	for i in animals.size():
		var a: Dictionary = animals[i]
		if String(a.get("id", "")) != animal_id:
			continue
		var sp := get_def(String(a.get("species", "")))
		var price := int(sp.get("sell_price", 0))
		if int(a.get("pending", 0)) > 0:
			return {"ok": false, "reason": "pending_uncollected"}
		EconomyManager.earn(price, "卖%s" % String(a.get("name", animal_id)))
		animals.remove_at(i)
		animals_changed.emit()
		return {"ok": true, "price": price}
	return {"ok": false, "reason": "unknown_animal"}


func feed(animal_id: String) -> Dictionary:
	var a := _find(animal_id)
	if a.is_empty():
		return {"ok": false, "reason": "unknown_animal"}
	var sp := get_def(String(a.get("species", "")))
	var item := String(sp.get("feed_item", "feed_grain"))
	var need := maxi(int(sp.get("feed_per_day", 1)), 1)
	if int(a.get("last_fed_day", -1)) == TimeManager.day_index:
		return {"ok": false, "reason": "already_fed"}
	if not InventoryManager.has_item(item, need):
		return {"ok": false, "reason": "feed_short", "need": need}
	InventoryManager.remove_item(item, need)
	a["last_fed_day"] = TimeManager.day_index
	a["happiness"] = mini(100, int(a.get("happiness", happiness_start)) + feed_bonus)
	animals_changed.emit()
	return {"ok": true, "animal": a.duplicate(true)}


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


func buy_feed(amount: int = 1) -> Dictionary:
	var n := maxi(amount, 1)
	var cost := feed_price * n
	if not EconomyManager.can_afford(cost):
		return {"ok": false, "reason": "no_money"}
	EconomyManager.spend(cost, "买饲料")
	InventoryManager.add_item("feed_grain", n)
	return {"ok": true, "amount": n, "cost": cost}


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
		if last_fed == day_index - 1 and happy >= produce_floor:
			var range_in: Array = sp.get("produce_amount", [1, 1])
			var lo := int(range_in[0])
			var hi := int(range_in[1])
			var base := randi_range(lo, hi)
			var factor := 0.6 + 0.4 * float(happy) * 0.01
			a["pending"] = int(a.get("pending", 0)) + maxi(1, int(round(float(base) * factor)))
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
