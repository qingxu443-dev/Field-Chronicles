extends Node
## SaveManager —— 多槽位存档（版本号 / 损坏检测 / 自动保存）
## 槽位：0 = 自动存档，1~3 = 手动存档

signal saved(slot: int)
signal loaded(slot: int)

const SAVE_VERSION := 1
const SAVE_DIR := "user://saves"
const SLOT_COUNT := 4


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SAVE_DIR))
	TimeManager.day_started.connect(_on_day_started)


func _on_day_started(_day_index: int) -> void:
	# 自动保存：仅在有世界与玩家时
	if GameManager.world != null and GameManager.player != null:
		save_game(0, true)


func slot_path(slot: int) -> String:
	return "%s/slot_%d.json" % [SAVE_DIR, slot]


func has_save(slot: int) -> bool:
	return FileAccess.file_exists(slot_path(slot))


## 收集全部可存档状态
func _collect() -> Dictionary:
	var player_pos := {"x": 0.0, "y": 0.0}
	if GameManager.player != null:
		# 在室内存档时记录进屋前的室外位置，读档后回到门口而不是室内的坐标
		var pos: Vector2 = GameManager.exterior_pos if GameManager.is_inside() else GameManager.player.position
		player_pos = {"x": pos.x, "y": pos.y}
	return {
		"version": SAVE_VERSION,
		"saved_at": Time.get_datetime_string_from_system(false, true),
		"calendar": TimeManager.serialize(),
		"weather": WeatherManager.serialize(),
		"economy": EconomyManager.serialize(),
		"inventory": InventoryManager.serialize(),
		"kitchen": KitchenManager.serialize(),
		"soil": SoilManager.serialize(),
		"buildings": BuildingManager.serialize(),
		"player": player_pos,
		"touch_mode": GameManager.touch_mode,
	}


func save_game(slot: int, silent: bool = false) -> Dictionary:
	var data := _collect()
	var path := slot_path(slot)
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "message": "无法写入存档文件（磁盘或权限问题）"}
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
	# 原子替换，避免写一半断电损坏原存档
	var dir := DirAccess.open(SAVE_DIR)
	if dir != null and dir.file_exists("slot_%d.json" % slot):
		dir.remove("slot_%d.json" % slot)
	var err := DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path))
	if err != OK:
		return {"ok": false, "message": "存档替换失败（错误码 %d）" % err}
	saved.emit(slot)
	if not silent:
		GameManager.notify("已保存到存档 %s" % _slot_name(slot))
	return {"ok": true, "message": "保存成功"}


func load_game(slot: int) -> Dictionary:
	var path := slot_path(slot)
	if not FileAccess.file_exists(path):
		return {"ok": false, "message": "该槽位没有存档"}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"ok": false, "message": "存档无法读取"}
	var text := f.get_as_text()
	f.close()
	var parsed: Variant = null
	var json := JSON.new()
	if json.parse(text) != OK:
		return {"ok": false, "message": "存档已损坏，无法解析，请更换槽位（原文件已保留）"}
	parsed = json.data
	if typeof(parsed) != TYPE_DICTIONARY:
		return {"ok": false, "message": "存档已损坏，无法解析，请更换槽位（原文件已保留）"}
	var data: Dictionary = parsed
	if int(data.get("version", -1)) != SAVE_VERSION:
		return {"ok": false, "message": "存档版本不兼容（存档 v%d / 当前 v%d），已阻止覆盖" % [int(data.get("version", -1)), SAVE_VERSION]}
	for key in ["calendar", "economy", "inventory", "soil", "buildings"]:
		if not data.has(key):
			return {"ok": false, "message": "存档缺少关键数据：%s" % key}

	# 依次恢复：时间 → 天气 → 土地 → 背包 → 厨房 → 资金 → 建筑 → 玩家
	TimeManager.deserialize(data.get("calendar", {}))
	WeatherManager.deserialize(data.get("weather", {}))
	SoilManager.deserialize(data.get("soil", {}))
	InventoryManager.deserialize(data.get("inventory", {}))
	KitchenManager.deserialize(data.get("kitchen", {}))
	EconomyManager.deserialize(data.get("economy", {}))
	BuildingManager.deserialize(data.get("buildings", {}))
	GameManager.touch_mode = bool(data.get("touch_mode", false))
	if GameManager.player != null:
		var p: Dictionary = data.get("player", {})
		GameManager.player.position = Vector2(float(p.get("x", 0.0)), float(p.get("y", 0.0)))
	if GameManager.world != null:
		GameManager.world.call_deferred("refresh_all_visuals")
	loaded.emit(slot)
	GameManager.notify("已读取存档 %s" % _slot_name(slot))
	return {"ok": true, "message": "读取成功"}


## 读取槽位摘要（不改变当前状态）
func slot_info(slot: int) -> Dictionary:
	if not has_save(slot):
		return {"exists": false, "slot": slot, "name": _slot_name(slot)}
	var f := FileAccess.open(slot_path(slot), FileAccess.READ)
	if f == null:
		return {"exists": false, "slot": slot, "name": _slot_name(slot)}
	var parsed: Variant = null
	var json := JSON.new()
	var text2 := f.get_as_text()
	f.close()
	if json.parse(text2) != OK:
		return {"exists": true, "slot": slot, "name": _slot_name(slot), "corrupt": true}
	parsed = json.data
	if typeof(parsed) != TYPE_DICTIONARY:
		return {"exists": true, "slot": slot, "name": _slot_name(slot), "corrupt": true}
	var d: Dictionary = parsed
	var cal: Dictionary = d.get("calendar", {})
	var eco: Dictionary = d.get("economy", {})
	return {
		"exists": true,
		"slot": slot,
		"name": _slot_name(slot),
		"date": "第 %d 年 %s季 第 %d 天" % [
			int(cal.get("year", 1)),
			["春", "夏", "秋", "冬"][clampi(int(cal.get("season", 0)), 0, 3)],
			int(cal.get("day", 1)),
		],
		"money": int(eco.get("money", 0)),
		"saved_at": String(d.get("saved_at", "")),
		"version": int(d.get("version", 0)),
	}


func _slot_name(slot: int) -> String:
	return "自动存档" if slot == 0 else "存档 %d" % slot


## 新游戏时清空运行态（不删除磁盘存档）
func start_new_game() -> void:
	TimeManager.total_minutes = TimeManager.START_CLOCK
	TimeManager.world_minutes_total = TimeManager.START_CLOCK
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	EconomyManager.reset()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	KitchenManager.reset_new_game()
	SoilManager.build_farm(WorldManager.FARM_RECT)
	WeatherManager.roll_for_today()
	InventoryManager.add_item("seed_wheat", 6)
	InventoryManager.add_item("seed_carrot", 4)
	InventoryManager.add_item("seed_lettuce", 4)
