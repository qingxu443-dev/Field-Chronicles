extends Node
## AnimalManager —— P5 畜牧核心（面板式畜栏）。
## 一次购买一只动物；每天喂食后次日产蛋/产奶，饿一天掉精神，连续饿会停产。
## 场景层：AnimalWorld 按鸡舍/牛棚的落位生成动物实体；这里只做经济、产出、存档与 UI 权威数据。

signal animals_changed

const DATA_PATH := "res://data/animals.json"

var defs: Dictionary = {}
var order: Array = []
var animals: Array = []
var groups: Array = []
var next_id := 1
var next_group_id := 1
var max_animals := 8
var feed_price := 10
var happiness_start := 72
var feed_bonus := 6
var mixed_feed_bonus := 4
var missed_loss := 8
## 剪毛用的工具 id（tools.json 里注册，带耐久）
const SHEARS_TOOL := "tool_shears"
var produce_floor := 30
var water_price := 2
var cleanliness_start := 80
var cleanliness_produce_floor := 30
var cleanliness_loss := 4
var thirst_loss := 12
var thirst_happiness_loss := 4
var manure_per_day := 1
var manure_cap := 10
var compost_manure_cost := 3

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
	water_price = maxi(int(d.get("water_price", 2)), 0)
	cleanliness_start = clampi(int(d.get("cleanliness_start", 80)), 0, 100)
	cleanliness_produce_floor = clampi(int(d.get("cleanliness_produce_floor", 30)), 0, 100)
	cleanliness_loss = maxi(int(d.get("cleanliness_loss_per_day", 4)), 0)
	thirst_loss = maxi(int(d.get("thirst_loss_per_day", 12)), 0)
	thirst_happiness_loss = maxi(int(d.get("thirst_happiness_loss", 4)), 0)
	manure_per_day = maxi(int(d.get("manure_per_day", 1)), 0)
	manure_cap = maxi(int(d.get("manure_cap", 10)), 0)
	compost_manure_cost = maxi(int(d.get("compost_manure_cost", 3)), 1)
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
	groups.clear()
	next_id = 1
	next_group_id = 1
	_request_cache.clear()
	_request_order.clear()
	animals_changed.emit()


func count_of(species_id: String) -> int:
	var n := 0
	for a in animals:
		if String((a as Dictionary).get("species", "")) == species_id:
			n += 1
	return n


# ---------------------------------------------------------------- 畜群（AnimalGroup）
func _species_name(species_id: String) -> String:
	return String(get_def(species_id).get("name", species_id))


func _new_group(species_id: String, parcel_id: String, purpose: String = "mixed") -> Dictionary:
	var gid := "group_%d" % next_group_id
	next_group_id += 1
	var g := {
		"id": gid,
		"name": "%s群 %d" % [_species_name(species_id), next_group_id - 1],
		"species": species_id,
		"parcel_id": parcel_id,
		"purpose": purpose,
		"animal_ids": [],
		"pregnant": false,
		"bred_day": -1,
		"due_day": -1,
		"parent_ids": [],
		"last_birth_day": -999,
	}
	groups.append(g)
	return g


func _ensure_animal_group(a: Dictionary) -> Dictionary:
	var aid := String(a.get("id", ""))
	var gid := String(a.get("group_id", ""))
	var existing := animal_group(gid)
	if not existing.is_empty():
		if not (existing.get("animal_ids", []) as Array).has(aid):
			(existing["animal_ids"] as Array).append(aid)
		if String(existing.get("species", "")) == String(a.get("species", "")) \
				and String(existing.get("parcel_id", "")) == _animal_parcel(a):
			return existing
		# 群体归属和动物现状不一致时，拆出到匹配群体，避免跨物种/跨地块串群。
		(existing["animal_ids"] as Array).erase(aid)
	for raw in groups:
		var g: Dictionary = raw
		if String(g.get("species", "")) == String(a.get("species", "")) \
				and String(g.get("parcel_id", "")) == _animal_parcel(a):
			(g["animal_ids"] as Array).append(aid)
			a["group_id"] = String(g.get("id", ""))
			return g
	var ng := _new_group(String(a.get("species", "")), _animal_parcel(a))
	(ng["animal_ids"] as Array).append(aid)
	a["group_id"] = String(ng.get("id", ""))
	return ng


## 让每只动物恰好属于一个合法群体；旧档没有 groups 时按物种+地块自动建群。
func _sync_groups() -> void:
	var alive := {}
	for raw in animals:
		var a: Dictionary = raw
		alive[String(a.get("id", ""))] = a
	var seen := {}
	var kept: Array = []
	for raw in groups:
		var g: Dictionary = raw
		var ids: Array = []
		for raw_id in g.get("animal_ids", []):
			var aid := String(raw_id)
			if not alive.has(aid) or seen.has(aid):
				continue
			var a: Dictionary = alive[aid]
			if String(a.get("species", "")) != String(g.get("species", "")):
				continue
			if _animal_parcel(a) != String(g.get("parcel_id", "")):
				continue
			ids.append(aid)
			seen[aid] = true
			a["group_id"] = String(g.get("id", ""))
		if ids.is_empty():
			continue
		g["animal_ids"] = ids
		kept.append(g)
	groups = kept
	for raw in animals:
		var a: Dictionary = raw
		if not seen.has(String(a.get("id", ""))):
			_ensure_animal_group(a)


