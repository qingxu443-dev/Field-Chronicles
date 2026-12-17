extends Node
## P6 B7 场景细节（v1.33.0）：果园围栏 / 路灯与夜光 / 畜牧标牌 / 收获装饰 / 稻草人 / 草垛。
## 全部是纯装饰节点：直接挂到世界 entities（参与 y-sort），不写存档、不参与碰撞。
## 夜灯用加色混合的暖光贴图叠在场景之上，随 TimeManager 的小时数淡入淡出。

const DATA_PATH := "res://data/scene_decor.json"
const TEX_PREFIX := "res://art/decor_%s.png"
const T := 32

const PROP_KINDS := ["livestock_sign", "scarecrow", "hay_bale", "harvest_basket", "pumpkin_pile", "orchard_crate"]

var _data: Dictionary = {}
var _sprites: Array = []
var _glows: Array = []
var _entities: Node2D = null
var _glow_root: Node2D = null
var _last_alpha: float = -1.0
var _world_kind: String = ""


func _init() -> void:
	_data = load_data()


static func load_data() -> Dictionary:
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


static func texture_path(kind: String) -> String:
	return TEX_PREFIX % kind


## 夜灯强度：0=白天全灭，1=夜里全亮。18:00 起亮，21:00 全亮；清晨 5:00 开始熄灭，7:00 全灭。
static func night_strength(hour: float) -> float:
	var h := fposmod(hour, 24.0)
	if h < 5.0:
		return 1.0
	if h < 7.0:
		return clampf(1.0 - (h - 5.0) / 2.0, 0.0, 1.0)
	if h < 18.0:
		return 0.0
	if h < 21.0:
		return clampf((h - 18.0) / 3.0, 0.0, 1.0)
	return 1.0


## 果园围栏：沿地块四边铺一圈；入口所在 y 的左边留一格缺口。
static func fence_cells(data: Dictionary) -> Array:
	var out: Array = []
	var raw: Array = data.get("fence_rect", [54, 27, 22, 14])
	if raw.size() != 4:
		return out
	var rect := Rect2i(int(raw[0]), int(raw[1]), int(raw[2]), int(raw[3]))
	var entrance_y := int(data.get("fence_entrance_y", rect.position.y + rect.size.y / 2))
	for x in range(rect.position.x, rect.position.x + rect.size.x):
		out.append({"kind": "fence_h", "cell": Vector2i(x, rect.position.y)})
		out.append({"kind": "fence_h", "cell": Vector2i(x, rect.position.y + rect.size.y - 1)})
	for y in range(rect.position.y + 1, rect.position.y + rect.size.y - 1):
		if y != entrance_y:
			out.append({"kind": "fence_v", "cell": Vector2i(rect.position.x, y)})
		out.append({"kind": "fence_v", "cell": Vector2i(rect.position.x + rect.size.x - 1, y)})
	return out


static func _cell_of(raw: Variant) -> Vector2i:
	if raw is Array and (raw as Array).size() >= 2:
		return Vector2i(int(raw[0]), int(raw[1]))
	return Vector2i(-999, -999)


static func _season_ok(entry: Dictionary, season: int) -> bool:
	if not entry.has("seasons"):
		return true
	for s in entry.get("seasons", []):
		if int(s) == season:
			return true
	return false


## 农场场景布置计划。season: 0 春 / 1 夏 / 2 秋 / 3 冬；orchard_owned 决定果园围栏与果箱。
static func farm_plan(season: int, orchard_owned: bool, data: Dictionary = {}) -> Array:
	var d := data if not data.is_empty() else load_data()
	var out: Array = []
	if orchard_owned:
		out.append_array(fence_cells(d))
	for raw in d.get("farm_lamps", []):
		out.append({"kind": "street_lamp", "cell": _cell_of(raw)})
	for raw in d.get("farm_props", []):
		if not (raw is Dictionary):
			continue
		var e: Dictionary = raw
		if not _season_ok(e, season):
			continue
		if String(e.get("requires", "")) == "orchard_owned" and not orchard_owned:
			continue
		out.append({"kind": String(e.get("kind", "hay_bale")), "cell": _cell_of(e.get("cell", []))})
	return out


static func town_plan(data: Dictionary = {}) -> Array:
	var d := data if not data.is_empty() else load_data()
	var out: Array = []
	for raw in d.get("town_lamps", []):
		out.append({"kind": "street_lamp", "cell": _cell_of(raw)})
	for raw in d.get("town_props", []):
		if not (raw is Dictionary):
			continue
		var e: Dictionary = raw
		out.append({"kind": String(e.get("kind", "hay_bale")), "cell": _cell_of(e.get("cell", []))})
	return out


func _clear() -> void:
	# 先 remove_child 再 queue_free：同一帧重建时旧节点还占着名字，
	# 新节点会被 Godot 改名成 @Sprite2D@xxx，测试/调试就无法按名字计数。
	for s in _sprites:
		if is_instance_valid(s):
			if s.get_parent() != null:
				s.get_parent().remove_child(s)
			s.queue_free()
	for g in _glows:
		if is_instance_valid(g):
			if g.get_parent() != null:
				g.get_parent().remove_child(g)
			g.queue_free()
	_sprites.clear()
	_glows.clear()
	_last_alpha = -1.0


