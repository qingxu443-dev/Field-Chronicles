extends Node
## WaterNetwork —— 水利业务的唯一服务入口（P5）
##
## 边界：
## - 拓扑仍由 FacilityNetwork 维护；本服务不复制邻接表，只读取 water 连通分量。
## - 水量账本、泵 active、水箱储量/双开关、洒水器需求与土壤灌溉结算在本服务内完成。
## - 由 FacilitySimulationService 以模块 "water" 每 10 游戏分钟批量调用，不创建第二套调度器。
## - 管道不储水；水箱是首期唯一网络持久储水设施。
## - 1 WU = 1000 mWU；1 WU 对齐一次标准水壶浇水输入量。
##
## 结算顺序（每网络每 tick 一次）：
## 1) 计算 active 泵产水与可用水箱出水上限；
## 2) 收集洒水器覆盖格，只对已开垦且有作物的缺水格请求；
## 3) equal 最大公平分配，整数余数按网络游标轮换；
## 4) 通过 SoilManager.apply_irrigation 结算实际接纳量；
## 5) 泵剩余水按进水速率/容量补入水箱，未被接纳的水不扣账；
## 6) 记录守恒差值、需求、分配、实际耗水、溢出与诊断快照。

signal water_settled(network_id: String, result: Dictionary)
signal conservation_failed(network_id: String, delta_mwu: int)

const PowerSources := preload("res://scripts/power/power_sources.gd")

const MWU_PER_WU := 1000
const ROLE_PIPE := "pipe"
const ROLE_PUMP := "pump"
const ROLE_TANK := "tank"
const ROLE_SPRINKLER := "sprinkler"
const ROLE_VALVE := "valve"
const DEFAULT_PUMP_MWU_PER_TICK := 9000
const DEFAULT_TANK_CAPACITY_MWU := 45000
const DEFAULT_TANK_RATE_MWU_PER_TICK := 9000
const DEFAULT_DEMAND_MWU_PER_CELL := 1000
const TICK_MINUTES := 10
## 自动泵水位阈值（0–1，占水箱容量）。都是待平衡参数，写进 data/buildings.json 可覆盖。
const DEFAULT_AUTO_LOW_RATIO := 0.35
const DEFAULT_AUTO_HIGH_RATIO := 0.95

var tank_states: Dictionary = {}   # instance_id -> {stored_mwu, capacity_mwu, inlet_open, outlet_open}
var pump_states: Dictionary = {}   # instance_id -> {active, source_id, auto}
var auto_reasons: Dictionary = {}  # instance_id -> 最近一次自动判定的原因（诊断/UI 只读）
var power_reasons: Dictionary = {} # instance_id -> 最近一次动力不足的原因（诊断/UI 只读）
var last_ledgers: Dictionary = {}  # network_id -> result Dictionary
var load_errors: Array = []

var _cache_version: int = 0
var _cache: Dictionary = {}        # network_id -> {members, pumps, tanks, sprinklers, pipes}
var _cursors: Dictionary = {}      # cursor_key -> int
var _last_settled_tick: Dictionary = {} # network_id -> tick world minutes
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
	if is_instance_valid(FacilityNetwork):
		if not FacilityNetwork.networks_changed.is_connected(_on_networks_changed):
			FacilityNetwork.networks_changed.connect(_on_networks_changed)
	if is_instance_valid(FacilitySimulationService):
		FacilitySimulationService.register_module("water", self)
	sync_all()


# ---------------------------------------------------------------- 生命周期
func sync_all() -> void:
	if _syncing:
		return
	_syncing = true
	var seen: Dictionary = {}
	if is_instance_valid(BuildingManager):
		for inst in BuildingManager.instances:
			if inst is FacilityInstance:
				seen[inst.instance_id] = true
				_ensure_device_state(inst)
	for iid in pump_states.keys():
		if not seen.has(String(iid)):
			pump_states.erase(iid)
			auto_reasons.erase(String(iid))
			power_reasons.erase(String(iid))
	for iid in tank_states.keys():
		if not seen.has(String(iid)):
			tank_states.erase(iid)
	_syncing = false
	_invalidate_cache()


func _on_facility_placed(instance_id: String) -> void:
	var inst := _instance(instance_id)
	if inst != null:
		_ensure_device_state(inst)
	_invalidate_cache()


func _on_facility_removed(instance_id: String) -> void:
	pump_states.erase(instance_id)
	auto_reasons.erase(instance_id)
	power_reasons.erase(instance_id)
	tank_states.erase(instance_id)
	_invalidate_cache()


func _on_facility_changed(instance_id: String) -> void:
	var inst := _instance(instance_id)
	if inst != null:
		_ensure_device_state(inst)
	_invalidate_cache()


func _on_facilities_reloaded() -> void:
	sync_all()


func _on_facilities_cleared() -> void:
	pump_states.clear()
	auto_reasons.clear()
	power_reasons.clear()
	tank_states.clear()
	last_ledgers.clear()
	_cursors.clear()
	_last_settled_tick.clear()
	load_errors.clear()
	_invalidate_cache()


func _on_networks_changed(resource_type: String) -> void:
	if resource_type == "" or resource_type == "water":
		_invalidate_cache()


func _invalidate_cache() -> void:
	_cache_version += 1
	_cache.clear()


