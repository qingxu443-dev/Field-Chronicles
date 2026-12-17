extends Node
## OrchardManager —— 果园：果树与灌木的种植、生长、多轮采收
##
## 设计取舍：
## - 果园不引入 tick。成熟度一律按「今天第几天 - 种下那天」现算，
##   读档、跳时间、跳过一天都不会算错，也不会出现"离线一夜全烂在地里"。
## - 只认用途是 orchard 且已拥有的地块。买下东岸 B 之前一格都种不了。
## - 一株占一格。果树与灌木的区别只在 grow_days / regrow_days / yield，
##   不额外做树冠占位，先保证"种得下、看得见、收得到"。
## - 采完不清株：进 regrow 计时，到点自己再结果。想清掉走 remove()，不退苗钱。

signal orchard_changed

const PLANTS_PATH := "res://data/orchard.json"

var defs: Dictionary = {}        # plant_id -> 定义
var plants: Dictionary = {}      # "x,y" -> {id, day, last, harvests}

var _def_order: Array = []


func _ready() -> void:
	_load()


func _load() -> void:
	defs.clear()
	_def_order.clear()
	var f := FileAccess.open(PLANTS_PATH, FileAccess.READ)
	if f == null:
		push_error("[orchard] 植物定义缺失：%s" % PLANTS_PATH)
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_error("[orchard] 植物定义解析失败")
		return
	for raw in data.get("plants", []):
		var d: Dictionary = raw
		var id := String(d.get("id", ""))
		if id == "" or defs.has(id):
			continue
		if int(d.get("grow_days", 0)) <= 0:
			push_error("[orchard] %s 的 grow_days 必须为正" % id)
			continue
		defs[id] = d
		_def_order.append(id)


func reset_new_game() -> void:
	plants.clear()
	orchard_changed.emit("")


# ---------------------------------------------------------------- 查询
func plant_def(plant_id: String) -> Dictionary:
	return defs.get(plant_id, {})


func plant_ids() -> Array:
	return _def_order.duplicate()


func sapling_item(plant_id: String) -> String:
	return "sapling_%s" % plant_id


## 苗放在背包或仓库都算数：玩家从店里买完多半先扔仓库，不该逼他再手动搬一趟
func sapling_count(plant_id: String) -> int:
	var sap := sapling_item(plant_id)
	return InventoryManager.count_in("bag", sap) + InventoryManager.count_in("warehouse", sap)


func _take_sapling(plant_id: String) -> bool:
	var sap := sapling_item(plant_id)
	for cid in ["bag", "warehouse"]:
		if InventoryManager.count_in(cid, sap) > 0:
			InventoryManager.remove_from(cid, sap, 1)
			return true
	return false


func produce_item(plant_id: String) -> String:
	return "fruit_%s" % plant_id


func has_plant(cell: Vector2i) -> bool:
	return plants.has(_key(cell))


func plant_at(cell: Vector2i) -> Dictionary:
	return plants.get(_key(cell), {})


func all_plants() -> Dictionary:
	return plants


func count_in_parcel(parcel_id: String) -> int:
	var p: Dictionary = LandService.parcel(parcel_id)
	if p.is_empty():
		return 0
	var rect: Rect2i = p.get("rect", Rect2i())
	var n := 0
	for k in plants.keys():
		var c := _cell_of(String(k))
		if rect.has_point(c):
			n += 1
	return n


## 已结果的株数（给 UI 红点与面板标题用）
func ready_count() -> int:
	var n := 0
	for k in plants.keys():
		if is_ready(_cell_of(String(k))):
			n += 1
	return n


# ---------------------------------------------------------------- 种植
## 这块地能不能种果园：已拥有 + 用途是果园
func parcel_allows_orchard(cell: Vector2i) -> bool:
	var pid := LandService.parcel_at(cell)
	if pid == "":
		return false
	var p: Dictionary = LandService.parcel(pid)
	if p.is_empty() or not bool(p.get("owned", false)):
		return false
	return String(p.get("use", "")) == "orchard"


