extends Node
## BuildingManager —— 数据驱动的设施实例放置、空间查询与表现节点
##
## P2 改造：
## - `instances` 是权威数据，`placements` 只是兼容旧存档/旧调用的投影；
## - 每台设施有稳定 `instance_id`，同一定义可存在多个实例；
## - 占用、旋转、交互点和端口位置都由 FacilityInstance 计算；
## - 空间查询走 FacilitySpatialIndex，不再每次遍历全部设施。

signal buildings_changed
signal facility_placed(instance_id: String)
signal facility_removed(instance_id: String)
signal facility_changed(instance_id: String)
signal facilities_reloaded
signal facilities_cleared

const BUILDING_SCENE := preload("res://scripts/world/building.gd")

## 与 FarmWorld 保持一致的私用判定（这里独立算一份，测试与无场景环境也能校验）
const FARM_MARGIN := 1
const SPAWN_CLEAR := 3.0

var defs: Dictionary = {}
var instances: Array = []      # Array[FacilityInstance]
var placements: Array = []     # 兼容投影：[{id, cell, instance_id, definition_id, orientation, state, ...}]
var nodes: Array = []
var spatial := FacilitySpatialIndex.new()
var next_instance_seq: int = 0
var container: Node2D = null


func _ready() -> void:
	_load_defs()


func _load_defs() -> void:
	if FacilityRegistry == null:
		push_error("FacilityRegistry 未加载")
		return
	FacilityRegistry.ensure_loaded()
	defs = FacilityRegistry.definitions


func reload_defs() -> void:
	_load_defs()


# ---------------------------------------------------------------- 生成与重建
func spawn_all(parent: Node2D) -> void:
	container = parent
	if instances.is_empty() and placements.is_empty():
		_default_placements()
	_rebuild()
	# 开局默认建筑没有逐个 place 信号；整批重建后让网络/调度服务同步一次。
	facilities_reloaded.emit()


func _default_placements() -> void:
	clear_all(true)
	for id in defs.keys():
		var def: Dictionary = defs[id]
		if not bool(def.get("default_enabled", true)):
			continue
		var c: Array = def.get("default_cell", [0, 0])
		var inst := FacilityInstance.new()
		inst.setup("bldg_%s" % String(id), String(id),
			Vector2i(int(c[0]), int(c[1])), 0, FacilityInstance.STATE_ACTIVE)
		_append_instance(inst)
	_sync_placements()


func _rebuild() -> void:
	for n in nodes:
		if is_instance_valid(n):
			n.queue_free()
	nodes.clear()
	if container != null:
		for inst in instances:
			_spawn_instance(inst)
	_sync_placements()
	buildings_changed.emit()


func _spawn_instance(inst: FacilityInstance) -> void:
	if container == null or not defs.has(inst.definition_id):
		return
	var node: StaticBody2D = BUILDING_SCENE.new()
	node.name = "Building_%s" % inst.instance_id
	node.setup(defs[inst.definition_id], inst.cell, inst.instance_id, inst.orientation, inst.configuration)
	container.add_child(node)
	nodes.append(node)


func _append_instance(inst: FacilityInstance) -> void:
	instances.append(inst)
	spatial.add(inst, _definition_size(inst.definition_id))
	_bump_sequence(inst.instance_id)


func _sync_placements() -> void:
	placements.clear()
	for inst in instances:
		placements.append(inst.to_legacy_dict())


func _free_node(instance_id: String) -> void:
	var kept: Array = []
	for n in nodes:
		if not is_instance_valid(n):
			continue
		if String(n.instance_id) == instance_id:
			n.queue_free()
		else:
			kept.append(n)
	nodes = kept


func _world_minutes() -> int:
	if TimeManager != null and TimeManager.has_method("get_world_minutes_total"):
		return TimeManager.get_world_minutes_total()
	return 0


# ---------------------------------------------------------------- 交互
func get_nearest_interactable(pos: Vector2, max_dist: float = 64.0) -> Dictionary:
	var best: Dictionary = {}
	var best_d := max_dist
	for n in nodes:
		if not is_instance_valid(n):
			continue
		var d: float = n.distance_to_point(pos)
		if d < best_d:
			best_d = d
			best = {
				"id": n.building_id,
				"instance_id": n.instance_id,
				"interact": n.interact,
				"prompt": n.prompt,
				"node": n,
				"distance": d,
			}
	return best


# ---------------------------------------------------------------- 兼容查询
func has_def(id: String) -> bool:
	return defs.has(id)