# ---------------------------------------------------------------- 设备状态
func _ensure_device_state(inst: FacilityInstance) -> void:
	var role := device_role(inst)
	if role == ROLE_PIPE or role == "":
		return
	if role == ROLE_PUMP:
		if not pump_states.has(inst.instance_id):
			var w := _water_def(inst)
			pump_states[inst.instance_id] = {
				"active": false,
				"source_id": String(w.get("source_id", "source_farm_well")),
				"auto": bool(_automation_def(inst).get("auto_default", false)),
			}
		else:
			var pst: Dictionary = pump_states[inst.instance_id]
			if not pst.has("auto"):
				pst["auto"] = bool(_automation_def(inst).get("auto_default", false))
				pump_states[inst.instance_id] = pst
		return
	if role == ROLE_TANK:
		var cap := tank_capacity(inst)
		if not tank_states.has(inst.instance_id):
			var cfg: Dictionary = inst.configuration
			var initial := clampi(int(cfg.get("stored_mwu", 0)), 0, cap)
			tank_states[inst.instance_id] = {
				"stored_mwu": initial,
				"capacity_mwu": cap,
				"inlet_open": bool(cfg.get("inlet_open", true)),
				"outlet_open": bool(cfg.get("outlet_open", true)),
			}
		else:
			var st: Dictionary = tank_states[inst.instance_id]
			st["capacity_mwu"] = cap
			st["stored_mwu"] = clampi(int(st.get("stored_mwu", 0)), 0, cap)
			tank_states[inst.instance_id] = st


func device_role(inst: FacilityInstance) -> String:
	if inst == null:
		return ""
	var w := _water_def(inst)
	return String(w.get("role", ""))


func _water_def(inst: FacilityInstance) -> Dictionary:
	if inst == null or not is_instance_valid(BuildingManager):
		return {}
	var def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
	var raw: Variant = def.get("water", {})
	return raw if raw is Dictionary else {}


## 自动灌溉参数。缺配置时按默认值工作，老数据包不需要同步改。
func _automation_def(inst: FacilityInstance) -> Dictionary:
	var w := _water_def(inst)
	var raw: Variant = w.get("automation", {})
	return raw if raw is Dictionary else {}


func tank_capacity(inst: FacilityInstance) -> int:
	var w := _water_def(inst)
	var cfg: Dictionary = inst.configuration if inst != null else {}
	var cap := int(cfg.get("capacity_mwu", w.get("capacity_mwu", DEFAULT_TANK_CAPACITY_MWU)))
	return maxi(cap, 0)


func tank_stored(instance_id: String) -> int:
	return int((tank_states.get(instance_id, {}) as Dictionary).get("stored_mwu", 0))


func pump_active(instance_id: String) -> bool:
	return bool((pump_states.get(instance_id, {}) as Dictionary).get("active", false))


func pump_auto(instance_id: String) -> bool:
	return bool((pump_states.get(instance_id, {}) as Dictionary).get("auto", false))


func pump_auto_reason(instance_id: String) -> String:
	return String(auto_reasons.get(instance_id, ""))


## 最近一次结算用的动力倍率（1.0 = 满功率）。没配置动力的水泵恒为 1.0。
func pump_power_ratio(instance_id: String) -> float:
	return float((pump_states.get(instance_id, {}) as Dictionary).get("power_ratio", 1.0))


func pump_power_reason(instance_id: String) -> String:
	return String(power_reasons.get(instance_id, ""))


## 自动泵开关。开启时校验角色、水源与耐久；关闭时立刻停机，避免留下“自动开起来的泵”。
func set_pump_auto(instance_id: String, auto: bool) -> Dictionary:
	var inst := _instance(instance_id)
	if inst == null:
		return {"ok": false, "error": "not_found", "message": "没有这个设施实例"}
	if device_role(inst) != ROLE_PUMP:
		return {"ok": false, "error": "not_pump", "message": "不是水泵"}
	if auto and not bool(_automation_def(inst).get("auto_available", true)):
		return {"ok": false, "error": "auto_unavailable", "message": "这台水泵不支持自动模式"}
	if auto and not _pump_source_ok(inst):
		return {"ok": false, "error": "no_water_source", "message": "水泵没有有效水源"}
	var st: Dictionary = pump_states.get(instance_id, {
		"active": false,
		"source_id": String(_water_def(inst).get("source_id", "source_farm_well")),
	})
	st["auto"] = auto
	if not auto:
		st["active"] = false
		auto_reasons[instance_id] = "已切回手动"
	pump_states[instance_id] = st
	_mark_dirty(instance_id)
	return {"ok": true, "instance_id": instance_id, "auto": auto,
		"active": bool(st.get("active", false))}


func valve_open(instance_id: String) -> bool:
	var inst := _instance(instance_id)
	if inst == null or device_role(inst) != ROLE_VALVE:
		return false
	return bool(inst.configuration.get("flow_enabled", true))

func pump_source_ok(instance_id: String) -> bool:
	var inst := _instance(instance_id)
	if inst == null or device_role(inst) != ROLE_PUMP:
		return false
	return _pump_source_ok(inst)




