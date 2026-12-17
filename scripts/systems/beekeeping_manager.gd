extends Node
## BeekeepingManager —— v1.40.0 蜂业地基
## 纯逻辑与状态：蜂箱建造/升级、花源扫描、天气季节、蜂群健康、周期产出、收获与存档。
## 世界时间推进由 TimeManager.minute_advanced 驱动；advance_to 可重复调用（幂等）。

signal hives_changed
signal hive_harvested(hive_id: String, result: Dictionary)

const CONFIG_PATH := "res://data/beekeeping.json"
const HONEY := "honey"
const BEESWAX := "beeswax"
const ROYAL_JELLY := "royal_jelly"
const PRODUCT_IDS := [HONEY, BEESWAX, ROYAL_JELLY]

var config: Dictionary = {}
var hives: Dictionary = {}      # hive_id -> state
var stats: Dictionary = {"harvests": 0, "cycles": 0, "harvested": {}}
var _last_advanced_to: int = 0
var _loaded: bool = false


func _ready() -> void:
	ensure_loaded()
	_last_advanced_to = TimeManager.get_world_minutes_total()
	if not TimeManager.minute_advanced.is_connected(_on_minute_advanced):
		TimeManager.minute_advanced.connect(_on_minute_advanced)
	if is_instance_valid(BuildingManager):
		if not BuildingManager.facility_placed.is_connected(_on_facility_placed):
			BuildingManager.facility_placed.connect(_on_facility_placed)
		if not BuildingManager.facility_removed.is_connected(_on_facility_removed):
			BuildingManager.facility_removed.connect(_on_facility_removed)
		if not BuildingManager.facilities_cleared.is_connected(_on_facilities_cleared):
			BuildingManager.facilities_cleared.connect(_on_facilities_cleared)


func ensure_loaded() -> void:
	if _loaded and not config.is_empty():
		return
	var f := FileAccess.open(CONFIG_PATH, FileAccess.READ)
	if f == null:
		push_error("无法读取 beekeeping.json")
		config = {}
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("beekeeping.json 格式错误")
		config = {}
		return
	config = parsed
	_loaded = true


func _on_minute_advanced(total: int) -> void:
	advance_to(total)


func _on_facility_placed(instance_id: String) -> void:
	var inst: FacilityInstance = BuildingManager.get_instance(instance_id)
	if inst == null or inst.definition_id != "beehive":
		return
	if hives.has(instance_id):
		return
	if hives.size() >= max_hives():
		return
	_add_hive_state(instance_id, inst.cell)


func _on_facility_removed(instance_id: String) -> void:
	if hives.erase(instance_id):
		hives_changed.emit()


func _on_facilities_cleared() -> void:
	hives.clear()
	stats = _empty_stats()
	hives_changed.emit()


# ---------------------------------------------------------------- 配置辅助
func max_hives() -> int:
	ensure_loaded()
	return maxi(1, int(config.get("max_hives", 3)))


func flora_radius() -> int:
	ensure_loaded()
	return maxi(1, int(config.get("flora_radius", 6)))


func levels() -> Array:
	ensure_loaded()
	var arr: Array = config.get("hive_levels", [])
	return arr


func level_def(level: int) -> Dictionary:
	for raw in levels():
		var d: Dictionary = raw
		if int(d.get("level", 0)) == level:
			return d
	return {}


func max_level() -> int:
	var m := 1
	for raw in levels():
		m = maxi(m, int((raw as Dictionary).get("level", 1)))
	return m


func _initial_health() -> int:
	ensure_loaded()
	return clampi(int(config.get("health_initial", 70)), health_min(), health_max())


func health_min() -> int:
	return int(config.get("health_min", 35))


func health_max() -> int:
	return int(config.get("health_max", 100))


func _empty_stats() -> Dictionary:
	return {"harvests": 0, "cycles": 0, "harvested": {}}


# ---------------------------------------------------------------- 蜂箱状态
## 纯逻辑建箱入口：世界落位仍由 FacilityBuildService/BuildingManager 负责；
## 世界信号 facility_placed 会自动调用这里，测试也可以单独调用。
func build_hive(instance_id: String, cell: Vector2i) -> Dictionary:
	ensure_loaded()
	var hid := instance_id
	if hid == "":
		hid = _new_hive_id()
	if hives.has(hid):
		return {"ok": false, "message": "这个蜂箱已经在管理了", "hive_id": hid}
	if hives.size() >= max_hives():
		return {"ok": false, "message": "最多只能养 %d 座蜂箱" % max_hives(), "hive_id": hid}
	_add_hive_state(hid, cell)
	if CodexManager != null:
		CodexManager.discover("knowledge", "knowledge_apiary_basics", "建蜂箱")
	hives_changed.emit()
	return {"ok": true, "message": "蜂箱已加入蜂场", "hive_id": hid}


