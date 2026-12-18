extends Node2D
## InteriorWorld —— 室内房间：按 data/interiors.json 搭地板 / 墙 / 家具，并提供交互查询
## 房间坐标与室外一致（1 格 = 32px），原点在房间左上角；进入时由 Main 把玩家挂到 entities 下。

signal exit_requested

const DATA_PATH := "res://data/interiors.json"
## D11：预设扩建布局（house_l2）单独一份，避免 InteractionRouter 把装饰房间也登记成交互目标
const LAYOUT_PATH := "res://data/interiors_l2.json"
const ATLAS_PATH := "res://art/interior.png"
const MANIFEST_PATH := "res://art/interior.json"
const T := 32

var building_id: String = ""
var room: Dictionary = {}
var size_cells := Vector2i(20, 11)
var door_cell := Vector2i(9, 10)
var entities: Node2D = null

var _defs: Dictionary = {}
var _atlas: Texture2D = null
var _rects: Dictionary = {}
var _atlas_meta: Dictionary = {}
var _atlas_mismatch := false
var _atlas_warned := false
var _tile_set: TileSet = null
var _interactables: Array = []
## D6：房间状态（家具 / 环境光）
var _furniture_nodes: Array = []
## D7：按日程动态摆放的 NPC 节点（贴图 + 碰撞）
var _npc_nodes: Array = []
## v1.54.0：晚上守在店里的商人（贴图 + 入场动画，不进日程系统）
var _merchant_node: Node2D = null
var _merchant_tween: Tween = null
var _merchant_here := false
var _merchant_spawns := 0
## D9：宠物节点（猫狗按低频行为换位置，不进常驻 AI）
var _pet_nodes: Array = []
## D11：随季节主题染色的装饰（窗 / 窗帘 / 地毯 / 床品），只在重建或换季时设一次 modulate
var _theme_nodes: Array = []
var _env_light: CanvasModulate = null
var _exit_zone: Area2D = null
var _exit_ms := 0


func _ensure_entities() -> void:
	if entities != null and is_instance_valid(entities):
		return
	entities = Node2D.new()
	entities.name = "Entities"
	entities.y_sort_enabled = true
	add_child(entities)


func load_defs() -> Dictionary:
	if not _defs.is_empty():
		return _defs
	for path in [DATA_PATH, LAYOUT_PATH]:
		var f := FileAccess.open(String(path), FileAccess.READ)
		if f == null:
			if String(path) == DATA_PATH:
				push_error("无法读取 data/interiors.json")
			continue
		var data: Variant = JSON.parse_string(f.get_as_text())
		if typeof(data) != TYPE_DICTIONARY:
			continue
		for rid in (data as Dictionary).keys():
			var r: Variant = (data as Dictionary)[rid]
			if typeof(r) == TYPE_DICTIONARY:
				_defs[String(rid)] = (r as Dictionary).duplicate(true)
	return _defs


func has_room(id: String) -> bool:
	return load_defs().has(id)


func room_name(id: String) -> String:
	var d: Dictionary = load_defs().get(InteriorEnvironment.layout_for(id), {})
	if d.is_empty():
		d = load_defs().get(id, {})
	return String(d.get("name", id))


func build(id: String) -> bool:
	clear()
	if TavernManager != null and TavernManager.has_method("has_signal"):
		var cb := Callable(self, "_on_tavern_changed")
		if not TavernManager.tavern_changed.is_connected(cb):
			TavernManager.tavern_changed.connect(cb)
	# v1.53.0：农舍 / 仓库 / 作坊的解锁件买完也要当场换图
	if FurnitureManager != null and FurnitureManager.has_signal("furniture_changed"):
		var fcb := Callable(self, "_on_furniture_changed")
		if not FurnitureManager.furniture_changed.is_connected(fcb):
			FurnitureManager.furniture_changed.connect(fcb)
	load_defs()
	## D11：房间 id 仍是 house，实际布局按扩建等级换成 house_l2
	var layout_id := InteriorEnvironment.layout_for(id)
	if not _defs.has(layout_id):
		push_error("interiors.json 里没有房间：%s" % layout_id)
		return false
	building_id = id
	room = _defs[layout_id]

	var sz: Array = room.get("size", [20, 11])
	size_cells = Vector2i(int(sz[0]), int(sz[1]))
	var d: Array = room.get("door", [int(size_cells.x / 2) - 1, size_cells.y - 1])
	door_cell = Vector2i(int(d[0]), int(d[1]))

	if not _load_atlas():
		return false
	_ensure_entities()
	_tile_set = _make_tile_set()
	_build_floor()
	_build_walls()
	_build_props()
	_build_door()
	if _atlas_mismatch and not _atlas_warned:
		_atlas_warned = true
		GameManager.notify("室内素材版本不一致：图集和清单不是同一次打包，建议整包重装")
	_build_bounds()
	_apply_room_state()
	# D11：季节主题染色（只改视觉，一次性设好 modulate）
	refresh_theme()
	# D7：NPC 不在配置里静态摆放，而是按日程决定这一间房有没有人
	refresh_npcs()
	# D9：宠物不是静态贴图，位置由 PetManager 按行为算出来
	refresh_pets()
	# v1.54.0：商人按营业时段进店，人不在就不摆、也不给提示
	refresh_merchant()
	# D5：出口保护 / 家具占位一旦有问题，构建阶段就报出来（不静默）
	var chk: Dictionary = InteractionRouter.check_room(id)
	if not bool(chk.get("ok", true)):
		for p in chk.get("problems", []):
			push_warning("[interior] %s 结构检查：%s" % [id, String(p)])
	if entities.get_index() != get_child_count() - 1:
		move_child(entities, get_child_count() - 1)
	return true


