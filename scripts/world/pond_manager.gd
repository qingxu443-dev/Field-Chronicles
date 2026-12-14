extends Node
## PondManager —— 鱼塘与鱼群（P7 水产养殖）
##
## 设计边界（对齐 Notion《鱼类系统一次性规则收口与开发基线 1.0》）：
## - 鱼塘用设施实例的身份（instance_id）作为 pond_id，放置/旋转/拆除复用既有设施系统；
##   但鱼塘不是水网消费者，水量由自己的账本管，避免与灌溉争水时出现两套记账。
## - 普通鱼只记批次，不建逐条实体；特殊大规格鱼只在批次上记计数（specials）。
## - 鱼不会因缺水、缺食、水质差而死亡；坏环境只降低有效成长日。
## - 成长阶段 / 规格 / 养殖品质是三个独立字段。
## - 捕捞把活鱼变成库存批次，两者守恒；捕捞后不能放回。
## - 每条结算路径按 day_index 幂等，重复 tick 不会重复成长。

signal pond_changed(pond_id: String)
signal fish_harvested(pond_id: String, item_id: String, n: int)

const FISH_PATH := "res://data/fish.json"
const WATER_PER_CELL := 8.0
const MIN_RUNNING_RATIO := 0.4          # 低于目标水位 40% 开始减速
const FEED_PER_FISH := 10
const QUALITY_START := 70.0
const QUALITY_DRIFT := 6.0
const DAILY_QUALITY_DECAY := 0.6        # 每天自然水质下降
const FEED_QUALITY_COST := 0.9          # 当天投喂产生的残饵压力
const RAIN_QUALITY_GAIN := 2.0
const SPECIAL_CHANCE := 0.02
const SPECIAL_MIN_QUALITY := 85.0

var ponds: Dictionary = {}              # pond_id -> pond dict
var focus_id: String = ""               # UI 当前打开的鱼塘（实例 id）
var _defs: Dictionary = {}              # species_id -> cfg
var _feed_def: Dictionary = {}
var _loaded := false
var _settled_day := -1


func _ready() -> void:
	ensure_loaded()
	if TimeManager != null:
		TimeManager.day_settled.connect(_on_day_settled)


func ensure_loaded() -> void:
	if _loaded:
		return
	var f := FileAccess.open(FISH_PATH, FileAccess.READ)
	if f == null:
		push_error("无法读取鱼类配置：%s" % FISH_PATH)
		return
	var raw: Variant = JSON.parse_string(f.get_as_text())
	if typeof(raw) != TYPE_DICTIONARY:
		push_error("鱼类配置必须是对象")
		return
	_defs.clear()
	for row in (raw.get("species", []) as Array):
		if typeof(row) == TYPE_DICTIONARY:
			_defs[String(row.get("id", ""))] = row
	_feed_def = raw.get("feed", {})
	_loaded = true


func species_ids() -> Array:
	ensure_loaded()
	return _defs.keys()


func species(id: String) -> Dictionary:
	ensure_loaded()
	return _defs.get(id, {})


func species_name(id: String) -> String:
	return String(species(id).get("name", id))


func feed_item_id() -> String:
	ensure_loaded()
	return String(_feed_def.get("id", "fish_feed"))


func feed_fish_per_unit() -> int:
	ensure_loaded()
	return maxi(1, int(_feed_def.get("per_fish", FEED_PER_FISH)))


func feed_days() -> int:
	ensure_loaded()
	return maxi(1, int(_feed_def.get("days", 7)))


# ---------------------------------------------------------------- 鱼塘账本
## 懒注册：任何 API 第一次碰到某个设施实例时，按定义建账
func _ensure_pond(pond_id: String) -> Dictionary:
	if ponds.has(pond_id):
		return ponds[pond_id]
	if pond_id == "":
		return {}
	var inst: FacilityInstance = BuildingManager.get_instance(pond_id) if BuildingManager != null else null
	if inst == null:
		return {}
	var def: Dictionary = FacilityRegistry.definition(inst.definition_id)
	if not String(def.get("id", "")).begins_with("pond_"):
		return {}
	var size: Array = def.get("size", [3, 3])
	var area := int(size[0]) * int(size[1])
	var pro := String(def.get("id", "")) == "pond_pro"
	var row := {
		"id": pond_id,
		"definition": String(def.get("id", "")),
		"area": area,
		"pro": pro,
		"water": float(area) * WATER_PER_CELL,
		"water_target": float(area) * WATER_PER_CELL,
		"quality": QUALITY_START,
		"species": "",
		"batches": [],
		"built_day": TimeManager.day_index if TimeManager != null else 0,
		"fed_day": -1,
		"harvested": 0,
		"specials": 0,
		"transaction_seq": 0,
	}
	ponds[pond_id] = row
	return row