func _new_hive_id() -> String:
	var i := 1
	while hives.has("hive_%d" % i):
		i += 1
	return "hive_%d" % i


func _add_hive_state(hid: String, cell: Vector2i) -> void:
	var now := TimeManager.get_world_minutes_total()
	var state := {
		"id": hid,
		"cell": [cell.x, cell.y],
		"level": 1,
		"health": _initial_health(),
		"nectar": 0.0,
		"zero_days": 0,
		"settle_days_left": int(config.get("settle_days", 1)),
		"cycle_progress_minutes": 0,
		"cycle_count": 0,
		"pending": {"cycles": 0, HONEY: 0, BEESWAX: 0, ROYAL_JELLY: 0},
		"last_tick_minute": _last_boundary_at_or_before(now),
		"last_harvest_minute": -1,
	}
	hives[hid] = state


func hive_ids() -> Array:
	var out: Array = hives.keys()
	out.sort()
	return out


func has_hive(hid: String) -> bool:
	return hives.has(hid)


func _dict_copy(d: Dictionary) -> Dictionary:
	return d.duplicate(true)


func hive_info(hid: String) -> Dictionary:
	if not hives.has(hid):
		return {}
	var h: Dictionary = hives[hid]
	var cell := _cell_from_state(h)
	var scan := _scan_flora(cell)
	var wf := _weather_factor()
	var sf := _season_factor()
	var lv := int(h.get("level", 1))
	var ld := level_def(lv)
	var diversity := int(scan.get("types", 0))
	var diversity_factor := _diversity_factor(diversity)
	var raw_points := int(scan.get("points", 0))
	var nectar_gain: float = floor(float(raw_points) * wf * sf * diversity_factor * 10.0) / 10.0
	var pending: Dictionary = h.get("pending", {})
	var cycle_minutes := maxi(1, int(ld.get("cycle_hours", 48))) * 60
	return {
		"id": hid,
		"cell": cell,
		"level": lv,
		"level_name": String(ld.get("name", "蜂箱")),
		"health": int(h.get("health", 0)),
		"health_max": health_max(),
		"health_min": health_min(),
		"nectar": snappedf(float(h.get("nectar", 0.0)), 0.1),
		"nectar_cap": int(ld.get("nectar_cap", 12)),
		"nectar_cost": int(ld.get("nectar_cost", 6)),
		"zero_days": int(h.get("zero_days", 0)),
		"settle_days_left": int(h.get("settle_days_left", 0)),
		"cycle_progress_minutes": int(h.get("cycle_progress_minutes", 0)),
		"cycle_minutes": cycle_minutes,
		"cycle_progress_ratio": clampf(float(h.get("cycle_progress_minutes", 0)) / float(cycle_minutes), 0.0, 1.0),
		"next_harvest_minutes": maxi(0, cycle_minutes - int(h.get("cycle_progress_minutes", 0))),
		"pending_cycles": int(pending.get("cycles", 0)),
		"pending_cap": int(ld.get("pending_cycles", 2)),
		"pending": {
			HONEY: int(pending.get(HONEY, 0)),
			BEESWAX: int(pending.get(BEESWAX, 0)),
			ROYAL_JELLY: int(pending.get(ROYAL_JELLY, 0)),
		},
		"sources": (scan.get("sources", []) as Array).duplicate(true),
		"source_points": raw_points,
		"diversity_count": diversity,
		"diversity_factor": diversity_factor,
		"weather_factor": wf,
		"season_factor": sf,
		"dormant": sf <= 0.0,
		"nectar_gain_estimate": nectar_gain,
		"estimated_quality": estimate_quality(hid),
		"estimated_quality_name": quality_name(estimate_quality(hid)),
		"can_upgrade": lv < max_level(),
		"next_level": lv + 1 if lv < max_level() else 0,
		"upgrade_cost": (level_def(lv + 1) as Dictionary).get("upgrade_cost", {}) if lv < max_level() else {},
		"last_tick_minute": int(h.get("last_tick_minute", -9999)),
		"last_harvest_minute": int(h.get("last_harvest_minute", -1)),
	}


