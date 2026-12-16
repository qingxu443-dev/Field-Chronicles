extends Node
## CraftingManager —— 工坊加工：配方队列 + 游戏分钟推进 + 待领取成品
##
## 材料在「开始加工」时一次性扣除（背包优先、仓库其次），成品不直接塞背包，
## 而是进 outputs 等玩家到木工台取走——这样加工期间背包满了也不会丢东西。

signal changed

const RECIPES_PATH := "res://data/crafting_recipes.json"
const MAX_QUEUE := 5
## 与 KitchenManager.MASTERY_STEPS 同一组门槛：手艺是按「做成几锅」长的，不分厨房还是作坊。
## 两侧公式必须始终一致，tests/test_craft_quality.gd 里有一条断言专门守着这件事。
const MASTERY_STEPS := [3, 8, 16, 30]

var recipes: Dictionary = {}
var recipe_order: Array = []
var tasks: Array = []       # [{id, recipe, remaining, total, quality}]
var outputs: Array = []     # [{item, n, quality}]
var mastery: Dictionary = {}   # recipe_id -> 已经做成几锅
var _seq: int = 0
var _loaded := false


func _ready() -> void:
	ensure_loaded()
	if TimeManager != null and not TimeManager.minute_advanced.is_connected(_on_minute_advanced):
		TimeManager.minute_advanced.connect(_on_minute_advanced)


func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var f := FileAccess.open(RECIPES_PATH, FileAccess.READ)
	if f == null:
		push_error("无法读取 crafting_recipes.json")
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		return
	for r in (data as Dictionary).get("recipes", []):
		var d: Dictionary = r
		recipes[String(d.get("id", ""))] = d
		recipe_order.append(String(d.get("id", "")))


func recipe(rid: String) -> Dictionary:
	ensure_loaded()
	return recipes.get(rid, {})


func recipe_list() -> Array:
	ensure_loaded()
	var out: Array = []
	for rid in recipe_order:
		out.append((recipes[rid] as Dictionary).duplicate(true))
	return out


## 这道配方做到几级了：0 起，最多 5 级
func mastery_count(rid: String) -> int:
	return int(mastery.get(rid, 0))


func mastery_level(rid: String) -> int:
	# 与 KitchenManager.mastery_level 完全同一条曲线：做过第一锅就有 1 级，
	# 之后每过一个门槛再 +1（3 / 8 / 16 / 30 锅），满级 5。
	var n := mastery_count(rid)
	var lv := 0 if n <= 0 else 1
	for step in MASTERY_STEPS:
		if n >= int(step):
			lv += 1
	return clampi(lv, 0, 5)


## 成品品质：原料取最差档 + 熟练加成，上限随熟练度长。确定性公式，无随机数。
## 与 KitchenManager.quality_for 同一条规则（那边测过，这边由交叉断言守着不漂移）。
func quality_for(rid: String, worst_input_quality: String) -> String:
	var lv := mastery_level(rid)
	var base := clampi(InventoryManager.quality_rank(worst_input_quality), 1, 5)
	var boost := 0
	if lv >= 3:
		boost += 1
	if lv >= 5:
		boost += 1
	var tier := mini(base + boost, 2 + lv)
	tier = clampi(tier, 1, 5)
	return String(InventoryManager.QUALITY_ORDER[tier])


## 这道配方当前材料里最差的品质。作坊取料是「背包优先、仓库其次」，所以两处都要看；
## 只看有货的那一边，避免把「没放在背包」误算成坏品质。
func worst_input_quality(rid: String) -> String:
	var r := recipe(rid)
	if r.is_empty():
		return InventoryManager.UNKNOWN
	var worst_rank := 6
	for c in r.get("cost", []):
		var cd: Dictionary = c
		var iid := String(cd.get("item", ""))
		if iid == "":
			continue
		var q := InventoryManager.UNKNOWN
		if InventoryManager.count_in("bag", iid) > 0:
			q = InventoryManager.quality_in("bag", iid)
		elif InventoryManager.count_in("warehouse", iid) > 0:
			q = InventoryManager.quality_in("warehouse", iid)
		else:
			continue
		worst_rank = mini(worst_rank, InventoryManager.quality_rank(q))
	if worst_rank >= 6:
		return InventoryManager.UNKNOWN
	return String(InventoryManager.QUALITY_ORDER[clampi(worst_rank, 0, 5)])


