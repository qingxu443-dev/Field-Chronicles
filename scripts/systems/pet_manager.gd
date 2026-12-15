extends Node
## D9 宠物照料与行为：猫狗是农场生活伙伴，不是生产型动物。
## 设计口径（对齐规格《05｜宠物照料与行为系统》）
##   1. 每只宠物是独立实例：亲密度、饥饿表现、互动冷却、当日次数都不共享。
##   2. 只按低频事件更新：换日、分钟抽样定位。暂停与退出不推进，不做常驻 AI、不做饥饿死亡。
##   3. 喂食只认 data/pets.json 里登记过的宠物食物，且必须先成功扣掉背包物品再谈状态变化。
##   4. 位置是确定性的：由「宠物 ID + 游戏日 + 两小时窗口 + 行为」算出来，存读档都能复现。

signal pet_state_changed(pet_id: String)

const DATA_PATH := "res://data/pets.json"
const INTERIORS_PATH := "res://data/interiors.json"
const SAVE_BLOCK_VERSION := 1

const HANDLE_COOLDOWN := 120      # 抚摸冷却（世界分钟）
const PLAY_COOLDOWN := 90         # 玩耍冷却
const FEED_COOLDOWN := 60         # 喂食冷却
const DAILY_CARE_CAP := 10        # 抚摸 + 玩耍 的每日上限
const AFFECTION_MAX := 100
const HUNGER_MAX := 2             # 2 饱 / 1 还行 / 0 有点饿（只影响文案，不做惩罚）
const NIGHT_START := 22 * 60
const MORNING := 6 * 60
const SPOT_WINDOW_MINUTES := 120  # 位置每两小时换一次

const BEHAVIOR_IDLE := "idle"
const BEHAVIOR_WANDER := "wander"
const BEHAVIOR_REST := "rest"
const BEHAVIOR_FOLLOW := "follow"
const BEHAVIOR_INTERACT := "interact"
const BEHAVIOR_RETURN := "return_home"

var pets: Dictionary = {}         # pet_id -> 运行态
var _defs: Dictionary = {}        # pet_id -> 静态配置
var _order: Array = []
var _foods: Array = []            # [{item, name, for:[species], affection}]
var _cell_cache: Dictionary = {}  # room -> Array[Vector2i]


func _ready() -> void:
	_ensure_ready()
	if not TimeManager.day_started.is_connected(_on_day_started):
		TimeManager.day_started.connect(_on_day_started)


func _ensure_ready() -> void:
	if _defs.is_empty():
		_load_defs()


func _load_defs() -> void:
	_defs.clear()
	_order.clear()
	_foods.clear()
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		push_error("[pet] 读不到 %s" % DATA_PATH)
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(data) != TYPE_DICTIONARY:
		push_error("[pet] pets.json 解析失败")
		return
	var dd: Dictionary = data
	for fd in dd.get("foods", []):
		if typeof(fd) == TYPE_DICTIONARY:
			_foods.append((fd as Dictionary).duplicate(true))
	for p in dd.get("pets", []):
		if typeof(p) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = (p as Dictionary).duplicate(true)
		var pid := String(d.get("id", ""))
		if pid == "":
			continue
		_defs[pid] = d
		_order.append(pid)
		if not pets.has(pid):
			pets[pid] = _default_state(d)
	_register_food_items()


## 宠物食物要能在背包里正常显示：统一物品表里登记一份定义
func _register_food_items() -> void:
	InventoryManager.get_container("bag")   # 先把物品表建出来，避免随后被重建覆盖
	for fd in _foods:
		var conf: Dictionary = fd
		var iid := String(conf.get("item", ""))
		if iid == "":
			continue
		if not InventoryManager.get_def(iid).is_empty():
			continue
		InventoryManager.register_item_def(iid, {
			"name": String(conf.get("name", iid)),
			"type": "feed",
			"icon": 5,
			"price": 8,
			"desc": String(conf.get("desc", "宠物食物")),
		})