func _cell_from_state(h: Dictionary) -> Vector2i:
	var raw: Variant = h.get("cell", [0, 0])
	if raw is Vector2i:
		return raw
	if typeof(raw) == TYPE_ARRAY and (raw as Array).size() >= 2:
		return Vector2i(int(raw[0]), int(raw[1]))
	return Vector2i.ZERO


func _level_for_level(level: int) -> Dictionary:
	return level_def(clampi(level, 1, max_level()))


# ---------------------------------------------------------------- 升级
func upgrade_hive(hid: String, options: Dictionary = {}) -> Dictionary:
	ensure_loaded()
	if not hives.has(hid):
		return {"ok": false, "message": "没有这个蜂箱"}
	var h: Dictionary = hives[hid]
	var lv := int(h.get("level", 1))
	if lv >= max_level():
		return {"ok": false, "message": "蜂箱已经是最高等级"}
	var next_def := level_def(lv + 1)
	var cost: Dictionary = (next_def.get("upgrade_cost", {}) as Dictionary).duplicate(true)
	var gold := int(cost.get("gold", 0))
	var container_id := String(options.get("container_id", "warehouse"))
	var items: Array = []
	for key in cost.keys():
		if String(key) == "gold":
			continue
		var need := int(cost[key])
		if need <= 0:
			continue
		if InventoryManager.available_in(container_id, String(key)) < need:
			return {"ok": false, "message": "材料不足：%s ×%d" % [InventoryManager.item_name(String(key)), need]}
		items.append({"item_id": String(key), "need": need})
	if gold > 0 and not EconomyManager.can_afford(gold):
		return {"ok": false, "message": "资金不足：需要 %d 金" % gold}
	# 先预扣材料（available 已保证），金币失败或扣料异常时整体回滚
	var spent: Dictionary = {}
	for it in items:
		var iid := String(it["item_id"])
		var need := int(it["need"])
		var got := InventoryManager.remove_from(container_id, iid, need)
		if got != need:
			# 回滚已扣材料
			for k in spent.keys():
				InventoryManager.add_to(container_id, String(k), int(spent[k]))
			if got > 0:
				InventoryManager.add_to(container_id, iid, got)
			return {"ok": false, "message": "材料结算失败：%s" % iid}
		spent[iid] = need
	if gold > 0 and not EconomyManager.spend(gold, "蜂箱升级"):
		for k in spent.keys():
			InventoryManager.add_to(container_id, String(k), int(spent[k]))
		return {"ok": false, "message": "资金扣款失败"}
	h["level"] = lv + 1
	hives_changed.emit()
	return {"ok": true, "message": "蜂箱升级为%s" % String(next_def.get("name", "新蜂箱")),
		"level": lv + 1, "spent_gold": gold, "spent_items": spent}


# ---------------------------------------------------------------- 花源扫描
func _footprint_rect(cell: Vector2i) -> Rect2i:
	var def: Dictionary = BuildingManager.defs.get("beehive", {}) if is_instance_valid(BuildingManager) else {}
	var size: Array = def.get("size", [2, 2])
	return Rect2i(cell, Vector2i(maxi(1, int(size[0])), maxi(1, int(size[1]))))


## 切比雪夫距离：围绕蜂箱占地扩 radius 格的方形范围（半径 6 = 13×13 量级）
func _cell_in_range(cell: Vector2i, hive_cell: Vector2i, radius: int) -> bool:
	var fp := _footprint_rect(hive_cell)
	return cell.x >= fp.position.x - radius and cell.x < fp.end.x + radius \
		and cell.y >= fp.position.y - radius and cell.y < fp.end.y + radius


func _has_bloom_stage(crop_id: String, growth: float) -> bool:
	var def := CropManager.get_def(crop_id)
	if def.is_empty():
		return false
	if growth >= 0.999:
		return true
	var stage := CropManager.stage_name(growth, def)
	for kw in (config.get("flora_stage_keywords", []) as Array):
		if stage.find(String(kw)) >= 0:
			return true
	return false