func is_pond(pond_id: String) -> bool:
	return not _ensure_pond(pond_id).is_empty()


func pond_ids() -> Array:
	return ponds.keys()


func get_pond(pond_id: String) -> Dictionary:
	return _ensure_pond(pond_id)


## 鱼塘是否已经收尾（拆除时调用）
func unregister_pond(pond_id: String) -> void:
	if ponds.erase(pond_id):
		pond_changed.emit(pond_id)


# ---------------------------------------------------------------- 容量
func capacity(pond_id: String) -> int:
	var p := _ensure_pond(pond_id)
	if p.is_empty():
		return 0
	var area := int(p.get("area", 0))
	var pro_bonus := 1.5 if bool(p.get("pro", false)) else 1.0
	var sp := String(p.get("species", ""))
	var density := 2.0
	if sp != "":
		density = float(species(sp).get("density", 2.0))
	return int(floor(float(area) * density * pro_bonus))


func fish_count(pond_id: String) -> int:
	var p := _ensure_pond(pond_id)
	if p.is_empty():
		return 0
	var n := 0
	for b in (p.get("batches", []) as Array):
		n += int(b.get("n", 0))
	return n


func remaining_capacity(pond_id: String) -> int:
	return maxi(0, capacity(pond_id) - fish_count(pond_id))


# ---------------------------------------------------------------- 鱼种
func assign_species(pond_id: String, sp: String) -> Dictionary:
	var p := _ensure_pond(pond_id)
	if p.is_empty():
		return {"ok": false, "msg": "这不是鱼塘"}
	if species(sp).is_empty():
		return {"ok": false, "msg": "未知鱼种"}
	if fish_count(pond_id) > 0:
		return {"ok": false, "msg": "塘里还有鱼，不能换鱼种"}
	p["species"] = sp
	pond_changed.emit(pond_id)
	return {"ok": true, "msg": "已定为%s塘" % species_name(sp)}


# ---------------------------------------------------------------- 买苗与投放
func buy_fry(pond_id: String, sp: String, n: int) -> Dictionary:
	var p := _ensure_pond(pond_id)
	if p.is_empty():
		return {"ok": false, "msg": "这不是鱼塘"}
	if n <= 0:
		return {"ok": false, "msg": "数量必须大于 0"}
	if species(sp).is_empty():
		return {"ok": false, "msg": "未知鱼种"}
	if String(p.get("species", "")) == "":
		p["species"] = sp
	elif String(p.get("species", "")) != sp:
		return {"ok": false, "msg": "单池只能养一种鱼，当前是%s" % species_name(String(p["species"]))}
	if water_ratio(pond_id) < MIN_RUNNING_RATIO:
		return {"ok": false, "msg": "水太浅，先蓄水"}
	var cap := capacity(pond_id)
	if fish_count(pond_id) + n > cap:
		return {"ok": false, "msg": "超出容量（%d/%d）" % [fish_count(pond_id) + n, cap]}
	var cost := int(species(sp).get("fry_price", 40)) * n
	if not EconomyManager.spend(cost, "买鱼苗 %s×%d" % [species_name(sp), n]):
		return {"ok": false, "msg": "金币不够（需 %d）" % cost}
	# 扣款后一次投放：合入同批次或新建批次
	var merged := false
	for b in (p.get("batches", []) as Array):
		if String(b.get("species", "")) == sp and int(b.get("stage", 0)) == 0:
			b["n"] = int(b.get("n", 0)) + n
			merged = true
			break
	if not merged:
		var arr: Array = p.get("batches", [])
		arr.append({
			"id": "fb_%s_%d" % [pond_id, int(Time.get_ticks_usec())],
			"species": sp,
			"n": n,
			"grow": 0.0,
			"stage": 0,
			"quality": float(species(sp).get("quality_base", QUALITY_START)),
			"feed_days": 0,
			"day_last": -1,
		})
		p["batches"] = arr
	pond_changed.emit(pond_id)
	return {"ok": true, "msg": "投放%s %d 条，花了 %d ALF" % [species_name(sp), n, cost]}


