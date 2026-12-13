extends RefCounted
## PowerSources —— 动力源（风车 / 水轮）的纯计算层。
##
## 设计边界：
## - 风车、水轮的 `simulation_profile.module` 是 `none`，不进入设施调度：它们没有随 tick 变化的状态，
##   每次查询按当前天气/临水条件算出输出即可，避免给被动设施再挂一套 tick 记账。
## - 这里只做“范围内有多少动力、够不够水泵用”的计算，不扣料、不改设施状态。
## - 水泵怎么用这个倍率，由 WaterNetwork 决定（手动泵不受限，自动泵需要动力）。
##
## 单位：动力/tick。9000 与水网 `pump_mwu_per_tick` 同量级，1 台满功率风车 ≈ 1 台满速水泵。

const WeatherVisualScript := preload("res://scripts/world/weather_visual.gd")

const DEFAULT_OUTPUT := 9000
const DEFAULT_RANGE := 4
const DEFAULT_WIND_BASE := 0.30
const DEFAULT_WIND_GAIN := 1.0
const DEFAULT_MAX_FACTOR := 1.15

static var _wind_conf: Dictionary = {}


static func _def_of(inst: FacilityInstance) -> Dictionary:
	if inst == null or not is_instance_valid(BuildingManager):
		return {}
	var def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
	var raw: Variant = def.get("power", {})
	return raw if raw is Dictionary else {}


static func is_source(inst: FacilityInstance) -> bool:
	return String(_def_of(inst).get("role", "")) == "source"


## 单台动力源当前输出。因子按种类：
## - wind：`wind_base + wind_gain × 天气风强`，上限 `max_factor`。晴天风弱、雷暴风强。
## - water：稳定 1.0（放位时就要求临水，运行时不再二次判定）。
static func source_output(inst: FacilityInstance) -> Dictionary:
	var def := _def_of(inst)
	if String(def.get("role", "")) != "source":
		return {"ok": false, "output": 0, "factor": 0.0, "reason": "不是动力源"}
	if inst.state != FacilityInstance.STATE_ACTIVE and inst.state != FacilityInstance.STATE_STANDBY:
		return {"ok": false, "output": 0, "factor": 0.0, "reason": "设施已停用"}
	if not FacilityDurability.is_operational(inst.instance_id):
		return {"ok": false, "output": 0, "factor": 0.0, "reason": "耐久不足，等待检修"}
	var kind := String(def.get("kind", "wind"))
	var factor := 1.0
	if kind == "wind":
		var base := float(def.get("wind_base", DEFAULT_WIND_BASE))
		var gain := float(def.get("wind_gain", DEFAULT_WIND_GAIN))
		var cap := float(def.get("max_factor", DEFAULT_MAX_FACTOR))
		factor = clampf(base + gain * wind_strength(), 0.0, cap)
	var base_output := maxi(int(def.get("output_per_tick", DEFAULT_OUTPUT)), 0)
	return {
		"ok": true,
		"output": int(round(float(base_output) * factor)),
		"factor": factor,
		"kind": kind,
		"base_output": base_output,
		"reason": "",
	}


## 当前天气风强（0–1）。配置缺失时退回 0.15（多云），保证风车仍能转。
static func wind_strength() -> float:
	if _wind_conf.is_empty():
		_wind_conf = WeatherVisualScript.load_config()
		if _wind_conf.is_empty():
			return 0.15
	return WeatherVisualScript.wind_strength(_wind_conf, int(WeatherManager.weather))


## 水泵周边动力汇总（保留旧名字，内部走通用 supply_for）。
static func supply_for_pump(pump_inst: FacilityInstance) -> Dictionary:
	return supply_for(pump_inst)


## 任意耗能设施（水泵、播种机……）周边的动力汇总。
## 需求配置先看 `water.power`，再看 `farm_automation.power`；都没有就是不吃动力的设施。
## range 以格为单位（曼哈顿距离，算到动力源占地的最近一格）。
static func supply_for(pump_inst: FacilityInstance) -> Dictionary:
	if pump_inst == null or not is_instance_valid(BuildingManager):
		return {"supply": 0, "demand": 0, "ratio": 0.0, "sources": [], "reason": "没有设施"}
	var power_def := demand_def(pump_inst)
	var demand := maxi(int(power_def.get("demand_per_tick", DEFAULT_OUTPUT)), 0)
	var radius := maxi(int(power_def.get("range_from_pump", DEFAULT_RANGE)), 1)
	var sources: Array = []
	var supply := 0
	for raw_inst in BuildingManager.instances:
		if not (raw_inst is FacilityInstance):
			continue
		var src: FacilityInstance = raw_inst
		if src.instance_id == pump_inst.instance_id or not is_source(src):
			continue
		if _cell_distance(pump_inst.cell, src) > radius:
			continue
		var res := source_output(src)
		if not bool(res.get("ok", false)):
			continue
		supply += int(res.get("output", 0))
		sources.append({
			"instance_id": src.instance_id,
			"definition_id": src.definition_id,
			"output": int(res.get("output", 0)),
			"factor": float(res.get("factor", 1.0)),
		})
	var ratio := 0.0 if demand <= 0 else float(supply) / float(demand)
	return {
		"supply": supply,
		"demand": demand,
		"ratio": ratio,
		"capped_ratio": clampf(ratio, 0.0, 1.0),
		"radius": radius,
		"sources": sources,
		"reason": "" if supply > 0 else "半径 %d 格内没有运转的风车或水轮" % radius,
	}


## 设施的耗能需求配置。空字典＝不耗动力。
static func demand_def(inst: FacilityInstance) -> Dictionary:
	if inst == null or not is_instance_valid(BuildingManager):
		return {}
	var w := _water_def(inst)
	var raw: Variant = w.get("power", {})
	if raw is Dictionary and not (raw as Dictionary).is_empty():
		return raw
	var def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
	var farm: Variant = def.get("farm_automation", {})
	if farm is Dictionary:
		var raw2: Variant = (farm as Dictionary).get("power", {})
		if raw2 is Dictionary:
			return raw2
	return {}


static func _water_def(inst: FacilityInstance) -> Dictionary:
	if inst == null or not is_instance_valid(BuildingManager):
		return {}
	var def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
	var raw: Variant = def.get("water", {})
	return raw if raw is Dictionary else {}


## 水泵格到动力源占地最近一格的曼哈顿距离。
static func _cell_distance(cell: Vector2i, src: FacilityInstance) -> int:
	var size: Array = BuildingManager.defs.get(src.definition_id, {}).get("size", [1, 1])
	var base := Vector2i(maxi(int(size[0]), 1), maxi(int(size[1]), 1))
	var rect := src.footprint(base)
	var dx := 0
	if cell.x < rect.position.x:
		dx = rect.position.x - cell.x
	elif cell.x >= rect.end.x:
		dx = cell.x - (rect.end.x - 1)
	var dy := 0
	if cell.y < rect.position.y:
		dy = rect.position.y - cell.y
	elif cell.y >= rect.end.y:
		dy = cell.y - (rect.end.y - 1)
	return dx + dy