## 返回 {sources:[{key,kind,id,name,cell,points}], points:int, types:int}
## 同一种花源只计一次（作物按种、果树按种、野花按觅食点 item），多种花源才提升多样性系数。
func _scan_flora(hive_cell: Vector2i) -> Dictionary:
	ensure_loaded()
	var radius := flora_radius()
	var fp_weights: Dictionary = config.get("flora_points", {})
	var points_cfg := {"crop": int(fp_weights.get("crop", 1)), "orchard": int(fp_weights.get("orchard", 3)), "forage": int(fp_weights.get("forage", 1))}
	var seen: Dictionary = {}
	var sources: Array = []
	var total := 0
	# 1) 作物：土壤里的开花/成熟阶段作物
	if is_instance_valid(SoilManager):
		for raw_key in SoilManager.cells.keys():
			var cell: Vector2i = raw_key
			if not _cell_in_range(cell, hive_cell, radius):
				continue
			var scell: Variant = SoilManager.cells[raw_key]
			var cid := String(scell.crop_id) if scell != null else ""
			if cid == "":
				continue
			var growth := float(scell.growth) if scell != null else 0.0
			if not _has_bloom_stage(cid, growth):
				continue
			var key := "crop:%s" % cid
			if seen.has(key):
				continue
			seen[key] = true
			var pts := int(points_cfg["crop"])
			total += pts
			sources.append({"key": key, "kind": "crop", "id": cid, "name": InventoryManager.item_name("crop_" + cid), "cell": cell, "points": pts})
	# 2) 果园：成熟/挂果的果树与灌木（幼苗不算花源）
	if is_instance_valid(OrchardManager):
		for raw_k in OrchardManager.plants.keys():
			var parts := String(raw_k).split(",")
			if parts.size() != 2:
				continue
			var ocell := Vector2i(int(parts[0]), int(parts[1]))
			if not _cell_in_range(ocell, hive_cell, radius):
				continue
			if not OrchardManager.is_mature(ocell):
				continue
			var pdef: Dictionary = OrchardManager.plant_at(ocell)
			var pid := String(pdef.get("id", ""))
			if pid == "":
				continue
			var okey := "orchard:%s" % pid
			if seen.has(okey):
				continue
			seen[okey] = true
			var opts := int(points_cfg["orchard"])
			total += opts
			var pd := OrchardManager.plant_def(pid)
			sources.append({"key": okey, "kind": "orchard", "id": pid, "name": String(pd.get("name", pid)), "cell": ocell, "points": opts})
	# 3) 野生花源/觅食点
	if is_instance_valid(ForageManager):
		var flower_items: Array = config.get("forage_flower_items", [])
		for raw_n in ForageManager.nodes:
			var n: Dictionary = raw_n
			var item := String(n.get("item", ""))
			if not flower_items.has(item):
				continue
			var raw_cell: Variant = n.get("cell", null)
			var fcell := Vector2i.ZERO
			if raw_cell is Vector2i:
				fcell = raw_cell
			elif raw_cell is Vector2:
				fcell = Vector2i((raw_cell as Vector2).floor())
			elif typeof(raw_cell) == TYPE_ARRAY and (raw_cell as Array).size() >= 2:
				fcell = Vector2i(int(raw_cell[0]), int(raw_cell[1]))
			else:
				continue
			if not _cell_in_range(fcell, hive_cell, radius):
				continue
			var fkey := "forage:%s" % item
			if seen.has(fkey):
				continue
			seen[fkey] = true
			var fpts := int(points_cfg["forage"])
			total += fpts
			sources.append({"key": fkey, "kind": "forage", "id": item, "name": InventoryManager.item_name(item), "cell": fcell, "points": fpts})
	sources.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if String(a["kind"]) != String(b["kind"]):
			return String(a["kind"]) < String(b["kind"])
		return String(a["id"]) < String(b["id"]))
	return {"sources": sources, "points": total, "types": sources.size()}


func flora_report(hive_id: String) -> Dictionary:
	if not hives.has(hive_id):
		return {}
	var info := hive_info(hive_id)
	return {
		"hive_id": hive_id,
		"cell": info.get("cell", Vector2i.ZERO),
		"radius": flora_radius(),
		"sources": info.get("sources", []),
		"source_points": int(info.get("source_points", 0)),
		"diversity_count": int(info.get("diversity_count", 0)),
		"diversity_factor": float(info.get("diversity_factor", 1.0)),
	}


func _diversity_factor(types: int) -> float:
	var bonuses: Dictionary = config.get("diversity_bonus", {})
	var targets: Array = []
	for k in bonuses.keys():
		targets.append(int(String(k)))
	targets.sort()
	var bonus := 0.0
	for t in targets:
		if types >= int(t):
			bonus = float(bonuses[str(t)])
	return 1.0 + bonus


func _weather_factor() -> float:
	var idx := clampi(WeatherManager.weather, 0, 3) if is_instance_valid(WeatherManager) else 0
	var keys: Array = config.get("weather_keys", ["sunny", "cloudy", "rain", "storm"])
	if idx >= keys.size():
		return 1.0
	var factors: Dictionary = config.get("weather_factors", {})
	return float(factors.get(String(keys[idx]), 1.0))