func animal_group(group_id: String) -> Dictionary:
	for raw in groups:
		var g: Dictionary = raw
		if String(g.get("id", "")) == group_id:
			return g
	return {}


func group_of(animal_id: String) -> Dictionary:
	for raw in groups:
		var g: Dictionary = raw
		if (g.get("animal_ids", []) as Array).has(animal_id):
			return g
	return {}


func group_status(group_id: String) -> Dictionary:
	var g := animal_group(group_id)
	if g.is_empty():
		return {"ok": false, "reason": "unknown_group"}
	var ids: Array = g.get("animal_ids", [])
	var pending := 0
	var happy := 0
	var adults := 0
	var water := 0
	var clean := 0
	var manure := 0
	var watered := 0
	for raw_id in ids:
		var a := _find(String(raw_id))
		if a.is_empty():
			continue
		pending += int(a.get("pending", 0))
		happy += int(a.get("happiness", 0))
		water += int(a.get("water", 100))
		clean += int(a.get("cleanliness", cleanliness_start))
		manure += int(a.get("manure_pending", 0))
		if int(a.get("last_water_day", -999)) == TimeManager.day_index:
			watered += 1
		if bool(a.get("adult", true)):
			adults += 1
	var h := housing_status(String(g.get("species", "")), String(g.get("parcel_id", "")))
	var pregnant := bool(g.get("pregnant", false))
	var due_day := int(g.get("due_day", -1))
	return {
		"ok": true,
		"id": String(g.get("id", "")),
		"name": String(g.get("name", "")),
		"species": String(g.get("species", "")),
		"parcel_id": String(g.get("parcel_id", "")),
		"purpose": String(g.get("purpose", "mixed")),
		"count": ids.size(),
		"adult_count": adults,
		"happiness": int(round(float(happy) / float(maxi(ids.size(), 1)))),
		"water": int(round(float(water) / float(maxi(ids.size(), 1)))),
		"cleanliness": int(round(float(clean) / float(maxi(ids.size(), 1)))),
		"manure": manure,
		"watered_today": watered,
		"pending": pending,
		"capacity": int(h.get("capacity", 0)),
		"pen_count": int(h.get("count", 0)),
		"pregnant": pregnant,
		"due_day": due_day,
		"due_in": maxi(due_day - TimeManager.day_index, 0) if pregnant else 0,
		"last_birth_day": int(g.get("last_birth_day", -999)),
		"breeding": breeding_status(group_id),
	}


func merge_candidate(group_id: String) -> String:
	var g := animal_group(group_id)
	if g.is_empty() or bool(g.get("pregnant", false)):
		return ""
	for raw in groups:
		var o: Dictionary = raw
		if String(o.get("id", "")) == group_id:
			continue
		if String(o.get("species", "")) == String(g.get("species", "")) \
				and String(o.get("parcel_id", "")) == String(g.get("parcel_id", "")) \
				and not bool(o.get("pregnant", false)):
			return String(o.get("id", ""))
	return ""


func set_group_purpose(group_id: String, purpose: String) -> Dictionary:
	var g := animal_group(group_id)
	if g.is_empty():
		return {"ok": false, "reason": "unknown_group"}
	if not purpose in ["mixed", "wool", "meat", "breeding"]:
		return {"ok": false, "reason": "bad_purpose"}
	g["purpose"] = purpose
	animals_changed.emit()
	return {"ok": true, "purpose": purpose}


func groups_snapshot() -> Array:
	_sync_groups()
	var out: Array = []
	for raw in groups:
		var g: Dictionary = raw
		var st := group_status(String(g.get("id", "")))
		if bool(st.get("ok", false)):
			out.append(st)
	return out


func feed_group(group_id: String) -> Dictionary:
	var g := animal_group(group_id)
	if g.is_empty():
		return {"ok": false, "reason": "unknown_group"}
	var fed := 0
	var failed := 0
	var reason := ""
	for raw_id in (g.get("animal_ids", []) as Array).duplicate():
		var r := feed(String(raw_id))
		if bool(r.get("ok", false)):
			fed += 1
		else:
			failed += 1
			if reason == "":
				reason = String(r.get("reason", ""))
	if fed > 0:
		return {"ok": true, "fed": fed, "failed": failed, "reason": reason}
	return {"ok": false, "reason": reason if reason != "" else "feed_short"}


func collect_group(group_id: String) -> Dictionary:
	var g := animal_group(group_id)
	if g.is_empty():
		return {"ok": false, "reason": "unknown_group"}
	var total := 0
	var item := ""
	var reason := ""
	for raw_id in (g.get("animal_ids", []) as Array).duplicate():
		var r := collect(String(raw_id))
		if bool(r.get("ok", false)):
			total += int(r.get("amount", 0))
			item = String(r.get("item", item))
		elif String(r.get("reason", "")) != "nothing_to_collect" and reason == "":
			reason = String(r.get("reason", ""))
	return {"ok": total > 0, "amount": total, "item": item,
		"reason": reason if total == 0 and reason != "" else "nothing_to_collect"}