func is_unlocked(rid: String) -> bool:
	var r := recipe(rid)
	if r.is_empty():
		return false
	var need := String(r.get("requires_building", ""))
	if need != "" and not BuildingManager.is_placed(need):
		return false
	# 工坊阶段门槛（W1 木工区之后才有成件木活）
	if WorkshopManager != null and not WorkshopManager.recipe_level_ok(r):
		return false
	return true


## 为什么这个配方现在做不了：给 UI 显示具体原因，而不是只有灰按钮
func lock_reason(rid: String) -> String:
	var r := recipe(rid)
	if r.is_empty():
		return "没有这个配方"
	var need := String(r.get("requires_building", ""))
	if need != "" and not BuildingManager.is_placed(need):
		return "得先盖好工坊"
	if WorkshopManager != null and not WorkshopManager.recipe_level_ok(r):
		return "需要工坊升级到 W%d（%s）" % [
			int(r.get("requires_level", 0)), WorkshopManager.level_name(int(r.get("requires_level", 0)))]
	return ""


func active_task() -> Dictionary:
	return tasks[0] if not tasks.is_empty() else {}


func queue_size() -> int:
	return tasks.size()


func progress_text() -> String:
	if tasks.is_empty():
		return "木工台空着"
	var t: Dictionary = tasks[0]
	var total := maxi(int(t.get("total", 1)), 1)
	var left := maxi(int(t.get("remaining", 0)), 0)
	var pct := int(round(100.0 * float(total - left) / float(total)))
	return "%s %d%%（剩 %d 分钟）" % [String(recipe(String(t.get("recipe", ""))).get("name", "加工")), pct, left]


func can_start(rid: String) -> Dictionary:
	var r := recipe(rid)
	if r.is_empty():
		return {"ok": false, "message": "没有这个配方"}
	if not is_unlocked(rid):
		var why := lock_reason(rid)
		return {"ok": false, "message": why if why != "" else "这个配方现在做不了"}
	var rb := String(r.get("requires_building", ""))
	if rb != "" and not FacilityDurability.is_building_operational(rb):
		return {"ok": false, "message": "%s当前停用或故障，先到工坊管理站检修" % rb}
	if tasks.size() >= MAX_QUEUE:
		return {"ok": false, "message": "队列满了（最多 %d 单）" % MAX_QUEUE}
	for c in r.get("cost", []):
		var cd: Dictionary = c
		var item := String(cd.get("item", ""))
		var need := int(cd.get("need", 0))
		if _available(item) < need:
			return {"ok": false, "message": "材料不够：%s %d/%d" % [InventoryManager.item_name(item), _available(item), need]}
	return {"ok": true, "message": "可以开工"}


func start(rid: String) -> Dictionary:
	var chk := can_start(rid)
	if not bool(chk.get("ok", false)):
		return chk
	var r := recipe(rid)
	# 品质在开工那一刻定：材料马上被扣走，收工时已经查不到原料成色了
	var q_task := quality_for(rid, worst_input_quality(rid))
	for c in r.get("cost", []):
		var cd: Dictionary = c
		_take(String(cd.get("item", "")), int(cd.get("need", 0)))
	_seq += 1
	var mins := maxi(int(r.get("minutes", 60)), 1)
	tasks.append({
		"id": "task_%d" % _seq,
		"recipe": rid,
		"remaining": mins,
		"total": mins,
		"quality": q_task,
	})
	changed.emit()
	return {"ok": true, "message": "开始%s（%s）" % [String(r.get("name", "加工")), _minutes_text(mins)]}


func collect() -> Dictionary:
	if outputs.is_empty():
		return {"ok": false, "message": "还没有成品"}
	var left: Array = []
	var got: Array = []
	for o in outputs:
		var od: Dictionary = o
		var item := String(od.get("item", ""))
		var n := int(od.get("n", 0))
		var q := String(od.get("quality", InventoryManager.UNKNOWN))
		var added := InventoryManager.add_batch_to("bag", item, n, _now(), "crafting", q)
		if added > 0:
			var tail := ""
			if q != InventoryManager.UNKNOWN and q != "common":
				tail = "（%s）" % InventoryManager.quality_display(q)
			got.append("%s×%d%s" % [InventoryManager.item_name(item), added, tail])
		if added < n:
			left.append({"item": item, "n": n - added, "quality": q})
	outputs = left
	changed.emit()
	if got.is_empty():
		return {"ok": false, "message": "背包满了，腾出格子再来"}
	return {"ok": true, "message": "取走 %s" % "、".join(got)}


