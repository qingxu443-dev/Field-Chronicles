extends Node
## SoilManager —— 农田逻辑网格：开垦状态、土壤类型、湿度、肥力、作物占位
## 所有坡度/湿度/肥力计算集中在这里，作物脚本不做逐帧模拟

signal cell_changed(cell: Vector2i)
signal farm_built

const SOILS_PATH := "res://data/soils.json"
const MWU_PER_WU := 1000
## 1 WU 对应一次标准水壶浇水输入量（与既有 water() 默认 0.45 湿度对齐）。
const MOISTURE_PER_WU := 0.45

var defs: Dictionary = {}          # id -> 定义
var cells: Dictionary = {}         # Vector2i -> SoilCell
var farm_rect: Rect2i = Rect2i(9, 10, 18, 11)
## 温室（D23）：建好之后这块地不受季节限制，夜间温度也有个下限
var greenhouse_rect: Rect2i = Rect2i()
var greenhouse_temp_floor: float = 12.0


func in_greenhouse(cell: Vector2i) -> bool:
	return greenhouse_rect.size.x > 0 and greenhouse_rect.has_point(cell)


func build_greenhouse(rect: Rect2i, temp_floor: float = 12.0) -> void:
	greenhouse_rect = rect
	greenhouse_temp_floor = temp_floor


class SoilCell:
	var cell: Vector2i
	var tilled: bool = false
	var soil_type: String = "loam"
	var moisture: float = 0.35
	var fertility: float = 1.0
	var crop_id: String = ""
	var growth: float = 0.0
	var planted_day: int = 0
	var last_crop: String = ""


func _ready() -> void:
	_load_defs()


func _load_defs() -> void:
	var f := FileAccess.open(SOILS_PATH, FileAccess.READ)
	if f == null:
		push_error("无法读取 soils.json")
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_ARRAY:
		push_error("soils.json 格式错误")
		return
	for entry in data:
		defs[String(entry["id"])] = entry


func build_farm(rect: Rect2i) -> void:
	farm_rect = rect
	cells.clear()
	for y in range(rect.position.y, rect.position.y + rect.size.y):
		for x in range(rect.position.x, rect.position.x + rect.size.x):
			var c := SoilCell.new()
			c.cell = Vector2i(x, y)
			c.soil_type = _soil_type_at(c.cell)
			c.moisture = 0.32
			c.fertility = float(defs.get(c.soil_type, {}).get("fertility", 1.0))
			cells[c.cell] = c
	farm_built.emit()


func _soil_type_at(cell: Vector2i) -> String:
	# 左侧砂土、中部壤土、右侧黏土，边界按行轻微起伏，显得自然
	var rel := float(cell.x - farm_rect.position.x) / float(max(farm_rect.size.x - 1, 1))
	var wobble := 0.03 * sin(float(cell.y) * 0.55)
	if rel < 0.30 + wobble:
		return "sand"
	if rel < 0.68 + wobble:
		return "loam"
	return "clay"


func has_cell(cell: Vector2i) -> bool:
	return cells.has(cell)


func get_cell(cell: Vector2i) -> SoilCell:
	return cells.get(cell, null)


func get_soil_def(cell: SoilCell) -> Dictionary:
	return defs.get(cell.soil_type, {})


func is_farmland(cell: Vector2i) -> bool:
	return farm_rect.has_point(cell)


## 开垦：生土 -> 田垄
func till(cell: Vector2i) -> bool:
	var c: SoilCell = get_cell(cell)
	if c == null or c.tilled:
		return false
	c.tilled = true
	c.moisture = clampf(c.moisture + 0.04, 0.0, 1.0)
	cell_changed.emit(cell)
	AudioManager.play_sfx("sfx.farming.hoe")
	return true


## 浇水
func water(cell: Vector2i, amount: float = 0.45) -> bool:
	var c: SoilCell = get_cell(cell)
	if c == null or not c.tilled:
		return false
	if c.moisture >= 0.98:
		return false
	var retention := float(get_soil_def(c).get("water_retention", 1.0))
	c.moisture = clampf(c.moisture + amount * retention, 0.0, 1.0)
	cell_changed.emit(cell)
	AudioManager.play_sfx("sfx.farming.water")
	return true


