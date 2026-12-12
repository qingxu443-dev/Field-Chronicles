extends Node
## FacilitySimulationService —— 设施模拟的集中批处理入口（P4）
##
## 约束：
## - 不创建第二套总调度器；只由 SimulationScheduler 每个 10 分钟 tick 调用一次。
## - 设施是数据记录，不挂 _process / Timer，不单独订阅 minute_advanced。
## - 事件只把实例加入 dirty set；同一批次内去重。
## - 可按 update 策略排期；event 设施处理完后可睡眠，由下一次 dirty 唤醒。
## - 批次大小可配置；默认不截断，避免改变结算结果。预算只影响诊断，不丢结算。
##
## 专业模块通过 register_module(module_id, handler) 接入，handler 需提供：
##   simulate_batch(context: Dictionary, entities: Array) -> void
## entities 中每项至少含 instance_id / definition_id / elapsed_minutes / instance。

signal batch_started(world_minutes: int, candidate_count: int)
signal batch_finished(world_minutes: int, processed: int, deferred: int)
signal facility_simulated(instance_id: String, module_id: String, elapsed_minutes: int)
signal facility_slept(instance_id: String)
signal facility_woke(instance_id: String)
signal batch_over_budget(world_minutes: int, usec: int, processed: int)

const UPDATE_EVENT := "event"
const UPDATE_TICK := "tick"
const UPDATE_LOW_FREQUENCY := "low_frequency"
const UPDATE_MODES := [UPDATE_EVENT, UPDATE_TICK, UPDATE_LOW_FREQUENCY]

## 0 = 不截断。需要跨 tick 分摊时由平台/测试显式设置。
var max_batch_instances: int = 0
## 仅用于过载诊断；当前不在模块调用中间强行截断，避免把同一网络账本拆成半完成。
var warn_batch_usec: int = 16000

var records: Dictionary = {}       # instance_id -> record Dictionary
var metrics := FacilityMetrics.new()
var last_batch_processed: int = 0
var last_batch_deferred: int = 0

var _modules: Dictionary = {}       # module_id -> handler Object
var _dirty: Dictionary = {}         # instance_id -> true
var _due: Dictionary = {}           # due_world_minutes -> Array[instance_id]
var _scheduled_due: Dictionary = {} # instance_id -> due_world_minutes
var _syncing: bool = false


func _ready() -> void:
	if is_instance_valid(BuildingManager):
		if not BuildingManager.facility_placed.is_connected(_on_facility_placed):
			BuildingManager.facility_placed.connect(_on_facility_placed)
		if not BuildingManager.facility_removed.is_connected(_on_facility_removed):
			BuildingManager.facility_removed.connect(_on_facility_removed)
		if not BuildingManager.facility_changed.is_connected(_on_facility_changed):
			BuildingManager.facility_changed.connect(_on_facility_changed)
		if not BuildingManager.facilities_reloaded.is_connected(_on_facilities_reloaded):
			BuildingManager.facilities_reloaded.connect(_on_facilities_reloaded)
		if not BuildingManager.facilities_cleared.is_connected(_on_facilities_cleared):
			BuildingManager.facilities_cleared.connect(_on_facilities_cleared)
		sync_all()


# ---------------------------------------------------------------- 模块接入
func register_module(module_id: String, handler: Object) -> bool:
	if module_id == "" or handler == null:
		return false
	_modules[module_id] = handler
	# 模块晚于设施注册时，把已有同模块实例补进 dirty set。
	for rec in records.values():
		if String((rec as Dictionary).get("module", "none")) == module_id:
			var iid := String((rec as Dictionary).get("instance_id", ""))
			if iid != "":
				_dirty[iid] = true
				_wake(iid)
	return true


func unregister_module(module_id: String) -> void:
	_modules.erase(module_id)


func has_module(module_id: String) -> bool:
	return _modules.has(module_id)


# ---------------------------------------------------------------- 生命周期同步
func sync_all() -> void:
	if _syncing:
		return
	if not is_instance_valid(BuildingManager):
		return
	_syncing = true
	reset_runtime()
	for inst in BuildingManager.instances:
		if inst is FacilityInstance:
			_add_record(inst, true)
	_syncing = false


func _on_facility_placed(instance_id: String) -> void:
	_add_or_refresh(instance_id, true)


func _on_facility_removed(instance_id: String) -> void:
	_remove_record(instance_id)