func is_placed(id: String) -> bool:
	for inst in instances:
		if inst.definition_id == id:
			return true
	return false


func placed_cell(id: String) -> Vector2i:
	for inst in instances:
		if inst.definition_id == id:
			return inst.cell
	return Vector2i(-1, -1)


func size_of(id: String) -> Vector2i:
	return _definition_size(id)


func footprint_at(id: String, cell: Vector2i, orientation: int = 0) -> Rect2i:
	return Rect2i(cell, FacilityInstance.rotated_size(_definition_size(id), orientation))


## 未放置的定义返回空矩形，避免原点矩形误伤其他系统
func footprint_of(id: String) -> Rect2i:
	for inst in instances:
		if inst.definition_id == id:
			return inst.footprint(_definition_size(id))
	return Rect2i()


func all_footprints() -> Array:
	var out: Array = []
	for inst in instances:
		out.append(inst.footprint(_definition_size(inst.definition_id)))
	return out


func placed_ids() -> Array:
	var out: Array = []
	for inst in instances:
		out.append(inst.definition_id)
	return out


func get_instance(instance_id: String) -> FacilityInstance:
	for inst in instances:
		if inst.instance_id == instance_id:
			return inst
	return null


func instances_at(cell: Vector2i) -> Array:
	var out: Array = []
	for id in spatial.at(cell):
		var inst := get_instance(String(id))
		if inst != null:
			out.append(inst)
	return out


func instances_in(rect: Rect2i) -> Array:
	var out: Array = []
	for id in spatial.in_rect(rect):
		var inst := get_instance(String(id))
		if inst != null:
			out.append(inst)
	return out


func instance_ids() -> Array:
	var out: Array = []
	for inst in instances:
		out.append(inst.instance_id)
	return out


# ---------------------------------------------------------------- 放置校验
## 返回 {ok, reason, cells}：cells 是被占住的格子（调试/画提示用）
func can_place_building(id: String, cell: Vector2i, orientation: int = 0,
		ignore_instance_id: String = "") -> Dictionary:
	if not defs.has(id):
		return {"ok": false, "reason": "没有这种建筑：%s" % id}
	var o := FacilityInstance.normalize_orientation(orientation)
	if o != 0 and not bool((defs[id] as Dictionary).get("capabilities", []).has("can_rotate")):
		return {"ok": false, "reason": "这种设施不能旋转"}
	var fp := footprint_at(id, cell, o)
	# 地图边界
	if fp.position.x < 0 or fp.position.y < 0 \
			or fp.end.x > WorldManager.MAP_W or fp.end.y > WorldManager.MAP_H:
		return {"ok": false, "reason": "超出地图范围"}
	# 耕地（外扩一格，留出田埂）
	var farm := Rect2i(WorldManager.FARM_RECT.position - Vector2i(FARM_MARGIN, FARM_MARGIN),
		WorldManager.FARM_RECT.size + Vector2i(FARM_MARGIN * 2, FARM_MARGIN * 2))
	var placement_rules: Dictionary = (defs[id] as Dictionary).get("placement_rules", {})
	var allow_farm_edge := bool(placement_rules.get("allow_farm_edge", false))
	# 水轮一类设施允许落在河岸软土上，普通建筑仍然不行。
	var allow_bank := bool(placement_rules.get("allow_bank", false))
	# 管道/洒水器可贴田埂，但不能占实际耕地；普通建筑仍保留一格缓冲。
	var farm_block := Rect2i(WorldManager.FARM_RECT.position, WorldManager.FARM_RECT.size) if allow_farm_edge else farm
	if fp.intersects(farm_block):
		return {"ok": false, "reason": "不能占耕地"}
	# P1：新 Parcel 未购买不能落位；设施也不能跨地块边界。
	var land_chk := LandService.can_place_on_land(fp)
	if not bool(land_chk.get("ok", false)):
		return {"ok": false, "reason": String(land_chk.get("reason", "这块地不能建"))}
	# 出生点周围
	var spawn := Vector2(WorldManager.SPAWN_CELL)
	var near := Vector2(clampf(spawn.x, fp.position.x, fp.end.x - 1), clampf(spawn.y, fp.position.y, fp.end.y - 1))
	if near.distance_to(spawn) < SPAWN_CLEAR:
		return {"ok": false, "reason": "离出生点太近"}
	# 地形
	for x in range(fp.position.x, fp.end.x):
		for y in range(fp.position.y, fp.end.y):
			var c := Vector2i(x, y)
			if _is_water(c):
				return {"ok": false, "reason": "这里有水面"}
			if _is_bank(c) and not allow_bank:
				return {"ok": false, "reason": "河岸太软，打不了地基"}
			if _is_path(c):
				return {"ok": false, "reason": "不能压在道路上"}
			if _is_forest(c):
				return {"ok": false, "reason": "林子太密，先清一片地"}
	# 水轮必须真正挨着水面，否则放上去也只是摆设。
	if bool(placement_rules.get("require_water_adjacent", false)):
		var touches := false
		for x in range(fp.position.x - 1, fp.end.x + 1):
			for y in range(fp.position.y - 1, fp.end.y + 1):
				if fp.has_point(Vector2i(x, y)):
					continue
				if _is_water(Vector2i(x, y)):
					touches = true
					break
			if touches:
				break
		if not touches:
			return {"ok": false, "reason": "必须紧挨水面才能架水轮"}
	# 已有设施：普通建筑留一格间距；管道等明确允许贴边的设施只禁止占地重叠。
	var allow_adjacent := bool((defs[id] as Dictionary).get("placement_rules", {}).get("allow_adjacent", false))
	for inst in instances:
		if inst.instance_id == ignore_instance_id:
			continue
		var other: Rect2i = inst.footprint(_definition_size(inst.definition_id))
		var hits := fp.intersects(other) if allow_adjacent else fp.grow(1).intersects(other)
		if hits:
			return {"ok": false, "reason": "和%s挨得太近" % String((defs.get(inst.definition_id, {}) as Dictionary).get("name", inst.definition_id))}
	# 树木/石头等世界物件（留一格缓冲）
	for obj in _world_objects():
		var oc := Vector2i(int((obj as Dictionary).get("cell", Vector2i.ZERO).x), int((obj as Dictionary).get("cell", Vector2i.ZERO).y))
		if fp.grow(1).has_point(oc):
			return {"ok": false, "reason": "得先清掉这里的树石"}
	return {"ok": true, "reason": "", "cells": _cells_of(fp)}


