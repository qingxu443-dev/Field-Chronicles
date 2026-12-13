extends RefCounted
class_name WaterDiagnostics
## WaterDiagnostics —— 水网 12 类统一诊断。
## 只读聚合 WaterNetwork / FacilityNetwork / 设施实例；不写水量、不改状态、不新增调度器。
## 每个问题固定输出：code、name、location、scope、reason、suggestion、severity。

const CODES := [
	"no_water_source",
	"pipe_disconnected",
	"pipe_blocked",
	"pump_inactive",
	"pump_insufficient",
	"tank_empty",
	"tank_full",
	"valve_closed",
	"facility_damaged",
	"irrigation_no_crop",
	"wrong_connection",
	"capacity_insufficient",
]

const NAMES := {
	"no_water_source": "水源缺失",
	"pipe_disconnected": "管道断开",
	"pipe_blocked": "管道堵塞",
	"pump_inactive": "水泵未启动",
	"pump_insufficient": "水泵供水不足",
	"tank_empty": "水箱为空",
	"tank_full": "水箱已满",
	"valve_closed": "阀门关闭",
	"facility_damaged": "设施损坏",
	"irrigation_no_crop": "灌溉范围无作物",
	"wrong_connection": "设施连接错误",
	"capacity_insufficient": "水网容量不足",
}


static func collect() -> Dictionary:
	var issues: Array = []
	var networks: Array = []
	var seen_networks := {}
	var capacity_seen := {}
	var last_ledgers: Dictionary = WaterNetwork.snapshot().get("last_ledgers", {}) as Dictionary
	for raw in BuildingManager.instances:
		if not (raw is FacilityInstance):
			continue
		var inst: FacilityInstance = raw
		var role := WaterNetwork.device_role(inst)
		if role == "":
			continue
		var iid := inst.instance_id
		var nid := String(FacilityNetwork.network_id("water", iid))
		var net: Dictionary = WaterNetwork.get_network_snapshot(nid) if nid != "" else {}
		var member_count := int(net.get("member_count", 0))
		if nid != "" and not seen_networks.has(nid):
			seen_networks[nid] = true
			networks.append({
				"network_id": nid,
				"member_count": member_count,
				"pump_count": int(net.get("pump_count", 0)),
				"tank_count": int(net.get("tank_count", 0)),
				"sprinkler_count": int(net.get("sprinkler_count", 0)),
				"pipe_count": int(net.get("pipe_count", 0)),
				"valve_count": int(net.get("valve_count", 0)),
				"tank_stored_mwu": int(net.get("tank_stored_mwu", 0)),
				"tank_capacity_mwu": int(net.get("tank_capacity_mwu", 0)),
			})
		if not FacilityDurability.is_operational(iid):
			_add(issues, "facility_damaged", inst, nid, "error",
				"设施不可运行：%s，耐久 %d/%d" % [
					_facility_state_label(String(inst.state)),
					FacilityDurability.current(iid), FacilityDurability.maximum(iid)],
				"到工坊管理站检修；材料不足时先补木材/石料/木板")
			continue
		match role:
			"pump":
				_diag_pump(issues, inst, nid, net)
			"tank":
				_diag_tank(issues, inst, nid, net)
			"sprinkler":
				_diag_sprinkler(issues, inst, nid, net)
			"valve":
				if not WaterNetwork.valve_open(iid):
					_add(issues, "valve_closed", inst, nid, "warning",
						"阀门关闭，所在管道被切断，两侧水网已拆分",
						"打开阀门；若本就要隔断，可忽略")
			"pipe":
				_diag_pipe(issues, inst, nid, member_count)
		_diag_connection(issues, inst, nid, member_count, net)
		_diag_capacity(issues, inst, nid, net, capacity_seen)
	var counts := {}
	for code in CODES:
		counts[code] = 0
	for raw_issue in issues:
		var code := String((raw_issue as Dictionary).get("code", ""))
		counts[code] = int(counts.get(code, 0)) + 1
	return {
		"ok": true,
		"issues": issues,
		"networks": networks,
		"counts": counts,
		"total": issues.size(),
		"error_count": _count_severity(issues, "error"),
		"warning_count": _count_severity(issues, "warning"),
	}


static func _diag_pump(issues: Array, inst: FacilityInstance, nid: String, net: Dictionary) -> void:
	var iid := inst.instance_id
	if not WaterNetwork.pump_source_ok(iid):
		_add(issues, "no_water_source", inst, nid, "error",
			"水泵附近没有可用水源，泵无法建立供水",
			"把水泵放到农场水井 2 格范围内，或先修复水源")
	if not WaterNetwork.pump_active(iid):
		_add(issues, "pump_inactive", inst, nid, "warning",
			"水泵已启用但当前未启动，网络只能靠水箱余水",
			"靠近水泵按 E 启动，或在水设施面板点“启动”")
		return
	var demand := int(net.get("demand_mwu", 0))
	var produced := int(net.get("pump_output_mwu", 0))
	if demand > 0 and produced < demand:
		_add(issues, "pump_insufficient", inst, nid, "warning",
			"泵本轮产水 %d mWU，网络需求 %d mWU" % [produced, demand],
			"增加水泵、错峰灌溉，或用水箱补峰")


