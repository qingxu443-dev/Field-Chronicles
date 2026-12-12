extends Node
## InteriorEnvironment —— D11 室内环境、季节主题与住宅扩建
## 只做「表现 + 轻量交互」：昼夜/天气/季节影响室内环境光与窗景，灯具只改光效不耗燃料；
## 住宅扩建是预设升级（不改墙体编辑），原子扣材料与资金，失败全部回滚。
## 室温/燃料/电力按规格 §3、§8 暂缓，这里不建温度模型，也不给作物或角色加生存惩罚。

signal environment_changed(room_id: String)
signal layout_changed(room_id: String)

const DATA_PATH := "res://data/environment.json"
const LAYOUT_PATH := "res://data/interiors_l2.json"
const BASE_PATH := "res://data/interiors.json"
const SAVE_BLOCK_VERSION := 1
const THEMES := ["spring", "summer", "autumn", "winter"]
const HOUSE_ID := "house"

var lights: Dictionary = {}       # room_id -> {light_id: bool}
var house_level: int = 0

var _cfg: Dictionary = {}
var _layouts: Dictionary = {}     # room_id/layout_id -> 房间字典（interiors.json + interiors_l2.json）
var _loaded := false


func _ready() -> void:
	ensure_loaded()
	if not TimeManager.season_started.is_connected(_on_season_started):
		TimeManager.season_started.connect(_on_season_started)
	if not WeatherManager.weather_changed.is_connected(_on_weather_changed):
		WeatherManager.weather_changed.connect(_on_weather_changed)


func _on_season_started(_season: int) -> void:
	environment_changed.emit("")


func _on_weather_changed() -> void:
	environment_changed.emit("")


# ---------------------------------------------------------------- 装载与重置
func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_load_config()
	_load_layouts()
	reset()


func _load_config() -> void:
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		push_error("[env] 读不到 %s" % DATA_PATH)
		_cfg = {}
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	_cfg = data if typeof(data) == TYPE_DICTIONARY else {}


## 基础布局 + 预设扩建布局都读进来；扩建只换布局，不新建房间 id
func _load_layouts() -> void:
	_layouts = {}
	for path in [BASE_PATH, LAYOUT_PATH]:
		var f := FileAccess.open(String(path), FileAccess.READ)
		if f == null:
			continue
		var data: Variant = JSON.parse_string(f.get_as_text())
		if typeof(data) != TYPE_DICTIONARY:
			continue
		for rid in (data as Dictionary).keys():
			var room: Variant = (data as Dictionary)[rid]
			if typeof(room) == TYPE_DICTIONARY:
				_layouts[String(rid)] = (room as Dictionary).duplicate(true)


func reset() -> void:
	lights = {}
	var defs: Dictionary = _cfg.get("lights", {})
	for room_id in defs.keys():
		var m: Dictionary = {}
		for l in defs[room_id]:
			if typeof(l) == TYPE_DICTIONARY:
				m[String(l.get("id", ""))] = bool(l.get("default_on", true))
		lights[String(room_id)] = m
	house_level = 0
	environment_changed.emit("")


func reset_new_game() -> void:
	reset()


# ---------------------------------------------------------------- 布局（扩建）
## 楼层布局 id：农舍扩建后换成 house_l2，房间 id 始终是 house（存档与交互键不变）
func layout_for(room_id: String) -> String:
	if room_id == HOUSE_ID and house_level >= 1:
		return String(_cfg.get("expansion", {}).get("layout", "house_l2"))
	return room_id


## 当前生效的房间定义（结构检查 / 家具占位都用它，保证扩建后的边界与碰撞一致）
func layout_room(room_id: String) -> Dictionary:
	ensure_loaded()
	if _layouts.is_empty():
		_load_layouts()
	var lid := layout_for(room_id)
	if _layouts.has(lid):
		return (_layouts[lid] as Dictionary).duplicate(true)
	if _layouts.has(room_id):
		return (_layouts[room_id] as Dictionary).duplicate(true)
	return {}


func layout_size(room_id: String) -> Vector2i:
	var r := layout_room(room_id)
	var sz: Array = r.get("size", [20, 11])
	return Vector2i(int(sz[0]), int(sz[1]))


# ---------------------------------------------------------------- 灯具
func light_defs(room_id: String) -> Array:
	var defs: Dictionary = _cfg.get("lights", {})
	var out: Array = []
	for l in defs.get(room_id, []):
		if typeof(l) == TYPE_DICTIONARY:
			out.append((l as Dictionary).duplicate(true))
	return out


func has_light(room_id: String, light_id: String) -> bool:
	for l in light_defs(room_id):
		if String((l as Dictionary).get("id", "")) == light_id:
			return true
	return false


func is_light_on(room_id: String, light_id: String) -> bool:
	var m: Dictionary = lights.get(room_id, {})
	return bool(m.get(light_id, false))