func clear() -> void:
	_merchant_node = null
	_merchant_here = false
	if _merchant_tween != null and _merchant_tween.is_valid():
		_merchant_tween.kill()
	_merchant_tween = null
	exit_decorate()
	for c in get_children():
		remove_child(c)
		c.queue_free()
	entities = null
	_furniture_nodes.clear()
	_npc_nodes.clear()
	_pet_nodes.clear()
	_theme_nodes.clear()
	_env_light = null
	_interactables.clear()
	room = {}
	building_id = ""


func size_px() -> Vector2:
	return Vector2(size_cells.x * T, size_cells.y * T)


func spawn_position() -> Vector2:
	# 进门时站在门内一格（第 H-2 行）中央，避免顶到门框，也不至于被底部界面挡住
	return Vector2(door_cell.x * T + T, float(door_cell.y - 1) * T + T * 0.5)


# ---------------------------------------------------------------- 素材
func _load_atlas() -> bool:
	_atlas = load(ATLAS_PATH)
	if _atlas == null:
		push_error("缺少 art/interior.png，请先运行 tools/pack_assets.gd")
		return false
	var f := FileAccess.open(MANIFEST_PATH, FileAccess.READ)
	if f == null:
		push_error("缺少 art/interior.json，请先运行 tools/pack_assets.gd")
		return false
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		return false
	_rects.clear()
	_atlas_meta = {}
	for k in data.keys():
		var key := String(k)
		if key.begins_with("_"):
			if key == "_meta" and typeof(data[k]) == TYPE_DICTIONARY:
				_atlas_meta = (data[k] as Dictionary).duplicate(true)
			continue
		var p: Array = data[k]
		# 宽版家具（键名带 #wide）是 64×32 的整块图，不是一块 32×32 瓦片
		var w := T * 2 if key.ends_with("#wide") else T
		_rects[key] = Rect2(int(p[0]), int(p[1]), w, T)
	# 图集指纹校验：png 和 json 必须来自同一次打包。
	# 导出包里 png 已被转成 .ctex，FileAccess.get_md5 读到的不是源文件，必然不等，
	# 所以只在编辑器里跑；运行时改用尺寸校验，避免手机上误报“素材版本不一致”。
	var expect := String(_atlas_meta.get("atlas_md5", ""))
	if expect != "" and not OS.has_feature("template"):
		var actual := FileAccess.get_md5(ATLAS_PATH)
		_atlas_mismatch = actual != expect
		if _atlas_mismatch:
			push_error("[interior] 室内图集与清单版本不一致（png=%s / json=%s），请整包重装 art/ 目录" % [actual, expect])
	var expect_size: Array = _atlas_meta.get("atlas_size", [])
	if (not expect_size.is_empty()) and _atlas != null:
		var tex_size := _atlas.get_size()
		if int(expect_size[0]) != int(tex_size.x) or int(expect_size[1]) != int(tex_size.y):
			_atlas_mismatch = true
			push_error("[interior] 室内图集尺寸与清单不符（%s vs %s）" % [str(tex_size), str(expect_size)])
	return true


func _coords(name: String) -> Vector2i:
	if not _rects.has(name):
		push_warning("室内素材缺失：%s" % name)
		return Vector2i.ZERO
	var r: Rect2 = _rects[name]
	return Vector2i(int(r.position.x) / T, int(r.position.y) / T)


func _region(name: String) -> Rect2:
	return _rects.get(name, Rect2(0, 0, T, T))


func _make_tile_set() -> TileSet:
	var ts := TileSet.new()
	ts.tile_size = Vector2i(T, T)
	var src := TileSetAtlasSource.new()
	src.texture = _atlas
	src.texture_region_size = Vector2i(T, T)
	for name in _rects.keys():
		if String(name).ends_with("#wide"):
			continue
		var c := _coords(String(name))
		if not src.has_tile(c):
			src.create_tile(c)
	ts.add_source(src, 0)
	return ts


# ---------------------------------------------------------------- 构建
func _build_floor() -> void:
	var layer := TileMapLayer.new()
	layer.name = "Floor"
	layer.tile_set = _tile_set
	add_child(layer)
	var c := _coords(String(room.get("floor", "floor_oak")))
	for y in size_cells.y:
		for x in size_cells.x:
			layer.set_cell(Vector2i(x, y), 0, c)


func _build_walls() -> void:
	var layer := TileMapLayer.new()
	layer.name = "Walls"
	layer.tile_set = _tile_set
	add_child(layer)
	var top := _coords(String(room.get("wall_top", "wall_top_light")))
	var face := _coords(String(room.get("wall_face", "wall_face_cream")))
	for x in size_cells.x:
		layer.set_cell(Vector2i(x, 0), 0, top)
		layer.set_cell(Vector2i(x, 1), 0, face)
	for y in range(2, size_cells.y):
		layer.set_cell(Vector2i(0, y), 0, face)
		layer.set_cell(Vector2i(size_cells.x - 1, y), 0, face)
	for x in size_cells.x:
		if x == door_cell.x or x == door_cell.x + 1:
			continue
		layer.set_cell(Vector2i(x, size_cells.y - 1), 0, face)
	# 墙脚环境光遮蔽：一条半透明暗带，让墙和地板有交界，不是两张贴图硬拼
	var ao := ColorRect.new()
	ao.color = Color(0, 0, 0, 0.20)
	ao.position = Vector2(0, 2.0 * T)
	ao.size = Vector2(size_cells.x * T, 10)
	ao.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(ao)


