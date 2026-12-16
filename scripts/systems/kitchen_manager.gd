extends Node
## KitchenManager —— 家庭厨房 MVP（厨房冻结包 K4/K5 的最小可玩实现）
## 8 道料理、料理台 + 炉灶两个入口共用一块面板与一个制作槽、批量 1–5、按游戏分钟推进、
## 成品保鲜、料理图鉴与统计。业务规则只放在这里，UI 只负责显示与发起请求。

signal task_changed
signal recipe_unlocked(recipe_id: String)

const RECIPES_PATH := "res://data/recipes.json"
const FACILITIES_PATH := "res://data/kitchen_facilities.json"
const MAX_BATCH := 5
const BASE_SLOTS := 1
## 兜底表：数据文件缺失时也能跑，不至于整个厨房打不开。
## 真正的名称/燃料/取货口一律以 data/kitchen_facilities.json 为准。
const FACILITY_NAMES := {
	"counter": "料理台", "stove": "炉灶", "oven": "烤炉", "kettle": "汤锅",
	"juicer": "榨汁机", "teapot": "茶壶", "herb_drying_rack": "香草干燥架",
}
## 每台设备自己的取货口容器：成品先落在这里，玩家走到设备旁主动领取。
## 不用影子 Dictionary 存成品，直接复用统一容器服务，批次/保鲜/存档才能对得上。
const OUT_CONTAINER := {
	"counter": "kitchen_counter_out",
	"stove": "kitchen_stove_out",
	"oven": "kitchen_oven_out",
	"kettle": "kitchen_kettle_out",
	"juicer": "kitchen_juicer_out",
	"teapot": "kitchen_teapot_out",
	"herb_drying_rack": "kitchen_herb_out",
}
## 柴火可能放在哪：做饭时按这个顺序找，背包优先，其次仓库和屋里柜子
const FUEL_HOMES := ["bag", "warehouse", "house_storage"]
const STATE_NAMES := {
	"fresh": "新鲜",
	"aging": "放了大半天",
	"stale": "快到期",
	"spoiled": "已经坏了",
}

var recipes: Array = []
var unlocked: Dictionary = {}   # recipe_id -> {"source": String}
var harvested: Dictionary = {}  # crop_id -> 累计收获次数
var codex: Dictionary = {}      # recipe_id -> {first_day, success, servings}
var task: Dictionary = {}       # 旧字段：只保留给老存档读取，写入一律走 tasks
var tasks: Array = []           # 每个元素一个灶位上的活：{recipe_id, batches, minutes_left, minutes_total}
var slots_bonus: int = 0        # 厨房扩展带来的额外灶位
var pending: Dictionary = {}    # item_id -> 台面上待领取的成品（背包满时的安全暂存）
var made_at: Dictionary = {}    # item_id -> 制作完成的绝对游戏分钟
var facility: String = "counter"
## 借来的设备（村镇面包房自带砖炉）：只在这一间屋子里有效，不必自己扩建，
## 出了门就作废——它不是玩家的资产，也不写进存档。
var borrowed_facility: String = ""

var facilities: Array = []      # 设施定义，来自 data/kitchen_facilities.json
var _by_id: Dictionary = {}
var _fac_by_id: Dictionary = {}


func _ready() -> void:
	_load_facilities()
	_load_recipes()
	_register_item_defs()
	_unlock_initial()
	# 只订阅真实推进事件：切倍速 / 刷新 HUD / 读档都不会减少制作时间
	TimeManager.minute_advanced.connect(_on_minute_advanced)


# ---------------------------------------------------------------- 数据装载
func _load_facilities() -> void:
	facilities.clear()
	_fac_by_id.clear()
	var f := FileAccess.open(FACILITIES_PATH, FileAccess.READ)
	if f == null:
		push_error("[kitchen] 设施文件缺失：%s" % FACILITIES_PATH)
		_fallback_facilities()
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_error("[kitchen] 设施文件解析失败")
		_fallback_facilities()
		return
	for raw in data.get("facilities", []):
		var d: Dictionary = raw
		var id := String(d.get("id", ""))
		if id == "" or _fac_by_id.has(id):
			continue
		if String(d.get("out_container", "")) == "":
			push_error("[kitchen] 设施没有取货口：%s" % id)
			continue
		facilities.append(d)
		_fac_by_id[id] = d
	if facilities.is_empty():
		_fallback_facilities()


