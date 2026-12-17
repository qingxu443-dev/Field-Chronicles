extends Node
## CropManager —— 作物定义、生长模型、阶段判定与收获结算
## 生长由 SimulationScheduler 集中驱动，每株作物不跑独立模拟

signal crop_stage_changed(cell: Vector2i, stage: int)

const CROPS_PATH := "res://data/crops.json"

var defs: Dictionary = {}     # crop_id -> 定义
var order: Array[String] = []


func _ready() -> void:
	_load()


func _load() -> void:
	var f := FileAccess.open(CROPS_PATH, FileAccess.READ)
	if f == null:
		push_error("无法读取 crops.json")
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_ARRAY:
		push_error("crops.json 格式错误")
		return
	order.clear()
	defs.clear()
	for entry in data:
		var id := String(entry["id"])
		# JSON 数字会解析成 float，季节与产量统一成 int，避免 has() 比较失配
		var seasons_in: Array = entry.get("season", [])
		var seasons: Array[int] = []
		for s in seasons_in:
			seasons.append(int(s))
		entry["season"] = seasons
		var y_in: Array = entry.get("yield", [1, 2])
		entry["yield"] = [int(y_in[0]), int(y_in[1])]
		entry["art"] = int(entry.get("art", 0))
		entry["grow_days"] = float(entry.get("grow_days", 5.0))
		entry["seed_price"] = int(entry.get("seed_price", 10))
		entry["sell_price"] = int(entry.get("sell_price", 10))
		defs[id] = entry
		order.append(id)


func get_def(crop_id: String) -> Dictionary:
	return defs.get(crop_id, {})


func get_seed_item(crop_id: String) -> String:
	return "seed_" + crop_id


func get_produce_item(crop_id: String) -> String:
	return "crop_" + crop_id


## 温室里的地块不看季节；cell 传 (-1,-1) 表示不指定地块（老调用保持原语义）
func can_plant_season(crop_id: String, cell: Vector2i = Vector2i(-1, -1)) -> bool:
	var def := get_def(crop_id)
	if def.is_empty():
		return false
	if cell.x >= 0 and cell.y >= 0 and SoilManager.in_greenhouse(cell):
		return true
	var seasons: Array = def.get("season", [])
	return seasons.has(TimeManager.season)


## 阶段序号（0 = 播种 … n-1 = 成熟）
func stage_index(growth: float, def: Dictionary) -> int:
	var stages: Array = def.get("stages", [])
	var idx := 0
	for i in stages.size():
		if growth >= float(stages[i].get("at", 0.0)) - 0.0001:
			idx = i
	return idx


func stage_name(growth: float, def: Dictionary) -> String:
	var stages: Array = def.get("stages", [])
	if stages.is_empty():
		return "-"
	return String(stages[stage_index(growth, def)].get("name", "-"))


func is_mature(cell_obj) -> bool:
	if cell_obj == null or cell_obj.crop_id == "":
		return false
	return cell_obj.growth >= 0.999


func temperature_factor(def: Dictionary, temp: float) -> float:
	var lo := float(def.get("temp_min", 5.0))
	var hi := float(def.get("temp_max", 30.0))
	if temp >= lo and temp <= hi:
		return 1.0
	var dist := (lo - temp) if temp < lo else (temp - hi)
	if dist > 12.0:
		return 0.08
	if dist > 6.0:
		return 0.35
	return 0.65


func moisture_factor(cell_obj, def: Dictionary) -> float:
	var need := float(def.get("water_need", 0.45))
	var ratio: float = float(cell_obj.moisture) / maxf(need, 0.05)
	var base := 1.0
	if ratio < 0.35:
		base = 0.2
	elif ratio < 0.7:
		base = 0.55
	elif ratio < 1.0:
		base = 0.85
	elif cell_obj.moisture > 0.96 and cell_obj.soil_type == "clay":
		base = 0.8
	var wf := float(cell_obj.variety_water_factor) if cell_obj != null else 1.0
	return minf(base * wf, 1.05)


## 单个格子本次 tick 的生长增量（0..1 的生长进度）
func growth_delta(cell_obj, def: Dictionary, minutes: float, temp: float) -> float:
	var grow_days := maxf(float(def.get("grow_days", 5.0)), 0.5)
	var rate := 1.0 / (grow_days * 1440.0)
	var tf := temperature_factor(def, temp)
	var mf := moisture_factor(cell_obj, def)
	var soil_def := SoilManager.get_soil_def(cell_obj)
	var sf := float(soil_def.get("growth", 1.0))
	# P4：生长速度由 N/P/K 最缺项决定，再叠加轮作系数；旧的单一 fertility 只留给存档兼容
	var nf := SoilManager.nutrient_factor(cell_obj, def)
	var rf := SoilManager.rotation_factor_for(cell_obj, def)
	var bf := float(cell_obj.variety_growth_factor) if cell_obj != null else 1.0
	return minutes * rate * tf * mf * sf * nf * rf * bf


