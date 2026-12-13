extends Node
## SoilManager —— 农田逻辑网格：开垦状态、土壤类型、湿度、肥力、作物占位
## 所有坡度/湿度/肥力计算集中在这里，作物脚本不做逐帧模拟

signal cell_changed(cell: Vector2i)
## 养分不足时给 UI/日志用的一句话（不做数值面板的第二权威，只解释限制因素）
signal nutrient_low(cell: Vector2i, missing: String)
signal farm_built

const SOILS_PATH := "res://data/soils.json"
const MWU_PER_WU := 1000
## 1 WU 对应一次标准水壶浇水输入量（与既有 water() 默认 0.45 湿度对齐）。
const MOISTURE_PER_WU := 0.45
## 养分口径（候选值，规格 02 只给机制未给数值）：
## N/P/K 均为 0–100 的"指数点"，不是克/毫克；32 点以上视为充足，低于此线性减速到 0.35 下限。
const NUTRIENT_MAX := 100.0
const NUTRIENT_SUFFICIENT := 32.0
const NUTRIENT_MIN_FACTOR := 0.35
## 休耕时养分缓慢回补（每游戏分钟，指数点）：一天约 +0.86
const FALLOW_REGEN_PER_MIN := 0.0006
## 轮作系数（候选值）：换科 +4%，连作同科 -8%，连续两茬同科 -15%
const ROTATION_DIFFERENT := 1.04
## 上一茬是豆科：后茬 +8%
const ROTATION_AFTER_LEGUME := 1.08
const ROTATION_SAME := 0.92
const ROTATION_MONO := 0.85
const ROTATION_HISTORY_CAP := 3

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
	## 旧字段：只作为历史存档兼容与收获量参考，生长速度已改为看 N/P/K
	var fertility: float = 1.0
	## N/P/K 指数点（0–100），分别储存，不合并成单一肥力
	var n: float = 60.0
	var p: float = 55.0
	var k: float = 60.0
	var crop_id: String = ""
	var variety_id: String = ""
	var variety_growth_factor: float = 1.0
	var variety_water_factor: float = 1.0
	var variety_yield_factor: float = 1.0
	var growth: float = 0.0
	var planted_day: int = 0
	var last_crop: String = ""
	var last_family: String = ""
	var rotation: Array = []          # 最近几茬的科属 id，最多 ROTATION_HISTORY_CAP 条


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
			c.n = float(defs.get(c.soil_type, {}).get("n", 60.0))
			c.p = float(defs.get(c.soil_type, {}).get("p", 55.0))
			c.k = float(defs.get(c.soil_type, {}).get("k", 60.0))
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


func set_crop(cell: Vector2i, crop_id: String, day: int, variety_id: String = "") -> void:
	var c: SoilCell = get_cell(cell)
	if c == null:
		return
	c.crop_id = crop_id
	c.variety_id = variety_id
	if c.variety_id == "" and crop_id != "":
		c.variety_id = BreedingManager.active_variety(crop_id)
	c.variety_growth_factor = BreedingManager.growth_multiplier(c.variety_id)
	c.variety_water_factor = BreedingManager.water_multiplier(c.variety_id)
	c.variety_yield_factor = BreedingManager.yield_multiplier(c.variety_id)
	c.growth = 0.0
	c.planted_day = day
	cell_changed.emit(cell)


func clear_crop(cell: Vector2i, keep_fertility: bool = false) -> void:
	var c: SoilCell = get_cell(cell)
	if c == null:
		return
	var fam := crop_family(c.crop_id)
	c.last_family = fam if fam != "" else c.last_family
	if fam != "":
		c.rotation.append(fam)
		while c.rotation.size() > ROTATION_HISTORY_CAP:
			c.rotation.pop_front()
	c.last_crop = c.crop_id
	c.crop_id = ""
	c.variety_id = ""
	c.variety_growth_factor = 1.0
	c.variety_water_factor = 1.0
	c.variety_yield_factor = 1.0
	c.growth = 0.0
	if not keep_fertility:
		c.fertility = clampf(c.fertility - 0.08, 0.35, 1.25)
	cell_changed.emit(cell)


# ---------------------------------------------------------------- 养分与轮作（P4）
## 作物科属：用现有 11 个品种归并，不新增物种；未知作物返回空串（轮作不生效，不瞎猜）
func crop_family(crop_id: String) -> String:
	if crop_id == "":
		return ""
	var def := CropManager.get_def(crop_id)
	return String(def.get("family", ""))


func _level(c: SoilCell, key: String) -> float:
	match key:
		"n": return c.n
		"p": return c.p
		"k": return c.k
	return 0.0


## 养分对生长的乘数：取 N/P/K 中最缺的一项；32 点以下按线性减速
func nutrient_factor(c: SoilCell, def: Dictionary) -> float:
	var need: Dictionary = def.get("nutrients", {})
	if need.is_empty():
		return 1.0
	var worst := 1.0
	for key in ["n", "p", "k"]:
		worst = minf(worst, clampf(_level(c, key) / NUTRIENT_SUFFICIENT, NUTRIENT_MIN_FACTOR, 1.0))
	return worst


## 缺哪一项（给提示用），充足时返回空串
func missing_nutrient(c: SoilCell, def: Dictionary) -> String:
	var need: Dictionary = def.get("nutrients", {})
	var worst := 1.0
	var missing := ""
	for key in ["n", "p", "k"]:
		var f := clampf(_level(c, key) / NUTRIENT_SUFFICIENT, NUTRIENT_MIN_FACTOR, 1.0)
		if f < worst:
			worst = f
			missing = key
	return missing if worst < 0.999 else ""


