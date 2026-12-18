extends Node2D
## VineyardFx —— v1.47.0 葡萄园表现层
##
## 用运行时生成的 32×32 贴图 + Sprite2D 渲染，跟果园同一套坐标与层级
## （直接挂在 entities 下按 y 排序），避免自绘 _draw 在流式地图里被路面层压住。
## 三种状态：只有架面 / 藤蔓生长中 / 成熟挂果（按品种换果色）。

const CELL := 32

var _tex_trellis: ImageTexture
var _tex_grow: ImageTexture
var _tex_ripe := {}
var _nodes: Dictionary = {}


func _ready() -> void:
	_build_tex()
	if VineyardManager != null and not VineyardManager.vineyard_changed.is_connected(_on_changed):
		VineyardManager.vineyard_changed.connect(_on_changed)
	if TimeManager != null:
		TimeManager.day_started.connect(func(_d: int) -> void: _sync())
	_sync()


func _on_changed(_key: String) -> void:
	_sync()


func _sync() -> void:
	if VineyardManager == null:
		return
	var live: Dictionary = {}
	for k in VineyardManager.trellis.keys():
		var c := _cell_of(String(k))
		if c.x < 0 or not VineyardManager.parcel_allows_vineyard(c):
			continue
		live[String(k)] = true
		_place(String(k), c, _tex_trellis)
	for k in VineyardManager.plants.keys():
		var c2 := _cell_of(String(k))
		if c2.x < 0 or not VineyardManager.parcel_allows_vineyard(c2):
			continue
		var vid := String(VineyardManager.plant_at(c2).get("id", ""))
		var tex: Texture2D = _tex_grow
		if VineyardManager.is_ready(c2):
			tex = _tex_ripe.get(vid, _tex_grow) as Texture2D
		live[String(k)] = true
		_place(String(k), c2, tex)
	for key in _nodes.keys().duplicate():
		if live.has(String(key)):
			continue
		var n = _nodes[key]
		if n != null and is_instance_valid(n):
			n.queue_free()
		_nodes.erase(key)


func _place(key: String, cell: Vector2i, tex: Texture2D) -> void:
	var spr: Sprite2D = _nodes.get(key, null)
	if spr == null or not is_instance_valid(spr):
		spr = Sprite2D.new()
		add_child(spr)
		_nodes[key] = spr
	spr.texture = tex
	spr.position = WorldManager.cell_bottom_center(cell) + Vector2(0, -CELL * 0.5)


func _cell_of(key: String) -> Vector2i:
	var parts := key.split(",")
	if parts.size() != 2:
		return Vector2i(-1, -1)
	return Vector2i(int(parts[0]), int(parts[1]))


func _build_tex() -> void:
	_tex_trellis = _make_tex("trellis")
	_tex_grow = _make_tex("grow")
	_tex_ripe["grape_white_early"] = _make_tex("ripe_white")
	_tex_ripe["grape_red_late"] = _make_tex("ripe_red")
	_tex_ripe["grape_ice"] = _make_tex("ripe_ice")


func _make_tex(kind: String) -> ImageTexture:
	var img := Image.create(CELL, CELL, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var wood := Color(0.46, 0.32, 0.19)
	var wood_hi := Color(0.60, 0.44, 0.27)
	var wire := Color(0.78, 0.80, 0.76, 0.85)
	var leaf := Color(0.30, 0.52, 0.26)
	var leaf_hi := Color(0.42, 0.64, 0.33)
	var grape := Color(0.92, 0.88, 0.58)
	if kind.ends_with("red"):
		grape = Color(0.48, 0.14, 0.30)
	elif kind.ends_with("ice"):
		grape = Color(0.82, 0.54, 0.24)
	# 立柱（左右各两根，带回亮边）
	for y in range(7, 30):
		for x in [7, 8, 23, 24]:
			img.set_pixel(x, y, wood)
		img.set_pixel(7, y, wood_hi)
		img.set_pixel(23, y, wood_hi)
	# 横拉线两条
	for x in range(8, 24):
		img.set_pixel(x, 11, wire)
		img.set_pixel(x, 16, wire)
	if kind != "trellis":
		# 主藤
		for y in range(16, 30):
			img.set_pixel(15, y, Color(0.36, 0.25, 0.15))
			img.set_pixel(16, y, Color(0.36, 0.25, 0.15))
		# 叶冠：两层，上层浅一点
		for y in range(12, 22):
			for x in range(9, 23):
				if (x + y) % 7 == 0:
					img.set_pixel(x, y, leaf_hi)
				else:
					img.set_pixel(x, y, leaf)
		for x in range(10, 22):
			img.set_pixel(x, 12, leaf_hi)
		# 叶缝，别糊成一块
		for p in [Vector2i(12, 15), Vector2i(17, 18), Vector2i(20, 14), Vector2i(10, 20), Vector2i(21, 20), Vector2i(18, 21)]:
			img.set_pixel(p.x, p.y, Color(0.24, 0.44, 0.21))
		# 卷须
		img.set_pixel(9, 22, leaf)
		img.set_pixel(22, 23, leaf)
	if kind.begins_with("ripe"):
		# 三串葡萄，2×4 实心果串，一眼能看出挂了果
		for base in [Vector2i(10, 22), Vector2i(15, 24), Vector2i(20, 22)]:
			for dy in range(0, 4):
				for dx in range(0, 3):
					if dy == 3 and dx == 0:
						continue
					if dy == 3 and dx == 2:
						continue
					img.set_pixel(base.x + dx, base.y + dy, grape)
			img.set_pixel(base.x + 1, base.y - 1, grape.darkened(0.15))
	return ImageTexture.create_from_image(img)
