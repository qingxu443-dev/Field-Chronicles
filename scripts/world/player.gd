extends CharacterBody2D
## 玩家角色：移动、工具使用、交互。所有输入都走 InputManager

const SPEED := 132.0
const TOOL_USE_DISTANCE := 2.7 * 32.0
## 触屏点按的瞄准有效期：点完地皮 3 秒内按"用"仍然动那一格
const AIM_HOLD_MS := 3000
const FRAME_SEQ := [0, 1, 0, 3]

var facing: int = 0        # 0 下 1 左 2 右 3 上
var walk_time: float = 0.0
var sprite: Sprite2D
## v1.29.0：可混搭套装图层；每层都是一张 4×4 帧的 Sprite2D，叠在底模上
var layer_sprites: Array = []
var camera: Camera2D
var selected_tool: int = 0
var selected_seed: String = ""
## 当前选中的肥料物品 ID（与种子互斥；由工具栏肥料槽设置）
var selected_fertilizer: String = ""
var use_cooldown: float = 0.0
var _last_region_cell := Vector2i(-9999, -9999)
## 果园告示牌自动弹窗的"已进入"状态，离开范围后复位
var _orchard_sign_near := false
var _was_moving := false
var _step_timer := 0.0
## 触屏点按瞄准：点哪块地就结算哪块；3 秒内再按"用"仍沿用这次瞄准
var _aim_cell := Vector2i(-1, -1)
var _aim_valid := false
var _aim_ms := 0
## P6：手动水泵必须“按住 E 才转”。这里保存本次按住的实例，松开、离开
## 交互范围、打开 UI 或读档时都必须停止，不能留下无限运行的水泵。
var _pump_hold_id: String = ""
var _pump_probe_cell: Vector2i = Vector2i(-9999, -9999)


func _ready() -> void:
	_build_nodes()
	GameManager.player = self
	# D6：外观跟着衣柜状态走（染色而不是新增贴图，保持美术统一）
	if not RoomStateManager.outfit_changed.is_connected(_on_outfit_changed):
		RoomStateManager.outfit_changed.connect(_on_outfit_changed)
	refresh_outfit()
	InputManager.action_pressed.connect(_on_action)
	if not InputManager.action_released.is_connected(_on_action_released):
		InputManager.action_released.connect(_on_action_released)


func _on_outfit_changed(_outfit_id: String) -> void:
	refresh_outfit()


const BASE_SPRITE := "res://art/player.png"


func refresh_outfit() -> void:
	if sprite == null:
		return
	# 有专属贴图就换贴图（声望套装），没有就退回默认工装贴图 + 染色
	var path := RoomStateManager.outfit_sprite()
	if path != "" and ResourceLoader.exists(path):
		if sprite.texture == null or String(sprite.texture.resource_path) != path:
			var tex := load(path) as Texture2D
			if tex != null:
				sprite.texture = tex
				sprite.hframes = 4
				sprite.vframes = 4
	else:
		if sprite.texture == null or String(sprite.texture.resource_path) != BASE_SPRITE:
			var base := load(BASE_SPRITE) as Texture2D
			if base != null:
				sprite.texture = base
				sprite.hframes = 4
				sprite.vframes = 4
	sprite.modulate = RoomStateManager.outfit_tint()
	_sync_layer_sprites()


## 把当前混搭图层的贴图、显隐和帧号同步到叠加 sprite 上；整装模式全部隐藏
func _sync_layer_sprites() -> void:
	var paths: Array = RoomStateManager.outfit_layer_paths()
	for i in layer_sprites.size():
		var ls: Sprite2D = layer_sprites[i]
		if i >= paths.size():
			ls.visible = false
			ls.texture = null
			continue
		var p := String(paths[i])
		if ls.texture == null or String(ls.texture.resource_path) != p:
			var tex := load(p) as Texture2D
			if tex == null:
				ls.visible = false
				continue
			ls.texture = tex
		ls.hframes = 4
		ls.vframes = 4
		ls.position = Vector2(0, -16)
		ls.modulate = Color(1, 1, 1)
		ls.frame = sprite.frame
		ls.flip_h = false
		ls.visible = true


func _build_nodes() -> void:
	collision_layer = 2
	collision_mask = 1
	var shape := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(16, 10)
	shape.shape = rect
	shape.position = Vector2(0, -5)
	add_child(shape)

	sprite = Sprite2D.new()
	sprite.texture = load("res://art/player.png")
	sprite.hframes = 4
	sprite.vframes = 4
	sprite.frame = 0
	sprite.position = Vector2(0, -16)
	add_child(sprite)

	# 5 个图层槽位（顺序与 RoomStateManager.LAYER_DRAW_ORDER 一致），默认隐藏
	for _i in RoomStateManager.LAYER_DRAW_ORDER.size():
		var ls := Sprite2D.new()
		ls.position = Vector2(0, -16)
		ls.hframes = 4
		ls.vframes = 4
		ls.frame = 0
		ls.visible = false
		add_child(ls)
		layer_sprites.append(ls)

	camera = Camera2D.new()
	camera.zoom = Vector2(1.6, 1.6)
	camera.position_smoothing_enabled = true
	camera.position_smoothing_speed = 8.0
	WorldManager.apply_camera_limits(camera)
	add_child(camera)


