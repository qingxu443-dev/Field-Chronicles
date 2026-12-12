class_name FacilityInstance
extends RefCounted
## 一台具体设施的数据对象。设施实例首先是数据，不强制创建场景节点。
## 存档只保存这里列出的稳定字段；运行时节点、信号和网络缓存不进入存档。

const STATE_UNINITIALIZED := "uninitialized"
const STATE_STANDBY := "standby"
const STATE_ACTIVE := "active"
const STATE_DISABLED := "disabled"
const STATE_FAULTED := "faulted"
const STATE_SLEEPING := "sleeping"
const STATE_UNAVAILABLE := "unavailable"
const STATES := [
	STATE_UNINITIALIZED, STATE_STANDBY, STATE_ACTIVE, STATE_DISABLED,
	STATE_FAULTED, STATE_SLEEPING, STATE_UNAVAILABLE,
]

var instance_id: String = ""
var definition_id: String = ""
var definition_version: int = 1
var cell: Vector2i = Vector2i.ZERO
var orientation: int = 0
var state: String = STATE_ACTIVE
var configuration: Dictionary = {}
var created_world_minutes: int = 0
var last_changed_world_minutes: int = 0


static func normalize_orientation(value: int) -> int:
	return ((value % 4) + 4) % 4


## 旋转后的占地尺寸：90/270 度交换宽高。
static func rotated_size(base: Vector2i, rotation: int) -> Vector2i:
	var o := normalize_orientation(rotation)
	if o % 2 == 1:
		return Vector2i(base.y, base.x)
	return base


## 把定义内的本地锚点按顺时针旋转到世界格偏移。
## 旋转以未旋转占地的包围盒为基准，旋转后仍落在新占地内。
static func rotate_local_anchor(local: Vector2i, base: Vector2i, rotation: int) -> Vector2i:
	var o := normalize_orientation(rotation)
	match o:
		1:
			return Vector2i(base.y - 1 - local.y, local.x)
		2:
			return Vector2i(base.x - 1 - local.x, base.y - 1 - local.y)
		3:
			return Vector2i(local.y, base.x - 1 - local.x)
		_:
			return local


func setup(p_instance_id: String, p_definition_id: String, p_cell: Vector2i,
		p_orientation: int = 0, p_state: String = STATE_ACTIVE) -> void:
	instance_id = p_instance_id
	definition_id = p_definition_id
	cell = p_cell
	orientation = normalize_orientation(p_orientation)
	state = p_state if STATES.has(p_state) else STATE_UNINITIALIZED


func footprint(base_size: Vector2i) -> Rect2i:
	return Rect2i(cell, rotated_size(base_size, orientation))


## 返回世界格坐标的端口列表：[{port_id, resource_type, direction, cell, facing, ...}]
func port_cells(definition: Dictionary) -> Array:
	var out: Array = []
	var base: Array = definition.get("footprint", definition.get("size", [1, 1]))
	var base_size := Vector2i(int(base[0]), int(base[1]))
	for raw in definition.get("ports", []):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var p: Dictionary = raw
		var anchor_raw: Array = p.get("local_anchor", [0, 0])
		var local := Vector2i(int(anchor_raw[0]), int(anchor_raw[1]))
		var rotated := rotate_local_anchor(local, base_size, orientation)
		var entry := p.duplicate(true)
		entry["cell"] = cell + rotated
		entry["facing"] = (int(p.get("facing", 0)) + orientation) % 4
		out.append(entry)
	return out


func interaction_cell(base_size: Vector2i) -> Vector2i:
	var size := rotated_size(base_size, orientation)
	return cell + Vector2i(int(size.x / 2), size.y - 1)


func to_dict() -> Dictionary:
	return {
		"instance_id": instance_id,
		"definition_id": definition_id,
		"definition_version": definition_version,
		"cell": [cell.x, cell.y],
		"orientation": orientation,
		"state": state,
		"configuration": configuration.duplicate(true),
		"created_world_minutes": created_world_minutes,
		"last_changed_world_minutes": last_changed_world_minutes,
	}


## 兼容旧 BuildingManager.placements：保留 id/cell，同时写入新字段。
func to_legacy_dict() -> Dictionary:
	var d := to_dict()
	d["id"] = definition_id
	return d


static func from_dict(d: Dictionary) -> FacilityInstance:
	var inst := FacilityInstance.new()
	inst.instance_id = String(d.get("instance_id", d.get("fi", "")))
	inst.definition_id = String(d.get("definition_id", d.get("id", "")))
	inst.definition_version = int(d.get("definition_version", 1))
	var raw_cell: Variant = d.get("cell", [0, 0])
	if raw_cell is Vector2i:
		inst.cell = raw_cell
	elif raw_cell is Array and (raw_cell as Array).size() >= 2:
		inst.cell = Vector2i(int(raw_cell[0]), int(raw_cell[1]))
	inst.orientation = normalize_orientation(int(d.get("orientation", 0)))
	var st := String(d.get("state", STATE_ACTIVE))
	inst.state = st if STATES.has(st) else STATE_UNINITIALIZED
	var cfg: Variant = d.get("configuration", {})
	inst.configuration = cfg.duplicate(true) if cfg is Dictionary else {}
	inst.created_world_minutes = int(d.get("created_world_minutes", 0))
	inst.last_changed_world_minutes = int(d.get("last_changed_world_minutes", 0))
	return inst