func output_rows() -> Array:
	var out: Array = []
	for o in outputs:
		var od: Dictionary = o
		out.append({"item": String(od.get("item", "")), "n": int(od.get("n", 0)),
			"name": InventoryManager.item_name(String(od.get("item", "")))})
	return out


func serialize() -> Dictionary:
	return {"tasks": tasks.duplicate(true), "outputs": outputs.duplicate(true),
		"seq": _seq, "mastery": mastery.duplicate()}


func deserialize(d: Dictionary) -> void:
	if d.is_empty():
		return
	tasks = (d.get("tasks", []) as Array).duplicate(true)
	outputs = (d.get("outputs", []) as Array).duplicate(true)
	_seq = maxi(int(d.get("seq", 0)), tasks.size())
	# 可选字段：老档没有熟练度记录，缺省从 0 级起，不阻塞读档
	mastery.clear()
	for k in (d.get("mastery", {}) as Dictionary).keys():
		mastery[String(k)] = int((d.get("mastery", {}) as Dictionary)[k])


func reset() -> void:
	tasks.clear()
	outputs.clear()
	mastery.clear()
	_seq = 0
	changed.emit()


func _on_minute_advanced(_total: int) -> void:
	if tasks.is_empty():
		return
	var active_recipe := recipe(String((tasks[0] as Dictionary).get("recipe", "")))
	var rb := String(active_recipe.get("requires_building", ""))
	if rb != "" and not FacilityDurability.is_building_operational(rb):
		return
	var t: Dictionary = tasks[0]
	var left := int(t.get("remaining", 0)) - 1
	if left > 0:
		tasks[0]["remaining"] = left
		return
	_finish_first()


func _finish_first() -> void:
	var t: Dictionary = tasks.pop_front()
	var r := recipe(String(t.get("recipe", "")))
	var out: Dictionary = r.get("out", {})
	var item := String(out.get("item", ""))
	var n := int(out.get("n", 1))
	var rid := String(t.get("recipe", ""))
	var q_out := String(t.get("quality", ""))
	if q_out == "":
		q_out = InventoryManager.UNKNOWN
	if item != "" and n > 0:
		_add_output(item, n, q_out)
		GameManager.notify("%s 做好了：%s×%d" % [String(r.get("name", "加工")), InventoryManager.item_name(item), n])
	# 每做成一锅记一次，和厨房同一套门槛
	mastery[rid] = mastery_count(rid) + 1
	var rb := String(r.get("requires_building", ""))
	if rb != "":
		FacilityDurability.apply_wear_building(rb, maxi(1, int(r.get("facility_wear", 2))), "crafting")
	changed.emit()


## 同物品只有同品质才合并，不同品质分开堆——否则领取时会把两档混成一档
func _add_output(item: String, n: int, quality: String = "") -> void:
	var q := quality if quality != "" else InventoryManager.UNKNOWN
	for o in outputs:
		var od: Dictionary = o
		if String(od.get("item", "")) == item and String(od.get("quality", InventoryManager.UNKNOWN)) == q:
			od["n"] = int(od.get("n", 0)) + n
			return
	outputs.append({"item": item, "n": n, "quality": q})


func _now() -> int:
	if TimeManager != null and TimeManager.has_method("get_world_minutes_total"):
		return int(TimeManager.get_world_minutes_total())
	return 0


func _available(item: String) -> int:
	return InventoryManager.count_in("bag", item) + InventoryManager.count_in("warehouse", item)


func _take(item: String, want: int) -> void:
	var left := want
	var from_bag := mini(left, InventoryManager.count_in("bag", item))
	if from_bag > 0:
		left -= InventoryManager.remove_from("bag", item, from_bag)
	if left > 0:
		InventoryManager.remove_from("warehouse", item, mini(left, InventoryManager.count_in("warehouse", item)))


func _minutes_text(mins: int) -> String:
	var d := int(mins) / 1440
	var h := (int(mins) % 1440) / 60
	if d > 0 and h > 0:
		return "%d 天 %d 小时" % [d, h]
	if d > 0:
		return "%d 天" % d
	if h <= 0:
		return "%d 分钟" % int(mins)
	return "%d 小时" % h
