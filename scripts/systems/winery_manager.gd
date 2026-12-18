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
## 测试与截图验收用的固定罐外温（NAN = 跟随真实天气）
var temp_override: float = NAN
var tanks: Array = []


func _ready() -> void:
	_load()
	_ensure_tanks()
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
	var got := _take_grapes(item_id, grade, need)
	press = {
		"item": item_id,
		"grade": grade,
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
	var added := InventoryManager.add_batch_to("bag", item, juice,
		TimeManager.get_world_minutes_total(), "winery", grade)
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
	var added := InventoryManager.add_batch_to("bag", item, 1,
		TimeManager.get_world_minutes_total(), "winery", grade)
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
	return {"version": 1, "press": press.duplicate(true), "tanks": tk}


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