func _default_state(d: Dictionary) -> Dictionary:
	return {
		"species": String(d.get("species", "cat")),
		"name": String(d.get("name", "宠物")),
		"sprite": String(d.get("sprite", "")),
		"home": String(d.get("home", "house")),
		"affection": 0,
		"hunger": HUNGER_MAX,
		"hunger_day": -1,
		"care_day": -1,
		"care_today": 0,
		"play_day": -1,
		"last_handle": -100000,
		"last_play": -100000,
		"last_feed": -100000,
		"last_interaction": -1,
		"met": false,
		"rest_override": false,
		"flags": {},
	}


# ---------------------------------------------------------------- 查询
func pet_ids() -> Array:
	_ensure_ready()
	return _order.duplicate()


func has_pet(pet_id: String) -> bool:
	_ensure_ready()
	return _defs.has(pet_id)


func display_name(pet_id: String) -> String:
	_ensure_ready()
	var s: Dictionary = pets.get(pet_id, {})
	return String(s.get("name", pet_id))


func sprite_of(pet_id: String) -> String:
	_ensure_ready()
	var s: Dictionary = pets.get(pet_id, {})
	return String(s.get("sprite", ""))


func species_of(pet_id: String) -> String:
	_ensure_ready()
	var s: Dictionary = pets.get(pet_id, {})
	return String(s.get("species", ""))


func inspect(pet_id: String) -> Dictionary:
	_ensure_ready()
	return (_defs.get(pet_id, {}) as Dictionary).duplicate(true)


## 宠物固定住在自己的家（首期不做跳场景连续跟随，跳场景按「回家」规则处理）
func current_room(pet_id: String) -> String:
	_ensure_ready()
	var d: Dictionary = _defs.get(pet_id, {})
	return String(d.get("home", "house"))


func present_in(room: String) -> Array:
	_ensure_ready()
	var out: Array = []
	for pid in _order:
		if current_room(String(pid)) == room:
			out.append(String(pid))
	return out


func by_action(action_id: String) -> String:
	_ensure_ready()
	for pid in _order:
		var d: Dictionary = _defs[pid]
		if String(d.get("action_id", "")) == action_id:
			return String(pid)
	return ""


func action_id_of(pet_id: String) -> String:
	_ensure_ready()
	var d: Dictionary = _defs.get(pet_id, {})
	return String(d.get("action_id", ""))


# ---------------------------------------------------------------- 行为与位置
func behavior_of(pet_id: String) -> String:
	_ensure_ready()
	var s: Dictionary = pets.get(pet_id, {})
	if bool(s.get("rest_override", false)):
		return BEHAVIOR_REST
	var m := int(TimeManager.total_minutes)
	if m < MORNING or m >= NIGHT_START:
		return BEHAVIOR_REST
	if m % 240 < 180:
		return BEHAVIOR_WANDER
	return BEHAVIOR_IDLE


func behavior_text(pet_id: String) -> String:
	match behavior_of(pet_id):
		BEHAVIOR_REST:
			return "窝着休息"
		BEHAVIOR_WANDER:
			return "在屋里溜达"
		BEHAVIOR_IDLE:
			return "发呆"
		BEHAVIOR_FOLLOW:
			return "跟着你"
		BEHAVIOR_INTERACT:
			return "正和你玩"
		BEHAVIOR_RETURN:
			return "往回走"
	return "发呆"


## 宠物这一刻站哪一格：确定性计算，存读档一致；不占门口两格、不占任何交互物/家具格
func spot_in(pet_id: String, room: String = "") -> Vector2i:
	_ensure_ready()
	if not _defs.has(pet_id):
		return Vector2i(-1, -1)
	var r := room if room != "" else current_room(pet_id)
	if r != current_room(pet_id):
		return Vector2i(-1, -1)
	var cells := _free_cells(r)
	if cells.is_empty():
		return Vector2i(-1, -1)
	if behavior_of(pet_id) == BEHAVIOR_REST:
		var rest := _rest_cell(pet_id)
		if cells.has(rest):
			return rest
		var best: Vector2i = cells[0]
		var bd := 1.0e9
		for c in cells:
			var cell: Vector2i = c
			var d := Vector2(cell).distance_to(Vector2(rest))
			if d < bd:
				bd = d
				best = cell
		return best
	var idx := _spot_index(pet_id, cells.size())
	return cells[idx]


func _rest_cell(pet_id: String) -> Vector2i:
	var d: Dictionary = _defs.get(pet_id, {})
	var c: Array = d.get("rest_cell", [0, 0])
	return Vector2i(int(c[0]), int(c[1]))