func _on_facility_changed(instance_id: String) -> void:
	_add_or_refresh(instance_id, true)


func _on_facilities_reloaded() -> void:
	sync_all()


func _on_facilities_cleared() -> void:
	reset_runtime()


func reset_runtime() -> void:
	records.clear()
	_dirty.clear()
	_due.clear()
	_scheduled_due.clear()
	last_batch_processed = 0
	last_batch_deferred = 0
	metrics.reset()


func _add_or_refresh(instance_id: String, dirty: bool) -> void:
	if not is_instance_valid(BuildingManager):
		return
	var inst: FacilityInstance = BuildingManager.get_instance(instance_id)
	if inst == null:
		_remove_record(instance_id)
		return
	_remove_record(instance_id)
	_add_record(inst, dirty)


func _add_record(inst: FacilityInstance, dirty: bool) -> void:
	if inst.instance_id == "":
		return
	var profile := _profile_for(inst.definition_id)
	var now := _world_now()
	var rec := {
		"instance_id": inst.instance_id,
		"definition_id": inst.definition_id,
		"instance": inst,
		"module": String(profile.get("module", "none")),
		"update": String(profile.get("update", UPDATE_EVENT)),
		"priority": int(profile.get("priority", 3)),
		"interval_minutes": maxi(int(profile.get("interval_minutes", 10)), 1),
		"sleepable": bool(profile.get("sleepable", true)),
		"batch": bool(profile.get("batch", true)),
		"sleeping": false,
		"state_before_sleep": "",
		"last_simulated": now,
		"next_due": 0,
	}
	if not UPDATE_MODES.has(rec["update"]):
		rec["update"] = UPDATE_EVENT
	records[inst.instance_id] = rec
	var module_id := String(rec["module"])
	if module_id != "none":
		if dirty:
			_dirty[inst.instance_id] = true
		if String(rec["update"]) == UPDATE_TICK:
			rec["next_due"] = now
			_schedule(inst.instance_id, now)
	else:
		# 纯静态建筑不进入设施模拟，只保留可诊断记录。
		rec["last_simulated"] = now


func _remove_record(instance_id: String) -> void:
	_unschedule(instance_id)
	_dirty.erase(instance_id)
	records.erase(instance_id)


func _profile_for(definition_id: String) -> Dictionary:
	if not is_instance_valid(BuildingManager):
		return {}
	var def: Dictionary = BuildingManager.defs.get(definition_id, {})
	var raw: Variant = def.get("simulation_profile", {})
	return raw if raw is Dictionary else {}


# ---------------------------------------------------------------- 事件与排期
## 业务模块/事件源调用。只入 dirty set，不在事件回调里直接跑完整模拟。
func mark_dirty(instance_id: String, _reason: String = "event") -> bool:
	if not records.has(instance_id):
		if not is_instance_valid(BuildingManager):
			return false
		var inst: FacilityInstance = BuildingManager.get_instance(instance_id)
		if inst == null:
			return false
		_add_record(inst, false)
	var rec: Dictionary = records[instance_id]
	if String(rec.get("module", "none")) == "none":
		return false
	_dirty[instance_id] = true
	_wake(instance_id)
	return true


func mark_all_dirty(module_id: String = "") -> int:
	var count := 0
	for rec in records.values():
		var item: Dictionary = rec
		var mid := String(item.get("module", "none"))
		if mid == "none":
			continue
		if module_id != "" and mid != module_id:
			continue
		var iid := String(item.get("instance_id", ""))
		if iid != "":
			_dirty[iid] = true
			_wake(iid)
			count += 1
	return count


func _schedule(instance_id: String, due_world_minutes: int) -> void:
	_unschedule(instance_id)
	if not _due.has(due_world_minutes):
		_due[due_world_minutes] = []
	(_due[due_world_minutes] as Array).append(instance_id)
	_scheduled_due[instance_id] = due_world_minutes


func _unschedule(instance_id: String) -> void:
	if not _scheduled_due.has(instance_id):
		return
	var due := int(_scheduled_due[instance_id])
	var arr: Array = _due.get(due, [])
	arr.erase(instance_id)
	if arr.is_empty():
		_due.erase(due)
	else:
		_due[due] = arr
	_scheduled_due.erase(instance_id)