## 剪毛：只对 shearable 的物种（羊）有效。毛长齐（pending>0）才能剪。
## 精神 ≥ shear_bonus_happiness 时多剪一把（蓬松加成）；剪完心情小涨。
func shear(animal_id: String) -> Dictionary:
	var a := _find(animal_id)
	if a.is_empty():
		return {"ok": false, "reason": "unknown_animal"}
	var sp := get_def(String(a.get("species", "")))
	if not bool(sp.get("shearable", false)):
		return {"ok": false, "reason": "not_shearable"}
	var pending := int(a.get("pending", 0))
	if pending <= 0:
		return {"ok": false, "reason": "nothing_to_shear"}
	# 剪毛要工具：羊毛剪纳入工具耐久体系，磨坏了先去工坊修
	var can := ToolStateService.can_use(SHEARS_TOOL)
	if not bool(can.get("ok", false)):
		return {"ok": false, "reason": "need_shears", "detail": String(can.get("reason", "")),
			"message": String(can.get("text", "羊毛剪不可用"))}
	var bonus := 0
	if int(a.get("happiness", 0)) >= int(sp.get("shear_bonus_happiness", 85)):
		bonus = 1
	var wanted := pending + bonus
	var added := InventoryManager.add_item("wool", wanted)
	if added <= 0:
		return {"ok": false, "reason": "bag_full"}
	a["pending"] = maxi(pending - added, 0)
	a["last_shear_day"] = TimeManager.day_index
	a["happiness"] = mini(100, int(a.get("happiness", 0)) + int(sp.get("shear_mood_bonus", 2)))
	# 细毛：精神与清洁都到线才剪得出来，额外多一份细羊毛（不占普通羊毛配额）
	var fine := 0
	var fine_happy := int(sp.get("fine_wool_happiness", 90))
	var fine_clean := int(sp.get("fine_wool_cleanliness", 80))
	if int(a.get("happiness", 0)) >= fine_happy \
			and int(a.get("cleanliness", cleanliness_start)) >= fine_clean:
		fine = InventoryManager.add_item("wool_fine", 1)
	ToolStateService.apply_success(SHEARS_TOOL)
	ProfileProgress.animal_product(String(a.get("species", "")), "wool", added)
	if fine > 0:
		ProfileProgress.animal_product(String(a.get("species", "")), "wool_fine", fine)
	animals_changed.emit()
	return {"ok": true, "item": "wool", "amount": added, "bonus": mini(bonus, added),
		"fine": fine, "remaining": int(a.get("pending", 0))}


func shear_group(group_id: String) -> Dictionary:
	var g := animal_group(group_id)
	if g.is_empty():
		return {"ok": false, "reason": "unknown_group"}
	var total := 0
	var bonus := 0
	var fine := 0
	var sheared := 0
	var reason := ""
	for raw_id in (g.get("animal_ids", []) as Array).duplicate():
		var r := shear(String(raw_id))
		if bool(r.get("ok", false)):
			total += int(r.get("amount", 0))
			bonus += int(r.get("bonus", 0))
			fine += int(r.get("fine", 0))
			sheared += 1
		elif String(r.get("reason", "")) != "nothing_to_shear" and reason == "":
			reason = String(r.get("reason", ""))
	if total > 0:
		return {"ok": true, "item": "wool", "amount": total, "bonus": bonus, "fine": fine, "sheared": sheared}
	return {"ok": false, "reason": reason if reason != "" else "nothing_to_shear"}


func is_shearable(animal_id: String) -> bool:
	var a := _find(animal_id)
	if a.is_empty():
		return false
	return bool(get_def(String(a.get("species", ""))).get("shearable", false))


func drink_group(group_id: String) -> Dictionary:
	_sync_groups()
	var g := animal_group(group_id)
	if g.is_empty():
		return {"ok": false, "reason": "unknown_group"}
	var thirsty: Array = []
	for raw_id in (g.get("animal_ids", []) as Array):
		var a := _find(String(raw_id))
		if not a.is_empty() and int(a.get("last_water_day", -999)) != TimeManager.day_index:
			thirsty.append(String(raw_id))
	if thirsty.is_empty():
		return {"ok": false, "reason": "already_watered"}
	var cost := water_price * thirsty.size()
	if cost > 0 and not EconomyManager.can_afford(cost):
		return {"ok": false, "reason": "no_money", "cost": cost}
	if cost > 0 and not EconomyManager.spend(cost, "给畜群饮水"):
		return {"ok": false, "reason": "no_money", "cost": cost}
	for raw_id in thirsty:
		var a := _find(String(raw_id))
		if not a.is_empty():
			a["last_water_day"] = TimeManager.day_index
			a["water"] = 100
			a["happiness"] = mini(100, int(a.get("happiness", happiness_start)) + 2)
	animals_changed.emit()
	return {"ok": true, "watered": thirsty.size(), "cost": cost}