func _spot_index(pet_id: String, n: int) -> int:
	if n <= 1:
		return 0
	var bucket := _world_minutes() / SPOT_WINDOW_MINUTES
	var key := "%s|%d|%d|%s" % [pet_id, int(TimeManager.day_index), bucket, behavior_of(pet_id)]
	return abs(hash(key)) % n


## 房间里可以站的格子：排除门口两格、所有配置物件格、已摆放家具格与墙体
func _free_cells(room: String) -> Array:
	if _cell_cache.has(room):
		return _cell_cache[room]
	var out: Array = []
	var f := FileAccess.open(INTERIORS_PATH, FileAccess.READ)
	if f == null:
		return out
	var data: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(data) != TYPE_DICTIONARY or not (data as Dictionary).has(room):
		return out
	var rd: Dictionary = (data as Dictionary)[room]
	var sz: Array = rd.get("size", [20, 11])
	var w := int(sz[0])
	var h := int(sz[1])
	var blocked: Dictionary = {}
	var d: Array = rd.get("door", [int(w / 2) - 1, h - 1])
	var door := Vector2i(int(d[0]), int(d[1]))
	blocked[door] = true
	blocked[door + Vector2i(1, 0)] = true
	for p in rd.get("props", []):
		var item: Dictionary = p
		if String(item.get("action_type", item.get("action", ""))) == "pet":
			# 宠物自己的配置格不再铺静态贴图，允许重新站上去
			continue
		var c: Array = item.get("cell", [0, 0])
		blocked[Vector2i(int(c[0]), int(c[1]))] = true
	for fr in RoomStateManager.furniture_in(room):
		# 宽件（床/沙发/桌）占两格：整件占地都要算挡住，猫不能站在床中间
		for c in RoomStateManager.occupied_cells(fr as Dictionary):
			blocked[c] = true
	for y in range(2, h - 1):
		for x in range(1, w - 1):
			var cell := Vector2i(x, y)
			if blocked.has(cell):
				continue
			out.append(cell)
	_cell_cache[room] = out
	return out


func clear_cell_cache() -> void:
	_cell_cache.clear()


# ---------------------------------------------------------------- 互动
func view(pet_id: String) -> Dictionary:
	_ensure_ready()
	if not pets.has(pet_id):
		return {}
	var s: Dictionary = pets[pet_id]
	var d: Dictionary = _defs.get(pet_id, {})
	var room := current_room(pet_id)
	return {
		"id": pet_id,
		"name": String(s.get("name", "")),
		"species": String(s.get("species", "")),
		"species_name": _species_name(String(s.get("species", ""))),
		"room": room,
		"room_name": NpcManager.room_name(room),
		"affection": int(s.get("affection", 0)),
		"stage": affection_stage(pet_id),
		"hunger_text": hunger_text(pet_id),
		"behavior": behavior_of(pet_id),
		"behavior_text": behavior_text(pet_id),
		"care_left": daily_care_left(pet_id),
		"last_interaction": last_interaction_text(pet_id),
		"bio": String(d.get("bio", "")),
		"foods": food_choices(pet_id),
	}


## 抚摸：短反馈 + 冷却 + 每日上限
func handle(pet_id: String) -> Dictionary:
	var bad := _presence_check(pet_id)
	if not bad.is_empty():
		return bad
	var s: Dictionary = pets[pet_id]
	var nm := String(s.get("name", pet_id))
	var now := _world_minutes()
	var last := int(s.get("last_handle", -100000))
	if now - last < HANDLE_COOLDOWN:
		return _res(false, "PET_COOLDOWN", "%s刚被你摸过，让它缓一会儿（还要 %d 分钟）" % [
			nm, HANDLE_COOLDOWN - (now - last)])
	_refresh_day_counters(pet_id)
	if int(s.get("care_today", 0)) >= DAILY_CARE_CAP:
		return _res(false, "PET_DAILY_CAP", "%s今天已经被你摸得很满足了，明天再来" % nm)
	s["last_handle"] = now
	_add_affection(pet_id, 2)
	_bump_care(pet_id)
	_touch(pet_id, now)
	_mark_met(pet_id)
	JournalManager.log_event("pet", "pet_pet", {"a": nm}, pet_id, false)
	match species_of(pet_id):
		"cat":
			AudioManager.play_sfx("sfx.animal.cat")
		"dog":
			AudioManager.play_sfx("sfx.animal.dog")
		"chicken":
			AudioManager.play_sfx("sfx.animal.chicken")
		_:
			AudioManager.play_sfx("sfx.animal.pet")
	pet_state_changed.emit(pet_id)
	return _res(true, "OK", "你摸了摸%s，%s舒服地眯起眼（亲密度 %s）" % [nm, nm, affection_stage(pet_id)])