func _take_due(now: int) -> Array:
	var out: Array = []
	var keys: Array = _due.keys()
	keys.sort()
	for raw in keys:
		var due := int(raw)
		if due > now:
			break
		for iid in (_due[due] as Array):
			var s := String(iid)
			out.append(s)
			_scheduled_due.erase(s)
		_due.erase(due)
	return out


func _sleep(instance_id: String) -> void:
	var rec: Dictionary = records.get(instance_id, {})
	if rec.is_empty() or bool(rec.get("sleeping", false)):
		return
	if not bool(rec.get("sleepable", true)):
		return
	var inst: FacilityInstance = rec.get("instance", null)
	if inst == null:
		return
	if inst.state != FacilityInstance.STATE_ACTIVE and inst.state != FacilityInstance.STATE_STANDBY:
		return
	rec["state_before_sleep"] = inst.state
	rec["sleeping"] = true
	inst.state = FacilityInstance.STATE_SLEEPING
	records[instance_id] = rec
	facility_slept.emit(instance_id)


func _wake(instance_id: String) -> void:
	var rec: Dictionary = records.get(instance_id, {})
	if rec.is_empty() or not bool(rec.get("sleeping", false)):
		return
	rec["sleeping"] = false
	var inst: FacilityInstance = rec.get("instance", null)
	if inst != null and inst.state == FacilityInstance.STATE_SLEEPING:
		var before := String(rec.get("state_before_sleep", ""))
		if before == FacilityInstance.STATE_ACTIVE or before == FacilityInstance.STATE_STANDBY:
			inst.state = before
	rec["state_before_sleep"] = ""
	records[instance_id] = rec
	facility_woke.emit(instance_id)


# ---------------------------------------------------------------- 调度入口
## 由 SimulationScheduler 调用。now_minutes 可显式传入，便于无头测试固定相位。
func simulate_tick(minutes: int, now_minutes: int = -1) -> Dictionary:
	if minutes <= 0:
		return {"world_minutes": _world_now(), "processed": 0, "deferred": 0}
	var start_usec := Time.get_ticks_usec()
	var now := now_minutes if now_minutes >= 0 else _world_now()
	var due_ids := _take_due(now)
	var dirty_ids: Array = _dirty.keys().duplicate()
	var dirty_count := dirty_ids.size()
	var due_count := due_ids.size()
	var seen: Dictionary = {}
	var candidates: Array = []
	for raw in due_ids + dirty_ids:
		var iid := String(raw)
		if seen.has(iid) or not records.has(iid):
			continue
		seen[iid] = true
		candidates.append(records[iid])

	batch_started.emit(now, candidates.size())
	var skipped_sleeping := 0
	var skipped_disabled := 0
	var ready: Array = []
	for raw in candidates:
		var rec: Dictionary = raw
		var iid := String(rec.get("instance_id", ""))
		var inst: FacilityInstance = rec.get("instance", null)
		if inst == null:
			_dirty.erase(iid)
			continue
		var module_id := String(rec.get("module", "none"))
		if module_id == "none":
			_dirty.erase(iid)
			continue
		if inst.state == FacilityInstance.STATE_DISABLED \
				or inst.state == FacilityInstance.STATE_FAULTED \
				or inst.state == FacilityInstance.STATE_UNAVAILABLE:
			skipped_disabled += 1
			_dirty.erase(iid)
			continue
		# 低频设施可以在睡眠中等到期；真正结算前先恢复可运行状态，
		# 避免专业模块在 sleeping 状态上执行生产/消耗逻辑。
		if bool(rec.get("sleeping", false)) and due_ids.has(iid):
			_wake(iid)
		if bool(rec.get("sleeping", false)) and not _dirty.has(iid) and not due_ids.has(iid):
			skipped_sleeping += 1
			continue
		if not _modules.has(module_id):
			# 未接入模块不伪装运行；清掉本次 dirty，模块注册时会重新补入。
			_dirty.erase(iid)
			continue
		ready.append(rec)

	ready.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa := int(a.get("priority", 3))
		var pb := int(b.get("priority", 3))
		if pa != pb:
			return pa < pb
		return String(a.get("instance_id", "")) < String(b.get("instance_id", ""))
	)

	var deferred := 0
	var limit := maxi(max_batch_instances, 0)
	if limit > 0 and ready.size() > limit:
		deferred = ready.size() - limit
		for i in range(limit, ready.size()):
			var extra: Dictionary = ready[i]
			_dirty[String(extra.get("instance_id", ""))] = true
		ready = ready.slice(0, limit)

	# 先清掉本批原始 dirty，handler 在回调内重新 mark_dirty 的标记会保留下来。
	for raw in ready:
		_dirty.erase(String((raw as Dictionary).get("instance_id", "")))

	var groups: Dictionary = {}
	for raw in ready:
		var rec: Dictionary = raw
		var mid := String(rec.get("module", "none"))
		if not groups.has(mid):
			groups[mid] = []
		(groups[mid] as Array).append(rec)

	var module_ids: Array = groups.keys()
	module_ids.sort()
	var processed := 0
	for raw_mid in module_ids:
		var mid := String(raw_mid)
		var handler: Object = _modules.get(mid, null)
		if handler == null or not handler.has_method("simulate_batch"):
			continue
		var entities: Array = []
		for raw in (groups[mid] as Array):
			var rec: Dictionary = raw
			var last := int(rec.get("last_simulated", now))
			entities.append({
				"instance_id": String(rec.get("instance_id", "")),
				"definition_id": String(rec.get("definition_id", "")),
				"module": mid,
				"elapsed_minutes": maxi(now - last, 0),
				"last_simulated_world_minutes": last,
				"instance": rec.get("instance", null),
			})
		handler.call("simulate_batch", {
			"world_minutes": now,
			"tick_minutes": minutes,
			"service": self,
		}, entities)
		for raw in (groups[mid] as Array):
			var rec: Dictionary = raw
			var elapsed := maxi(now - int(rec.get("last_simulated", now)), 0)
			_finish_entry(rec, now)
			processed += 1
			facility_simulated.emit(String(rec.get("instance_id", "")), mid, elapsed)

	var usec := Time.get_ticks_usec() - start_usec
	last_batch_processed = processed
	last_batch_deferred = deferred
	metrics.record_batch(usec, processed, skipped_sleeping, skipped_disabled,
		deferred, dirty_count, due_count)
	if warn_batch_usec > 0 and usec > warn_batch_usec:
		metrics.over_budget_count += 1
		batch_over_budget.emit(now, usec, processed)
	batch_finished.emit(now, processed, deferred)
	return {"world_minutes": now, "processed": processed, "deferred": deferred}


