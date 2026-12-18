extends Node
## WineryManager —— v1.49.0 压榨与发酵
##
## 设计取舍：
## - 压榨是「分钟级」的：一次 2 小时，按 TimeManager 累计分钟结算，睡觉快进也照算。
## - 发酵是「天级」的：7 天一轮，每天 06:00 结算罐温，>26℃ 连着两天出醋味，<14℃ 停滞 +3 天。
## - 罐温 = 天气基准温 + 季节偏移 − 加冰；加冰按罐按天收费（30 金降 3℃）。
## - 原酒继承果汁那一批的成色；醋味则一律按 common 出葡萄醋，没有弥补手段。

signal winery_changed

const DEF_PATH := "res://data/winery.json"

var cfg: Dictionary = {}
## 压榨中：{} 或 {item, grade, count, start, minutes}
var press: Dictionary = {}
## 发酵罐：固定 3 个槽，空槽是 {}
## 橡木桶：固定 2 个，空桶是 {}；v1.50.0 陈酿与装瓶
var barrels: Array = []
## 装瓶累计（面板与统计用）
var bottled_total: int = 0
## 测试与截图验收用的固定罐外温（NAN = 跟随真实天气）
var temp_override: float = NAN
var tanks: Array = []


func _ready() -> void:
	_load()
	_ensure_tanks()
	_ensure_barrels()
	if TimeManager != null:
		if not TimeManager.minute_advanced.is_connected(_on_minute):
			TimeManager.minute_advanced.connect(_on_minute)
		if not TimeManager.day_started.is_connected(_on_day):
			TimeManager.day_started.connect(_on_day)


func _load() -> void:
	cfg = {}
	var f := FileAccess.open(DEF_PATH, FileAccess.READ)
	if f == null:
		push_error("[winery] 定义缺失：%s" % DEF_PATH)
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_error("[winery] 定义解析失败")
		return
	cfg = data


func _ensure_tanks() -> void:
	var n := int(_ferment().get("tanks", 3))
	while tanks.size() < n:
		tanks.append({})
	while tanks.size() > n:
		tanks.pop_back()


func _press() -> Dictionary:
	return cfg.get("press", {})


func _ferment() -> Dictionary:
	return cfg.get("ferment", {})


func building_cost() -> Dictionary:
	return (cfg.get("building", {}) as Dictionary).get("cost", {})


func tank_count() -> int:
	return int(_ferment().get("tanks", 3))


func reset_new_game() -> void:
	press = {}
	tanks.clear()
	_ensure_tanks()
	barrels.clear()
	_ensure_barrels()
	bottled_total = 0
	winery_changed.emit()


# ---------------------------------------------------------------- 温度
## 罐外温度：天气基准温 + 季节偏移（雨再降 1℃）
func ambient_temp() -> float:
	if not is_nan(temp_override):
		return temp_override
	var base := float(WeatherManager.base_temp) if WeatherManager != null else 14.0
	var table: Dictionary = cfg.get("season_temp", {})
	base += float(table.get(str(TimeManager.season), 0.0))
	if WeatherManager != null and WeatherManager.is_raining():
		base -= 1.0
	return base


## 某个罐里的实际温度（算上加冰）
func tank_temp(i: int) -> float:
	var t := ambient_temp()
	var tank: Dictionary = tanks[i] if i >= 0 and i < tanks.size() else {}
	if int(tank.get("ice_day", -1)) == TimeManager.day_index:
		t -= float(_ferment().get("ice_drop", 3.0))
	return t


# ---------------------------------------------------------------- 压榨
func press_busy() -> bool:
	return not press.is_empty()


func press_progress() -> float:
	if press.is_empty():
		return 0.0
	var need := maxi(1, int(press.get("minutes", 120)))
	var passed := TimeManager.get_world_minutes_total() - int(press.get("start", 0))
	return clampf(float(passed) / float(need), 0.0, 1.0)


