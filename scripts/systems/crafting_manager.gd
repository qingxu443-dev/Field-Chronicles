extends Node
## CraftingManager —— 工坊加工：配方队列 + 游戏分钟推进 + 待领取成品
##
## 材料在「开始加工」时一次性扣除（背包优先、仓库其次），成品不直接塞背包，
## 而是进 outputs 等玩家到木工台取走——这样加工期间背包满了也不会丢东西。

signal changed

const RECIPES_PATH := "res://data/crafting_recipes.json"
const MAX_QUEUE := 5

var recipes: Dictionary = {}
var recipe_order: Array = []
var tasks: Array = []       # [{id, recipe, remaining, total, times}]
var outputs: Array = []     # [{item, n}]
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
		var added := InventoryManager.add_item(item, n)
		if added > 0:
			got.append("%s×%d" % [InventoryManager.item_name(item), added])
		if added < n:
			left.append({"item": item, "n": n - added})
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
	return {"tasks": tasks.duplicate(true), "outputs": outputs.duplicate(true), "seq": _seq}


func deserialize(d: Dictionary) -> void:
	if d.is_empty():
		return
	tasks = (d.get("tasks", []) as Array).duplicate(true)
	outputs = (d.get("outputs", []) as Array).duplicate(true)
	_seq = maxi(int(d.get("seq", 0)), tasks.size())


func reset() -> void:
	tasks.clear()
	outputs.clear()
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
	if item != "" and n > 0:
		_add_output(item, n)
		GameManager.notify("%s 做好了：%s×%d" % [String(r.get("name", "加工")), InventoryManager.item_name(item), n])
	var rb := String(r.get("requires_building", ""))
	if rb != "":
		FacilityDurability.apply_wear_building(rb, maxi(1, int(r.get("facility_wear", 2))), "crafting")
	changed.emit()


func _add_output(item: String, n: int) -> void:
	for o in outputs:
		var od: Dictionary = o
		if String(od.get("item", "")) == item:
			od["n"] = int(od.get("n", 0)) + n
			return
	outputs.append({"item": item, "n": n})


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