## 大件家具（床/沙发/桌椅/地毯/操作台）在数据里占两格：右格镜像左格，
## 两格拼起来是一张完整的双人床/长沙发，而不是两张单人床并排。
const WIDE_PREFIX := ["bed_", "sofa_", "table_wood", "dining_table_set", "rug_",
	"kitchen_counter", "dresser", "wardrobe", "piano"]


func _is_wide(name: String) -> bool:
	for w in WIDE_PREFIX:
		if name.begins_with(String(w)):
			return true
	return false


## 同一排从 cell 开始连续多少格是同一件家具
func _run_len(name_at: Dictionary, cell: Vector2i, name: String) -> int:
	var n := 0
	while String(name_at.get(cell + Vector2i(n, 0), "")) == name:
		n += 1
	return n


func _build_props() -> void:
	var props: Array = room.get("props", [])
	var name_at := {}
	for p in props:
		if p.has("cell"):
			var c: Array = p["cell"]
			name_at[Vector2i(int(c[0]), int(c[1]))] = String(p.get("name", ""))
	# 宽版家具的右格会被左格吃掉，记下来跳过
	var consumed := {}
	for p in props:
		var item: Dictionary = p
		var name := String(item.get("name", ""))
		var cell_arr: Array = item.get("cell", [0, 0])
		var cell := Vector2i(int(cell_arr[0]), int(cell_arr[1]))
		if consumed.has(cell):
			continue
		if item.has("npc"):
			# D7：NPC 由 refresh_npcs() 按日程动态摆放，不静态贴图，也不在这里注册交互
			continue
		if item.has("visitor"):
			# v1.54.0：临时来客（收货商人）由 refresh_merchant() 按营业时段摆，不静态贴图
			continue
		if String(item.get("action_type", item.get("action", ""))) == "pet":
			# D9：宠物由 refresh_pets() 按行为动态摆放
			continue
		# v1.52.0：可解锁的店内陈设——没买时是木箱/围挡，买了之后当场换成真家具
		var draw_name := _prop_sprite_name(item)
		var pos := Vector2(cell.x * T + T * 0.5, cell.y * T + T * 0.5)
		var wide_key := "%s#wide" % name
		# 同一件家具占 N 格（床/沙发/tai桌/地毯/柜台）就整块出图，横向拉到 N 格宽，
		# 而不是每格贴一张各自带边框的小图；2 格是原尺寸，3 格拉 1.5 倍，像素仍是硬边
		var run := _run_len(name_at, cell, name)
		var wide := _is_wide(name) and _rects.has(wide_key) and run >= 2 \
			and String(name_at.get(cell + Vector2i(-1, 0), "")) != name
		var spr: Node2D = null
		if wide:
			for i in range(1, run):
				consumed[cell + Vector2i(i, 0)] = true
			spr = _spawn_sprite_in(entities, wide_key,
				Vector2(cell.x * T + run * T * 0.5, cell.y * T + T * 0.5))
			if spr != null:
				spr.scale = Vector2(float(run) / 2.0, 1.0)
		else:
			spr = _spawn_sprite(draw_name, pos)
		# D11：窗 / 窗帘 / 地毯 / 床品记下来，换季和变天时只改这几张图的 modulate
		if spr != null:
			var kind := _theme_kind(name)
			if kind != "":
				_theme_nodes.append({"node": spr, "kind": kind})
		# 只有真的画出来的家具才挡路：贴图缺失的摆件若仍加碰撞，就成了
		# 「看不见却走不过去」的空白墙（老存档/贴图对不上时最容易踩到）
		if spr == null:
			push_warning("[interior] %s 的贴图缺失，已跳过碰撞（不生成隐形墙）" % name)
		elif bool(item.get("solid", true)):
			for i in maxi(run if wide else 1, 1):
				_add_circle_body(Vector2((cell.x + i) * T + T * 0.5, cell.y * T + T * 0.5) + Vector2(0, 6), 11.0)
		if item.has("action_type") or item.has("action"):
			var atype := String(item.get("action_type", item.get("action", "")))
			_interactables.append({
				"cell": cell,
				"action": atype,
				"action_type": atype,
				"action_id": String(item.get("action_id", "")),
				"facility": String(item.get("facility", "")),
				"name": name,
				"prompt": _prop_prompt(item),
				"text": String(item.get("text", "")),
			})


## v1.52.0：可解锁陈设的贴图名（买了用真家具，没买用占位木箱）
## v1.53.0：uid 不再只属于酒馆，农舍 / 仓库 / 作坊的解锁件走 FurnitureManager
func _unlock_def(uid: String) -> Dictionary:
	if uid == "":
		return {}
	if TavernManager != null and TavernManager.has_method("interior_def"):
		if not TavernManager.interior_def(uid).is_empty():
			return TavernManager.interior_def(uid)
	if FurnitureManager != null and FurnitureManager.has_method("def_by_uid"):
		return FurnitureManager.def_by_uid(uid)
	return {}