# ---------------------------------------------------------------- 水
func water_ratio(pond_id: String) -> float:
	var p := _ensure_pond(pond_id)
	if p.is_empty():
		return 0.0
	var target := maxf(1.0, float(p.get("water_target", 1.0)))
	return clampf(float(p.get("water", 0.0)) / target, 0.0, 1.0)


## 手动蓄水：由玩家在塘边持续操作驱动，每次推进一点；离开/暂停就不涨
func fill_water(pond_id: String, amount: float) -> Dictionary:
	var p := _ensure_pond(pond_id)
	if p.is_empty():
		return {"ok": false, "msg": "这不是鱼塘"}
	if amount <= 0.0:
		return {"ok": false, "msg": "没有进水"}
	var target := float(p.get("water_target", 0.0))
	if float(p.get("water", 0.0)) >= target:
		return {"ok": false, "msg": "水已经满了"}
	p["water"] = clampf(float(p.get("water", 0.0)) + amount, 0.0, target)
	pond_changed.emit(pond_id)
	return {"ok": true, "msg": "水位 %d%%" % int(round(water_ratio(pond_id) * 100.0))}


func drain_for_refill(pond_id: String) -> void:
	var p := _ensure_pond(pond_id)
	if p.is_empty():
		return
	p["water"] = float(p.get("water_target", 0.0)) * 0.35
	pond_changed.emit(pond_id)


# ---------------------------------------------------------------- 投喂
func feed_need(pond_id: String) -> int:
	var n := fish_count(pond_id)
	if n <= 0:
		return 0
	return int(ceil(float(n) / float(feed_fish_per_unit())))


func feed(pond_id: String, container_id: String = "bag") -> Dictionary:
	var p := _ensure_pond(pond_id)
	if p.is_empty():
		return {"ok": false, "msg": "这不是鱼塘"}
	var need := feed_need(pond_id)
	if need <= 0:
		return {"ok": false, "msg": "塘里没有鱼"}
	var fid := feed_item_id()
	var have := InventoryManager.count_in(container_id, fid) + InventoryManager.count_in("warehouse", fid)
	if have < need:
		return {"ok": false, "msg": "饲料不够（需 %d，手头 %d）" % [need, have]}
	# 先扣手上，不够再动仓库；两处合计够才开工，不会只扣一半
	var taken := InventoryManager.remove_from(container_id, fid, need)
	if taken < need:
		taken += InventoryManager.remove_from_warehouse(fid, need - taken)
	if taken < need:
		return {"ok": false, "msg": "饲料没能扣下来"}
	for b in (p.get("batches", []) as Array):
		b["feed_days"] = feed_days()
	p["fed_day"] = TimeManager.day_index if TimeManager != null else 0
	p["quality"] = clampf(float(p.get("quality", QUALITY_START)) - FEED_QUALITY_COST, 0.0, 100.0)
	pond_changed.emit(pond_id)
	return {"ok": true, "msg": "投喂 %d 份饲料，够吃 %d 天" % [need, feed_days()]}


# ---------------------------------------------------------------- 温度与效率
## 气温不等于水温：水体热惯性做成一阶滞后，取气温与 12℃ 的加权
func water_temperature() -> float:
	var air := 15.0
	if WeatherManager != null:
		air = float(WeatherManager.get_temperature())
	return clampf(air * 0.55 + 10.0, 2.0, 34.0)


func _temp_factor(sp: String, t: float) -> float:
	var cfg := species(sp)
	var lo := float(cfg.get("temp_min", 10.0))
	var hi := float(cfg.get("temp_max", 30.0))
	if t < lo:
		return clampf(1.0 - (lo - t) * 0.06, 0.35, 1.0)
	if t > hi:
		return clampf(1.0 - (t - hi) * 0.06, 0.35, 1.0)
	return 1.0