## 数据缺席时的最小可用设施集：料理台 + 炉灶，行为与 v1.7 一致
func _fallback_facilities() -> void:
	facilities.clear()
	_fac_by_id.clear()
	for id in ["counter", "stove"]:
		var d := {
			"id": id,
			"name": String(FACILITY_NAMES.get(id, id)),
			"needs_fuel": id == "stove",
			"fuel_item": "firewood" if id == "stove" else "",
			"fuel_minutes_per_unit": 30 if id == "stove" else 0,
			"out_container": String(OUT_CONTAINER.get(id, "kitchen_counter_out")),
			"requires_expansion": false,
			"desc": "",
		}
		facilities.append(d)
		_fac_by_id[id] = d


func _load_recipes() -> void:
	recipes.clear()
	_by_id.clear()
	var f := FileAccess.open(RECIPES_PATH, FileAccess.READ)
	if f == null:
		push_error("[kitchen] 食谱文件缺失：%s" % RECIPES_PATH)
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_error("[kitchen] 食谱文件解析失败")
		return
	for r in data.get("recipes", []):
		var d: Dictionary = r
		var id := String(d.get("id", ""))
		if id == "" or _by_id.has(id):
			continue
		if not _fac_by_id.has(String(d.get("facility", ""))):
			push_error("[kitchen] 未知设施：%s（%s）" % [String(d.get("facility", "")), id])
			continue
		if (d.get("inputs", []) as Array).is_empty():
			push_error("[kitchen] 食谱没有原料：%s" % id)
			continue
		recipes.append(d)
		_by_id[id] = d


## 料理作为真实物品注册进统一物品表；图标沿用主料作物图，保持与田里同一套画风
func _register_item_defs() -> void:
	for d in recipes:
		var item := String(d.get("item", ""))
		if item == "":
			continue
		var first_input := String((d.get("inputs", []) as Array)[0].get("item", ""))
		var art := int(InventoryManager.get_def(first_input).get("art", 0))
		InventoryManager.register_item_def(item, {
			"name": String(d.get("name", item)),
			"type": "food",
			"art": art,
			"price": int(d.get("price", 0)),
			"shelf_hours": float(d.get("shelf_hours", 24.0)),
			"recipe": String(d.get("id", "")),
			"desc": String(d.get("desc", "")),
		})


# ---------------------------------------------------------------- 查询
func get_recipe(recipe_id: String) -> Dictionary:
	return _by_id.get(recipe_id, {})


func recipe_ids() -> Array:
	var out: Array = []
	for d in recipes:
		out.append(String(d.get("id", "")))
	return out


func recipes_at(facility_id: String) -> Array:
	var out: Array = []
	for d in recipes:
		if String(d.get("facility", "")) == facility_id:
			out.append(d)
	return out


func facility_name(facility_id: String) -> String:
	var d: Dictionary = _fac_by_id.get(facility_id, {})
	if not d.is_empty():
		return String(d.get("name", facility_id))
	return String(FACILITY_NAMES.get(facility_id, facility_id))


func facility_def(facility_id: String) -> Dictionary:
	return _fac_by_id.get(facility_id, {})


func facility_ids() -> Array:
	var out: Array = []
	for d in facilities:
		out.append(String(d.get("id", "")))
	return out


## 这台设备现在装得上吗：扩建过的厨房才有烤炉和汤锅。
## 没装上的设备不列菜谱、不接受开锅，避免"面板上点什么都被拒"的空壳感。
func is_built(facility_id: String) -> bool:
	var d: Dictionary = _fac_by_id.get(facility_id, {})
	if d.is_empty():
		return false
	if is_borrowed(facility_id):
		return true  # 别人的炉子，不需要你扩建
	if not bool(d.get("requires_expansion", false)):
		return true
	return slots_bonus > 0


## 已装上的设备（UI 按这个顺序列，扩建前的两块老设备永远在前面）
func built_facilities() -> Array:
	var out: Array = []
	for d in facilities:
		if is_built(String(d.get("id", ""))):
			out.append(d)
	return out


func needs_fuel(facility_id: String) -> bool:
	return bool((_fac_by_id.get(facility_id, {}) as Dictionary).get("needs_fuel", false))


func fuel_item(facility_id: String) -> String:
	return String((_fac_by_id.get(facility_id, {}) as Dictionary).get("fuel_item", ""))