## 装备加成：皮靴提移速、皮手套缩动作冷却。没有穿就返回 1.0。
func _speed_multiplier() -> float:
	return EquipmentManager.speed_multiplier() if is_instance_valid(EquipmentManager) else 1.0


func _cooldown_multiplier() -> float:
	return EquipmentManager.cooldown_multiplier() if is_instance_valid(EquipmentManager) else 1.0


func _physics_process(delta: float) -> void:
	use_cooldown = maxf(0.0, use_cooldown - delta)
	_tick_aim()
	_tick_pump_hold()
	if not GameManager.can_player_act():
		velocity = Vector2.ZERO
		_animate(0.0, false)
		return
	var move := InputManager.get_move_vector()
	if move.length() > 0.1:
		velocity = move.normalized() * SPEED * _speed_multiplier()
		_update_facing(move)
		walk_time += delta
		_was_moving = true
	else:
		velocity = Vector2.ZERO
		walk_time = 0.0
		_was_moving = false
	move_and_slide()
	_tick_footstep(delta, _was_moving)
	_animate(delta, _was_moving)
	var cell_now := WorldManager.world_to_cell(global_position)
	if cell_now != _last_region_cell:
		_last_region_cell = cell_now
		RegionManager.note_position(global_position)
	_update_prompt()
	if _decorate_active():
		GameManager.interior.call("update_decorate_cursor")


func _tick_footstep(delta: float, moving: bool) -> void:
	if not moving:
		_step_timer = 0.0
		return
	_step_timer += delta
	if _step_timer < 0.34:
		return
	_step_timer = 0.0
	AudioManager.play_sfx("sfx.world.footstep_%s" % _surface_id())


func _surface_id() -> String:
	if GameManager.is_inside():
		return "wood"
	if int(TimeManager.season) == 3:
		return "snow"
	return "grass"


func _update_facing(move: Vector2) -> void:
	if absf(move.x) > absf(move.y):
		facing = 2 if move.x > 0 else 1
	else:
		facing = 0 if move.y > 0 else 3


func _animate(_delta: float, moving: bool) -> void:
	var idx := 0
	if moving:
		idx = int(FRAME_SEQ[int(walk_time * 7.0) % 4])
	sprite.frame = facing * 4 + idx
	# 四向 16 帧素材，每行是独立绘制的朝向（下/左/右/上），不能再翻转：
	# 翻一次就把"朝左"变成"朝右"，摇杆向左走会看到人朝右。
	sprite.flip_h = false
	for raw_ls in layer_sprites:
		var ls: Sprite2D = raw_ls
		if not ls.visible:
			continue
		ls.frame = sprite.frame
		ls.flip_h = false


func _facing_offset() -> Vector2i:
	match facing:
		0: return Vector2i(0, 1)
		1: return Vector2i(-1, 0)
		2: return Vector2i(1, 0)
		_: return Vector2i(0, -1)


func _on_action(action: String) -> void:
	if _facility_placement_active() and action in ["use_tool", "interact"]:
		return
	# 装修模式优先吃掉动作：站在格子旁按 A 就是"摆在这"，R 转向，Esc 退出
	if _decorate_active():
		match action:
			"interact", "use_tool":
				_decorate_confirm()
				return
			"rotate_facility":
				var rr: Dictionary = GameManager.interior.call("rotate_decorate")
				GameManager.notify(String(rr.get("message", "")))
				return
			"pause_game":
				GameManager.interior.call("exit_decorate")
				GameManager.notify("退出装修模式")
				return
	match action:
		"use_tool":
			_use_tool()
		"interact":
			_interact()


func _on_action_released(action: String) -> void:
	if action == "interact" and _pump_hold_id != "":
		_stop_pump_hold()


func _decorate_active() -> bool:
	if not GameManager.is_inside() or GameManager.interior == null:
		return false
	return bool(GameManager.interior.get("decorate_mode"))


func _decorate_confirm() -> void:
	var res: Dictionary = GameManager.interior.call("decorate_confirm")
	GameManager.notify(String(res.get("message", "摆不下")))
	if GameManager.hud != null and GameManager.hud.has_method("refresh_all"):
		GameManager.hud.call("refresh_all")


func _facility_placement_active() -> bool:
	var node := get_tree().get_first_node_in_group("facility_placement")
	return node != null and bool(node.call("is_active"))


func _tick_pump_hold() -> void:
	if _pump_hold_id == "":
		# 支持“先按住 E 再走进范围”：进入水泵交互圈后自动接管；
		# 但只在跨格时探一次，不在地面每帧遍历建筑节点。
		if not InputManager.is_action_held("interact"):
			_pump_probe_cell = Vector2i(-9999, -9999)
			return
		if not GameManager.can_player_act() or GameManager.is_inside():
			return
		var probe_cell := WorldManager.world_to_cell(global_position)
		if probe_cell == _pump_probe_cell:
			return
		_pump_probe_cell = probe_cell
		var pump := _nearest_water_pump()
		if not pump.is_empty():
			_begin_pump_hold(String(pump.get("instance_id", "")))
		return
	if not InputManager.is_action_held("interact") or not GameManager.can_player_act() \
			or GameManager.is_inside():
		_stop_pump_hold()
		return
	var target := BuildingManager.get_nearest_interactable(global_position)
	if target.is_empty() or String(target.get("instance_id", "")) != _pump_hold_id:
		_stop_pump_hold()