# ---------------------------------------------------------------- 设备命令（P5 业务 API；P6 再暴露给 UI）
func command_device(instance_id: String, command: String, args: Dictionary = {}) -> Dictionary:
	var inst := _instance(instance_id)
	if inst == null:
		return {"ok": false, "error": "not_found", "message": "没有这个设施实例"}
	var role := device_role(inst)
	match command:
		"set_pump_auto":
			if role != ROLE_PUMP:
				return {"ok": false, "error": "not_pump", "message": "不是水泵"}
			return set_pump_auto(instance_id, bool(args.get("auto", true)))
		"set_pump_active":
			if role != ROLE_PUMP:
				return {"ok": false, "error": "not_pump", "message": "不是水泵"}
			var active := bool(args.get("active", false))
			if active and String(inst.state) != FacilityInstance.STATE_ACTIVE:
				return {"ok": false, "error": "inactive_facility", "message": "设施未启用"}
			if active and not FacilityDurability.is_operational(instance_id):
				return {"ok": false, "error": "durability", "message": "水泵耐久不足，先检修"}
			if active and not _pump_source_ok(inst):
				return {"ok": false, "error": "no_water_source", "message": "水泵没有有效水源"}
			var st: Dictionary = pump_states.get(instance_id, {"active": false, "source_id": ""})
			st["active"] = active
			pump_states[instance_id] = st
			_mark_dirty(instance_id)
			return {"ok": true, "instance_id": instance_id, "active": active}
		"set_tank_inlet":
			if role != ROLE_TANK:
				return {"ok": false, "error": "not_tank", "message": "不是水箱"}
			var st_in: Dictionary = tank_states.get(instance_id, {})
			st_in["inlet_open"] = bool(args.get("open", true))
			tank_states[instance_id] = st_in
			_mark_dirty(instance_id)
			return {"ok": true, "instance_id": instance_id, "inlet_open": st_in["inlet_open"]}
		"set_tank_outlet":
			if role != ROLE_TANK:
				return {"ok": false, "error": "not_tank", "message": "不是水箱"}
			var st_out: Dictionary = tank_states.get(instance_id, {})
			st_out["outlet_open"] = bool(args.get("open", true))
			tank_states[instance_id] = st_out
			_mark_dirty(instance_id)
			return {"ok": true, "instance_id": instance_id, "outlet_open": st_out["outlet_open"]}
		"set_tank_stored":
			if role != ROLE_TANK:
				return {"ok": false, "error": "not_tank", "message": "不是水箱"}
			var st_store: Dictionary = tank_states.get(instance_id, {})
			var cap := tank_capacity(inst)
			var requested := maxi(int(args.get("stored_mwu", 0)), 0)
			var clamped := mini(requested, cap)
			st_store["stored_mwu"] = clamped
			tank_states[instance_id] = st_store
			_mark_dirty(instance_id)
			return {"ok": true, "instance_id": instance_id, "stored_mwu": clamped,
				"clamped": clamped != requested}
		"set_valve_open":
			if role != ROLE_VALVE:
				return {"ok": false, "error": "not_valve", "message": "不是水阀"}
			var open := bool(args.get("open", true))
			if not BuildingManager.set_instance_configuration(instance_id, "flow_enabled", open):
				return {"ok": false, "error": "config_failed", "message": "水阀开关失败"}
			_mark_dirty(instance_id)
			return {"ok": true, "instance_id": instance_id, "open": open}
		"toggle_valve":
			if role != ROLE_VALVE:
				return {"ok": false, "error": "not_valve", "message": "不是水阀"}
			return command_device(instance_id, "set_valve_open", {"open": not valve_open(instance_id)})
		"rotate_sprinkler":
			if role != ROLE_SPRINKLER:
				return {"ok": false, "error": "not_sprinkler", "message": "不是洒水器"}
			var res := BuildingManager.rotate_facility(instance_id, int(args.get("delta", 1)))
			if bool(res.get("ok", false)):
				_mark_dirty(instance_id)
			return res
	return {"ok": false, "error": "unknown_command", "message": "未知设备命令：%s" % command}


func _mark_dirty(instance_id: String) -> void:
	if is_instance_valid(FacilitySimulationService):
		FacilitySimulationService.mark_dirty(instance_id, "water_command")


func _pump_source_ok(inst: FacilityInstance) -> bool:
	var w := _water_def(inst)
	var source_id := String(w.get("source_id", "source_farm_well"))
	if source_id == "":
		return true
	var src := WaterSourceProvider.get_source(source_id)
	if src.is_empty():
		return false
	var c: Array = src.get("cell", [])
	if c.size() < 2:
		return false
	var src_cell := Vector2i(int(c[0]), int(c[1]))
	var reach := maxi(int(w.get("source_range", 2)), 1)
	return absi(inst.cell.x - src_cell.x) + absi(inst.cell.y - src_cell.y) <= reach


# ---------------------------------------------------------------- 拓扑与设备视图
func _instance(instance_id: String) -> FacilityInstance:
	if not is_instance_valid(BuildingManager):
		return null
	return BuildingManager.get_instance(instance_id)


func _build_cache() -> void:
	_cache.clear()
	if not is_instance_valid(FacilityNetwork):
		return
	var comps: Dictionary = FacilityNetwork.components("water")
	for raw_nid in comps.keys():
		var nid := String(raw_nid)
		var view := {
			"network_id": nid,
			"members": [],
			"pumps": [],
			"tanks": [],
			"sprinklers": [],
			"pipes": [],
			"valves": [],
		}
		for raw_iid in (comps[nid] as Array):
			var iid := String(raw_iid)
			var inst := _instance(iid)
			if inst == null:
				continue
			(view["members"] as Array).append(iid)
			match device_role(inst):
				ROLE_PUMP:
					(view["pumps"] as Array).append(iid)
				ROLE_TANK:
					(view["tanks"] as Array).append(iid)
				ROLE_SPRINKLER:
					(view["sprinklers"] as Array).append(iid)
				ROLE_PIPE:
					(view["pipes"] as Array).append(iid)
				ROLE_VALVE:
					(view["valves"] as Array).append(iid)
		for key in ["members", "pumps", "tanks", "sprinklers", "pipes", "valves"]:
			(view[key] as Array).sort()
		_cache[nid] = view


func _view(network_id: String) -> Dictionary:
	if _cache.is_empty():
		_build_cache()
	return _cache.get(network_id, {})


func rebuild_dirty_components() -> void:
	_invalidate_cache()
	if is_instance_valid(FacilityNetwork):
		FacilityNetwork.sync_all()
	_build_cache()