## bag / warehouse 里所有可压榨的葡萄批次：按 item + 成色归并
func press_candidates() -> Array:
	var out: Array = []
	var seen: Dictionary = {}
	for cid in ["bag", "warehouse"]:
		for gid in ["grape_white_early", "grape_red_late", "grape_ice"]:
			for raw in InventoryManager.batches_in(cid, gid):
				var b: Dictionary = raw
				var grade := String(b.get("quality", InventoryManager.UNKNOWN))
				var key := "%s|%s" % [gid, grade]
				if seen.has(key):
					continue
				var total := 0
				for cid2 in ["bag", "warehouse"]:
					for raw2 in InventoryManager.batches_in(cid2, gid):
						if String((raw2 as Dictionary).get("quality", "")) == grade:
							total += int((raw2 as Dictionary).get("count", 0))
				seen[key] = true
				out.append({"item": gid, "grade": grade, "count": total})
	return out


## 背包/仓库里现有果汁的成色清单（去重，供面板和截图脚本用）
func juice_grades() -> Array:
	var out: Array = []
	var juice := String(_press().get("juice_item", "grape_juice"))
	for cid in ["bag", "warehouse"]:
		for raw in InventoryManager.batches_in(cid, juice):
			var g := String((raw as Dictionary).get("quality", ""))
			if g != "" and not out.has(g):
				out.append(g)
	return out


## 从 bag → warehouse 顺序凑够 n 个同成色的葡萄
func _take_grapes(item_id: String, grade: String, n: int) -> int:
	var left := n
	# 每轮重新取批次快照：remove 会改切片数组，边遍历边删会跳批
	while left > 0:
		var picked := false
		for cid in ["bag", "warehouse"]:
			if left <= 0:
				break
			for raw in InventoryManager.batches_in(cid, item_id):
				var b: Dictionary = raw
				if String(b.get("quality", "")) != grade:
					continue
				var bid := String(b.get("batch_id", ""))
				if bid == "":
					continue
				var take := mini(left, int(b.get("count", 0)))
				var got := InventoryManager.remove_batch_from(cid, item_id, bid, take)
				if got > 0:
					left -= got
					picked = true
				break
		if not picked:
			break
	return n - left


func start_press(item_id: String, grade: String) -> Dictionary:
	if press_busy():
		return {"ok": false, "message": "压榨机还占着，等这一批出汁"}
	var need := int(_press().get("grapes", 10))
	var have := 0
	for cid in ["bag", "warehouse"]:
		for raw in InventoryManager.batches_in(cid, item_id):
			if String((raw as Dictionary).get("quality", "")) == grade:
				have += int((raw as Dictionary).get("count", 0))
	if have < need:
		return {"ok": false, "message": "同成色的葡萄不够，要 %d 串（现有 %d）" % [need, have]}
	var mode := _grape_mode(item_id, grade)
	var got := _take_grapes(item_id, grade, need)
	press = {
		"item": item_id,
		"grade": grade,
		"mode": mode,
		"count": got,
		"start": TimeManager.get_world_minutes_total(),
		"minutes": int(_press().get("minutes", 120)),
	}
	winery_changed.emit()
	return {"ok": true, "message": "上机压榨：%d 串，约 2 小时出汁" % got}


func _on_minute(_total: int) -> void:
	if press.is_empty():
		return
	if press_progress() < 1.0:
		return
	_finish_press()


func _finish_press() -> void:
	var grade := String(press.get("grade", "common"))
	var table: Dictionary = _press().get("yield_by_grade", {})
	var rate := float(table.get(grade, 0.7)) if typeof(table) == TYPE_DICTIONARY else 0.7
	var juice := maxi(1, int(round(float(press.get("count", 10)) * rate)))
	var item := String(_press().get("juice_item", "grape_juice"))
	var attrs := {"grape": String(press.get("item", "")), "mode": String(press.get("mode", ""))}
	var added := InventoryManager.add_batch_to("bag", item, juice,
		TimeManager.get_world_minutes_total(), "winery", grade, false, 1.0, attrs)
	if added < juice:
		InventoryManager.add_to("warehouse", item, juice - added)
	press = {}
	winery_changed.emit()


