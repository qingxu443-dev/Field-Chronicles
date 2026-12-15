extends Node
## WorldManager —— 世界坐标约定、地图尺寸、农场区域、摄像机边界
##
## 多地图改造（Alderbrook A2）：
##   默认仍是中央农场 80×60（MAP_W/MAP_H 常量保持不变，历史代码与测试继续有效）。
##   进入村镇等其它地图时，由 set_active_map() 改写 map_w/map_h，
##   is_inside_map() / map_size_px() / 摄像机边界统一读当前活动地图的尺寸，
##   避免「村镇 64×48 却按 80×60 算边界」导致摄像机露出黑边或走到地图外。

const TILE := 32
const MAP_W := 80
const MAP_H := 60
const FARM_RECT := Rect2i(9, 10, 22, 14)   # 308 格可耕地
const SPAWN_CELL := Vector2i(5, 9)

var farm_world: Node2D = null
## 当前活动室外地图（central_farm / alderbrook_town）
var active_map_id: String = "central_farm"
var map_w: int = MAP_W
var map_h: int = MAP_H


func map_size_px() -> Vector2:
	return Vector2(map_w * TILE, map_h * TILE)


## 切换活动地图：成功后所有尺寸/边界查询都按新地图走
func set_active_map(map_id: String) -> bool:
	MapRegistry.ensure_loaded()
	var d := MapRegistry.def_of(map_id)
	if d.is_empty():
		return false
	active_map_id = map_id
	map_w = int(d.get("width", MAP_W))
	map_h = int(d.get("height", MAP_H))
	return true


func active_size() -> Vector2i:
	return Vector2i(map_w, map_h)


func cell_to_world(cell: Vector2i) -> Vector2:
	return Vector2(cell.x * TILE + TILE * 0.5, cell.y * TILE + TILE * 0.5)


func cell_bottom_center(cell: Vector2i) -> Vector2:
	return Vector2(cell.x * TILE + TILE * 0.5, cell.y * TILE + TILE)


func world_to_cell(pos: Vector2) -> Vector2i:
	return Vector2i(int(floor(pos.x / TILE)), int(floor(pos.y / TILE)))


func is_inside_map(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < map_w and cell.y < map_h


## 把位置夹进当前地图的可视范围（留半格余量，避免站在边界线上出画）
func clamp_position(pos: Vector2) -> Vector2:
	var max_x := float(map_w * TILE) - 8.0
	var max_y := float(map_h * TILE) - 8.0
	return Vector2(clampf(pos.x, 8.0, max_x), clampf(pos.y, 8.0, max_y))


func apply_camera_limits(camera: Camera2D) -> void:
	camera.limit_left = 0
	camera.limit_top = 0
	camera.limit_right = map_w * TILE
	camera.limit_bottom = map_h * TILE