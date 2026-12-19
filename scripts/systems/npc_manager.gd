extends Node
## NpcManager —— D7 NPC 基础生活
## 依据《02｜NPC 日常、对话与关系系统规格》：
##   身份（npc_id / 显示名 / 立绘 / 方言档案）→ 日程（按时间段换地点）→ 条件对话（选项效果由本服务校验并执行）
##   → 关系阶段（只有一次性事件与委托给分，重复对话不加分）→ 简单委托（库存事务交付、奖励幂等）→ 存档。
## 约束：
##   · 对话文本永远不直接改库存/资金，选项效果一律经 InventoryManager / EconomyManager。
##   · 委托交付先全量校验再扣除，失败不扣物品；奖励只结算一次。
##   · 日程只按「世界分钟」推导，不逐分钟寻路；读档后按时间重建，保证位置确定。
##   · 角色的身份与关系状态存在本节点，不挂在场景节点上，场景重建不会丢。

signal npc_state_changed(npc_id: String)
signal dialogue_changed(npc_id: String)
signal quest_changed(quest_id: String, state: String)
## D8：一次性对话真正谈完（供日记记录「重要对话」，下方 dialogue_changed 只管面板刷新）
signal dialogue_completed(npc_id: String, dialogue_id: String)

const NPCS_PATH := "res://data/npcs.json"
const DIALOGUES_PATH := "res://data/dialogues.json"
const QUESTS_PATH := "res://data/quests.json"
const TOWN_COMMISSIONS_PATH := "res://data/town_commissions.json"
const CYCLE_PREFIX := "cycle_"
const CYCLE_REF := "cycle:"
const CYCLE_GROUP_PREFIX := "cycle_g_"
const CYCLE_GROUP_REF := "cycle_group:"

const STAGE_NAMES := ["陌生", "眼熟", "熟络", "亲近", "家人"]
## 关系阶段按 0–100 分五段：0–19 / 20–39 / 40–59 / 60–79 / 80–100
const STAGE_MIN := [0, 20, 40, 60, 80]
const FAMILY_TYPE := "family_parent"
## 家庭身份不随分值消失：低分只表达「关系紧张」，不回到陌生人
const FAMILY_STAGE_TEXT := ["关系紧张", "有些疏远", "相处平常", "亲近的家人", "非常亲近的家人"]
const OTHER_STAGE_TEXT := ["刚认识", "眼熟", "熟络", "亲近", "信赖"]
const FAMILY_STAGE_ID := ["strained", "distant", "familiar", "close_family", "deeply_close"]
const OTHER_STAGE_ID := ["new_acquaintance", "acquaintance", "familiar", "close", "trusted"]
const ROOM_NAMES := {"house": "农舍", "warehouse": "仓库", "shop": "种子商店", "workshop": "工坊", "storage": "储藏室", "workroom": "工作间"}

const QUEST_AVAILABLE := "AVAILABLE"
const QUEST_ACCEPTED := "ACCEPTED"
const QUEST_IN_PROGRESS := "IN_PROGRESS"
const QUEST_COMPLETED := "COMPLETED"
const QUEST_EXPIRED := "EXPIRED"
const QUEST_CANCELLED := "CANCELLED"

const STATE_VERSION := 2
const SCHEDULE_STEP := 30

var npc_defs: Dictionary = {}
var dialogue_defs: Array = []
var quest_defs: Dictionary = {}
## 04 号规格二期：周期性居民委托模板（不写进 quests.json，实例按世界日派生）
var commission_defs: Dictionary = {}
## v1.61.0：每个常驻 NPC 一个模板组，组内按周期轮换，组员模板再从物品池抽需求
var commission_groups: Dictionary = {}
var npc_state: Dictionary = {}
var quest_state: Dictionary = {}
## 当前打开的对话（UI 只读它，不自己拼对话内容）
var pending: Dictionary = {}

var _room_cache: Dictionary = {}
var _last_update: int = -100000
var _loaded := false


func _ready() -> void:
	ensure_loaded()
	refresh_schedule(true)
	if not TimeManager.minute_advanced.is_connected(_on_minute_advanced):
		TimeManager.minute_advanced.connect(_on_minute_advanced)
	if not TimeManager.day_started.is_connected(_on_day_started):
		TimeManager.day_started.connect(_on_day_started)


# ---------------------------------------------------------------- 装载
func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var n: Variant = _read_json(NPCS_PATH)
	if typeof(n) == TYPE_DICTIONARY:
		npc_defs = n
	var d: Variant = _read_json(DIALOGUES_PATH)
	if typeof(d) == TYPE_ARRAY:
		dialogue_defs = d
	var q: Variant = _read_json(QUESTS_PATH)
	if typeof(q) == TYPE_DICTIONARY:
		var raw: Dictionary = q
		# v2 起是 {version, quests:{...}}；老存档格式是平铺的 quest_id -> def，两种都认
		if typeof(raw.get("quests", null)) == TYPE_DICTIONARY:
			quest_defs = raw["quests"]
		else:
			quest_defs = raw
	var c: Variant = _read_json(TOWN_COMMISSIONS_PATH)
	if typeof(c) == TYPE_DICTIONARY:
		var cdefs: Variant = (c as Dictionary).get("templates", {})
		if typeof(cdefs) == TYPE_DICTIONARY:
			commission_defs = cdefs
		var cgroups: Variant = (c as Dictionary).get("groups", {})
		if typeof(cgroups) == TYPE_DICTIONARY:
			commission_groups = cgroups


