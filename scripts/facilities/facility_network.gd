extends Node
## FacilityNetwork —— 按资源类型维护设施端口的连通分量。
##
## P3 目标：
## - 端口按“边”连接，不靠每 tick 扫描全图；
## - 放置、旋转、拆除只重算受影响分量，不做全图拓扑重建；
## - 网络 ID 在局部变更时尽量稳定，合并时保留较小 ID。
##
## 这里只维护拓扑，不保存水量、电量或物品量；储量属于对应专业服务。

signal networks_changed(resource_type: String)

const RESOURCE_TYPES := ["water", "power", "item", "logic"]

var _ports_by_resource: Dictionary = {} # resource -> {instance_id: Array[FacilityPort]}
var _edge_index: Dictionary = {}        # resource -> {edge_key: Array[FacilityPort]}
var _adj: Dictionary = {}               # resource -> {instance_id: Array[instance_id]}
var _network_of: Dictionary = {}        # resource -> {instance_id: network_id}
var _networks: Dictionary = {}          # resource -> {network_id: Array[instance_id]}
var _network_seq: int = 0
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


func _on_facility_placed(instance_id: String) -> void:
	sync_instance(instance_id)


func _on_facility_removed(instance_id: String) -> void:
	sync_instance(instance_id)


func _on_facility_changed(instance_id: String) -> void:
	sync_instance(instance_id)


func _on_facilities_reloaded() -> void:
	sync_all()


func _on_facilities_cleared() -> void:
	clear()


func clear() -> void:
	_ports_by_resource.clear()
	_edge_index.clear()
	_adj.clear()
	_network_of.clear()
	_networks.clear()
	if not _syncing:
		networks_changed.emit("")


## 只在启动、读档、整批重建时使用。运行期放置/拆除必须走 sync_instance。
func sync_all() -> void:
	if _syncing:
		return
	_syncing = true
	clear()
	for inst in BuildingManager.instances:
		if inst is FacilityInstance:
			_add_instance(inst)
	for res in _ports_by_resource.keys():
		for iid in _ports_by_resource[res].keys():
			if String(_network_of.get(res, {}).get(iid, "")) == "":
				_assign_component(res, _bfs(res, String(iid)))
	_syncing = false
	for res in _ports_by_resource.keys():
		networks_changed.emit(String(res))


## 同步单个实例：只重算它原先所在的分量和变更后的新分量。
func sync_instance(instance_id: String) -> void:
	if _syncing:
		return
	var affected: Dictionary = {} # resource -> Array[member]
	for res in _ports_by_resource.keys():
		if _ports_by_resource[res].has(instance_id):
			affected[res] = _bfs(res, instance_id)
	_remove_instance(instance_id)
	var inst: FacilityInstance = BuildingManager.get_instance(instance_id)
	if inst != null:
		_add_instance(inst)
		for res in _ports_by_resource.keys():
			if _ports_by_resource[res].has(instance_id):
				if not affected.has(res):
					affected[res] = []
				if not (affected[res] as Array).has(instance_id):
					affected[res].append(instance_id)
	for res in affected.keys():
		_rebuild_components_around(res, affected[res])
	for res in affected.keys():
		networks_changed.emit(String(res))


func network_id(resource_type: String, instance_id: String) -> String:
	return String(_network_of.get(resource_type, {}).get(instance_id, ""))


func components(resource_type: String) -> Dictionary:
	return (_networks.get(resource_type, {}) as Dictionary).duplicate(true)


func instance_ids(resource_type: String) -> Array:
	return (_ports_by_resource.get(resource_type, {}) as Dictionary).keys()


func ports_of(instance_id: String, resource_type: String = "") -> Array:
	var out: Array = []
	if resource_type != "":
		out.assign((_ports_by_resource.get(resource_type, {}) as Dictionary).get(instance_id, []))
		return out
	for res in _ports_by_resource.keys():
		for p in (_ports_by_resource[res].get(instance_id, []) as Array):
			out.append(p)
	return out


func port_count(resource_type: String = "") -> int:
	if resource_type != "":
		var total := 0
		for arr in (_ports_by_resource.get(resource_type, {}) as Dictionary).values():
			total += (arr as Array).size()
		return total
	var total_all := 0
	for res in _ports_by_resource.keys():
		total_all += port_count(res)
	return total_all


func edge_count(resource_type: String) -> int:
	return (_edge_index.get(resource_type, {}) as Dictionary).size()