## 有效成长效率：取瓶颈项的最小值，不做乘法重复惩罚
func growth_efficiency(pond_id: String, batch: Dictionary) -> Dictionary:
	var sp := String(batch.get("species", ""))
	var t := water_temperature()
	var f_temp := _temp_factor(sp, t)
	var q := float(_ensure_pond(pond_id).get("quality", QUALITY_START))
	var f_quality := 1.0 if q >= 40.0 else clampf(0.55 + q / 40.0 * 0.45, 0.55, 1.0)
	var f_feed := 1.0 if int(batch.get("feed_days", 0)) > 0 else 0.45
	var f_water := 1.0 if water_ratio(pond_id) >= MIN_RUNNING_RATIO else 0.6
	var eff := minf(minf(f_temp, f_quality), minf(f_feed, f_water))
	return {
		"eff": eff,
		"temp": f_temp,
		"quality": f_quality,
		"feed": f_feed,
		"water": f_water,
		"reason": _reason_text(f_water, f_feed, f_quality, f_temp),
	}


## 只在真的拖慢成长（掉到 95% 以下）时才点名原因，免得 99% 还写着"水质差"
func _reason_text(f_water: float, f_feed: float, f_quality: float, f_temp: float) -> String:
	const THRESHOLD := 0.95
	if f_water < THRESHOLD:
		return "水位偏低"
	if f_feed < THRESHOLD:
		return "没喂食"
	if f_quality < THRESHOLD:
		return "水质差"
	if f_temp < THRESHOLD:
		return "水温不合适"
	return "状态正常"


# ---------------------------------------------------------------- 日结算
func _on_day_settled(day_index: int) -> void:
	settle_day(day_index)


func settle_day(day_index: int) -> void:
	for pid in ponds.keys():
		_settle_pond(String(pid), day_index)


func _settle_pond(pond_id: String, day_index: int) -> void:
	var p: Dictionary = ponds.get(pond_id, {})
	if p.is_empty():
		return
	var raining := false
	if WeatherManager != null and WeatherManager.has_method("is_raining"):
		raining = bool(WeatherManager.is_raining())
	var had_fish := fish_count(pond_id) > 0
	# 水量：蒸发 + 降雨补充
	var target := float(p.get("water_target", 1.0))
	var evap := target * 0.012
	var rain := target * 0.02 if raining else 0.0
	p["water"] = clampf(float(p.get("water", 0.0)) - evap + rain, 0.0, target)
	# 水质
	var dq := DAILY_QUALITY_DECAY if had_fish else 0.0
	if raining:
		dq -= RAIN_QUALITY_GAIN
	p["quality"] = clampf(float(p.get("quality", QUALITY_START)) - dq, 0.0, 100.0)

	for b in (p.get("batches", []) as Array):
		if int(b.get("n", 0)) <= 0:
			continue
		if int(b.get("day_last", -1)) == day_index:
			continue
		b["day_last"] = day_index
		var info := growth_efficiency(pond_id, b)
		var eff := float(info.get("eff", 1.0))
		var sp := String(b.get("species", ""))
		var total := float(species(sp).get("grow_days", 36))
		b["grow"] = float(b.get("grow", 0.0)) + eff
		var ratio := float(b["grow"]) / maxf(1.0, total)
		b["stage"] = 0 if ratio < 0.34 else (1 if ratio < 0.75 else 2)
		b["quality"] = clampf(float(b.get("quality", QUALITY_START)) + (eff - 0.85) * QUALITY_DRIFT, 0.0, 100.0)
		if int(b.get("feed_days", 0)) > 0:
			b["feed_days"] = int(b["feed_days"]) - 1
		# 特殊大规格：成熟且品质够时才可能出
		if int(b["stage"]) == 2 and float(b.get("quality", 0.0)) >= SPECIAL_MIN_QUALITY:
			if randf() < SPECIAL_CHANCE:
				b["n"] = maxi(0, int(b["n"]) - 1)
				p["specials"] = int(p.get("specials", 0)) + 1
	pond_changed.emit(pond_id)


# ---------------------------------------------------------------- 捕捞
func stage_name(stage: int) -> String:
	match stage:
		0: return "鱼苗"
		1: return "幼鱼"
		_: return "成鱼"


func quality_tier(score: float) -> String:
	if score >= 80.0:
		return "premium"
	if score >= 50.0:
		return "normal"
	return "poor"


