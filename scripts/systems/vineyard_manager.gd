extends Node
## VineyardManager —— v1.47.0 葡萄园地基 / v1.48.0 园务管理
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
## "x,y" -> {action_id: year}；只记「这一季/这一年做过」，不记工时不记人
var care: Dictionary = {}
## 天气耦合的累计量：连雨天数、霜夜次数、上一次的季节
var stats: Dictionary = {"rain_streak": 0, "frost_nights": 0, "last_season": -1, "year": 0}

var _order: Array = []


func _ready() -> void:
	_load()
	if TimeManager != null and not TimeManager.day_started.is_connected(_on_day):
		TimeManager.day_started.connect(_on_day)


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
		"care": d.get("care", []),
		"care_rule": d.get("care_rule", {}),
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
	care.clear()
	stats = {"rain_streak": 0, "frost_nights": 0, "last_season": -1, "year": 0}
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


func care_actions() -> Array:
	return cfg.get("care", [])


func care_def(action: String) -> Dictionary:
	for raw in care_actions():
		if String((raw as Dictionary).get("id", "")) == action:
			return raw
	return {}


func care_rule() -> Dictionary:
	return cfg.get("care_rule", {})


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
		"year": int(stats.get("year", 0)),
		"grow_mult": 1.0,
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
	var need := _need_days(p)
	var passed := maxi(0, TimeManager.day_index - int(p.get("day", 0)))
	return clampf(float(passed) / float(need), 0.0, 1.0)


func days_to_ready(cell: Vector2i) -> int:
	var p := plant_at(cell)
	if p.is_empty():
		return 0
	var need := _need_days(p)
	return maxi(0, need - (TimeManager.day_index - int(p.get("day", 0))))


## 成熟天数 × 越冬系数（埋土 0.9 / 没埋 1.3）
func _need_days(p: Dictionary) -> int:
	var base := maxi(1, int(variety_def(String(p.get("id", ""))).get("grow_days", 1)))
	var mult := float(p.get("grow_mult", 1.0))
	return maxi(1, int(round(float(base) * mult)))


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




# ---------------------------------------------------------------- 园务（v1.48.0）
func _care_of(cell: Vector2i) -> Dictionary:
	var k := _key(cell)
	if not care.has(k):
		care[k] = {}
	return care[k]


## 这一株在当前「年」有没有做过这个动作。年 = 越冬时 +1，春季重置时切换。
func care_done(cell: Vector2i, action: String) -> bool:
	var c: Dictionary = care.get(_key(cell), {})
	return int(c.get(action, -1)) == plant_year(cell)


func plant_year(cell: Vector2i) -> int:
	return int(plant_at(cell).get("year", 0))


func care_available(cell: Vector2i, action: String) -> Dictionary:
	if not has_plant(cell):
		return {"ok": false, "reason": "这里没有葡萄"}
	var d := care_def(action)
	if d.is_empty():
		return {"ok": false, "reason": "没有这个动作"}
	if care_done(cell, action):
		return {"ok": false, "reason": "这一株今年已经做过了"}
	var season_ok := true
	var seasons: Array = d.get("season", [])
	if not seasons.is_empty():
		season_ok = false
		for sv in seasons:
			if int(sv) == TimeManager.season:
				season_ok = true
				break
	if not season_ok:
		return {"ok": false, "reason": "%s只在%s做" % [String(d.get("name", action)), _season_names(seasons)]}
	# 熏烟只在天冷（有霜）时才有意义；气温没到就不让点，免得白烧干草
	if action == "smoke":
		var t := float(care_rule().get("smoke_temp", 2.0))
		var temp := float(WeatherManager.base_temp) if WeatherManager != null else 12.0
		if temp > t:
			return {"ok": false, "reason": "今晚不冷（%.0f℃），熏烟没意义" % temp}
	var need_item := String(d.get("item", ""))
	var need_qty := int(d.get("qty", 0))
	if need_item != "" and need_qty > 0:
		var have := InventoryManager.count_in("bag", need_item) + InventoryManager.count_in("warehouse", need_item)
		if have < need_qty:
			return {"ok": false, "reason": "%s不够，要 %d 份" % [InventoryManager.item_name(need_item), need_qty]}
	var gold := int(d.get("gold", 0))
	if gold > 0 and not EconomyManager.can_afford(gold):
		return {"ok": false, "reason": "还差 %d 金" % (gold - EconomyManager.money)}
	return {"ok": true, "reason": ""}


