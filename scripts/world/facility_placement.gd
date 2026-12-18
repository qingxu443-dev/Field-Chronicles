extends Node2D
## FacilityPlacementController —— P6 设施落位预览与地图内建造入口。
##
## 边界：
## - 只负责“选一个定义 → 跟随鼠标预览 → 左键请求建设”；
## - 真正的材料预留、落位校验和回滚仍走 FacilityBuildService；
## - 这是全局唯一的放置预览控制器，不是每台设施一套 _process。
##
## 输入约定：
## - 左键：在预览格建设；
## - 右键 / R：旋转预览（由 Main 路由到本控制器）；
## - Esc / B：取消放置（由 Main 路由）。

const TILE := 32
const WATER_BUILD_IDS := ["water_pump", "water_tank", "water_sprinkler", "water_pipe", "water_valve", "windmill", "water_wheel", "seed_drill", "harvester", "beehive", "winery"]

var active: bool = false
var definition_id: String = ""
var orientation: int = 0
var cell: Vector2i = Vector2i.ZERO
var ghost: Node2D
var _ghost_sprite: Sprite2D
var _ghost_marker: Polygon2D
var _last_place_ok: bool = false
var _last_reason: String = ""
var _ghost_for: String = ""
var _preview_key: String = ""
## 产业设施模式：同样是"预览 → 落位"，但落位走 IndustryManager 的购买事务
## （扣钱 + 建房 + 记账），不走 FacilityBuildService 的材料预留。
var industry_mode: bool = false


func _ready() -> void:
	add_to_group("facility_placement")
	z_index = 1000
	set_process(false)
	visible = false
	GameManager.paused_changed.connect(_on_paused_changed)


func is_active() -> bool:
	return active


func begin(def_id: String) -> Dictionary:
	if not BuildingManager.defs.has(def_id):
		return {"ok": false, "message": "没有这种设施：%s" % def_id}
	if not WATER_BUILD_IDS.has(def_id):
		return {"ok": false, "message": "当前只开放水利与动力设施建造"}
	definition_id = def_id
	orientation = 0
	_preview_key = ""
	industry_mode = false
	active = true
	visible = true
	set_process(true)
	_ensure_ghost()
	var can_rotate := _can_rotate(definition_id)
	GameManager.notify("放置%s：左键落位 · %sEsc 取消" % [_name_of(def_id), "右键/R 旋转 · " if can_rotate else ""])
	_update_preview()
	return {"ok": true, "definition_id": def_id}


## 产业设施选址（木材场/采石场/采铁场）。与普通设施共用预览与取消逻辑。
func begin_industry(def_id: String) -> Dictionary:
	var d: Dictionary = IndustryManager.def_of(def_id)
	if d.is_empty():
		return {"ok": false, "message": "没有这种产业设施"}
	if not IndustryManager.is_enabled(def_id):
		return {"ok": false, "message": String(d.get("disabled_reason", "这个设施还没开放"))}
	definition_id = def_id
	orientation = 0
	_preview_key = ""
	industry_mode = true
	active = true
	visible = true
	set_process(true)
	_ensure_ghost()
	var price := IndustryManager.price_for(def_id)
	GameManager.notify("给%s选址：点地面落位（%d 金）· Esc 取消" % [
		String(d.get("name", def_id)), price])
	_update_preview()
	return {"ok": true, "definition_id": def_id}


func cancel(notify: bool = true) -> void:
	if not active:
		return
	industry_mode = false
	active = false
	visible = false
	set_process(false)
	if notify:
		GameManager.notify("已取消设施放置")
	queue_redraw()


func rotate_preview(delta: int = 1) -> void:
	if not active:
		return
	if not _can_rotate(definition_id):
		return
	orientation = FacilityInstance.normalize_orientation(orientation + delta)
	_update_preview()


func current_cell() -> Vector2i:
	return cell


func current_orientation() -> int:
	return orientation


func _ensure_ghost() -> void:
	if ghost != null and is_instance_valid(ghost):
		return
	ghost = Node2D.new()
	ghost.name = "FacilityGhost"
	add_child(ghost)

	_ghost_sprite = Sprite2D.new()
	_ghost_sprite.centered = true
	ghost.add_child(_ghost_sprite)

	_ghost_marker = Polygon2D.new()
	_ghost_marker.polygon = PackedVector2Array([
		Vector2(0, -22), Vector2(5, -13), Vector2(-5, -13),
	])
	_ghost_marker.color = Color(0.42, 0.84, 1.0, 0.9)
	_ghost_marker.visible = false
	ghost.add_child(_ghost_marker)


func _refresh_ghost_texture() -> void:
	if _ghost_sprite == null or _ghost_for == definition_id:
		return
	_ghost_for = definition_id
	var def: Dictionary = BuildingManager.defs.get(definition_id, {})
	_ghost_sprite.texture = load(String(def.get("sprite", "")))
	_ghost_marker.visible = bool(def.get("show_orientation", false))
	var size := _def_size(def)
	_ghost_marker.position = Vector2(0, -size.y * TILE * 0.5)