## 这次制作要烧几根柴：按每 N 分钟 1 根向上取整，明火设备才要
func fuel_cost(facility_id: String, minutes: int) -> int:
	var d: Dictionary = _fac_by_id.get(facility_id, {})
	if not bool(d.get("needs_fuel", false)):
		return 0
	var per := int(d.get("fuel_minutes_per_unit", 0))
	if per <= 0:
		return 0
	return maxi(1, int(ceil(float(maxi(minutes, 1)) / float(per))))


## 柴火存量：背包 + 仓库 + 屋里柜子，玩家不用先搬运也能开火
func fuel_stock(facility_id: String) -> int:
	var item := fuel_item(facility_id)
	if item == "":
		return 0
	var n := 0
	for cid in FUEL_HOMES:
		n += InventoryManager.count_in(String(cid), item)
	return n


## 扣柴：按 FUEL_HOMES 顺序，从哪只箱子里拿都算数
func _spend_fuel(facility_id: String, n: int) -> int:
	var item := fuel_item(facility_id)
	if item == "" or n <= 0:
		return 0
	var left := n
	for cid in FUEL_HOMES:
		if left <= 0:
			break
		var have := InventoryManager.count_in(String(cid), item)
		if have <= 0:
			continue
		var take := mini(have, left)
		InventoryManager.remove_from(String(cid), item, take)
		left -= take
	return n - left


func is_unlocked(recipe_id: String) -> bool:
	return unlocked.has(recipe_id)


## 未解锁菜谱的解锁提示：收作物解锁写"先收一次"，畜产食材（蛋/肉）写"先得到一次"，
## 研究奖励解锁则点名是哪项研究——不写清楚玩家只能对着"未解锁"干瞪眼
func unlock_hint(recipe_id: String) -> String:
	var d := get_recipe(recipe_id)
	if d.is_empty():
		return ""
	if String(d.get("unlock", "")) == "recipe":
		var proj := ResearchManager.project_title_for_recipe(recipe_id)
		return "解锁：完成研究「%s」后学会" % proj if proj != "" else "解锁：完成对应研究后学会"
	var names: Array = []
	var all_harvested := true
	for c in d.get("harvest", []):
		var cid := String(c)
		var cdef := CropManager.get_def(cid)
		if not cdef.is_empty():
			names.append(String(cdef.get("name", cid)))
			continue
		var pdef := OrchardManager.plant_def(cid)
		if not pdef.is_empty():
			names.append(InventoryManager.item_name(OrchardManager.produce_item(cid)))
			continue
		all_harvested = false
		names.append(InventoryManager.item_name(cid))
	if names.is_empty():
		return "解锁：完成对应研究后学会"
	return ("解锁：先收一次 %s" if all_harvested else "解锁：先得到一次 %s") % "、".join(PackedStringArray(names))


## D8：研究奖励发放食谱。已会做时返回 ALREADY，不重复解锁、不重复通知
func grant_recipe(recipe_id: String, source: String = "研究") -> Dictionary:
	if not _by_id.has(recipe_id):
		return {"ok": false, "code": "NO_RECIPE", "message": "没有这道料理"}
	if unlocked.has(recipe_id):
		return {"ok": false, "code": "ALREADY", "message": "已经会做了"}
	unlocked[recipe_id] = {"source": source}
	recipe_unlocked.emit(recipe_id)
	CodexManager.discover("recipe", recipe_id, source)
	return {"ok": true, "code": "OK", "message": "学会了新食谱：%s" % String(get_recipe(recipe_id).get("name", recipe_id))}


func set_facility(facility_id: String, borrowed: bool = false) -> void:
	facility = facility_id if _fac_by_id.has(facility_id) else "counter"
	borrowed_facility = facility if borrowed else ""


## 这台设备是"借来的"吗（面包房的砖炉）：UI 用它决定要不要显示扩建提示
func is_borrowed(facility_id: String) -> bool:
	return borrowed_facility != "" and borrowed_facility == facility_id


## 面板里换设备：原来就在借用设备上、换的又是同一台时，借用状态得留住，
## 否则玩家在面包房里点一下"烤炉"就把人家的炉子点没了
func switch_facility(facility_id: String) -> void:
	var was := borrowed_facility
	set_facility(facility_id, was != "" and facility_id == was)


## 离开借用设备的房间：立刻失效，玩家回农场面对的仍是他自己装没装
func clear_borrowed() -> void:
	borrowed_facility = ""


## 本次制作需要的原料总量（已乘批量）
func needs(recipe_id: String, batches: int) -> Dictionary:
	var out: Dictionary = {}
	for i in get_recipe(recipe_id).get("inputs", []):
		var item := String(i.get("item", ""))
		out[item] = int(out.get(item, 0)) + int(i.get("count", 0)) * batches
	return out


