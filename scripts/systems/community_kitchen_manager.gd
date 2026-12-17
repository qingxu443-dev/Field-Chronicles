extends Node
## CommunityKitchenManager —— 社区厨房与社区餐桌周常（v1.32.0）
## 社区会堂公共灶台：不用自家厨房扩建，每锅用背包食材、每锅出 2 份社区餐食，
## 每天最多开 2 锅（按世界日重置）。周常订单每 7 天一轮、5 天期限：
## 交付背包里的社区餐食，换金与发布居民好感，累计送出份数记入存档。
##
## 说明：社区厨房独立于 KitchenManager 的 7 台家用设施与 64 道家用食谱，
## 不改变已有厨房队列、燃料、熟练度与取货口规则；只复用统一物品表与背包。

signal changed()
signal order_delivered(template_id: String, instance_id: String)

const DATA_PATH := "res://data/community_kitchen.json"
const ORDER_AVAILABLE := "available"
const ORDER_DELIVERED := "delivered"
const ORDER_EXPIRED := "expired"

var loaded := false
var daily_batches := 2
var recipes: Array = []          # 原始食谱数组
var _recipe_by_id: Dictionary = {}
var order_defs: Array = []       # 原始周常模板数组
var _order_by_id: Dictionary = {}

var batch_day := -999
var batches_used := 0
var delivered_total := 0
var records: Dictionary = {}     # 订单实例 id -> {state, day, meals}


func _ready() -> void:
	ensure_loaded()


func ensure_loaded() -> void:
	if loaded:
		return
	_load_data()
	_register_item_defs()


func _load_data() -> void:
	loaded = true
	recipes.clear()
	_recipe_by_id.clear()
	order_defs.clear()
	_order_by_id.clear()
	daily_batches = 2
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		push_error("[community_kitchen] 数据文件缺失：%s" % DATA_PATH)
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("[community_kitchen] 数据解析失败")
		return
	var data: Dictionary = parsed
	daily_batches = maxi(1, int(data.get("daily_batches", 2)))
	for raw in data.get("recipes", []):
		var r: Dictionary = raw
		var rid := String(r.get("id", ""))
		if rid == "" or _recipe_by_id.has(rid):
			continue
		if String(r.get("item", "")) == "" or (r.get("inputs", []) as Array).is_empty():
			push_error("[community_kitchen] 食谱缺产出或原料：%s" % rid)
			continue
		recipes.append(r)
		_recipe_by_id[rid] = r
	for raw2 in data.get("weekly_orders", []):
		var o: Dictionary = raw2
		var oid := String(o.get("id", ""))
		if oid == "" or _order_by_id.has(oid):
			continue
		var needs: Dictionary = o.get("needs", {})
		if needs.is_empty():
			push_error("[community_kitchen] 周常订单没有交付物：%s" % oid)
			continue
		order_defs.append(o)
		_order_by_id[oid] = o


## 社区餐食作为真实物品注册进统一物品表；图标沿用第一项主料，保持与田里同一套画风
func _register_item_defs() -> void:
	for raw in recipes:
		var d: Dictionary = raw
		var item := String(d.get("item", ""))
		if item == "":
			continue
		var inputs: Array = d.get("inputs", [])
		var first_input := String((inputs[0] as Dictionary).get("item", "")) if not inputs.is_empty() else ""
		var art := int(InventoryManager.get_def(first_input).get("art", 0))
		InventoryManager.register_item_def(item, {
			"name": String(d.get("name", item)),
			"type": "food",
			"art": art,
			"price": int(d.get("price", 0)),
			"shelf_hours": float(d.get("shelf_hours", 48.0)),
			"community_recipe": String(d.get("id", "")),
			"desc": String(d.get("desc", "")),
		})


# ---------------------------------------------------------------- 查询
func recipe_ids() -> Array:
	ensure_loaded()
	var out: Array = []
	for raw in recipes:
		out.append(String((raw as Dictionary).get("id", "")))
	return out


func get_recipe(recipe_id: String) -> Dictionary:
	ensure_loaded()
	return _recipe_by_id.get(recipe_id, {})


func order_ids() -> Array:
	ensure_loaded()
	var out: Array = []
	for raw in order_defs:
		out.append(String((raw as Dictionary).get("id", "")))
	return out


