extends Node
## SoilManager —— 农田逻辑网格：开垦状态、土壤类型、湿度、肥力、作物占位
## 所有坡度/湿度/肥力计算集中在这里，作物脚本不做逐帧模拟

signal cell_changed(cell: Vector2i)
## 养分不足时给 UI/日志用的一句话（不做数值面板的第二权威，只解释限制因素）
signal nutrient_low(cell: Vector2i, missing: String)
signal farm_built
## 温室范围/温度下限变化（建好、读档、清空）时发一次，农场叠层据此重绘
signal greenhouse_changed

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
## ── 有机质（OM）与 pH（P4h）──
## 两者都是 0–100 / 4.0–9.0 的连续量，不进背包、不进账本，只描述"这块地本身好不好种"。
const OM_MAX := 100.0
## 有机质基准：低于此值保水与缓释都打折，高于此值有加成
const OM_BASE := 30.0
## 每点有机质对保水的乘数增量（OM 100 时 +28%，OM 0 时 -12%）
const OM_WATER_PER_POINT := 0.004
## 有机质对养分消耗的抑制（腐殖质把养分抱住，少随水流失）
const OM_HOLD_PER_POINT := 0.003
## 休耕时有机质回升（每游戏分钟），一天约 +0.29
const OM_REGEN_PER_MIN := 0.0002
## 每茬作物消耗的有机质（指数点/整季）
const OM_CROP_COST := 0.5
## 物理极限：比 4.5 更酸或比 8.5 更碱，作物都活不了，别再让玩家白费改良剂
const PH_MIN := 4.5
const PH_MAX := 8.5
## 大多数作物最舒服的酸碱度
const PH_IDEAL := 6.5
## 土壤自然酸化（每游戏分钟）：一天约 -0.006，一季下来能明显看出来
const PH_DRIFT_PER_MIN := -0.000004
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
	greenhouse_changed.emit()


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
	## 有机质 0–100：管保水、缓释、结构性；靠堆肥/厩肥升，靠连茬消耗降
	var om: float = OM_BASE
	## 酸碱度 4.0–9.0：管养分能不能被根系吸收，石灰升、硫磺降
	var ph: float = PH_IDEAL
	var crop_id: String = ""
	var variety_id: String = ""
	var variety_growth_factor: float = 1.0
	var variety_water_factor: float = 1.0
	var variety_yield_factor: float = 1.0
	var growth: float = 0.0
	var planted_day: int = 0
	## 本季已采收轮数：多轮采收作物（甜椒/黄瓜/四季豆/香草）靠它封顶，
	## 不能只靠"成熟就重新长"——那样一株能无限割一整季。
	var harvest_round: int = 0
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
	_seed_rect(rect)
	farm_built.emit()


## 再开一片农田（买下 use=crop_field 的地块时调用）。
## 只补这块地里还没有的格子，已经开垦/种着东西的格子一根手指都不碰。
## 返回新建的格数；0 表示这块地早就有了。
func add_farmland(rect: Rect2i) -> int:
	var added := _seed_rect(rect, true)
	if added > 0:
		farm_built.emit()
	return added


## 按 rect 建土壤格；only_new 为真时跳过已有格并返回新增数
func _seed_rect(rect: Rect2i, only_new: bool = false) -> int:
	var n := 0
	for y in range(rect.position.y, rect.position.y + rect.size.y):
		for x in range(rect.position.x, rect.position.x + rect.size.x):
			var cell := Vector2i(x, y)
			if cells.has(cell):
				continue
			var c := SoilCell.new()
			c.cell = cell
			c.soil_type = _soil_type_at(cell, rect)
			c.moisture = 0.32
			c.fertility = float(defs.get(c.soil_type, {}).get("fertility", 1.0))
			c.n = float(defs.get(c.soil_type, {}).get("n", 60.0))
			c.p = float(defs.get(c.soil_type, {}).get("p", 55.0))
			c.k = float(defs.get(c.soil_type, {}).get("k", 60.0))
			c.om = float(defs.get(c.soil_type, {}).get("om", OM_BASE))
			c.ph = float(defs.get(c.soil_type, {}).get("ph", PH_IDEAL))
			cells[cell] = c
			n += 1
	return n