static func _diag_tank(issues: Array, inst: FacilityInstance, nid: String, net: Dictionary) -> void:
	var iid := inst.instance_id
	var stored := WaterNetwork.tank_stored(iid)
	var cap := WaterNetwork.tank_capacity(inst)
	var cfg: Dictionary = inst.configuration
	if stored <= 0 and bool((WaterNetwork.tank_states.get(iid, {}) as Dictionary).get("outlet_open", true)):
		_add(issues, "tank_empty", inst, nid, "warning",
			"水箱储水 0/%d mWU，出水口开启但没有余水" % cap,
			"启动水泵补水，或检查进水口与上游阀门")
	if cap > 0 and stored >= cap:
		_add(issues, "tank_full", inst, nid, "info",
			"水箱已满 %d/%d mWU，继续进水会溢流" % [stored, cap],
			"用掉存水或扩容；满箱不是故障，但会浪费泵产水")
	if not bool((WaterNetwork.tank_states.get(iid, {}) as Dictionary).get("inlet_open", true)) \
			and bool(cfg.get("outlet_open", true)):
		_add(issues, "pipe_blocked", inst, nid, "warning",
			"水箱进水口关闭，上游来水无法进入",
			"打开进水口，或接受该水箱只出不进")


static func _diag_sprinkler(issues: Array, inst: FacilityInstance, nid: String, _net: Dictionary) -> void:
	var cells: Array = WaterNetwork.coverage_cells(inst)
	var crop_cells := 0
	for raw_cell in cells:
		var c: Vector2i = raw_cell
		var soil := SoilManager.get_cell(c)
		if soil != null and bool(soil.tilled) and String(soil.crop_id) != "":
			crop_cells += 1
	if crop_cells <= 0:
		_add(issues, "irrigation_no_crop", inst, nid, "warning",
			"洒水器覆盖 %d 格，但范围内没有已播种的耕地" % cells.size(),
			"把洒水器移到农田边，或先开垦/播种覆盖范围内的地块")


static func _diag_pipe(issues: Array, inst: FacilityInstance, nid: String, member_count: int) -> void:
	if bool(inst.configuration.get("blocked", false)):
		_add(issues, "pipe_blocked", inst, nid, "error",
			"管道被标记为堵塞，水无法通过",
			"清理/更换管道；该状态来自设施配置")
	if member_count <= 1:
		_add(issues, "pipe_disconnected", inst, nid, "warning",
			"管道没有与任何其他水设施连通",
			"检查相邻格端口方向，或用阀门/管道接回水网")


static func _diag_connection(issues: Array, inst: FacilityInstance, nid: String,
		member_count: int, net: Dictionary) -> void:
	if member_count <= 1:
		return
	var pumps := int(net.get("pump_count", 0))
	var tanks := int(net.get("tank_count", 0))
	var sprinklers := int(net.get("sprinkler_count", 0))
	var role := WaterNetwork.device_role(inst)
	if role == "sprinkler" and pumps <= 0 and tanks <= 0:
		_add(issues, "wrong_connection", inst, nid, "error",
			"洒水器所在网络既没有水泵也没有水箱，无法获得水",
			"把洒水器接到泵/箱所在网络，或在该网络增加水源")
	elif role == "pump" and tanks <= 0 and sprinklers <= 0:
		_add(issues, "wrong_connection", inst, nid, "warning",
			"水泵只连到管道/阀门，没有水箱或洒水器承接",
			"接上水箱或洒水器，否则产水只能溢流")


static func _diag_capacity(issues: Array, inst: FacilityInstance, nid: String,
		net: Dictionary, seen: Dictionary) -> void:
	var demand := int(net.get("demand_mwu", 0))
	var accepted := int(net.get("accepted_mwu", 0))
	var produced := int(net.get("pump_output_mwu", 0))
	if demand <= 0 or accepted >= demand or seen.has(nid):
		return
	# 泵产能不足已由 pump_insufficient 报出；这里只报“有水产不出/送不到”的容量瓶颈。
	if produced >= demand:
		seen[nid] = true
		_add(issues, "capacity_insufficient", inst, nid, "warning",
			"网络需求 %d mWU，实际接纳 %d mWU；泵产能足够但管路/水箱速率不足" % [demand, accepted],
			"增加管道/水箱出水速率，或拆分灌溉网络")


static func _add(issues: Array, code: String, inst: FacilityInstance, nid: String,
		severity: String, reason: String, suggestion: String) -> void:
	issues.append({
		"code": code,
		"name": String(NAMES.get(code, code)),
		"severity": severity,
		"instance_id": inst.instance_id,
		"definition_id": inst.definition_id,
		"facility_name": _facility_name(inst),
		"cell": [inst.cell.x, inst.cell.y],
		"location": "(%d, %d)" % [inst.cell.x, inst.cell.y],
		"network_id": nid,
		"scope": _scope(inst, nid),
		"reason": reason,
		"suggestion": suggestion,
	})


static func _scope(inst: FacilityInstance, nid: String) -> String:
	if nid == "":
		return "%s 自身" % _facility_name(inst)
	var net := WaterNetwork.get_network_snapshot(nid)
	return "网络 %s · %d 台设施" % [nid, int(net.get("member_count", 0))]


static func _facility_name(inst: FacilityInstance) -> String:
	var def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
	return String(def.get("name", inst.definition_id))


static func _facility_state_label(state: String) -> String:
	match state:
		"active":
			return "运行中"
		"disabled":
			return "停用"
		"faulted":
			return "故障"
		"unavailable":
			return "不可用"
		_:
			return state


static func _count_severity(issues: Array, sev: String) -> int:
	var n := 0
	for raw in issues:
		if String((raw as Dictionary).get("severity", "")) == sev:
			n += 1
	return n
