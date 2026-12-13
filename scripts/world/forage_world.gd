extends Node
## ForageWorld —— 把 ForageManager 的采集点摆到地图上。
## 点位固定、贴图用 item_icons.png 的 32px 图标缩成 16px；采完隐藏，过几天自动回来。

const ICON_ATLAS := "res://art/item_icons.png"
const MAPPING := "res://art/item_icons.json"
const T := 32

var entities: Node2D = null
var _sprites: Dictionary = {}   # node_id -> Sprite2D
var _mapping: Dictionary = {}
var _atlas: Texture2D = null


func setup(entity_root: Node2D) -> void:
	entities = entity_root
	_atlas = load(ICON_ATLAS)
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MAPPING))
	if typeof(parsed) == TYPE_DICTIONARY:
		_mapping = parsed
	rebuild()
	if not ForageManager.forage_changed.is_connected(_refresh):
		ForageManager.forage_changed.connect(_refresh)
	if not RegionManager.region_discovered.is_connected(_on_region):
		RegionManager.region_discovered.connect(_on_region)


func rebuild() -> void:
	if entities == null or not is_instance_valid(entities):
		return
	for raw in _sprites.values():
		var s: Sprite2D = raw
		if is_instance_valid(s):
			s.queue_free()
	_sprites.clear()
	for n in ForageManager.nodes:
		var nd: Dictionary = n
		var node_id := String(nd.get("id", ""))
		var item := String(nd.get("item", ""))
		var pix: Array = _mapping.get(item, [0, 0])
		var at := AtlasTexture.new()
		at.atlas = _atlas
		at.region = Rect2(int(pix[0]), int(pix[1]), 32, 32)
		var s := Sprite2D.new()
		s.texture = at
		s.scale = Vector2(0.5, 0.5)
		s.position = WorldManager.cell_to_world(nd["cell"])
		s.offset = Vector2(0, -8)
		s.set_meta("node_id", node_id)
		s.visible = ForageManager.is_ripe(node_id)
		entities.add_child(s)
		_sprites[node_id] = s


func _refresh() -> void:
	for raw in _sprites.values():
		var s: Sprite2D = raw
		if is_instance_valid(s):
			s.visible = ForageManager.is_ripe(String(s.get_meta("node_id", "")))


func _on_region(_rid: String) -> void:
	_refresh()


func nearest(pos: Vector2, max_dist: float = 48.0) -> Dictionary:
	var best: Dictionary = {}
	var best_d := max_dist
	for raw in _sprites.values():
		var s: Sprite2D = raw
		if not is_instance_valid(s) or not s.visible:
			continue
		var d := s.global_position.distance_to(pos)
		if d < best_d:
			best_d = d
			var nid := String(s.get_meta("node_id", ""))
			var nd := ForageManager.get_node_def(nid)
			best = {
				"node_id": nid,
				"item": String(nd.get("item", "")),
				"name": InventoryManager.item_name(String(nd.get("item", ""))),
				"prompt": "采%s" % InventoryManager.item_name(String(nd.get("item", ""))),
				"node": s,
			}
	return best