func _season_factor() -> float:
	var idx := clampi(TimeManager.season, 0, 3) if is_instance_valid(TimeManager) else 0
	var keys: Array = config.get("season_keys", ["spring", "summer", "autumn", "winter"])
	if idx >= keys.size():
		return 1.0
	var factors: Dictionary = config.get("season_factors", {})
	return float(factors.get(String(keys[idx]), 1.0))


# ---------------------------------------------------------------- 每日结算 / 时间推进
func _last_boundary_at_or_before(world_minutes: int) -> int:
	var hour := int(config.get("tick_hour", 7))
	var tick := hour * 60
	var diff := world_minutes - tick
	var n := int(floor(float(diff) / 1440.0))
	return n * 1440 + tick


func _last_boundary_before(world_minutes: int) -> int:
	var tick := int(config.get("tick_hour", 7)) * 60
	var cur := _last_boundary_at_or_before(world_minutes)
	if cur >= world_minutes:
		cur -= 1440
	return cur


## 推进到指定世界分钟：补算所有到点（每日 07:00）的蜂箱结算；幂等。
## 生产运行时由 minute_advanced 每分钟调用；跳时间、读档和测试也可直接调用。
func advance_to(world_minutes: int) -> void:
	ensure_loaded()
	if not config.has("hive_levels"):
		return
	if hives.is_empty():
		_last_advanced_to = maxi(_last_advanced_to, world_minutes)
		return
	var any := false
	for hid in hive_ids():
		var h: Dictionary = hives[hid]
		var last_tick := int(h.get("last_tick_minute", -9999))
		if last_tick == -9999:
			last_tick = _last_boundary_at_or_before(TimeManager.get_world_minutes_total() if world_minutes <= 0 else world_minutes)
			h["last_tick_minute"] = last_tick
			continue
		var guard := 0
		while last_tick + 1440 <= world_minutes and guard < 10000:
			last_tick += 1440
			h["last_tick_minute"] = last_tick
			_daily_tick(h, last_tick)
			any = true
			guard += 1
	_last_advanced_to = maxi(_last_advanced_to, world_minutes)
	if any:
		hives_changed.emit()


## 单蜂箱指定一天的结算（也供测试按日期逐日验证）
func _daily_tick(h: Dictionary, tick_minute: int) -> void:
	var ld := level_def(int(h.get("level", 1)))
	if ld.is_empty():
		return
	var sf := _season_factor()
	if sf <= 0.0:
		# 冬季休眠：不产蜜、不耗蜜、健康不变、周期不推进
		return
	var cell := _cell_from_state(h)
	var scan := _scan_flora(cell)
	var wf := _weather_factor()
	var diversity_factor := _diversity_factor(int(scan.get("types", 0)))
	var raw_gain := float(scan.get("points", 0)) * wf * sf * diversity_factor
	var cap := float(ld.get("nectar_cap", 12))
	var nectar := float(h.get("nectar", 0.0))
	var collected := minf(raw_gain, maxf(0.0, cap - nectar))
	nectar = clampf(nectar + collected, 0.0, cap)
	var maintenance := float(config.get("nectar_maintenance", 1))
	var health := int(h.get("health", _initial_health()))
	var zero_days := int(h.get("zero_days", 0))
	if raw_gain >= maintenance:
		nectar = maxf(0.0, nectar - maintenance)
		health = mini(health_max(), health + int(config.get("health_daily_gain", 4)))
		zero_days = 0
	else:
		if zero_days < int(config.get("zero_days_stop", 2)):
			health = maxi(health_min(), health - int(config.get("health_daily_loss", 3)))
			zero_days += 1
	h["nectar"] = nectar
	h["health"] = health
	h["zero_days"] = zero_days

	var settled_block := false
	if int(h.get("settle_days_left", 0)) > 0:
		h["settle_days_left"] = int(h.get("settle_days_left", 0)) - 1
		settled_block = true

	var cycle_minutes := maxi(1, int(ld.get("cycle_hours", 48))) * 60
	var progress := int(h.get("cycle_progress_minutes", 0)) + 1440
	progress = mini(progress, cycle_minutes)
	h["cycle_progress_minutes"] = progress
	var pending: Dictionary = h.get("pending", {})
	if pending.is_empty():
		pending = {"cycles": 0, HONEY: 0, BEESWAX: 0, ROYAL_JELLY: 0}
		h["pending"] = pending
	if settled_block:
		return
	var pending_cap := int(ld.get("pending_cycles", 2))
	if progress >= cycle_minutes and int(pending.get("cycles", 0)) < pending_cap:
		var cost := float(ld.get("nectar_cost", 6))
		if nectar + 0.0001 >= cost:
			nectar -= cost
			h["nectar"] = maxf(0.0, nectar)
			pending[HONEY] = int(pending.get(HONEY, 0)) + int(ld.get("honey", 0))
			pending[BEESWAX] = int(pending.get(BEESWAX, 0)) + int(ld.get("beeswax", 0))
			var cycle_count := int(h.get("cycle_count", 0)) + 1
			h["cycle_count"] = cycle_count
			var rj_yield := int(ld.get("royal_jelly", 0))
			if rj_yield > 0:
				var min_health := int(ld.get("royal_jelly_min_health", 80))
				var every := maxi(1, int(ld.get("royal_jelly_every_cycles", 2)))
				if health >= min_health and cycle_count % every == 0:
					pending[ROYAL_JELLY] = int(pending.get(ROYAL_JELLY, 0)) + rj_yield
			pending["cycles"] = int(pending.get("cycles", 0)) + 1
			h["cycle_progress_minutes"] = maxi(0, progress - cycle_minutes)
			stats["cycles"] = int(stats.get("cycles", 0)) + 1