func _begin_pump_hold(instance_id: String) -> void:
	if _pump_hold_id == instance_id:
		return
	_stop_pump_hold()
	var res: Dictionary = WaterNetwork.command_device(instance_id, "set_pump_active", {"active": true})
	if not bool(res.get("ok", false)):
		GameManager.notify(String(res.get("message", "水泵启动失败")))
		return
	_pump_hold_id = instance_id
	if GameManager.hud != null:
		GameManager.hud.call("set_prompt", "水泵运行中，松手停止")


func _stop_pump_hold() -> void:
	if _pump_hold_id == "":
		return
	var iid := _pump_hold_id
	_pump_hold_id = ""
	if is_instance_valid(WaterNetwork):
		WaterNetwork.command_device(iid, "set_pump_active", {"active": false})


func _exit_tree() -> void:
	_stop_pump_hold()


func _target_cell() -> Vector2i:
	var touch := GameManager.touch_mode or DisplayServer.is_touchscreen_available()
	if not touch:
		var mouse_cell := WorldManager.world_to_cell(get_global_mouse_position())
		if WorldManager.cell_to_world(mouse_cell).distance_to(global_position) <= TOOL_USE_DISTANCE:
			return mouse_cell
	elif _aim_valid:
		# 触屏点按过某格：只要还在够得到的距离内，结算这一格而不是面前那格
		if Time.get_ticks_msec() - _aim_ms <= AIM_HOLD_MS \
				and WorldManager.cell_to_world(_aim_cell).distance_to(global_position) <= TOOL_USE_DISTANCE:
			return _aim_cell
		_aim_valid = false
		queue_redraw()
	return WorldManager.world_to_cell(global_position) + _facing_offset()


## 触屏：点哪里就瞄哪里。由 InputManager 在触摸按下时调用，保证"瞄准"先于"用工具"生效。
func aim_at_mouse() -> bool:
	return aim_at_screen_pos(get_viewport().get_mouse_position())


## v1.33.0：原生触屏点按松手时才结算，必须用触点屏幕坐标换算世界格，
## 不能读鼠标位置（模拟鼠标的坐标在部分机型上滞后一帧）。
func aim_at_screen_pos(screen_pos: Vector2) -> bool:
	if GameManager.is_inside():
		return false
	var world_pos: Vector2 = get_viewport().get_canvas_transform().affine_inverse() * screen_pos
	var cell := WorldManager.world_to_cell(world_pos)
	if WorldManager.cell_to_world(cell).distance_to(global_position) <= TOOL_USE_DISTANCE:
		_set_aim(cell)
		return true
	_notice_out_of_reach()
	return false


func _tick_aim() -> void:
	if not _aim_valid:
		return
	if Time.get_ticks_msec() - _aim_ms > AIM_HOLD_MS:
		_aim_valid = false
		queue_redraw()
		return
	# 玩家走动时画框要跟着重算（局部坐标随节点移动会错位）
	queue_redraw()


## 触屏没有鼠标指针，光"点哪结算哪"还不够——得让玩家看见自己点的是哪一格。
func _draw() -> void:
	if not _aim_valid:
		return
	if not (GameManager.touch_mode or DisplayServer.is_touchscreen_available()):
		return
	var c := WorldManager.cell_to_world(_aim_cell) - global_position
	var r := Rect2(c - Vector2(14, 14), Vector2(28, 28))
	draw_rect(r, Color(1.0, 0.95, 0.62, 0.16), true)          # 底：一层淡黄，压住土壤底色
	draw_rect(r, Color(1.0, 0.95, 0.62, 0.95), false, 2.5)    # 框：2.5 px 米黄描边


func _set_aim(cell: Vector2i) -> void:
	_aim_cell = cell
	queue_redraw()
	_aim_valid = true
	_aim_ms = Time.get_ticks_msec()
	var d := cell - WorldManager.world_to_cell(global_position)
	if absi(d.x) > absi(d.y):
		facing = 2 if d.x > 0 else 1
	elif d != Vector2i.ZERO:
		facing = 0 if d.y > 0 else 3


var _out_notice_ms := 0

func _notice_out_of_reach() -> void:
	var now := Time.get_ticks_msec()
	if now - _out_notice_ms < 1200:
		return
	_out_notice_ms = now
	GameManager.notify("太远了，走近一点再用")


func _use_tool() -> void:
	if not GameManager.can_player_act() or use_cooldown > 0.0:
		return
	# 精力见底就挥不动了：给一句明确提示，别让玩家按半天没反应还以为卡了
	if VitalityManager.is_exhausted():
		GameManager.notify("一点力气都没有了——回去睡一觉，或者吃点东西")
		return
	use_cooldown = 0.22 * _cooldown_multiplier()
	var cell := _target_cell()
	var tool_id := ToolStateService.tool_id_for_index(selected_tool)
	match tool_id:
		"tool_hoe":
			_tool_hoe(cell)
		"tool_watering_can":
			_tool_water(cell)
		"tool_sickle":
			_tool_sickle(cell)
		"tool_seed_bag":
			_tool_seed(cell)
		_:
			GameManager.notify("当前工具不可用")


