extends Node
## KitchenManager —— 家庭厨房 MVP（厨房冻结包 K4/K5 的最小可玩实现）
## 8 道料理、料理台 + 炉灶两个入口共用一块面板与一个制作槽、批量 1–5、按游戏分钟推进、
## 成品保鲜、料理图鉴与统计。业务规则只放在这里，UI 只负责显示与发起请求。

signal task_changed
signal recipe_unlocked(recipe_id: String)

const RECIPES_PATH := "res://data/recipes.json"
const MAX_BATCH := 5
const BASE_SLOTS := 1
const FACILITY_NAMES := {"counter": "料理台", "stove": "炉灶"}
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

var _by_id: Dictionary = {}


func _ready() -> void:
	_load_recipes()
	_register_item_defs()
	_unlock_initial()
	# 只订阅真实推进事件：切倍速 / 刷新 HUD / 读档都不会减少制作时间
	TimeManager.minute_advanced.connect(_on_minute_advanced)


# ---------------------------------------------------------------- 数据装载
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
		if not FACILITY_NAMES.has(String(d.get("facility", ""))):
			push_error("[kitchen] 未知设施：%s" % String(d.get("facility", "")))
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
	return String(FACILITY_NAMES.get(facility_id, facility_id))


func is_unlocked(recipe_id: String) -> bool:
	return unlocked.has(recipe_id)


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


func set_facility(facility_id: String) -> void:
	facility = facility_id if FACILITY_NAMES.has(facility_id) else "counter"


## 本次制作需要的原料总量（已乘批量）
func needs(recipe_id: String, batches: int) -> Dictionary:
	var out: Dictionary = {}
	for i in get_recipe(recipe_id).get("inputs", []):
		var item := String(i.get("item", ""))
		out[item] = int(out.get(item, 0)) + int(i.get("count", 0)) * batches
	return out


func minutes_for(recipe_id: String, batches: int) -> int:
	return int(get_recipe(recipe_id).get("minutes", 0)) * batches


func is_busy() -> bool:
	return tasks.size() >= slots()


## 灶位总数：基础 1 个，厨房扩展后 +1（D21）。这里只做产能，不改房间平面。
func slots() -> int:
	return BASE_SLOTS + slots_bonus


func task_list() -> Array:
	return tasks.duplicate(true)


## 还有几个空灶位
func free_slots() -> int:
	return maxi(0, slots() - tasks.size())


## 厨房扩展生效：只加灶位，不清正在做的菜
func apply_kitchen_extension(extra_slots: int = 1) -> void:
	slots_bonus = clampi(extra_slots, 0, 2)
	task_changed.emit()


# ---------------------------------------------------------------- 解锁
func _unlock_initial() -> void:
	for d in recipes:
		if String(d.get("unlock", "")) == "initial":
			unlocked[String(d.get("id", ""))] = {"source": "初始教学"}


## 真实收获后调用：累计收获 → 刷新食谱解锁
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
func can_craft(recipe_id: String, batches: int = 1) -> Dictionary:
	var d := get_recipe(recipe_id)
	if d.is_empty():
		return {"ok": false, "reason": "没有这道菜"}
	if not is_unlocked(recipe_id):
		return {"ok": false, "reason": "还没学会这道菜"}
	if String(d.get("facility", "")) != facility:
		return {"ok": false, "reason": "%s要在%s做" % [
			String(d.get("name", recipe_id)), facility_name(String(d.get("facility", "")))]}
	if batches < 1 or batches > MAX_BATCH:
		return {"ok": false, "reason": "一次最多做 %d 份" % MAX_BATCH}
	if is_busy():
		return {"ok": false, "reason": "厨房里还有一锅没出锅"}
	var out_item := String(d.get("item", ""))
	if InventoryManager.get_count(out_item) <= 0 and InventoryManager.bag.size() >= InventoryManager.BAG_SLOTS:
		return {"ok": false, "reason": "背包已经满了，先腾出一格"}
	var nd := needs(recipe_id, batches)
	for item in nd.keys():
		var lack := int(nd[item]) - InventoryManager.get_count(String(item))
		if lack > 0:
			return {"ok": false, "reason": "材料不够：%s 还差 %d" % [InventoryManager.item_name(String(item)), lack]}
	return {"ok": true, "reason": ""}


## 原子制作：校验 → 扣料 → 占住一个灶位；任一步失败都不改动物品
func craft(recipe_id: String, batches: int = 1) -> Dictionary:
	var chk := can_craft(recipe_id, batches)
	if not bool(chk.get("ok", false)):
		GameManager.notify(String(chk.get("reason", "做不了")))
		return {"ok": false, "message": String(chk.get("reason", "做不了"))}
	if free_slots() <= 0:
		var full := "灶位都占着，%d 个灶台同时只能做 %d 道" % [slots(), slots()]
		GameManager.notify(full)
		return {"ok": false, "message": full}
	var nd := needs(recipe_id, batches)
	for item in nd.keys():
		InventoryManager.remove_item(String(item), int(nd[item]))
	var mins := minutes_for(recipe_id, batches)
	tasks.append({
		"recipe_id": recipe_id,
		"batches": batches,
		"minutes_left": mins,
		"minutes_total": mins,
	})
	task_changed.emit()
	var d := get_recipe(recipe_id)
	AudioManager.play_sfx("sfx.kitchen.cook")
	GameManager.notify("开始做%s x%d，大约 %d 分钟" % [String(d.get("name", recipe_id)), batches, mins])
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


func _finish_task(t: Dictionary) -> void:
	var recipe_id := String(t.get("recipe_id", ""))
	var batches := int(t.get("batches", 1))
	var d := get_recipe(recipe_id)
	if d.is_empty():
		task_changed.emit()
		return
	var item := String(d.get("item", ""))
	# D4：一份产出就是一个批次，带上真实世界分钟与来源，保鲜按批次各算各的
	var added := InventoryManager.add_batch_to("bag", item, batches, abs_minutes(), "cook")
	if added < batches:
		pending[item] = int(pending.get(item, 0)) + (batches - added)
		GameManager.notify("%s做好了，但背包放不下，先放在台面上（打开厨房可收取）" % String(d.get("name", item)))
	if not made_at.has(item):
		made_at[item] = abs_minutes()
	var c: Dictionary = codex.get(recipe_id, {"first_day": TimeManager.day_index, "success": 0, "servings": 0})
	c["success"] = int(c.get("success", 0)) + 1
	c["servings"] = int(c.get("servings", 0)) + batches
	codex[recipe_id] = c
	ProfileProgress.cook_done(recipe_id, batches)
	task_changed.emit()
	if added >= batches:
		GameManager.notify("%s出锅了 x%d" % [String(d.get("name", item)), batches])


## 背包满了暂存在台面上的成品，回到厨房时领取
func collect_pending() -> int:
	var moved := 0
	for item in pending.keys().duplicate():
		var n := int(pending[item])
		if n <= 0:
			pending.erase(item)
			continue
		var added := InventoryManager.add_batch_to("bag", String(item), n, abs_minutes(), "cook")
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
		"made_at": made_at.duplicate(),
	}


func deserialize(d: Dictionary) -> void:
	unlocked.clear()
	harvested.clear()
	codex.clear()
	pending.clear()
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
	made_at.clear()
	task = {}
	tasks.clear()
	slots_bonus = 0
	facility = "counter"
	_unlock_initial()
	task_changed.emit()