## 熟练度：同一道菜做够次数就上手，快一点、多出一份。
## 阈值按"做过几锅"算，不看份数——一次做 5 份不该等于做过 5 次。
const MASTERY_STEPS := [3, 8, 16, 30]


func mastery_count(recipe_id: String) -> int:
	return int((codex.get(recipe_id, {}) as Dictionary).get("success", 0))


## 0 = 没做过；1..5 = 做过的档位（1 是"做过一次"）
func mastery_level(recipe_id: String) -> int:
	var n := mastery_count(recipe_id)
	var lv := 0 if n <= 0 else 1
	for step in MASTERY_STEPS:
		if n >= int(step):
			lv += 1
	return clampi(lv, 0, 5)


func mastery_text(recipe_id: String) -> String:
	var lv := mastery_level(recipe_id)
	if lv <= 0:
		return "没做过"
	if lv >= 5:
		return "Lv.5 拿手菜"
	var nxt := int(MASTERY_STEPS[lv - 1])
	return "Lv.%d 熟练（再做 %d 锅到 Lv.%d）" % [lv, maxi(nxt - mastery_count(recipe_id), 0), lv + 1]


## 熟练加成：Lv.4 起每锅多出一份；Lv.5 时间再打八折
func mastery_bonus_servings(recipe_id: String, batches: int) -> int:
	return batches if mastery_level(recipe_id) >= 4 else 0


## KX-10 成品品质：由「原料品质 + 熟练度」决定，确定性、无随机数。
## 规则：
##   1) 原料档位取这道菜所用材料里**最差**的那一样（木桶效应，好材料压不住烂材料）；
##   2) 熟练 Lv.3 起 +1 档，Lv.5 再加 1 档；
##   3) 硬上限 = 2 + 熟练等级——没做过的人做不出完美品，做得越多上限越高。
## UNKNOWN 原料按「普通」处理，不假装它更好也不故意扣分。
func quality_for(recipe_id: String, worst_input_quality: String) -> String:
	var lv := mastery_level(recipe_id)
	var base := clampi(InventoryManager.quality_rank(worst_input_quality), 1, 5)
	var boost := 0
	if lv >= 3:
		boost += 1
	if lv >= 5:
		boost += 1
	var tier := mini(base + boost, 2 + lv)
	tier = clampi(tier, 1, 5)
	return String(InventoryManager.QUALITY_ORDER[tier])


## 这道菜当前材料里最差的品质（背包侧）；材料不全时只按有的算，没有材料返回 UNKNOWN。
func worst_input_quality(recipe_id: String) -> String:
	var d := get_recipe(recipe_id)
	if d.is_empty():
		return InventoryManager.UNKNOWN
	var worst_rank := 6
	for i in d.get("inputs", []):
		var iid := String((i as Dictionary).get("item", ""))
		if iid == "":
			continue
		var q := InventoryManager.quality_in("bag", iid)
		worst_rank = mini(worst_rank, InventoryManager.quality_rank(q))
	if worst_rank >= 6:
		return InventoryManager.UNKNOWN
	return String(InventoryManager.QUALITY_ORDER[clampi(worst_rank, 0, 5)])


func minutes_for(recipe_id: String, batches: int) -> int:
	var base := int(get_recipe(recipe_id).get("minutes", 0)) * batches
	if mastery_level(recipe_id) >= 5:
		base = int(ceil(float(base) * 0.8))
	return maxi(base, 1)


func is_busy() -> bool:
	return busy_count(facility) >= slots_of(facility)


## 某台设备自己的工位数。扩建给每台设备各加一个工位，
## 这样既保留「扩建后两样菜同时上灶」的既有手感，也不让料理台被炉灶挤掉产能。
func slots_of(facility_id: String) -> int:
	return BASE_SLOTS + slots_bonus


## 兼容旧接口与旧存档语义：slots() 一直指「灶位」，扩建 +1 也加在炉灶上
func slots() -> int:
	return slots_of("stove")


## 该设备上正在烧的活有几道
func busy_count(facility_id: String) -> int:
	var n := 0
	for t in tasks:
		if task_facility(t) == facility_id:
			n += 1
	return n


func free_slots_of(facility_id: String) -> int:
	return maxi(0, slots_of(facility_id) - busy_count(facility_id))


func free_slots() -> int:
	return free_slots_of("stove")


