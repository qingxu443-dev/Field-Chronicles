extends Node
## TownShopCrowd —— v1.39.0 炉边小馆客流表现层
##
## 只负责表现，不参与经济/结算：小馆已购买且处于营业时段（data/town_shop.json -> crowd）时，
## 按今日预估客流生成 1–4 名顾客，沿炉边巷走到小馆门口、淡入店内，再从门口离开走回巷口。
## 顾客节点直接挂到村镇世界 Entities（y-sort）下，进场后会跟建筑、常驻 NPC 一起前后遮挡。
## 纯函数式 advance() 接收 delta / 当日分钟 / 是否拥有 / 客流数，便于无头测试确定性驱动。

const T := 32.0
const SPRITE_Y_OFFSET := -6.0
const EDGE_FADE_SECONDS := 0.45

const DEFAULT_CFG := {
	"open_hour": 8,
	"close_hour": 20,
	"max_visitors": 4,
	"guests_per_visitor": 2,
	"walk_in_seconds": 5.5,
	"enter_seconds": 0.8,
	"hide_seconds": 1.8,
	"leave_seconds": 0.8,
	"walk_out_seconds": 5.5,
	"lane_cell_y": 37,
	"door_cell": [35, 35],
	"entry_cells": [[14, 37], [44, 37]],
	"sprites": [
		"res://art/npc_customer_a.png",
		"res://art/npc_customer_b.png",
		"res://art/npc_customer_c.png",
	],
}
const DEFAULT_TINTS := [
	Color(1.0, 1.0, 1.0, 1.0),
	Color(0.97, 0.99, 1.0, 1.0),
	Color(1.0, 0.98, 0.94, 1.0),
	Color(0.98, 0.96, 1.0, 1.0),
]

var _cfg: Dictionary = {}
var _sprites: Array = []          # Sprite2D（直接挂 Entities，参与 y-sort）
var _states: Array = []           # 每名顾客当前快照，snapshot() 返回深拷贝
var _entries: Array = []          # Vector2 巷口起点
var _corner: Vector2 = Vector2.ZERO
var _door: Vector2 = Vector2.ZERO
var _entity_layer: Node = null
var _elapsed: float = 0.0
var _active_n: int = 0
var _showing: bool = false
var _cached_guests: int = 6
var _guest_refresh: float = 0.0
var _built: bool = false


func _ready() -> void:
	# 独立挂载时兜底：未显式 attach 也能按小馆配置构建
	if not _built:
		build_from_shop_config()


func attach_to(entity_layer: Node) -> void:
	_entity_layer = entity_layer
	build_from_shop_config()


func build_from_shop_config() -> void:
	var raw: Variant = {}
	if TownShopManager != null:
		TownShopManager.ensure_loaded()
		raw = TownShopManager.cfg.get("crowd", {})
	build(raw if typeof(raw) == TYPE_DICTIONARY else {})


func build(crowd_cfg: Dictionary = {}) -> void:
	for s in _sprites:
		if is_instance_valid(s):
			(s as Node).queue_free()
	_sprites.clear()
	_states.clear()
	_cfg = _merged_cfg(crowd_cfg)
	_build_paths()
	var sprite_paths: Array = _cfg.get("sprites", [])
	var max_v := _max_visitors()
	for i in max_v:
		var spr := Sprite2D.new()
		spr.name = "ShopVisitor_%d" % i
		var tex_path := String(sprite_paths[i % sprite_paths.size()]) if not sprite_paths.is_empty() else ""
		if tex_path != "" and ResourceLoader.exists(tex_path):
			spr.texture = load(tex_path) as Texture2D
		spr.centered = true
		spr.visible = false
		spr.modulate = DEFAULT_TINTS[i % DEFAULT_TINTS.size()]
		spr.set_meta("visitor_index", i)
		if _entity_layer != null and is_instance_valid(_entity_layer):
			_entity_layer.add_child(spr)
		else:
			add_child(spr)
		_sprites.append(spr)
		_states.append({"index": i, "visible": false, "alpha": 0.0, "pos": _door, "state": "idle", "flip_h": false})
	_elapsed = 0.0
	_active_n = 0
	_showing = false
	_built = true
	_guest_refresh = 0.0
	_apply_sprites()