func coverage_cells(inst: FacilityInstance) -> Array:
	if inst == null:
		return []
	var pattern := String(_water_def(inst).get("coverage_pattern", "front_3x2"))
	var local: Array = [
		Vector2i(-1, -2), Vector2i(0, -2), Vector2i(1, -2),
		Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1),
	]
	if pattern == "front_3x2":
		local = local
	else:
		var raw: Variant = _water_def(inst).get("coverage_offsets", [])
		if raw is Array and not (raw as Array).is_empty():
			local = []
			for item in raw:
				if item is Array and (item as Array).size() >= 2:
					local.append(Vector2i(int(item[0]), int(item[1])))
	var out: Array = []
	for raw in local:
		var v: Vector2i = raw
		var r := v
		for _i in range(FacilityInstance.normalize_orientation(inst.orientation)):
			r = Vector2i(-r.y, r.x)
		out.append(inst.cell + r)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.y != b.y:
			return a.y < b.y
		return a.x < b.x
	)
	return out


# ---------------------------------------------------------------- 调度入口
func simulate_batch(context: Dictionary, entities: Array) -> void:
	settle_tick(context, entities)


## 由 FacilitySimulationService 调用；也可由测试/诊断显式调用。
func settle_tick(tick_context: Dictionary, entities: Array = []) -> Dictionary:
	var tick_minutes := maxi(int(tick_context.get("tick_minutes", TICK_MINUTES)), 1)
	var now := int(tick_context.get("world_minutes", _world_now()))
	var affected: Dictionary = {}
	if entities.is_empty():
		_build_cache()
		for nid in _cache.keys():
			affected[String(nid)] = true
	else:
		for raw in entities:
			var iid := String((raw as Dictionary).get("instance_id", ""))
			if iid == "" or not is_instance_valid(FacilityNetwork):
				continue
			var nid := FacilityNetwork.network_id("water", iid)
			if nid != "":
				affected[nid] = true
	var net_ids: Array = affected.keys()
	net_ids.sort()
	var total := {
		"tick_minutes": tick_minutes,
		"world_minutes": now,
		"networks": 0,
		"pump_mwu": 0,
		"tank_in_mwu": 0,
		"tank_out_mwu": 0,
		"demand_mwu": 0,
		"allocated_mwu": 0,
		"accepted_mwu": 0,
		"overflow_mwu": 0,
		"conservation_delta_mwu": 0,
	}
	for nid in net_ids:
		# 同一网络可能被多个实体带入，只结算一次。
		if int(_last_settled_tick.get(String(nid), -1)) == now:
			continue
		var res := _settle_network(String(nid), tick_minutes, now)
		if res.is_empty():
			continue
		_last_settled_tick[String(nid)] = now
		last_ledgers[String(nid)] = res
		total["networks"] = int(total["networks"]) + 1
		for key in ["pump_mwu", "tank_in_mwu", "tank_out_mwu", "demand_mwu",
				"allocated_mwu", "accepted_mwu", "overflow_mwu", "conservation_delta_mwu"]:
			total[key] = int(total[key]) + int(res.get(key, 0))
		water_settled.emit(String(nid), res.duplicate(true))
		if int(res.get("conservation_delta_mwu", 0)) != 0:
			conservation_failed.emit(String(nid), int(res.get("conservation_delta_mwu", 0)))
	return total


## ---------------------------------------------------------------- 自动灌溉
## 每个 tick 结算前先决定自动泵开/停，带滞回，避免每 tick 抖动。
## 规则（阈值来自 data/buildings.json 的 water.automation，均可覆盖）：
## - 已开：田间有缺水格，或网络最低水位 < high_ratio 时继续；否则停。
## - 已停：田间有缺水格，或最低水位 < low_ratio 时启动。
## - 没有水箱的网络只看缺水格。设施停用、耐久不足、水源失效一律停机并写明原因。
func _apply_auto_pumps(view: Dictionary) -> void:
	var thirsty := _network_has_thirsty_cells(view)
	var ratio := _network_tank_ratio(view)
	for raw_iid in view.get("pumps", []):
		var iid := String(raw_iid)
		if not pump_auto(iid):
			continue
		var inst := _instance(iid)
		if inst == null:
			continue
		if String(inst.state) != FacilityInstance.STATE_ACTIVE:
			_set_auto_pump(iid, false, "自动：设施已停用")
			continue
		if not FacilityDurability.is_operational(iid):
			_set_auto_pump(iid, false, "自动：耐久不足，等待检修")
			continue
		if not _pump_source_ok(inst):
			_set_auto_pump(iid, false, "自动：没有有效水源")
			continue
		# 自动泵必须由风车/水轮供能；手动摇泵不受这条限制（玩家自己出力）。
		var power_def := _pump_power_def(inst)
		var power_ratio := 1.0
		if not power_def.is_empty():
			power_ratio = _refresh_power(inst)
			if power_ratio <= 0.0:
				_set_auto_pump(iid, false, "自动：没有动力（%s）" % String(
					PowerSources.supply_for_pump(inst).get("reason", "半径为 0")))
				continue
		var low := clampf(float(_automation_def(inst).get("low_ratio", DEFAULT_AUTO_LOW_RATIO)), 0.0, 1.0)
		var high := clampf(float(_automation_def(inst).get("high_ratio", DEFAULT_AUTO_HIGH_RATIO)), low, 1.0)
		var active := pump_active(iid)
		var high_water := ratio < 0.0 or ratio >= high
		var power_note := "" if power_ratio >= 0.999 else " · 动力 %.0f%%" % (power_ratio * 100.0)
		if active:
			if thirsty:
				_set_auto_pump(iid, true, "自动：田间缺水" + power_note)
			elif not high_water:
				_set_auto_pump(iid, true, "自动：水箱未满" + power_note)
			else:
				_set_auto_pump(iid, false, "自动：田间不缺水且水箱已满")
		else:
			if thirsty:
				_set_auto_pump(iid, true, "自动：田间缺水" + power_note)
			elif ratio >= 0.0 and ratio < low:
				_set_auto_pump(iid, true, "自动：水箱低于 %.0f%%" % (low * 100.0))
			else:
				_set_auto_pump(iid, false, "自动：待机")


