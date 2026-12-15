extends Node
## 账号级玩家档案（Player Profile）。
##
## 与 FarmSave 的分工（见《个人档案与农场经营记录界面规格》§2）：
##   - 本文件只保存"跨农场长期成长"：profile_id、声望总经验与等级、每级奖励状态、
##     外观解锁、动物交付凭证、已登记的 FarmSave 索引。
##   - 农场经营统计、里程碑历程、游玩时长属于单个农场，写在 FarmSave 里，
##     由 FarmStatisticsService / MilestoneLedger / PlaySessionTracker 负责。
##
## 存储：user://profile.json（原子写 + profile.bak.json 备份）。
## 导出/导入、备份必须保留奖励状态与唯一键，因此这里不做任何"按需重建"的推断。

const SAVE_PATH := "user://profile.json"
const BACKUP_PATH := "user://profile.bak.json"
const TMP_PATH := "user://profile.tmp.json"
const SCHEMA := 1
const EVENT_LEDGER_LIMIT := 4000

var data: Dictionary = {}
var dirty := false

func _ready() -> void:
	load_profile()

# ---------------------------------------------------------------- 读写

func _blank() -> Dictionary:
	return {
		"schema": SCHEMA,
		"profile_id": "pf_%d" % int(Time.get_unix_time_from_system()),
		"display_name": "农场主",
		"created_at": int(Time.get_unix_time_from_system()),
		"farm_saves": [],
		"reputation": {
			"total_xp": 0,
			"level": 1,
			"events": {},
			"rewards": {},
			"xp_by_source": {}
		},
		"cosmetics": [],
		"vouchers": [],
		"voucher_seq": 0,
		"settings": {}
	}

func load_profile() -> void:
	data = _read_json(SAVE_PATH)
	if data.is_empty():
		data = _read_json(BACKUP_PATH)
	if data.is_empty():
		data = _blank()
		dirty = true
	_ensure_shape()
	save_now()

func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var txt := f.get_as_text()
	f.close()
	if txt.strip_edges() == "":
		return {}
	var parsed = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	return parsed

func _ensure_shape() -> void:
	var base := _blank()
	for k in base.keys():
		if not data.has(k):
			data[k] = base[k]
	if typeof(data.get("reputation")) != TYPE_DICTIONARY:
		data["reputation"] = base["reputation"]
	var rep: Dictionary = data["reputation"]
	for k in base["reputation"].keys():
		if not rep.has(k):
			rep[k] = base["reputation"][k]
	for key in ["farm_saves", "cosmetics", "vouchers"]:
		if typeof(data.get(key)) != TYPE_ARRAY:
			data[key] = []
	if typeof(rep.get("events")) != TYPE_DICTIONARY:
		rep["events"] = {}
	if typeof(rep.get("rewards")) != TYPE_DICTIONARY:
		rep["rewards"] = {}
	if typeof(rep.get("xp_by_source")) != TYPE_DICTIONARY:
		rep["xp_by_source"] = {}

## 原子写：先写临时文件，再替换正式文件；正式文件先备份一份。
func save_now() -> void:
	if data.is_empty():
		return
	var txt := JSON.stringify(data, "\t")
	var tmp := FileAccess.open(TMP_PATH, FileAccess.WRITE)
	if tmp == null:
		push_warning("PlayerProfileStore: 无法写入临时档案")
		return
	tmp.store_string(txt)
	tmp.flush()
	tmp.close()
	if FileAccess.file_exists(SAVE_PATH):
		var bak := FileAccess.open(BACKUP_PATH, FileAccess.WRITE)
		if bak != null:
			bak.store_string(_read_text(SAVE_PATH))
			bak.close()
	var d := DirAccess.open("user://")
	if d != null:
		if d.file_exists("profile.json"):
			d.remove("profile.json")
		d.rename("profile.tmp.json", "profile.json")
	dirty = false

func _read_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var t := f.get_as_text()
	f.close()
	return t

func flush_if_dirty() -> void:
	if dirty:
		save_now()

func reset_profile() -> void:
	data = _blank()
	# 档案清零时日常经验池也要归零，否则新档会继承上一局已用掉的额度
	if ReputationManager != null and ReputationManager.has_method("reset_daily"):
		ReputationManager.call("reset_daily")
	save_now()

# ---------------------------------------------------------------- 基本字段

func profile_id() -> String:
	return String(data.get("profile_id", ""))

func display_name() -> String:
	return String(data.get("display_name", "农场主"))

func set_display_name(n: String) -> void:
	var v := n.strip_edges()
	if v == "":
		return
	data["display_name"] = v.left(16)
	dirty = true
	save_now()

func created_at() -> int:
	return int(data.get("created_at", 0))

# ---------------------------------------------------------------- 声望

func _rep() -> Dictionary:
	return data["reputation"]

func total_xp() -> int:
	return int(_rep().get("total_xp", 0))

func stored_level() -> int:
	return int(_rep().get("level", 1))

func set_level(lv: int) -> void:
	_rep()["level"] = maxi(1, lv)
	dirty = true