func _unlock_owned(uid: String) -> bool:
	if uid == "":
		return false
	if TavernManager != null and TavernManager.has_method("interior_def"):
		if not TavernManager.interior_def(uid).is_empty():
			return bool(TavernManager.has_interior(uid))
	if FurnitureManager != null and FurnitureManager.has_method("has"):
		return bool(FurnitureManager.has(uid))
	return false


func _prop_sprite_name(item: Dictionary) -> String:
	var name := String(item.get("name", ""))
	var uid := String(item.get("unlock", ""))
	if uid == "":
		return name
	if not _unlock_owned(uid):
		return String(item.get("locked_sprite", "box_wood"))
	var sp := String(_unlock_def(uid).get("sprite", ""))
	return sp if sp != "" else name


func _prop_prompt(item: Dictionary) -> String:
	var uid := String(item.get("unlock", ""))
	var base := String(item.get("prompt", ""))
	if uid == "":
		return base
	var d := _unlock_def(uid)
	if _unlock_owned(uid):
		return String(d.get("seen_prompt", "摸摸这件东西"))
	# 没买时优先用家具数据里的「添置」文案（带价格与效果），没有再用木箱默认提示
	var buy_prompt := String(d.get("prompt", ""))
	return buy_prompt if buy_prompt != "" else base


func _build_door() -> void:
	var door_sprite := String(room.get("door_sprite", "door_wood"))
	for i in 2:
		var cell := door_cell + Vector2i(i, 0)
		_spawn_sprite(door_sprite, Vector2(cell.x * T + T * 0.5, cell.y * T + T * 0.6))
	_interactables.append({
		"cell": door_cell,
		"action": "exit",
		"action_type": "exit",
		"action_id": "%s_door" % building_id,
		"name": "door",
		"prompt": "离开这间屋",
		"text": "",
	})


func _spawn_sprite(name: String, pos: Vector2) -> Node2D:
	return _spawn_sprite_in(entities, name, pos)


func _spawn_sprite_in(parent: Node2D, name: String, pos: Vector2) -> Node2D:
	if _atlas == null or not _rects.has(name) or parent == null:
		return null
	var spr := Sprite2D.new()
	spr.name = "Prop_%s" % name
	spr.texture = _atlas
	spr.region_enabled = true
	spr.region_rect = _region(name)
	spr.position = pos
	parent.add_child(spr)
	return spr


func _add_circle_body(pos: Vector2, radius: float) -> Node2D:
	var b := StaticBody2D.new()
	b.position = pos
	b.collision_layer = 1
	b.collision_mask = 0
	var cs := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = radius
	cs.shape = circle
	b.add_child(cs)
	entities.add_child(b)
	return b


func _build_bounds() -> void:
	var w := float(size_cells.x * T)
	var h := float(size_cells.y * T)
	var door_left := float(door_cell.x * T)
	var door_right := float((door_cell.x + 2) * T)
	_add_rect_body(Rect2(0, 0, w, 2.0 * T))
	_add_rect_body(Rect2(0, h - T, door_left, T))
	_add_rect_body(Rect2(door_right, h - T, w - door_right, T))
	_add_rect_body(Rect2(0, 2.0 * T, T, h - 3.0 * T))
	_add_rect_body(Rect2(w - T, 2.0 * T, T, h - 3.0 * T))
	_build_exit_zone(w, h)


## 门口那两格是通的（不然人出不去），但出了门不能掉进虚空。
## 在门槛外侧放一个触发区：真正迈出门槛 = 离开房间，和点"离开"同一个结果。
func _build_exit_zone(w: float, h: float) -> void:
	var area := Area2D.new()
	area.name = "ExitZone"
	area.collision_layer = 0
	area.collision_mask = 2          # 只感应玩家（player.layer = 2）
	area.monitoring = true
	var cs := CollisionShape2D.new()
	var shape := RectangleShape2D.new()
	shape.size = Vector2(2.0 * T, T)
	cs.shape = shape
	area.add_child(cs)
	area.position = Vector2(float(door_cell.x * T) + T, h + T * 0.5)
	area.body_entered.connect(_on_exit_zone_entered)
	entities.add_child(area)
	_exit_zone = area


func _add_rect_body(rect: Rect2) -> Node2D:
	if rect.size.x <= 0.5 or rect.size.y <= 0.5:
		return null
	var b := StaticBody2D.new()
	b.position = rect.position + rect.size * 0.5
	b.collision_layer = 1
	b.collision_mask = 0
	var cs := CollisionShape2D.new()
	var shape := RectangleShape2D.new()
	shape.size = rect.size
	cs.shape = shape
	b.add_child(cs)
	add_child(b)
	return b


# ---------------------------------------------------------------- 房间状态（D6）
## 家具 + 环境光；状态变化直接增量刷新，不重建整间房
func _apply_room_state() -> void:
	_ensure_env_light()
	refresh_ambient()
	refresh_furniture()
	if not RoomStateManager.room_state_changed.is_connected(_on_room_state_changed):
		RoomStateManager.room_state_changed.connect(_on_room_state_changed)
	if not TimeManager.minute_advanced.is_connected(_on_minute_advanced):
		TimeManager.minute_advanced.connect(_on_minute_advanced)
	# v1.54.0：验收机位会直接改时间（apply_preview），时钟刷新时也重算商人在不在
	if not TimeManager.clock_changed.is_connected(refresh_merchant):
		TimeManager.clock_changed.connect(refresh_merchant)
	# D7：日程变化（NPC 进/出这间房）时只重建 NPC 层
	if not NpcManager.npc_state_changed.is_connected(_on_npc_state_changed):
		NpcManager.npc_state_changed.connect(_on_npc_state_changed)
	# D11：换季 / 变天 / 开关灯 → 只刷新光效与装饰染色；扩建 → 整间重建
	if not InteriorEnvironment.environment_changed.is_connected(_on_environment_changed):
		InteriorEnvironment.environment_changed.connect(_on_environment_changed)
	if not InteriorEnvironment.layout_changed.is_connected(_on_layout_changed):
		InteriorEnvironment.layout_changed.connect(_on_layout_changed)