## 土壤类型按「在这块地里的左右位置」算，不跟老农场比：
## 每块地自己从左到右有砂土 → 壤土 → 黏土的过渡，单独看才合理。
func _soil_type_at(cell: Vector2i, rect: Rect2i = Rect2i()) -> String:
	var scope := rect if rect.size.x > 0 else farm_rect
	var rel := float(cell.x - scope.position.x) / float(max(scope.size.x - 1, 1))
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


## 是不是可耕农田：以真实存在土壤格为准，不再只看老农场那一块矩形。
## 买下东岸 C 这类 crop_field 地块后，新格子进 cells，这里自然就认了。
func is_farmland(cell: Vector2i) -> bool:
	return cells.has(cell)


## 开垦：生土 -> 田垄
func till(cell: Vector2i) -> bool:
	var c: SoilCell = get_cell(cell)
	if c == null or c.tilled:
		return false
	c.tilled = true
	c.moisture = clampf(c.moisture + 0.04, 0.0, 1.0)
	cell_changed.emit(cell)
	AudioManager.play_sfx("sfx.farming.hoe")
	# 主线"把屋后的地翻出来"要读这个数（接取时记基线，只算接取之后翻的）
	FarmStatisticsService.record("soil_till", 1)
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
	c.harvest_round = 0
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
	c.harvest_round = 0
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
## P4h 起再接一层 pH 可用性——同样是 32 点，酸性土里的磷作物吃不到。
func nutrient_factor(c: SoilCell, def: Dictionary) -> float:
	var need: Dictionary = def.get("nutrients", {})
	if need.is_empty():
		return 1.0
	var worst := 1.0
	for key in ["n", "p", "k"]:
		var avail := _level(c, key) * ph_availability(c, key)
		worst = minf(worst, clampf(avail / NUTRIENT_SUFFICIENT, NUTRIENT_MIN_FACTOR, 1.0))
	return worst


## pH 对某一种养分的"可吸收比例"（0.30–1.0）
## 机制：pH 6.5 附近最通络；越酸越锁磷，越碱越锁氮与微量元素，钾两头都还行。
func ph_availability(c: SoilCell, key: String) -> float:
	var ph := clampf(c.ph, PH_MIN, PH_MAX)
	# 基础钟形：偏离 6.5 每 1 个 pH 掉约 18%
	var bell := clampf(1.0 - absf(ph - PH_IDEAL) * 0.18, 0.30, 1.0)
	match key:
		"p":
			# 酸性（<5.8）磷被铁铝固定：用 smoothstep 从 0.45 平滑抬回 1.0，
			# 既保证 pH 4.5 时锁到 45%，也不会在阈值处出现折角
			if ph < 5.8:
				var t := clampf((ph - PH_MIN) / 1.3, 0.0, 1.0)
				bell *= 1.0 - 0.55 * (1.0 - t) * (1.0 - t)
		"n":
			# 碱性（>7.4）铵态氮挥发、硝化受阻
			if ph > 7.4:
				bell *= clampf(1.0 - (ph - 7.4) * 0.22, 0.35, 1.0)
		"k":
			# 钾比较扛，只保留钟形的一半惩罚
			bell = clampf(0.55 + bell * 0.45, 0.35, 1.0)
	return clampf(bell, 0.30, 1.0)


## 有机质对保水的乘数：OM 30 为 1.0
func om_water_multiplier(c: SoilCell) -> float:
	return clampf(1.0 + (c.om - OM_BASE) * OM_WATER_PER_POINT, 0.80, 1.35)


## 有机质对养分消耗的乘数：越高的 OM 越"抱得住"养分，实际吸收消耗更慢
func om_hold_multiplier(c: SoilCell) -> float:
	return clampf(1.0 - (c.om - OM_BASE) * OM_HOLD_PER_POINT, 0.70, 1.12)


func ph_label(c: SoilCell) -> String:
	var v := c.ph
	if v < 5.0:
		return "强酸"
	if v < 5.8:
		return "偏酸"
	if v <= 7.0:
		return "近中性"
	if v <= 7.6:
		return "微碱"
	return "偏碱"