func get_order(template_id: String) -> Dictionary:
	ensure_loaded()
	return _order_by_id.get(template_id, {})


func sync_day() -> void:
	var today := int(TimeManager.day_index)
	if batch_day != today:
		batch_day = today
		batches_used = 0


func batches_left() -> int:
	sync_day()
	return maxi(0, daily_batches - batches_used)


func batches_today_used() -> int:
	sync_day()
	return batches_used


func _inputs_of(recipe: Dictionary) -> Dictionary:
	var out := {}
	for raw in recipe.get("inputs", []):
		var it: Dictionary = raw
		var iid := String(it.get("item", ""))
		if iid != "":
			out[iid] = int(out.get(iid, 0)) + int(it.get("count", 0))
	return out


func inputs_text(recipe: Dictionary) -> String:
	var parts: Array = []
	for item in _inputs_of(recipe).keys():
		parts.append("%s×%d" % [InventoryManager.item_name(String(item)), int(_inputs_of(recipe)[item])])
	return "、".join(PackedStringArray(parts))


func output_text(recipe: Dictionary) -> String:
	return "%s×%d" % [String(recipe.get("name", "")), int(recipe.get("count", 1))]


func recipe_view(recipe_id: String) -> Dictionary:
	var d := get_recipe(recipe_id)
	if d.is_empty():
		return {}
	var chk := can_cook(recipe_id)
	var out_item := String(d.get("item", ""))
	return {
		"id": recipe_id,
		"name": String(d.get("name", recipe_id)),
		"desc": String(d.get("desc", "")),
		"item": out_item,
		"item_name": InventoryManager.item_name(out_item),
		"count": int(d.get("count", 1)),
		"inputs": (d.get("inputs", []) as Array).duplicate(true),
		"inputs_text": inputs_text(d),
		"output_text": output_text(d),
		"can_cook": bool(chk.get("ok", false)),
		"reason": String(chk.get("reason", "")),
		"have": InventoryManager.get_count(out_item),
		"batch_cost": 1,
	}


func recipes_view() -> Array:
	ensure_loaded()
	var out: Array = []
	for raw in recipes:
		out.append(recipe_view(String((raw as Dictionary).get("id", ""))))
	return out


## 校验能不能开一锅：只在背包里查食材，不在这里判断背包剩余格数（制作时原子回滚）
## v1.44.0：配膳柜（社区厨房自己的储物柜）里的食材也算数，先吃柜子再吃背包
const PANTRY := "community_pantry"


func pantry_stock(item_id: String) -> int:
	return InventoryManager.count_in(PANTRY, item_id)


func have_for_cook(item_id: String) -> int:
	return InventoryManager.get_count(item_id) + pantry_stock(item_id)


func take_for_cook(item_id: String, n: int) -> int:
	var from_pantry := mini(n, pantry_stock(item_id))
	var got := 0
	if from_pantry > 0:
		got = InventoryManager.remove_from(PANTRY, item_id, from_pantry)
	if got < n:
		got += InventoryManager.remove_item(item_id, n - got)
	return got


func can_cook(recipe_id: String) -> Dictionary:
	var d := get_recipe(recipe_id)
	if d.is_empty():
		return {"ok": false, "reason": "没有这道社区食谱"}
	sync_day()
	if batches_left() <= 0:
		return {"ok": false, "reason": "今天的 %d 锅公共灶台份额用完了，明天再来" % daily_batches}
	var nd := _inputs_of(d)
	for item in nd.keys():
		var lack := int(nd[item]) - have_for_cook(String(item))
		if lack > 0:
			return {"ok": false, "reason": "材料不够：%s 还差 %d（食材放背包或社区配膳柜都算）" % [
				InventoryManager.item_name(String(item)), lack]}
	return {"ok": true, "reason": ""}