func _on_room_state_changed(room_id: String) -> void:
	if room_id != building_id:
		return
	refresh_furniture()
	refresh_ambient()
	# D6 家具变动会让「哪些格子可站」变化，宠物的候选格缓存要跟着失效
	PetManager.clear_cell_cache()
	refresh_pets()


func _on_minute_advanced(total: int) -> void:
	refresh_ambient()
	# v1.54.0：营业时段开始/结束，或过了零点这单换了，商人自然进出店
	if building_id == "tavern" and total % 5 == 0:
		refresh_merchant()
	# D9：宠物位置每半小时抽样刷新一次，不逐帧跑逻辑
	if total % 30 == 0 and building_id != "":
		refresh_pets()


func _ensure_env_light() -> void:
	if _env_light != null and is_instance_valid(_env_light):
		return
	_env_light = CanvasModulate.new()
	_env_light.name = "EnvLight"
	_env_light.color = Color(1, 1, 1)
	add_child(_env_light)


func refresh_ambient() -> void:
	_ensure_env_light()
	_env_light.color = InteriorEnvironment.ambient(building_id)
	# 窗景：天气与季节都只作用在窗户上，不复制室外天气节点
	for it in _theme_nodes:
		var d: Dictionary = it
		if String(d.get("kind", "")) != "window":
			continue
		var n = d.get("node")
		if is_instance_valid(n):
			(n as CanvasItem).modulate = InteriorEnvironment.window_tint()


## D11：季节主题染色（地毯 / 床品 / 窗帘 / 窗）；只改视觉，不动任何数值
func refresh_theme() -> void:
	for it in _theme_nodes:
		var d: Dictionary = it
		var n = d.get("node")
		if not is_instance_valid(n):
			continue
		var kind := String(d.get("kind", ""))
		var tint := InteriorEnvironment.window_tint() if kind == "window" else InteriorEnvironment.prop_tint(kind)
		(n as CanvasItem).modulate = tint


func _theme_kind(prop_name: String) -> String:
	if prop_name.contains("window"):
		return "window"
	if prop_name.contains("curtain"):
		return "curtain"
	if prop_name.contains("rug"):
		return "rug"
	if prop_name.contains("bed"):
		return "bed"
	return ""


func _on_environment_changed(room_id: String) -> void:
	if building_id == "" or (room_id != "" and room_id != building_id):
		return
	refresh_ambient()
	refresh_theme()


## D11：扩建完成时如果人正站在农舍里，就地重建布局，并把玩家放回新的门内一格
## v1.52.0：店里添了陈设 → 当场重建这间房，玩家还站在原地
func _on_tavern_changed() -> void:
	if building_id != "tavern":
		return
	_on_layout_changed("tavern")


## v1.53.0：这一间房添了陈设 → 当场重建，玩家还站在原地
func _on_furniture_changed(room_id: String) -> void:
	if building_id == "" or room_id != building_id:
		return
	_on_layout_changed(building_id)


func _on_layout_changed(room_id: String) -> void:
	if building_id == "" or room_id != building_id:
		return
	var p := GameManager.player
	var detached := false
	if p != null and is_instance_valid(p) and p.get_parent() != null:
		p.get_parent().remove_child(p)
		detached = true
	if not build(building_id):
		return
	if detached and p != null and is_instance_valid(p):
		entities.add_child(p)
		p.position = spawn_position()
	GameManager.camera_refresh_requested.emit()


func refresh_furniture() -> void:
	_ensure_entities()
	for n in _furniture_nodes:
		if is_instance_valid(n):
			n.queue_free()
	_furniture_nodes.clear()
	var kept: Array = []
	for it in _interactables:
		if String((it as Dictionary).get("action_type", "")) != "furniture":
			kept.append(it)
	_interactables = kept
	for f in RoomStateManager.furniture_in(building_id):
		var item: Dictionary = f
		var cell_arr: Array = item.get("cell", [0, 0])
		var cell := Vector2i(int(cell_arr[0]), int(cell_arr[1]))
		var item_id := String(item.get("item", ""))
		var rot := int(item.get("rot", 0))
		var sz := RoomStateManager.furniture_size(item_id, rot)
		var sprite_name := String(RoomStateManager.furniture_def(item_id).get("sprite", ""))
		# 宽件按占地中心摆：床占两格，图是 64×32 的整张，居中到两格接缝上才对得齐
		var pos := Vector2((cell.x + sz.x * 0.5) * T, (cell.y + sz.y * 0.5) * T)
		var spr := _spawn_sprite_in(entities, sprite_name, pos)
		if spr == null:
			# 存档里可能有当前版本已不认识的家具（旧档/删掉的物件）：
			# 给一张木箱占位图，保证「看得见、能搬走」，而不是隐形挡路
			spr = _spawn_sprite_in(entities, "box_wood", pos)
			push_warning("[interior] 家具 %s 没有贴图 %s，用木箱占位" % [item_id, sprite_name])
		if spr != null:
			# 竖放：贴图整体转 90°，人看到的是"床靠墙立着"，撞体积也跟着变
			if rot % 2 == 1 and sz.x != sz.y:
				spr.rotation = PI * 0.5
			_furniture_nodes.append(spr)
			# 占格碰撞：宽件用一块矩形挡住，玩家才穿不过去
			var half := Vector2(sz.x * T * 0.5, sz.y * T * 0.5)
			var body := _add_rect_body(Rect2(pos - half * 0.84, half * 1.68))
			if body != null:
				_furniture_nodes.append(body)
		_interactables.append({
			"cell": cell,
			"action": "furniture",
			"action_type": "furniture",
			"action_id": RoomStateManager.action_id_for(building_id, cell),
			"name": sprite_name,
			"prompt": "搬走%s" % InventoryManager.item_name(item_id),
			"text": "",
		})