## 喂食：只认登记过的宠物食物；先扣物品，扣不到就整笔失败、什么也不改
func feed(pet_id: String, item_id: String = "") -> Dictionary:
	var bad := _presence_check(pet_id)
	if not bad.is_empty():
		return bad
	var s: Dictionary = pets[pet_id]
	var nm := String(s.get("name", pet_id))
	var iid := item_id
	if iid == "":
		iid = _first_available_food(pet_id)
	if iid == "":
		return _res(false, "PET_NO_FOOD", "背包里没有%s能吃的东西（商店有宠物干粮）" % nm)
	var conf := _food_conf(pet_id, iid)
	if conf.is_empty():
		return _res(false, "PET_FOOD_INVALID", "%s不吃%s（只吃登记过的宠物食物）" % [nm, InventoryManager.item_name(iid)])
	var now := _world_minutes()
	var last := int(s.get("last_feed", -100000))
	if now - last < FEED_COOLDOWN:
		return _res(false, "PET_COOLDOWN", "%s刚吃过，别撑着它（还要 %d 分钟）" % [
			nm, FEED_COOLDOWN - (now - last)])
	if InventoryManager.count_in("bag", iid) <= 0:
		return _res(false, "PET_NO_FOOD", "背包里没有%s，什么也没扣" % InventoryManager.item_name(iid))
	var taken := InventoryManager.remove_from("bag", iid, 1)
	if taken < 1:
		return _res(false, "PET_NO_FOOD", "背包里没有%s，什么也没扣" % InventoryManager.item_name(iid))
	# 物品事务成功之后才允许改状态
	s["hunger"] = HUNGER_MAX
	s["last_feed"] = now
	_add_affection(pet_id, int(conf.get("affection", 3)))
	_touch(pet_id, now)
	_mark_met(pet_id)
	var first := not JournalManager.has_dedupe("pet_fed_first:%s" % pet_id)
	if first:
		JournalManager.log_event("pet", "pet_fed_first", {"a": nm}, pet_id, true, "pet_fed_first:%s" % pet_id)
	else:
		JournalManager.log_event("pet", "pet_fed", {"a": nm}, pet_id, false)
	pet_state_changed.emit(pet_id)
	return _res(true, "OK", "%s吃掉了%s（背包 -1）" % [nm, InventoryManager.item_name(iid)])


## 玩耍：只记当日互动标记，不给永久收益
func play(pet_id: String) -> Dictionary:
	var bad := _presence_check(pet_id)
	if not bad.is_empty():
		return bad
	var s: Dictionary = pets[pet_id]
	var nm := String(s.get("name", pet_id))
	var now := _world_minutes()
	var last := int(s.get("last_play", -100000))
	if now - last < PLAY_COOLDOWN:
		return _res(false, "PET_COOLDOWN", "%s玩累了，喘口气再来（还要 %d 分钟）" % [
			nm, PLAY_COOLDOWN - (now - last)])
	_refresh_day_counters(pet_id)
	if int(s.get("care_today", 0)) >= DAILY_CARE_CAP:
		return _res(false, "PET_DAILY_CAP", "今天陪%s玩得够多了，明天继续" % nm)
	s["last_play"] = now
	s["play_day"] = int(TimeManager.day_index)
	_add_affection(pet_id, 1)
	_bump_care(pet_id)
	_touch(pet_id, now)
	_mark_met(pet_id)
	JournalManager.log_event("pet", "pet_played", {"a": nm}, pet_id, false)
	pet_state_changed.emit(pet_id)
	return _res(true, "OK", "你陪%s追了一会儿线团，它高兴得直打转" % nm)


