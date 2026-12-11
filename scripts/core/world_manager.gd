extends Node
## WorldManager —— 世界坐标约定、地图尺寸、农场区域、摄像机边界

const TILE := 32
const MAP_W := 64
const MAP_H := 48
const FARM_RECT := Rect2i(9, 10, 22, 14)   # 308 格可耕地
const SPAWN_CELL := Vector2i(5, 9)

var farm_world: Node2D = null


func map_size_px() -> Vector2:
	return Vector2(MAP_W * TILE, MAP_H * TILE)


func cell_to_world(cell: Vector2i) -> Vector2:
	return Vector2(cell.x * TILE + TILE * 0.5, cell.y * TILE + TILE * 0.5)


func cell_bottom_center(cell: Vector2i) -> Vector2:
	return Vector2(cell.x * TILE + TILE * 0.5, cell.y * TILE + TILE)


func world_to_cell(pos: Vector2) -> Vector2i:
	return Vector2i(int(floor(pos.x / TILE)), int(floor(pos.y / TILE)))


func is_inside_map(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < MAP_W and cell.y < MAP_H


func apply_camera_limits(camera: Camera2D) -> void:
	camera.limit_left = 0
	camera.limit_top = 0
	camera.limit_right = MAP_W * TILE
	camera.limit_bottom = MAP_H * TILE
