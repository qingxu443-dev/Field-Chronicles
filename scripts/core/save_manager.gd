extends Node
## SaveManager —— 多槽位存档（版本迁移 / 安全写入 / 损坏检测 / 自动保存）
## 槽位：0 = 自动存档，1~3 = 手动存档
##
## 写入顺序（任何一步失败都不会破坏原存档）：
##   1. 写临时文件 slot_N.json.tmp → flush → 校验长度
##   2. 读回并解析，确认是合法字典
##   3. 旧档复制为 slot_N.json.bak
##   4. 删除旧档 → rename 临时文件为正式文件
##   5. 第 4 步失败时从 .bak 还原
##
## 读档顺序：解析 → 版本闸门（过新拒绕）→ 关键字段校验 → 纯函数迁移 → 应用到各系统 → 迁移结果写回

signal saved(slot: int)
signal loaded(slot: int)

const SAVE_VERSION := 3
## 支持从哪些旧版本迁移（低于此版本一律当 v1 处理）
const MIN_MIGRATABLE_VERSION := 1
const SAVE_DIR := "user://saves"
const SLOT_COUNT := 4
## 迁移后必须存在的数据块；缺任意一个都拒绕读取，不覆盖原文件
const REQUIRED_KEYS := ["calendar", "economy", "inventory", "soil", "buildings"]

## 上一次 load_game 实际迁移自哪个版本（0 表示没有发生迁移），给 UI/日志用
var migrated_from: int = 0
## 故障注入开关：置真后下一次写入直接失败，用于验证「写入失败不覆盖原档」
var fail_next_write: bool = false


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SAVE_DIR))
	TimeManager.day_started.connect(_on_day_started)


func _on_day_started(_day_index: int) -> void:
	# 自动保存：仅在有世界与玩家时
	if GameManager.world != null and GameManager.player != null:
		save_game(0, true)


func slot_path(slot: int) -> String:
	return "%s/slot_%d.json" % [SAVE_DIR, slot]


func backup_path(slot: int) -> String:
	return slot_path(slot) + ".bak"


func has_save(slot: int) -> bool:
	return FileAccess.file_exists(slot_path(slot))


# ---------------------------------------------------------------- 收集状态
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
		# D6：房间生活状态（壁炉 / 摆设家具 / 外观）
		"room_state": RoomStateManager.serialize(),
		# 容器数据块（D3）：数量与旧 inventory 块一致，额外记录来源/品质元信息、预留与产出批次
		"containers": InventoryManager.serialize_containers(),
		"batches": {},
		"player": player_pos,
		"touch_mode": GameManager.touch_mode,
	}


# ---------------------------------------------------------------- 迁移（纯函数）
## 把任意旧版本存档迁移到当前版本；不修改入参，重复调用结果一致（幂等）
func migrate(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	var v := int(out.get("version", 0))
	if v < MIN_MIGRATABLE_VERSION:
		# 没有版本号的老档按 v1 处理
		v = MIN_MIGRATABLE_VERSION
		out["version"] = v
	while v < SAVE_VERSION:
		out = _migrate_step(out, v)
		v += 1
	out["version"] = SAVE_VERSION
	return out


## v2 → v3：补 room_state 块（壁炉/家具/外观）。老档一律从“炉子熄着、屋里没有摆放家具、穿工装”开始。
func _migrate_2_to_3(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	if not out.has("room_state"):
		out["room_state"] = {"outfit": "work_clothes", "outfit_index": 0, "rooms": {}}
	out["version"] = 3
	return out


func _migrate_step(data: Dictionary, from_version: int) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	match from_version:
		1:
			out = _migrate_1_to_2(out)
		2:
			out = _migrate_2_to_3(out)
	return out


## v1 → v2：时间系统改为统一累计世界分钟，补上 calendar.world_minutes_total；
## 同时补齐容器/批次占位块。已存在的字段一律不覆盖，保证重复迁移不变。
func _migrate_1_to_2(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	var cal: Dictionary = out.get("calendar", {})
	cal = cal.duplicate(true)
	if not cal.has("world_minutes_total"):
		var day_index := int(cal.get("day_index", 0))
		var total := int(cal.get("total_minutes", TimeManager.START_CLOCK))
		cal["world_minutes_total"] = day_index * TimeManager.MINUTES_PER_DAY + total
	out["calendar"] = cal
	if not out.has("containers"):
		out["containers"] = {}
	if not out.has("batches"):
		out["batches"] = {}
	if not out.has("weather"):
		out["weather"] = {}
	if not out.has("kitchen"):
		out["kitchen"] = {}
	out["version"] = 2
	return out


# ---------------------------------------------------------------- 安全写入
func save_game(slot: int, silent: bool = false) -> Dictionary:
	return _write_slot(slot, _collect(), silent)


## 校验后的安全写入；失败不会留下半截文件，也不会破坏原存档
func _write_slot(slot: int, data: Dictionary, silent: bool) -> Dictionary:
	if fail_next_write:
		fail_next_write = false
		return {"ok": false, "message": "写入失败（故障注入），原存档未改动"}
	var path := slot_path(slot)
	var tmp := path + ".tmp"
	var text := JSON.stringify(data, "\t")
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "message": "无法写入存档文件（磁盘或权限问题）"}
	f.store_string(text)
	f.flush()
	var written := f.get_length()
	f.close()

	# 读回校验：长度对得上 + 能解析回字典，否则删掉临时文件、保留原档
	var check := FileAccess.open(tmp, FileAccess.READ)
	if check == null or check.get_length() != written:
		if check != null:
			check.close()
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return {"ok": false, "message": "写入校验失败（长度不符），原存档未改动"}
	var back := check.get_as_text()
	check.close()
	var json := JSON.new()
	if json.parse(back) != OK or typeof(json.data) != TYPE_DICTIONARY:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return {"ok": false, "message": "写入校验失败（内容损坏），原存档未改动"}

	# 备份旧档 → 删除旧档 → 原子替换
	var bak := backup_path(slot)
	var had_old := FileAccess.file_exists(path)
	if had_old:
		DirAccess.copy_absolute(ProjectSettings.globalize_path(path), ProjectSettings.globalize_path(bak))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var err := DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path))
	if err != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		var restored := restore_backup(slot)
		var tail := "，已从备份恢复原档" if restored else "，原档已备份为 %s" % bak.get_file()
		return {"ok": false, "message": "存档替换失败（错误码 %d）%s" % [err, tail]}
	saved.emit(slot)
	if not silent:
		GameManager.notify("已保存到存档 %s" % _slot_name(slot))
	return {"ok": true, "message": "保存成功"}