func clean_group(group_id: String) -> Dictionary:
	_sync_groups()
	var g := animal_group(group_id)
	if g.is_empty():
		return {"ok": false, "reason": "unknown_group"}
	var total := 0
	for raw_id in (g.get("animal_ids", []) as Array):
		var a := _find(String(raw_id))
		if not a.is_empty():
			total += int(a.get("manure_pending", 0))
	if total > 0 and not InventoryManager.can_add_to("warehouse", "manure", total):
		return {"ok": false, "reason": "warehouse_full", "need": total}
	var added := InventoryManager.add_to_warehouse("manure", total) if total > 0 else 0
	if total > 0 and added < total:
		return {"ok": false, "reason": "warehouse_full", "need": total}
	for raw_id in (g.get("animal_ids", []) as Array):
		var a := _find(String(raw_id))
		if not a.is_empty():
			a["manure_pending"] = 0
			a["cleanliness"] = 100
	animals_changed.emit()
	return {"ok": true, "manure": added}


func make_compost(batches: int = 1) -> Dictionary:
	var n := maxi(batches, 1)
	var need := compost_manure_cost * n
	var have := InventoryManager.count_in("warehouse", "manure")
	if have < need:
		return {"ok": false, "reason": "manure_short", "need": need, "have": have}
	if not InventoryManager.can_add_to("warehouse", "compost", n):
		return {"ok": false, "reason": "warehouse_full", "need": n}
	var removed := InventoryManager.remove_from_warehouse("manure", need)
	if removed < need:
		if removed > 0:
			InventoryManager.add_to_warehouse("manure", removed)
		return {"ok": false, "reason": "manure_short", "need": need, "have": removed}
	var added := InventoryManager.add_to_warehouse("compost", n)
	if added < n:
		if removed > 0:
			InventoryManager.add_to_warehouse("manure", removed)
		return {"ok": false, "reason": "warehouse_full", "need": n}
	return {"ok": true, "compost": added, "used": removed}


func split_group(group_id: String, keep_count: int) -> Dictionary:
	_sync_groups()
	var g := animal_group(group_id)
	if g.is_empty():
		return {"ok": false, "reason": "unknown_group"}
	var ids: Array = g.get("animal_ids", [])
	if ids.size() < 2:
		return {"ok": false, "reason": "group_too_small"}
	if bool(g.get("pregnant", false)):
		return {"ok": false, "reason": "group_pregnant"}
	var keep := clampi(keep_count, 1, ids.size() - 1)
	var moved: Array = ids.slice(keep)
	var ng := _new_group(String(g.get("species", "")), String(g.get("parcel_id", "")),
		String(g.get("purpose", "mixed")))
	ng["animal_ids"] = moved.duplicate()
	for raw_id in moved:
		var a := _find(String(raw_id))
		if not a.is_empty():
			a["group_id"] = String(ng.get("id", ""))
	g["animal_ids"] = ids.slice(0, keep)
	animals_changed.emit()
	return {"ok": true, "group": ng.duplicate(true), "kept": keep, "moved": moved.size()}


func merge_groups(group_id_a: String, group_id_b: String) -> Dictionary:
	_sync_groups()
	var a := animal_group(group_id_a)
	var b := animal_group(group_id_b)
	if a.is_empty() or b.is_empty() or group_id_a == group_id_b:
		return {"ok": false, "reason": "unknown_group"}
	if String(a.get("species", "")) != String(b.get("species", "")):
		return {"ok": false, "reason": "species_mismatch"}
	if String(a.get("parcel_id", "")) != String(b.get("parcel_id", "")):
		return {"ok": false, "reason": "parcel_mismatch"}
	if bool(a.get("pregnant", false)) or bool(b.get("pregnant", false)):
		return {"ok": false, "reason": "group_pregnant"}
	for raw_id in (b.get("animal_ids", []) as Array):
		(a["animal_ids"] as Array).append(String(raw_id))
		var animal := _find(String(raw_id))
		if not animal.is_empty():
			animal["group_id"] = String(a.get("id", ""))
	groups.erase(b)
	animals_changed.emit()
	return {"ok": true, "group": a.duplicate(true)}


func transfer_group(group_id: String, target_parcel_id: String) -> Dictionary:
	_sync_groups()
	var g := animal_group(group_id)
	if g.is_empty():
		return {"ok": false, "reason": "unknown_group"}
	if target_parcel_id == "" or target_parcel_id == String(g.get("parcel_id", "")):
		return {"ok": false, "reason": "same_parcel"}
	if not bool(LandService.parcel(target_parcel_id).get("owned", false)):
		return {"ok": false, "reason": "land_not_owned"}
	var sp := get_def(String(g.get("species", "")))
	var h := housing_status(String(g.get("species", "")), target_parcel_id)
	if not bool(h.get("built", false)):
		return {"ok": false, "reason": "target_housing_missing"}
	var moved: Array = g.get("animal_ids", [])
	if int(h.get("count", 0)) + moved.size() > int(h.get("capacity", 0)):
		return {"ok": false, "reason": "target_housing_full"}
	var weight := maxi(1, int(sp.get("capacity_weight", 1))) * moved.size()
	if int(h.get("parcel_capacity", 0)) > 0 \
			and int(h.get("parcel_used", 0)) + weight > int(h.get("parcel_capacity", 0)):
		return {"ok": false, "reason": "target_parcel_full"}
	for raw_id in moved:
		var a := _find(String(raw_id))
		if not a.is_empty():
			a["parcel_id"] = target_parcel_id
	# 目标地块的圈舍必须真的在那里，避免把动物算到没建舍的地块。
	var target := housing_status(String(g.get("species", "")), target_parcel_id)
	if not bool(target.get("built", false)):
		for raw_id in moved:
			var a := _find(String(raw_id))
			if not a.is_empty():
				a["parcel_id"] = String(g.get("parcel_id", ""))
		return {"ok": false, "reason": "target_housing_missing"}
	g["parcel_id"] = target_parcel_id
	animals_changed.emit()
	return {"ok": true, "group": g.duplicate(true), "moved": moved.size()}


