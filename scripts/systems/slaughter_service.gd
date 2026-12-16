extends Node
## SlaughterService —— P5 屠宰线（待宰队列 / 每日上限 / 肉与副产品）
##
## 边界：
## - 只做「队列 → 处理 → 入库」；动物本身仍由 AnimalManager 管，送宰时从畜群摘下。
## - 处理节奏由 FacilitySimulationService 每 60 分钟 tick 一次，按 daily_limit_cp 限当日处理量，
##   当天额度用完就留到明天，不会把队列清空。
## - 仓库放不下（肉或副产品）时整只动物留在队列里，不吃料、不吞肉。
## - 肉按批次入库并带 shelf_hours，放久了会坏；副产品按普通物品入库。
## - 每头扣一笔人工费（cost），没钱就停，动物仍在队列。

signal queue_changed
signal processed(instance_id: String, species: String, meat: String, meat_count: int)

const DATA_PATH := "res://data/slaughter.json"
const MODULE_ID := "slaughter"

var daily_limit_cp := 12
var queue_cap := 24
var defs: Dictionary = {}          # species -> cfg
var queue: Array = []              # [{id, species, animal_name, weight, queued_day}]
var next_queue_id := 1
var processed_day := -1
var processed_cp := 0
var last_reason := ""
var total_processed := 0

var _loaded := false
var _ready_done := false


func _ready() -> void:
	_load_defs()
	if is_instance_valid(FacilitySimulationService):
		FacilitySimulationService.register_module(MODULE_ID, self)
		_ready_done = true


func _load_defs() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("slaughter.json 解析失败")
		return
	var d: Dictionary = parsed
	daily_limit_cp = maxi(1, int(d.get("daily_limit_cp", 12)))
	queue_cap = maxi(1, int(d.get("queue_cap", 24)))
	defs.clear()
	for raw in d.get("species", []):
		var row: Dictionary = raw
		var sid := String(row.get("species", ""))
		if sid == "":
			continue
		defs[sid] = row
	_loaded = true


func is_registered() -> bool:
	return _ready_done and is_instance_valid(FacilitySimulationService) \
		and FacilitySimulationService.has_module(MODULE_ID)


func reset_new_game() -> void:
	queue.clear()
	next_queue_id = 1
	processed_day = -1
	processed_cp = 0
	last_reason = ""
	total_processed = 0


func species_def(species_id: String) -> Dictionary:
	var raw: Variant = defs.get(species_id, {})
	return raw if raw is Dictionary else {}


func can_slaughter(species_id: String) -> bool:
	return not species_def(species_id).is_empty()


func building_ready() -> bool:
	return is_instance_valid(BuildingManager) and BuildingManager.is_placed("slaughterhouse")


func _active_instance() -> FacilityInstance:
	if not is_instance_valid(BuildingManager):
		return null
	for inst in BuildingManager.instances:
		if inst is FacilityInstance and inst.definition_id == "slaughterhouse":
			return inst
	return null


func _touch_day() -> void:
	if processed_day != TimeManager.day_index:
		processed_day = TimeManager.day_index
		processed_cp = 0


## 已建成的屠宰场座数：多建一座就多一份当日额度，不用改配置。
func house_count() -> int:
	if not is_instance_valid(BuildingManager):
		return 0
	var n := 0
	for inst in BuildingManager.instances:
		if inst is FacilityInstance and inst.definition_id == "slaughterhouse":
			n += 1
	return n


## 当日额度 = 单座配置 × 座数（没建时按 1 座算，方便面板报数）
func limit_cp() -> int:
	return daily_limit_cp * maxi(1, house_count())


func remaining_cp() -> int:
	_touch_day()
	return maxi(0, limit_cp() - processed_cp)


func queue_weight() -> int:
	var total := 0
	for raw in queue:
		total += int((raw as Dictionary).get("weight", 1))
	return total


## 送宰：从畜群摘一只进队列。队列满 / 没屠宰场 / 有未收产物都拒绝。
func enqueue(animal_id: String, request_id: String = "") -> Dictionary:
	if not building_ready():
		return {"ok": false, "reason": "no_slaughterhouse"}
	if queue.size() >= queue_cap:
		return {"ok": false, "reason": "queue_full"}
	var r := AnimalManager.take_for_slaughter(animal_id, request_id)
	if not bool(r.get("ok", false)):
		return r
	var info: Dictionary = r.get("animal", {})
	var sid := String(info.get("species", ""))
	if not can_slaughter(sid):
		# 不支持屠宰的物种（鸡/奶牛）原样退回去，避免动物消失
		AnimalManager.receive(sid, String(info.get("parcel_id", "parcel_home")))
		return {"ok": false, "reason": "species_unsupported"}
	var row := {
		"id": "sq_%d" % next_queue_id,
		"species": sid,
		"animal_name": String(info.get("name", "")),
		"weight": maxi(1, int(info.get("weight", 1))),
		"queued_day": TimeManager.day_index,
	}
	next_queue_id += 1
	queue.append(row)
	queue_changed.emit()
	GameManager.notify("%s 送进待宰队列（前面 %d 头）" % [String(row.get("animal_name", "动物")), queue.size() - 1])
	return {"ok": true, "queue": row.duplicate(true)}