func _spawn_decor(kind: String, cell: Vector2i) -> void:
	if _entities == null or cell.x < 0:
		return
	var path := texture_path(kind)
	if not ResourceLoader.exists(path):
		return
	var tex: Texture2D = load(path)
	if tex == null:
		return
	var sp := Sprite2D.new()
	sp.name = "Decor_%s_%d_%d" % [kind, cell.x, cell.y]
	sp.texture = tex
	sp.centered = false
	sp.offset = Vector2(-tex.get_width() * 0.5, -tex.get_height())
	sp.position = Vector2(cell.x * T + T * 0.5, (cell.y + 1) * T)
	_entities.add_child(sp)
	_sprites.append(sp)


func _make_glow_material() -> CanvasItemMaterial:
	var m := CanvasItemMaterial.new()
	m.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	return m


func _spawn_glow(pos: Vector2, scale_f: float, phase: float = 0.0) -> void:
	if _glow_root == null:
		return
	var tex: Texture2D = load("res://art/decor_light_glow.png")
	if tex == null:
		return
	var g := Sprite2D.new()
	g.texture = tex
	g.position = pos
	g.scale = Vector2(scale_f, scale_f)
	g.material = _make_glow_material()
	g.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	g.z_index = 60
	g.modulate = Color(1.0, 0.82, 0.54, 0.0)
	g.set_meta("phase", phase)
	_glow_root.add_child(g)
	_glows.append(g)


func _spawn_lamp_glows(plan: Array) -> void:
	for item in plan:
		if String(item.get("kind", "")) != "street_lamp":
			continue
		var c: Vector2i = item.get("cell", Vector2i.ZERO)
		var base := Vector2(c.x * T + T * 0.5, (c.y + 1) * T)
		_spawn_glow(base + Vector2(0, -50), 0.95, float(c.x + c.y) * 0.37)


func _spawn_farm_building_glows() -> void:
	for n in BuildingManager.nodes:
		if not is_instance_valid(n) or not (n is Node2D):
			continue
		var b := n as Node2D
		var sc_var: Variant = b.get("size_cells")
		if sc_var == null:
			continue
		var size_cells: Vector2i = sc_var
		if size_cells.x < 2 or size_cells.y < 2:
			continue
		var w := float(size_cells.x * T)
		var h := float(size_cells.y * T)
		var p := b.position
		var sc := clampf(w / 128.0 * 0.9, 0.65, 1.3)
		_spawn_glow(p + Vector2(-w * 0.21, -h * 0.62), sc, 0.3)
		if size_cells.x >= 4:
			_spawn_glow(p + Vector2(w * 0.21, -h * 0.62), sc, 1.1)


func build_farm(entities: Node2D, glow_root: Node2D, season: int, orchard_owned: bool) -> void:
	_clear()
	_entities = entities
	_glow_root = glow_root
	_world_kind = "farm"
	var plan := farm_plan(season, orchard_owned, load_data())
	for item in plan:
		_spawn_decor(String(item.get("kind", "")), item.get("cell", Vector2i.ZERO))
	_spawn_lamp_glows(plan)
	_spawn_farm_building_glows()
	update_night(TimeManager.get_hour_float(), true)


func build_town(entities: Node2D, glow_root: Node2D, building_rects: Array) -> void:
	_clear()
	_entities = entities
	_glow_root = glow_root
	_world_kind = "town"
	var plan := town_plan(load_data())
	for item in plan:
		_spawn_decor(String(item.get("kind", "")), item.get("cell", Vector2i.ZERO))
	_spawn_lamp_glows(plan)
	for raw in building_rects:
		if not (raw is Dictionary):
			continue
		var e: Dictionary = raw
		var c := _cell_of(e.get("cell", []))
		var sz: Array = e.get("size", [1, 1])
		var sw := int(sz[0]) if sz.size() > 0 else 1
		var sh := int(sz[1]) if sz.size() > 1 else 1
		if sw < 2 or sh < 2:
			continue
		var w := float(sw * T)
		var h := float(sh * T)
		var pos := Vector2(c.x * T + w * 0.5, c.y * T + h)
		var sc := clampf(w / 128.0 * 0.85, 0.65, 1.25)
		_spawn_glow(pos + Vector2(-w * 0.2, -h * 0.62), sc, 0.5)
		if sw >= 4:
			_spawn_glow(pos + Vector2(w * 0.2, -h * 0.62), sc, 1.3)
	update_night(TimeManager.get_hour_float(), true)


func update_night(hour: float, force: bool = false) -> void:
	var alpha := 0.62 * night_strength(hour)
	if not force and absf(alpha - _last_alpha) < 0.015:
		return
	_last_alpha = alpha
	for g in _glows:
		if not is_instance_valid(g):
			continue
		var s: Sprite2D = g
		var phase := float(s.get_meta("phase", 0.0))
		var flicker := 1.0 + 0.06 * sin(hour * 2.1 + phase)
		s.modulate = Color(1.0, 0.82, 0.54, clampf(alpha * flicker, 0.0, 0.8))


func decor_sprite_count() -> int:
	return _sprites.size()


func glow_count() -> int:
	return _glows.size()


func decor_kinds() -> Array:
	var out: Array = []
	for s in _sprites:
		if is_instance_valid(s):
			out.append(String((s as Node).name))
	return out


func current_glow_alpha() -> float:
	return _last_alpha