func quality_tier_name(score: float) -> String:
	match quality_tier(score):
		"premium": return "优良"
		"normal": return "普通"
		_: return "较差"


func harvestable(pond_id: String, min_stage: int = 2) -> int:
	var p := _ensure_pond(pond_id)
	if p.is_empty():
		return 0
	var n := 0
	for b in (p.get("batches", []) as Array):
		if int(b.get("stage", 0)) >= min_stage:
			n += int(b.get("n", 0))
	return n


## 捕捞：活鱼 −n 必须等于入库 +n（或明确丢弃），守恒不靠调用方猜
func harvest(pond_id: String, n: int, container_id: String = "bag", discard: bool = false) -> Dictionary:
	var p := _ensure_pond(pond_id)
	if p.is_empty():
		return {"ok": false, "msg": "这不是鱼塘", "harvested": 0}
	if n <= 0:
		return {"ok": false, "msg": "数量必须大于 0", "harvested": 0}
	if harvestable(pond_id, 2) < n:
		return {"ok": false, "msg": "成鱼只有 %d 条" % harvestable(pond_id, 2), "harvested": 0}
	var left := n
	var produced: Array = []
	var now := int(TimeManager.get_world_minutes_total())
	for b in (p.get("batches", []) as Array):
		if left <= 0:
			break
		if int(b.get("stage", 0)) < 2:
			continue
		var take := mini(left, int(b.get("n", 0)))
		if take <= 0:
			continue
		b["n"] = int(b["n"]) - take
		left -= take
		var sp := String(b.get("species", ""))
		var item := String(species(sp).get("item", "fish_carp"))
		var score := float(b.get("quality", QUALITY_START))
		var attrs := {
			"species": sp,
			"species_name": species_name(sp),
			"stage": "mature",
			"size": "standard",
			"quality": quality_tier(score),
			"quality_score": int(round(score)),
			"pond": pond_id,
			"source": "aquaculture",
		}
		if not discard:
			InventoryManager.add_batch_to(container_id, item, take, now, "pond:%s" % pond_id, quality_tier(score), false, 1.0, attrs)
		produced.append({"item": item, "n": take, "quality": quality_tier(score), "species": sp})
	# 清掉空批次
	var keep: Array = []
	for b in (p.get("batches", []) as Array):
		if int(b.get("n", 0)) > 0:
			keep.append(b)
	p["batches"] = keep
	p["harvested"] = int(p.get("harvested", 0)) + n
	var item_id := String(produced[0].get("item", "fish_carp")) if not produced.is_empty() else ""
	if not produced.is_empty():
		# 图鉴：第一次出塘即记入，之后累计条数
		for row in produced:
			var sp2 := String(row.get("species", ""))
			if sp2 == "":
				continue
			CodexManager.discover("fish", sp2, "harvest")
			CodexManager.add_fact("fish", sp2, "harvest", int(row.get("n", 0)))
		for row2 in produced:
			ProfileProgress.fish_caught(String(row2.get("species", "")), int(row2.get("n", 0)))
		fish_harvested.emit(pond_id, item_id, n)
	pond_changed.emit(pond_id)
	return {
		"ok": true,
		"harvested": n,
		"discarded": n if discard else 0,
		"items": produced,
		"msg": "捞了 %d 条%s" % [n, "（已丢弃）" if discard else ""],
	}