func _set_auto_pump(instance_id: String, active: bool, reason: String) -> void:
	var st: Dictionary = pump_states.get(instance_id, {})
	if st.is_empty():
		return
	if bool(st.get("active", false)) == active and String(auto_reasons.get(instance_id, "")) == reason:
		return
	st["active"] = active
	pump_states[instance_id] = st
	auto_reasons[instance_id] = reason


func _network_has_thirsty_cells(view: Dictionary) -> bool:
	for raw_iid in view.get("sprinklers", []):
		var inst := _instance(String(raw_iid))
		if inst == null:
			continue
		for c in coverage_cells(inst):
			if _cell_needs_water(c):
				return true
	return false


## 网络整体水位（0–1）。没有水箱时返回 -1，调用方据此只看缺水格。
func _network_tank_ratio(view: Dictionary) -> float:
	var stored := 0
	var capacity := 0
	for raw_iid in view.get("tanks", []):
		var st: Dictionary = tank_states.get(String(raw_iid), {})
		stored += int(st.get("stored_mwu", 0))
		capacity += int(st.get("capacity_mwu", 0))
	if capacity <= 0:
		return -1.0
	return float(stored) / float(capacity)


func _settle_network(network_id: String, tick_minutes: int, now: int) -> Dictionary:
	var view := _view(network_id)
	if view.is_empty():
		return {}
	# 自动泵先决定这一 tick 开还是停，再照常产水；手动泵完全不受影响。
	_apply_auto_pumps(view)
	var scale := float(tick_minutes) / float(TICK_MINUTES)
	var produced := 0
	var active_pumps := 0
	for raw_iid in view["pumps"]:
		var iid := String(raw_iid)
		if pump_active(iid):
			produced += _pump_output(_instance(iid), scale)
			active_pumps += 1

	var tanks: Array = view["tanks"]
	var tank_out_cap := 0
	for raw_iid in tanks:
		var iid := String(raw_iid)
		var st: Dictionary = tank_states.get(iid, {})
		if bool(st.get("outlet_open", true)):
			tank_out_cap += mini(int(st.get("stored_mwu", 0)), _tank_rate_out(_instance(iid), scale))

	# 1) 覆盖格去重；重叠时按网络游标轮换归属，避免固定洒水器长期占优。
	var cell_owners: Dictionary = {} # Vector2i -> Array[iid]
	for raw_iid in view["sprinklers"]:
		var iid := String(raw_iid)
		var inst := _instance(iid)
		for c in coverage_cells(inst):
			if not _cell_needs_water(c):
				continue
			if not cell_owners.has(c):
				cell_owners[c] = []
			(cell_owners[c] as Array).append(iid)
	var cursor := int(_cursors.get(network_id, 0))
	var assigned: Dictionary = {} # iid -> Array[cell]
	var requests: Dictionary = {}
	for c in cell_owners.keys():
		var owners: Array = cell_owners[c]
		owners.sort()
		var owner := String(owners[cursor % owners.size()])
		if not assigned.has(owner):
			assigned[owner] = []
		(assigned[owner] as Array).append(c)
		requests[owner] = int(requests.get(owner, 0)) + _demand_for_cell(_instance(owner))
	_cursors[network_id] = cursor + 1

	var total_demand := 0
	for v in requests.values():
		total_demand += int(v)
	var supply_capacity := produced + tank_out_cap
	var supply_for_demand := mini(total_demand, supply_capacity)
	var alloc := allocate_equal(requests, supply_for_demand, network_id + "|consumer")

	# 2) 实际土壤接纳；不足按格再公平切分，未接纳的水不扣账。
	var accepted := 0
	var allocated := 0
	for raw_iid in assigned.keys():
		var iid := String(raw_iid)
		var cells: Array = assigned[iid]
		cells.sort()
		var cell_requests: Dictionary = {}
		for c in cells:
			cell_requests[c] = _demand_for_cell(_instance(iid))
		var cell_alloc := allocate_equal(cell_requests, int(alloc.get(iid, 0)),
			network_id + "|" + iid + "|cell")
		for c in cells:
			var amount := int(cell_alloc.get(c, 0))
			allocated += amount
			if amount <= 0:
				continue
			var res: Dictionary = SoilManager.apply_irrigation(c, amount, now)
			accepted += int(res.get("accepted_mwu", 0))

	# 3) 水箱只承担泵产水之外的差额；泵剩余水再按速率/容量回充。
	var from_pump := mini(accepted, produced)
	var tank_out_needed := maxi(accepted - from_pump, 0)
	var drawn := _draw_from_tanks(tanks, tank_out_needed, scale, network_id + "|out")
	var pump_surplus := maxi(produced - from_pump, 0)
	var tank_in := _fill_tanks(tanks, pump_surplus, scale, network_id + "|in")
	var overflow := maxi(pump_surplus - tank_in, 0)
	var conservation := (produced + drawn) - (accepted + tank_in + overflow)

	var stored_total := 0
	var capacity_total := 0
	for raw_iid in tanks:
		var iid := String(raw_iid)
		var st: Dictionary = tank_states.get(iid, {})
		stored_total += int(st.get("stored_mwu", 0))
		capacity_total += int(st.get("capacity_mwu", 0))

	return {
		"network_id": network_id,
		"tick_minutes": tick_minutes,
		"world_minutes": now,
		"member_count": (view["members"] as Array).size(),
		"pump_count": (view["pumps"] as Array).size(),
		"active_pump_count": active_pumps,
		"tank_count": tanks.size(),
		"sprinkler_count": (view["sprinklers"] as Array).size(),
		"valve_count": (view["valves"] as Array).size(),
		"pipe_count": (view["pipes"] as Array).size(),
		"pump_mwu": produced,
		"pump_output_mwu": produced,
		"tank_stored_mwu": stored_total,
		"tank_capacity_mwu": capacity_total,
		"tank_out_capacity_mwu": tank_out_cap,
		"tank_in_mwu": tank_in,
		"tank_out_mwu": drawn,
		"demand_mwu": total_demand,
		"allocated_mwu": allocated,
		"accepted_mwu": accepted,
		"overflow_mwu": overflow,
		"conservation_delta_mwu": conservation,
		"active_pumps": active_pumps,
	}