# ---------------------------------------------------------------- 发酵
func tank_state(i: int) -> Dictionary:
	if i < 0 or i >= tanks.size():
		return {}
	return tanks[i]


func tank_days_left(i: int) -> int:
	var t := tank_state(i)
	if t.is_empty():
		return 0
	var need := int(t.get("need_days", int(_ferment().get("days", 7))))
	var passed := TimeManager.day_index - int(t.get("start", 0))
	return maxi(0, need - passed)


func tank_ready(i: int) -> bool:
	var t := tank_state(i)
	return not t.is_empty() and tank_days_left(i) <= 0


## 把背包里 1 桶果汁放进罐子；果汁的成色就是这罐酒的成色
func tank_put(i: int, grade: String) -> Dictionary:
	if i < 0 or i >= tanks.size():
		return {"ok": false, "message": "没有这个罐"}
	if not (tanks[i] as Dictionary).is_empty():
		return {"ok": false, "message": "这个罐还占着"}
	var juice := String(_press().get("juice_item", "grape_juice"))
	var left := 1
	for cid in ["bag", "warehouse"]:
		if left <= 0:
			break
		for raw in InventoryManager.batches_in(cid, juice):
			if left <= 0:
				break
			var b: Dictionary = raw
			if String(b.get("quality", "")) != grade:
				continue
			var got := InventoryManager.remove_batch_from(cid, juice, String(b.get("batch_id", "")), 1)
			left -= got
	if left > 0:
		return {"ok": false, "message": "背包里没有%s的果汁" % InventoryManager.quality_display(grade)}
	tanks[i] = {
		"grade": grade,
		"start": TimeManager.day_index,
		"need_days": int(_ferment().get("days", 7)),
		"hot_days": 0,
		"defect": "",
		"ice_day": -1,
		"stalled": false,
		"grape": _juice_grape(juice, grade),
		"mode": _juice_mode(juice, grade),
	}
	winery_changed.emit()
	return {"ok": true, "message": "装罐：%s，%d 天后可出酒" % [
		InventoryManager.quality_display(grade), int(_ferment().get("days", 7))]}


func tank_ice(i: int) -> Dictionary:
	var t := tank_state(i)
	if t.is_empty():
		return {"ok": false, "message": "这个罐是空的"}
	if int(t.get("ice_day", -1)) == TimeManager.day_index:
		return {"ok": false, "message": "今天已经加过冰了"}
	var gold := int(_ferment().get("ice_gold", 30))
	if not EconomyManager.can_afford(gold):
		return {"ok": false, "message": "加冰要 %d 金，钱不够" % gold}
	EconomyManager.spend(gold, "winery_ice")
	var tt: Dictionary = tanks[i]
	tt["ice_day"] = TimeManager.day_index
	tanks[i] = tt
	winery_changed.emit()
	return {"ok": true, "message": "加了冰，今天罐温降 %d℃" % int(_ferment().get("ice_drop", 3.0))}


func tank_take(i: int) -> Dictionary:
	if not tank_ready(i):
		return {"ok": false, "message": "还没发酵好（还 %d 天）" % tank_days_left(i)}
	var t: Dictionary = tanks[i]
	var grade := String(t.get("grade", "common"))
	var defect := String(t.get("defect", ""))
	var item := String(_ferment().get("wine_item", "wine_base"))
	if defect == "vinegar":
		item = String(_ferment().get("vinegar_item", "grape_vinegar"))
		grade = "common"
	var attrs := {"grape": String(t.get("grape", "")), "mode": String(t.get("mode", ""))}
	var added := InventoryManager.add_batch_to("bag", item, 1,
		TimeManager.get_world_minutes_total(), "winery", grade, false, 1.0, attrs)
	if added < 1:
		InventoryManager.add_to("warehouse", item, 1)
	tanks[i] = {}
	winery_changed.emit()
	var nm := "葡萄醋" if defect == "vinegar" else "原酒"
	return {"ok": true, "item": item, "grade": grade,
		"message": "取出%s（%s）" % [nm, InventoryManager.quality_display(grade)]}