## 集中生长：返回发生阶段变化的格子列表
func grow_pass(minutes: float, temp: float) -> Array:
	var changed: Array = []
	for c in SoilManager.cells.values():
		if c.crop_id == "" or c.growth >= 1.0:
			continue
		var def := get_def(c.crop_id)
		if def.is_empty():
			continue
		# 多年生香草（迷迭香/百里香/薄荷/欧芹）走休眠：不在适宜季时停长但留株。
		# 其他作物保持旧行为，避免改动已发布手感。
		if String(def.get("season_end_behavior", "retain")) == "retain_dormant" \
				and not SoilManager.in_greenhouse(c.cell):
			var seasons: Array = def.get("season", [])
			var fits := false
			for v in seasons:
				if int(v) == TimeManager.season:
					fits = true
					break
			if not fits:
				continue
		var before := stage_index(c.growth, def)
		var cell_temp := temp
		if SoilManager.in_greenhouse(c.cell):
			cell_temp = maxf(temp, SoilManager.greenhouse_temp_floor)
		var delta := growth_delta(c, def, minutes, cell_temp)
		if delta <= 0.0:
			continue
		c.growth = minf(c.growth + delta, 1.0)
		# 养分按生长进度比例扣除（整季吸收量 × 增量），收获时不再二次扣
		SoilManager.consume_growth(c, def, delta)
		var after := stage_index(c.growth, def)
		if after != before:
			changed.append(c.cell)
			crop_stage_changed.emit(c.cell, after)
	return changed


## 收获结算：返回 {"item": String, "amount": int}
## silent=true 时不播收割音效（自动收割机一次收多格，逐格响会叠成噪声）。
func harvest(cell_obj, silent: bool = false) -> Dictionary:
	if cell_obj == null or cell_obj.crop_id == "" or cell_obj.growth < 0.999:
		return {}
	var def := get_def(cell_obj.crop_id)
	var y: Array = def.get("yield", [1, 2])
	var lo := int(y[0])
	var hi := int(y[1])
	var nutrient := SoilManager.nutrient_factor(cell_obj, def)
	var scale := clampf((0.75 + 0.35 * cell_obj.fertility) * (0.8 + 0.2 * nutrient), 0.6, 1.4)
	var crop_id := String(cell_obj.crop_id)
	var variety_id := String(cell_obj.variety_id) if cell_obj != null else ""
	scale *= float(cell_obj.variety_yield_factor) if cell_obj != null else 1.0
	var amount := maxi(1, int(round(randf_range(float(lo), float(hi)) * scale)))
	var item := get_produce_item(crop_id)
	# 多轮采收：甜椒、黄瓜、西葫芦、四季豆、罗勒、多年生香草收完留株，
	# 回退到 regrow_start 再长一轮；轮数到顶或本该单次收获才清掉。
	# 以前这里无条件 clear_crop，等于把"多次采收"写成了"只有一次"。
	var pattern := String(def.get("harvest_pattern", "single"))
	var rounds_max := maxi(int(def.get("max_harvests_per_season", 1)), 1)
	var round_now := int(cell_obj.harvest_round)
	if pattern == "regrow" and round_now + 1 < rounds_max:
		cell_obj.harvest_round = round_now + 1
		cell_obj.growth = clampf(float(def.get("regrow_start", 0.6)), 0.2, 0.95)
		SoilManager.cell_changed.emit(cell_obj.cell)
	else:
		SoilManager.clear_crop(cell_obj.cell)
	# 收割时小概率自然授粉，给种子谱系增加新后代
	BreedingManager.harvest_pollination(crop_id, variety_id)
	# 品质：品种产量/耐储 + 地块肥力 + 种性稳定度共同决定；耐储系数同时写进批次，影响腐败
	var vkeep := BreedingManager.keeping_multiplier(variety_id)
	var vsum := BreedingManager.trait_summary(variety_id)
	var fert := float(cell_obj.fertility)
	var score := (float(cell_obj.variety_yield_factor) - 1.0) * 1.2 + (vkeep - 1.0) * 0.9 \
		+ (fert - 0.55) * 0.35 + (0.10 if bool(vsum.get("stable", false)) else 0.0)
	# 蜂箱授粉（v1.42.0）：半径内蜂群健康才加，按最高蜂箱等级 +4%/+8%/+12%，多箱不叠加
	if BeekeepingManager != null:
		score += BeekeepingManager.pollination_quality_bonus(cell_obj.cell)
	var grade := "common"
	if score >= 0.42:
		grade = "prime"
	elif score >= 0.12:
		grade = "fine"
	if not silent:
		AudioManager.play_sfx("sfx.farming.harvest")
	return {"item": item, "amount": amount, "quality": grade, "keeping": vkeep, "variety_id": variety_id}


## 季末结算：离开适宜季节后
## - withers：一年生作物直接枯萎（清株，地还在）；
## - retain_dormant：多年生香草保留植株，本季采收轮数归零，下一适宜季节继续长；
## - retain：旧作物维持原样（不改变既有行为）。
func on_season_started(season: int) -> Dictionary:
	var withered := 0
	var reset := 0
	for c in SoilManager.cells.values():
		if String(c.crop_id) == "":
			continue
		var def := get_def(String(c.crop_id))
		if def.is_empty():
			continue
		var seasons: Array = def.get("season", [])
		var fits := false
		for v in seasons:
			if int(v) == season:
				fits = true
				break
		if fits:
			continue
		match String(def.get("season_end_behavior", "retain")):
			"withers":
				SoilManager.clear_crop(c.cell)
				withered += 1
			"retain_dormant":
				c.harvest_round = 0
				reset += 1
			_:
				pass
	return {"withered": withered, "dormant": reset}


func get_stage_count(crop_id: String) -> int:
	return (get_def(crop_id).get("stages", []) as Array).size()
