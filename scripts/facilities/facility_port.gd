class_name FacilityPort
extends RefCounted
## 一个已经落到世界坐标的设施端口。
## 端口本身只描述“连接面”，不保存业务储量；水/电/物品储量属于专业服务。

const DIRECTIONS := [
	Vector2i(0, -1), # 0 上
	Vector2i(1, 0),  # 1 右
	Vector2i(0, 1),  # 2 下
	Vector2i(-1, 0), # 3 左
]

var instance_id: String = ""
var port_id: String = ""
var resource_type: String = ""
var direction: String = "bidirectional"
var cell: Vector2i = Vector2i.ZERO
var facing: int = 0
var local_anchor: Vector2i = Vector2i.ZERO
var metadata: Dictionary = {}


func setup(p_instance_id: String, raw: Dictionary) -> void:
	instance_id = p_instance_id
	port_id = String(raw.get("port_id", raw.get("id", "")))
	resource_type = String(raw.get("resource_type", raw.get("resource", "")))
	direction = String(raw.get("direction", "bidirectional"))
	var raw_cell: Variant = raw.get("cell", Vector2i.ZERO)
	if raw_cell is Vector2i:
		cell = raw_cell
	elif raw_cell is Array and (raw_cell as Array).size() >= 2:
		cell = Vector2i(int(raw_cell[0]), int(raw_cell[1]))
	facing = ((int(raw.get("facing", 0)) % 4) + 4) % 4
	var anchor: Variant = raw.get("local_anchor", [0, 0])
	if anchor is Array and (anchor as Array).size() >= 2:
		local_anchor = Vector2i(int(anchor[0]), int(anchor[1]))
	metadata = raw.duplicate(true)


func neighbor_cell() -> Vector2i:
	return cell + DIRECTIONS[facing]


## 两个相邻端口共用同一条“边”。用排序后的两格做键，避免 A→B / B→A 不相等。
func edge_key() -> String:
	var a := cell
	var b := neighbor_cell()
	if b.x < a.x or (b.x == a.x and b.y < a.y):
		var tmp := a
		a = b
		b = tmp
	return "%d,%d|%d,%d" % [a.x, a.y, b.x, b.y]


func can_connect_to(other: FacilityPort) -> bool:
	if resource_type == "" or other.resource_type != resource_type:
		return false
	if direction == "input" and other.direction == "input":
		return false
	if direction == "output" and other.direction == "output":
		return false
	return true


func to_dict() -> Dictionary:
	return {
		"instance_id": instance_id,
		"port_id": port_id,
		"resource_type": resource_type,
		"direction": direction,
		"cell": [cell.x, cell.y],
		"facing": facing,
		"local_anchor": [local_anchor.x, local_anchor.y],
		"metadata": metadata.duplicate(true),
	}


static func list_for(instance: FacilityInstance, definition: Dictionary) -> Array:
	var out: Array = []
	if instance == null:
		return out
	for raw in instance.port_cells(definition):
		var p := FacilityPort.new()
		p.setup(instance.instance_id, raw)
		out.append(p)
	return out