## 每天 06:00：结算罐温、酸败、停滞
func _on_day(_day: int) -> void:
	var f := _ferment()
	var hot_temp := float(f.get("hot_temp", 26.0))
	var hot_days_need := int(f.get("hot_days", 2))
	var stall_temp := float(f.get("stall_temp", 14.0))
	var changed := false
	for i in tanks.size():
		var t: Dictionary = tanks[i]
		if t.is_empty():
			continue
		var temp := tank_temp(i)
		if temp > hot_temp:
			t["hot_days"] = int(t.get("hot_days", 0)) + 1
			if int(t["hot_days"]) >= hot_days_need and String(t.get("defect", "")) == "":
				t["defect"] = "vinegar"
				changed = true
		else:
			t["hot_days"] = 0
		# 冷天停滞只加一次，不叠加
		if temp < stall_temp and not bool(t.get("stalled", false)):
			t["stalled"] = true
			t["need_days"] = int(t.get("need_days", int(f.get("days", 7)))) + int(f.get("stall_extra_days", 3))
			changed = true
		tanks[i] = t
	if changed:
		winery_changed.emit()


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	var tk: Array = []
	for raw in tanks:
		tk.append((raw as Dictionary).duplicate(true))
	return {"version": 2, "press": press.duplicate(true), "tanks": tk,
		"barrels": _barrels_snapshot(), "bottled_total": bottled_total}


func deserialize(d: Dictionary) -> void:
	press = (d.get("press", {}) as Dictionary).duplicate(true) if typeof(d.get("press", {})) == TYPE_DICTIONARY else {}
	tanks.clear()
	var tk: Variant = d.get("tanks", [])
	if typeof(tk) == TYPE_ARRAY:
		for raw in (tk as Array):
			if typeof(raw) == TYPE_DICTIONARY:
				tanks.append((raw as Dictionary).duplicate(true))
			else:
				tanks.append({})
	_ensure_tanks()
	barrels.clear()
	var bk: Variant = d.get("barrels", [])
	if typeof(bk) == TYPE_ARRAY:
		for raw in (bk as Array):
			if typeof(raw) == TYPE_DICTIONARY:
				barrels.append((raw as Dictionary).duplicate(true))
			else:
				barrels.append({})
	_ensure_barrels()
	bottled_total = int(d.get("bottled_total", 0))

# ---------------------------------------------------------------- 酒窖（v1.50.0 陈酿与装瓶）
func _barrel_cfg() -> Dictionary:
	return cfg.get("barrels", {})


func _bottling_cfg() -> Dictionary:
	return cfg.get("bottling", {})


func _styles() -> Dictionary:
	return cfg.get("styles", {})


func _ensure_barrels() -> void:
	var n := int(_barrel_cfg().get("count", 2))
	while barrels.size() < n:
		barrels.append({})
	while barrels.size() > n:
		barrels.pop_back()


func barrel_count() -> int:
	return int(_barrel_cfg().get("count", 2))


func barrel_state(i: int) -> Dictionary:
	if i < 0 or i >= barrels.size():
		return {}
	return barrels[i]


func barrel_days(i: int) -> int:
	var b := barrel_state(i)
	if b.is_empty():
		return 0
	return maxi(0, TimeManager.day_index - int(b.get("start", 0)))


func barrel_new(i: int) -> bool:
	return String(barrel_state(i).get("barrel", "")) == "new"


func barrel_over_days() -> int:
	return int(_barrel_cfg().get("over_days", 42))


func barrel_ready(i: int) -> bool:
	var b := barrel_state(i)
	if b.is_empty():
		return false
	return barrel_days(i) >= int(_style_def(_style_id_for(b, barrel_days(i))).get("min_days", 28))


func barrel_over(i: int) -> bool:
	return not barrel_state(i).is_empty() and barrel_days(i) > barrel_over_days()