## 耐久/资源预检。失败只给提示，不改世界也不扣成本。
func _tool_ready(tool_id: String) -> bool:
	if tool_id == "":
		return false
	var r := ToolStateService.can_use(tool_id)
	if not bool(r.get("ok", false)):
		GameManager.notify(String(r.get("text", "当前工具不可用")))
		return false
	return true


func _after_success(tool_id: String) -> void:
	# 每次真正干成一件事扣 1 点精力（挥空不扣，避免乱按掉体力）
	VitalityManager.spend(1.0)
	var spent := ToolStateService.apply_success(tool_id)
	if int(spent.get("durability", 0)) > 0 and ToolStateService.is_broken(tool_id):
		GameManager.notify("%s用坏了，去工坊修一下" % ToolStateService.display_name(tool_id))
	GameManager.hud.call("refresh_toolbar")


func _tool_hoe(cell: Vector2i) -> void:
	if not _tool_ready("tool_hoe"):
		return
	if not SoilManager.is_farmland(cell):
		GameManager.notify("这里不是可开垦的农田")
		return
	var c := SoilManager.get_cell(cell)
	if c == null:
		return
	if c.tilled:
		GameManager.notify("这块地已经开垦过了")
		return
	if c.crop_id != "":
		return
	SoilManager.till(cell)
	_after_success("tool_hoe")
	GameManager.notify("开垦了一块%s" % SoilManager.get_soil_def(c).get("name", "土地"))


func _tool_water(cell: Vector2i) -> void:
	if not _tool_ready("tool_watering_can"):
		return
	var c := SoilManager.get_cell(cell)
	if c == null or not c.tilled:
		GameManager.notify("只能给开垦过的田垄浇水")
		return
	if SoilManager.water(cell):
		_after_success("tool_watering_can")
		GameManager.notify("浇水完成，土壤湿度 %d%%（水壶 %d/%d）" % [
			int(c.moisture * 100.0),
			ToolStateService.resource_current("tool_watering_can"),
			ToolStateService.resource_max("tool_watering_can")])
	else:
		GameManager.notify("水分已经足够了")


func _tool_sickle(cell: Vector2i) -> void:
	if not _tool_ready("tool_sickle"):
		return
	var c := SoilManager.get_cell(cell)
	if c == null or c.crop_id == "":
		GameManager.notify("这里没有可以收割的作物")
		return
	if not CropManager.is_mature(c):
		var def := CropManager.get_def(c.crop_id)
		GameManager.notify("%s还处在「%s」阶段" % [def.get("name", c.crop_id), CropManager.stage_name(c.growth, def)])
		return
	# 先记住作物 id：CropManager.harvest() 里会 clear_crop 把同一个 SoilCell 的 crop_id 清空
	var crop_id := c.crop_id
	var def := CropManager.get_def(crop_id)
	# 背包放不下就不收割：作物保持成熟、镰刀不扣耐久，绝不产生隐形掉落
	var bag = InventoryManager.get_container("bag")
	var y: Array = def.get("yield", [1, 1])
	var produce := CropManager.get_produce_item(crop_id)
	if bag != null and not bag.can_accept(produce, "produce", int(y[int(y.size()) - 1])):
		GameManager.notify("背包空间不足，先清理一下再来收割")
		return
	var result := CropManager.harvest(c)
	if result.is_empty():
		return
	var created := TimeManager.get_world_minutes_total()
	var added := InventoryManager.add_batch_to("bag", String(result["item"]), int(result["amount"]),
		created, "harvest", String(result.get("quality", "common")), false, float(result.get("keeping", 1.0)))
	if added > 0:
		BreedingManager.register_variety_harvest(crop_id, String(result.get("variety_id", "")))
		# D23：档案统计 / 首次历程 / 声望（只有真的进包了才记）
		ProfileProgress.crop_harvested(crop_id, added)
	KitchenManager.note_harvest(crop_id, added)
	# D8：真实收获 → 日记 + 图鉴（只有真的收进背包了才记）
	if added > 0:
		JournalManager.note_harvested(crop_id, added)
		_after_success("tool_sickle")
	GameManager.notify("收获 %s x%d" % [def.get("name", c.crop_id), added])
	# 精钢镰刀：一挥顺带割倒四邻里同类且已成熟的一格（只多一格，不连锁、不额外扣耐久）
	if ToolStateService.tier("tool_sickle") >= 1:
		_sickle_sweep(cell, crop_id)


