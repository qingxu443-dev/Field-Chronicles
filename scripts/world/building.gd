extends StaticBody2D
## 建筑实体：独立碰撞 + 位置数据 + 交互点

var building_id: String = ""
var instance_id: String = ""
var cell: Vector2i = Vector2i.ZERO
var orientation: int = 0
var size_cells: Vector2i = Vector2i(1, 1)
var interact: String = ""
var prompt: String = ""
var interact_point: Vector2 = Vector2.ZERO
var _flow_mark: Polygon2D


func setup(def: Dictionary, cell_pos: Vector2i, p_instance_id: String = "", p_orientation: int = 0,
		configuration: Dictionary = {}) -> void:
	building_id = String(def.get("id", "building"))
	instance_id = p_instance_id if p_instance_id != "" else building_id
	cell = cell_pos
	orientation = FacilityInstance.normalize_orientation(p_orientation)
	var base := Vector2i(int(def["size"][0]), int(def["size"][1]))
	size_cells = FacilityInstance.rotated_size(base, orientation)
	interact = String(def.get("interact", ""))
	prompt = String(def.get("prompt", ""))

	var w := float(size_cells.x * WorldManager.TILE)
	var h := float(size_cells.y * WorldManager.TILE)
	position = Vector2(cell.x * WorldManager.TILE + w * 0.5, cell.y * WorldManager.TILE + h)
	interact_point = position + Vector2(0, 22)

	collision_layer = 1
	collision_mask = 0

	# 建筑落影：一张软阴影按占地缩放，压在立面底部，避免建筑像贴纸
	var shadow := Sprite2D.new()
	var stex := load("res://art/shadow_building.png") as Texture2D
	if stex != null:
		shadow.texture = stex
		shadow.centered = true
		shadow.position = Vector2(0, -6)
		shadow.scale = Vector2(w / 128.0 * 1.18, h / 48.0 * 0.62)
		shadow.modulate = Color(1, 1, 1, 0.8)
		add_child(shadow)

	var sprite := Sprite2D.new()
	sprite.texture = load(String(def.get("sprite", "")))
	sprite.position = Vector2(0, -h * 0.5)
	sprite.centered = true
	add_child(sprite)

	# 方向型设施（洒水器）需要一个不依赖贴图的朝向标记，
	# 否则玩家旋转后看不出 3×2 覆盖区朝哪边。
	if bool(def.get("show_orientation", false)):
		var mark := Polygon2D.new()
		mark.polygon = PackedVector2Array([
			Vector2(0, -h * 0.5 - 18),
			Vector2(5, -h * 0.5 - 10),
			Vector2(-5, -h * 0.5 - 10),
		])
		mark.position = Vector2(0, 0)
		mark.color = Color(0.42, 0.84, 1.0, 0.9)
		mark.rotation = orientation * PI * 0.5
		mark.z_index = 3
		add_child(mark)

	# 阀门等可关断设施：用一个小色块显示通/断，不依赖正式美术。
	if bool(def.get("show_flow_state", false)):
		_flow_mark = Polygon2D.new()
		_flow_mark.polygon = PackedVector2Array([
			Vector2(-5, -5), Vector2(5, -5), Vector2(5, 5), Vector2(-5, 5),
		])
		_flow_mark.position = Vector2(0, -h * 0.5 - 20)
		_flow_mark.z_index = 4
		add_child(_flow_mark)
		set_flow_state(bool(configuration.get("flow_enabled", true)))

	var body := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(w * 0.92, h * 0.6)
	body.shape = rect
	body.position = Vector2(0, -h * 0.3)
	add_child(body)


func set_flow_state(enabled: bool) -> void:
	if _flow_mark == null:
		return
	_flow_mark.color = Color(0.40, 0.95, 0.52, 0.95) if enabled else Color(1.0, 0.35, 0.35, 0.95)


func distance_to_point(p: Vector2) -> float:
	return interact_point.distance_to(p)