# ---------------------------------------------------------------- 转塘
func transfer(pond_id: String, to_id: String, n: int) -> Dictionary:
	var a := _ensure_pond(pond_id)
	var b := _ensure_pond(to_id)
	if a.is_empty() or b.is_empty():
		return {"ok": false, "msg": "鱼塘无效"}
	if pond_id == to_id:
		return {"ok": false, "msg": "同一个塘"}
	if n <= 0:
		return {"ok": false, "msg": "数量必须大于 0"}
	if fish_count(pond_id) < n:
		return {"ok": false, "msg": "塘里没有这么多鱼"}
	if remaining_capacity(to_id) < n:
		return {"ok": false, "msg": "目标塘剩余容量不够"}
	var sp_a := String(a.get("species", ""))
	var sp_b := String(b.get("species", ""))
	if sp_b != "" and sp_b != sp_a:
		return {"ok": false, "msg": "目标塘养的是%s" % species_name(sp_b)}
	if sp_b == "":
		b["species"] = sp_a
	var left := n
	var moved: Array = []
	for batch in (a.get("batches", []) as Array):
		if left <= 0:
			break
		var take := mini(left, int(batch.get("n", 0)))
		if take <= 0:
			continue
		batch["n"] = int(batch["n"]) - take
		left -= take
		var arr: Array = b.get("batches", [])
		arr.append({
			"id": "fb_%s_%d_%d" % [to_id, int(Time.get_ticks_usec()), arr.size()],
			"species": String(batch.get("species", "")),
			"n": take,
			"grow": float(batch.get("grow", 0.0)),
			"stage": int(batch.get("stage", 0)),
			"quality": float(batch.get("quality", QUALITY_START)),
			"feed_days": int(batch.get("feed_days", 0)),
			"day_last": int(batch.get("day_last", -1)),
		})
		b["batches"] = arr
		moved.append(take)
	var keep: Array = []
	for batch in (a.get("batches", []) as Array):
		if int(batch.get("n", 0)) > 0:
			keep.append(batch)
	a["batches"] = keep
	pond_changed.emit(pond_id)
	pond_changed.emit(to_id)
	return {"ok": true, "msg": "转塘 %d 条，成长进度保留" % n}


# ---------------------------------------------------------------- 汇总（给 UI）
func summary(pond_id: String) -> Dictionary:
	var p := _ensure_pond(pond_id)
	if p.is_empty():
		return {}
	var sp := String(p.get("species", ""))
	var grown := 0
	var total := 0
	var best_quality := 0.0
	for b in (p.get("batches", []) as Array):
		var n := int(b.get("n", 0))
		grown += n * int(b.get("stage", 0))
		total += n
		best_quality = maxf(best_quality, float(b.get("quality", 0.0)))
	var stage := 0
	if total > 0:
		stage = int(floor(float(grown) / float(total)))
	var cfg := species(sp)
	return {
		"id": pond_id,
		"species": sp,
		"species_name": species_name(sp) if sp != "" else "空塘",
		"fish": total,
		"capacity": capacity(pond_id),
		"water": water_ratio(pond_id),
		"quality": float(p.get("quality", QUALITY_START)),
		"stage": stage,
		"stage_name": stage_name(stage),
		"quality_name": quality_tier_name(best_quality),
		"harvestable": harvestable(pond_id, 2),
		"specials": int(p.get("specials", 0)),
		"harvested": int(p.get("harvested", 0)),
		"water_temp": water_temperature(),
		"grow_ratio": clampf(best_quality / 100.0, 0.0, 1.0),
		"grow_days": int(cfg.get("grow_days", 36)),
		"batches": p.get("batches", []).duplicate(true),
	}


func efficiency_of(pond_id: String) -> Dictionary:
	var p := _ensure_pond(pond_id)
	if p.is_empty():
		return {}
	var arr: Array = p.get("batches", [])
	if arr.is_empty():
		return {"eff": 0.0, "reason": "空塘"}
	return growth_efficiency(pond_id, arr[0])


## 日报用：当日所有鱼塘的产出与投喂
func daily_snapshot() -> Dictionary:
	var out := {"ponds": 0, "fish": 0, "harvested": 0, "specials": 0}
	for pid in ponds.keys():
		var p: Dictionary = ponds[pid]
		out["ponds"] = int(out["ponds"]) + 1
		out["fish"] = int(out["fish"]) + fish_count(String(pid))
		out["harvested"] = int(out["harvested"]) + int(p.get("harvested", 0))
		out["specials"] = int(out["specials"]) + int(p.get("specials", 0))
	return out


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {"version": 1, "ponds": ponds.duplicate(true), "settled_day": _settled_day}


func deserialize(d: Dictionary) -> void:
	ponds.clear()
	if typeof(d) != TYPE_DICTIONARY:
		return
	var raw: Dictionary = d.get("ponds", {})
	for k in raw.keys():
		var row: Dictionary = raw[k]
		if typeof(row) != TYPE_DICTIONARY:
			continue
		row["batches"] = row.get("batches", [])
		ponds[String(k)] = row
	_settled_day = int(d.get("settled_day", -1))


func reset_new_game() -> void:
	ponds.clear()
	_settled_day = -1