## 精钢镰刀的横扫：只收四邻里第一格同类成熟作物
func _sickle_sweep(from_cell: Vector2i, crop_id: String) -> void:
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var nc: Vector2i = from_cell + (d as Vector2i)
		var c2 := SoilManager.get_cell(nc)
		if c2 == null or c2.crop_id != crop_id or not CropManager.is_mature(c2):
			continue
		var def2 := CropManager.get_def(crop_id)
		var produce2 := CropManager.get_produce_item(crop_id)
		var y2: Array = def2.get("yield", [1, 1])
		var bag2 = InventoryManager.get_container("bag")
		if bag2 != null and not bag2.can_accept(produce2, "produce", int(y2[int(y2.size()) - 1])):
			return
		var r2 := CropManager.harvest(c2)
		if r2.is_empty():
			return
		var added2 := InventoryManager.add_batch_to("bag", String(r2["item"]), int(r2["amount"]),
			TimeManager.get_world_minutes_total(), "harvest", String(r2.get("quality", "common")), false, float(r2.get("keeping", 1.0)))
		if added2 > 0:
			ProfileProgress.crop_harvested(crop_id, added2)
			GameManager.notify("钢刃带倒旁边一格：%s x%d" % [def2.get("name", crop_id), added2])
		return


func _tool_seed(cell: Vector2i) -> void:
	if selected_fertilizer != "":
		_tool_fertilize(cell)
		return
	var c := SoilManager.get_cell(cell)
	if c == null or not c.tilled:
		GameManager.notify("需要先用锄头开垦土地")
		return
	if c.crop_id != "":
		GameManager.notify("这块地上已经有作物了")
		return
	var crop_id := selected_seed
	if crop_id == "":
		crop_id = _first_seed_in_bag()
		# 兼容老习惯：种子袋未指定种子时沿用背包第一种，但补上明确的选中状态，便于 UI 高亮
		if crop_id != "":
			selected_seed = crop_id
			var sid := HotbarService.seed_of_crop(crop_id)
			if sid != "" and HotbarService.has_seed(sid):
				HotbarService.select("seed", sid)
	if crop_id == "":
		GameManager.notify("背包里没有种子，去商店买一些吧")
		return
	if not CropManager.can_plant_season(crop_id, cell):
		var def0 := CropManager.get_def(crop_id)
		GameManager.notify("%s不适合在%s季种植" % [def0.get("name", crop_id), TimeManager.get_season_name()])
		return
	var seed_item := CropManager.get_seed_item(crop_id)
	if not InventoryManager.has_item(seed_item, 1):
		GameManager.notify("种子不足")
		selected_seed = ""
		return
	InventoryManager.remove_item(seed_item, 1)
	SoilManager.set_crop(cell, crop_id, TimeManager.day_index)
	# D8：真实播种 → 日记；在这块地上动过土，就算认识了这层土壤
	JournalManager.note_planted(crop_id)
	ProfileProgress.crop_planted(crop_id)
	var planted := SoilManager.get_cell(cell)
	if planted != null:
		CodexManager.discover("soil", String(planted.soil_type), "耕作")
	AudioManager.play_sfx("sfx.farming.plant")
	var def := CropManager.get_def(crop_id)
	var extra := ""
	var miss := SoilManager.missing_nutrient(planted, def)
	if miss != "":
		extra = " · 土壤缺%s，这一茬会变慢" % SoilManager.nutrient_name(miss)
	# P4h：缺素之外再报一句酸碱/有机质——玩家看不出土"为什么"缺素
	var advice := SoilManager.soil_advice(planted)
	if advice != "":
		extra += " · " + advice
	GameManager.notify("播下了%s%s" % [def.get("name", crop_id), extra])


## 施肥/改土：只对已开垦的地生效
## 肥料补 N/P/K，石灰/硫磺/草木灰/堆肥另带 ph_delta 与 om_delta，统一走 apply_amendment
func _tool_fertilize(cell: Vector2i) -> void:
	var c := SoilManager.get_cell(cell)
	if c == null or not c.tilled:
		GameManager.notify("只能给开垦过的田垄施肥")
		return
	if selected_fertilizer == "":
		return
	var def := InventoryManager.get_def(selected_fertilizer)
	var nut: Dictionary = def.get("nutrient", {})
	var ph_d := float(def.get("ph_delta", 0.0))
	var om_d := float(def.get("om_delta", 0.0))
	if nut.is_empty() and is_zero_approx(ph_d) and is_zero_approx(om_d):
		GameManager.notify("这袋东西不能当肥料用")
		return
	if not InventoryManager.has_item(selected_fertilizer, 1):
		GameManager.notify("背包里没有%s了" % def.get("name", selected_fertilizer))
		selected_fertilizer = ""
		GameManager.hud.call("refresh_toolbar")
		return
	var res := SoilManager.apply_amendment(cell, def)
	if not bool(res.get("ok", false)):
		GameManager.notify("这块地现在施不了肥")
		return
	InventoryManager.remove_item(selected_fertilizer, 1)
	var line := "%s：氮 %.0f / 磷 %.0f / 钾 %.0f" % [
		def.get("name", selected_fertilizer), float(res.get("n", 0.0)), float(res.get("p", 0.0)), float(res.get("k", 0.0))]
	var extra := SoilManager.amendment_feedback(res)
	if extra != "":
		line += " · " + extra
	GameManager.notify(line)
	# 改土之前一直不知道该看什么，这里顺手把 pH 与有机质读数报一次，玩家才敢继续撒
	var ph_now := SoilManager.ph_label(c)
	GameManager.notify("这块地现在 %s（pH %.2f），有机质 %s" % [ph_now, c.ph, SoilManager.om_label(c)])
	if InventoryManager.get_count(selected_fertilizer) <= 0:
		selected_fertilizer = ""
	GameManager.hud.call("refresh_toolbar")