func _process(_delta: float) -> void:
	if not active:
		return
	_update_preview()


func _update_preview() -> void:
	if not active:
		return
	_refresh_ghost_texture()
	var mouse := get_global_mouse_position()
	var new_cell := WorldManager.world_to_cell(mouse)
	var new_size := _def_size(BuildingManager.defs.get(definition_id, {}))
	var key := "%s|%d|%d|%d|%d|%d" % [definition_id, new_cell.x, new_cell.y, orientation, new_size.x, new_size.y]
	if key == _preview_key:
		return
	_preview_key = key
	cell = new_cell
	var size := new_size
	ghost.position = Vector2(
		cell.x * TILE + size.x * TILE * 0.5,
		cell.y * TILE + size.y * TILE * 0.5
	)
	_ghost_marker.rotation = orientation * PI * 0.5
	var chk: Dictionary = IndustryManager.check_placement(definition_id, new_cell) \
		if industry_mode else BuildingManager.can_place_building(definition_id, cell, orientation)
	_last_place_ok = bool(chk.get("ok", false))
	_last_reason = String(chk.get("reason", ""))
	ghost.modulate = Color(0.62, 1.0, 0.68, 0.78) if _last_place_ok else Color(1.0, 0.48, 0.48, 0.78)
	queue_redraw()


func _draw() -> void:
	if not active or ghost == null:
		return
	# 预览格本身也画出来，避免只看精灵猜不到占地。
	var size := _def_size(BuildingManager.defs.get(definition_id, {}))
	var p := Vector2(cell.x * TILE, cell.y * TILE)
	var r := Rect2(p, Vector2(size.x * TILE, size.y * TILE))
	draw_rect(r, Color(0.35, 0.95, 0.55, 0.20) if _last_place_ok else Color(1.0, 0.35, 0.35, 0.18))
	draw_rect(r, Color(0.35, 0.95, 0.55, 0.85) if _last_place_ok else Color(1.0, 0.35, 0.35, 0.85), false, 2.0)


func _unhandled_input(event: InputEvent) -> void:
	if not active or not (event is InputEventMouseButton):
		return
	var mb := event as InputEventMouseButton
	if mb.button_index != MOUSE_BUTTON_LEFT or not mb.pressed:
		return
	get_viewport().set_input_as_handled()
	_try_build()


func _try_build() -> void:
	if not active:
		return
	build_here(cell, orientation)


## 在指定格按指定朝向建设。返回 FacilityBuildService 的结果；
## 地图左键和自动化测试共用这一条路径。
func build_here(target_cell: Vector2i, target_orientation: int = -1) -> Dictionary:
	if not active:
		return {"ok": false, "message": "尚未进入放置模式"}
	var o := orientation if target_orientation < 0 else FacilityInstance.normalize_orientation(target_orientation)
	if industry_mode:
		return _build_industry_at(target_cell)
	var chk := BuildingManager.can_place_building(definition_id, target_cell, o)
	if not bool(chk.get("ok", false)):
		var why := String(chk.get("reason", "位置无效"))
		GameManager.notify("这里放不下：%s" % why)
		return {"ok": false, "error": "placement_failed", "message": why}
	var res := FacilityBuildService.build(definition_id, target_cell, o)
	if bool(res.get("ok", false)):
		GameManager.notify("已建造%s" % _name_of(definition_id))
		# 连续铺管道是高频操作；水管建完保持放置模式，其他设施建完退出。
		if definition_id != "water_pipe":
			cancel(false)
	else:
		GameManager.notify(String(res.get("message", "建造失败")))
	if active:
		_update_preview()
	return res


func _build_industry_at(target_cell: Vector2i) -> Dictionary:
	var chk := IndustryManager.check_placement(definition_id, target_cell)
	if not bool(chk.get("ok", false)):
		var why := String(chk.get("detail", "这里放不下"))
		GameManager.notify(why)
		return {"ok": false, "error": "placement_failed", "message": why}
	var res := IndustryManager.buy_site(definition_id, target_cell)
	if bool(res.get("ok", false)):
		var nm := String(IndustryManager.def_of(definition_id).get("name", definition_id))
		GameManager.notify("已建成%s，用 %d 金" % [nm, int(res.get("price", 0))])
		cancel(false)
	else:
		GameManager.notify(String(res.get("detail", "没建成")))
	if active:
		_update_preview()
	return res


func _on_paused_changed(is_paused: bool) -> void:
	if is_paused and active:
		cancel(false)


func _def_size(def: Dictionary) -> Vector2i:
	var raw: Array = def.get("size", [1, 1])
	return FacilityInstance.rotated_size(Vector2i(int(raw[0]), int(raw[1])), orientation)


func _can_rotate(def_id: String) -> bool:
	var def: Dictionary = BuildingManager.defs.get(def_id, {})
	return (def.get("capabilities", []) as Array).has("can_rotate")


func _name_of(def_id: String) -> String:
	var def: Dictionary = BuildingManager.defs.get(def_id, {})
	return String(def.get("name", def_id))
