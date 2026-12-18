extends Node
## VineyardManager —— v1.47.0 葡萄园地基
##
## 设计取舍：
## - 和果园一样不引入 tick：成熟度一律「今天第几天 - 栽下那天」现算，读档/跳时间都不漂。
## - 只认用途是 vineyard 且已拥有的地块；一株占一格。
## - 葡萄多一道「立架」：没架面的株能长能结，但成色封顶 fine，产量按 90% 算。
## - 成色评分沿用 KX-10 的五档（common/good/fine/prime/perfect），
##   由品种基准 + 架面 + 天气 + 采收时机 + 蜂箱授粉算出来，采收时写进批次 grade。

signal vineyard_changed(cell_key: String)

const DEF_PATH := "res://data/vineyard.json"

var defs: Dictionary = {}          # 品种 id -> 定义
var trellis: Dictionary = {}       # "x,y" -> true
var plants: Dictionary = {}        # "x,y" -> {id, day, last, harvests, trellis}
var cfg: Dictionary = {}

var _order: Array = []


func _ready() -> void:
	_load()


func _load() -> void:
	defs.clear()
	_order.clear()
	cfg = {}
	var f := FileAccess.open(DEF_PATH, FileAccess.READ)
	if f == null:
		push_error("[vineyard] 定义缺失：%s" % DEF_PATH)
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_error("[vineyard] 定义解析失败")
		return
	var d: Dictionary = data
	cfg = {
		"trellis": d.get("trellis", {}),
		"modes": d.get("harvest_modes", []),
		"grades": d.get("grades", []),
	}
	for raw in d.get("varieties", []):
		var v: Dictionary = raw
		var id := String(v.get("id", ""))
		if id == "" or defs.has(id):
			continue
		if int(v.get("grow_days", 0)) <= 0:
			push_error("[vineyard] %s 的 grow_days 必须为正" % id)
			continue
		defs[id] = v
		_order.append(id)


func reset_new_game() -> void:
	trellis.clear()
	plants.clear()
	vineyard_changed.emit("")


# ---------------------------------------------------------------- 定义
func variety_ids() -> Array:
	return _order.duplicate()


func variety_def(vid: String) -> Dictionary:
	return defs.get(vid, {})


func trellis_cfg() -> Dictionary:
	return cfg.get("trellis", {})


func harvest_modes() -> Array:
	return cfg.get("modes", [])


func produce_item(vid: String) -> String:
	return String(variety_def(vid).get("item", vid))


# ---------------------------------------------------------------- 查询
func _key(cell: Vector2i) -> String:
	return "%d,%d" % [cell.x, cell.y]


func _cell_of(key: String) -> Vector2i:
	var parts := key.split(",")
	if parts.size() != 2:
		return Vector2i(-1, -1)
	return Vector2i(int(parts[0]), int(parts[1]))


func has_plant(cell: Vector2i) -> bool:
	return plants.has(_key(cell))


func plant_at(cell: Vector2i) -> Dictionary:
	return plants.get(_key(cell), {})


func has_trellis(cell: Vector2i) -> bool:
	return trellis.has(_key(cell))


func all_plants() -> Dictionary:
	return plants


func count_in_parcel(pid: String) -> int:
	var p: Dictionary = LandService.parcel(pid)
	if p.is_empty():
		return 0
	var rect: Rect2i = p.get("rect", Rect2i())
	var n := 0
	for k in plants.keys():
		if rect.has_point(_cell_of(String(k))):
			n += 1
	return n


func parcel_allows_vineyard(cell: Vector2i) -> bool:
	var pid := LandService.parcel_at(cell)
	if pid == "":
		return false
	var p: Dictionary = LandService.parcel(pid)
	if p.is_empty() or not bool(p.get("owned", false)):
		return false
	return String(p.get("use", "")) == "vineyard"


func is_blocked(cell: Vector2i) -> bool:
	var fw = WorldManager.farm_world
	if fw != null and fw.has_method("object_kind_at"):
		if int(fw.call("object_kind_at", cell)) >= 0:
			return true
	for fp in BuildingManager.all_footprints():
		if (fp as Rect2i).has_point(cell):
			return true
	return false


# ---------------------------------------------------------------- 立架 / 栽苗
func build_trellis(cell: Vector2i) -> Dictionary:
	if not parcel_allows_vineyard(cell):
		return {"ok": false, "message": "这里不是你的葡萄园地块"}
	if has_trellis(cell):
		return {"ok": false, "message": "这一格已经有架面了"}
	if is_blocked(cell):
		return {"ok": false, "message": "这一格被树石或建筑占着，先清掉"}
	var t := trellis_cfg()
	var gold := int(t.get("gold", 60))
	var timber := int(t.get("timber", 2))
	if not EconomyManager.can_afford(gold):
		return {"ok": false, "message": "还差 %d 金" % (gold - EconomyManager.money)}
	if InventoryManager.count_in("bag", "timber") + InventoryManager.count_in("warehouse", "timber") < timber:
		return {"ok": false, "message": "木料不够，要 %d 份" % timber}
	EconomyManager.spend(gold, "vineyard_trellis")
	for cid in ["bag", "warehouse"]:
		var need := timber
		var have := InventoryManager.count_in(cid, "timber")
		var take := mini(need, have)
		if take > 0:
			InventoryManager.remove_from(cid, "timber", take)
			timber -= take
		if timber <= 0:
			break
	trellis[_key(cell)] = true
	if plants.has(_key(cell)):
		var p: Dictionary = plants[_key(cell)]
		p["trellis"] = true
		plants[_key(cell)] = p
	vineyard_changed.emit(_key(cell))
	return {"ok": true, "message": "搭好一副架面（木料 ×%d、%d 金）" % [int(t.get("timber", 2)), gold]}