func _first_seed_in_bag() -> String:
	for entry in InventoryManager.list_bag():
		if String(entry["def"].get("type", "")) == "seed":
			return String(entry["def"].get("crop", ""))
	return ""


## 室外交互目标：农场用 BuildingManager 的玩家资产；村镇用 TownWorld 自己的世界资产。
## 统一成一个入口，避免 player 里出现「if 在村镇...」的分叉判断散落各处。
func _world_target(pos: Vector2) -> Dictionary:
	var w: Node = GameManager.world
	if w != null and is_instance_valid(w) and w.has_method("get_nearest_interactable"):
		var t: Dictionary = w.call("get_nearest_interactable", pos)
		if not t.is_empty():
			return t
	return BuildingManager.get_nearest_interactable(pos)


func _interact() -> void:
	if not GameManager.can_player_act():
		return
	if GameManager.is_inside() and GameManager.interior != null:
		var room_target: Dictionary = GameManager.interior.call("get_nearest_interactable", global_position)
		if room_target.is_empty():
			GameManager.notify("这里没有可以互动的东西")
			return
		GameManager.interior.call("activate_target", room_target)
		return
	# 野外：手里的水壶 + 附近有登记过的水源 → 一次补满（水源由 data/water_sources.json 显式标记）
	if selected_tool == ToolStateService.index_for_tool("tool_watering_can"):
		var src := WaterSourceProvider.nearest_source(global_position)
		if not src.is_empty():
			var c := WaterSourceProvider.can_refill("tool_watering_can", src)
			if bool(c.get("ok", false)):
				var r := WaterSourceProvider.refill("tool_watering_can", src)
				GameManager.notify(String(r.get("text", "")))
				GameManager.hud.call("refresh_toolbar")
				return
	# P6：手动水泵只接受“按住 E”，按下时启动，松手/离开范围停止
	var pump:= _nearest_water_pump()
	if not pump.is_empty():
		_begin_pump_hold(String(pump.get("instance_id", "")))
		return
	# 野外采集：林地蘑菇 / 河岸野莓 / 山坡香草
	var forage := _nearest_forage()
	if not forage.is_empty():
		var fr := ForageManager.pick(String(forage.get("node_id", "")))
		if bool(fr.get("ok", false)):
			var item := String(fr.get("item", ""))
			var n := int(fr.get("n", 1))
			var added := InventoryManager.add_item(item, n)
			AudioManager.play_sfx("sfx.farming.harvest")
			GameManager.notify("%s×%d" % [InventoryManager.item_name(item), added])
		else:
			GameManager.notify(String(fr.get("message", "这里采不了")))
		return
	# 畜牧：靠近鸡/牛先开畜栏，场景里能直接看到它们
	var animal := _nearest_animal()
	if not animal.is_empty():
		GameManager.hud.call("open_panel", "animals")
		GameManager.notify("蹲下来看了看%s" % String(animal.get("name", "它")))
		return
	# 野外树石 vs 建筑门：按距离择近，同距取建筑。
	# 以前是"树石无条件优先"，站在牛棚门口按 E 会先捡到旁边的树，
	# 弹一句"树太大了"，门根本点不开。
	var obj: Dictionary = {}
	if GameManager.world != null and GameManager.world.has_method("nearest_object"):
		obj = GameManager.world.call("nearest_object", global_position)
	var target := _world_target(global_position)
	if not obj.is_empty() and not target.is_empty():
		var bd: float = float(target.get("distance", 9999.0))
		var od: float = float(obj.get("distance", 9999.0))
		if bd <= od:
			obj = {}
		else:
			target = {}
	# 站在自家果园地块上按 E 直接进果园面板：只在"土地总览"里翻进去太深，
	# 玩家走到田里第一反应是按 E，什么也不弹就是半残。
	if obj.is_empty() and target.is_empty():
		var gcell := Vector2i(
			int(floor(global_position.x / float(WorldManager.TILE))),
			int(floor(global_position.y / float(WorldManager.TILE))))
		if OrchardManager.parcel_allows_orchard(gcell):
			GameManager.hud.call("open_panel", "orchard")
			GameManager.notify("走进果园了，可以栽树、采收")
			return
	if not obj.is_empty():
		if bool(obj.get("harvestable", false)):
			var r: Dictionary = GameManager.world.call("harvest_object", obj)
			if bool(r.get("ok", false)):
				var item := String(r.get("item", ""))
				var n := int(r.get("n", 1))
				var added := InventoryManager.add_item(item, n)
				AudioManager.play_sfx("sfx.farming.chop")
				if added < n:
					GameManager.notify("%s×%d，背包只装下 %d 个" % [InventoryManager.item_name(item), n, added])
				else:
					GameManager.notify("%s：%s×%d" % [String(r.get("message", "收走")), InventoryManager.item_name(item), n])
			else:
				GameManager.notify(String(r.get("message", "这个搬不动")))
			return
		GameManager.notify("树太大了，去扩建面板里请人清理工地")
		return
	if not target.is_empty() and String(target.get("interact", "")) == "toggle_valve":
		var iid := String(target.get("instance_id", ""))
		var res := WaterNetwork.command_device(iid, "toggle_valve")
		if bool(res.get("ok", false)):
			GameManager.notify("水阀已%s" % ("打开" if bool(res.get("open", false)) else "关闭"))
		else:
			GameManager.notify(String(res.get("message", "水阀操作失败")))
		return
	if target.is_empty():
		GameManager.notify("附近没有可以互动的东西")
		return
	match String(target.get("interact", "")):
		"enter":
			var room_id := String(target.get("id", ""))
			# M2：进屋前按「地图 + 房间」定商户，映射在 market.json 的 entry 里
			if room_id == "shop":
				MarketManager.enter_shop_for(MapRouter.current_map, room_id)
			GameManager.request_enter(room_id)
		"open_mill", "open_processor":
			GameManager.hud.call("open_processor", String(target.get("instance_id", "")))
		"open_pond":
			PondManager.focus_id = String(target.get("instance_id", ""))
			GameManager.hud.call("open_panel", "pond")
		"open_beehive":
			GameManager.hud.call("open_beehive", String(target.get("instance_id", "")))
		"open_winery":
			GameManager.hud.call("open_winery", String(target.get("instance_id", "")))
		"open_animals":
			GameManager.hud.call("open_panel", "animals")
		"open_orchard":
			GameManager.hud.call("open_panel", "orchard")
			GameManager.notify("果园里能栽苗、能采收，都在这张单子上")
		"open_land":
			GameManager.hud.call("open_panel", "land")
			GameManager.notify("这块地的产权、用途都在单子上；旁边还有产业设施入口")
		"open_industry":
			IndustryManager.focus_key = IndustryManager.key_of_instance(String(target.get("instance_id", "")))
			GameManager.hud.call("open_panel", "industry")
		"shop":
			GameManager.hud.call("open_panel", "shop")
		"warehouse":
			GameManager.hud.call("open_panel", "warehouse")
		"sleep":
			TimeManager.sleep_until_morning()
			VitalityManager.sleep_reset()
			GameManager.notify("一觉睡到第二天早上 6:00")
		# ---------------- 村镇（Alderbrook）室外目标 ----------------
		"town_enter_shop":
			# M2：村镇这扇门进的是班尼特杂货铺，不是农场那家种子店
			MarketManager.enter_shop_for(MapRouter.current_map, "shop")
			GameManager.request_enter("shop")
		"town_enter_workshop":
			GameManager.request_enter("workshop")
		"festival_stall":
			GameManager.hud.call("open_panel", "festival")
		"town_notice_board":
			GameManager.hud.call("open_panel", "town_board")
		"town_market_board":
			GameManager.hud.call("open_panel", "town_market")
		"town_service_desk":
			GameManager.hud.call("open_panel", "town_market")
		"town_enter_bakery":
			GameManager.request_enter("bakery")
		"town_enter_inn":
			GameManager.request_enter("inn")
		"town_enter_hall":
			GameManager.request_enter("hall")
		"recipe_books":
			GameManager.hud.call("open_panel", "recipe_books")
		"tavern_door":
			# v1.52.0：装修完就是真进屋——室内有吧台 / 酒墙 / 后窖 / 收银台四件独立交互物
			if TavernManager.can_open():
				GameManager.request_enter("tavern")
			else:
				GameManager.hud.call("open_panel", "tavern_buy")
		"town_shop_door":
			if TownShopManager.is_owned():
				GameManager.request_enter("town_shop")
			else:
				GameManager.hud.call("open_panel", "town_shop_buy")
		"town_entry_sign":
			GameManager.notify("路牌：往西回中央农场；东边的路还没修通")
		"town_road_closed":
			GameManager.notify("东边通往河桥的路还在修，先走西边回农场")
		"town_house_door":
			GameManager.notify("屋里没人应门。首期居民住宅只做外观，不假装能进")
		"town_locked":
			GameManager.notify("这门现在打不开（首期未开放）")
		"town_npc":
			var tnid := String(target.get("npc", ""))
			var tk := NpcManager.talk_outdoor(tnid)
			if not bool(tk.get("ok", false)):
				GameManager.notify(String(tk.get("message", "对方没空理你")))
				return
			GameManager.hud.call("open_panel", "dialogue")
			GameManager.notify(String(tk.get("message", "")))