# ---------------------------------------------------------------- 品质与收获
func quality_score(hid: String) -> float:
	if not hives.has(hid):
		return 0.0
	var h: Dictionary = hives[hid]
	var cell := _cell_from_state(h)
	var scan := _scan_flora(cell)
	var qs: Dictionary = config.get("quality_score", {})
	var wf := _weather_factor()
	var score := float(h.get("health", 0)) * float(qs.get("health", 0.5)) \
		+ float(int(scan.get("types", 0))) * float(qs.get("diversity", 6.0)) \
		+ float(int(h.get("level", 1))) * float(qs.get("level", 8.0)) \
		+ wf * float(qs.get("weather_max", 8.0))
	return score


func estimate_quality(hid: String) -> String:
	var score := quality_score(hid)
	var thresholds: Dictionary = config.get("quality_thresholds", {})
	var pairs: Array = []
	for k in thresholds.keys():
		pairs.append([int(thresholds[k]), String(k)])
	pairs.sort_custom(func(a: Array, b: Array) -> bool:
		return int(a[0]) > int(b[0]))
	for p in pairs:
		if score + 0.0001 >= float(p[0]):
			return String(p[1])
	return "common"


func quality_name(q: String) -> String:
	var names: Dictionary = config.get("quality_names", {})
	return String(names.get(q, q))


func preview_harvest(hid: String) -> Dictionary:
	if not hives.has(hid):
		return {"ok": false, "message": "没有这个蜂箱", "items": {}, "cycles": 0}
	var h: Dictionary = hives[hid]
	var pending: Dictionary = h.get("pending", {})
	var cycles := int(pending.get("cycles", 0))
	var items := {HONEY: int(pending.get(HONEY, 0)), BEESWAX: int(pending.get(BEESWAX, 0)), ROYAL_JELLY: int(pending.get(ROYAL_JELLY, 0))}
	var q := estimate_quality(hid)
	var store_ok := _can_harvest_into("bag", items)
	return {
		"ok": cycles > 0,
		"message": "" if cycles > 0 else "蜂箱里还没有可收获的蜂产品",
		"items": items,
		"cycles": cycles,
		"quality": q,
		"quality_name": quality_name(q),
		"quality_score": quality_score(hid),
		"can_store": store_ok,
		"container_id": "bag",
	}


func _can_harvest_into(cid: String, items: Dictionary) -> bool:
	var c = InventoryManager.get_container(cid)
	if c == null:
		return false
	for iid in items.keys():
		var n := int(items[iid])
		if n <= 0:
			continue
		if not InventoryManager.can_add_to(cid, String(iid), n):
			return false
	# 多看一步：多个新物品种同时占新格时，逐项 can_add_to 会高估剩余格位
	var extra := 0
	for iid in items.keys():
		var n2 := int(items[iid])
		if n2 <= 0:
			continue
		var have: int = c.count(String(iid))
		var before: int = int(ceil(float(have) / float(c.stack_limit))) if have > 0 else 0
		var after: int = int(ceil(float(have + n2) / float(c.stack_limit)))
		extra += after - before
	return c.used_slot_units() + extra <= c.slots