func _finish_entry(rec: Dictionary, now: int) -> void:
	var iid := String(rec.get("instance_id", ""))
	rec["last_simulated"] = now
	var mode := String(rec.get("update", UPDATE_EVENT))
	if mode == UPDATE_TICK or mode == UPDATE_LOW_FREQUENCY:
		var due := now + maxi(int(rec.get("interval_minutes", 10)), 1)
		rec["next_due"] = due
		_schedule(iid, due)
	if mode == UPDATE_EVENT and bool(rec.get("sleepable", true)) and not _dirty.has(iid):
		_sleep(iid)
	elif mode == UPDATE_LOW_FREQUENCY and bool(rec.get("sleepable", true)) and not _dirty.has(iid):
		_sleep(iid)
	elif _dirty.has(iid):
		_wake(iid)
	records[iid] = rec


# ---------------------------------------------------------------- 只读快照
func snapshot() -> Dictionary:
	var sleeping := 0
	var dirty_count := _dirty.size()
	var module_counts: Dictionary = {}
	for rec in records.values():
		var item: Dictionary = rec
		if bool(item.get("sleeping", false)):
			sleeping += 1
		var mid := String(item.get("module", "none"))
		module_counts[mid] = int(module_counts.get(mid, 0)) + 1
	return {
		"world_minutes": _world_now(),
		"facility_count": records.size(),
		"dirty_count": dirty_count,
		"scheduled_count": _scheduled_due.size(),
		"due_bucket_count": _due.size(),
		"sleeping_count": sleeping,
		"module_counts": module_counts,
		"registered_modules": _modules.size(),
		"last_batch_processed": last_batch_processed,
		"last_batch_deferred": last_batch_deferred,
		"metrics": metrics.to_dict(),
	}


func module_ids() -> Array:
	var out: Array = _modules.keys()
	out.sort()
	return out


func is_sleeping(instance_id: String) -> bool:
	return bool((records.get(instance_id, {}) as Dictionary).get("sleeping", false))


func _world_now() -> int:
	if is_instance_valid(TimeManager) and TimeManager.has_method("get_world_minutes_total"):
		return TimeManager.get_world_minutes_total()
	return 0