func om_label(c: SoilCell) -> String:
	if c.om < 20.0:
		return "贫瘠"
	if c.om < 32.0:
		return "偏低"
	if c.om < 50.0:
		return "适中"
	if c.om < 70.0:
		return "肥沃"
	return "腐殖质厚"


## 一句人话建议：UI 和播种提示共用，避免玩家看数字猜
func soil_advice(c: SoilCell) -> String:
	if c.ph < 5.8:
		return "土偏酸，磷被锁住了，撒石灰能提上来"
	if c.ph > 7.4:
		return "土偏碱，氮和微量元素不好吸收，得用硫磺粉压一压"
	if c.om < 20.0:
		return "有机质太少，保不住水肥，多施堆肥或厩肥"
	if c.om > 70.0:
		return "腐殖质很厚，保水缓释都好，注意别连茬"
	return ""


## 台账里用的短句：一行放得下，不靠省略号
func soil_advice_short(c: SoilCell) -> String:
	if c.ph < 5.8:
		return "偏酸，撒石灰"
	if c.ph > 7.4:
		return "偏碱，撒硫磺粉"
	if c.om < 20.0:
		return "有机质低，施堆肥"
	if c.om > 70.0:
		return "腐殖质厚，别连茬"
	return ""


## 土壤改良剂：石灰/硫磺/草木灰/堆肥/厩肥都走这里
## item_def 里认三个可选字段：ph_delta、om_delta、nutrient
func apply_amendment(cell: Vector2i, item_def: Dictionary) -> Dictionary:
	var c: SoilCell = get_cell(cell)
	if c == null or not c.tilled:
		return {"ok": false, "reason": "not_tilled"}
	var ph_d := float(item_def.get("ph_delta", 0.0))
	var om_d := float(item_def.get("om_delta", 0.0))
	var nut: Dictionary = item_def.get("nutrient", {})
	if is_zero_approx(ph_d) and is_zero_approx(om_d) and nut.is_empty():
		return {"ok": false, "reason": "not_amendment"}
	var before_ph := c.ph
	var before_om := c.om
	c.ph = clampf(c.ph + ph_d, PH_MIN, PH_MAX)
	c.om = clampf(c.om + om_d, 0.0, OM_MAX)
	c.n = clampf(c.n + float(nut.get("n", 0.0)), 0.0, NUTRIENT_MAX)
	c.p = clampf(c.p + float(nut.get("p", 0.0)), 0.0, NUTRIENT_MAX)
	c.k = clampf(c.k + float(nut.get("k", 0.0)), 0.0, NUTRIENT_MAX)
	cell_changed.emit(cell)
	return {"ok": true, "ph": c.ph, "om": c.om, "n": c.n, "p": c.p, "k": c.k,
		"ph_delta": c.ph - before_ph, "om_delta": c.om - before_om}


## 玩家侧"调土"的手感反馈：把变化翻译成一句话
func amendment_feedback(result: Dictionary) -> String:
	if not bool(result.get("ok", false)):
		return "这块地现在调不了"
	var parts: Array = []
	var ph_d := float(result.get("ph_delta", 0.0))
	var om_d := float(result.get("om_delta", 0.0))
	if absf(ph_d) >= 0.05:
		parts.append("pH %s%.2f" % ["+" if ph_d > 0.0 else "", ph_d])
	if om_d >= 0.5:
		parts.append("有机质 +%.1f" % om_d)
	if parts.is_empty():
		parts.append("这块地已经到这个方向的上限了")
	return "，".join(parts)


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
	# 有机质高的地，养分被腐殖质抱住，实际消耗慢一些
	var hold := om_hold_multiplier(c)
	c.n = clampf(c.n - float(need.get("n", 0.0)) * d * hold + fix * d, 0.0, NUTRIENT_MAX)
	c.p = clampf(c.p - float(need.get("p", 0.0)) * d * hold, 0.0, NUTRIENT_MAX)
	c.k = clampf(c.k - float(need.get("k", 0.0)) * d * hold, 0.0, NUTRIENT_MAX)
	# 一茬作物按整季折算消耗有机质：delta_growth 是 0..1 的生长进度
	c.om = clampf(c.om - OM_CROP_COST * d, 0.0, OM_MAX)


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
	return {"n": c.n, "p": c.p, "k": c.k, "rotation": c.rotation.duplicate(), "last_family": c.last_family,
		"om": c.om, "ph": c.ph}