func add_xp(n: int, source: String = "") -> void:
	if n <= 0:
		return
	var rep := _rep()
	rep["total_xp"] = int(rep.get("total_xp", 0)) + n
	if source != "":
		var by: Dictionary = rep.get("xp_by_source", {})
		by[source] = int(by.get(source, 0)) + n
		rep["xp_by_source"] = by
	dirty = true

func xp_by_source() -> Dictionary:
	return (_rep().get("xp_by_source", {}) as Dictionary).duplicate(true)

## 事件账本：同一个 event_id 只结算一次经验。
func has_event(event_id: String) -> bool:
	return (_rep().get("events", {}) as Dictionary).has(event_id)

func mark_event(event_id: String, xp: int, source: String = "") -> bool:
	if event_id == "" or has_event(event_id):
		return false
	var ev: Dictionary = _rep().get("events", {})
	ev[event_id] = {"xp": xp, "source": source, "at": int(Time.get_unix_time_from_system())}
	if ev.size() > EVENT_LEDGER_LIMIT:
		var keys := ev.keys()
		# 账本超限时按写入顺序裁剪最旧的一批（不影响已发奖励的唯一键）
		for i in range(0, keys.size() - EVENT_LEDGER_LIMIT):
			ev.erase(keys[i])
	_rep()["events"] = ev
	dirty = true
	return true

func event_count() -> int:
	return (_rep().get("events", {}) as Dictionary).size()

# ---------------------------------------------------------------- 奖励记录

func reward_record(level: int) -> Dictionary:
	return ((_rep().get("rewards", {}) as Dictionary).get(str(level), {}) as Dictionary)

func reward_records() -> Dictionary:
	return (_rep().get("rewards", {}) as Dictionary).duplicate(true)

func put_reward_record(level: int, rec: Dictionary) -> void:
	var rs: Dictionary = _rep().get("rewards", {})
	rs[str(level)] = rec
	_rep()["rewards"] = rs
	dirty = true

# ---------------------------------------------------------------- 外观与凭证

func cosmetics() -> Array:
	return (data.get("cosmetics", []) as Array).duplicate()

func has_cosmetic(id: String) -> bool:
	return (data.get("cosmetics", []) as Array).has(id)

func unlock_cosmetic(id: String) -> bool:
	if id == "" or has_cosmetic(id):
		return false
	var arr: Array = data.get("cosmetics", [])
	arr.append(id)
	data["cosmetics"] = arr
	dirty = true
	return true

func vouchers() -> Array:
	return (data.get("vouchers", []) as Array).duplicate(true)

func pending_vouchers() -> Array:
	var out: Array = []
	for v in data.get("vouchers", []):
		if not bool(v.get("delivered", false)):
			out.append((v as Dictionary).duplicate(true))
	return out

func add_voucher(species: String, level: int, bundle_id: String) -> Dictionary:
	var seq := int(data.get("voucher_seq", 0)) + 1
	data["voucher_seq"] = seq
	var v := {
		"id": "vc_%04d" % seq,
		"species": species,
		"level": level,
		"bundle_id": bundle_id,
		"delivered": false,
		"created_at": int(Time.get_unix_time_from_system())
	}
	var arr: Array = data.get("vouchers", [])
	arr.append(v)
	data["vouchers"] = arr
	dirty = true
	return v

func mark_voucher_delivered(voucher_id: String, farm_save_id: String) -> void:
	for v in data.get("vouchers", []):
		if String(v.get("id", "")) == voucher_id:
			v["delivered"] = true
			v["delivered_to"] = farm_save_id
			v["delivered_at"] = int(Time.get_unix_time_from_system())
			dirty = true
			return

# ---------------------------------------------------------------- FarmSave 索引

func register_farm_save(farm_save_id: String, farm_name: String, day_index: int = 0) -> void:
	if farm_save_id == "":
		return
	var arr: Array = data.get("farm_saves", [])
	for i in arr.size():
		var e: Dictionary = arr[i]
		if String(e.get("farm_save_id", "")) == farm_save_id:
			e["name"] = farm_name
			e["last_day"] = day_index
			e["last_seen"] = int(Time.get_unix_time_from_system())
			arr[i] = e
			data["farm_saves"] = arr
			dirty = true
			return
	arr.append({
		"farm_save_id": farm_save_id,
		"name": farm_name,
		"last_day": day_index,
		"created_at": int(Time.get_unix_time_from_system()),
		"last_seen": int(Time.get_unix_time_from_system())
	})
	data["farm_saves"] = arr
	dirty = true

func farm_saves() -> Array:
	return (data.get("farm_saves", []) as Array).duplicate(true)

# ---------------------------------------------------------------- 调试

func debug_snapshot() -> Dictionary:
	return {
		"profile_id": profile_id(),
		"total_xp": total_xp(),
		"level": stored_level(),
		"events": event_count(),
		"records": reward_records().size(),
		"cosmetics": cosmetics(),
		"vouchers": pending_vouchers().size()
	}