func _style_id_for(b: Dictionary, days: int) -> String:
	var grape := String(b.get("grape", ""))
	var mode := String(b.get("mode", ""))
	var new_barrel := String(b.get("barrel", "old")) == "new"
	if grape == "honey":
		return "mead_honey"
	if grape == "grape_ice":
		return "wine_ice"
	if mode == "early" and grape == "grape_red_late":
		return "wine_rose"
	if grape == "grape_red_late":
		var reserve: Dictionary = _styles().get("wine_red_reserve", {})
		if new_barrel and days >= int(reserve.get("min_days", 42)):
			return "wine_red_reserve"
		return "wine_red_village"
	return "wine_white_village"


## 这个桶按当前天数会出哪款酒
func barrel_style_id(i: int) -> String:
	var b := barrel_state(i)
	if b.is_empty():
		return ""
	return _style_id_for(b, barrel_days(i))


func _style_def(style_id: String) -> Dictionary:
	return _styles().get(style_id, {})


func style_name(style_id: String) -> String:
	return String(_style_def(style_id).get("name", style_id))


func style_ids() -> Array:
	return _styles().keys()


## 桶内成色算完之后的结果（新桶 +1 档、过桶 -1 档）
func barrel_quality(i: int) -> String:
	var b := barrel_state(i)
	if b.is_empty():
		return InventoryManager.UNKNOWN
	var rank := InventoryManager.quality_rank(String(b.get("grade", "common")))
	if String(b.get("barrel", "old")) == "new":
		rank += 1
	if barrel_over(i):
		rank -= 1
	rank = clampi(rank, 1, InventoryManager.quality_tier_count() - 1)
	return InventoryManager.quality_id_at(rank)


## 把背包/仓库里的原酒（或蜜醪）放进桶；use_new = 用新桶（一次性 +1 档）
func put_barrel(i: int, use_new: bool) -> Dictionary:
	if i < 0 or i >= barrels.size():
		return {"ok": false, "message": "没有这个桶"}
	if not (barrels[i] as Dictionary).is_empty():
		return {"ok": false, "message": "这个桶还占着"}
	var src := ""
	var bid := ""
	var item_id := ""
	var grade := ""
	# 优先原酒，其次蜜醪
	for want in ["wine_base", "mead_base"]:
		for cid in ["bag", "warehouse"]:
			for raw in InventoryManager.batches_in(cid, want):
				var b: Dictionary = raw
				src = cid
				item_id = want
				bid = String(b.get("batch_id", ""))
				grade = String(b.get("quality", "common"))
				break
			if src != "":
				break
		if src != "":
			break
	if src == "":
		return {"ok": false, "message": "没有可入桶的原酒或蜜醪"}
	var attrs := InventoryManager.batch_attributes(src, item_id, bid)
	if String(attrs.get("grape", "")) == "" and item_id == "mead_base":
		attrs["grape"] = "honey"
	var got := InventoryManager.remove_batch_from(src, item_id, bid, 1)
	if got <= 0:
		return {"ok": false, "message": "取酒失败"}
	barrels[i] = {
		"grape": String(attrs.get("grape", "")),
		"mode": String(attrs.get("mode", "")),
		"grade": grade if grade != "" else "common",
		"barrel": "new" if use_new else "old",
		"start": TimeManager.day_index,
		"last_taste": -99,
		"source_item": item_id,
	}
	winery_changed.emit()
	return {"ok": true, "message": "入桶：%s，%s桶" % [
		InventoryManager.quality_display(grade), "新" if use_new else "旧"]}


func _quality_of_batch(cid: String, item_id: String, bid: String) -> String:
	for raw in InventoryManager.batches_in(cid, item_id):
		if String((raw as Dictionary).get("batch_id", "")) == bid:
			return String((raw as Dictionary).get("quality", ""))
	return ""