## 通用放置：同一定义可放多个实例，是否限量由定义的 max_instances 决定。
func place_facility(definition_id: String, cell: Vector2i, orientation: int = 0,
		options: Dictionary = {}) -> Dictionary:
	if not defs.has(definition_id):
		return {"ok": false, "message": "没有这种设施：%s" % definition_id}
	var def: Dictionary = defs[definition_id]
	var o := FacilityInstance.normalize_orientation(orientation)
	if o != 0 and not (def.get("capabilities", []) as Array).has("can_rotate"):
		return {"ok": false, "message": "这种设施不能旋转"}
	var limit := maxi(int(def.get("max_instances", 0)), 0)
	if limit > 0:
		var count := 0
		for inst in instances:
			if inst.definition_id == definition_id:
				count += 1
		if count >= limit:
			return {"ok": false, "message": "%s最多只能建 %d 个" % [String(def.get("name", definition_id)), limit]}
	var chk := can_place_building(definition_id, cell, o)
	if not bool(chk.get("ok", false)):
		return {"ok": false, "message": String(chk.get("reason", "放不下"))}

	var iid := String(options.get("instance_id", ""))
	if iid == "":
		iid = _new_instance_id()
	if get_instance(iid) != null:
		return {"ok": false, "message": "实例 ID 已存在：%s" % iid}
	var inst := FacilityInstance.new()
	inst.setup(iid, definition_id, cell, o,
		String(options.get("state", FacilityInstance.STATE_ACTIVE)))
	inst.created_world_minutes = _world_minutes()
	inst.last_changed_world_minutes = inst.created_world_minutes
	var cfg: Variant = options.get("configuration", {})
	inst.configuration = cfg.duplicate(true) if cfg is Dictionary else {}
	_append_instance(inst)
	_spawn_instance(inst)
	_sync_placements()
	buildings_changed.emit()
	facility_placed.emit(iid)
	return {"ok": true, "message": "已放置%s" % String(def.get("name", definition_id)), "instance_id": iid}


## 旧 API：保持“每个定义只放一个”的语义，供现有施工/开局调用。
func place_building(id: String, cell: Vector2i, options: Dictionary = {}) -> Dictionary:
	if is_placed(id):
		return {"ok": false, "message": "%s已经建好了" % String((defs[id] as Dictionary).get("name", id))}
	var res := place_facility(id, cell, 0, options)
	if not bool(res.get("ok", false)):
		return {"ok": false, "message": String(res.get("message", "放不下"))}
	return {"ok": true, "message": String(res.get("message", "已放置"))}


