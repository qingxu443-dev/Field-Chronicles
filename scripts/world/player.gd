extends CharacterBody2D
## 玩家角色：移动、工具使用、交互。所有输入都走 InputManager

const SPEED := 132.0
const TOOL_USE_DISTANCE := 2.7 * 32.0
const FRAME_SEQ := [0, 1, 0, 3]

var facing: int = 0        # 0 下 1 左 2 右 3 上
var walk_time: float = 0.0
var sprite: Sprite2D
var camera: Camera2D
var selected_tool: int = 0
var selected_seed: String = ""
var use_cooldown: float = 0.0
var _was_moving := false
var _step_timer := 0.0


func _ready() -> void:
	_build_nodes()
	GameManager.player = self
	# D6：外观跟着衣柜状态走（染色而不是新增贴图，保持美术统一）
	if not RoomStateManager.outfit_changed.is_connected(_on_outfit_changed):
		RoomStateManager.outfit_changed.connect(_on_outfit_changed)
	refresh_outfit()
	InputManager.action_pressed.connect(_on_action)


func _on_outfit_changed(_outfit_id: String) -> void:
	refresh_outfit()


func refresh_outfit() -> void:
	if sprite != null:
		sprite.modulate = RoomStateManager.outfit_tint()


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

	camera = Camera2D.new()
	camera.zoom = Vector2(1.6, 1.6)
	camera.position_smoothing_enabled = true
	camera.position_smoothing_speed = 8.0
	WorldManager.apply_camera_limits(camera)
	add_child(camera)


func _physics_process(delta: float) -> void:
	use_cooldown = maxf(0.0, use_cooldown - delta)
	if not GameManager.can_player_act():
		velocity = Vector2.ZERO
		_animate(0.0, false)
		return
	var move := InputManager.get_move_vector()
	if move.length() > 0.1:
		velocity = move.normalized() * SPEED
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
	_update_prompt()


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
	# 正式素材是单帧角色，向左走用水平翻转代替独立美术
	sprite.flip_h = facing == 1


func _facing_offset() -> Vector2i:
	match facing:
		0: return Vector2i(0, 1)
		1: return Vector2i(-1, 0)
		2: return Vector2i(1, 0)
		_: return Vector2i(0, -1)


func _on_action(action: String) -> void:
	match action:
		"use_tool":
			_use_tool()
		"interact":
			_interact()


func _target_cell() -> Vector2i:
	var touch := GameManager.touch_mode or DisplayServer.is_touchscreen_available()
	if not touch:
		var mouse_cell := WorldManager.world_to_cell(get_global_mouse_position())
		if WorldManager.cell_to_world(mouse_cell).distance_to(global_position) <= TOOL_USE_DISTANCE:
			return mouse_cell
	return WorldManager.world_to_cell(global_position) + _facing_offset()


func _use_tool() -> void:
	if not GameManager.can_player_act() or use_cooldown > 0.0:
		return
	use_cooldown = 0.22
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
	var added := InventoryManager.add_item(String(result["item"]), int(result["amount"]))
	KitchenManager.note_harvest(crop_id, added)
	# D8：真实收获 → 日记 + 图鉴（只有真的收进背包了才记）
	if added > 0:
		JournalManager.note_harvested(crop_id, added)
		_after_success("tool_sickle")
	GameManager.notify("收获 %s x%d" % [def.get("name", c.crop_id), added])


func _tool_seed(cell: Vector2i) -> void:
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
	if not CropManager.can_plant_season(crop_id):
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
	var planted := SoilManager.get_cell(cell)
	if planted != null:
		CodexManager.discover("soil", String(planted.soil_type), "耕作")
	AudioManager.play_sfx("sfx.farming.plant")
	GameManager.notify("播下了%s" % CropManager.get_def(crop_id).get("name", crop_id))


func _first_seed_in_bag() -> String:
	for entry in InventoryManager.list_bag():
		if String(entry["def"].get("type", "")) == "seed":
			return String(entry["def"].get("crop", ""))
	return ""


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
	# 野外：先看脚下的树石（捡碎石、收树桩），再看建筑门
	if GameManager.world != null and GameManager.world.has_method("nearest_object"):
		var obj: Dictionary = GameManager.world.call("nearest_object", global_position)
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
	var target := BuildingManager.get_nearest_interactable(global_position)
	if target.is_empty():
		GameManager.notify("附近没有可以互动的东西")
		return
	match String(target.get("interact", "")):
		"enter":
			GameManager.request_enter(String(target.get("id", "")))
		"shop":
			GameManager.hud.call("open_panel", "shop")
		"warehouse":
			GameManager.hud.call("open_panel", "warehouse")
		"sleep":
			TimeManager.sleep_until_morning()
			GameManager.notify("一觉睡到第二天早上 6:00")


func _update_prompt() -> void:
	if GameManager.hud == null:
		return
	if GameManager.is_inside() and GameManager.interior != null:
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
	if GameManager.world != null and GameManager.world.has_method("nearest_object"):
		var obj: Dictionary = GameManager.world.call("nearest_object", global_position)
		if not obj.is_empty() and bool(obj.get("harvestable", false)):
			GameManager.hud.call("set_prompt", String(obj.get("prompt", "")))
			return
	var target := BuildingManager.get_nearest_interactable(global_position)
	GameManager.hud.call("set_prompt", String(target.get("prompt", "")) if not target.is_empty() else "")


func set_tool(index: int) -> void:
	selected_tool = clampi(index, 0, ToolStateService.order.size() - 1)
	# 切回工具时清掉指定的种子，避免“锄头 + 小麦种子”这种混合状态
	selected_seed = ""
	HotbarService.select("tool", ToolStateService.tool_id_for_index(selected_tool))
	GameManager.hud.call("refresh_toolbar")


func get_camera() -> Camera2D:
	return camera


func set_seed(crop_id: String) -> void:
	selected_seed = crop_id
	selected_tool = maxi(0, ToolStateService.index_for_tool("tool_seed_bag"))
	var sid := HotbarService.seed_of_crop(crop_id)
	if sid != "":
		HotbarService.select("seed", sid)
	GameManager.hud.call("refresh_toolbar")