## 尝一口：每 7 天一次，返回风味描述，不消耗
func taste(i: int) -> Dictionary:
	var b := barrel_state(i)
	if b.is_empty():
		return {"ok": false, "message": "这个桶是空的"}
	var days := barrel_days(i)
	var last := int(b.get("last_taste", -99))
	var every := int(_barrel_cfg().get("taste_every", 7))
	if days - last < every:
		return {"ok": false, "message": "刚尝过，过几天再来（每 %d 天一次）" % every}
	var bb: Dictionary = barrels[i]
	bb["last_taste"] = days
	barrels[i] = bb
	var style_id := barrel_style_id(i)
	var line := ""
	if barrel_over(i):
		line = "木头味压过了果味，这桶已经过桶了，再放只会更糟。"
	elif days < int(_style_def(style_id).get("min_days", 28)):
		line = "还生，果味冲、单宁涩，得再等等。"
	else:
		line = "顺口了，%s的样子出来了。" % style_name(style_id)
	winery_changed.emit()
	return {"ok": true, "message": line, "days": days, "style": style_id}


## 买一打空瓶（12 个），按瓶价 × 12 扣钱
func buy_bottles() -> Dictionary:
	var bc := _bottling_cfg()
	var n := int(bc.get("bottles_per_batch", 12))
	var unit := int(bc.get("bottle_gold", 6))
	var cost := unit * n
	if not EconomyManager.can_afford(cost):
		return {"ok": false, "message": "买 %d 个空瓶要 %d 金，钱不够" % [n, cost]}
	EconomyManager.spend(cost, "winery_bottles")
	var item := String(bc.get("bottle_item", "wine_bottle"))
	var added := InventoryManager.add_batch_to("bag", item, n, TimeManager.get_world_minutes_total(), "shop", InventoryManager.UNKNOWN)
	if added < n:
		InventoryManager.add_to("warehouse", item, n - added)
	winery_changed.emit()
	return {"ok": true, "message": "买了 %d 个空瓶" % n}


func bottle_count() -> int:
	var item := String(_bottling_cfg().get("bottle_item", "wine_bottle"))
	return InventoryManager.count_in("bag", item) + InventoryManager.count_in("warehouse", item)


## 装瓶：一桶 → 12 瓶；消耗空瓶；成品酒按当前天数判定的酒款出
func bottle(i: int) -> Dictionary:
	if not barrel_ready(i):
		var need := 0
		var sid := barrel_style_id(i)
		if sid != "":
			need = int(_style_def(sid).get("min_days", 28))
		return {"ok": false, "message": "还没到可装瓶的天数（要 %d 天，现在 %d 天）" % [need, barrel_days(i)]}
	var bc := _bottling_cfg()
	var per := int(bc.get("bottles_per_batch", 12))
	var bottle_item := String(bc.get("bottle_item", "wine_bottle"))
	var have := bottle_count()
	if have < per:
		return {"ok": false, "message": "空瓶不够，要 %d 个（现有 %d）" % [per, have]}
	var left := per
	for cid in ["bag", "warehouse"]:
		if left <= 0:
			break
		for raw in InventoryManager.batches_in(cid, bottle_item):
			if left <= 0:
				break
			var bid := String((raw as Dictionary).get("batch_id", ""))
			var take := mini(left, int((raw as Dictionary).get("count", 0)))
			var got := InventoryManager.remove_batch_from(cid, bottle_item, bid, take)
			if got > 0:
				left -= got
	if left > 0:
		return {"ok": false, "message": "空瓶扣减失败，稍后再试"}
	var style_id := barrel_style_id(i)
	var quality := barrel_quality(i)
	var item := style_id
	var now := TimeManager.get_world_minutes_total()
	var attrs := {"style": style_id, "barrel": String(barrel_state(i).get("barrel", "old")),
		"days": barrel_days(i), "over": barrel_over(i)}
	var added := InventoryManager.add_batch_to("bag", item, per, now, "winery", quality, false, 1.0, attrs)
	if added < per:
		InventoryManager.add_to("warehouse", item, per - added)
	barrels[i] = {}
	bottled_total += per
	winery_changed.emit()
	return {"ok": true, "item": item, "quality": quality, "count": per,
		"message": "装瓶 %d 瓶%s（%s）" % [per, style_name(style_id), InventoryManager.quality_display(quality)]}