# ---------------------------------------------------------------- 制作
func cook(recipe_id: String) -> Dictionary:
	ensure_loaded()
	var chk := can_cook(recipe_id)
	if not bool(chk.get("ok", false)):
		var reason := String(chk.get("reason", "做不了"))
		GameManager.notify(reason)
		return {"ok": false, "code": "CANNOT_COOK", "reason": reason, "message": reason}
	var d := get_recipe(recipe_id)
	var nd := _inputs_of(d)
	for item in nd.keys():
		take_for_cook(String(item), int(nd[item]))
	var out_item := String(d.get("item", ""))
	var out_count := int(d.get("count", 1))
	var added := InventoryManager.add_item(out_item, out_count)
	if added < out_count:
		# 背包放不下就整锅回滚，不扣食材也不占当天份额
		if added > 0:
			InventoryManager.remove_item(out_item, added)
		for item2 in nd.keys():
			InventoryManager.add_item(String(item2), int(nd[item2]))
		var msg := "背包空间不足，放不下 %s×%d；先把背包腾一腾" % [String(d.get("name", out_item)), out_count]
		GameManager.notify(msg)
		return {"ok": false, "code": "NO_SPACE", "reason": msg, "message": msg}
	batches_used += 1
	var left := batches_left()
	GameManager.notify("社区厨房做好 %s×%d（今日还剩 %d 锅）" % [String(d.get("name", out_item)), out_count, left])
	changed.emit()
	return {"ok": true, "code": "OK", "item": out_item, "count": out_count,
		"batches_left": left, "message": "做好 %s×%d" % [String(d.get("name", out_item)), out_count]}


# ---------------------------------------------------------------- 社区餐桌周常
func _period_of(tpl: Dictionary) -> int:
	return maxi(1, int(tpl.get("period_days", 7)))


func _cycle_of(tpl: Dictionary, day: int) -> int:
	var p := _period_of(tpl)
	return int(floor(float(maxi(0, day)) / float(p)))


func order_instance_id(template_id: String, day: int = -1) -> String:
	var tpl := get_order(template_id)
	if tpl.is_empty():
		return ""
	var d := int(TimeManager.day_index) if day < 0 else day
	return "ck_%s_w%d" % [template_id, _cycle_of(tpl, d)]


func order_state_of(template_id: String, day: int = -1) -> String:
	var tpl := get_order(template_id)
	if tpl.is_empty():
		return ORDER_EXPIRED
	var d := int(TimeManager.day_index) if day < 0 else day
	var inst := order_instance_id(template_id, d)
	var rec: Dictionary = records.get(inst, {})
	if String(rec.get("state", "")) == ORDER_DELIVERED:
		return ORDER_DELIVERED
	var cycle := _cycle_of(tpl, d)
	var start_day := cycle * _period_of(tpl)
	var deadline := start_day + maxi(1, int(tpl.get("duration_days", 5))) - 1
	if d > deadline:
		return ORDER_EXPIRED
	return ORDER_AVAILABLE


func _needs_text(needs: Dictionary) -> String:
	var keys: Array = needs.keys()
	keys.sort()
	var parts: Array = []
	for raw in keys:
		var iid := String(raw)
		parts.append("%s×%d" % [InventoryManager.item_name(iid), int(needs[raw])])
	return "、".join(PackedStringArray(parts))


func _order_items_view(needs: Dictionary) -> Array:
	var keys: Array = needs.keys()
	keys.sort()
	var out: Array = []
	for raw in keys:
		var iid := String(raw)
		var need := int(needs[raw])
		var have := InventoryManager.get_count(iid)
		out.append({"item": iid, "name": InventoryManager.item_name(iid),
			"need": need, "have": have, "enough": have >= need})
	return out


func _order_ready(needs: Dictionary) -> bool:
	for raw in needs.keys():
		if InventoryManager.get_count(String(raw)) < int(needs[raw]):
			return false
	return true


func weekly_orders_current() -> Array:
	ensure_loaded()
	NpcManager.ensure_loaded()
	var day := int(TimeManager.day_index)
	var out: Array = []
	for raw in order_defs:
		var tpl: Dictionary = raw
		var tid := String(tpl.get("id", ""))
		var needs: Dictionary = tpl.get("needs", {})
		var cycle := _cycle_of(tpl, day)
		var period := _period_of(tpl)
		var start_day := cycle * period
		var deadline := start_day + maxi(1, int(tpl.get("duration_days", 5))) - 1
		var npc := String(tpl.get("npc", ""))
		out.append({
			"id": order_instance_id(tid, day),
			"template_id": tid,
			"title": String(tpl.get("title", tid)),
			"desc": String(tpl.get("desc", "")),
			"npc": npc,
			"npc_name": NpcManager.display_name(npc),
			"needs": needs.duplicate(true),
			"needs_text": _needs_text(needs),
			"items": _order_items_view(needs),
			"reward_money": int(tpl.get("reward_money", 0)),
			"reward_rel": int(tpl.get("reward_rel", 0)),
			"state": order_state_of(tid, day),
			"ready": _order_ready(needs),
			"start_day": start_day,
			"deadline_day": deadline,
			"period_days": period,
			"duration_days": int(tpl.get("duration_days", 5)),
		})
	out.sort_custom(func(a, b): return String((a as Dictionary).get("template_id", "")) < String((b as Dictionary).get("template_id", "")))
	return out