func set_light(room_id: String, light_id: String, on: bool) -> Dictionary:
	if not has_light(room_id, light_id):
		return {"ok": false, "message": "这里没有这盏灯"}
	if not lights.has(room_id):
		lights[room_id] = {}
	var m: Dictionary = lights[room_id]
	var was := bool(m.get(light_id, false))
	m[light_id] = on
	var nm := _light_name(room_id, light_id)
	if was == on:
		return {"ok": true, "on": on, "message": "%s已经%s" % [nm, "亮着" if on else "关着"]}
	environment_changed.emit(room_id)
	return {"ok": true, "on": on, "message": "打开了%s" % nm if on else "关掉了%s" % nm}


## 灯具只改光效，不消耗燃料/电力（规格 §2），也不推进时间
func toggle_light(room_id: String, light_id: String) -> Dictionary:
	return set_light(room_id, light_id, not is_light_on(room_id, light_id))


func lights_summary(room_id: String) -> String:
	var parts: Array = []
	for l in light_defs(room_id):
		var d: Dictionary = l
		var lid := String(d.get("id", ""))
		parts.append("%s%s" % [String(d.get("name", lid)), "开" if is_light_on(room_id, lid) else "关"])
	return "、".join(PackedStringArray(parts)) if not parts.is_empty() else "没有灯具"


func _light_name(room_id: String, light_id: String) -> String:
	for l in light_defs(room_id):
		if String((l as Dictionary).get("id", "")) == light_id:
			return String((l as Dictionary).get("name", light_id))
	return light_id


func light_boost(room_id: String) -> float:
	var boost := 0.0
	for l in light_defs(room_id):
		var d: Dictionary = l
		if is_light_on(room_id, String(d.get("id", ""))):
			boost += float(d.get("boost", 0.0))
	return clampf(boost, 0.0, 0.20)


# ---------------------------------------------------------------- 季节主题（只改视觉）
func theme_of(_room_id: String) -> String:
	return String(THEMES[clampi(int(TimeManager.season), 0, THEMES.size() - 1)])


func theme_name(theme: String = "") -> String:
	var t := theme if theme != "" else theme_of(HOUSE_ID)
	var def: Dictionary = _cfg.get("themes", {}).get(t, {})
	return String(def.get("name", t))


func _theme_color(kind: String) -> Color:
	var def: Dictionary = _cfg.get("themes", {}).get(theme_of(HOUSE_ID), {})
	var arr: Array = def.get(kind, [1.0, 1.0, 1.0])
	if arr.size() < 3:
		return Color(1, 1, 1)
	return Color(float(arr[0]), float(arr[1]), float(arr[2]))


func room_tint() -> Color:
	return _theme_color("room")


## 窗景 / 地毯 / 床品 / 窗帘的季节主题色（没有季节素材时用它做轻微染色，明确是占位做法）
func prop_tint(kind: String) -> Color:
	match kind:
		"rug":
			return _theme_color("rug")
		"bed":
			return _theme_color("bed")
		"curtain":
			return _theme_color("curtain")
		"window":
			return _theme_color("window")
		_:
			return Color(1, 1, 1)


# ---------------------------------------------------------------- 天气
func weather_dim() -> float:
	var dims: Array = _cfg.get("weather", {}).get("dim", [1.0, 0.95, 0.88, 0.8])
	var idx := clampi(int(WeatherManager.weather), 0, dims.size() - 1)
	return float(dims[idx])


func weather_tint() -> Color:
	var tints: Array = _cfg.get("weather", {}).get("tint", [])
	var idx := clampi(int(WeatherManager.weather), 0, maxi(0, tints.size() - 1))
	if tints.is_empty():
		return Color(1, 1, 1)
	var arr: Array = tints[idx]
	if arr.size() < 3:
		return Color(1, 1, 1)
	return Color(float(arr[0]), float(arr[1]), float(arr[2]))


## 窗户只看天气 + 季节，不把室外天气节点搬进室内（规格 §2）
func window_tint() -> Color:
	var t := weather_tint()
	var s := prop_tint("window")
	return Color(clampf(t.r * s.r, 0.0, 1.3), clampf(t.g * s.g, 0.0, 1.3), clampf(t.b * s.b, 0.0, 1.3))


## 室内环境光 = 房间昼夜/壁炉 × 天气 × 季节 + 开着的灯；计算是纯函数，不做每帧更新
func ambient(room_id: String) -> Color:
	var base := RoomStateManager.ambient(room_id)
	var dim := weather_dim()
	var season := room_tint()
	var boost := light_boost(room_id)
	return Color(
		clampf(base.r * dim * season.r + boost, 0.0, 1.3),
		clampf(base.g * dim * season.g + boost, 0.0, 1.3),
		clampf(base.b * dim * season.b + boost, 0.0, 1.3),
		1.0)


# ---------------------------------------------------------------- 住宅扩建（预设升级）
func expansion_plan() -> Dictionary:
	return (_cfg.get("expansion", {}) as Dictionary).duplicate(true)


func material_count(item_id: String) -> int:
	return InventoryManager.count_in("bag", item_id) + InventoryManager.count_in("warehouse", item_id)