## 瓶陈评价：young 未到适饮 / ready 适饮 / past 过窗口
func bottle_appraisal(item_id: String, batch: Dictionary) -> Dictionary:
	var sid := item_id
	var def: Dictionary = _style_def(sid)
	var ready := int(def.get("ready", 14))
	var win: Array = def.get("window", [ready, ready * 4])
	var end := int(win[1]) if win.size() > 1 else ready * 4
	var created := int(batch.get("created", TimeManager.get_world_minutes_total()))
	var days := maxi(0, (TimeManager.get_world_minutes_total() - created) / 1440)
	var stage := "young"
	var factor := 0.7
	if days >= ready and days <= end:
		stage = "ready"
		factor = 1.0
	elif days > end:
		stage = "past"
		factor = 0.8
	return {"days": days, "stage": stage, "factor": factor, "ready": ready, "end": end,
		"style": sid, "name": String(def.get("name", sid))}


func bottle_stage_text(stage: String) -> String:
	match stage:
		"young": return "还没到适饮期"
		"ready": return "正适饮"
		"past": return "过了最佳窗口"
	return ""


# ---------------------------------------------------------------- 蜜酒（v1.50.0 联动最小件）
## 蜂蜜 ×12 → 1 桶蜜醪，可直接入桶
func brew_mead() -> Dictionary:
	var m: Dictionary = cfg.get("mead", {})
	var need := int(m.get("honey", 12))
	var have := InventoryManager.count_in("bag", "honey") + InventoryManager.count_in("warehouse", "honey")
	if have < need:
		return {"ok": false, "message": "蜂蜜不够，要 %d 份（现有 %d）" % [need, have]}
	var left := need
	for cid in ["bag", "warehouse"]:
		if left <= 0:
			break
		var got := InventoryManager.remove_from(cid, "honey", left)
		left -= got
	var item := String(m.get("item", "mead_base"))
	var added := InventoryManager.add_batch_to("bag", item, 1, TimeManager.get_world_minutes_total(),
		"winery", "fine", false, 1.0, {"grape": "honey", "mode": ""})
	if added < 1:
		InventoryManager.add_to("warehouse", item, 1)
	winery_changed.emit()
	return {"ok": true, "message": "拌好一桶蜜醪，可以进桶了"}


## 读这批葡萄的采收时机（早收 / 正常 / 晚收），没记就是空
func _grape_mode(item_id: String, grade: String) -> String:
	for cid in ["bag", "warehouse"]:
		for raw in InventoryManager.batches_in(cid, item_id):
			var b: Dictionary = raw
			if String(b.get("quality", "")) != grade:
				continue
			var a: Dictionary = InventoryManager.batch_attributes(cid, item_id, String(b.get("batch_id", "")))
			if String(a.get("mode", "")) != "":
				return String(a["mode"])
	return ""


func _barrels_snapshot() -> Array:
	var out: Array = []
	for raw in barrels:
		out.append((raw as Dictionary).duplicate(true))
	return out


## 果汁批次里记的品种/采收时机（v1.49 没记则按品种 id 兜底）
func _juice_grape(juice_item: String, grade: String) -> String:
	for cid in ["bag", "warehouse"]:
		for raw in InventoryManager.batches_in(cid, juice_item):
			var b: Dictionary = raw
			if String(b.get("quality", "")) != grade:
				continue
			var a: Dictionary = InventoryManager.batch_attributes(cid, juice_item, String(b.get("batch_id", "")))
			if String(a.get("grape", "")) != "":
				return String(a["grape"])
	return ""


func _juice_mode(juice_item: String, grade: String) -> String:
	for cid in ["bag", "warehouse"]:
		for raw in InventoryManager.batches_in(cid, juice_item):
			var b: Dictionary = raw
			if String(b.get("quality", "")) != grade:
				continue
			var a: Dictionary = InventoryManager.batch_attributes(cid, juice_item, String(b.get("batch_id", "")))
			if String(a.get("mode", "")) != "":
				return String(a["mode"])
	return ""
