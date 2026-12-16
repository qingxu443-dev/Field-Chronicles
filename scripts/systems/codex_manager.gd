extends Node
## D8 图鉴服务：只记录「已发现」的事实。
## 未发现的条目一律不返回任何描述与数值（entry() 返回空字典），界面只能显示「尚未研究」。
## 作物/土壤/食谱的条目本体引用各自系统的真实数据，不复制第二份数值；知识条目来自 data/codex.json。

signal codex_changed

const CODEX_PATH := "res://data/codex.json"
const SAVE_BLOCK_VERSION := 1
const KINDS := ["crop", "soil", "recipe", "fish", "knowledge"]

var discovered: Dictionary = {}    # "kind:id" -> {first_day, first_minutes, season, source, facts}
var categories: Array = []         # [{id, name}]
var knowledge: Dictionary = {}     # id -> {title, desc}


func _ready() -> void:
	_load()
	call_deferred("_seed_initial")


func _load() -> void:
	var f := FileAccess.open(CODEX_PATH, FileAccess.READ)
	if f == null:
		push_warning("无法读取 codex.json，图鉴只保留运行时发现")
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("codex.json 格式错误")
		return
	for c in data.get("categories", []):
		if typeof(c) == TYPE_DICTIONARY:
			categories.append({"id": String(c.get("id", "")), "name": String(c.get("name", ""))})
	for k in data.get("knowledge", []):
		if typeof(k) == TYPE_DICTIONARY:
			knowledge[String(k.get("id", ""))] = k


## 开局就已经认识的东西：已解锁的食谱（初始教学）
func _seed_initial() -> void:
	for rid in KitchenManager.recipe_ids():
		var id := String(rid)
		if KitchenManager.is_unlocked(id):
			discover("recipe", id, "初始教学")


func key_of(kind: String, id: String) -> String:
	return "%s:%s" % [kind, id]


func category_name(kind: String) -> String:
	for c in categories:
		if String(c.get("id", "")) == kind:
			return String(c.get("name", kind))
	return kind


# ---------------------------------------------------------------- 发现
func is_discovered(kind: String, id: String) -> bool:
	return discovered.has(key_of(kind, id))


## 首次发现只写一次时间与来源；重复调用不覆盖首次记录，也不重复通知
func discover(kind: String, id: String, source: String = "") -> Dictionary:
	if kind == "" or id == "":
		return {}
	var k := key_of(kind, id)
	if discovered.has(k):
		return discovered[k]
	var rec := {
		"kind": kind,
		"id": id,
		"first_minutes": int(TimeManager.world_minutes_total),
		"first_day": int(TimeManager.day_index),
		"season": int(TimeManager.season),
		"source": source,
		"facts": {},
	}
	discovered[k] = rec
	codex_changed.emit()
	return rec


func record(kind: String, id: String) -> Dictionary:
	return discovered.get(key_of(kind, id), {})


## 记录事实（例如累计收获次数）：只有已经发现的条目才累加
func add_fact(kind: String, id: String, fact: String, amount: int = 1) -> int:
	var rec := record(kind, id)
	if rec.is_empty():
		return 0
	var facts: Dictionary = rec.get("facts", {})
	facts[fact] = int(facts.get(fact, 0)) + amount
	rec["facts"] = facts
	return int(facts[fact])


## 只增不减的事实（品质档位这类）：比旧值高才写，低的不覆盖。返回最终值。
func raise_fact(kind: String, id: String, fact: String, value: int) -> int:
	var rec := record(kind, id)
	if rec.is_empty():
		return 0
	var facts: Dictionary = rec.get("facts", {})
	var cur := int(facts.get(fact, -1))
	if value <= cur:
		return maxi(cur, 0)
	facts[fact] = value
	rec["facts"] = facts
	return value


func fact_of(kind: String, id: String, fact: String) -> int:
	var rec := record(kind, id)
	if rec.is_empty():
		return 0
	return int((rec.get("facts", {}) as Dictionary).get(fact, 0))


## 未发现 → 空字典；界面据此显示「尚未研究」，不泄露隐藏数值
func entry(kind: String, id: String) -> Dictionary:
	var rec := record(kind, id)
	if rec.is_empty():
		return {}
	var out := {
		"kind": kind,
		"id": id,
		"name": display_name(kind, id),
		"source": String(rec.get("source", "")),
		"first_minutes": int(rec.get("first_minutes", 0)),
		"first_day": int(rec.get("first_day", 0)),
		"season": int(rec.get("season", 0)),
		"facts": _dict_of(rec.get("facts", {})).duplicate(true),
		"lines": detail_lines(kind, id),
	}
	return out


func display_name(kind: String, id: String) -> String:
	match kind:
		"crop":
			var d := CropManager.get_def(id)
			var nm := String(d.get("name", id))
			var v := String(d.get("variety", ""))
			return nm if v == "" else "%s（%s）" % [nm, v]
		"soil":
			var sd: Dictionary = SoilManager.defs.get(id, {})
			return String(sd.get("name", id))
		"recipe":
			return String(KitchenManager.get_recipe(id).get("name", id))
		"fish":
			return PondManager.species_name(id)
		"knowledge":
			return String(knowledge.get(id, {}).get("title", id))
		"variety":
			var vv := BreedingManager.variety(id)
			if vv.is_empty():
				return id
			var crop_name := String(CropManager.get_def(String(vv.get("crop_id", ""))).get("name", ""))
			return "%s·%s" % [crop_name, String(vv.get("name", id))]
	return id


