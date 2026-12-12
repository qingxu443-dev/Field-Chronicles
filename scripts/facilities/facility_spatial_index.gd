class_name FacilitySpatialIndex
extends RefCounted
## 设施空间索引：按占地格建立 instance_id 桶。
## 放置/删除/旋转只更新受影响格，查询不再遍历全部设施。

var _cells: Dictionary = {}       # Vector2i -> Array[String]
var _footprints: Dictionary = {}  # instance_id -> Rect2i


func add(instance: FacilityInstance, base_size: Vector2i) -> void:
	remove(instance.instance_id)
	var fp := instance.footprint(base_size)
	_footprints[instance.instance_id] = fp
	for x in range(fp.position.x, fp.end.x):
		for y in range(fp.position.y, fp.end.y):
			var key := Vector2i(x, y)
			var bucket: Array = _cells.get(key, [])
			if not bucket.has(instance.instance_id):
				bucket.append(instance.instance_id)
			_cells[key] = bucket


func remove(instance_id: String) -> void:
	if not _footprints.has(instance_id):
		return
	var fp: Rect2i = _footprints[instance_id]
	for x in range(fp.position.x, fp.end.x):
		for y in range(fp.position.y, fp.end.y):
			var key := Vector2i(x, y)
			var bucket: Array = _cells.get(key, [])
			bucket.erase(instance_id)
			if bucket.is_empty():
				_cells.erase(key)
			else:
				_cells[key] = bucket
	_footprints.erase(instance_id)


func at(cell: Vector2i) -> Array:
	return (_cells.get(cell, []) as Array).duplicate()


func in_rect(rect: Rect2i) -> Array:
	var out: Array = []
	var seen: Dictionary = {}
	for x in range(rect.position.x, rect.end.x):
		for y in range(rect.position.y, rect.end.y):
			for id in at(Vector2i(x, y)):
				if not seen.has(id):
					seen[id] = true
					out.append(id)
	return out


func footprint_of(instance_id: String) -> Rect2i:
	return _footprints.get(instance_id, Rect2i())


func has(instance_id: String) -> bool:
	return _footprints.has(instance_id)


func ids() -> Array:
	return _footprints.keys()


func size() -> int:
	return _footprints.size()


func clear() -> void:
	_cells.clear()
	_footprints.clear()