func _merged_cfg(raw: Dictionary) -> Dictionary:
	var out: Dictionary = DEFAULT_CFG.duplicate(true)
	for key in out.keys():
		if raw.has(key):
			out[key] = raw[key]
	# 数值边界保护：配置写坏时不至于整条街刷满或除零
	out["open_hour"] = clampi(int(out.get("open_hour", 8)), 0, 23)
	var close_h := clampi(int(out.get("close_hour", 20)), 1, 24)
	if close_h == int(out.get("open_hour", 8)):
		close_h = 20
	out["close_hour"] = close_h
	out["max_visitors"] = clampi(int(out.get("max_visitors", 4)), 1, 6)
	out["guests_per_visitor"] = maxi(1, int(out.get("guests_per_visitor", 2)))
	out["walk_in_seconds"] = maxf(0.1, float(out.get("walk_in_seconds", 5.5)))
	out["enter_seconds"] = maxf(0.05, float(out.get("enter_seconds", 0.8)))
	out["hide_seconds"] = maxf(0.1, float(out.get("hide_seconds", 1.8)))
	out["leave_seconds"] = maxf(0.05, float(out.get("leave_seconds", 0.8)))
	out["walk_out_seconds"] = maxf(0.1, float(out.get("walk_out_seconds", 5.5)))
	var sprite_paths: Array = out.get("sprites", [])
	if sprite_paths.is_empty():
		sprite_paths = (DEFAULT_CFG["sprites"] as Array).duplicate()
	out["sprites"] = sprite_paths
	return out


func _max_visitors() -> int:
	return clampi(int(_cfg.get("max_visitors", 4)), 1, 6)


func _cell_center(cx: float, cy: float) -> Vector2:
	return Vector2((cx + 0.5) * T, (cy + 0.5) * T + SPRITE_Y_OFFSET)


func _build_paths() -> void:
	var door_cell: Array = _cfg.get("door_cell", [35, 35])
	if door_cell.size() < 2:
		door_cell = [35, 35]
	var lane_y := float(int(_cfg.get("lane_cell_y", 37)))
	_door = _cell_center(float(int(door_cell[0])), float(int(door_cell[1])))
	_corner = _cell_center(float(int(door_cell[0])), lane_y)
	_entries.clear()
	for raw in _cfg.get("entry_cells", []):
		if raw is Array and (raw as Array).size() >= 2:
			var ec: Array = raw
			_entries.append(_cell_center(float(int(ec[0])), float(int(ec[1]))))
	if _entries.is_empty():
		_entries.append(_corner + Vector2(-320.0, 0.0))


func _total_cycle() -> float:
	return float(_cfg.get("walk_in_seconds", 5.5)) + float(_cfg.get("enter_seconds", 0.8)) \
		+ float(_cfg.get("hide_seconds", 1.8)) + float(_cfg.get("leave_seconds", 0.8)) \
		+ float(_cfg.get("walk_out_seconds", 5.5))


func _open_hour() -> int:
	return int(_cfg.get("open_hour", 8))


func _close_hour() -> int:
	return int(_cfg.get("close_hour", 20))


func is_open_minute(minute_of_day: int) -> bool:
	var m := posmod(minute_of_day, 1440)
	var o := _open_hour() * 60
	var c := _close_hour() * 60
	if c > o:
		return m >= o and m < c
	if c < o:
		return m >= o or m < c
	return false


func _entry_for(i: int) -> Vector2:
	if _entries.is_empty():
		return _corner
	return _entries[i % _entries.size()]


func _offset_for(i: int) -> float:
	var cycle := _total_cycle()
	return cycle * float(i) / float(_max_visitors())