## 已发现条目的详情行；未发现时调用方不会拿到这里的内容
func detail_lines(kind: String, id: String) -> Array:
	var lines: Array = []
	if not is_discovered(kind, id):
		return lines
	match kind:
		"crop":
			var d := CropManager.get_def(id)
			var seasons: Array = d.get("season", [])
			var names: Array = []
			for s2 in seasons:
				names.append(String(TimeManager.SEASON_NAMES[clampi(int(s2), 0, 3)]))
			lines.append("可种：%s季" % "".join(PackedStringArray(names)))
			lines.append("成熟：%d 天 · 售价 %d 金" % [int(float(d.get("grow_days", 0.0))), int(d.get("sell_price", 0))])
			var hc := fact_of("crop", id, "harvest_count")
			if hc > 0:
				lines.append("累计收获：%d" % hc)
		"soil":
			var sd: Dictionary = SoilManager.defs.get(id, {})
			lines.append(String(sd.get("desc", "")))
			lines.append("保水 %.2f · 肥力 %.2f" % [float(sd.get("water_retention", 1.0)), float(sd.get("fertility", 1.0))])
			lines.append("底肥 氮 %.0f / 磷 %.0f / 钾 %.0f（0–100 指数点）" % [
				float(sd.get("n", 60.0)), float(sd.get("p", 55.0)), float(sd.get("k", 60.0))])
		"recipe":
			var rd := KitchenManager.get_recipe(id)
			var ins: Array = []
			for i in rd.get("inputs", []):
				ins.append("%s×%d" % [InventoryManager.item_name(String(i.get("item", ""))), int(i.get("count", 1))])
			lines.append("原料：%s" % "、".join(PackedStringArray(ins)))
			lines.append("%s · %d 分钟 · 售价 %d" % [KitchenManager.facility_name(String(rd.get("facility", ""))),
				int(rd.get("minutes", 0)), int(rd.get("price", 0))])
			var bq := fact_of("recipe", id, "best_quality")
			if bq > 0:
				lines.append("做过的最好成色：%s" % InventoryManager.quality_display(InventoryManager.quality_id_at(bq)))
		"fish":
			var fc := PondManager.species(id)
			lines.append("苗价 %d · 成鱼 %d 金 · 约 %d 天长成" % [
				int(fc.get("fry_price", 0)), int(fc.get("adult_price", 0)), int(fc.get("grow_days", 0))])
			lines.append("适温 %d–%d℃ · 密度 %.1f 条/格" % [
				int(fc.get("temp_min", 0)), int(fc.get("temp_max", 0)), float(fc.get("density", 2.0))])
			var hc2 := fact_of("fish", id, "harvest")
			if hc2 > 0:
				lines.append("累计出塘：%d 条" % hc2)
		"knowledge":
			lines.append(String(knowledge.get(id, {}).get("desc", "")))
		"variety":
			var vv := BreedingManager.variety(id)
			if not vv.is_empty():
				var ts := BreedingManager.trait_summary(id)
				lines.append("第 %d 代 · %s" % [int(ts.get("generation", 0)), "种性稳定" if bool(ts.get("stable", false)) else "还在分离"])
				lines.append("长势 ×%.2f · 产量 ×%.2f · 耐旱 ×%.2f · 耐储 ×%.2f" % [
					float(ts.get("growth", 1.0)), float(ts.get("yield", 1.0)),
					float(ts.get("water", 1.0)), float(ts.get("keeping", 1.0))])
				lines.append("累计收获：%d 次 · 耐储品种的果实更放得住" % fact_of("variety", id, "harvest"))
	return lines

func ids_of(kind: String) -> Array:
	var out: Array = []
	match kind:
		"crop":
			for c in CropManager.order:
				out.append(String(c))
		"soil":
			for s in SoilManager.defs.keys():
				out.append(String(s))
		"fish":
			for f in PondManager.species_ids():
				out.append(String(f))
		"recipe":
			for r in KitchenManager.recipe_ids():
				out.append(String(r))
		"knowledge":
			for k in knowledge.keys():
				out.append(String(k))
		"variety":
			for vid in BreedingManager.varieties.keys():
				out.append(String(vid))
	return out


func discovered_ids(kind: String) -> Array:
	var out: Array = []
	for id in ids_of(kind):
		if is_discovered(kind, id):
			out.append(id)
	return out


func progress(kind: String) -> Dictionary:
	return {"found": discovered_ids(kind).size(), "total": ids_of(kind).size()}


func all_progress() -> Dictionary:
	var out := {}
	for kind in KINDS:
		out[kind] = progress(kind)
	return out


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {"version": SAVE_BLOCK_VERSION, "discovered": discovered.duplicate(true)}


func deserialize(d: Dictionary) -> void:
	discovered = {}
	if typeof(d) == TYPE_DICTIONARY:
		var src := _dict_of(d.get("discovered", {}))
		for k in src:
			if typeof(src[k]) == TYPE_DICTIONARY:
				var rec := _dict_of(src[k]).duplicate(true)
				var parts: PackedStringArray = String(k).split(":")
				rec["kind"] = String(rec.get("kind", parts[0] if parts.size() > 0 else ""))
				rec["id"] = String(rec.get("id", parts[1] if parts.size() > 1 else ""))
				rec["first_minutes"] = int(rec.get("first_minutes", 0))
				rec["first_day"] = int(rec.get("first_day", 0))
				rec["season"] = int(rec.get("season", 0))
				rec["source"] = String(rec.get("source", ""))
				if typeof(rec.get("facts", {})) != TYPE_DICTIONARY:
					rec["facts"] = {}
				discovered[String(k)] = rec
	codex_changed.emit()


func reset_new_game() -> void:
	discovered = {}
	_seed_initial()
	codex_changed.emit()


func _dict_of(v: Variant) -> Dictionary:
	return v if typeof(v) == TYPE_DICTIONARY else {}