## 能不能在这格种下这棵
func can_plant(cell: Vector2i, plant_id: String) -> Dictionary:
	var d := plant_def(plant_id)
	if d.is_empty():
		return {"ok": false, "reason": "没有这种果树"}
	if is_blocked(cell):
		return {"ok": false, "reason": "这一格被树石或建筑占着，先清掉"}
	if not parcel_allows_orchard(cell):
		return {"ok": false, "reason": "这里不是果园地块，先把地买下并保持果园用途"}
	if has_plant(cell):
		return {"ok": false, "reason": "这一格已经有一株了"}
	# JSON 里的季号解析出来是 float，直接 has(int) 会判不中，必须逐个转 int 比
	var seasons: Array = d.get("season", [])
	if not seasons.is_empty():
		var season_ok := false
		for s in seasons:
			if int(s) == TimeManager.season:
				season_ok = true
				break
		if not season_ok:
			return {"ok": false, "reason": "%s不适合在%s季栽" % [String(d.get("name", plant_id)), TimeManager.get_season_name()]}
	var sap := sapling_item(plant_id)
	if sapling_count(plant_id) < 1:
		return {"ok": false, "reason": "没有%s了，去种子商店买" % InventoryManager.item_name(sap)}
	return {"ok": true, "reason": ""}


## 地块本身是否被占（树石/建筑）。果园不追求精细，只挡住明显不该种的地方。
## 树石是固定 seed 生成的，只能问地图那一侧"这格现在还有什么"。
func is_blocked(cell: Vector2i) -> bool:
	var fw = WorldManager.farm_world
	if fw != null and fw.has_method("object_kind_at"):
		if int(fw.call("object_kind_at", cell)) >= 0:
			return true
	for fp in BuildingManager.all_footprints():
		if (fp as Rect2i).has_point(cell):
			return true
	return false


func plant(cell: Vector2i, plant_id: String) -> Dictionary:
	var chk := can_plant(cell, plant_id)
	if not bool(chk.get("ok", false)):
		return {"ok": false, "message": String(chk.get("reason", "种不下"))}
	_take_sapling(plant_id)
	plants[_key(cell)] = {
		"id": plant_id,
		"day": TimeManager.day_index,
		"last": TimeManager.day_index,
		"harvests": 0,
	}
	orchard_changed.emit(_key(cell))
	return {"ok": true, "message": "种下一株%s" % String(plant_def(plant_id).get("name", plant_id))}


# ---------------------------------------------------------------- 生长
## 0..1：第一次结果的进度
func growth(cell: Vector2i) -> float:
	var p := plant_at(cell)
	if p.is_empty():
		return 0.0
	var d := plant_def(String(p.get("id", "")))
	var need := maxi(1, int(d.get("grow_days", 1)))
	var passed := maxi(0, TimeManager.day_index - int(p.get("day", 0)))
	return clampf(float(passed) / float(need), 0.0, 1.0)


## 距离下次能采还有几天（0 = 现在就能采）
func days_to_ready(cell: Vector2i) -> int:
	var p := plant_at(cell)
	if p.is_empty():
		return 0
	var g := growth(cell)
	if g < 1.0:
		var d0 := plant_def(String(p.get("id", "")))
		var need := maxi(1, int(d0.get("grow_days", 1)))
		return maxi(0, need - (TimeManager.day_index - int(p.get("day", 0))))
	var d := plant_def(String(p.get("id", "")))
	var regrow := maxi(0, int(d.get("regrow_days", 0)))
	if int(p.get("harvests", 0)) <= 0:
		return 0
	var passed := maxi(0, TimeManager.day_index - int(p.get("last", 0)))
	return maxi(0, regrow - passed)


func is_mature(cell: Vector2i) -> bool:
	return growth(cell) >= 1.0


func is_ready(cell: Vector2i) -> bool:
	if not has_plant(cell):
		return false
	return days_to_ready(cell) <= 0


func stage_of(cell: Vector2i) -> String:
	if not has_plant(cell):
		return ""
	if not is_mature(cell):
		return "young"
	if is_ready(cell):
		return "fruit"
	return "resting"