func _season_names(seasons: Array) -> String:
	var names: Array = []
	for sv in seasons:
		match int(sv):
			0: names.append("春")
			1: names.append("夏")
			2: names.append("秋")
			3: names.append("冬")
			_: pass
	return "、".join(names) + "季"


func apply_care(cell: Vector2i, action: String) -> Dictionary:
	var chk := care_available(cell, action)
	if not bool(chk.get("ok", false)):
		return {"ok": false, "message": String(chk.get("reason", "做不了"))}
	var d := care_def(action)
	var need_item := String(d.get("item", ""))
	var left := int(d.get("qty", 0))
	if need_item != "" and left > 0:
		for cid in ["bag", "warehouse"]:
			if left <= 0:
				break
			var have := InventoryManager.count_in(cid, need_item)
			var take := mini(left, have)
			if take > 0:
				InventoryManager.remove_from(cid, need_item, take)
				left -= take
	var gold := int(d.get("gold", 0))
	if gold > 0:
		EconomyManager.spend(gold, "vineyard_care")
	var c := _care_of(cell)
	c[action] = plant_year(cell)
	care[_key(cell)] = c
	if action == "smoke":
		var p: Dictionary = plants[_key(cell)]
		p["smoked"] = TimeManager.day_index
		plants[_key(cell)] = p
	vineyard_changed.emit(_key(cell))
	return {"ok": true, "message": "%s完成" % String(d.get("name", action))}


## 本园一键照料：把这一季能做的动作全给每株做一遍（干草不够就跳过熏烟/埋土）
func apply_care_all(pid: String) -> Dictionary:
	var p: Dictionary = LandService.parcel(pid)
	if p.is_empty():
		return {"ok": false, "done": 0, "message": "没有这块地"}
	var rect: Rect2i = p.get("rect", Rect2i())
	var done := 0
	var skipped := 0
	for k in plants.keys().duplicate():
		var c := _cell_of(String(k))
		if not rect.has_point(c):
			continue
		for raw in care_actions():
			var a := String((raw as Dictionary).get("id", ""))
			if a == "bury":
				continue
			if not bool(care_available(c, a).get("ok", false)):
				continue
			if bool(apply_care(c, a).get("ok", false)):
				done += 1
			else:
				skipped += 1
	var msg := "这一轮做了 %d 项园务" % done
	if skipped > 0:
		msg += "，%d 项没做成" % skipped
	return {"ok": done > 0, "done": done, "skipped": skipped, "message": msg}


## 天气耦合：连雨累计、霜夜计数、季节翻页（越冬决定来年萌芽）
func _on_day(_day: int) -> void:
	var raining := WeatherManager != null and WeatherManager.is_raining()
	stats["rain_streak"] = int(stats.get("rain_streak", 0)) + 1 if raining else 0
	var temp := float(WeatherManager.base_temp) if WeatherManager != null else 12.0
	if temp <= float(care_rule().get("smoke_temp", 2.0)):
		stats["frost_nights"] = int(stats.get("frost_nights", 0)) + 1
		for k in plants.keys():
			var p: Dictionary = plants[k]
			# 当天熏过烟就不算冻伤
			if int(p.get("smoked", -999)) == _day:
				continue
			p["frosted"] = true
			plants[k] = p
	var last := int(stats.get("last_season", -1))
	var now := TimeManager.season
	stats["last_season"] = now
	if last == 3 and now == 0:
		_winter_rollover()