## 供测试/迁移使用：直接落位不做校验，仍保持旧 API 的“单实例”语义。
func force_place(id: String, cell: Vector2i) -> String:
	if is_placed(id):
		return ""
	return force_place_facility(id, cell, 0)


## 测试/迁移专用：允许同一定义多个实例与显式朝向，不做地形/材料校验。
func force_place_facility(id: String, cell: Vector2i, orientation: int = 0) -> String:
	if not defs.has(id):
		return ""
	var inst := FacilityInstance.new()
	inst.setup(_new_instance_id(), id, cell, orientation, FacilityInstance.STATE_ACTIVE)
	inst.created_world_minutes = _world_minutes()
	inst.last_changed_world_minutes = inst.created_world_minutes
	_append_instance(inst)
	_spawn_instance(inst)
	_sync_placements()
	buildings_changed.emit()
	facility_placed.emit(inst.instance_id)
	return inst.instance_id


func remove_facility(instance_id: String) -> bool:
	var idx := -1
	for i in instances.size():
		if instances[i].instance_id == instance_id:
			idx = i
			break
	if idx < 0:
		return false
	spatial.remove(instance_id)
	_free_node(instance_id)
	instances.remove_at(idx)
	_sync_placements()
	buildings_changed.emit()
	facility_removed.emit(instance_id)
	return true


## 旧 API：删除该定义的第一个实例。
func remove_building(id: String) -> bool:
	for inst in instances:
		if inst.definition_id == id:
			return remove_facility(inst.instance_id)
	return false


func rotate_facility(instance_id: String, delta: int = 1) -> Dictionary:
	var inst := get_instance(instance_id)
	if inst == null:
		return {"ok": false, "message": "没有这个设施实例"}
	var def: Dictionary = defs.get(inst.definition_id, {})
	if not (def.get("capabilities", []) as Array).has("can_rotate"):
		return {"ok": false, "message": "这种设施不能旋转"}
	var new_o := FacilityInstance.normalize_orientation(inst.orientation + delta)
	var chk := can_place_building(inst.definition_id, inst.cell, new_o, inst.instance_id)
	if not bool(chk.get("ok", false)):
		return {"ok": false, "message": String(chk.get("reason", "旋转后放不下"))}
	inst.orientation = new_o
	inst.last_changed_world_minutes = _world_minutes()
	spatial.add(inst, _definition_size(inst.definition_id))
	_rebuild()
	facility_changed.emit(instance_id)
	return {"ok": true, "message": "已旋转", "orientation": new_o}


func set_instance_configuration(instance_id: String, key: String, value: Variant) -> bool:
	if key == "":
		return false
	var inst := get_instance(instance_id)
	if inst == null:
		return false
	inst.configuration[key] = value
	inst.last_changed_world_minutes = _world_minutes()
	for n in nodes:
		if is_instance_valid(n) and String(n.instance_id) == instance_id and n.has_method("set_flow_state"):
			n.call("set_flow_state", bool(inst.configuration.get("flow_enabled", true)))
	buildings_changed.emit()
	facility_changed.emit(instance_id)
	return true


func set_instance_state(instance_id: String, state: String) -> bool:
	if not FacilityInstance.STATES.has(state):
		return false
	var inst := get_instance(instance_id)
	if inst == null:
		return false
	inst.state = state
	inst.last_changed_world_minutes = _world_minutes()
	buildings_changed.emit()
	facility_changed.emit(instance_id)
	return true


func clear_all(reset_sequence: bool = true) -> void:
	for n in nodes:
		if is_instance_valid(n):
			n.queue_free()
	nodes.clear()
	instances.clear()
	placements.clear()
	spatial.clear()
	if reset_sequence:
		next_instance_seq = 0
	facilities_cleared.emit()


# ---------------------------------------------------------------- 地形判定（与 FarmWorld 同公式）
func _river_center(y: int) -> int:
	return 46 + int(round(2.6 * sin(float(y) * 0.21)))


func _is_water(c: Vector2i) -> bool:
	var cx := _river_center(c.y)
	return c.x >= cx and c.x <= cx + 3


## 只读地形查询：水轮、风车放置提示与测试需要判断某格是不是水面/河岸。
func is_water_cell(c: Vector2i) -> bool:
	return _is_water(c)


func is_bank_cell(c: Vector2i) -> bool:
	return _is_bank(c)


func _is_bank(c: Vector2i) -> bool:
	if _is_water(c):
		return false
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if _is_water(Vector2i(c.x + dx, c.y + dy)):
				return true
	return false