# ---------------------------------------------------------------- 配种与产仔
func _breeding_slots(sp: Dictionary, parcel_id: String, max_birth: int) -> int:
	var weight := maxi(1, int(sp.get("capacity_weight", 1)))
	var h := housing_status(String(sp.get("id", "")), parcel_id)
	var by_pen := int(h.get("capacity", 0)) - int(h.get("count", 0))
	var by_parcel := 999
	if int(h.get("parcel_capacity", 0)) > 0:
		by_parcel = int(floor(float(int(h.get("parcel_capacity", 0)) - int(h.get("parcel_used", 0))) / float(weight)))
	var by_global := max_animals - animals.size()
	return maxi(0, mini(max_birth, mini(by_pen, mini(by_parcel, by_global))))

func breeding_status(group_id: String) -> Dictionary:
	_sync_groups()
	var g := animal_group(group_id)
	if g.is_empty():
		return {"ok": false, "reason": "unknown_group"}
	var sp := get_def(String(g.get("species", "")))
	var br: Dictionary = sp.get("breeding", {})
	if br.is_empty() or not bool(br.get("enabled", false)):
		return {"ok": false, "reason": "breeding_disabled"}
	if bool(g.get("pregnant", false)):
		return {"ok": false, "reason": "already_pregnant", "due_in": maxi(int(g.get("due_day", 0)) - TimeManager.day_index, 0)}
	var ids: Array = g.get("animal_ids", [])
	if ids.size() < 2:
		return {"ok": false, "reason": "need_two_animals"}
	var adults := 0
	for raw_id in ids:
		var a := _find(String(raw_id))
		if not a.is_empty() and bool(a.get("adult", true)):
			adults += 1
	if adults < 2:
		return {"ok": false, "reason": "need_two_adults"}
	var cooldown := maxi(int(br.get("cooldown_days", 0)), 0)
	var last_birth := int(g.get("last_birth_day", -999))
	if last_birth >= 0 and TimeManager.day_index - last_birth < cooldown:
		return {"ok": false, "reason": "cooldown", "wait_days": cooldown - (TimeManager.day_index - last_birth)}
	var max_birth := maxi(int(br.get("offspring_max", 1)), 1)
	var slots := _breeding_slots(sp, String(g.get("parcel_id", "")), max_birth)
	if slots <= 0:
		return {"ok": false, "reason": "housing_full"}
	var feed_item := String(br.get("feed_item", ""))
	var feed_need := maxi(int(br.get("feed_amount", 1)), 1)
	if feed_item == "" or InventoryManager.count_in("bag", feed_item) < feed_need:
		return {"ok": false, "reason": "breeding_feed_short", "item": feed_item, "need": feed_need}
	return {"ok": true, "slots": slots, "feed_item": feed_item, "feed_need": feed_need,
		"gestation_days": maxi(int(br.get("gestation_days", 3)), 1),
		"offspring_min": maxi(int(br.get("offspring_min", 1)), 1),
		"offspring_max": maxi(int(br.get("offspring_max", 1)), 1)}


func breed(group_id: String, request_id: String = "") -> Dictionary:
	var key := "breed:%s:%d" % [group_id, TimeManager.day_index]
	var cached := _request_lookup(key, request_id)
	if bool(cached.get("hit", false)):
		return (cached.get("result", {}) as Dictionary).duplicate(true)
	var gate := breeding_status(group_id)
	if not bool(gate.get("ok", false)):
		return _request_store(key, request_id, gate)
	var g := animal_group(group_id)
	var item := String(gate.get("feed_item", ""))
	var need := int(gate.get("feed_need", 1))
	var removed := InventoryManager.remove_item(item, need)
	if removed < need:
		if removed > 0:
			InventoryManager.add_item(item, removed)
		return _request_store(key, request_id,
			{"ok": false, "reason": "breeding_feed_short", "item": item, "need": need})
	var adults: Array = []
	for raw_id in (g.get("animal_ids", []) as Array):
		var a := _find(String(raw_id))
		if not a.is_empty() and bool(a.get("adult", true)):
			adults.append(String(raw_id))
	var due := TimeManager.day_index + int(gate.get("gestation_days", 3))
	g["pregnant"] = true
	g["bred_day"] = TimeManager.day_index
	g["due_day"] = due
	g["parent_ids"] = adults.slice(0, 2)
	animals_changed.emit()
	return _request_store(key, request_id, {
		"ok": true, "group": g.duplicate(true), "due_day": due,
		"feed_item": item, "feed_need": need,
	})