func deliver_order(template_id: String) -> Dictionary:
	ensure_loaded()
	sync_day()
	var tpl := get_order(template_id)
	if tpl.is_empty():
		var bad := "没有这条社区餐桌订单"
		GameManager.notify(bad)
		return {"ok": false, "code": "INVALID_ORDER", "reason": bad, "message": bad}
	var day := int(TimeManager.day_index)
	var state := order_state_of(template_id, day)
	if state == ORDER_DELIVERED:
		var dup := "本周这份订单已经交过了，下周再来"
		GameManager.notify(dup)
		return {"ok": false, "code": "ALREADY_DELIVERED", "reason": dup, "message": dup}
	if state == ORDER_EXPIRED:
		var exp := "本周订单已截止，下周会刷新"
		GameManager.notify(exp)
		return {"ok": false, "code": "EXPIRED", "reason": exp, "message": exp}
	var needs: Dictionary = tpl.get("needs", {})
	for raw in needs.keys():
		var iid := String(raw)
		var lack := int(needs[raw]) - have_for_cook(iid)
		if lack > 0:
			var msg := "餐食不够：%s 还差 %d（成品放背包或社区配膳柜都算）" % [InventoryManager.item_name(iid), lack]
			GameManager.notify(msg)
			return {"ok": false, "code": "NOT_ENOUGH", "reason": msg, "message": msg}
	var meals := 0
	for raw2 in needs.keys():
		var iid2 := String(raw2)
		var n := int(needs[raw2])
		take_for_cook(iid2, n)
		meals += n
	var inst := order_instance_id(template_id, day)
	var reward_money := int(tpl.get("reward_money", 0))
	if reward_money > 0:
		EconomyManager.earn(reward_money, "社区餐桌周常")
	records[inst] = {"state": ORDER_DELIVERED, "day": day, "meals": meals}
	delivered_total += meals
	var npc := String(tpl.get("npc", ""))
	var reward_rel := int(tpl.get("reward_rel", 0))
	var rel_res := {}
	if npc != "" and reward_rel > 0 and NpcManager.has_npc(npc):
		rel_res = NpcManager.apply_relationship_event(npc, "ck_%s" % inst, reward_rel, "社区餐桌周常")
	var rel_ok := bool(rel_res.get("ok", false)) if not rel_res.is_empty() else false
	var msg2 := "社区餐桌收下 %d 份餐食：+%d 金%s" % [meals, reward_money,
		("，%s好感 +%d" % [NpcManager.display_name(npc), reward_rel]) if rel_ok else ""]
	GameManager.notify(msg2)
	order_delivered.emit(template_id, inst)
	changed.emit()
	return {"ok": true, "code": "OK", "instance_id": inst, "meals": meals,
		"money": reward_money, "rel": reward_rel if rel_ok else 0, "message": msg2}


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"batch_day": batch_day,
		"batches_used": batches_used,
		"delivered_total": delivered_total,
		"records": records.duplicate(true),
	}


func deserialize(d: Dictionary) -> void:
	ensure_loaded()
	batch_day = int(d.get("batch_day", -999))
	batches_used = maxi(0, int(d.get("batches_used", 0)))
	delivered_total = maxi(0, int(d.get("delivered_total", 0)))
	records = {}
	var raw_rec: Variant = d.get("records", {})
	if typeof(raw_rec) == TYPE_DICTIONARY:
		records = (raw_rec as Dictionary).duplicate(true)
	sync_day()
	changed.emit()


func reset_new_game() -> void:
	ensure_loaded()
	batch_day = -999
	batches_used = 0
	delivered_total = 0
	records = {}
	sync_day()
	changed.emit()