## 一条任务属于哪台设备。旧档任务没有 facility 字段，按菜谱归属补全，不回写存档
func task_facility(t: Dictionary) -> String:
	var f := String(t.get("facility", ""))
	if _fac_by_id.has(f):
		return f
	var rid := String(t.get("recipe_id", ""))
	return String(get_recipe(rid).get("facility", "counter"))


## 某台设备上正在烧的活（UI 用，按加入顺序）
func queue_of(facility_id: String) -> Array:
	var out: Array = []
	for t in tasks:
		if task_facility(t) == facility_id:
			out.append(t)
	return out


## 取货口容器 id
func out_container(facility_id: String) -> String:
	var d: Dictionary = _fac_by_id.get(facility_id, {})
	if not d.is_empty():
		var cid := String(d.get("out_container", ""))
		if cid != "":
			return cid
	return String(OUT_CONTAINER.get(facility_id, "kitchen_counter_out"))


## 取货口里各类成品的数量合计（给面板显示红点用）
func out_count(facility_id: String) -> int:
	var cid := out_container(facility_id)
	var c = InventoryManager.get_container(cid)
	if c == null:
		return 0
	var n := 0
	for item_id in (c.data as Dictionary).keys():
		n += int((c.data as Dictionary)[item_id])
	return n


func task_list() -> Array:
	return tasks.duplicate(true)


## 厨房扩展生效：只加灶位，不清正在做的菜
func apply_kitchen_extension(extra_slots: int = 1) -> void:
	slots_bonus = clampi(extra_slots, 0, 2)
	task_changed.emit()


# ---------------------------------------------------------------- 解锁
func _unlock_initial() -> void:
	for d in recipes:
		if String(d.get("unlock", "")) == "initial":
			unlocked[String(d.get("id", ""))] = {"source": "初始教学"}


## 真实收获（作物）或首次拿到畜产食材（蛋/奶/屠宰出的肉）后调用：
## 键不一定是作物 id，菜谱 harvest 列表里写什么就累计什么 → 刷新食谱解锁
func note_harvest(crop_id: String, n: int = 1) -> void:
	if crop_id == "":
		return
	harvested[crop_id] = int(harvested.get(crop_id, 0)) + n
	_refresh_unlocks(true)


func _refresh_unlocks(announce: bool) -> void:
	for d in recipes:
		var id := String(d.get("id", ""))
		if unlocked.has(id):
			continue
		var req: Array = d.get("harvest", [])
		if req.is_empty():
			continue
		var ok := true
		for c in req:
			if int(harvested.get(String(c), 0)) <= 0:
				ok = false
				break
		if ok:
			unlocked[id] = {"source": "首次收获"}
			recipe_unlocked.emit(id)
			if announce:
				GameManager.notify("学会了新食谱：%s" % String(d.get("name", id)))


# ---------------------------------------------------------------- 制作
func can_craft(recipe_id: String, batches: int = 1, facility_id: String = "") -> Dictionary:
	var d := get_recipe(recipe_id)
	if d.is_empty():
		return {"ok": false, "reason": "没有这道菜"}
	if not is_unlocked(recipe_id):
		return {"ok": false, "reason": "还没学会这道菜"}
	# 不传设施时按菜谱自动归属：炉灶菜进炉灶队列，不会占料理台的工位
	var target := facility_id
	if target == "" or not _fac_by_id.has(target):
		target = String(d.get("facility", "counter"))
	if not is_built(target):
		return {"ok": false, "reason": "%s还没装，先把厨房扩建好" % facility_name(target)}
	if String(d.get("facility", "")) != target:
		return {"ok": false, "reason": "%s要在%s做" % [
			String(d.get("name", recipe_id)), facility_name(String(d.get("facility", "")))]}
	if batches < 1 or batches > MAX_BATCH:
		return {"ok": false, "reason": "一次最多做 %d 份" % MAX_BATCH}
	if busy_count(target) >= slots_of(target):
		if slots_of(target) <= 1:
			return {"ok": false, "reason": "%s上还有一锅没出锅" % facility_name(target)}
		return {"ok": false, "reason": "%s的 %d 个工位都占着" % [facility_name(target), slots_of(target)]}
	# 成品不再直接塞背包，而是落到该设备的取货口；取货口满了就不让开锅，避免做好无处放
	var out_item := String(d.get("item", ""))
	var c = InventoryManager.get_container(out_container(target))
	if c != null:
		var itype := String(InventoryManager.get_def(out_item).get("type", "food"))
		if not c.can_accept(out_item, itype, batches):
			return {"ok": false, "reason": "%s取货口满了，先去收一下" % facility_name(target)}
	var nd := needs(recipe_id, batches)
	for item in nd.keys():
		var lack := int(nd[item]) - InventoryManager.get_count(String(item))
		if lack > 0:
			return {"ok": false, "reason": "材料不够：%s 还差 %d" % [InventoryManager.item_name(String(item)), lack]}
	# 明火设备要烧柴：柴不够就不开锅，别让玩家做完才发现没火
	var fuel := fuel_cost(target, minutes_for(recipe_id, batches))
	if fuel > 0:
		var have := fuel_stock(target)
		if have < fuel:
			return {"ok": false, "reason": "%s要烧 %d 根柴，手上只有 %d 根" % [
				facility_name(target), fuel, have]}
	return {"ok": true, "reason": "", "fuel": fuel}


