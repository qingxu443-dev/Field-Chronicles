extends Node
## BreedingManager —— P4b 育种/种子谱系核心。
## 每个品种是同一作物的稳定基因型记录；玩家可为每种作物指定当前播种品种。
## 等位基因小写为基础，大写为提高；性状直接进入 CropManager 的生长/产量/耐旱计算。
## 自然授粉有概率产生新谱系；人工杂交由 UI/测试调用 cross()。

signal varieties_changed

const DATA_PATH := "res://data/breeding.json"
const SCHEMA_VERSION := 1
const BASE_PREFIX := "base:"

var loci: Array = []
var base_genotype: Dictionary = {}
var mutation_chance := 0.03
var natural_cross_chance := 0.08
## 育种空间：配置里的 max_varieties 表示"除初始品种之外还能再育出几个"。
## 作物从 12 种扩到 29 种后，若仍按总数 24 封顶，一开局就顶满，自交一次都做不了。
var max_varieties := 24
var max_generation := 6
var stable_generation := 4
var varieties: Dictionary = {}
var active_by_crop: Dictionary = {}
var rng := RandomNumberGenerator.new()
var _factor_cache: Dictionary = {}


func _ready() -> void:
	rng.seed = 20261214
	_load_defs()
	reset_new_game()


func _load_defs() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("breeding.json 无法解析")
		return
	var d: Dictionary = parsed
	loci = (d.get("loci", []) as Array).duplicate(true)
	base_genotype = (d.get("base_genotype", {}) as Dictionary).duplicate(true)
	mutation_chance = float(d.get("mutation_chance", 0.03))
	natural_cross_chance = float(d.get("natural_cross_chance", 0.08))
	max_varieties = int(d.get("max_varieties", 24))
	max_generation = int(d.get("max_generation", 6))
	stable_generation = int(d.get("stable_generation", 4))


func _base_variety(crop_id: String) -> Dictionary:
	var id := BASE_PREFIX + crop_id
	var name := String(CropManager.get_def(crop_id).get("name", crop_id))
	return {
		"id": id,
		"crop_id": crop_id,
		"name": name + "·原种",
		"generation": 0,
		"parents": [],
		"lineage": [id],
		"loci": base_genotype.duplicate(true),
		"created_day": 0,
		"stable": true,
		"founder": true,
	}


func reset_new_game() -> void:
	_factor_cache.clear()
	varieties.clear()
	active_by_crop.clear()
	for crop_id in CropManager.order:
		var v := _base_variety(crop_id)
		varieties[String(v["id"])] = v
		active_by_crop[crop_id] = String(v["id"])
	varieties_changed.emit()


## 迁移专用：只生成原种，绝不复制当前局已育成品种。
func base_serialize() -> Dictionary:
	var arr: Array = []
	var active: Dictionary = {}
	for crop_id in CropManager.order:
		var v := _base_variety(crop_id)
		arr.append(v)
		active[crop_id] = String(v["id"])
	return {"schema_version": SCHEMA_VERSION, "varieties": arr, "active_by_crop": active}


func variety(id: String) -> Dictionary:
	return varieties.get(id, {})


func varieties_for_crop(crop_id: String) -> Array:
	var out: Array = []
	for v in varieties.values():
		if String((v as Dictionary).get("crop_id", "")) == crop_id:
			out.append(v)
	out.sort_custom(func(a, b):
		var ga := int(a.get("generation", 0)); var gb := int(b.get("generation", 0))
		if ga == gb:
			return String(a.get("id", "")) < String(b.get("id", ""))
		return ga > gb)
	return out


func active_variety(crop_id: String) -> String:
	return String(active_by_crop.get(crop_id, BASE_PREFIX + crop_id))


func set_active(variety_id: String) -> Dictionary:
	var v := variety(variety_id)
	if v.is_empty():
		return {"ok": false, "reason": "unknown_variety"}
	active_by_crop[String(v.get("crop_id", ""))] = variety_id
	varieties_changed.emit()
	return {"ok": true, "crop_id": String(v.get("crop_id", "")), "variety_id": variety_id}


## 人工杂交：两个同作物、不同品种；每个位点各取一个等位基因，再随机选一个。
func cross(a_id: String, b_id: String) -> Dictionary:
	var a := variety(a_id)
	var b := variety(b_id)
	if a.is_empty() or b.is_empty():
		return {"ok": false, "reason": "unknown_variety"}
	var crop_id := String(a.get("crop_id", ""))
	if crop_id != String(b.get("crop_id", "")):
		return {"ok": false, "reason": "crop_mismatch"}
	if a_id == b_id:
		return {"ok": false, "reason": "same_variety"}
	var gen := maxi(int(a.get("generation", 0)), int(b.get("generation", 0))) + 1
	if gen > max_generation:
		return {"ok": false, "reason": "generation_limit"}
	if varieties.size() >= variety_cap():
		return {"ok": false, "reason": "variety_limit"}
	var child := _make_child(a, b, gen, false)
	varieties[child["id"]] = child
	_factor_cache.clear()
	varieties_changed.emit()
	return {"ok": true, "variety": child.duplicate(true)}