func _read_json(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("[npc] 读不到 %s" % path)
		return null
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed


func has_npc(npc_id: String) -> bool:
	ensure_loaded()
	return npc_defs.has(npc_id)


func npc_ids() -> Array:
	ensure_loaded()
	return npc_defs.keys()


func display_name(npc_id: String) -> String:
	return String((npc_defs.get(npc_id, {}) as Dictionary).get("display_name", npc_id))


func sprite_of(npc_id: String) -> String:
	return String((npc_defs.get(npc_id, {}) as Dictionary).get("sprite", ""))


func spot_in(npc_id: String, room_id: String) -> Vector2i:
	var spots: Dictionary = (npc_defs.get(npc_id, {}) as Dictionary).get("spots", {})
	var c: Array = spots.get(room_id, [])
	if c.size() < 2:
		return Vector2i(-1, -1)
	return Vector2i(int(c[0]), int(c[1]))


# ---------------------------------------------------------------- 日程
func minutes_of_day() -> int:
	return TimeManager.total_minutes


func schedule_entry(npc_id: String, minute_of_day: int) -> Dictionary:
	var def: Dictionary = npc_defs.get(npc_id, {})
	for e in def.get("schedule", []):
		var item: Dictionary = e
		var f := int(item.get("from", 0))
		var t := int(item.get("to", 0))
		if f <= t:
			if minute_of_day >= f and minute_of_day < t:
				return item
		elif minute_of_day >= f or minute_of_day < t:
			return item
	return {}


func current_room(npc_id: String) -> String:
	var e := schedule_entry(npc_id, minutes_of_day())
	if e.is_empty():
		return String((npc_defs.get(npc_id, {}) as Dictionary).get("home_room", ""))
	return String(e.get("room", ""))


# ---------------------------------------------------------------- 室外（村镇）日程
## Alderbrook 01 §5：室内沿用 room，室外补 map_id + anchor_id，不复制第二套日程引擎。
## 时段语义与室内一致（from<=to 单段；from>to 跨零点）。
func town_schedule_entry(npc_id: String, minute_of_day: int) -> Dictionary:
	var def: Dictionary = npc_defs.get(npc_id, {})
	for e in def.get("town_schedule", []):
		var item: Dictionary = e
		var f := int(item.get("from", 0))
		var t := int(item.get("to", 0))
		if f <= t:
			if minute_of_day >= f and minute_of_day < t:
				return item
		elif minute_of_day >= f or minute_of_day < t:
			return item
	return {}


## 当前世界时间下，这个人是否在村镇（在村镇地图上就该有可见节点）
func town_present(npc_id: String) -> bool:
	if not has_npc(npc_id):
		return false
	var e := town_schedule_entry(npc_id, minutes_of_day())
	if e.is_empty():
		return false
	return String(e.get("map", "")) == "alderbrook_town"


func town_anchor(npc_id: String) -> String:
	var e := town_schedule_entry(npc_id, minutes_of_day())
	return String(e.get("anchor", ""))


func town_activity(npc_id: String) -> String:
	var e := town_schedule_entry(npc_id, minutes_of_day())
	return String(e.get("activity", "待着"))


## 室外对话：不按房间判定在场，改按「当前时段该在村镇」判定；
## 对话选段、关系、冷却、幂等全部复用既有 talk 逻辑，避免两套规则打架。
func talk_outdoor(npc_id: String) -> Dictionary:
	ensure_loaded()
	if not has_npc(npc_id):
		return {"ok": false, "code": "NPC_UNKNOWN", "message": "这里没有这个人。"}
	if not town_present(npc_id):
		var def: Dictionary = _npc_def(npc_id)
		var where := String(def.get("home_room", ""))
		return {"ok": false, "code": "NPC_ABSENT",
			"message": "%s这会儿不在广场，晚点再来。" % display_name(npc_id)}
	var d := pick_dialogue(npc_id)
	if d.is_empty():
		return {"ok": false, "code": "NO_DIALOGUE",
			"message": "%s：「这会儿没什么要说的，晚点再来吧。」" % display_name(npc_id)}
	var dlines := _dialogue_lines(d)
	pending = {
		"npc_id": npc_id,
		"dialogue_id": String(d.get("id", "")),
		"display_name": display_name(npc_id),
		"lines": dlines,
		"choices": d.get("choices", []),
		"repeat": String(d.get("repeat", "always")),
		"activity": town_activity(npc_id),
	}
	dialogue_changed.emit(npc_id)
	var first := ""
	var lines: Array = dlines
	if not lines.is_empty():
		first = String(lines[0])
	return {"ok": true, "code": "OK", "message": first, "payload": pending.duplicate(true)}


func current_activity(npc_id: String) -> String:
	var e := schedule_entry(npc_id, minutes_of_day())
	return String(e.get("activity", "待着"))


func room_name(room_id: String) -> String:
	return String(ROOM_NAMES.get(room_id, room_id))


## NPC 是否在这一间房里；不在就给出可信理由（不显示成可对话）
func presence_check(npc_id: String, room_id: String) -> Dictionary:
	if not has_npc(npc_id):
		return {"ok": false, "code": "NPC_UNKNOWN", "reason": "这里没有这个人。"}
	var cur := current_room(npc_id)
	if cur != room_id:
		var where := room_name(cur)
		return {"ok": false, "code": "NPC_ABSENT",
			"reason": "%s现在在%s，这里找不到人。" % [display_name(npc_id), where]}
	return {"ok": true, "code": "OK", "reason": ""}


func present_in(room_id: String) -> Array:
	ensure_loaded()
	var out: Array = []
	for id in npc_defs.keys():
		if current_room(String(id)) == room_id:
			out.append(String(id))
	return out


## 低频刷新：每 30 世界分钟检查一次日程，变动才发信号（避免逐分钟开销）
func refresh_schedule(force: bool = false) -> void:
	ensure_loaded()
	var changed: Array = []
	for id in npc_defs.keys():
		var key := String(id)
		var room := current_room(key)
		if force or String(_room_cache.get(key, "")) != room:
			_room_cache[key] = room
			changed.append(key)
	_last_update = TimeManager.world_minutes_total
	for key in changed:
		npc_state_changed.emit(String(key))


func _on_minute_advanced(total: int) -> void:
	if total - _last_update >= SCHEDULE_STEP:
		refresh_schedule(false)


func _on_day_started(day_index: int) -> void:
	refresh_schedule(true)
	_expire_cycle_quests(int(day_index))


# ---------------------------------------------------------------- 状态
func _npc_def(npc_id: String) -> Dictionary:
	return npc_defs.get(npc_id, {}) if typeof(npc_defs.get(npc_id, {})) == TYPE_DICTIONARY else {}


## 新状态只从「静态定义」取初值：父母 70/亲近家人，许禾 10/初识。
## 已有状态一律不覆盖，保证读档不重置关系。
func _ensure_state(npc_id: String) -> Dictionary:
	if not npc_state.has(npc_id):
		var def := _npc_def(npc_id)
		npc_state[npc_id] = {
			"rel": clampi(int(def.get("initial_relationship", 0)), 0, 100),
			"type": String(def.get("relationship_type", "acquaintance")),
			"family_role": String(def.get("family_role", "")),
			"completed": [],
			"flags": (def.get("initial_flags", []) as Array).duplicate(),
			"events": {},
			"last_talk": -100000,
			"cooldowns": {},
		}
	return npc_state[npc_id]


## 旧档/外部状态补齐：只补缺失的身份字段与家庭初始标记，不改已有分值
func _normalize_state(npc_id: String, st: Dictionary) -> void:
	var def := _npc_def(npc_id)
	if not st.has("type") or String(st.get("type", "")) == "":
		st["type"] = String(def.get("relationship_type", "acquaintance"))
	if not st.has("family_role") or String(st.get("family_role", "")) == "":
		st["family_role"] = String(def.get("family_role", ""))
	if not st.has("events") or typeof(st["events"]) != TYPE_DICTIONARY:
		st["events"] = {}
	if String(st.get("type", "")) == FAMILY_TYPE:
		var flags: Array = st.get("flags", [])
		for f in def.get("initial_flags", []):
			if not flags.has(String(f)):
				flags.append(String(f))
		st["flags"] = flags
	st["rel"] = clampi(int(st.get("rel", 0)), 0, 100)


func relationship_score(npc_id: String) -> int:
	return int(_ensure_state(npc_id).get("rel", 0))


func relationship_type(npc_id: String) -> String:
	return String(_ensure_state(npc_id).get("type", "acquaintance"))


func is_family(npc_id: String) -> bool:
	return relationship_type(npc_id) == FAMILY_TYPE


func family_role(npc_id: String) -> String:
	return String(_ensure_state(npc_id).get("family_role", ""))


## 稳定的关系阶段 ID（存档/条件判断用），不因显示文案变化
func relationship_stage_id(npc_id: String) -> String:
	var i := relationship_stage(npc_id)
	var table: Array = FAMILY_STAGE_ID if is_family(npc_id) else OTHER_STAGE_ID
	return String(table[clampi(i, 0, table.size() - 1)])


func relationship_stage(npc_id: String) -> int:
	var score := relationship_score(npc_id)
	var stage := 0
	for i in STAGE_MIN.size():
		if score >= int(STAGE_MIN[i]):
			stage = i
	return stage


func relationship_text(npc_id: String) -> String:
	var i := relationship_stage(npc_id)
	if is_family(npc_id):
		return String(FAMILY_STAGE_TEXT[clampi(i, 0, FAMILY_STAGE_TEXT.size() - 1)])
	return String(OTHER_STAGE_TEXT[clampi(i, 0, OTHER_STAGE_TEXT.size() - 1)])


func has_flag(npc_id: String, flag: String) -> bool:
	return (_ensure_state(npc_id).get("flags", []) as Array).has(flag)


func dialogue_done(npc_id: String, dialogue_id: String) -> bool:
	return (_ensure_state(npc_id).get("completed", []) as Array).has(dialogue_id)


## 只由一次性事件/委托加分；调用方只应是 effects 与委托结算
func _add_relationship(npc_id: String, amount: int) -> void:
	if amount <= 0:
		return
	var st := _ensure_state(npc_id)
	var before := relationship_stage(npc_id)
	st["rel"] = clampi(int(st.get("rel", 0)) + amount, 0, 100)
	var after := relationship_stage(npc_id)
	if after != before:
		GameManager.notify("%s对你的态度：%s" % [display_name(npc_id), relationship_text(npc_id)])
	npc_state_changed.emit(npc_id)


## 关系事件：必须带唯一 event_id，幂等；同一事件只结算一次
func has_event_been_applied(npc_id: String, event_id: String) -> bool:
	var ev: Dictionary = _ensure_state(npc_id).get("events", {})
	return bool(ev.get(event_id, false))


func apply_relationship_event(npc_id: String, event_id: String, delta: int, _reason: String = "") -> Dictionary:
	if event_id == "":
		return {"ok": false, "code": "INVALID_EVENT", "message": "未定义的关系事件"}
	if has_event_been_applied(npc_id, event_id):
		return {"ok": false, "code": "DUPLICATE_EVENT", "message": "这件事已经结算过了"}
	if not has_npc(npc_id):
		return {"ok": false, "code": "INVALID_NPC", "message": "没有这个人物"}
	var st := _ensure_state(npc_id)
	if is_family(npc_id) and delta > 0:
		delta = int(float(delta) * 1.0)  # 家庭关系同样走 0–100，不额外加成
	_add_relationship(npc_id, delta)
	(st["events"] as Dictionary)[event_id] = true
	npc_state_changed.emit(npc_id)
	return {"ok": true, "code": "OK", "score": relationship_score(npc_id), "message": ""}


# ---------------------------------------------------------------- 对话
## 条件：日期/时段/季节/天气/标记/物品/委托状态
func _conditions_met(cond: Dictionary, npc_id: String = "") -> bool:
	if cond.is_empty():
		return true
	if cond.has("season"):
		# JSON 里的季节是浮点数（0.0），必须按整数比较，不能直接用 has(int)
		var seasons: Array = cond["season"]
		var season_hit := false
		for s in seasons:
			if int(s) == int(TimeManager.season):
				season_hit = true
				break
		if not season_hit:
			return false
	if cond.has("hour_from") and minutes_of_day() < int(cond["hour_from"]):
		return false
	if cond.has("hour_to") and minutes_of_day() >= int(cond["hour_to"]):
		return false
	if cond.has("min_day") and int(TimeManager.day_index) < int(cond["min_day"]):
		return false
	if cond.has("weather"):
		if WeatherManager.get_weather_name() != String(cond["weather"]):
			return false
	if cond.has("flags"):
		var owner := String(cond.get("npc", ""))
		for f in cond["flags"]:
			if owner != "" and not has_flag(owner, String(f)):
				return false
	if cond.has("has_item"):
		var hi: Dictionary = cond["has_item"]
		if InventoryManager.get_count(String(hi.get("item", ""))) < int(hi.get("count", 1)):
			return false
	if cond.has("dialogue_done") and npc_id != "":
		var dd := String(cond["dialogue_done"])
		if not dialogue_done(npc_id, dd):
			return false
	if cond.has("quest_available"):
		# 支持 "cycle:<模板>" 引用：按当前世界日解析成这一期的实例 id
		var qid := resolve_quest_ref(String(cond["quest_available"]))
		if quest_state_of(qid) != QUEST_AVAILABLE:
			return false
	if cond.has("quest_ready"):
		# 主线用：目标没做完之前，父母只会催你，不会收下
		if not quest_ready(resolve_quest_ref(String(cond["quest_ready"]))):
			return false
	if cond.has("quest_state"):
		var qs: Dictionary = cond["quest_state"]
		var qid2 := resolve_quest_ref(String(qs.get("quest", "")))
		var allowed: Array = qs.get("state", [])
		if not allowed.has(quest_state_of(qid2)):
			return false
	return true


func _cooldown_ready(npc_id: String, d: Dictionary, now: int) -> bool:
	var cd := int(d.get("cooldown", 0))
	if cd <= 0:
		return true
	var st := _ensure_state(npc_id)
	var last := int((st.get("cooldowns", {}) as Dictionary).get(String(d.get("id", "")), -100000))
	return now - last >= cd


## 对话文案里的 {item}/{count}：按这段对话引用的周期委托（组或模板）当期的真实需求替换，
## 这样一条通用文案能覆盖同组轮换出来的不同物品。
func _dialogue_lines(d: Dictionary) -> Array:
	var src: Array = d.get("lines", [])
	var qdef := _dialogue_cycle_def(d)
	if qdef.is_empty():
		return src
	var item_id := String(qdef.get("item_id", ""))
	var count := int(qdef.get("count", 0))
	if item_id == "" or count <= 0:
		return src
	var out: Array = []
	var title := String(qdef.get("title", ""))
	for raw in src:
		var line := _fill_cycle_tokens(String(raw), item_id, count)
		out.append(line.replace("{title}", title))
	return out


func _dialogue_cycle_def(d: Dictionary) -> Dictionary:
	var cond: Variant = d.get("conditions", {})
	var refs: Array = []
	if typeof(cond) == TYPE_DICTIONARY:
		for key in ["quest_available", "quest_ready"]:
			if (cond as Dictionary).has(key):
				refs.append(String((cond as Dictionary)[key]))
		var qs: Variant = (cond as Dictionary).get("quest_state", {})
		if typeof(qs) == TYPE_DICTIONARY and (qs as Dictionary).has("quest"):
			refs.append(String((qs as Dictionary)["quest"]))
	for raw_choice in d.get("choices", []):
		if typeof(raw_choice) != TYPE_DICTIONARY:
			continue
		for raw_eff in (raw_choice as Dictionary).get("effects", []):
			if typeof(raw_eff) == TYPE_DICTIONARY and (raw_eff as Dictionary).has("quest"):
				refs.append(String((raw_eff as Dictionary)["quest"]))
	for ref in refs:
		if not String(ref).begins_with("cycle"):
			continue
		var qdef := quest_def(resolve_quest_ref(String(ref)))
		if not qdef.is_empty():
			return qdef
	return {}


func pick_dialogue(npc_id: String) -> Dictionary:
	var now := TimeManager.world_minutes_total
	var best: Dictionary = {}
	var best_priority := -100000
	for d in dialogue_defs:
		var item: Dictionary = d
		if String(item.get("npc", "")) != npc_id:
			continue
		var did := String(item.get("id", ""))
		var once := String(item.get("repeat", "always")) == "once"
		if once and dialogue_done(npc_id, did):
			continue
		if not _conditions_met(item.get("conditions", {}), npc_id):
			continue
		if not _cooldown_ready(npc_id, item, now):
			continue
		var p := int(item.get("priority", 0))
		if p > best_priority:
			best_priority = p
			best = item
	return best


## 打开对话：只做在场校验与选段，不改任何世界状态
func talk(npc_id: String, room_id: String) -> Dictionary:
	ensure_loaded()
	var p := presence_check(npc_id, room_id)
	if not bool(p.get("ok", false)):
		return {"ok": false, "code": String(p.get("code", "NPC_ABSENT")), "message": String(p.get("reason", "对方没空理你"))}
	var d := pick_dialogue(npc_id)
	if d.is_empty():
		return {"ok": false, "code": "NO_DIALOGUE",
			"message": "%s：「这会儿没什么要说的，晚点再来吧。」" % display_name(npc_id)}
	var dlines := _dialogue_lines(d)
	pending = {
		"npc_id": npc_id,
		"dialogue_id": String(d.get("id", "")),
		"display_name": display_name(npc_id),
		"lines": dlines,
		"choices": d.get("choices", []),
		"repeat": String(d.get("repeat", "always")),
		"activity": current_activity(npc_id),
	}
	dialogue_changed.emit(npc_id)
	return {"ok": true, "code": "OK", "message": String(dlines[0] if not dlines.is_empty() else ""),
		"payload": pending.duplicate(true)}


## 选项：先校验，再由服务层执行效果；once 对话第二次点击直接拒绝（幂等）
func choose(npc_id: String, choice_index: int) -> Dictionary:
	if pending.is_empty() or String(pending.get("npc_id", "")) != npc_id:
		return {"ok": false, "code": "NO_DIALOGUE", "message": "对话已经结束了。"}
	var choices: Array = pending.get("choices", [])
	if choice_index < 0 or choice_index >= choices.size():
		return {"ok": false, "code": "BAD_CHOICE", "message": "没有这个选项。"}
	var did := String(pending.get("dialogue_id", ""))
	if String(pending.get("repeat", "always")) == "once" and dialogue_done(npc_id, did):
		return {"ok": false, "code": "ALREADY_DONE", "message": "%s已经说过这件事了。" % display_name(npc_id)}
	var choice: Dictionary = choices[choice_index]
	var texts: Array = []
	for e in choice.get("effects", []):
		var r := _apply_effect(npc_id, e)
		if not bool(r.get("ok", false)):
			return {"ok": false, "code": String(r.get("code", "EFFECT_FAILED")), "message": String(r.get("message", "没办成"))}
		if String(r.get("text", "")) != "":
			texts.append(String(r.get("text", "")))
	var st := _ensure_state(npc_id)
	if String(pending.get("repeat", "always")) == "once":
		var done: Array = st.get("completed", [])
		if not done.has(did):
			done.append(did)
		st["completed"] = done
	var pending_repeat := String(pending.get("repeat", "always"))
	var cds: Dictionary = st.get("cooldowns", {})
	cds[did] = TimeManager.world_minutes_total
	st["cooldowns"] = cds
	st["last_talk"] = TimeManager.world_minutes_total
	pending = {}
	dialogue_changed.emit(npc_id)
	if String(pending_repeat) == "once":
		dialogue_completed.emit(npc_id, did)
	return {"ok": true, "code": "OK", "message": "；".join(texts) if not texts.is_empty() else "说完了。"}


func _apply_effect(npc_id: String, e: Dictionary) -> Dictionary:
	var t := String(e.get("type", ""))
	match t:
		"money":
			var n := int(e.get("amount", 0))
			if n <= 0:
				return {"ok": false, "code": "BAD_EFFECT", "message": "奖励数值不合法"}
			EconomyManager.earn(n)
			return {"ok": true, "text": "得到 %d 金" % n}
		"item":
			var item_id := String(e.get("item", ""))
			var count := int(e.get("count", 1))
			if count <= 0 or InventoryManager.add_item(item_id, count) <= 0:
				return {"ok": false, "code": "ITEM_FAILED", "message": "背包放不下东西"}
			return {"ok": true, "text": "得到 %s ×%d" % [InventoryManager.item_name(item_id), count]}
		"flag":
			var st := _ensure_state(npc_id)
			var flags: Array = st.get("flags", [])
			if not flags.has(String(e.get("flag", ""))):
				flags.append(String(e.get("flag", "")))
			st["flags"] = flags
			npc_state_changed.emit(npc_id)
			return {"ok": true, "text": ""}
		"relationship":
			_add_relationship(npc_id, int(e.get("amount", 0)))
			return {"ok": true, "code": "OK", "text": ""}
		"open_shop":
			InteractionRouter.open_panel("shop")
			return {"ok": true, "code": "OK", "text": "打开了商店"}
		"accept_quest":
			var q := accept_quest(resolve_quest_ref(String(e.get("quest", ""))))
			return {"ok": bool(q.get("ok", false)), "code": String(q.get("code", "")),
				"message": String(q.get("message", "")), "text": String(q.get("message", ""))}
		"deliver_quest":
			var dq := deliver_quest(resolve_quest_ref(String(e.get("quest", ""))))
			return {"ok": bool(dq.get("ok", false)), "code": String(dq.get("code", "")),
				"message": String(dq.get("message", "")), "text": String(dq.get("message", ""))}
		_:
			return {"ok": false, "code": "BAD_EFFECT", "message": "未知的对话效果：%s" % t}


# ---------------------------------------------------------------- 委托
func quest_def(quest_id: String) -> Dictionary:
	ensure_loaded()
	if quest_defs.has(quest_id):
		return quest_defs.get(quest_id, {})
	return cycle_quest_def(quest_id)


## 解析对话/条件里的委托引用："cycle:<模板>" → 当前世界日对应的实例 id；普通 id 原样返回
func resolve_quest_ref(ref: String) -> String:
	if ref.begins_with(CYCLE_GROUP_REF):
		return cycle_group_instance_id(ref.substr(CYCLE_GROUP_REF.length()))
	if not ref.begins_with(CYCLE_REF):
		return ref
	return cycle_instance_id(ref.substr(CYCLE_REF.length()))


## 某个模板在指定世界日（默认今天）的实例 id：cycle_<模板>_<周期序号>
func cycle_instance_id(template_id: String, day: int = -1) -> String:
	ensure_loaded()
	if not commission_defs.has(template_id):
		return ""
	var tpl: Dictionary = commission_defs[template_id]
	var period := maxi(1, int(tpl.get("period_days", 7)))
	var d := TimeManager.day_index if day < 0 else day
	return "%s%s_%d" % [CYCLE_PREFIX, template_id, int(d) / period]


## 周期实例定义：从模板复制，并补上 id / deadline_day（过了这天不能接也不能交）
func cycle_group_instance_id(group_id: String, day: int = -1) -> String:
	ensure_loaded()
	if not commission_groups.has(group_id):
		return ""
	var g: Dictionary = commission_groups[group_id]
	var period := maxi(1, int(g.get("period_days", 7)))
	var d := TimeManager.day_index if day < 0 else day
	return "%s%s_%d" % [CYCLE_GROUP_PREFIX, group_id, int(d) / period]


func cycle_quest_def(quest_id: String) -> Dictionary:
	ensure_loaded()
	if quest_id.begins_with(CYCLE_GROUP_PREFIX):
		return _cycle_group_quest_def(quest_id)
	if not quest_id.begins_with(CYCLE_PREFIX):
		return {}
	var cut := quest_id.rfind("_")
	if cut <= CYCLE_PREFIX.length() - 1:
		return {}
	var tpl_id := quest_id.substr(CYCLE_PREFIX.length(), cut - CYCLE_PREFIX.length())
	var block_s := quest_id.substr(cut + 1)
	if not block_s.is_valid_int() or not commission_defs.has(tpl_id):
		return {}
	var block := int(block_s)
	var tpl: Dictionary = commission_defs[tpl_id]
	var def := _resolve_cycle_template(tpl_id, block)
	if def.is_empty():
		return {}
	var period := maxi(1, int(tpl.get("period_days", 7)))
	var duration := maxi(1, int(tpl.get("duration_days", 5)))
	def["id"] = quest_id
	def["kind"] = "town_cycle"
	def["template_id"] = tpl_id
	def["block"] = block
	def["start_day"] = block * period
	def["deadline_day"] = block * period + duration - 1
	return def


func _cycle_group_quest_def(quest_id: String) -> Dictionary:
	var cut := quest_id.rfind("_")
	if cut <= CYCLE_GROUP_PREFIX.length() - 1:
		return {}
	var gid := quest_id.substr(CYCLE_GROUP_PREFIX.length(), cut - CYCLE_GROUP_PREFIX.length())
	var block_s := quest_id.substr(cut + 1)
	if not block_s.is_valid_int() or not commission_groups.has(gid):
		return {}
	var g: Dictionary = commission_groups[gid]
	var ids: Array = g.get("templates", [])
	if ids.is_empty():
		return {}
	var block := int(block_s)
	var idx := _cycle_pick(block, int(g.get("rotate", 0)), ids.size())
	var tpl_id := String(ids[idx])
	var def := _resolve_cycle_template(tpl_id, block)
	if def.is_empty():
		return {}
	var period := maxi(1, int(g.get("period_days", 7)))
	var duration := maxi(1, int(g.get("duration_days", 5)))
	def["id"] = quest_id
	def["kind"] = "town_cycle"
	def["template_id"] = tpl_id
	def["group"] = gid
	def["block"] = block
	def["start_day"] = block * period
	def["deadline_day"] = block * period + duration - 1
	return def


## 把模板 + 周期号解析成一份「这一期到底要什么」的定义。
## 全程确定性：只依赖模板名、周期号、季节与 min_day，不读会中途变化的玩家状态，
## 所以读档后同一期的需求物、数量和奖励完全一致，不需要写进存档。
func _resolve_cycle_template(tpl_id: String, block: int) -> Dictionary:
	if not commission_defs.has(tpl_id):
		return {}
	var tpl: Dictionary = (commission_defs[tpl_id] as Dictionary).duplicate(true)
	var raw_pool: Array = tpl.get("pool", [])
	var pool := _eligible_cycle_pool(raw_pool, tpl, block)
	if pool.is_empty():
		pool = raw_pool
	if pool.is_empty():
		return {}
	var salt := _cycle_hash(tpl_id)
	var entry: Dictionary = pool[_cycle_pick(block * 7 + salt, 0, pool.size())]
	var lo := maxi(1, int(entry.get("min", 1)))
	var hi := maxi(lo, int(entry.get("max", lo)))
	var count := lo + _cycle_pick(block * 13 + int(salt / 7), 0, hi - lo + 1)
	var iid := String(entry.get("id", ""))
	if iid == "":
		return {}
	var unit := maxi(1, int(entry.get("unit", 10)))
	var deliver := {}
	deliver[iid] = count
	tpl["deliver"] = deliver
	tpl["reward_money"] = unit * count + int(tpl.get("wage_base", 20))
	tpl["reward_rel"] = int(entry.get("rel", tpl.get("reward_rel", 6)))
	tpl["item_id"] = iid
	tpl["count"] = count
	tpl["desc"] = _fill_cycle_tokens(String(tpl.get("desc", "")), iid, count)
	tpl["hint"] = _fill_cycle_tokens(String(tpl.get("hint", "")), iid, count)
	return tpl


func _eligible_cycle_pool(raw_pool: Array, tpl: Dictionary, block: int) -> Array:
	var out: Array = []
	var period := maxi(1, int(tpl.get("period_days", 7)))
	var start_day := block * period
	var season := int(start_day / TimeManager.DAYS_PER_SEASON) % 4
	for raw in raw_pool:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var e: Dictionary = raw
		if e.has("min_day") and start_day < int(e["min_day"]):
			continue
		if e.has("seasons"):
			var hit := false
			for sv in e["seasons"]:
				if int(sv) == season:
					hit = true
					break
			if not hit:
				continue
		out.append(e)
	return out


## 固定取模：同一 (salt, 周期号) 永远得到同一个下标
func _cycle_pick(seed_value: int, rotate: int, size: int) -> int:
	if size <= 0:
		return 0
	var v := (seed_value + rotate) % size
	return v + size if v < 0 else v


## 稳定字符串哈希（djb2），不用内置 hash()，避免跨引擎版本变化
func _cycle_hash(txt: String) -> int:
	var h := 5381
	for i in txt.length():
		h = (h * 33 + txt.unicode_at(i)) % 2147483647
	return h


func _fill_cycle_tokens(text: String, item_id: String, count: int) -> String:
	return text.replace("{item}", InventoryManager.item_name(item_id)).replace("{count}", str(count))


func quest_state_of(quest_id: String) -> String:
	if quest_state.has(quest_id):
		return String((quest_state[quest_id] as Dictionary).get("state", QUEST_AVAILABLE))
	# 周期委托：没接过的当期实例算「可接」；过了期限或旧周期的实例一律算「已过期」
	var cdef := cycle_quest_def(quest_id)
	if not cdef.is_empty():
		if int(TimeManager.day_index) > int(cdef.get("deadline_day", -1)):
			return QUEST_EXPIRED
		var cur_id := cycle_instance_id(String(cdef.get("template_id", "")))
		if cdef.has("group"):
			cur_id = cycle_group_instance_id(String(cdef.get("group", "")))
		if quest_id == cur_id:
			return QUEST_AVAILABLE
		return QUEST_EXPIRED
	return QUEST_AVAILABLE


## 当期全部居民周期委托（公告栏 / 委托面板只读展示用）
func cycle_quests_current() -> Array:
	ensure_loaded()
	var out: Array = []
	var gids: Array = commission_groups.keys()
	gids.sort()
	for gid in gids:
		var cid := cycle_group_instance_id(String(gid))
		if cid == "":
			continue
		var cdef := cycle_quest_def(cid)
		if cdef.is_empty():
			continue
		var st := quest_state_of(cid)
		out.append({
			"id": cid,
			"group": String(gid),
			"template_id": String(cdef.get("template_id", "")),
			"item_id": String(cdef.get("item_id", "")),
			"count": int(cdef.get("count", 0)),
			"npc": String(cdef.get("npc", "")),
			"npc_name": display_name(String(cdef.get("npc", ""))),
			"title": String(cdef.get("title", cid)),
			"desc": String(cdef.get("desc", "")),
			"hint": String(cdef.get("hint", "")),
			"deliver": (cdef.get("deliver", {}) as Dictionary).duplicate(true),
			"deliver_text": deliver_text(cdef.get("deliver", {})),
			"reward_money": int(cdef.get("reward_money", 0)),
			"reward_rel": int(cdef.get("reward_rel", 0)),
			"state": st,
			"ready": quest_ready(cid),
			"start_day": int(cdef.get("start_day", 0)),
			"deadline_day": int(cdef.get("deadline_day", 0)),
			"period_days": int(cdef.get("period_days", 7)),
			"duration_days": int(cdef.get("duration_days", 5)),
		})
	out.sort_custom(func(a, b): return String((a as Dictionary).get("group", "")) < String((b as Dictionary).get("group", "")))
	return out


## 交付物字典 → "木料×8、鸡蛋×6"
func deliver_text(deliver: Dictionary) -> String:
	ensure_loaded()
	var parts: Array = []
	var keys: Array = deliver.keys()
	keys.sort()
	for raw in keys:
		var iid := String(raw)
		parts.append("%s×%d" % [InventoryManager.item_name(iid), int(deliver[raw])])
	return "、".join(parts)


## 每天清晨把已接但超期的周期委托标 EXPIRED，并通知 UI
func _expire_cycle_quests(day_index: int) -> void:
	var changed: Array = []
	for qid in quest_state.keys():
		var st: Dictionary = quest_state[qid]
		var state := String(st.get("state", ""))
		if state != QUEST_ACCEPTED and state != QUEST_IN_PROGRESS:
			continue
		var def := quest_def(String(qid))
		if def.is_empty() or not def.has("deadline_day"):
			continue
		if day_index > int(def.get("deadline_day", 0)):
			st["state"] = QUEST_EXPIRED
			st["expired_at_day"] = day_index
			quest_state[qid] = st
			changed.append(String(qid))
	for qid2 in changed:
		quest_changed.emit(String(qid2), QUEST_EXPIRED)


func accept_quest(quest_id: String) -> Dictionary:
	var def := quest_def(quest_id)
	if def.is_empty():
		return {"ok": false, "code": "QUEST_UNKNOWN", "message": "没有这个委托"}
	var cur_state := quest_state_of(quest_id)
	if cur_state == QUEST_EXPIRED:
		if not quest_state.has(quest_id):
			quest_state[quest_id] = {"state": QUEST_EXPIRED, "accepted_at": -1, "completed_at": -1, "baseline": {}}
			quest_changed.emit(quest_id, QUEST_EXPIRED)
		return {"ok": false, "code": "QUEST_EXPIRED", "message": "这个委托已经过期了"}
	if cur_state != QUEST_AVAILABLE:
		return {"ok": false, "code": "QUEST_TAKEN", "message": "这个委托已经接过了"}
	if not quest_requires_done(quest_id):
		return {"ok": false, "code": "QUEST_LOCKED", "message": "前一件事还没办完"}
	quest_state[quest_id] = {"state": QUEST_ACCEPTED, "accepted_at": TimeManager.world_minutes_total,
		"completed_at": -1, "baseline": _goal_baseline(quest_id)}
	quest_changed.emit(quest_id, QUEST_ACCEPTED)
	return {"ok": true, "code": "OK", "message": "接下了委托：%s" % String(def.get("title", quest_id))}


## 目标定义（主线才有 goal；家庭小委托走 deliver 物品清单）
func quest_goal(quest_id: String) -> Dictionary:
	var def := quest_def(quest_id)
	var g: Variant = def.get("goal", {})
	return g if g is Dictionary else {}


## 接取时给累计型目标记基线：只算"接下这件事之后"的数量。
## 不然玩家先把地翻完再接任务，一接就秒交，白送奖励。
func _goal_baseline(quest_id: String) -> Dictionary:
	var g := quest_goal(quest_id)
	if String(g.get("type", "")) != "stat":
		return {}
	var stat := String(g.get("stat", ""))
	if stat == "":
		return {}
	return {stat: FarmStatisticsService.total_of(stat)}


## 目标进度：{current, target, done, text}；非目标型返回空字典
func quest_progress(quest_id: String) -> Dictionary:
	var g := quest_goal(quest_id)
	if g.is_empty():
		return {}
	var target := maxi(int(g.get("count", 1)), 1)
	var cur := 0
	match String(g.get("type", "")):
		"stat":
			var stat := String(g.get("stat", ""))
			var base := int(((quest_state.get(quest_id, {}) as Dictionary).get("baseline", {}) as Dictionary).get(stat, 0))
			cur = maxi(FarmStatisticsService.total_of(stat) - base, 0)
		"building":
			cur = 1 if BuildingManager.is_placed(String(g.get("id", ""))) else 0
		"animal":
			cur = AnimalManager.count_of(String(g.get("species", "")))
		"pond_fish":
			for pid in PondManager.pond_ids():
				cur += PondManager.fish_count(String(pid))
		"level":
			cur = ReputationManager.current_level()
		# 以下几类是"存量"型目标：直接读系统里已经成立的事实，
		# 没法靠攒钱不看对象地刷，也没有基线概念（买地 / 研究成果 / 合同交付都是消耗行为）。
		"parcel_owned":
			cur = LandService.owned_parcels().size()
		"contract_deliver":
			for cid in MarketManager.contracts.keys():
				cur += int((MarketManager.contracts[cid] as Dictionary).get("delivered_total", 0))
		"research_done":
			cur = ResearchManager.done.size()
		"codex_crop":
			cur = CodexManager.discovered_ids("crop").size()
		_:
			cur = 0
	return {"current": cur, "target": target, "done": cur >= target,
		"text": "%d / %d%s" % [mini(cur, target), target,
			quest_unit(String(g.get("type", "")), String(g.get("stat", "")))]}


func quest_unit(goal_type: String, stat: String) -> String:
	match goal_type:
		"stat":
			match stat:
				"sale_amount": return " 金"
				"crop_harvest", "crop_planted": return " 份"
				"soil_till": return " 格"
				"order_done": return " 单"
				_: return ""
		"animal": return " 只"
		"pond_fish": return " 尾"
		"level": return " 级"
		"parcel_owned": return " 块"
		"contract_deliver": return " 份"
		"research_done": return " 项"
		"codex_crop": return " 种"
	return ""


## 前置主线是否都交付完了
func quest_requires_done(quest_id: String) -> bool:
	var def := quest_def(quest_id)
	for raw in (def.get("requires", []) as Array):
		if quest_state_of(String(raw)) != QUEST_COMPLETED:
			return false
	return true


## 委托的品质门槛（可选）：{"bread": "fine"} 表示这类物品要"精致以上"才算数
func quest_quality_req(quest_id: String) -> Dictionary:
	var req: Dictionary = quest_def(quest_id).get("quality_req", {})
	return req.duplicate(true)


## 品质不达标时返回人话说明（空数组表示够），UI 与报错共用这一份口径
func quest_quality_shortfall(quest_id: String) -> Array:
	var req := quest_quality_req(quest_id)
	var out: Array = []
	if req.is_empty():
		return out
	var need_counts: Dictionary = quest_def(quest_id).get("deliver", {})
	for item_id in req.keys():
		var want_q := String(req[item_id])
		var want_n := int(need_counts.get(String(item_id), 0))
		var have := InventoryManager.quality_count_at_least("bag", String(item_id), want_q)
		if have < want_n:
			out.append("%s×%d（要%s以上，包里够档的只有 %d）" % [
				InventoryManager.item_name(String(item_id)), want_n,
				InventoryManager.quality_display(want_q), have])
	return out


## 交付前置：状态可交付 + 目标达成（goal 型）或物品齐全（deliver 型）
func quest_ready(quest_id: String) -> bool:
	var def := quest_def(quest_id)
	if def.is_empty():
		return false
	var st := quest_state_of(quest_id)
	if st != QUEST_ACCEPTED and st != QUEST_IN_PROGRESS:
		return false
	if not quest_goal(quest_id).is_empty():
		return bool(quest_progress(quest_id).get("done", false))
	var req: Dictionary = def.get("deliver", {})
	for item_id in req.keys():
		if InventoryManager.get_count(String(item_id)) < int(req[item_id]):
			return false
	if not quest_quality_shortfall(quest_id).is_empty():
		return false
	return true


## 交付：先全量校验，再按清单扣除；奖励只结算一次
func deliver_quest(quest_id: String) -> Dictionary:
	var def := quest_def(quest_id)
	if def.is_empty():
		return {"ok": false, "code": "QUEST_UNKNOWN", "message": "没有这个委托"}
	var st := quest_state_of(quest_id)
	if st == QUEST_COMPLETED:
		return {"ok": false, "code": "QUEST_DONE", "message": "这个委托已经结清了"}
	if st == QUEST_EXPIRED:
		return {"ok": false, "code": "QUEST_EXPIRED", "message": "这个委托已经过期了，不能再交付"}
	if st == QUEST_CANCELLED:
		return {"ok": false, "code": "QUEST_CANCELLED", "message": "这个委托已经取消了"}
	if st != QUEST_ACCEPTED and st != QUEST_IN_PROGRESS:
		return {"ok": false, "code": "QUEST_NOT_TAKEN", "message": "还没接这个委托"}
	if not quest_goal(quest_id).is_empty():
		if not bool(quest_progress(quest_id).get("done", false)):
			var p := quest_progress(quest_id)
			return {"ok": false, "code": "QUEST_NOT_DONE",
				"message": "这件事还没办成（%s）" % String(p.get("text", ""))}
		return _finish_quest(quest_id, def)
	var req: Dictionary = def.get("deliver", {})
	var missing: Array = []
	for item_id in req.keys():
		if InventoryManager.get_count(String(item_id)) < int(req[item_id]):
			missing.append("%s×%d" % [InventoryManager.item_name(String(item_id)), int(req[item_id])])
	if not missing.is_empty():
		return {"ok": false, "code": "QUEST_SHORT", "message": "还差：%s" % "、".join(missing)}
	# 品质门槛：数量够了但成色不够，说明白缺哪一档，不悄悄扣东西
	var q_short := quest_quality_shortfall(quest_id)
	if not q_short.is_empty():
		return {"ok": false, "code": "QUEST_QUALITY_SHORT",
			"message": "成色不够：%s。去做点更好的再来。" % "、".join(q_short)}
	var q_req := quest_quality_req(quest_id)
	# 校验通过才扣除（顺序扣除，数量已在上面全部确认）
	for item_id in req.keys():
		var removed := 0
		if q_req.has(String(item_id)):
			removed = InventoryManager.remove_at_least("bag", String(item_id), int(req[item_id]), String(q_req[String(item_id)]))
		else:
			removed = InventoryManager.remove_item(String(item_id), int(req[item_id]))
		if removed != int(req[item_id]):
			# 理论上不会发生；一旦发生立即按已扣部分回补，绝不吃玩家的东西
			InventoryManager.add_item(String(item_id), int(req[item_id]) - removed)
			return {"ok": false, "code": "QUEST_ATOMIC_FAILED", "message": "交付没完成，物品已退回"}
	return _finish_quest(quest_id, def)


## 结算：状态落 COMPLETED，奖励只发一次
func _finish_quest(quest_id: String, def: Dictionary) -> Dictionary:
	var prev: Dictionary = quest_state.get(quest_id, {})
	quest_state[quest_id] = {
		"state": QUEST_COMPLETED,
		"accepted_at": int(prev.get("accepted_at", -1)),
		"completed_at": TimeManager.world_minutes_total,
		"baseline": prev.get("baseline", {}),
	}
	quest_changed.emit(quest_id, QUEST_COMPLETED)
	var reward := int(def.get("reward_money", 0))
	if reward > 0:
		EconomyManager.earn(reward)
	_add_relationship(String(def.get("npc", "")), int(def.get("reward_rel", 0)))
	var msg := "%s：%s" % ["这事办成了" if String(def.get("kind", "")) == "main" else "委托完成",
		String(def.get("title", quest_id))]
	if reward > 0:
		msg += "（%d 金）" % reward
	return {"ok": true, "code": "OK", "message": msg}


## 主线全链（UI 用）：按章节排序，带状态、进度与奖励
func main_chain() -> Array:
	ensure_loaded()
	var out: Array = []
	for qid in quest_defs.keys():
		var id := String(qid)
		var def: Dictionary = quest_defs[id]
		if String(def.get("kind", "")) != "main":
			continue
		out.append({
			"id": id,
			"chapter": int(def.get("chapter", 0)),
			"npc": String(def.get("npc", "")),
			"npc_name": display_name(String(def.get("npc", ""))),
			"title": String(def.get("title", id)),
			"desc": String(def.get("desc", "")),
			"hint": String(def.get("hint", "")),
			"state": quest_state_of(id),
			"ready": quest_ready(id),
			"progress": quest_progress(id),
			"reward_money": int(def.get("reward_money", 0)),
		})
	out.sort_custom(func(a, b): return int(a["chapter"]) < int(b["chapter"]))
	return out


## 当前该做的那一条：优先"已接、还没交"，否则是第一件可以接的
func current_main_quest() -> Dictionary:
	for raw in main_chain():
		var q: Dictionary = raw
		var st := String(q.get("state", ""))
		if st == QUEST_ACCEPTED or st == QUEST_IN_PROGRESS:
			return q
	for raw2 in main_chain():
		var q2: Dictionary = raw2
		if String(q2.get("state", "")) == QUEST_AVAILABLE and quest_requires_done(String(q2.get("id", ""))):
			return q2
	return {}


func main_done_count() -> int:
	var n := 0
	for raw in main_chain():
		if String((raw as Dictionary).get("state", "")) == QUEST_COMPLETED:
			n += 1
	return n


## 当前可交付的委托（UI 用）
func deliverable_quests(npc_id: String = "") -> Array:
	ensure_loaded()
	var out: Array = []
	for qid in quest_defs.keys():
		var id := String(qid)
		var def: Dictionary = quest_defs[id]
		if npc_id != "" and String(def.get("npc", "")) != npc_id:
			continue
		if quest_ready(id):
			out.append({"id": id, "title": String(def.get("title", id))})
	# 当期周期委托也要列进来，否则 NPC 面板的「可交付」看不到它
	var gids: Array = commission_groups.keys()
	gids.sort()
	for gid in gids:
		var cid := cycle_group_instance_id(String(gid))
		if cid == "":
			continue
		var cdef := cycle_quest_def(cid)
		if npc_id != "" and String(cdef.get("npc", "")) != npc_id:
			continue
		if quest_ready(cid):
			out.append({"id": cid, "title": String(cdef.get("title", cid))})
	return out


func profile(npc_id: String) -> Dictionary:
	ensure_loaded()
	return {
		"npc_id": npc_id,
		"display_name": display_name(npc_id),
		"type": relationship_type(npc_id),
		"family_role": family_role(npc_id),
		"stage": relationship_stage(npc_id),
		"stage_id": relationship_stage_id(npc_id),
		"stage_name": relationship_text(npc_id),
		"score": relationship_score(npc_id),
		"room": current_room(npc_id),
		"room_name": room_name(current_room(npc_id)),
		"activity": current_activity(npc_id),
		"known_topics": (_ensure_state(npc_id).get("flags", []) as Array).duplicate(),
		"quests": deliverable_quests(npc_id),
	}


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"version": STATE_VERSION,
		"npcs": npc_state.duplicate(true),
		"quests": quest_state.duplicate(true),
	}