## 扩建前的完整评估：等级上限、费用、材料、新边界与通道影响都给 UI 展示
func expansion_status() -> Dictionary:
	var plan := expansion_plan()
	var lvl := house_level
	var max_lvl := int(plan.get("max_level", 1))
	var cost := int(plan.get("money", 0))
	var mats: Array = []
	var mats_ok := true
	var reasons: Array = []
	for m in plan.get("materials", []):
		if typeof(m) != TYPE_DICTIONARY:
			continue
		var md: Dictionary = m
		var iid := String(md.get("item", ""))
		var need := int(md.get("count", 0))
		var have := material_count(iid)
		var ok := have >= need
		if not ok:
			mats_ok = false
		mats.append({"item": iid, "name": InventoryManager.item_name(iid), "need": need, "have": have, "ok": ok})
	if lvl >= max_lvl:
		reasons.append("已经扩建到当前最大规模")
	if EconomyManager.money < cost:
		reasons.append("资金不足：需要 %s" % EconomyManager.format_money(cost))
	if not mats_ok:
		reasons.append("材料不足")
	var size: Array = plan.get("size", [24, 11])
	return {
		"ok": reasons.is_empty(),
		"level": lvl,
		"max_level": max_lvl,
		"name": String(plan.get("name", "东厢扩建")),
		"description": String(plan.get("description", "")),
		"cost": cost,
		"materials": mats,
		"size": size,
		"current_size": [layout_size(HOUSE_ID).x, layout_size(HOUSE_ID).y],
		"layout": String(plan.get("layout", "house_l2")),
		"reasons": reasons,
	}


## 原子扩建：先扣材料 → 再扣钱 → 升级；任一步失败全部还原（不留半截状态）
func upgrade_house() -> Dictionary:
	var st := expansion_status()
	if not bool(st.get("ok", false)):
		var reasons: Array = st.get("reasons", [])
		return {"ok": false, "message": String(reasons[0]) if not reasons.is_empty() else "现在还不能扩建"}
	var removed: Array = []
	for m in st.get("materials", []):
		var md: Dictionary = m
		if not _take_material(String(md.get("item", "")), int(md.get("need", 0)), removed):
			_give_back(removed)
			return {"ok": false, "message": "材料扣除失败，扩建已取消"}
	var cost := int(st.get("cost", 0))
	if cost > 0 and not EconomyManager.spend(cost):
		_give_back(removed)
		return {"ok": false, "message": "资金不足，扩建已取消"}
	house_level = int(st.get("level", 0)) + 1
	var nm := String(st.get("name", "扩建"))
	GameManager.notify("扩建完成：%s" % nm)
	JournalManager.log_event("environment", "house_upgraded", {"a": nm}, HOUSE_ID, true,
		"house_upgrade:%d" % house_level)
	environment_changed.emit(HOUSE_ID)
	layout_changed.emit(HOUSE_ID)
	return {"ok": true, "message": "扩建完成：%s" % nm, "level": house_level, "layout": layout_for(HOUSE_ID)}


## 施工完成的落点：只改房间等级，不扣钱不扣料（材料与金币由施工订单结算）
func apply_expansion(level: int) -> Dictionary:
	var lvl := maxi(level, 1)
	if lvl <= house_level:
		return {"ok": false, "message": "农舍已经是这个规模了", "level": house_level}
	house_level = lvl
	environment_changed.emit(HOUSE_ID)
	layout_changed.emit(HOUSE_ID)
	return {"ok": true, "message": "农舍扩建完成", "level": house_level, "layout": layout_for(HOUSE_ID)}


func _take_material(item_id: String, need: int, removed: Array) -> bool:
	if need <= 0:
		return true
	var left := need
	var from_bag := InventoryManager.remove_from("bag", item_id, mini(left, InventoryManager.count_in("bag", item_id)))
	if from_bag > 0:
		removed.append({"cid": "bag", "item": item_id, "n": from_bag})
		left -= from_bag
	if left > 0:
		var from_wh := InventoryManager.remove_from("warehouse", item_id, mini(left, InventoryManager.count_in("warehouse", item_id)))
		if from_wh > 0:
			removed.append({"cid": "warehouse", "item": item_id, "n": from_wh})
			left -= from_wh
	return left == 0


func _give_back(removed: Array) -> void:
	for r in removed:
		var d: Dictionary = r
		InventoryManager.add_to(String(d.get("cid", "bag")), String(d.get("item", "")), int(d.get("n", 0)))


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"version": SAVE_BLOCK_VERSION,
		"lights": lights.duplicate(true),
		"house_level": house_level,
	}


func deserialize(d: Dictionary) -> void:
	if _cfg.is_empty():
		_load_config()
	reset()
	if typeof(d) != TYPE_DICTIONARY:
		return
	var ls: Dictionary = d.get("lights", {}) if typeof(d.get("lights", {})) == TYPE_DICTIONARY else {}
	for room_id in ls.keys():
		if typeof(ls[room_id]) != TYPE_DICTIONARY:
			continue
		var m: Dictionary = lights.get(String(room_id), {})
		for lid in (ls[room_id] as Dictionary).keys():
			if has_light(String(room_id), String(lid)):
				m[String(lid)] = bool((ls[room_id] as Dictionary)[lid])
		lights[String(room_id)] = m
	house_level = maxi(0, int(d.get("house_level", 0)))
	environment_changed.emit("")