# ---------------------------------------------------------------- NPC（D7）
func _on_npc_state_changed(_npc_id: String) -> void:
	if building_id != "" and entities != null:
		refresh_npcs()


## 只按 NpcManager 给出的「当前房间」摆人：在就出现并可对话，不在就完全不出现
## v1.54.0：收货商人——只在这间房、这单非空、且在营业时段时出现；
## 出现时从门口沿走位走进来（约 1.7 秒），走完停在自己的格子上等你说活
func refresh_merchant() -> void:
	# 时钟每次刷新都会喊到这里：状态没变就别重建，否则入场动画会被反复打断
	var want := building_id == "tavern" and TavernManager != null \
		and TavernManager.has_method("merchant_visiting") and TavernManager.merchant_visiting()
	if want and _merchant_here and _merchant_node != null and is_instance_valid(_merchant_node):
		return
	if not want and not _merchant_here:
		return
	if _merchant_node != null and is_instance_valid(_merchant_node):
		_merchant_node.queue_free()
	_merchant_node = null
	if _merchant_tween != null and _merchant_tween.is_valid():
		_merchant_tween.kill()
	_merchant_tween = null
	var kept: Array = []
	for it in _interactables:
		if String((it as Dictionary).get("action_type", "")) != "tavern_merchant":
			kept.append(it)
	_interactables = kept
	_merchant_here = false
	if building_id != "tavern":
		return
	if TavernManager == null or not TavernManager.has_method("merchant_visiting"):
		return
	if not TavernManager.merchant_visiting():
		return
	_ensure_entities()
	var path: Array = TavernManager.merchant_path()
	var start: Vector2i = path[0] if not path.is_empty() else Vector2i(8, 10)
	var spot: Vector2i = TavernManager.merchant_spot()
	var pos := Vector2(start.x * T + T * 0.5, start.y * T + T * 0.5)
	var spr := _spawn_sprite_in(entities, "npc_merchant", pos)
	if spr == null:
		return
	spr.modulate = Color(1, 1, 1, 0)
	_merchant_node = spr
	_merchant_here = true
	_merchant_spawns += 1
	_merchant_tween = create_tween()
	_merchant_tween.tween_property(spr, "modulate:a", 1.0, 0.25)
	for i in range(1, path.size()):
		var c: Vector2i = path[i]
		var p := Vector2(c.x * T + T * 0.5, c.y * T + T * 0.5)
		_merchant_tween.tween_property(spr, "position", p, 0.45)
	_interactables.append({
		"cell": spot,
		"action": "tavern_merchant",
		"action_type": "tavern_merchant",
		"action_id": "tavern_merchant",
		"npc": "",
		"facility": "",
		"name": "npc_merchant",
		"prompt": "和收货的商人说话",
		"text": "",
	})


## 商人此刻在不在店里（测试 / 冒烟用）
## 调试：商人在哪、多大、画不画得出来
func merchant_debug() -> Dictionary:
	if _merchant_node == null or not is_instance_valid(_merchant_node):
		return {"here": false}
	var spr := _merchant_node as Sprite2D
	var out := {"here": _merchant_here, "spawns": _merchant_spawns, "now": Time.get_ticks_msec(), "tween": _merchant_tween != null and _merchant_tween.is_running(), "pos": spr.position,
		"screen": spr.get_global_transform_with_canvas().origin, "alpha": spr.modulate.a,
		"visible": spr.visible, "frame": spr.region_rect}
	if spr.texture != null:
		out["tex"] = spr.texture.get_size()
	return out


func merchant_present() -> bool:
	return _merchant_here and _merchant_node != null and is_instance_valid(_merchant_node)


func refresh_npcs() -> void:
	_ensure_entities()
	for n in _npc_nodes:
		if is_instance_valid(n):
			n.queue_free()
	_npc_nodes.clear()
	var kept: Array = []
	for it in _interactables:
		if String((it as Dictionary).get("action_type", "")) != "dialogue_npc":
			kept.append(it)
	_interactables = kept
	for npc_id in NpcManager.present_in(building_id):
		var id := String(npc_id)
		var spot := NpcManager.spot_in(id, building_id)
		if spot.x < 0:
			continue
		var pos := Vector2(spot.x * T + T * 0.5, spot.y * T + T * 0.5)
		var spr := _spawn_sprite_in(entities, NpcManager.sprite_of(id), pos)
		if spr != null:
			_npc_nodes.append(spr)
		var body := _add_circle_body(pos + Vector2(0, 6), 10.0)
		if body != null:
			_npc_nodes.append(body)
		_interactables.append({
			"cell": spot,
			"action": "dialogue",
			"action_type": "dialogue_npc",
			"action_id": "%s_talk" % id,
			"npc": id,
			"facility": "",
			"name": NpcManager.sprite_of(id),
			"prompt": "和%s说话" % NpcManager.display_name(id),
			"text": "",
		})