## 土壤台账：一口气给出每块地的全部读数与建议，给 UI 用
func cell_report(cell: Vector2i) -> Dictionary:
	var c: SoilCell = get_cell(cell)
	if c == null:
		return {}
	var sd: Dictionary = get_soil_def(c)
	return {
		"cell": [c.cell.x, c.cell.y],
		"soil_type": c.soil_type,
		"soil_name": String(sd.get("name", c.soil_type)),
		"tilled": c.tilled,
		"crop_id": c.crop_id,
		"n": c.n, "p": c.p, "k": c.k,
		"om": c.om, "ph": c.ph,
		"om_label": om_label(c), "ph_label": ph_label(c),
		"ph_n": ph_availability(c, "n"), "ph_p": ph_availability(c, "p"), "ph_k": ph_availability(c, "k"),
		"nutrient_factor": nutrient_factor(c, CropManager.get_def(c.crop_id) if c.crop_id != "" else {}),
		"advice": soil_advice(c),
		"advice_short": soil_advice_short(c),
		"last_crop": c.last_crop,
		"rotation": c.rotation.duplicate(),
	}


## 集中式湿度模拟：每 10 游戏分钟调用一次
func simulate(minutes: float, temperature: float, raining: bool) -> void:
	for c: SoilCell in cells.values():
		var d: Dictionary = get_soil_def(c)
		var retention := float(d.get("water_retention", 1.0)) * om_water_multiplier(c)
		var drain := float(d.get("drain", 0.025)) / 60.0
		var heat := maxf(temperature - 12.0, 0.0) * 0.03
		c.moisture -= drain * (1.0 + heat) / retention * minutes
		if raining:
			c.moisture += 0.0016 * retention * minutes
		# 露天土地被雨水润湿，但只有开垦过的田垄保留得住
		if not c.tilled:
			c.moisture = clampf(c.moisture, 0.05, 0.85)
		c.moisture = clampf(c.moisture, 0.0, 1.0)
		# 土壤自然酸化：淋洗把盐基带走，下雨更快一点
		var acid := PH_DRIFT_PER_MIN * (1.6 if raining else 1.0) * minutes
		c.ph = clampf(c.ph + acid, PH_MIN, PH_MAX)
		# 休耕土地缓慢恢复肥力与 N/P/K（候选值，只回补不凭空超过上限）
		if c.crop_id == "":
			c.fertility = minf(c.fertility + 0.000015 * minutes, 1.2)
			c.n = clampf(c.n + FALLOW_REGEN_PER_MIN * minutes, 0.0, NUTRIENT_MAX)
			c.p = clampf(c.p + FALLOW_REGEN_PER_MIN * minutes, 0.0, NUTRIENT_MAX)
			c.k = clampf(c.k + FALLOW_REGEN_PER_MIN * minutes, 0.0, NUTRIENT_MAX)
			# 歇着的地会长草、落叶归根，有机质慢慢回来
			c.om = clampf(c.om + OM_REGEN_PER_MIN * minutes, 0.0, OM_MAX)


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
			"om": snappedf(c.om, 0.01),
			"ph": snappedf(c.ph, 0.001),
			"lf": c.last_family,
			"rot": c.rotation,
			"id": c.crop_id,
			"var": c.variety_id,
			"g": snappedf(c.growth, 0.0001),
			"pd": c.planted_day,
			"hr": c.harvest_round,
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
	greenhouse_changed.emit()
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
		# 老档没有 OM/pH：按这种土的基准回填，别让旧档一进来就被判成盐碱地
		c.om = float(e.get("om", sd.get("om", OM_BASE)))
		c.ph = float(e.get("ph", sd.get("ph", PH_IDEAL)))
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
		c.harvest_round = int(e.get("hr", 0))
		c.last_crop = String(e.get("lc", ""))
		cells[c.cell] = c
	farm_built.emit()