## 让它去休息点 / 起来溜达：只切行为，不再额外消耗
func set_rest(pet_id: String, on: bool) -> Dictionary:
	var bad := _presence_check(pet_id)
	if not bad.is_empty():
		return bad
	var s: Dictionary = pets[pet_id]
	var nm := String(s.get("name", pet_id))
	if bool(s.get("rest_override", false)) == on:
		return _res(true, "OK", "%s本来就在%s" % [nm, "休息点窝着" if on else "屋里溜达"])
	s["rest_override"] = on
	pet_state_changed.emit(pet_id)
	return _res(true, "OK", "%s%s" % [nm, "回窝里趴下了" if on else "抖了抖毛，起身溜达"])


## 商店货架用的宠物食物清单（不依赖当前背包）
func food_items() -> Array:
	_ensure_ready()
	var out: Array = []
	for fd in _foods:
		var conf: Dictionary = fd
		var iid := String(conf.get("item", ""))
		out.append({
			"item": iid,
			"name": String(conf.get("name", iid)),
			"price": int(InventoryManager.get_def(iid).get("price", 8)),
		})
	return out


func food_choices(pet_id: String) -> Array:
	_ensure_ready()
	var out: Array = []
	for fd in _foods:
		var conf: Dictionary = fd
		var for_list: Array = conf.get("for", [])
		if not for_list.has(species_of(pet_id)):
			continue
		var iid := String(conf.get("item", ""))
		out.append({
			"item": iid,
			"name": String(conf.get("name", iid)),
			"count": InventoryManager.count_in("bag", iid),
		})
	return out


# ---------------------------------------------------------------- 亲密度 / 表现
func affection_score(pet_id: String) -> int:
	_ensure_ready()
	var s: Dictionary = pets.get(pet_id, {})
	return int(s.get("affection", 0))


func affection_stage(pet_id: String) -> String:
	var a := affection_score(pet_id)
	if a >= 60:
		return "黏人"
	if a >= 30:
		return "亲近"
	if a >= 10:
		return "熟了"
	return "陌生"


func hunger_text(pet_id: String) -> String:
	_ensure_ready()
	var s: Dictionary = pets.get(pet_id, {})
	match int(s.get("hunger", HUNGER_MAX)):
		0:
			return "有点饿（只是表现，不会有惩罚）"
		1:
			return "还行"
	return "吃饱了"


func daily_care_left(pet_id: String) -> int:
	_ensure_ready()
	_refresh_day_counters(pet_id)
	var s: Dictionary = pets.get(pet_id, {})
	return maxi(0, DAILY_CARE_CAP - int(s.get("care_today", 0)))


func last_interaction_text(pet_id: String) -> String:
	_ensure_ready()
	var s: Dictionary = pets.get(pet_id, {})
	var last := int(s.get("last_interaction", -1))
	if last < 0:
		return "还没怎么打过交道"
	var diff := _world_minutes() - last
	if diff <= 0:
		return "刚刚还在一起"
	if diff < 60:
		return "%d 分钟前刚互动过" % diff
	if diff < 1440:
		return "%d 小时前互动过" % int(diff / 60)
	return "%d 天前互动过" % int(diff / 1440)


func _species_name(sp: String) -> String:
	match sp:
		"cat":
			return "猫"
		"dog":
			return "狗"
	return "宠物"


# ---------------------------------------------------------------- 内部
func _world_minutes() -> int:
	return int(TimeManager.get_world_minutes_total())


func _presence_check(pet_id: String) -> Dictionary:
	_ensure_ready()
	if not pets.has(pet_id):
		return _res(false, "PET_UNKNOWN", "没有这只宠物")
	var s: Dictionary = pets[pet_id]
	if String(s.get("home", "")) == "":
		return _res(false, "PET_UNKNOWN", "这只宠物还没有家")
	return {}


func _food_conf(pet_id: String, item_id: String) -> Dictionary:
	for fd in _foods:
		var conf: Dictionary = fd
		if String(conf.get("item", "")) != item_id:
			continue
		var for_list: Array = conf.get("for", [])
		if for_list.has(species_of(pet_id)):
			return conf
	return {}


func _first_available_food(pet_id: String) -> String:
	for c in food_choices(pet_id):
		var conf: Dictionary = c
		if int(conf.get("count", 0)) > 0:
			return String(conf.get("item", ""))
	return ""