## 入春：去年采过的株重新萌芽；埋过土的快三成，没埋的慢三成
func _winter_rollover() -> void:
	stats["year"] = int(stats.get("year", 0)) + 1
	var yr := int(stats.get("year", 0))
	var rule := care_rule()
	var buried_mult := float(rule.get("bury_grow_mult", 0.9))
	var open_mult := float(rule.get("no_bury_grow_mult", 1.3))
	for k in plants.keys():
		var p: Dictionary = plants[k]
		if int(p.get("harvests", 0)) <= 0:
			continue
		var c: Dictionary = care.get(String(k), {})
		var buried := int(c.get("bury", -1)) == int(p.get("year", 0))
		p["year"] = yr
		p["day"] = TimeManager.day_index
		p["last"] = TimeManager.day_index
		p["harvests"] = 0
		p["grow_mult"] = buried_mult if buried else open_mult
		p["frosted"] = false
		p.erase("smoked")
		plants[k] = p
		care[String(k)] = {}
	vineyard_changed.emit("")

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
	# 土壤养分：葡萄园地块目前还没接土壤子系统，有土壤数据才算，没有就 0
	parts["soil"] = _soil_bonus(cell)
	# 园务：修剪/疏果/除叶/熏烟，累计封顶 care_rule.score_cap
	var care_pts := 0
	for raw in care_actions():
		var a := String((raw as Dictionary).get("id", ""))
		if care_done(cell, a):
			care_pts += int((raw as Dictionary).get("score", 0))
	parts["care"] = mini(care_pts, int(care_rule().get("score_cap", 9)))
	# 霜冻：熬过霜夜的葡萄糖度更高
	parts["frost"] = int(care_rule().get("frost_sugar", 6)) if bool(p.get("frosted", false)) else 0
	# 连雨烂果：连着下了三天以上雨，收成打折
	var rot := 0
	if int(stats.get("rain_streak", 0)) > int(care_rule().get("rain_streak_rot", 3)):
		rot = int(care_rule().get("rot_score", -4))
	parts["rot"] = rot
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


## 葡萄园地块不在土壤网格里就是 0；将来接上土壤再按达标/+4、偏差>20%/-8 走
func _soil_bonus(cell: Vector2i) -> int:
	if SoilManager == null or not SoilManager.has_cell(cell):
		return 0
	var c = SoilManager.get_cell(cell)
	var def: Dictionary = variety_def(String(plant_at(cell).get("id", "")))
	if c == null:
		return 0
	var f := float(SoilManager.nutrient_factor(c, def))
	if f >= 0.95:
		return 4
	if f < 0.8:
		return -8
	return 0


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
	# 霜冻过的株糖高但掉产
	if bool(p.get("frosted", false)):
		amount = maxi(1, int(round(float(amount) * float(care_rule().get("frost_yield_mult", 0.9)))))
	var sc := score_breakdown(cell, mode)
	var grade := String(sc.get("grade", "common"))
	# v1.50.0：把采收时机写进批次属性，压榨/发酵/入桶要一路带着走
	var added := InventoryManager.add_batch_to("bag", item, amount,
		TimeManager.get_world_minutes_total(), "vineyard", grade, false, 1.0,
		{"grape": item, "mode": mode})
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
	var ca: Dictionary = {}
	for k in care.keys():
		ca[String(k)] = (care[k] as Dictionary).duplicate(true)
	return {"version": 2, "plants": pl, "trellis": tr, "care": ca, "stats": stats.duplicate(true)}


func deserialize(d: Dictionary) -> void:
	plants.clear()
	trellis.clear()
	care.clear()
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
	var ca: Variant = d.get("care", {})
	if typeof(ca) == TYPE_DICTIONARY:
		for k in (ca as Dictionary).keys():
			var v: Variant = (ca as Dictionary)[k]
			if typeof(v) == TYPE_DICTIONARY:
				care[String(k)] = (v as Dictionary).duplicate(true)
	var st: Variant = d.get("stats", {})
	if typeof(st) == TYPE_DICTIONARY:
		stats = {"rain_streak": 0, "frost_nights": 0, "last_season": -1, "year": 0}
		for k in ["rain_streak", "frost_nights", "last_season", "year"]:
			stats[k] = int((st as Dictionary).get(k, stats[k]))
	vineyard_changed.emit("")