func _resolve_births(day_index: int) -> void:
	for raw in groups:
		var g: Dictionary = raw
		if not bool(g.get("pregnant", false)):
			continue
		if day_index < int(g.get("due_day", 0)):
			continue
		var sp := get_def(String(g.get("species", "")))
		var br: Dictionary = sp.get("breeding", {})
		var max_birth := maxi(int(br.get("offspring_max", 1)), 1)
		var min_birth := maxi(int(br.get("offspring_min", 1)), 1)
		var slots := _breeding_slots(sp, String(g.get("parcel_id", "")), max_birth)
		if slots <= 0:
			g["due_day"] = day_index + 1
			GameManager.notify("畜舍满了，%s的产仔推迟一天" % String(g.get("name", "畜群")))
			continue
		var n := mini(randi_range(min_birth, max_birth), slots)
		for _i in range(n):
			var species := String(g.get("species", ""))
			var animal := {
				"id": "animal_%d" % next_id,
				"species": species,
				"name": "%s %d" % [_species_name(species), count_of(species) + 1],
				"happiness": happiness_start,
				"last_fed_day": day_index,
				"last_water_day": day_index,
				"water": 100,
				"cleanliness": cleanliness_start,
				"manure_pending": 0,
				"pending": 0,
				"born_day": day_index,
				"parcel_id": String(g.get("parcel_id", "")),
				"group_id": String(g.get("id", "")),
				"adult": false,
			}
			next_id += 1
			animals.append(animal)
			(g["animal_ids"] as Array).append(String(animal.get("id", "")))
		g["pregnant"] = false
		g["due_day"] = -1
		g["bred_day"] = -1
		g["last_birth_day"] = day_index
		GameManager.notify("%s 产下 %d 只幼崽" % [String(g.get("name", "畜群")), n])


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
func _validate_buy(species_id: String, parcel_id: String = "", require_funds: bool = true) -> Dictionary:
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
	if require_funds and not EconomyManager.can_afford(int(sp.get("buy_price", 0))):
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
	var animal := _spawn_animal(species_id, target, sp)
	return _request_store(key, request_id,
		{"ok": true, "animal": animal.duplicate(true)})


## 落地一只动物（不涉及钱）。买入与 P4 运输到货共用，容量规则只有一份。
func _spawn_animal(species_id: String, target: String, sp: Dictionary = {}) -> Dictionary:
	if sp.is_empty():
		sp = get_def(species_id)
	var animal := {
		"id": "animal_%d" % next_id,
		"species": species_id,
		"name": "%s %d" % [String(sp.get("name", species_id)), count_of(species_id) + 1],
		"happiness": happiness_start,
		"last_fed_day": TimeManager.day_index,
		"last_water_day": TimeManager.day_index,
		"water": 100,
		"cleanliness": cleanliness_start,
		"manure_pending": 0,
		"pending": 0,
		"born_day": TimeManager.day_index,
		"parcel_id": target,
		"adult": true,
	}
	next_id += 1
	animals.append(animal)
	_ensure_animal_group(animal)
	animals_changed.emit()
	return animal


## P4 运输到货：钱已在市场付过，这里只做容量校验后落地。
## 规则与 buy() 共用 _validate_buy(require_funds = false)，所以畜舍拆了 / 满了会如实拒绝。
func receive(species_id: String, parcel_id: String, request_id: String = "") -> Dictionary:
	var key := "receive:%s:%s" % [species_id, parcel_id]
	var cached := _request_lookup(key, request_id)
	if bool(cached.get("hit", false)):
		return (cached.get("result", {}) as Dictionary).duplicate(true)
	var gate := _validate_buy(species_id, parcel_id, false)
	if not bool(gate.get("ok", false)):
		return _request_store(key, request_id, gate)
	var target := String(gate.get("parcel_id", "parcel_home"))
	var sp: Dictionary = gate.get("def", {})
	var animal := _spawn_animal(species_id, target, sp)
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
		_sync_groups()
		animals_changed.emit()
		return _request_store(key, request_id, {"ok": true, "price": price})
	return _request_store(key, request_id, {"ok": false, "reason": "unknown_animal"})