## 野外采集点：由 ForageWorld 管理
func _nearest_forage() -> Dictionary:
	var fw := get_tree().get_first_node_in_group("forage_world")
	if fw == null or not fw.has_method("nearest"):
		return {}
	return fw.call("nearest", global_position)


## 场景动物：由 AnimalWorld 管理；没有畜舍或没有动物时返回空
func _nearest_animal() -> Dictionary:
	var aw := get_tree().get_first_node_in_group("animal_world")
	if aw == null or not aw.has_method("nearest"):
		return {}
	return aw.call("nearest", global_position)


## 果园告示牌：贴到跟前就自动把果园面板弹出来一次，走开再回来还会弹。
## 农田不种就没东西、玩家自然会去翻地；果园空着只是一片草地，
## 光看地图没有任何"这里能栽树"的提示，第一次来的人根本不知道该按什么。
func _tick_orchard_sign() -> void:
	var d := _orchard_sign_distance()
	if _orchard_sign_near:
		if d > 96.0:
			_orchard_sign_near = false
		return
	if d <= 46.0 and GameManager.can_player_act():
		_orchard_sign_near = true
		GameManager.hud.call("open_panel", "orchard")
		GameManager.notify("果园告示牌：栽苗、采收都在这张单子上")


## 到最近一块果园告示牌的距离（没有牌子时返回一个大数）
func _orchard_sign_distance() -> float:
	var best := 99999.0
	for inst in BuildingManager.instances:
		if String(inst.definition_id) != "orchard_sign":
			continue
		var pos := WorldManager.cell_to_world(inst.cell) + Vector2(WorldManager.TILE * 0.5, WorldManager.TILE * 0.5)
		best = minf(best, global_position.distance_to(pos))
	return best