func _cell_needs_water(c: Vector2i) -> bool:
	if not is_instance_valid(SoilManager):
		return false
	var cell = SoilManager.get_cell(c)
	if cell == null:
		return false
	if not bool(cell.tilled):
		return false
	if String(cell.crop_id) == "":
		return false
	return float(cell.moisture) < 0.98


func _demand_for_cell(inst: FacilityInstance) -> int:
	if inst == null:
		return 0
	return maxi(int(_water_def(inst).get("demand_mwu_per_cell", DEFAULT_DEMAND_MWU_PER_CELL)), 0)


func _pump_output(inst: FacilityInstance, scale: float) -> int:
	if inst == null:
		return 0
	var rate := maxi(int(_water_def(inst).get("pump_mwu_per_tick", DEFAULT_PUMP_MWU_PER_TICK)), 0)
	var ratio := 1.0
	# 只有自动模式吃动力：手动摇泵按满速出水，玩家自己出力就是动力。
	if pump_auto(inst.instance_id) and not _pump_power_def(inst).is_empty():
		ratio = _refresh_power(inst)
	return int(round(float(rate) * scale * ratio))


## 水泵当前的动力配置（data/buildings.json 的 water.power）。空字典＝不耗动力。
func _pump_power_def(inst: FacilityInstance) -> Dictionary:
	var raw: Variant = _water_def(inst).get("power", {})
	return raw if raw is Dictionary else {}


## 重新计算并缓存动力倍率，供结算、面板与台账共用。
func _refresh_power(inst: FacilityInstance) -> float:
	if inst == null:
		return 1.0
	if _pump_power_def(inst).is_empty():
		return 1.0
	var res := PowerSources.supply_for_pump(inst)
	var ratio := float(res.get("capped_ratio", 0.0))
	var st: Dictionary = pump_states.get(inst.instance_id, {})
	st["power_ratio"] = ratio
	st["power_supply"] = int(res.get("supply", 0))
	st["power_demand"] = int(res.get("demand", 0))
	pump_states[inst.instance_id] = st
	power_reasons[inst.instance_id] = String(res.get("reason", ""))
	return ratio


func _tank_rate_out(inst: FacilityInstance, scale: float) -> int:
	if inst == null:
		return 0
	var rate := maxi(int(_water_def(inst).get("rate_out_mwu_per_tick", DEFAULT_TANK_RATE_MWU_PER_TICK)), 0)
	return int(round(float(rate) * scale))


func _tank_rate_in(inst: FacilityInstance, scale: float) -> int:
	if inst == null:
		return 0
	var rate := maxi(int(_water_def(inst).get("rate_in_mwu_per_tick", DEFAULT_TANK_RATE_MWU_PER_TICK)), 0)
	return int(round(float(rate) * scale))


## equal 最大公平分配：先均分，无法整除的余数按稳定顺序/游标轮换，再对未满足请求迭代。
func allocate_equal(requests: Dictionary, total_mwu: int, cursor_key: String = "") -> Dictionary:
	var out: Dictionary = {}
	var ids: Array = requests.keys()
	ids.sort()
	for key in ids:
		out[key] = 0
	var left := maxi(total_mwu, 0)
	if left <= 0 or ids.is_empty():
		return out
	var cursor := int(_cursors.get(cursor_key, 0))
	var rounds := 0
	while left > 0 and rounds < 64:
		rounds += 1
		var active: Array = []
		for i in range(ids.size()):
			var key = ids[(i + cursor) % ids.size()]
			if int(requests.get(key, 0)) > int(out.get(key, 0)):
				active.append(key)
		if active.is_empty():
			break
		var share := left / active.size()
		if share <= 0:
			for i in range(mini(left, active.size())):
				var key = active[i]
				out[key] = int(out.get(key, 0)) + 1
				left -= 1
			break
		var granted := 0
		for key in active:
			var need := int(requests.get(key, 0)) - int(out.get(key, 0))
			var give := mini(share, need)
			out[key] = int(out.get(key, 0)) + give
			granted += give
		if granted <= 0:
			break
		left -= granted
	_cursors[cursor_key] = (cursor + 1) % maxi(ids.size(), 1)
	return out