## P5：把动物交给屠宰场。不结算卖价，只把动物从畜群摘下并返回物种信息。
func take_for_slaughter(animal_id: String, request_id: String = "") -> Dictionary:
	var key := "slaughter:%s" % animal_id
	var cached := _request_lookup(key, request_id)
	if bool(cached.get("hit", false)):
		return (cached.get("result", {}) as Dictionary).duplicate(true)
	for i in animals.size():
		var a: Dictionary = animals[i]
		if String(a.get("id", "")) != animal_id:
			continue
		if int(a.get("pending", 0)) > 0:
			return _request_store(key, request_id, {"ok": false, "reason": "pending_uncollected"})
		var sp := get_def(String(a.get("species", "")))
		var info := {
			"species": String(a.get("species", "")),
			"name": String(a.get("name", animal_id)),
			"parcel_id": _animal_parcel(a),
			"weight": maxi(1, int(sp.get("capacity_weight", 1))),
		}
		animals.remove_at(i)
		_sync_groups()
		animals_changed.emit()
		return _request_store(key, request_id, {"ok": true, "animal": info})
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
	a["happiness"] = mini(100, int(a.get("happiness", happiness_start)) + _feed_bonus_for(item))
	animals_changed.emit()
	return _request_store(key, request_id, {"ok": true, "animal": a.duplicate(true), "item": item})


func feed_group_from_storage(group_id: String, container_id: String = "warehouse") -> Dictionary:
	var g := animal_group(group_id)
	if g.is_empty():
		return {"ok": false, "reason": "unknown_group"}
	var fed := 0
	var failed := 0
	var already := 0
	var reason := ""
	for raw_id in (g.get("animal_ids", []) as Array).duplicate():
		var a := _find(String(raw_id))
		if a.is_empty():
			continue
		if int(a.get("last_fed_day", -1)) == TimeManager.day_index:
			already += 1
			continue
		var sp := get_def(String(a.get("species", "")))
		var need := maxi(int(sp.get("feed_per_day", 1)), 1)
		var item := _pick_feed_item(sp, need, container_id)
		if item == "":
			failed += 1
			if reason == "":
				reason = "feed_short"
			continue
		var removed := InventoryManager.remove_from(container_id, item, need)
		if removed < need:
			if removed > 0:
				InventoryManager.add_to(container_id, item, removed)
			failed += 1
			if reason == "":
				reason = "feed_short"
			continue
		a["last_fed_day"] = TimeManager.day_index
		a["happiness"] = mini(100, int(a.get("happiness", happiness_start)) + _feed_bonus_for(item))
		fed += 1
	if fed > 0:
		animals_changed.emit()
		return {"ok": true, "fed": fed, "failed": failed, "already": already, "reason": reason}
	return {"ok": false, "reason": "already_fed" if already > 0 and failed == 0 else (reason if reason != "" else "feed_short"),
		"fed": 0, "failed": failed, "already": already}


func collect(animal_id: String) -> Dictionary:
	var a := _find(animal_id)
	if a.is_empty():
		return {"ok": false, "reason": "unknown_animal"}
	if bool(get_def(String(a.get("species", ""))).get("shearable", false)):
		return shear(animal_id)
	var pending := int(a.get("pending", 0))
	if pending <= 0:
		return {"ok": false, "reason": "nothing_to_collect"}
	var sp := get_def(String(a.get("species", "")))
	var item := String(sp.get("produce_item", ""))
	var added := InventoryManager.add_item(item, pending)
	if added <= 0:
		return {"ok": false, "reason": "bag_full"}
	a["pending"] = pending - added
	ProfileProgress.animal_product(String(a.get("species", "")), item, added)
	# 首次拿到鸡蛋/牛奶这类畜产也算"收获了这份食材"，和收作物一样去刷新食谱解锁
	KitchenManager.note_harvest(item, added)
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


## 饲料加成：加工饲料按自己 def 里的 feed_bonus 额外提升精神（混合饲料 +4、骨粉强化饲料 +8），
## 直接喂谷物/作物只有基础值。读物品定义而不是写死 id，新增饲料不用改这里。
func _feed_bonus_for(item_id: String) -> int:
	var extra := 0
	var def := InventoryManager.get_def(item_id)
	if not def.is_empty():
		extra = maxi(0, int(def.get("feed_bonus", 0)))
	elif item_id == "feed_mix":
		# 旧存档/旧数据兜底：mixed_feed_bonus 仍是配置值
		extra = mixed_feed_bonus
	return feed_bonus + extra


func _pick_feed_item(sp: Dictionary, need: int, container_id: String = "bag") -> String:
	var candidates: Array = sp.get("feed_items", [])
	if candidates.is_empty():
		candidates = [String(sp.get("feed_item", "feed_grain"))]
	for raw in candidates:
		var item := String(raw)
		if item == "":
			continue
		var have := InventoryManager.get_count(item) if container_id == "bag" \
			else InventoryManager.count_in(container_id, item)
		if have >= need:
			return item
	return ""


func status_text(animal_id: String) -> String:
	var a := _find(animal_id)
	if a.is_empty():
		return "-"
	if int(a.get("pending", 0)) > 0:
		if bool(get_def(String(a.get("species", ""))).get("shearable", false)):
			return "毛长齐，可剪"
		return "待收取 %d" % int(a.get("pending", 0))
	var fed := int(a.get("last_fed_day", -1)) == TimeManager.day_index
	var watered := int(a.get("last_water_day", -1)) == TimeManager.day_index
	if fed and watered:
		return "今天已喂已饮"
	if fed:
		return "已喂，待饮水"
	if watered:
		return "待喂"
	if int(a.get("happiness", 0)) < produce_floor:
		return "饥饿，停产"
	if int(a.get("water", 100)) < 40:
		return "口渴，停产"
	return "待喂待饮"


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