## 自然授粉：有概率从同作物的另一品种得到后代；没有另一品种时按低概率突变。
## 自交留种：同一品种内部选配，保留亲本基因型并允许低概率突变。
## 当前允许的品种总数 = 初始品种数 + 配置的育种空间
func variety_cap() -> int:
	var base := 0
	for v in varieties.values():
		if int((v as Dictionary).get("generation", 0)) == 0:
			base += 1
	return maxi(base + max_varieties, max_varieties)


func self_pollinate(source_id: String) -> Dictionary:
	var source := variety(source_id)
	if source.is_empty():
		return {"ok": false, "reason": "unknown_variety"}
	if int(source.get("generation", 0)) + 1 > max_generation:
		return {"ok": false, "reason": "generation_limit"}
	if varieties.size() >= variety_cap():
		return {"ok": false, "reason": "variety_limit"}
	var child := _make_child(source, source, int(source.get("generation", 0)) + 1, true)
	varieties[child["id"]] = child
	_factor_cache.clear()
	varieties_changed.emit()
	return {"ok": true, "variety": child.duplicate(true)}


func natural_pollinate(crop_id: String, source_id: String, force: bool = false) -> Dictionary:
	if not force and rng.randf() > natural_cross_chance:
		return {"ok": false, "reason": "no_pollination"}
	var source := variety(source_id)
	if source.is_empty() or String(source.get("crop_id", "")) != crop_id:
		return {"ok": false, "reason": "invalid_source"}
	if varieties.size() >= variety_cap():
		return {"ok": false, "reason": "variety_limit"}
	if int(source.get("generation", 0)) + 1 > max_generation:
		return {"ok": false, "reason": "generation_limit"}
	var pool: Array = []
	for v in varieties_for_crop(crop_id):
		if String(v.get("id", "")) != source_id:
			pool.append(v)
	var partner := source
	if not pool.is_empty():
		partner = pool[rng.randi_range(0, pool.size() - 1)]
	var child := _make_child(source, partner, int(source.get("generation", 0)) + 1, true)
	varieties[child["id"]] = child
	_factor_cache.clear()
	varieties_changed.emit()
	return {"ok": true, "variety": child.duplicate(true), "partner": String(partner.get("id", ""))}


func harvest_pollination(crop_id: String, variety_id: String) -> Dictionary:
	if crop_id == "" or variety_id == "":
		return {"ok": false, "reason": "invalid_source"}
	return natural_pollinate(crop_id, variety_id, false)


func _make_child(a: Dictionary, b: Dictionary, generation: int, allow_mutation: bool) -> Dictionary:
	var child_loci: Dictionary = {}
	for locus in loci:
		var lid := String((locus as Dictionary).get("id", ""))
		var aa: Array = ((a.get("loci", {}) as Dictionary).get(lid, base_genotype.get(lid, [])) as Array)
		var bb: Array = ((b.get("loci", {}) as Dictionary).get(lid, base_genotype.get(lid, [])) as Array)
		var allele_a := String(aa[rng.randi_range(0, maxi(aa.size() - 1, 0))]) if not aa.is_empty() else "?"
		var allele_b := String(bb[rng.randi_range(0, maxi(bb.size() - 1, 0))]) if not bb.is_empty() else "?"
		var pair: Array = [allele_a, allele_b]
		if allow_mutation and rng.randf() < mutation_chance:
			var idx := rng.randi_range(0, 1)
			var alleles: Array = (locus as Dictionary).get("alleles", [])
			if alleles.size() == 2:
				pair[idx] = String(alleles[1] if String(pair[idx]) == String(alleles[0]) else alleles[0])
		pair.sort()
		child_loci[lid] = pair
	var id := _next_id(String(a.get("crop_id", "")))
	var lineage: Array = ((a.get("lineage", []) as Array) + [id])
	if lineage.size() > 6:
		lineage = lineage.slice(lineage.size() - 6)
	return {
		"id": id,
		"crop_id": String(a.get("crop_id", "")),
		"name": "%s·第%d代" % [String(CropManager.get_def(String(a.get("crop_id", ""))).get("name", String(a.get("crop_id", "")))), generation],
		"generation": generation,
		"parents": [String(a.get("id", "")), String(b.get("id", ""))],
		"lineage": lineage,
		"loci": child_loci,
		"created_day": TimeManager.day_index,
		"stable": generation >= stable_generation and _homozygous(child_loci),
	}