## 原子制作：校验 → 扣料 → 占住该设备的一个工位；任一步失败都不改动物品
## facility_id 留空时按菜谱归属自动分派，UI 只显示当前设备的菜，所以不会串设备
func craft(recipe_id: String, batches: int = 1, facility_id: String = "") -> Dictionary:
	var chk := can_craft(recipe_id, batches, facility_id)
	if not bool(chk.get("ok", false)):
		GameManager.notify(String(chk.get("reason", "做不了")))
		return {"ok": false, "message": String(chk.get("reason", "做不了"))}
	var d := get_recipe(recipe_id)
	var target := facility_id
	if target == "" or not _fac_by_id.has(target):
		target = String(d.get("facility", "counter"))
	# 品质在「开工那一刻」定：材料马上要被扣掉，扣完就查不到原料品质了
	var q_task := quality_for(recipe_id, worst_input_quality(recipe_id))
	var nd := needs(recipe_id, batches)
	for item in nd.keys():
		InventoryManager.remove_item(String(item), int(nd[item]))
	var mins := minutes_for(recipe_id, batches)
	var fuel := fuel_cost(target, mins)
	if fuel > 0:
		_spend_fuel(target, fuel)
	tasks.append({
		"recipe_id": recipe_id,
		"batches": batches,
		"minutes_left": mins,
		"minutes_total": mins,
		"facility": target,
		"fuel": fuel,
		"quality": q_task,
	})
	task_changed.emit()
	AudioManager.play_sfx("sfx.kitchen.cook")
	var fuel_msg := "" if fuel <= 0 else "，烧 %d 根柴" % fuel
	GameManager.notify("在%s上开始做%s x%d，大约 %d 分钟%s" % [
		facility_name(target), String(d.get("name", recipe_id)), batches, mins, fuel_msg])
	return {"ok": true, "message": "已开始制作"}


func _on_minute_advanced(_world_total: int) -> void:
	if tasks.is_empty():
		return
	var dirty := false
	var finished: Array = []
	for i in range(tasks.size() - 1, -1, -1):
		var t: Dictionary = tasks[i]
		t["minutes_left"] = int(t.get("minutes_left", 0)) - 1
		if int(t["minutes_left"]) <= 0:
			finished.append(t)
			tasks.remove_at(i)
			dirty = true
		elif int(t["minutes_left"]) % 10 == 0:
			dirty = true
	for t in finished:
		_finish_task(t)
	if dirty:
		task_changed.emit()


## 台面暂存也要记住品质，否则领取时会把品质丢掉
var pending_quality: Dictionary = {}