## 兼容旧调用：公开查找接口；内部新代码用 _find()。
func find(animal_id: String) -> Dictionary:
	return _find(animal_id)


func _find(animal_id: String) -> Dictionary:
	for a in animals:
		if String((a as Dictionary).get("id", "")) == animal_id:
			return a
	return {}


func _on_day_started(day_index: int) -> void:
	_sync_groups()
	for raw in animals:
		var a: Dictionary = raw
		var sp := get_def(String(a.get("species", "")))
		var br: Dictionary = sp.get("breeding", {})
		if not bool(a.get("adult", true)) \
				and day_index - int(a.get("born_day", day_index)) >= maxi(int(br.get("mature_days", 1)), 1):
			a["adult"] = true
		var last_water := int(a.get("last_water_day", day_index))
		var missed_water := maxi(day_index - last_water - 1, 0)
		if missed_water > 0:
			a["water"] = maxi(0, int(a.get("water", 100)) - mini(missed_water, 4) * thirst_loss)
			a["happiness"] = maxi(0, int(a.get("happiness", happiness_start)) - mini(missed_water, 4) * thirst_happiness_loss)
		a["cleanliness"] = maxi(0, int(a.get("cleanliness", cleanliness_start)) - cleanliness_loss)
		if bool(a.get("adult", true)):
			a["manure_pending"] = mini(manure_cap,
				int(a.get("manure_pending", 0)) + manure_per_day)
		var last_fed := int(a.get("last_fed_day", -999))
		var missed := maxi(day_index - last_fed - 1, 0)
		if missed > 0:
			a["happiness"] = maxi(0, int(a.get("happiness", happiness_start)) - mini(missed, 5) * missed_loss)
		var happy := int(a.get("happiness", 0))
		var produce_item := String(sp.get("produce_item", ""))
		if produce_item == "" or not bool(a.get("adult", true)):
			continue
		var cycle := maxi(1, int(sp.get("produce_days", 1)))
		if cycle > 1:
			var last_prod := int(a.get("last_produce_day", int(a.get("born_day", 0)) - cycle))
			if day_index - last_prod < cycle:
				continue
		if last_fed == day_index - 1 and last_water >= day_index - 1 \
				and int(a.get("cleanliness", cleanliness_start)) >= cleanliness_produce_floor \
				and happy >= produce_floor:
			var range_in: Array = sp.get("produce_amount", [1, 1])
			var lo := int(range_in[0])
			var hi := int(range_in[1])
			var base := randi_range(lo, hi)
			var factor := 0.6 + 0.4 * float(happy) * 0.01
			a["pending"] = int(a.get("pending", 0)) + maxi(1, int(round(float(base) * factor)))
			a["last_produce_day"] = day_index
	_resolve_births(day_index)
	if not animals.is_empty() or not groups.is_empty():
		animals_changed.emit()


func serialize() -> Dictionary:
	var arr: Array = []
	for a in animals:
		arr.append((a as Dictionary).duplicate(true))
	var gs: Array = []
	for g in groups:
		gs.append((g as Dictionary).duplicate(true))
	return {"version": 2, "next_id": next_id, "next_group_id": next_group_id,
		"animals": arr, "groups": gs}


func deserialize(d: Dictionary) -> void:
	animals.clear()
	groups.clear()
	next_id = maxi(int(d.get("next_id", 1)), 1)
	next_group_id = maxi(int(d.get("next_group_id", 1)), 1)
	var arr: Array = d.get("animals", [])
	for e in arr:
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var a: Dictionary = (e as Dictionary).duplicate(true)
		if String(a.get("id", "")) == "" or get_def(String(a.get("species", ""))).is_empty():
			continue
		a["happiness"] = clampi(int(a.get("happiness", happiness_start)), 0, 100)
		a["pending"] = maxi(int(a.get("pending", 0)), 0)
		a["adult"] = bool(a.get("adult", true))
		a["last_water_day"] = int(a.get("last_water_day", TimeManager.day_index))
		a["water"] = clampi(int(a.get("water", 100)), 0, 100)
		a["cleanliness"] = clampi(int(a.get("cleanliness", cleanliness_start)), 0, 100)
		a["manure_pending"] = clampi(int(a.get("manure_pending", 0)), 0, manure_cap)
		animals.append(a)
	var gs: Array = d.get("groups", [])
	for e in gs:
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var g: Dictionary = (e as Dictionary).duplicate(true)
		if String(g.get("id", "")) == "" or get_def(String(g.get("species", ""))).is_empty():
			continue
		g["animal_ids"] = (g.get("animal_ids", []) as Array).duplicate()
		g["pregnant"] = bool(g.get("pregnant", false))
		g["due_day"] = int(g.get("due_day", -1))
		g["last_birth_day"] = int(g.get("last_birth_day", -999))
		groups.append(g)
		next_group_id = maxi(next_group_id, int(String(g.get("id", "0")).replace("group_", "")) + 1)
	_sync_groups()
	animals_changed.emit()
