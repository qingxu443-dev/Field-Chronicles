extends Node
## StreamWorldState —— 512×512 区块世界（南境荒野）的持久逻辑状态
##
## 视觉 Chunk 节点允许随玩家远近卸载/重建，但本模块里的数据不随节点销毁：
##   - cleared：已被采集/清理的格（"x,y" -> true），重载 Chunk 时跳过这些格；
##   - visited：玩家真正载入过的 Chunk（"cx,cy" -> true），卸载/重载不丢探索记录。
## 状态随存档可选的 stream_world 数据块往返；老档没有该块时按空状态恢复。

signal changed

const VERSION := 1

var cleared: Dictionary = {}
var visited: Dictionary = {}
var _loaded := false


func reset_new_game() -> void:
	cleared.clear()
	visited.clear()
	changed.emit()


func ensure_loaded() -> void:
	_loaded = true


func key_of(cell: Vector2i) -> String:
	return "%d,%d" % [cell.x, cell.y]


func chunk_key(chunk: Vector2i) -> String:
	return "%d,%d" % [chunk.x, chunk.y]


func is_cleared(cell: Vector2i) -> bool:
	return cleared.has(key_of(cell))


func mark_cleared(cell: Vector2i) -> void:
	var k := key_of(cell)
	if cleared.has(k):
		return
	cleared[k] = true
	changed.emit()


func cleared_count() -> int:
	return cleared.size()


func cleared_cells() -> Array:
	return cleared.keys()


func mark_visited(chunk: Vector2i) -> bool:
	var k := chunk_key(chunk)
	if visited.has(k):
		return false
	visited[k] = true
	changed.emit()
	return true


func is_visited(chunk: Vector2i) -> bool:
	return visited.has(chunk_key(chunk))


func visited_count() -> int:
	return visited.size()


func visited_chunks() -> Array:
	return visited.keys()


func serialize() -> Dictionary:
	var c := cleared.keys()
	c.sort()
	var v := visited.keys()
	v.sort()
	return {"version": VERSION, "cleared": c, "visited": v}


func deserialize(d: Dictionary) -> void:
	cleared.clear()
	visited.clear()
	for k in d.get("cleared", []):
		cleared[String(k)] = true
	for k in d.get("visited", []):
		visited[String(k)] = true
	changed.emit()