func _next_id(crop_id: String) -> String:
	var n := 1
	while varieties.has("%s:%d" % [crop_id, n]):
		n += 1
	return "%s:%d" % [crop_id, n]


func _homozygous(loci_data: Dictionary) -> bool:
	for lid in loci_data:
		var pair: Array = loci_data[lid]
		if pair.size() < 2 or String(pair[0]) != String(pair[1]):
			return false
	return true


func _upper_count(variety_id: String, trait_id: String) -> int:
	var v := variety(variety_id)
	if v.is_empty():
		return 0
	var lid := ""
	for locus in loci:
		if String((locus as Dictionary).get("trait", "")) == trait_id:
			lid = String((locus as Dictionary).get("id", ""))
			break
	if lid == "":
		return 0
	var pair: Array = ((v.get("loci", {}) as Dictionary).get(lid, []) as Array)
	var upper := 0
	for allele in pair:
		var s := String(allele)
		if s.length() > 0 and s == s.to_upper():
			upper += 1
	return upper


func _factors(variety_id: String) -> Dictionary:
	if _factor_cache.has(variety_id):
		return _factor_cache[variety_id]
	var f := {"growth": 1.0, "yield": 1.0, "water": 1.0, "keeping": 1.0}
	var v := variety(variety_id)
	if v.is_empty():
		return f
	var vloc: Dictionary = v.get("loci", {})
	for locus in loci:
		var lid := String((locus as Dictionary).get("id", ""))
		var trait_id := String((locus as Dictionary).get("trait", ""))
		var pair: Array = (vloc.get(lid, []) as Array)
		var upper := 0
		for allele in pair:
			var a := String(allele)
			if a.length() > 0 and a == a.to_upper():
				upper += 1
		if f.has(trait_id):
			f[trait_id] = 1.0 + float(upper) * float((locus as Dictionary).get("per_copy", 0.0))
	_factor_cache[variety_id] = f
	return f


func _factor(variety_id: String, trait_id: String) -> float:
	return float(_factors(variety_id).get(trait_id, 1.0))


func growth_multiplier(variety_id: String) -> float:
	return _factor(variety_id, "growth")


func yield_multiplier(variety_id: String) -> float:
	return _factor(variety_id, "yield")


func water_multiplier(variety_id: String) -> float:
	return _factor(variety_id, "water")


func keeping_multiplier(variety_id: String) -> float:
	return _factor(variety_id, "keeping")


## 收获时把品种记进图鉴；同一品种只记一次，之后累计收获次数
func register_variety_harvest(crop_id: String, variety_id: String) -> void:
	if variety_id == "":
		return
	CodexManager.discover("variety", variety_id, "harvest")
	CodexManager.add_fact("variety", variety_id, "harvest", 1)
	CodexManager.add_fact("crop", crop_id, "variety_harvest", 1)


func trait_summary(variety_id: String) -> Dictionary:
	return {
		"growth": growth_multiplier(variety_id),
		"yield": yield_multiplier(variety_id),
		"water": water_multiplier(variety_id),
		"keeping": keeping_multiplier(variety_id),
		"generation": int(variety(variety_id).get("generation", 0)),
		"stable": bool(variety(variety_id).get("stable", false)),
	}


func serialize() -> Dictionary:
	var arr: Array = []
	for v in varieties.values():
		arr.append((v as Dictionary).duplicate(true))
	return {
		"schema_version": SCHEMA_VERSION,
		"varieties": arr,
		"active_by_crop": active_by_crop.duplicate(true),
	}


func deserialize(d: Dictionary) -> void:
	_factor_cache.clear()
	varieties.clear()
	active_by_crop.clear()
	var arr: Array = d.get("varieties", [])
	for e in arr:
		if typeof(e) != TYPE_DICTIONARY:
			continue
		var v: Dictionary = (e as Dictionary).duplicate(true)
		var id := String(v.get("id", ""))
		var crop_id := String(v.get("crop_id", ""))
		if id == "" or crop_id == "" or not v.has("loci"):
			continue
		varieties[id] = v
	if varieties.is_empty():
		reset_new_game()
		return
	var act: Dictionary = d.get("active_by_crop", {})
	for crop_id in act.keys():
		var id := String(act[crop_id])
		if varieties.has(id):
			active_by_crop[String(crop_id)] = id
	for crop_id in CropManager.order:
		if not active_by_crop.has(crop_id):
			var base := BASE_PREFIX + crop_id
			if varieties.has(base):
				active_by_crop[crop_id] = base
	varieties_changed.emit()