func _finish_task(t: Dictionary) -> void:
	var recipe_id := String(t.get("recipe_id", ""))
	var batches := int(t.get("batches", 1))
	var d := get_recipe(recipe_id)
	if d.is_empty():
		task_changed.emit()
		return
	var item := String(d.get("item", ""))
	# 成品先落到该设备自己的取货口，玩家走到设备旁再领取；取货口也满时才进台面暂存，绝不丢
	var target := task_facility(t)
	var cid := out_container(target)
	# 熟练到 Lv.4 以后一锅多出一份：这是"越做越顺手"的实物回报
	var out_count := batches + mastery_bonus_servings(recipe_id, batches)
	var q_out := String(t.get("quality", ""))
	if q_out == "":
		q_out = quality_for(recipe_id, worst_input_quality(recipe_id))
	var added := InventoryManager.add_batch_to(cid, item, out_count, abs_minutes(), "cook", q_out)
	if added < out_count:
		pending[item] = int(pending.get(item, 0)) + (out_count - added)
		pending_quality[String(item)] = q_out
		GameManager.notify("%s做好了，但%s取货口放不下，先搁在台面上" % [
			String(d.get("name", item)), facility_name(target)])
	# 图鉴记下"做过的最好成色"：只升不降，玩家能看见自己越做越精
	if CodexManager.is_discovered("recipe", recipe_id):
		CodexManager.raise_fact("recipe", recipe_id, "best_quality", InventoryManager.quality_rank(q_out))
	if not made_at.has(item):
		made_at[item] = abs_minutes()
	var c: Dictionary = codex.get(recipe_id, {"first_day": TimeManager.day_index, "success": 0, "servings": 0})
	c["success"] = int(c.get("success", 0)) + 1
	c["servings"] = int(c.get("servings", 0)) + batches
	codex[recipe_id] = c
	ProfileProgress.cook_done(recipe_id, batches)
	task_changed.emit()
	if added >= out_count:
		var lv := mastery_level(recipe_id)
		var tail := "（Lv.%d 顺手多出一份）" % lv if out_count > batches else ""
		GameManager.notify("%s出锅了 x%d，放在%s取货口%s" % [
			String(d.get("name", item)), out_count, facility_name(target), tail])


## 玩家走到设备旁，把该设备取货口的成品批量领进背包。背包满就只领能装下的部分。
## 返回实际领取数量。
func collect_from(facility_id: String) -> int:
	var cid := out_container(facility_id)
	var moved := 0
	var c = InventoryManager.get_container(cid)
	if c == null:
		return 0
	for item_id in (c.data as Dictionary).keys().duplicate():
		var n := int((c.data as Dictionary).get(item_id, 0))
		if n <= 0:
			continue
		var added := InventoryManager.transfer(cid, "bag", String(item_id), n)
		if added > 0:
			moved += added
	if moved > 0:
		GameManager.notify("从%s取货口收起了成品 x%d" % [facility_name(facility_id), moved])
	task_changed.emit()
	return moved


## 放弃一锅：运行中的活不返还已投入的材料，只把工位空出来。
## 已完成的活已经不在队列里，所以这里只处理在烧的任务。
func abandon(recipe_id: String, facility_id: String = "") -> Dictionary:
	for i in range(tasks.size()):
		var t: Dictionary = tasks[i]
		if String(t.get("recipe_id", "")) != recipe_id:
			continue
		if facility_id != "" and task_facility(t) != facility_id:
			continue
		tasks.remove_at(i)
		task_changed.emit()
		var nm := String(get_recipe(recipe_id).get("name", recipe_id))
		GameManager.notify("把%s这锅倒掉了，材料不会退回来" % nm)
		return {"ok": true, "message": "已倒掉"}
	return {"ok": false, "message": "没找到这锅"}


## 背包满了暂存在台面上的成品，回到厨房时领取
func collect_pending() -> int:
	var moved := 0
	for item in pending.keys().duplicate():
		var n := int(pending[item])
		if n <= 0:
			pending.erase(item)
			continue
		var q_pend := String(pending_quality.get(String(item), InventoryManager.UNKNOWN))
		var added := InventoryManager.add_batch_to("bag", String(item), n, abs_minutes(), "cook", q_pend)
		if added > 0:
			moved += added
			if n - added <= 0:
				pending.erase(item)
			else:
				pending[item] = n - added
	if moved > 0:
		GameManager.notify("收起了台面上的成品 x%d" % moved)
	task_changed.emit()
	return moved


func pending_count() -> int:
	var n := 0
	for k in pending.keys():
		n += int(pending[k])
	return n


# ---------------------------------------------------------------- 保鲜
func abs_minutes() -> int:
	# 统一时间服务：保鲜时钟与制作时长都按累计世界分钟算，不再自己拼日历
	return TimeManager.get_world_minutes_total()


const FOOD_HOMES: Array = ["bag", "fridge", "warehouse", "counter"]


## 该物品在哪些容器里有真实批次（冰箱、粮桶这类环境结算只对批次生效）
func _homes_of(item_id: String) -> Array:
	var out: Array = []
	for cid in FOOD_HOMES:
		if not InventoryManager.batches_in(String(cid), item_id).is_empty():
			out.append(String(cid))
	return out


