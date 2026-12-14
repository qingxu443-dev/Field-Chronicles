extends Node
## AnimalWorld —— 畜舍场景实体：按鸡舍/牛棚的实际落位，把 AnimalManager 里的动物摆到院子里。
##
## 设计边界：
## - 动物数据（买卖、喂食、产出、精神值）权威仍在 AnimalManager；
## - 这里只负责“看得见、摸得着”：贴图、轻微走动、靠近提示与打开畜栏面板；
## - 畜舍没建好就不生成实体，面板会提示先去扩建面板搭鸡舍/牛棚。

const T := 32

var entities: Node2D = null          # 通常为 FarmWorld.entities（YSort）
var _sprites: Dictionary = {}        # animal_id -> Sprite2D
var _bob_time := 0.0


func setup(entity_root: Node2D) -> void:
	entities = entity_root
	if not AnimalManager.animals_changed.is_connected(_on_animals_changed):
		AnimalManager.animals_changed.connect(_on_animals_changed)
	if not BuildingManager.buildings_changed.is_connected(_on_buildings_changed):
		BuildingManager.buildings_changed.connect(_on_buildings_changed)
	rebuild()


func _process(delta: float) -> void:
	_bob_time += delta
	for raw in _sprites.values():
		var s: Sprite2D = raw
		if not is_instance_valid(s):
			continue
		var phase: float = float(s.get_meta("bob_phase", 0.0))
		s.position.y = float(s.get_meta("home_y", s.position.y)) + sin(_bob_time * 1.8 + phase) * 1.2


func _on_animals_changed() -> void:
	rebuild()


func _on_buildings_changed() -> void:
	rebuild()


## 重建全部动物实体（数量小，直接重建最稳，不会留孤儿节点）
func rebuild() -> void:
	if entities == null or not is_instance_valid(entities):
		return
	for raw in _sprites.values():
		var s: Sprite2D = raw
		if is_instance_valid(s):
			s.queue_free()
	_sprites.clear()
	for raw in AnimalManager.animals:
		var a: Dictionary = raw
		var species := String(a.get("species", ""))
		var sp := AnimalManager.get_def(species)
		if sp.is_empty():
			continue
		var bid := String(sp.get("housing_building", ""))
		if bid == "" or not BuildingManager.is_placed(bid):
			continue
		var rect := BuildingManager.footprint_of(bid)
		var home := WorldManager.cell_to_world(Vector2i(
			rect.position.x + rect.size.x / 2, rect.end.y))
		var idx := _index_of_species(String(a.get("id", "")))
		# 大体型动物两列排，避免 48px 贴图互相压成一条；鸡仍四列。
		var per_row := 2 if species in ["cow", "sheep", "pig"] else 4
		var slot := idx % per_row
		var row := idx / per_row
		var pos := home + Vector2((float(slot) - float(per_row - 1) * 0.5) * 48.0, 24.0 + row * 26.0)
		var s := Sprite2D.new()
		s.texture = load("res://art/animal_%s.png" % species)
		s.position = pos
		if species in ["cow", "sheep", "pig"]:
			s.scale = Vector2(0.72, 0.72)
		s.set_meta("home_y", pos.y)
		s.set_meta("bob_phase", float(idx) * 0.9)
		s.set_meta("animal_id", String(a.get("id", "")))
		# 让 YSort 按脚底排序
		s.offset = Vector2(0, -float(s.texture.get_height()) * 0.5)
		entities.add_child(s)
		_sprites[String(a.get("id", ""))] = s


func _index_of_species(animal_id: String) -> int:
	var target := AnimalManager._find(animal_id)
	if target.is_empty():
		return 0
	var sid := String(target.get("species", ""))
	var n := 0
	for raw in AnimalManager.animals:
		var a: Dictionary = raw
		if String(a.get("id", "")) == animal_id:
			return n
		if String(a.get("species", "")) == sid:
			n += 1
	return n


## 离玩家最近的可互动动物
func nearest(pos: Vector2, max_dist: float = 56.0) -> Dictionary:
	var best: Dictionary = {}
	var best_d := max_dist
	for raw in _sprites.values():
		var s: Sprite2D = raw
		if not is_instance_valid(s):
			continue
		var d := s.global_position.distance_to(pos)
		if d < best_d:
			best_d = d
			var aid := String(s.get_meta("animal_id", ""))
			var a := AnimalManager._find(aid)
			if a.is_empty():
				continue
			var sp := AnimalManager.get_def(String(a.get("species", "")))
			best = {
				"animal_id": aid,
				"species": String(a.get("species", "")),
				"name": String(a.get("name", aid)),
				"prompt": "看看%s" % String(a.get("name", aid)),
				"node": s,
				"def": sp,
			}
	return best


func animal_count() -> int:
	return _sprites.size()