func can_plant(cell: Vector2i, vid: String) -> Dictionary:
	var d := variety_def(vid)
	if d.is_empty():
		return {"ok": false, "reason": "没有这种葡萄"}
	if not parcel_allows_vineyard(cell):
		return {"ok": false, "reason": "这里不是你的葡萄园地块，先买下东岸 D 并保持葡萄园用途"}
	if is_blocked(cell):
		return {"ok": false, "reason": "这一格被树石或建筑占着，先清掉"}
	if has_plant(cell):
		return {"ok": false, "reason": "这一格已经有一株了"}
	var seasons: Array = d.get("season", [])
	if not seasons.is_empty():
		var ok := false
		for s in seasons:
			if int(s) == TimeManager.season:
				ok = true
				break
		if not ok:
			return {"ok": false, "reason": "%s不适合在%s季栽" % [String(d.get("name", vid)), TimeManager.get_season_name()]}
	var price := int(d.get("sapling_price", 0))
	if not EconomyManager.can_afford(price):
		return {"ok": false, "reason": "苗要 %d 金，钱不够" % price}
	return {"ok": true, "reason": ""}


func plant(cell: Vector2i, vid: String) -> Dictionary:
	var chk := can_plant(cell, vid)
	if not bool(chk.get("ok", false)):
		return {"ok": false, "message": String(chk.get("reason", "栽不下"))}
	var d := variety_def(vid)
	EconomyManager.spend(int(d.get("sapling_price", 0)), "vineyard_sapling")
	var with_trellis := has_trellis(cell)
	plants[_key(cell)] = {
		"id": vid,
		"day": TimeManager.day_index,
		"last": TimeManager.day_index,
		"harvests": 0,
		"trellis": with_trellis,
	}
	vineyard_changed.emit(_key(cell))
	var tail := "" if with_trellis else "（这格还没立架，成色会封顶 fine）"
	return {"ok": true, "message": "栽下一株%s%s" % [String(d.get("name", vid)), tail]}


func remove(cell: Vector2i) -> Dictionary:
	if not has_plant(cell):
		return {"ok": false, "message": "这里没有葡萄"}
	plants.erase(_key(cell))
	vineyard_changed.emit(_key(cell))
	return {"ok": true, "message": "拔掉了这一株（苗钱不退）"}


# ---------------------------------------------------------------- 生长
func growth(cell: Vector2i) -> float:
	var p := plant_at(cell)
	if p.is_empty():
		return 0.0
	var need := maxi(1, int(variety_def(String(p.get("id", ""))).get("grow_days", 1)))
	var passed := maxi(0, TimeManager.day_index - int(p.get("day", 0)))
	return clampf(float(passed) / float(need), 0.0, 1.0)


func days_to_ready(cell: Vector2i) -> int:
	var p := plant_at(cell)
	if p.is_empty():
		return 0
	var need := maxi(1, int(variety_def(String(p.get("id", ""))).get("grow_days", 1)))
	return maxi(0, need - (TimeManager.day_index - int(p.get("day", 0))))


func is_ready(cell: Vector2i) -> bool:
	if not has_plant(cell):
		return false
	if int(plant_at(cell).get("harvests", 0)) > 0:
		return false
	return days_to_ready(cell) <= 0


func stage_of(cell: Vector2i) -> String:
	if not has_plant(cell):
		return ""
	if not is_ready(cell):
		return "growing"
	return "ripe"


