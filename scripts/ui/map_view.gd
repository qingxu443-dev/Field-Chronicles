extends Control
## 简易地图（M 键）：按世界数据实时绘制，不占用额外美术资源
## v1.34.0：南境荒野用 64 块（8×8）Chunk 概览绘制，并描出当前流式加载窗口；
## 不再按固定 80×60 农场尺寸画到 512×512 地图上。

const CHUNK_GEN := preload("res://scripts/world/chunk_generator.gd")

var visible_map := false
var _gen = null


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func toggle() -> void:
	visible_map = not visible_map
	visible = visible_map
	queue_redraw()


func _draw() -> void:
	if not visible_map:
		return
	var vp := get_viewport_rect().size
	var pad := 40.0
	var w := vp.x - pad * 2
	var h := vp.y - pad * 2
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.03, 0.04, 0.03, 0.75))
	var origin := Vector2(pad, pad)
	draw_rect(Rect2(origin, Vector2(w, h)), Color(0.18, 0.26, 0.14))
	var map_id := MapRouter.current_map
	if map_id == "south_wilds":
		_draw_stream_wilds(origin, Vector2(w, h))
		return
	var map_size := WorldManager.active_size()
	var mw := maxi(1, map_size.x)
	var mh := maxi(1, map_size.y)
	var sx := w / float(mw)
	var sy := h / float(mh)

	# 农场河流（村镇/荒野没有农场水系，不套用农场数据）
	if map_id == "central_farm":
		for y in mh:
			for x in mw:
				var cell := Vector2i(x, y)
				var p := WorldManager.farm_world
				if p == null:
					continue
				if p.call("_is_water", cell):
					draw_rect(Rect2(origin + Vector2(x * sx, y * sy), Vector2(sx + 0.6, sy + 0.6)), Color(0.22, 0.45, 0.62))

	# 农田与 P1 Parcel：已购绿框，待售琥珀框（仅农场）
	if map_id == "central_farm":
		var fr := WorldManager.FARM_RECT
		draw_rect(Rect2(origin + Vector2(fr.position.x * sx, fr.position.y * sy), Vector2(fr.size.x * sx, fr.size.y * sy)), Color(0.45, 0.33, 0.18))
		for raw in LandService.ordered_parcels():
			var p: Dictionary = raw
			var r: Rect2i = p.get("rect", Rect2i())
			var owned := bool(p.get("owned", false))
			var col := Color(0.45, 0.85, 0.42, 0.9) if owned else Color(0.95, 0.7, 0.25, 0.85)
			draw_rect(Rect2(origin + Vector2(r.position.x * sx, r.position.y * sy),
				Vector2(r.size.x * sx, r.size.y * sy)), col, false, 1.5)

		# 建筑（农场玩家资产）
		for n in BuildingManager.nodes:
			if not is_instance_valid(n):
				continue
			var s: Vector2i = n.size_cells
			var c: Vector2i = n.cell
			draw_rect(Rect2(origin + Vector2(c.x * sx, c.y * sy), Vector2(s.x * sx, s.y * sy)), Color(0.75, 0.32, 0.24))

	# 玩家
	_draw_player_dot(origin, sx, sy)


func _draw_stream_wilds(origin: Vector2, area: Vector2) -> void:
	if _gen == null:
		_gen = CHUNK_GEN.new()
	var cs := float(CHUNK_GEN.CHUNK_SIZE)
	var side := int(CHUNK_GEN.CHUNKS_PER_SIDE)
	var sx := area.x / float(CHUNK_GEN.MAP_SIZE)
	var sy := area.y / float(CHUNK_GEN.MAP_SIZE)
	# 8×8 块概览：按块中心所在生态/水面着色（只算 64 个采样点，不遍历 26 万格）
	for cy in side:
		for cx in side:
			var center := Vector2i(int((cx + 0.5) * cs), int((cy + 0.5) * cs))
			var col := Color(0.24, 0.38, 0.20)
			if _gen.is_water(center) or _gen.is_bridge(center):
				col = Color(0.20, 0.42, 0.58)
			else:
				match _gen.biome_of(center):
					"woodland":
						col = Color(0.15, 0.30, 0.16)
					"meadow":
						col = Color(0.32, 0.46, 0.23)
					"highland":
						col = Color(0.34, 0.36, 0.28)
			var r := Rect2(origin + Vector2(cx, cy) * cs * sx, Vector2(cs * sx, cs * sy))
			draw_rect(r, col)
			draw_rect(r, Color(0.08, 0.12, 0.08, 0.55), false, 1.0)
	# 南北主路 / 东西林道 / 跨河桥示意
	var trail_col := Color(0.66, 0.54, 0.32, 0.85)
	draw_rect(Rect2(origin + Vector2(CHUNK_GEN.TRAIL_X0 * sx, 0), Vector2(3.0 * sx, area.y)), trail_col)
	draw_rect(Rect2(origin + Vector2(0, CHUNK_GEN.TRAIL_Y0 * sy), Vector2(area.x, 3.0 * sy)), trail_col)
	# 当前加载窗口（玩家周围 3×3 块）
	var world: Node = GameManager.world
	if world != null and is_instance_valid(world) and world.has_method("loaded_chunks"):
		for raw in world.call("loaded_chunks"):
			var ch: Vector2i = raw
			var rr := Rect2(origin + Vector2(ch.x, ch.y) * cs * Vector2(sx, sy), Vector2(cs * sx, cs * sy))
			draw_rect(rr, Color(1.0, 0.92, 0.45, 0.9), false, 2.0)
	# 玩家
	_draw_player_dot(origin, sx, sy)


func _draw_player_dot(origin: Vector2, sx: float, sy: float) -> void:
	if GameManager.player != null:
		var pc := WorldManager.world_to_cell(GameManager.player.position)
		draw_circle(origin + Vector2(pc.x * sx + sx * 0.5, pc.y * sy + sy * 0.5), 5.0, Color(1, 0.95, 0.6))