# ---------------------------------------------------------------- 宠物（D9）
func _on_pet_state_changed(_pet_id: String) -> void:
	if building_id != "" and entities != null:
		refresh_pets()


## 只摆「住在这一间房」的宠物；它们不生成碰撞体，不会挡路、卡位或堵门
func refresh_pets() -> void:
	_ensure_entities()
	for n in _pet_nodes:
		if is_instance_valid(n):
			n.queue_free()
	_pet_nodes.clear()
	var kept: Array = []
	for it in _interactables:
		if String((it as Dictionary).get("action_type", "")) != "pet":
			kept.append(it)
	_interactables = kept
	if building_id == "":
		return
	if not PetManager.pet_state_changed.is_connected(_on_pet_state_changed):
		PetManager.pet_state_changed.connect(_on_pet_state_changed)
	if PetManager.has_method("clear_cell_cache"):
		PetManager.clear_cell_cache()
	for pid in PetManager.present_in(building_id):
		var id := String(pid)
		var spot := PetManager.spot_in(id, building_id)
		if spot.x < 0:
			continue
		var pos := Vector2(spot.x * T + T * 0.5, spot.y * T + T * 0.5)
		var spr := _spawn_sprite_in(entities, PetManager.sprite_of(id), pos)
		if spr != null:
			_pet_nodes.append(spr)
		_interactables.append({
			"cell": spot,
			"action": "pet",
			"action_type": "pet",
			"action_id": PetManager.action_id_of(id),
			"pet": id,
			"facility": "",
			"name": PetManager.sprite_of(id),
			"prompt": "看看%s" % PetManager.display_name(id),
			"text": "",
		})


# ---------------------------------------------------------------- 交互
## 交互类型白名单：action_type 只负责指向业务，业务规则集中在 InteractionRouter
const KNOWN_ACTION_TYPES := [
	"say", "container", "sleep", "wardrobe", "fireplace", "knowledge", "music",
	"journal", "kitchen", "pet", "dialogue", "ledger", "grain_storage",
	"deed_archive", "shop", "seed_bin", "fertilizer_catalog", "market_board",
	"variety_showcase", "furniture", "exit",
]


func known_action_types() -> Array:
	var merged: Array = []
	for t in InteractionRouter.known_types():
		merged.append(String(t))
	for t in KNOWN_ACTION_TYPES:
		if not merged.has(t):
			merged.append(t)
	return merged


## 当前房间全部交互点（测试与调试用）
func interactables() -> Array:
	return _interactables.duplicate()


func get_nearest_interactable(pos: Vector2, max_dist: float = 60.0) -> Dictionary:
	var best: Dictionary = {}
	var best_d := max_dist
	for it in _interactables:
		var cell: Vector2i = it["cell"]
		var c := Vector2(cell.x * T + T * 0.5, cell.y * T + T * 0.5)
		var d := c.distance_to(pos)
		if d <= best_d:
			best_d = d
			best = it
	return best


func _emit_exit() -> void:
	# 走出门口的那一帧只允许离开一次，防止长按/连续触发刷出多次切场景
	var now := Time.get_ticks_msec()
	if now - _exit_ms < 600:
		return
	_exit_ms = now
	exit_requested.emit()


func _on_exit_zone_entered(body: Node) -> void:
	if body == null or not (body is CharacterBody2D):
		return
	if body != GameManager.player:
		return
	_emit_exit()


## 兼容旧调用：只给 action_type 时，路由按当前房间找第一个同类型目标
func activate(action: String, text: String = "", facility_id: String = "") -> bool:
	var res := activate_target({"action_type": action, "text": text, "facility": facility_id})
	return bool(res.get("ok", false))


## D5 统一入口：本场景只把交互点交上去，条件校验与业务分发都在 InteractionRouter
# ---------------- 装修模式（KX-1b）----------------
## 手机上没法拖拽，所以做成"格子光标"：玩家站哪格，预览就落在哪格，
## 交互键放置、R 旋转、Esc 退出。规则判定全部交给 RoomStateManager，
## 这里只负责预览上色和喂参数，避免两套校验各说各话。

var decorate_mode: bool = false
var decorate_item: String = ""
var decorate_rot: int = 0
var decorate_cursor: Vector2i = Vector2i.ZERO
var _decorate_layer: Node2D = null
var _decorate_cells: Array = []   # 预览方块（每个占格一个 ColorRect）
var _decorate_ghost: Sprite2D = null
var _decorate_ok: bool = false


func enter_decorate(item_id: String) -> Dictionary:
	if item_id == "" or not RoomStateManager.is_furniture(item_id):
		return {"ok": false, "message": "这件东西不能摆进屋里"}
	decorate_mode = true
	decorate_item = item_id
	decorate_rot = 0
	_build_decorate_layer()
	update_decorate_cursor()
	_sync_player_prompt()
	return {"ok": true, "message": "装修模式：走动选位置，A 放置，R 旋转"}