func deserialize(d: Dictionary) -> void:
	npc_state.clear()
	quest_state.clear()
	pending = {}
	var raw_npcs: Dictionary = d.get("npcs", {}) if typeof(d.get("npcs", {})) == TYPE_DICTIONARY else {}
	for id in raw_npcs.keys():
		var e: Dictionary = raw_npcs[id]
		npc_state[String(id)] = {
			"rel": int(e.get("rel", 0)),
			"type": String(e.get("type", "")),
			"family_role": String(e.get("family_role", "")),
			"completed": _to_string_array(e.get("completed", [])),
			"flags": _to_string_array(e.get("flags", [])),
			"events": (e.get("events", {}) as Dictionary) if typeof(e.get("events", {})) == TYPE_DICTIONARY else {},
			"last_talk": int(e.get("last_talk", -100000)),
			"cooldowns": (e.get("cooldowns", {}) as Dictionary) if typeof(e.get("cooldowns", {})) == TYPE_DICTIONARY else {},
		}
	var raw_quests: Dictionary = d.get("quests", {}) if typeof(d.get("quests", {})) == TYPE_DICTIONARY else {}
	# 旧档缺失的家庭 NPC：按家庭身份初始化（70/亲近家人），不创建陌生人状态
	for id in npc_defs.keys():
		var nid := String(id)
		if not npc_state.has(nid):
			_ensure_state(nid)
		_normalize_state(nid, npc_state[nid])
	for qid in raw_quests.keys():
		var q: Dictionary = raw_quests[qid]
		quest_state[String(qid)] = {
			"state": String(q.get("state", QUEST_AVAILABLE)),
			"accepted_at": int(q.get("accepted_at", -1)),
			"completed_at": int(q.get("completed_at", -1)),
			# 累计目标的基线必须跟着存档走，否则读档后进度会从 0 重算
			"baseline": (q.get("baseline", {}) as Dictionary) if typeof(q.get("baseline", {})) == TYPE_DICTIONARY else {},
		}
	refresh_schedule(true)


func _to_string_array(v: Variant) -> Array:
	var out: Array = []
	if typeof(v) == TYPE_ARRAY:
		for x in v:
			out.append(String(x))
	return out


func reset_new_game() -> void:
	ensure_loaded()
	npc_state.clear()
	quest_state.clear()
	pending = {}
	_room_cache.clear()
	# 新游戏：为每个定义好的 NPC 建立状态（父母 70 亲近家人，许禾 10 初识），重复调用幂等
	for id in npc_defs.keys():
		_ensure_state(String(id))
	refresh_schedule(true)