func _view_for(i: int, minute_of_day: int, owned: bool) -> Dictionary:
	if not owned:
		return {"index": i, "visible": false, "alpha": 0.0, "pos": _door, "state": "unowned", "flip_h": false}
	if not is_open_minute(minute_of_day):
		return {"index": i, "visible": false, "alpha": 0.0, "pos": _door, "state": "closed", "flip_h": false}
	if i >= _active_n:
		return {"index": i, "visible": false, "alpha": 0.0, "pos": _entry_for(i), "state": "inactive", "flip_h": false}
	var walk_in := float(_cfg.get("walk_in_seconds", 5.5))
	var entering := float(_cfg.get("enter_seconds", 0.8))
	var hide := float(_cfg.get("hide_seconds", 1.8))
	var leaving := float(_cfg.get("leave_seconds", 0.8))
	var walk_out := float(_cfg.get("walk_out_seconds", 5.5))
	var cycle := walk_in + entering + hide + leaving + walk_out
	var t := fposmod(_elapsed + _offset_for(i), maxf(0.1, cycle))
	var entry := _entry_for(i)
	var pos := entry
	var alpha := 1.0
	var state := "walking_in"
	var flip := entry.x > _corner.x
	if t < walk_in:
		var p := clampf(t / walk_in, 0.0, 1.0)
		pos = entry.lerp(_corner, p)
		alpha = clampf(t / EDGE_FADE_SECONDS, 0.0, 1.0)
		state = "walking_in"
		flip = _corner.x < entry.x
	elif t < walk_in + entering:
		var p2 := clampf((t - walk_in) / entering, 0.0, 1.0)
		pos = _corner.lerp(_door, p2)
		alpha = 1.0 - p2
		state = "entering"
		flip = _door.x < _corner.x
	elif t < walk_in + entering + hide:
		pos = _door
		alpha = 0.0
		state = "hidden"
		flip = false
	elif t < walk_in + entering + hide + leaving:
		var p4 := clampf((t - walk_in - entering - hide) / leaving, 0.0, 1.0)
		pos = _door.lerp(_corner, p4)
		alpha = p4
		state = "exiting"
		flip = _corner.x < _door.x
	else:
		var p5 := clampf((t - walk_in - entering - hide - leaving) / walk_out, 0.0, 1.0)
		pos = _corner.lerp(entry, p5)
		alpha = clampf((walk_out - (t - walk_in - entering - hide - leaving)) / EDGE_FADE_SECONDS, 0.0, 1.0)
		state = "walking_out"
		flip = entry.x < _corner.x
	return {"index": i, "visible": alpha > 0.001, "alpha": alpha, "pos": pos, "state": state, "flip_h": flip}


## 推进动画。minute_of_day 使用 0–1439 的当日分钟；guests 为今日预估客流。
## 同一输入序列输出完全确定，便于测试逐帧断言路线与状态。
func advance(delta: float, minute_of_day: int, owned: bool, guests: int = 6) -> void:
	if not _built:
		build_from_shop_config()
	var open_now := owned and is_open_minute(minute_of_day)
	_showing = open_now
	if not open_now:
		_active_n = 0
		_elapsed = 0.0
		for i in _sprites.size():
			_states[i] = _view_for(i, minute_of_day, owned)
		_apply_sprites()
		return
	if guests <= 0:
		_active_n = 0
	else:
		var per := maxi(1, int(_cfg.get("guests_per_visitor", 2)))
		_active_n = clampi(int(ceil(float(guests) / float(per))), 1, _sprites.size())
	_elapsed = fposmod(_elapsed + maxf(0.0, delta), maxf(0.1, _total_cycle()))
	for i in _sprites.size():
		_states[i] = _view_for(i, minute_of_day, owned)
	_apply_sprites()


func _apply_sprites() -> void:
	for i in _sprites.size():
		var spr := _sprites[i] as Sprite2D
		if spr == null or not is_instance_valid(spr):
			continue
		var st: Dictionary = _states[i] if i < _states.size() else {}
		var vis := bool(st.get("visible", false))
		spr.visible = vis
		spr.modulate.a = float(st.get("alpha", 1.0)) if vis else 0.0
		spr.position = st.get("pos", _door)
		spr.flip_h = bool(st.get("flip_h", false))


func _process(delta: float) -> void:
	if _entity_layer != null and is_instance_valid(_entity_layer) and _entity_layer is CanvasItem:
		if not (_entity_layer as CanvasItem).is_visible_in_tree():
			return
	if TownShopManager == null:
		advance(delta, 0, false, 0)
		return
	if _guest_refresh <= 0.0:
		_guest_refresh = 1.0
		_cached_guests = int(TownShopManager.preview_traffic().get("guests", 6))
	else:
		_guest_refresh -= delta
	var minute := int(TimeManager.total_minutes) if TimeManager != null else 0
	advance(delta, minute, TownShopManager.is_owned(), _cached_guests)


func is_showing() -> bool:
	return _showing


func visitor_count() -> int:
	return _active_n


func snapshot() -> Array:
	return _states.duplicate(true)


func sprite_nodes() -> Array:
	return _sprites.duplicate()


func crowd_config() -> Dictionary:
	return _cfg.duplicate(true)


func door_position() -> Vector2:
	return _door


func corner_position() -> Vector2:
	return _corner


func entry_positions() -> Array:
	return _entries.duplicate()