func _nearest_water_pump() -> Dictionary:
	var target := BuildingManager.get_nearest_interactable(global_position)
	if target.is_empty():
		return {}
	var iid := String(target.get("instance_id", ""))
	if _pump_hold_id != "" and iid == _pump_hold_id:
		return target
	if String(target.get("interact", "")) != "operate_pump":
		return {}
	return target


## 进屋 / 进装修 / 退出装修这类状态一变就立刻重算提示条，不等下一次物理帧：
## 手机上点完「装修」要等下一帧才换字，看上去像没生效；测试里也会慢半拍。
func refresh_prompt_now() -> void:
	_update_prompt()


func _update_prompt() -> void:
	if GameManager.hud == null:
		return
	_tick_orchard_sign()
	if GameManager.is_inside() and GameManager.interior != null:
		if _decorate_active():
			var item_id := String(GameManager.interior.get("decorate_item"))
			var rot := int(GameManager.interior.get("decorate_rot"))
			var sz := RoomStateManager.furniture_size(item_id, rot)
			GameManager.hud.call("set_prompt", "装修 %s（%d×%d）· A 摆这格 · R 转向 · Esc 退出" % [
				InventoryManager.item_name(item_id), sz.x, sz.y])
			return
		var room_target: Dictionary = GameManager.interior.call("get_nearest_interactable", global_position)
		GameManager.hud.call("set_prompt", String(room_target.get("prompt", "")) if not room_target.is_empty() else "")
		return
	if selected_tool == ToolStateService.index_for_tool("tool_watering_can"):
		var src := WaterSourceProvider.nearest_source(global_position)
		if not src.is_empty():
			var c := WaterSourceProvider.can_refill("tool_watering_can", src)
			if bool(c.get("ok", false)):
				GameManager.hud.call("set_prompt", "给水壶装满水")
				return
	if _pump_hold_id != "":
		if GameManager.hud != null:
			GameManager.hud.call("set_prompt", "水泵运行中，松手停止")
		return
	var pump := _nearest_water_pump()
	if not pump.is_empty():
		GameManager.hud.call("set_prompt", "按住打水，松手停止")
		return
	var forage := _nearest_forage()
	if not forage.is_empty():
		GameManager.hud.call("set_prompt", String(forage.get("prompt", "采集")))
		return
	var animal := _nearest_animal()
	if not animal.is_empty():
		GameManager.hud.call("set_prompt", String(animal.get("prompt", "看看它")))
		return
	if GameManager.world != null and GameManager.world.has_method("nearest_object"):
		var obj: Dictionary = GameManager.world.call("nearest_object", global_position)
		if not obj.is_empty() and bool(obj.get("harvestable", false)):
			GameManager.hud.call("set_prompt", String(obj.get("prompt", "")))
			return
	var target := _world_target(global_position)
	if not target.is_empty() and String(target.get("interact", "")) == "toggle_valve":
		var open := WaterNetwork.valve_open(String(target.get("instance_id", "")))
		GameManager.hud.call("set_prompt", "水阀已开（按 E 关闭）" if open else "水阀已关（按 E 打开）")
		return
	GameManager.hud.call("set_prompt", String(target.get("prompt", "")) if not target.is_empty() else "")


func set_tool(index: int) -> void:
	selected_tool = clampi(index, 0, ToolStateService.order.size() - 1)
	# 切回工具时清掉指定的种子/肥料，避免“锄头 + 小麦种子”这种混合状态
	selected_seed = ""
	selected_fertilizer = ""
	HotbarService.select("tool", ToolStateService.tool_id_for_index(selected_tool))
	GameManager.hud.call("refresh_toolbar")


## 选中一袋肥料：强制切到种子袋工具位，与种子选择互斥
func set_fertilizer(item_id: String) -> void:
	selected_fertilizer = item_id
	selected_seed = ""
	selected_tool = maxi(0, ToolStateService.index_for_tool("tool_seed_bag"))
	GameManager.hud.call("refresh_toolbar")


func get_camera() -> Camera2D:
	return camera


func set_seed(crop_id: String) -> void:
	selected_seed = crop_id
	selected_fertilizer = ""
	selected_tool = maxi(0, ToolStateService.index_for_tool("tool_seed_bag"))
	var sid := HotbarService.seed_of_crop(crop_id)
	if sid != "":
		HotbarService.select("seed", sid)
	GameManager.hud.call("refresh_toolbar")