func status() -> Dictionary:
	_touch_day()
	return {
		"queue": queue.size(),
		"queue_weight": queue_weight(),
		"daily_limit_cp": daily_limit_cp,
		"limit_cp": limit_cp(),
		"houses": house_count(),
		"processed_cp": processed_cp,
		"remaining_cp": remaining_cp(),
		"processed_day": processed_day,
		"total_processed": total_processed,
		"reason": last_reason,
		"building": building_ready(),
	}


func simulate_batch(_context: Dictionary, entities: Array) -> void:
	for raw in entities:
		var entity: Dictionary = raw
		var inst: FacilityInstance = entity.get("instance", null)
		if inst == null:
			continue
		run_once(inst)


## 单台屠宰场跑一次。测试可直接调用。
func run_once(inst: FacilityInstance) -> Dictionary:
	_touch_day()
	if queue.is_empty():
		last_reason = "队列是空的"
		return status()
	# 夜里设施会进休眠（sleeping），屠宰不看时辰，休眠中照样能干活；只有故障/停用才拒绝
	if inst != null and not [FacilityInstance.STATE_ACTIVE, FacilityInstance.STATE_STANDBY,
			FacilityInstance.STATE_SLEEPING].has(String(inst.state)):
		last_reason = "设施已停用（先检修或重新启用）"
		return status()
	if remaining_cp() <= 0:
		last_reason = "今日处理量用完了，明天继续"
		return status()
	if not is_instance_valid(EconomyManager) or not EconomyManager.can_afford(1):
		last_reason = "没有钱付屠宰人工费"
		return status()

	var done := 0
	while not queue.is_empty():
		var row: Dictionary = queue[0]
		var sid := String(row.get("species", ""))
		var cfg := species_def(sid)
		if cfg.is_empty():
			queue.pop_front()
			continue
		var weight := maxi(1, int(row.get("weight", 1)))
		if weight > remaining_cp():
			last_reason = "今日额度只剩 %d，这头要 %d" % [remaining_cp(), weight]
			break
		var meat := String(cfg.get("meat", ""))
		var meat_n := maxi(1, int(cfg.get("meat_count", 1)))
		var by: Array = cfg.get("byproducts", [])
		if meat == "" or not InventoryManager.can_add_to("warehouse", meat, meat_n):
			last_reason = "仓库放不下 %s" % InventoryManager.item_name(meat)
			break
		var by_ok := true
		for raw_by in by:
			var b: Dictionary = raw_by
			if not InventoryManager.can_add_to("warehouse", String(b.get("item", "")), maxi(1, int(b.get("count", 1)))):
				by_ok = false
				last_reason = "仓库放不下%s" % InventoryManager.item_name(String(b.get("item", "")))
				break
		if not by_ok:
			break
		var cost := maxi(0, int(cfg.get("cost", 0)))
		if cost > 0 and not EconomyManager.spend(cost, "屠宰%s" % String(cfg.get("name", sid))):
			last_reason = "屠宰人工费不够"
			break
		var added := InventoryManager.add_batch_to("warehouse", meat, meat_n,
			TimeManager.get_world_minutes_total(), "slaughter", "normal")
		if added < meat_n:
			EconomyManager.earn(cost, "屠宰失败退回")
			last_reason = "肉放不进仓库"
			break
		for raw_by2 in by:
			var b2: Dictionary = raw_by2
			var iid := String(b2.get("item", ""))
			var need := maxi(1, int(b2.get("count", 1)))
			var got := InventoryManager.add_to("warehouse", iid, need, "slaughter")
			if got < need and got > 0:
				pass
		# 屠宰出肉：猪肉/羊肉/牛肉/鸡肉第一次入库时解锁对应的肉菜食谱
		KitchenManager.note_harvest(meat, added)
		queue.pop_front()
		processed_cp += weight
		total_processed += 1
		done += 1
		ProfileProgress.animal_slaughtered(sid, 1)
		processed.emit(String(inst.instance_id) if inst != null else "", sid, meat, added)
		if remaining_cp() <= 0:
			last_reason = "今日处理量用完了"
			break
	if done > 0 and last_reason == "":
		last_reason = "处理了 %d 头" % done
	queue_changed.emit()
	return status()


func queue_view() -> Array:
	var out: Array = []
	for raw in queue:
		var row: Dictionary = raw
		var cfg := species_def(String(row.get("species", "")))
		out.append({
			"id": String(row.get("id", "")),
			"species": String(row.get("species", "")),
			"name": String(cfg.get("name", row.get("species", ""))),
			"animal_name": String(row.get("animal_name", "")),
			"weight": int(row.get("weight", 1)),
			"meat": String(cfg.get("meat", "")),
			"meat_count": int(cfg.get("meat_count", 0)),
			"queued_day": int(row.get("queued_day", 0)),
		})
	return out


func serialize() -> Dictionary:
	return {
		"version": 1,
		"next_id": next_queue_id,
		"queue": queue.duplicate(true),
		"processed_day": processed_day,
		"processed_cp": processed_cp,
		"total_processed": total_processed,
	}


func deserialize(d: Dictionary) -> void:
	if d.is_empty():
		reset_new_game()
		return
	next_queue_id = maxi(1, int(d.get("next_id", 1)))
	processed_day = int(d.get("processed_day", -1))
	processed_cp = maxi(0, int(d.get("processed_cp", 0)))
	total_processed = maxi(0, int(d.get("total_processed", 0)))
	queue.clear()
	for raw in d.get("queue", []):
		queue.append((raw as Dictionary).duplicate(true))