func harvest_hive(hid: String, container_id: String = "bag") -> Dictionary:
	if not hives.has(hid):
		return {"ok": false, "message": "没有这个蜂箱", "gained": {}}
	var h: Dictionary = hives[hid]
	var pending: Dictionary = h.get("pending", {})
	var cycles := int(pending.get("cycles", 0))
	if cycles <= 0:
		return {"ok": false, "message": "蜂箱里还没有可收获的蜂产品", "gained": {}}
	var items := {HONEY: int(pending.get(HONEY, 0)), BEESWAX: int(pending.get(BEESWAX, 0)), ROYAL_JELLY: int(pending.get(ROYAL_JELLY, 0))}
	var non_empty := {}
	for iid in items.keys():
		if int(items[iid]) > 0:
			non_empty[iid] = int(items[iid])
	if non_empty.is_empty():
		return {"ok": false, "message": "蜂箱里没有产物", "gained": {}}
	if not _can_harvest_into(container_id, non_empty):
		return {"ok": false, "message": "背包放不下这批蜂产品，先腾出格位再收获", "gained": {}}
	var q := estimate_quality(hid)
	var now := TimeManager.get_world_minutes_total()
	var added: Dictionary = {}
	for iid in non_empty.keys():
		var got := InventoryManager.add_batch_to(container_id, String(iid), int(non_empty[iid]), now, "beehive", q)
		if got != int(non_empty[iid]):
			# 防御性回滚：预检已保证空间，理论不可达
			for k in added.keys():
				InventoryManager.remove_from(container_id, String(k), int(added[k]))
			return {"ok": false, "message": "入库失败，请检查背包空间", "gained": {}}
		added[String(iid)] = got
	h["pending"] = {"cycles": 0, HONEY: 0, BEESWAX: 0, ROYAL_JELLY: 0}
	h["last_harvest_minute"] = now
	stats["harvests"] = int(stats.get("harvests", 0)) + 1
	if CodexManager != null:
		CodexManager.discover("knowledge", "knowledge_apiary_basics", "取蜜")
		CodexManager.discover("knowledge", "knowledge_bee_products", "取蜜")
	var totals: Dictionary = stats.get("harvested", {})
	for iid in added.keys():
		totals[iid] = int(totals.get(iid, 0)) + int(added[iid])
	stats["harvested"] = totals
	# 取蜜同时算「第一次得到这种东西」，蜂产品相关的厨房食谱从这里解锁
	if added.has(HONEY):
		KitchenManager.note_harvest(HONEY, int(added[HONEY]))
	if added.has(ROYAL_JELLY):
		KitchenManager.note_harvest(ROYAL_JELLY, int(added[ROYAL_JELLY]))
	var res := {"ok": true, "message": "收获了蜂产品", "gained": added, "quality": q, "quality_name": quality_name(q), "cycles": cycles}
	hives_changed.emit()
	hive_harvested.emit(hid, res.duplicate(true))
	return res


# ---------------------------------------------------------------- 授粉接口（v1.42 接入作物/果园）
func pollination_quality_bonus(cell: Vector2i) -> float:
	ensure_loaded()
	if _season_factor() <= 0.0:
		return 0.0
	var need := int(config.get("pollination_health_min", 60))
	var bonuses: Dictionary = config.get("pollination_bonus", {"1": 0.04, "2": 0.08, "3": 0.12})
	var best := 0.0
	for hid in hives.keys():
		var h: Dictionary = hives[hid]
		if int(h.get("health", 0)) < need:
			continue
		if not _cell_in_range(cell, _cell_from_state(h), flora_radius()):
			continue
		var lv := clampi(int(h.get("level", 1)), 1, 3)
		best = maxf(best, float(bonuses.get(str(lv), 0.0)))
	return best


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	ensure_loaded()
	return {
		"version": 1,
		"hives": hives.duplicate(true),
		"stats": stats.duplicate(true),
	}