func _is_path(c: Vector2i) -> bool:
	var vertical := c.x >= 4 and c.x <= 5 and c.y >= 7 and c.y <= 58
	var horizontal := c.y >= 24 and c.y <= 25 and c.x >= 4 and c.x <= 53
	var east_link := c.x == 53 and c.y >= 10 and c.y <= 40
	return vertical or horizontal or east_link


func _is_forest(c: Vector2i) -> bool:
	var top_right := c.x >= 34 and c.y <= 8
	var bottom_left := c.x <= 8 and c.y >= 31
	var bottom_right := c.x >= 54 and c.y >= 29
	return top_right or bottom_left or bottom_right


## 当前场景里 FarmWorld 计划的树石位置；没有场景（单测）时为空
func _world_objects() -> Array:
	var tree := get_tree()
	if tree == null:
		return []
	var root := tree.current_scene
	if root == null:
		return []
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		# 优先问场景里真实的树石（已采集/清障的不会算占位）
		if n.has_method("live_objects"):
			var live: Variant = n.call("live_objects")
			if live is Array:
				return live
		if n.has_method("plan_objects"):
			var planned: Variant = n.call("plan_objects")
			if planned is Array:
				var out: Array = []
				for item in planned:
					var cell: Vector2i = item.get("cell", Vector2i(-1, -1))
					if not WorldObjectManager.is_cleared(cell):
						out.append(item)
				return out
		for ch in n.get_children():
			stack.append(ch)
	return []


## 矩形内的树石格子（施工清障用）
func world_objects_in(rect: Rect2i) -> Array:
	var out: Array = []
	for o in _world_objects():
		var raw: Variant = (o as Dictionary).get("cell", null)
		var cell := Vector2i(-1, -1)
		if raw is Vector2i:
			cell = raw
		elif raw is Array and (raw as Array).size() >= 2:
			cell = Vector2i(int(raw[0]), int(raw[1]))
		if cell.x >= 0 and rect.has_point(cell):
			out.append(cell)
	return out


func _cells_of(fp: Rect2i) -> Array:
	var out: Array = []
	for x in range(fp.position.x, fp.end.x):
		for y in range(fp.position.y, fp.end.y):
			out.append(Vector2i(x, y))
	return out


# ---------------------------------------------------------------- 内部
func _definition_size(id: String) -> Vector2i:
	var d: Dictionary = defs.get(id, {})
	var fp: Array = d.get("footprint", d.get("size", [1, 1]))
	return Vector2i(maxi(int(fp[0]), 1), maxi(int(fp[1]), 1))


func _new_instance_id() -> String:
	while true:
		next_instance_seq += 1
		var candidate := "fi_%06d" % next_instance_seq
		if get_instance(candidate) == null:
			return candidate
	return "fi_000001"


func _bump_sequence(instance_id: String) -> void:
	if not instance_id.begins_with("fi_"):
		return
	var n := int(instance_id.substr(3))
	if n > next_instance_seq:
		next_instance_seq = n


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"schema_version": 2,
		"next_instance_seq": next_instance_seq,
		"instances": _serialize_instances(),
		# 兼容投影：旧代码/旧工具仍可读 placements
		"placements": placements.duplicate(true),
	}


func _serialize_instances() -> Array:
	var out: Array = []
	for inst in instances:
		out.append(inst.to_dict())
	return out


func deserialize(d: Dictionary) -> void:
	var raw_instances: Variant = d.get("instances", null)
	if raw_instances is Array:
		clear_all(false)
		next_instance_seq = maxi(int(d.get("next_instance_seq", 0)), 0)
		for raw in raw_instances:
			if typeof(raw) != TYPE_DICTIONARY:
				continue
			var inst := FacilityInstance.from_dict(raw)
			if inst.instance_id == "":
				inst.instance_id = _new_instance_id()
			if inst.definition_id == "":
				continue
			if get_instance(inst.instance_id) != null:
				inst.instance_id = _new_instance_id()
			_append_instance(inst)
		_rebuild()
		facilities_reloaded.emit()
		return

	var p: Array = d.get("placements", [])
	if p.is_empty():
		_default_placements()
		_rebuild()
		facilities_reloaded.emit()
		return
	clear_all(false)
	for raw in p:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var entry: Dictionary = raw
		var inst := FacilityInstance.from_dict(entry)
		if inst.instance_id == "":
			inst.instance_id = "legacy_%s_%d_%d" % [
				inst.definition_id, inst.cell.x, inst.cell.y]
		if inst.definition_id == "":
			continue
		_append_instance(inst)
	_rebuild()
	facilities_reloaded.emit()