# ---------------------------------------------------------------- 采收
## 采一次：产出 yield 个果子进背包（满则进仓库），随后进入 regrow 计时。
## 不清株：果树采完还在，下批自己结果。
func harvest(cell: Vector2i) -> Dictionary:
	if not has_plant(cell):
		return {"ok": false, "message": "这里没有果树"}
	if not is_ready(cell):
		var left := days_to_ready(cell)
		return {"ok": false, "message": "还要 %d 天才能采" % left if left > 0 else "还没结果"}
	var p: Dictionary = plants[_key(cell)]
	var pid := String(p.get("id", ""))
	var d := plant_def(pid)
	var amount := maxi(1, int(d.get("yield", 1)))
	# 品质跟果实无关，这里只用品种与树龄做一点加成：老树多给一个
	if int(p.get("harvests", 0)) >= 3:
		amount += 1
	var item := produce_item(pid)
	# 蜂箱授粉（v1.42.0）：果园也要吃这份加成，成色按蜂群等级给 good/fine
	var bee_bonus := 0.0
	if BeekeepingManager != null:
		bee_bonus = BeekeepingManager.pollination_quality_bonus(cell)
	var grade := "UNKNOWN"
	if bee_bonus >= 0.10:
		grade = "fine"
	elif bee_bonus > 0.0:
		grade = "good"
	var added := 0
	if grade == "UNKNOWN":
		added = InventoryManager.add_item(item, amount)
	else:
		added = InventoryManager.add_batch_to("bag", item, amount,
			TimeManager.get_world_minutes_total(), "orchard", grade)
		if added <= 0:
			grade = "UNKNOWN"
			added = InventoryManager.add_item(item, amount)
	var overflow := amount - added
	if overflow > 0:
		InventoryManager.add_to("warehouse", item, overflow)
	# 第一次采到某种果子，和收作物一样去解锁用它的食谱（苹果派/梨挞/果汁…）
	KitchenManager.note_harvest(pid, added + maxi(0, overflow))
	p["last"] = TimeManager.day_index
	p["harvests"] = int(p.get("harvests", 0)) + 1
	plants[_key(cell)] = p
	orchard_changed.emit(_key(cell))
	return {"ok": true, "item": item, "amount": amount, "message": "采下 %s ×%d" % [String(d.get("name", pid)), amount]}


## 清株：树砍了苗钱不退，只在格子上留空
func remove(cell: Vector2i) -> Dictionary:
	if not has_plant(cell):
		return {"ok": false, "message": "这里没有果树"}
	plants.erase(_key(cell))
	orchard_changed.emit(_key(cell))
	return {"ok": true, "message": "清掉了这一株"}


## 采集这块果园里所有能采的，返回 {ok, total, gained}
func harvest_all(parcel_id: String) -> Dictionary:
	var p: Dictionary = LandService.parcel(parcel_id)
	if p.is_empty():
		return {"ok": false, "total": 0, "gained": {}}
	var rect: Rect2i = p.get("rect", Rect2i())
	var total := 0
	var gained: Dictionary = {}
	for k in plants.keys().duplicate():
		var c := _cell_of(String(k))
		if not rect.has_point(c):
			continue
		if not is_ready(c):
			continue
		var r := harvest(c)
		if bool(r.get("ok", false)):
			total += int(r.get("amount", 0))
			var it := String(r.get("item", ""))
			gained[it] = int(gained.get(it, 0)) + int(r.get("amount", 0))
	return {"ok": total > 0, "total": total, "gained": gained}


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	var out: Dictionary = {}
	for k in plants.keys():
		var p: Dictionary = plants[k]
		out[String(k)] = {
			"id": String(p.get("id", "")),
			"day": int(p.get("day", 0)),
			"last": int(p.get("last", 0)),
			"harvests": int(p.get("harvests", 0)),
		}
	return {"version": 1, "plants": out}


func deserialize(d: Dictionary) -> void:
	plants.clear()
	var raw: Variant = d.get("plants", {})
	if typeof(raw) != TYPE_DICTIONARY:
		raw = {}
	for k in (raw as Dictionary).keys():
		var p: Dictionary = (raw as Dictionary)[k]
		var pid := String(p.get("id", ""))
		if pid == "" or not defs.has(pid):
			# 植物定义被删掉的存档条目直接丢弃，别留一颗查不到名字的树
			continue
		plants[String(k)] = {
			"id": pid,
			"day": int(p.get("day", 0)),
			"last": int(p.get("last", TimeManager.day_index)),
			"harvests": int(p.get("harvests", 0)),
		}
	orchard_changed.emit("")


# ---------------------------------------------------------------- 内部
func _key(cell: Vector2i) -> String:
	return "%d,%d" % [cell.x, cell.y]


func _cell_of(key: String) -> Vector2i:
	var parts := key.split(",")
	if parts.size() != 2:
		return Vector2i(-1, -1)
	return Vector2i(int(parts[0]), int(parts[1]))