func _draw_from_tanks(tanks: Array, amount: int, scale: float, cursor_key: String) -> int:
	var left := maxi(amount, 0)
	if left <= 0 or tanks.is_empty():
		return 0
	var ordered := _rotated_ids(tanks, cursor_key)
	var drawn := 0
	for raw_iid in ordered:
		if left <= 0:
			break
		var iid := String(raw_iid)
		var st: Dictionary = tank_states.get(iid, {})
		if not bool(st.get("outlet_open", true)):
			continue
		var cap := mini(int(st.get("stored_mwu", 0)), _tank_rate_out(_instance(iid), scale))
		var take := mini(cap, left)
		if take <= 0:
			continue
		st["stored_mwu"] = int(st.get("stored_mwu", 0)) - take
		tank_states[iid] = st
		drawn += take
		left -= take
	return drawn


func _fill_tanks(tanks: Array, amount: int, scale: float, cursor_key: String) -> int:
	var left := maxi(amount, 0)
	if left <= 0 or tanks.is_empty():
		return 0
	var ordered := _rotated_ids(tanks, cursor_key)
	var filled := 0
	for raw_iid in ordered:
		if left <= 0:
			break
		var iid := String(raw_iid)
		var st: Dictionary = tank_states.get(iid, {})
		if not bool(st.get("inlet_open", true)):
			continue
		var room := maxi(int(st.get("capacity_mwu", 0)) - int(st.get("stored_mwu", 0)), 0)
		var cap := mini(room, _tank_rate_in(_instance(iid), scale))
		var give := mini(cap, left)
		if give <= 0:
			continue
		st["stored_mwu"] = int(st.get("stored_mwu", 0)) + give
		tank_states[iid] = st
		filled += give
		left -= give
	return filled


func _rotated_ids(ids: Array, cursor_key: String) -> Array:
	var ordered := ids.duplicate()
	ordered.sort()
	if ordered.is_empty():
		return ordered
	var cursor := int(_cursors.get(cursor_key, 0))
	var out: Array = []
	for i in range(ordered.size()):
		out.append(ordered[(i + cursor) % ordered.size()])
	_cursors[cursor_key] = (cursor + 1) % ordered.size()
	return out


# ---------------------------------------------------------------- 只读快照
func get_device_connection_state(instance_id: String) -> Dictionary:
	var inst := _instance(instance_id)
	if inst == null:
		return {"ok": false, "error": "not_found"}
	var role := device_role(inst)
	var nid := ""
	if is_instance_valid(FacilityNetwork):
		nid = FacilityNetwork.network_id("water", instance_id)
	var out := {
		"ok": true,
		"instance_id": instance_id,
		"definition_id": inst.definition_id,
		"role": role,
		"network_id": nid,
		"connected": nid != "",
		"orientation": inst.orientation,
		"state": inst.state,
	}
	if role == ROLE_PUMP:
		out["active"] = pump_active(instance_id)
		out["auto"] = pump_auto(instance_id)
		out["auto_reason"] = pump_auto_reason(instance_id)
		out["power_ratio"] = pump_power_ratio(instance_id)
		out["power_supply"] = int((pump_states.get(instance_id, {}) as Dictionary).get("power_supply", 0))
		out["power_demand"] = int((pump_states.get(instance_id, {}) as Dictionary).get("power_demand", 0))
		out["power_reason"] = String(power_reasons.get(instance_id, ""))
		out["source_id"] = String((pump_states.get(instance_id, {}) as Dictionary).get("source_id", ""))
	elif role == ROLE_TANK:
		var st: Dictionary = tank_states.get(instance_id, {})
		out["stored_mwu"] = int(st.get("stored_mwu", 0))
		out["capacity_mwu"] = int(st.get("capacity_mwu", tank_capacity(inst)))
		out["inlet_open"] = bool(st.get("inlet_open", true))
		out["outlet_open"] = bool(st.get("outlet_open", true))
	elif role == ROLE_SPRINKLER:
		out["coverage_cells"] = coverage_cells(inst)
	elif role == ROLE_VALVE:
		out["open"] = valve_open(instance_id)
		out["flow_enabled"] = bool(inst.configuration.get("flow_enabled", true))
	return out


func get_network_snapshot(network_id: String) -> Dictionary:
	var view := _view(network_id)
	if view.is_empty():
		return {"ok": false, "error": "not_found", "network_id": network_id}
	var ledger: Dictionary = last_ledgers.get(network_id, {})
	var stored := 0
	var capacity := 0
	for raw_iid in view["tanks"]:
		var st: Dictionary = tank_states.get(String(raw_iid), {})
		stored += int(st.get("stored_mwu", 0))
		capacity += int(st.get("capacity_mwu", 0))
	var out := {
		"ok": true,
		"network_id": network_id,
		"member_count": (view["members"] as Array).size(),
		"pump_count": (view["pumps"] as Array).size(),
		"tank_count": (view["tanks"] as Array).size(),
		"sprinkler_count": (view["sprinklers"] as Array).size(),
		"valve_count": (view["valves"] as Array).size(),
		"pipe_count": (view["pipes"] as Array).size(),
		"tank_stored_mwu": stored,
		"tank_capacity_mwu": capacity,
		"last_tick_world_minutes": int(ledger.get("world_minutes", -1)),
		"pump_output_mwu": int(ledger.get("pump_mwu", 0)),
		"tank_in_mwu": int(ledger.get("tank_in_mwu", 0)),
		"tank_out_mwu": int(ledger.get("tank_out_mwu", 0)),
		"demand_mwu": int(ledger.get("demand_mwu", 0)),
		"allocated_mwu": int(ledger.get("allocated_mwu", 0)),
		"accepted_mwu": int(ledger.get("accepted_mwu", 0)),
		"overflow_mwu": int(ledger.get("overflow_mwu", 0)),
		"conservation_delta_mwu": int(ledger.get("conservation_delta_mwu", 0)),
		"devices": view.duplicate(true),
	}
	return out