## 灌溉设施的统一土壤入口（P5）。请求量以 mWU 计，1 WU = 1000 mWU。
## 返回实际被土壤接纳的 mWU；被湿度上限/未开垦/无格挡掉的部分不计入网络耗水。
## 自动灌溉不播放玩家手动浇水音效，表现层应由明确的水网事件触发。
func apply_irrigation(cell: Vector2i, requested_mwu: int, tick_id: int = -1) -> Dictionary:
	if requested_mwu <= 0:
		return {"ok": false, "accepted_mwu": 0, "reason": "no_request", "cell": cell}
	var c: SoilCell = get_cell(cell)
	if c == null:
		return {"ok": false, "accepted_mwu": 0, "reason": "no_cell", "cell": cell}
	if not c.tilled:
		return {"ok": false, "accepted_mwu": 0, "reason": "not_tilled", "cell": cell}
	if c.moisture >= 0.98:
		return {"ok": false, "accepted_mwu": 0, "reason": "saturated", "cell": cell}
	var retention := float(get_soil_def(c).get("water_retention", 1.0))
	if retention <= 0.0:
		return {"ok": false, "accepted_mwu": 0, "reason": "invalid_retention", "cell": cell}
	var before := c.moisture
	# 湿度上限会截断请求；先算出真正可接纳的整数 mWU，避免“返回成功但多扣水”。
	var room := maxf(1.0 - before, 0.0)
	var max_mwu := int(floor(room / (MOISTURE_PER_WU * retention) * MWU_PER_WU))
	var accepted := mini(requested_mwu, max_mwu)
	if accepted <= 0:
		return {"ok": false, "accepted_mwu": 0, "reason": "saturated", "cell": cell}
	c.moisture = minf(before + float(accepted) / MWU_PER_WU * MOISTURE_PER_WU * retention, 1.0)
	var actual_mwu := int(round((c.moisture - before) / (MOISTURE_PER_WU * retention) * MWU_PER_WU))
	if actual_mwu < accepted:
		accepted = maxi(actual_mwu, 0)
		c.moisture = minf(before + float(accepted) / MWU_PER_WU * MOISTURE_PER_WU * retention, 1.0)
	if accepted <= 0:
		c.moisture = before
		return {"ok": false, "accepted_mwu": 0, "reason": "saturated", "cell": cell}
	cell_changed.emit(cell)
	return {
		"ok": true,
		"accepted_mwu": accepted,
		"requested_mwu": requested_mwu,
		"before": before,
		"after": c.moisture,
		"tick_id": tick_id,
		"reason": "ok",
		"cell": cell,
	}


func set_crop(cell: Vector2i, crop_id: String, day: int) -> void:
	var c: SoilCell = get_cell(cell)
	if c == null:
		return
	c.crop_id = crop_id
	c.growth = 0.0
	c.planted_day = day
	cell_changed.emit(cell)


func clear_crop(cell: Vector2i, keep_fertility: bool = false) -> void:
	var c: SoilCell = get_cell(cell)
	if c == null:
		return
	c.last_crop = c.crop_id
	c.crop_id = ""
	c.growth = 0.0
	if not keep_fertility:
		c.fertility = clampf(c.fertility - 0.08, 0.35, 1.25)
	cell_changed.emit(cell)


## 集中式湿度模拟：每 10 游戏分钟调用一次
func simulate(minutes: float, temperature: float, raining: bool) -> void:
	for c: SoilCell in cells.values():
		var d: Dictionary = get_soil_def(c)
		var retention := float(d.get("water_retention", 1.0))
		var drain := float(d.get("drain", 0.025)) / 60.0
		var heat := maxf(temperature - 12.0, 0.0) * 0.03
		c.moisture -= drain * (1.0 + heat) / retention * minutes
		if raining:
			c.moisture += 0.0016 * retention * minutes
		# 露天土地被雨水润湿，但只有开垦过的田垄保留得住
		if not c.tilled:
			c.moisture = clampf(c.moisture, 0.05, 0.85)
		c.moisture = clampf(c.moisture, 0.0, 1.0)
		# 休耕土地缓慢恢复肥力
		if c.crop_id == "":
			c.fertility = minf(c.fertility + 0.000015 * minutes, 1.2)


func get_wetness_level(c: SoilCell) -> int:
	if c.moisture < 0.22:
		return 0
	if c.moisture < 0.45:
		return 1
	if c.moisture < 0.7:
		return 2
	return 3


func serialize() -> Dictionary:
	var out: Array = []
	for c: SoilCell in cells.values():
		out.append({
			"c": [c.cell.x, c.cell.y],
			"t": c.tilled,
			"s": c.soil_type,
			"m": snappedf(c.moisture, 0.001),
			"f": snappedf(c.fertility, 0.001),
			"id": c.crop_id,
			"g": snappedf(c.growth, 0.0001),
			"pd": c.planted_day,
			"lc": c.last_crop,
		})
	return {"farm_rect": [farm_rect.position.x, farm_rect.position.y, farm_rect.size.x, farm_rect.size.y],
		"cells": out,
		"greenhouse": [greenhouse_rect.position.x, greenhouse_rect.position.y, greenhouse_rect.size.x, greenhouse_rect.size.y],
		"greenhouse_temp_floor": greenhouse_temp_floor}


func deserialize(d: Dictionary) -> void:
	var g: Array = d.get("greenhouse", [])
	if g.size() == 4:
		var grect := Rect2i(int(g[0]), int(g[1]), int(g[2]), int(g[3]))
		greenhouse_rect = grect if grect.size.x > 0 and grect.size.y > 0 else Rect2i()
	else:
		# 老档 / 新游戏没有这一段：没温室就是没温室，不能留着上一局的
		greenhouse_rect = Rect2i()
	greenhouse_temp_floor = float(d.get("greenhouse_temp_floor", 12.0))
	var r: Array = d.get("farm_rect", [])
	if r.size() == 4:
		var rect := Rect2i(int(r[0]), int(r[1]), int(r[2]), int(r[3]))
		if rect != farm_rect or cells.is_empty():
			farm_rect = rect
	cells.clear()
	for e in d.get("cells", []):
		var c := SoilCell.new()
		var pos: Array = e.get("c", [0, 0])
		c.cell = Vector2i(int(pos[0]), int(pos[1]))
		c.tilled = bool(e.get("t", false))
		c.soil_type = String(e.get("s", "loam"))
		c.moisture = float(e.get("m", 0.3))
		c.fertility = float(e.get("f", 1.0))
		c.crop_id = String(e.get("id", ""))
		c.growth = float(e.get("g", 0.0))
		c.planted_day = int(e.get("pd", 0))
		c.last_crop = String(e.get("lc", ""))
		cells[c.cell] = c
	farm_built.emit()