# ---------------------------------------------------------------- 内部：注册与拆解
func _add_instance(inst: FacilityInstance) -> void:
	# 关断设施（当前为水阀）不注册端口：拓扑上等价于“这段管被拔掉”，
	# 两侧分量必须真正拆开；打开后由 sync_instance 重新接回。
	if not bool(inst.configuration.get("flow_enabled", true)):
		return
	var def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
	var by_res: Dictionary = {}
	for p in FacilityPort.list_for(inst, def):
		var port: FacilityPort = p
		if port.resource_type == "" or not RESOURCE_TYPES.has(port.resource_type):
			continue
		if not by_res.has(port.resource_type):
			by_res[port.resource_type] = []
		(by_res[port.resource_type] as Array).append(port)
	for res in by_res.keys():
		_ensure_resource(res)
		var ports: Array = by_res[res]
		_ports_by_resource[res][inst.instance_id] = ports
		_adj[res][inst.instance_id] = []
		# 同一实例的同资源端口默认内部连通（例如一段管道的两端）。
		for i in range(1, ports.size()):
			_link(res, inst.instance_id, inst.instance_id)
		for p in ports:
			var port: FacilityPort = p
			var key := port.edge_key()
			var peers: Array = (_edge_index[res].get(key, []) as Array)
			for other in peers:
				var op: FacilityPort = other
				if op.instance_id == inst.instance_id:
					continue
				if port.can_connect_to(op):
					_link(res, inst.instance_id, op.instance_id)
			peers.append(port)
			_edge_index[res][key] = peers


func _remove_instance(instance_id: String) -> void:
	for res in _ports_by_resource.keys():
		var ports: Array = (_ports_by_resource[res].get(instance_id, []) as Array)
		for p in ports:
			var port: FacilityPort = p
			var key := port.edge_key()
			var peers: Array = (_edge_index[res].get(key, []) as Array)
			var kept: Array = []
			for other in peers:
				if (other as FacilityPort).instance_id != instance_id:
					kept.append(other)
			if kept.is_empty():
				_edge_index[res].erase(key)
			else:
				_edge_index[res][key] = kept
		var neighbors: Array = (_adj[res].get(instance_id, []) as Array).duplicate()
		for other_iid in neighbors:
			var arr: Array = (_adj[res].get(other_iid, []) as Array)
			arr.erase(instance_id)
			_adj[res][other_iid] = arr
		_adj[res].erase(instance_id)
		_ports_by_resource[res].erase(instance_id)
		(_network_of.get(res, {}) as Dictionary).erase(instance_id)


func _link(resource_type: String, a: String, b: String) -> void:
	_ensure_resource(resource_type)
	if a == b:
		return
	var aa: Array = _adj[resource_type].get(a, [])
	if not aa.has(b):
		aa.append(b)
	_adj[resource_type][a] = aa
	if a != b:
		var bb: Array = _adj[resource_type].get(b, [])
		if not bb.has(a):
			bb.append(a)
		_adj[resource_type][b] = bb


func _ensure_resource(resource_type: String) -> void:
	if not _ports_by_resource.has(resource_type):
		_ports_by_resource[resource_type] = {}
	if not _edge_index.has(resource_type):
		_edge_index[resource_type] = {}
	if not _adj.has(resource_type):
		_adj[resource_type] = {}
	if not _network_of.has(resource_type):
		_network_of[resource_type] = {}
	if not _networks.has(resource_type):
		_networks[resource_type] = {}


# ---------------------------------------------------------------- 内部：分量计算
func _bfs(resource_type: String, start: String) -> Array:
	var out: Array = []
	var queue: Array = [start]
	var seen: Dictionary = {start: true}
	while not queue.is_empty():
		var cur: String = queue.pop_front()
		out.append(cur)
		for nxt in (_adj.get(resource_type, {}).get(cur, []) as Array):
			var n := String(nxt)
			if not seen.has(n):
				seen[n] = true
				queue.append(n)
	return out


func _rebuild_components_around(resource_type: String, members: Array) -> void:
	_ensure_resource(resource_type)
	# 新放置的节点会连到已有分量；先把邻接节点也纳入受影响范围。
	var affected: Array = members.duplicate()
	for iid in members:
		for nxt in (_adj[resource_type].get(String(iid), []) as Array):
			if not affected.has(nxt):
				affected.append(nxt)
	# 先把受影响成员从旧分量中摘掉；只销毁受影响分量，不触碰其它网络。
	var old_ids: Array = []
	for iid in affected:
		var old := String((_network_of[resource_type] as Dictionary).get(String(iid), ""))
		if old != "" and not old_ids.has(old):
			old_ids.append(old)
	for old in old_ids:
		(_networks[resource_type] as Dictionary).erase(String(old))
	for iid in affected:
		(_network_of[resource_type] as Dictionary).erase(String(iid))
	# 拆分或合并后，每个仍然存在的节点重新认领分量。
	var reusable: Array = old_ids.duplicate()
	for iid in affected:
		var s := String(iid)
		if not (_adj[resource_type] as Dictionary).has(s):
			continue
		if String((_network_of[resource_type] as Dictionary).get(s, "")) != "":
			continue
		var comp := _bfs(resource_type, s)
		var preferred := ""
		if not reusable.is_empty():
			preferred = String(reusable.pop_front())
		_assign_component(resource_type, comp, preferred)
	# 没有节点认领的旧 ID 不保留空壳。


func _assign_component(resource_type: String, members: Array, preferred_id: String = "") -> String:
	_ensure_resource(resource_type)
	var nid := preferred_id
	if nid == "":
		_network_seq += 1
		nid = "net_%s_%d" % [resource_type, _network_seq]
	var ids: Array = []
	for iid in members:
		var s := String(iid)
		(_network_of[resource_type] as Dictionary)[s] = nid
		ids.append(s)
	(_networks[resource_type] as Dictionary)[nid] = ids
	return nid