func snapshot() -> Dictionary:
	_build_cache()
	var tanks := tank_states.size()
	var stored := 0
	var capacity := 0
	for st in tank_states.values():
		stored += int((st as Dictionary).get("stored_mwu", 0))
		capacity += int((st as Dictionary).get("capacity_mwu", 0))
	var active := 0
	var auto_count := 0
	for iid in pump_states.keys():
		var pst: Dictionary = pump_states[iid]
		if bool(pst.get("active", false)):
			active += 1
		if bool(pst.get("auto", false)):
			auto_count += 1
	var flowers := 0
	var deficits := 0
	for nid in _cache.keys():
		var v: Dictionary = _cache[nid]
		flowers += (v["sprinklers"] as Array).size()
		var l: Dictionary = last_ledgers.get(String(nid), {})
		if int(l.get("conservation_delta_mwu", 0)) != 0:
			deficits += 1
	return {
		"schema_version": 1,
		"network_count": _cache.size(),
		"pipe_count": _count_cache("pipes"),
		"pump_count": pump_states.size(),
		"active_pump_count": active,
		"auto_pump_count": auto_count,
		"tank_count": tanks,
		"tank_stored_mwu": stored,
		"tank_capacity_mwu": capacity,
		"sprinkler_count": flowers,
		"conservation_failures": deficits,
		"last_ledgers": last_ledgers.duplicate(true),
	}


func _count_cache(key: String) -> int:
	var total := 0
	for v in _cache.values():
		total += ((v as Dictionary).get(key, []) as Array).size()
	return total


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	var tanks: Dictionary = {}
	for iid in tank_states.keys():
		var st: Dictionary = tank_states[iid]
		tanks[String(iid)] = {
			"stored_mwu": int(st.get("stored_mwu", 0)),
			"capacity_mwu": int(st.get("capacity_mwu", 0)),
			"inlet_open": bool(st.get("inlet_open", true)),
			"outlet_open": bool(st.get("outlet_open", true)),
		}
	var pumps: Dictionary = {}
	for iid in pump_states.keys():
		var pst: Dictionary = pump_states[iid]
		pumps[String(iid)] = {
			"active": bool(pst.get("active", false)),
			"source_id": String(pst.get("source_id", "source_farm_well")),
			"auto": bool(pst.get("auto", false)),
		}
	return {
		"schema_version": 3,
		"tanks": tanks,
		"pump_states": pumps,
		# 兼容 v1 水网块：只含 source_id 的旧字段继续写出，读取时优先 pump_states。
		"pump_sources": pumps.duplicate(true),
	}


## 必须在 BuildingManager.deserialize / facilities_reloaded 之后调用。
func deserialize(d: Dictionary) -> Dictionary:
	pump_states.clear()
	auto_reasons.clear()
	power_reasons.clear()
	tank_states.clear()
	last_ledgers.clear()
	_cursors.clear()
	_last_settled_tick.clear()
	load_errors.clear()
	sync_all()
	var loaded := 0
	var loaded_pumps := 0
	var skipped := 0
	var raw_tanks: Variant = d.get("tanks", {})
	if raw_tanks is Dictionary:
		for raw_iid in (raw_tanks as Dictionary).keys():
			var iid := String(raw_iid)
			var inst := _instance(iid)
			if inst == null or device_role(inst) != ROLE_TANK:
				skipped += 1
				load_errors.append({"instance_id": iid, "reason": "tank_not_found"})
				continue
			var src: Dictionary = (raw_tanks as Dictionary)[raw_iid]
			var cap := tank_capacity(inst)
			var requested := maxi(int(src.get("stored_mwu", 0)), 0)
			var stored := mini(requested, cap)
			if requested > cap:
				load_errors.append({"instance_id": iid, "reason": "stored_over_capacity",
					"requested": requested, "capacity": cap})
			tank_states[iid] = {
				"stored_mwu": stored,
				"capacity_mwu": cap,
				"inlet_open": bool(src.get("inlet_open", true)),
				"outlet_open": bool(src.get("outlet_open", true)),
			}
			loaded += 1
	var raw_pumps: Variant = d.get("pump_states", d.get("pump_sources", {}))
	if raw_pumps is Dictionary:
		for iid in (raw_pumps as Dictionary).keys():
			var sid := String(iid)
			var inst := _instance(sid)
			if inst == null or device_role(inst) != ROLE_PUMP:
				skipped += 1
				load_errors.append({"instance_id": sid, "reason": "pump_not_found"})
				continue
			var src_raw: Variant = (raw_pumps as Dictionary)[iid]
			var src: Dictionary = src_raw if src_raw is Dictionary else {}
			var st: Dictionary = pump_states.get(sid, {"active": false, "source_id": "source_farm_well"})
			st["source_id"] = String(src.get("source_id", st.get("source_id", "source_farm_well")))
			# v2 及更老的档没有 auto，按手动处理；自动开关不能靠读档“复活”。
			st["auto"] = bool(src.get("auto", false))
			var active := bool(src.get("active", false))
			if active and String(inst.state) != FacilityInstance.STATE_ACTIVE:
				active = false
				load_errors.append({"instance_id": sid, "reason": "pump_inactive_facility"})
			st["active"] = active
			pump_states[sid] = st
			loaded_pumps += 1
	_invalidate_cache()
	return {
		"ok": true,
		"tanks_loaded": loaded,
		"pumps_loaded": loaded_pumps,
		"skipped": skipped,
		"errors": load_errors.duplicate(true),
	}


# ---------------------------------------------------------------- 工具
func _world_now() -> int:
	if is_instance_valid(TimeManager) and TimeManager.has_method("get_world_minutes_total"):
		return TimeManager.get_world_minutes_total()
	return 0