func deserialize(d: Dictionary) -> Dictionary:
	ensure_loaded()
	var warnings: Array = []
	hives.clear()
	var clean_stats := _empty_stats()
	var raw_hives: Variant = d.get("hives", {})
	if typeof(raw_hives) == TYPE_DICTIONARY:
		for raw_id in (raw_hives as Dictionary).keys():
			var hid := String(raw_id)
			if hid == "":
				warnings.append("空蜂箱 id 已丢弃")
				continue
			if hives.size() >= max_hives():
				warnings.append("超过蜂箱上限 %s 已丢弃" % hid)
				continue
			var raw: Variant = (raw_hives as Dictionary)[raw_id]
			if typeof(raw) != TYPE_DICTIONARY:
				warnings.append("蜂箱 %s 数据非法，已丢弃" % hid)
				continue
			var src: Dictionary = raw
			var h := _sanitize_hive(hid, src)
			if h.is_empty():
				warnings.append("蜂箱 %s 无法修复，已丢弃" % hid)
				continue
			hives[hid] = h
	var raw_stats: Variant = d.get("stats", {})
	if typeof(raw_stats) == TYPE_DICTIONARY:
		var rs: Dictionary = raw_stats
		clean_stats["harvests"] = maxi(0, int(rs.get("harvests", 0)))
		clean_stats["cycles"] = maxi(0, int(rs.get("cycles", 0)))
		var rh: Variant = rs.get("harvested", {})
		if typeof(rh) == TYPE_DICTIONARY:
			var out: Dictionary = {}
			for iid in PRODUCT_IDS:
				var v := maxi(0, int((rh as Dictionary).get(iid, 0)))
				if v > 0:
					out[iid] = v
			clean_stats["harvested"] = out
	stats = clean_stats
	_last_advanced_to = TimeManager.get_world_minutes_total() if is_instance_valid(TimeManager) else 0
	# 读档幂等补算：只处理存档里尚未到点的 07:00，不重复结算
	if not hives.is_empty():
		advance_to(_last_advanced_to)
	hives_changed.emit()
	return {"ok": true, "warnings": warnings}


func _sanitize_hive(hid: String, src: Dictionary) -> Dictionary:
	var lv := clampi(int(src.get("level", 1)), 1, max_level())
	var ld := level_def(lv)
	if ld.is_empty():
		return {}
	var cell := _cell_from_state(src)
	var cap := float(ld.get("nectar_cap", 12))
	var pending_src: Variant = src.get("pending", {})
	var p: Dictionary = pending_src if typeof(pending_src) == TYPE_DICTIONARY else {}
	var pcyc := clampi(int(p.get("cycles", src.get("pending_cycles", 0))), 0, int(ld.get("pending_cycles", 2)))
	var pending := {
		"cycles": pcyc,
		HONEY: clampi(int(p.get(HONEY, 0)), 0, 99999),
		BEESWAX: clampi(int(p.get(BEESWAX, 0)), 0, 99999),
		ROYAL_JELLY: clampi(int(p.get(ROYAL_JELLY, 0)), 0, 99999),
	}
	if pcyc <= 0:
		pending[HONEY] = 0
		pending[BEESWAX] = 0
		pending[ROYAL_JELLY] = 0
	var cycle_minutes := maxi(1, int(ld.get("cycle_hours", 48))) * 60
	return {
		"id": hid,
		"cell": [cell.x, cell.y],
		"level": lv,
		"health": clampi(int(src.get("health", _initial_health())), health_min(), health_max()),
		"nectar": clampf(float(src.get("nectar", 0.0)), 0.0, cap),
		"zero_days": clampi(int(src.get("zero_days", 0)), 0, 99),
		"settle_days_left": clampi(int(src.get("settle_days_left", 0)), 0, 99),
		"cycle_progress_minutes": clampi(int(src.get("cycle_progress_minutes", 0)), 0, cycle_minutes),
		"cycle_count": maxi(0, int(src.get("cycle_count", 0))),
		"pending": pending,
		"last_tick_minute": int(src.get("last_tick_minute", _last_boundary_at_or_before(TimeManager.get_world_minutes_total()))),
		"last_harvest_minute": int(src.get("last_harvest_minute", -1)),
	}


## 新游戏 / 测试复位：清空蜂箱、统计和时间锚点
func reset() -> void:
	ensure_loaded()
	hives.clear()
	stats = _empty_stats()
	_last_advanced_to = TimeManager.get_world_minutes_total() if is_instance_valid(TimeManager) else 0


func reset_new_game() -> void:
	reset()


## 读档后对账：世界里有蜂箱实例但存档块缺失时补登记；已有状态不动。
func reconcile_buildings() -> void:
	if not is_instance_valid(BuildingManager):
		return
	for inst in BuildingManager.instances:
		if inst is FacilityInstance and inst.definition_id == "beehive" and not hives.has(inst.instance_id):
			if hives.size() < max_hives():
				_add_hive_state(inst.instance_id, inst.cell)


func total_pending_cycles() -> int:
	var n := 0
	for hid in hives.keys():
		var p: Dictionary = (hives[hid] as Dictionary).get("pending", {})
		n += int(p.get("cycles", 0))
	return n