func exit_decorate() -> void:
	decorate_mode = false
	decorate_item = ""
	decorate_rot = 0
	if _decorate_layer != null and is_instance_valid(_decorate_layer):
		_decorate_layer.queue_free()
	_decorate_layer = null
	_decorate_cells.clear()
	_decorate_ghost = null
	_sync_player_prompt()


## 进/出装修后立刻让提示条换字：玩家脚本平时只在物理帧刷提示，
## 点完按钮要等下一帧才变，手机上像没反应，headless 下还会慢半拍。
func _sync_player_prompt() -> void:
	var p: Node = GameManager.player
	if p != null and is_instance_valid(p) and p.has_method("refresh_prompt_now"):
		p.call("refresh_prompt_now")


func rotate_decorate() -> Dictionary:
	if not decorate_mode:
		return {"ok": false, "message": "现在不在装修模式"}
	var sz := RoomStateManager.furniture_size(decorate_item, decorate_rot)
	var flipped := RoomStateManager.furniture_size(decorate_item, (decorate_rot + 1) % 2)
	if sz == flipped:
		return {"ok": false, "message": "这件是方的，转不转都一样"}
	decorate_rot = (decorate_rot + 1) % 2
	update_decorate_cursor()
	return {"ok": true, "message": "转好了（%d×%d）" % [flipped.x, flipped.y]}


## 玩家每帧报告位置，预览跟着走；越界/门口/挤占由校验层决定颜色
func update_decorate_cursor() -> void:
	if not decorate_mode or _decorate_layer == null:
		return
	var p: Node2D = GameManager.player
	var cell := Vector2i.ZERO
	if p != null and is_instance_valid(p):
		var local := to_local(p.global_position) if p.is_inside_tree() else p.position
		cell = Vector2i(int(floor(local.x / T)), int(floor(local.y / T)))
	elif not _interactables.is_empty():
		cell = _interactables[0].get("cell", Vector2i.ZERO)
	decorate_cursor = cell
	var sz := RoomStateManager.furniture_size(decorate_item, decorate_rot)
	var chk := InteractionRouter.can_place_furniture(building_id, cell, decorate_item, decorate_rot)
	_decorate_ok = bool(chk.get("ok", false))
	_sync_decorate_visual(cell, sz)
	for i in range(_decorate_cells.size()):
		var r: ColorRect = _decorate_cells[i]
		r.color = Color(0.35, 0.85, 0.45, 0.45) if _decorate_ok else Color(0.9, 0.3, 0.3, 0.45)
	if _decorate_ghost != null and is_instance_valid(_decorate_ghost):
		_decorate_ghost.modulate = Color(1, 1, 1, 0.65) if _decorate_ok else Color(1, 0.5, 0.5, 0.4)


func _build_decorate_layer() -> void:
	if _decorate_layer != null and is_instance_valid(_decorate_layer):
		_decorate_layer.queue_free()
	_decorate_cells.clear()
	_decorate_ghost = null
	_decorate_layer = Node2D.new()
	_decorate_layer.name = "DecoratePreview"
	_decorate_layer.z_index = 200
	add_child(_decorate_layer)
	var sz := RoomStateManager.furniture_size(decorate_item, decorate_rot)
	for dy in range(sz.y):
		for dx in range(sz.x):
			var r := ColorRect.new()
			r.size = Vector2(T, T)
			r.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_decorate_layer.add_child(r)
			_decorate_cells.append(r)
	var sprite_name := String(RoomStateManager.furniture_def(decorate_item).get("sprite", ""))
	if _rects.has(sprite_name):
		var g := Sprite2D.new()
		g.texture = _atlas
		g.region_enabled = true
		g.region_rect = _region(sprite_name)
		g.modulate = Color(1, 1, 1, 0.65)
		if decorate_rot % 2 == 1 and sz.x != sz.y:
			g.rotation = PI * 0.5
		_decorate_layer.add_child(g)
		_decorate_ghost = g


func _sync_decorate_visual(cell: Vector2i, sz: Vector2i) -> void:
	var i := 0
	for dy in range(sz.y):
		for dx in range(sz.x):
			if i >= _decorate_cells.size():
				break
			var r: ColorRect = _decorate_cells[i]
			r.position = Vector2((cell.x + dx) * T, (cell.y + dy) * T)
			i += 1
	if _decorate_ghost != null and is_instance_valid(_decorate_ghost):
		_decorate_ghost.position = Vector2((cell.x + sz.x * 0.5) * T, (cell.y + sz.y * 0.5) * T)


## 落子：成功就留在装修模式继续摆，失败把原因原样抛给 HUD
func decorate_confirm() -> Dictionary:
	if not decorate_mode:
		return {"ok": false, "message": "现在不在装修模式"}
	var res := RoomStateManager.place_furniture(building_id, decorate_cursor, decorate_item, decorate_rot)
	if bool(res.get("ok", false)):
		var left := InventoryManager.get_count(decorate_item)
		refresh_furniture()
		update_decorate_cursor()
		if left <= 0:
			exit_decorate()
			return {"ok": true, "message": "%s 摆好了，背包里这件用完了，已退出装修" % String(res.get("message", ""))}
		return {"ok": true, "message": "%s（还剩 %d 件，接着摆）" % [String(res.get("message", "")), left]}
	return res


func activate_target(target: Dictionary) -> Dictionary:
	return InteractionRouter.request_by(target, {
		"room": building_id,
		"text": String(target.get("text", "")),
		"facility": String(target.get("facility", "")),
		"on_exit": Callable(self, "_emit_exit"),
	})