# ---------------------------------------------------------------- 成色评分
## 返回 {score, grade, parts}；parts 用于 UI 与测试逐项对照
func score_breakdown(cell: Vector2i, mode: String = "normal") -> Dictionary:
	var p := plant_at(cell)
	if p.is_empty():
		return {"score": 0, "grade": "UNKNOWN", "parts": {}}
	var d := variety_def(String(p.get("id", "")))
	var parts: Dictionary = {}
	parts["base"] = int(d.get("base_score", 58))
	# 架面
	var t := trellis_cfg()
	var has_t := bool(p.get("trellis", false)) or has_trellis(cell)
	parts["trellis"] = int(t.get("score_bonus", 6)) if has_t else 0
	# 天气：连雨天烂果、霜夜加糖
	if WeatherManager != null:
		parts["weather"] = -4 if WeatherManager.is_raining() else 2
	else:
		parts["weather"] = 0
	# 采收时机
	var mode_score := 0
	for raw in harvest_modes():
		var m: Dictionary = raw
		if String(m.get("id", "")) == mode:
			mode_score = int(m.get("score", 0))
			break
	parts["mode"] = mode_score
	# 蜂箱授粉（0..0.12 → 0..12 分）
	var bee := 0.0
	if BeekeepingManager != null:
		bee = BeekeepingManager.pollination_quality_bonus(cell)
	parts["bee"] = int(round(bee * 100.0))
	var total := 0
	for k in parts.keys():
		total += int(parts[k])
	total = clampi(total, 0, 100)
	var grade := _grade_of(total)
	var cap := String(t.get("cap_without", "fine"))
	if not has_t and _rank(grade) > _rank(cap):
		grade = cap
	return {"score": total, "grade": grade, "parts": parts}


func _rank(g: String) -> int:
	match g:
		"common": return 1
		"good": return 2
		"fine": return 3
		"prime": return 4
		"perfect": return 5
		_: return 0


func _grade_of(score: int) -> String:
	for raw in cfg.get("grades", []):
		var g: Dictionary = raw
		if score >= int(g.get("min", 0)):
			return String(g.get("id", "common"))
	return "common"


# ---------------------------------------------------------------- 采收
func harvest(cell: Vector2i, mode: String = "normal") -> Dictionary:
	if not has_plant(cell):
		return {"ok": false, "message": "这里没有葡萄"}
	if not is_ready(cell):
		return {"ok": false, "message": "还要 %d 天才能采" % days_to_ready(cell)}
	var p: Dictionary = plants[_key(cell)]
	var vid := String(p.get("id", ""))
	var d := variety_def(vid)
	var item := produce_item(vid)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(_key(cell)) + TimeManager.day_index * 131
	var lo := int((d.get("yield", [1, 1]) as Array)[0])
	var hi := int((d.get("yield", [1, 1]) as Array)[1])
	var amount := rng.randi_range(lo, maxi(lo, hi))
	var mult := 1.0
	for raw in harvest_modes():
		var m: Dictionary = raw
		if String(m.get("id", "")) == mode:
			mult = float(m.get("yield_mult", 1.0))
			break
	amount = maxi(1, int(round(float(amount) * mult)))
	if not (bool(p.get("trellis", false)) or has_trellis(cell)):
		amount = maxi(1, int(round(float(amount) * 0.9)))
	var sc := score_breakdown(cell, mode)
	var grade := String(sc.get("grade", "common"))
	var added := InventoryManager.add_batch_to("bag", item, amount,
		TimeManager.get_world_minutes_total(), "vineyard", grade)
	var overflow := amount - added
	if overflow > 0:
		InventoryManager.add_to("warehouse", item, overflow)
	p["harvests"] = int(p.get("harvests", 0)) + 1
	p["last"] = TimeManager.day_index
	plants[_key(cell)] = p
	vineyard_changed.emit(_key(cell))
	return {
		"ok": true,
		"item": item,
		"amount": amount,
		"grade": grade,
		"score": int(sc.get("score", 0)),
		"message": "采下 %s ×%d（%s，%d 分）" % [String(d.get("name", vid)), amount,
			InventoryManager.quality_display(grade), int(sc.get("score", 0))],
	}


func harvest_all(pid: String, mode: String = "normal") -> Dictionary:
	var p: Dictionary = LandService.parcel(pid)
	if p.is_empty():
		return {"ok": false, "total": 0}
	var rect: Rect2i = p.get("rect", Rect2i())
	var total := 0
	var gained: Dictionary = {}
	for k in plants.keys().duplicate():
		var c := _cell_of(String(k))
		if not rect.has_point(c) or not is_ready(c):
			continue
		var r := harvest(c, mode)
		if bool(r.get("ok", false)):
			total += int(r.get("amount", 0))
			var it := String(r.get("item", ""))
			gained[it] = int(gained.get(it, 0)) + int(r.get("amount", 0))
	return {"ok": total > 0, "total": total, "gained": gained}


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	var pl: Dictionary = {}
	for k in plants.keys():
		pl[String(k)] = (plants[k] as Dictionary).duplicate(true)
	var tr: Dictionary = {}
	for k in trellis.keys():
		tr[String(k)] = true
	return {"version": 1, "plants": pl, "trellis": tr}


func deserialize(d: Dictionary) -> void:
	plants.clear()
	trellis.clear()
	var pl: Variant = d.get("plants", {})
	if typeof(pl) == TYPE_DICTIONARY:
		for k in (pl as Dictionary).keys():
			var v: Variant = (pl as Dictionary)[k]
			if typeof(v) == TYPE_DICTIONARY:
				plants[String(k)] = (v as Dictionary).duplicate(true)
	var tr: Variant = d.get("trellis", {})
	if typeof(tr) == TYPE_DICTIONARY:
		for k in (tr as Dictionary).keys():
			trellis[String(k)] = true
	vineyard_changed.emit("")