func _add_affection(pet_id: String, amount: int) -> void:
	var s: Dictionary = pets.get(pet_id, {})
	if s.is_empty():
		return
	s["affection"] = clampi(int(s.get("affection", 0)) + amount, 0, AFFECTION_MAX)


func _bump_care(pet_id: String) -> void:
	var s: Dictionary = pets.get(pet_id, {})
	if s.is_empty():
		return
	s["care_today"] = int(s.get("care_today", 0)) + 1


func _touch(pet_id: String, now: int) -> void:
	var s: Dictionary = pets.get(pet_id, {})
	if s.is_empty():
		return
	s["last_interaction"] = now


func _mark_met(pet_id: String) -> void:
	var s: Dictionary = pets.get(pet_id, {})
	if s.is_empty():
		return
	if bool(s.get("met", false)):
		return
	s["met"] = true
	JournalManager.log_event("pet", "pet_met", {"a": String(s.get("name", pet_id))}, pet_id, true,
		"pet_met:%s" % pet_id)


func _refresh_day_counters(pet_id: String) -> void:
	var s: Dictionary = pets.get(pet_id, {})
	if s.is_empty():
		return
	var day := int(TimeManager.day_index)
	if int(s.get("care_day", -1)) != day:
		s["care_day"] = day
		s["care_today"] = 0


func _res(ok: bool, code: String, message: String) -> Dictionary:
	return {"ok": ok, "code": code, "message": message}


# ---------------------------------------------------------------- 低频结算
## 换日：饥饿表现掉一档、当日次数清零、临时休息状态解除。只在真实换日时结算一次。
func _on_day_started(_day_index: int) -> void:
	_ensure_ready()
	var day := int(TimeManager.day_index)
	for pid in _order:
		var id := String(pid)
		var s: Dictionary = pets[id]
		if int(s.get("hunger_day", -1)) != day:
			s["hunger"] = maxi(0, int(s.get("hunger", HUNGER_MAX)) - 1)
			s["hunger_day"] = day
		s["care_day"] = day
		s["care_today"] = 0
		s["rest_override"] = false
		pet_state_changed.emit(id)
	clear_cell_cache()


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	_ensure_ready()
	return {
		"version": SAVE_BLOCK_VERSION,
		"pets": pets.duplicate(true),
	}


func deserialize(d: Dictionary) -> void:
	_ensure_ready()
	for pid in _order:
		var id := String(pid)
		pets[id] = _default_state(_defs[id])
	if typeof(d) != TYPE_DICTIONARY:
		return
	var src: Dictionary = d.get("pets", {}) if typeof(d.get("pets", {})) == TYPE_DICTIONARY else {}
	for k in src:
		var id := String(k)
		if not pets.has(id) or typeof(src[k]) != TYPE_DICTIONARY:
			continue
		var raw: Dictionary = src[k]
		var s: Dictionary = pets[id]
		s["affection"] = clampi(int(raw.get("affection", 0)), 0, AFFECTION_MAX)
		s["hunger"] = clampi(int(raw.get("hunger", HUNGER_MAX)), 0, HUNGER_MAX)
		s["hunger_day"] = int(raw.get("hunger_day", -1))
		s["care_day"] = int(raw.get("care_day", -1))
		s["care_today"] = maxi(0, int(raw.get("care_today", 0)))
		s["play_day"] = int(raw.get("play_day", -1))
		s["last_handle"] = int(raw.get("last_handle", -100000))
		s["last_play"] = int(raw.get("last_play", -100000))
		s["last_feed"] = int(raw.get("last_feed", -100000))
		s["last_interaction"] = int(raw.get("last_interaction", -1))
		s["met"] = bool(raw.get("met", false))
		s["rest_override"] = bool(raw.get("rest_override", false))
		if typeof(raw.get("flags", {})) == TYPE_DICTIONARY:
			s["flags"] = (raw.get("flags", {}) as Dictionary).duplicate(true)
	clear_cell_cache()


func reset_new_game() -> void:
	_ensure_ready()
	pets.clear()
	for pid in _order:
		pets[String(pid)] = _default_state(_defs[String(pid)])
	clear_cell_cache()