## 没有批次信息的旧库存：按老 made_at 保守判定，绝不凭空给新鲜度
func _legacy_state(item_id: String) -> String:
	if not made_at.has(item_id):
		return "fresh"
	var shelf := maxf(1.0, float(InventoryManager.get_def(item_id).get("shelf_hours", 24.0)))
	var elapsed := float(abs_minutes() - int(made_at[item_id])) / 60.0
	var r := elapsed / shelf
	if r >= 1.0:
		return "spoiled"
	if r >= 0.75:
		return "stale"
	if r >= 0.4:
		return "aging"
	return "fresh"


## 最差批次决定显示状态：新旧批次各算各的，互不污染
func state_of(item_id: String) -> String:
	var homes := _homes_of(item_id)
	if homes.is_empty():
		return _legacy_state(item_id)
	var rank := {"fresh": 0, "aging": 1, "stale": 2, "spoiled": 3}
	var worst := "fresh"
	for cid in homes:
		var s := InventoryManager.item_state(String(cid), item_id)
		if int(rank.get(s, 0)) > int(rank.get(worst, 0)):
			worst = s
	return worst


func state_name(item_id: String) -> String:
	return String(STATE_NAMES.get(state_of(item_id), ""))


func hours_left(item_id: String) -> float:
	var shelf := maxf(1.0, float(InventoryManager.get_def(item_id).get("shelf_hours", 24.0)))
	var homes := _homes_of(item_id)
	if homes.is_empty():
		var elapsed := float(abs_minutes() - int(made_at.get(item_id, abs_minutes()))) / 60.0
		return maxf(0.0, shelf - elapsed)
	var left := shelf
	for cid in homes:
		left = minf(left, InventoryManager.hours_left_in(String(cid), item_id))
	return maxf(0.0, left)


## 腐坏的料理只能丢弃（首期不做堆肥）；只丢腐坏批次，新鲜批次不动
func discard(item_id: String, n: int = 999) -> int:
	var homes := _homes_of(item_id)
	var removed := 0
	for cid in homes:
		if removed >= n:
			break
		removed += InventoryManager.discard_spoiled(String(cid), item_id, -1, n - removed)
	if homes.is_empty() and _legacy_state(item_id) == "spoiled":
		removed = InventoryManager.remove_item(item_id, n)
	if InventoryManager.get_count(item_id) <= 0:
		made_at.erase(item_id)
	return removed


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"unlocked": unlocked.keys(),
		"harvested": harvested.duplicate(),
		"codex": codex.duplicate(true),
		"tasks": tasks.duplicate(true),
		"slots_bonus": slots_bonus,
		"pending": pending.duplicate(),
		"pending_quality": pending_quality.duplicate(),
		"made_at": made_at.duplicate(),
	}


func deserialize(d: Dictionary) -> void:
	unlocked.clear()
	harvested.clear()
	codex.clear()
	pending.clear()
	pending_quality.clear()
	made_at.clear()
	# 兼容 v15 及更早存档：旧的单个 task 读成第一个灶位上的活
	tasks.clear()
	var legacy_task: Dictionary = d.get("task", {}) as Dictionary
	if not legacy_task.is_empty():
		tasks.append(legacy_task.duplicate(true))
	for raw in (d.get("tasks", []) as Array):
		if typeof(raw) == TYPE_DICTIONARY:
			tasks.append((raw as Dictionary).duplicate(true))
	slots_bonus = clampi(int(d.get("slots_bonus", 0)), 0, 2)
	task = {}
	var u: Array = d.get("unlocked", [])
	for r in u:
		unlocked[String(r)] = {"source": "存档"}
	var h: Dictionary = d.get("harvested", {})
	for k in h.keys():
		harvested[String(k)] = int(h[k])
	var c: Dictionary = d.get("codex", {})
	for k in c.keys():
		codex[String(k)] = (c[k] as Dictionary).duplicate(true)
	var p: Dictionary = d.get("pending", {})
	for k in p.keys():
		pending[String(k)] = int(p[k])
	# 可选字段：老档没有这一项，缺省即「未定级」，不阻塞读取
	var pq: Dictionary = d.get("pending_quality", {})
	for k in pq.keys():
		pending_quality[String(k)] = String(pq[k])
	var m: Dictionary = d.get("made_at", {})
	for k in m.keys():
		made_at[String(k)] = int(m[k])
	if unlocked.is_empty():
		_unlock_initial()
	task_changed.emit()


func reset_new_game() -> void:
	unlocked.clear()
	harvested.clear()
	codex.clear()
	pending.clear()
	pending_quality.clear()
	made_at.clear()
	task = {}
	tasks.clear()
	slots_bonus = 0
	facility = "counter"
	_unlock_initial()
	task_changed.emit()