func nutrient_name(key: String) -> String:
	return {"n": "氮", "p": "磷", "k": "钾"}.get(key, key)


func rotation_factor_for(c: SoilCell, def: Dictionary) -> float:
	var fam := String(def.get("family", ""))
	if fam == "" or c.rotation.is_empty():
		return 1.0
	var last := String(c.rotation[c.rotation.size() - 1])
	if last != fam:
		# 豆科茬口额外养地：后茬统一 +8%
		if last == "legume":
			return ROTATION_AFTER_LEGUME
		return ROTATION_DIFFERENT
	# 连续两茬同科：更重的连作惩罚
	if c.rotation.size() >= 2 and String(c.rotation[c.rotation.size() - 2]) == fam:
		return ROTATION_MONO
	return ROTATION_SAME


## 按生长增量扣养分：def.nutrients 是"整季吸收量"，按 0..1 的生长进度比例扣
func consume_growth(c: SoilCell, def: Dictionary, delta_growth: float) -> void:
	var need: Dictionary = def.get("nutrients", {})
	if need.is_empty() or delta_growth <= 0.0:
		return
	var d := clampf(delta_growth, 0.0, 1.0)
	var fix := float(def.get("fix_n", 0.0))
	c.n = clampf(c.n - float(need.get("n", 0.0)) * d + fix * d, 0.0, NUTRIENT_MAX)
	c.p = clampf(c.p - float(need.get("p", 0.0)) * d, 0.0, NUTRIENT_MAX)
	c.k = clampf(c.k - float(need.get("k", 0.0)) * d, 0.0, NUTRIENT_MAX)


## 施肥/补养的公共入口（P4 先给未来肥料用，也供测试注入）
func add_nutrients(cell: Vector2i, n_add: float, p_add: float, k_add: float) -> Dictionary:
	var c: SoilCell = get_cell(cell)
	if c == null or not c.tilled:
		return {"ok": false, "reason": "not_tilled"}
	c.n = clampf(c.n + n_add, 0.0, NUTRIENT_MAX)
	c.p = clampf(c.p + p_add, 0.0, NUTRIENT_MAX)
	c.k = clampf(c.k + k_add, 0.0, NUTRIENT_MAX)
	cell_changed.emit(cell)
	return {"ok": true, "n": c.n, "p": c.p, "k": c.k}


func set_nutrients(cell: Vector2i, n_val: float, p_val: float, k_val: float) -> void:
	var c: SoilCell = get_cell(cell)
	if c == null:
		return
	c.n = clampf(n_val, 0.0, NUTRIENT_MAX)
	c.p = clampf(p_val, 0.0, NUTRIENT_MAX)
	c.k = clampf(k_val, 0.0, NUTRIENT_MAX)
	cell_changed.emit(cell)


func nutrient_snapshot(cell: Vector2i) -> Dictionary:
	var c: SoilCell = get_cell(cell)
	if c == null:
		return {}
	return {"n": c.n, "p": c.p, "k": c.k, "rotation": c.rotation.duplicate(), "last_family": c.last_family}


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
		# 休耕土地缓慢恢复肥力与 N/P/K（候选值，只回补不凭空超过上限）
		if c.crop_id == "":
			c.fertility = minf(c.fertility + 0.000015 * minutes, 1.2)
			c.n = clampf(c.n + FALLOW_REGEN_PER_MIN * minutes, 0.0, NUTRIENT_MAX)
			c.p = clampf(c.p + FALLOW_REGEN_PER_MIN * minutes, 0.0, NUTRIENT_MAX)
			c.k = clampf(c.k + FALLOW_REGEN_PER_MIN * minutes, 0.0, NUTRIENT_MAX)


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
			"n": snappedf(c.n, 0.01),
			"p": snappedf(c.p, 0.01),
			"k": snappedf(c.k, 0.01),
			"lf": c.last_family,
			"rot": c.rotation,
			"id": c.crop_id,
			"var": c.variety_id,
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
		var sd: Dictionary = defs.get(c.soil_type, {})
		# 老档没有 N/P/K：按这种土的基准值初始化，不让旧档一进来就缺肥
		c.n = float(e.get("n", sd.get("n", 60.0)))
		c.p = float(e.get("p", sd.get("p", 55.0)))
		c.k = float(e.get("k", sd.get("k", 60.0)))
		var fam_fallback := crop_family(String(e.get("id", "")))
		if fam_fallback == "":
			fam_fallback = crop_family(String(e.get("lc", "")))
		c.last_family = String(e.get("lf", fam_fallback))
		c.rotation = []
		for fam in e.get("rot", []):
			c.rotation.append(String(fam))
		while c.rotation.size() > ROTATION_HISTORY_CAP:
			c.rotation.pop_front()
		c.crop_id = String(e.get("id", ""))
		c.variety_id = String(e.get("var", ""))
		if c.variety_id == "" and c.crop_id != "":
			c.variety_id = BreedingManager.active_variety(c.crop_id)
		c.variety_growth_factor = BreedingManager.growth_multiplier(c.variety_id)
		c.variety_water_factor = BreedingManager.water_multiplier(c.variety_id)
		c.variety_yield_factor = BreedingManager.yield_multiplier(c.variety_id)
		c.growth = float(e.get("g", 0.0))
		c.planted_day = int(e.get("pd", 0))
		c.last_crop = String(e.get("lc", ""))
		cells[c.cell] = c
	farm_built.emit()