## 从 .bak 还原槽位；没有备份或还原失败返回 false
func restore_backup(slot: int) -> bool:
	var bak := backup_path(slot)
	if not FileAccess.file_exists(bak):
		return false
	var err := DirAccess.copy_absolute(ProjectSettings.globalize_path(bak), ProjectSettings.globalize_path(slot_path(slot)))
	return err == OK


# ---------------------------------------------------------------- 读取
func load_game(slot: int) -> Dictionary:
	migrated_from = 0
	var path := slot_path(slot)
	if not FileAccess.file_exists(path):
		return {"ok": false, "message": "该槽位没有存档"}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"ok": false, "message": "存档无法读取"}
	var text := f.get_as_text()
	f.close()
	var json := JSON.new()
	if json.parse(text) != OK or typeof(json.data) != TYPE_DICTIONARY:
		return {"ok": false, "message": "存档已损坏，无法解析，请更换槽位（原文件已保留）"}
	var data: Dictionary = json.data
	var raw_version := int(data.get("version", 0))
	if raw_version > SAVE_VERSION:
		return {"ok": false, "message": "存档版本过新（存档 v%d / 当前 v%d），已阻止读取" % [raw_version, SAVE_VERSION]}
	for key in REQUIRED_KEYS:
		if not data.has(key):
			return {"ok": false, "message": "存档缺少关键数据：%s" % key}

	# 纯函数迁移：迁移失败绕不写盘，原档保持原样
	var migrated := migrate(data)
	var old_version := maxi(raw_version, MIN_MIGRATABLE_VERSION)

	# 依次恢复：时间 → 天气 → 土地 → 背包 → 厨房 → 资金 → 建筑 → 玩家
	TimeManager.deserialize(migrated.get("calendar", {}))
	WeatherManager.deserialize(migrated.get("weather", {}))
	SoilManager.deserialize(migrated.get("soil", {}))
	InventoryManager.deserialize(migrated.get("inventory", {}))
	InventoryManager.deserialize_containers(migrated.get("containers", {}))
	KitchenManager.deserialize(migrated.get("kitchen", {}))
	# D4：老档只有 kitchen.made_at（没有批次信息），迁移时补一条 legacy 批次，created 沿用旧记录、不伪造历史
	InventoryManager.apply_legacy_made_at(KitchenManager.made_at)
	EconomyManager.deserialize(migrated.get("economy", {}))
	BuildingManager.deserialize(migrated.get("buildings", {}))
	# D6：房间状态（老档没有这块时给空状态，不猜任何家具/壁炉）
	RoomStateManager.deserialize(migrated.get("room_state", {}))
	GameManager.touch_mode = bool(migrated.get("touch_mode", false))
	var p: Dictionary = migrated.get("player", {})
	if GameManager.player != null:
		GameManager.player.position = Vector2(float(p.get("x", 0.0)), float(p.get("y", 0.0)))
	if GameManager.world != null:
		GameManager.world.call_deferred("refresh_all_visuals")
	loaded.emit(slot)

	var note := ""
	if old_version < SAVE_VERSION:
		migrated_from = old_version
		var w := _write_slot(slot, migrated, true)
		if bool(w.get("ok", false)):
			note = "（已从 v%d 迁移到 v%d）" % [old_version, SAVE_VERSION]
		else:
			note = "（v%d 存档已按 v%d 读入，但迁移写回失败：%s）" % [old_version, SAVE_VERSION, String(w.get("message", ""))]
	GameManager.notify("已读取存档 %s%s" % [_slot_name(slot), note])
	return {"ok": true, "message": "读取成功%s" % note, "migrated_from": migrated_from}


## 读取槽位摘要（不改变当前状态）
func slot_info(slot: int) -> Dictionary:
	if not has_save(slot):
		return {"exists": false, "slot": slot, "name": _slot_name(slot)}
	var f := FileAccess.open(slot_path(slot), FileAccess.READ)
	if f == null:
		return {"exists": false, "slot": slot, "name": _slot_name(slot)}
	var json := JSON.new()
	var text2 := f.get_as_text()
	f.close()
	if json.parse(text2) != OK or typeof(json.data) != TYPE_DICTIONARY:
		return {"exists": true, "slot": slot, "name": _slot_name(slot), "corrupt": true}
	var d: Dictionary = json.data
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
		"migratable": int(d.get("version", 0)) <= SAVE_VERSION and int(d.get("version", 0)) >= MIN_MIGRATABLE_VERSION,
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
	# D6：新游戏清空房间状态（炉子熄着、没摆家具、穿工装）
	RoomStateManager.reset_new_game()
	InventoryManager.add_item("seed_wheat", 6)
	InventoryManager.add_item("seed_carrot", 4)
	InventoryManager.add_item("seed_lettuce", 4)
