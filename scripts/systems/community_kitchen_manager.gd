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
var batch_growth: Array = []     # [{need_delivered, bonus}] 累计送出越多，每天能开的锅越多
var recipes: Array = []          # 原始食谱数组
var _recipe_by_id: Dictionary = {}
var order_defs: Array = []       # 固定周常 + 时令池模板
var _order_by_id: Dictionary = {}
var order_pool: Array = []       # 时令池模板（每周抽 N 条）
var pool_draw := 2
var pool_wage_base := 40
var pool_rel := 4
var combos: Array = []           # 组合餐桌（一桌多道菜）
var _combo_by_id: Dictionary = {}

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
	order_pool.clear()
	combos.clear()
	_combo_by_id.clear()
	daily_batches = 2
	batch_growth.clear()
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
	for rawg in data.get("batch_growth", []):
		var g: Dictionary = rawg
		batch_growth.append({"need_delivered": maxi(1, int(g.get("need_delivered", 9999))),
			"bonus": maxi(0, int(g.get("bonus", 0))), "note": String(g.get("note", ""))})
	batch_growth.sort_custom(func(a, b): return int(a["need_delivered"]) < int(b["need_delivered"]))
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
	var pool: Dictionary = data.get("order_pool", {})
	pool_draw = maxi(1, int(pool.get("draw_per_week", 2)))
	pool_wage_base = int(pool.get("wage_base", 40))
	pool_rel = int(pool.get("reward_rel", 4))
	for raw3 in pool.get("templates", []):
		var t: Dictionary = raw3
		var tid := String(t.get("id", ""))
		if tid == "" or _order_by_id.has(tid):
			continue
		if String(t.get("item", "")) == "" or int(t.get("count", 0)) <= 0:
			push_error("[community_kitchen] 时令池模板缺物品或数量：%s" % tid)
			continue
		t["pool"] = true
		t["period_days"] = int(t.get("period_days", 7))
		t["duration_days"] = int(t.get("duration_days", 5))
		t["reward_rel"] = int(t.get("reward_rel", pool_rel))
		order_pool.append(t)
		order_defs.append(t)
		_order_by_id[tid] = t
	for raw4 in data.get("combos", []):
		var c: Dictionary = raw4
		var cid := String(c.get("id", ""))
		if cid == "" or _combo_by_id.has(cid) or (c.get("needs", {}) as Dictionary).is_empty():
			continue
		combos.append(c)
		_combo_by_id[cid] = c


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


## 累计送出份数带来的额外锅位（0 / 1 / 2），按 batch_growth 阈值算，不进存档
func batch_bonus() -> int:
	ensure_loaded()
	var bonus := 0
	for raw in batch_growth:
		if delivered_total >= int((raw as Dictionary).get("need_delivered", 9999)):
			bonus = int((raw as Dictionary).get("bonus", 0))
	return bonus


func batches_cap() -> int:
	return daily_batches + batch_bonus()


func batches_left() -> int:
	sync_day()
	return maxi(0, batches_cap() - batches_used)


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
		"seasons": seasons_of(d),
		"season_text": season_text(d),
		"in_season": in_season(d),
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


func seasons_of(recipe: Dictionary) -> Array:
	var out: Array = []
	for raw in recipe.get("seasons", []):
		out.append(int(raw))
	return out


func in_season(recipe: Dictionary, day: int = -1) -> bool:
	var ss := seasons_of(recipe)
	if ss.is_empty():
		return true
	var d := int(TimeManager.day_index) if day < 0 else day
	var season := int(d / TimeManager.DAYS_PER_SEASON) % 4
	return ss.has(season)


const SEASON_NAMES := ["春", "夏", "秋", "冬"]


func season_text(recipe: Dictionary) -> String:
	var ss := seasons_of(recipe)
	if ss.is_empty():
		return "四季"
	var parts: Array = []
	for sv in ss:
		parts.append(SEASON_NAMES[int(sv) % 4])
	return "、".join(PackedStringArray(parts)) + "季"


func can_cook(recipe_id: String) -> Dictionary:
	var d := get_recipe(recipe_id)
	if d.is_empty():
		return {"ok": false, "reason": "没有这道社区食谱"}
	sync_day()
	if not in_season(d):
		return {"ok": false, "reason": "这道菜只在%s做，现在不是时候" % season_text(d)}
	if batches_left() <= 0:
		return {"ok": false, "reason": "今天的 %d 锅公共灶台份额用完了，明天再来" % batches_cap()}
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
	if not order_active(tpl, d):
		return ORDER_EXPIRED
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


## 稳定哈希（djb2），只用来按周期号挑时令单，不用随机数
func _hash(text: String) -> int:
	var h := 5381
	for i in range(text.length()):
		h = (h * 33 + text.unicode_at(i)) & 0x7fffffff
	return h


func _day_season(day: int) -> int:
	return int(maxi(0, day) / TimeManager.DAYS_PER_SEASON) % 4


func template_in_season(tpl: Dictionary, day: int) -> bool:
	var ss: Array = tpl.get("seasons", [])
	if ss.is_empty():
		return true
	for raw in ss:
		if int(raw) == _day_season(day):
			return true
	return false


## 某一周期实际挂出来的时令单 id 列表：先按季节过滤，再按 (模板id|周期号) 哈希排序取前 N 条
func pool_draws(block: int) -> Array:
	var day := block * 7
	var candidates: Array = []
	for raw in order_pool:
		var t: Dictionary = raw
		if template_in_season(t, day):
			candidates.append(t)
	if candidates.is_empty():
		for raw2 in order_pool:
			candidates.append(raw2)
	candidates.sort_custom(func(a, b):
		var ha := _hash("%s|%d" % [String(a.get("id", "")), block])
		var hb := _hash("%s|%d" % [String(b.get("id", "")), block])
		if ha == hb:
			return String(a.get("id", "")) < String(b.get("id", ""))
		return ha < hb)
	var out: Array = []
	for i in range(mini(pool_draw, candidates.size())):
		out.append(String((candidates[i] as Dictionary).get("id", "")))
	return out


func order_active(tpl: Dictionary, day: int = -1) -> bool:
	if not bool(tpl.get("pool", false)):
		return true
	var d := int(TimeManager.day_index) if day < 0 else day
	return pool_draws(int(d / 7)).has(String(tpl.get("id", "")))


func _recipe_price(item_id: String) -> int:
	for raw in recipes:
		if String((raw as Dictionary).get("item", "")) == item_id:
			return int((raw as Dictionary).get("price", 0))
	return int(InventoryManager.get_def(item_id).get("price", 0))


## 时令单在运行期补出 needs / reward：一条模板 = 一种菜 × count，报酬按菜价 + 跑腿费
func _resolve_pool_order(tpl: Dictionary) -> Dictionary:
	var item := String(tpl.get("item", ""))
	var count := maxi(1, int(tpl.get("count", 1)))
	var out := tpl.duplicate(true)
	var needs := {}
	needs[item] = count
	out["needs"] = needs
	out["reward_money"] = _recipe_price(item) * count + pool_wage_base
	out["reward_rel"] = int(tpl.get("reward_rel", pool_rel))
	out["desc"] = String(tpl.get("desc", ""))
	return out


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
		if bool(tpl.get("pool", false)):
			if not pool_draws(int(day / 7)).has(tid):
				continue
			tpl = _resolve_pool_order(tpl)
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
	if not order_active(tpl, day):
		var off := "这周的时令单里没有这一道，下周再来看看"
		GameManager.notify(off)
		return {"ok": false, "code": "NOT_ACTIVE", "reason": off, "message": off}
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


# ---------------------------------------------------------------- 组合餐桌
## 组合单：一桌要两三道菜，凑齐才收；和单菜周常同一套周期与记录结构，key 前缀 ckc_
func combo_ids() -> Array:
	ensure_loaded()
	var out: Array = []
	for raw in combos:
		out.append(String((raw as Dictionary).get("id", "")))
	return out


func get_combo(combo_id: String) -> Dictionary:
	ensure_loaded()
	return _combo_by_id.get(combo_id, {})


func combo_active(combo: Dictionary, day: int = -1) -> bool:
	var ss: Array = combo.get("seasons", [])
	if ss.is_empty():
		return true
	var season := _day_season(int(TimeManager.day_index) if day < 0 else day)
	for raw in ss:
		if int(raw) == season:
			return true
	return false


func combo_instance_id(combo_id: String, day: int = -1) -> String:
	var c := get_combo(combo_id)
	if c.is_empty():
		return ""
	var d := int(TimeManager.day_index) if day < 0 else day
	return "ckc_%s_w%d" % [combo_id, _cycle_of(c, d)]


func combo_state_of(combo_id: String, day: int = -1) -> String:
	var c := get_combo(combo_id)
	if c.is_empty():
		return ORDER_EXPIRED
	var d := int(TimeManager.day_index) if day < 0 else day
	if not combo_active(c, d):
		return ORDER_EXPIRED
	var inst := combo_instance_id(combo_id, d)
	var rec: Dictionary = records.get(inst, {})
	if String(rec.get("state", "")) == ORDER_DELIVERED:
		return ORDER_DELIVERED
	var cycle := _cycle_of(c, d)
	var start_day := cycle * _period_of(c)
	var deadline := start_day + maxi(1, int(c.get("duration_days", 5))) - 1
	if d > deadline:
		return ORDER_EXPIRED
	return ORDER_AVAILABLE


func weekly_combos_current() -> Array:
	ensure_loaded()
	NpcManager.ensure_loaded()
	var day := int(TimeManager.day_index)
	var out: Array = []
	for raw in combos:
		var c: Dictionary = raw
		if not combo_active(c, day):
			continue
		var cid := String(c.get("id", ""))
		var needs: Dictionary = c.get("needs", {})
		var cycle := _cycle_of(c, day)
		var period := _period_of(c)
		var start_day := cycle * period
		var deadline := start_day + maxi(1, int(c.get("duration_days", 5))) - 1
		var npc := String(c.get("npc", ""))
		out.append({
			"id": combo_instance_id(cid, day),
			"template_id": cid,
			"combo": true,
			"title": String(c.get("title", cid)),
			"desc": String(c.get("desc", "")),
			"npc": npc,
			"npc_name": NpcManager.display_name(npc),
			"needs": needs.duplicate(true),
			"needs_text": _needs_text(needs),
			"items": _order_items_view(needs),
			"reward_money": int(c.get("reward_money", 0)),
			"reward_rel": int(c.get("reward_rel", 0)),
			"state": combo_state_of(cid, day),
			"ready": _order_ready(needs),
			"start_day": start_day,
			"deadline_day": deadline,
			"period_days": period,
			"duration_days": int(c.get("duration_days", 5)),
		})
	return out


func deliver_combo(combo_id: String) -> Dictionary:
	ensure_loaded()
	sync_day()
	var c := get_combo(combo_id)
	if c.is_empty():
		var bad := "没有这桌组合餐"
		GameManager.notify(bad)
		return {"ok": false, "code": "INVALID_COMBO", "reason": bad, "message": bad}
	var day := int(TimeManager.day_index)
	if not combo_active(c, day):
		var off := "这桌菜不当季，等季节到了再来"
		GameManager.notify(off)
		return {"ok": false, "code": "NOT_ACTIVE", "reason": off, "message": off}
	var state := combo_state_of(combo_id, day)
	if state == ORDER_DELIVERED:
		var dup := "这周这一桌已经上过了，下周再来"
		GameManager.notify(dup)
		return {"ok": false, "code": "ALREADY_DELIVERED", "reason": dup, "message": dup}
	if state == ORDER_EXPIRED:
		var exp := "这桌菜本周已截止，下周会刷新"
		GameManager.notify(exp)
		return {"ok": false, "code": "EXPIRED", "reason": exp, "message": exp}
	var needs: Dictionary = c.get("needs", {})
	for raw in needs.keys():
		var iid := String(raw)
		var lack := int(needs[raw]) - have_for_cook(iid)
		if lack > 0:
			var msg := "这桌还差：%s ×%d（成品放背包或社区配膳柜都算）" % [InventoryManager.item_name(iid), lack]
			GameManager.notify(msg)
			return {"ok": false, "code": "NOT_ENOUGH", "reason": msg, "message": msg}
	var meals := 0
	for raw2 in needs.keys():
		var n := int(needs[raw2])
		take_for_cook(String(raw2), n)
		meals += n
	var inst := combo_instance_id(combo_id, day)
	var reward_money := int(c.get("reward_money", 0))
	if reward_money > 0:
		EconomyManager.earn(reward_money, "社区组合餐桌")
	records[inst] = {"state": ORDER_DELIVERED, "day": day, "meals": meals, "combo": true}
	delivered_total += meals
	var npc := String(c.get("npc", ""))
	var reward_rel := int(c.get("reward_rel", 0))
	var rel_res := {}
	if npc != "" and reward_rel > 0 and NpcManager.has_npc(npc):
		rel_res = NpcManager.apply_relationship_event(npc, "ck_%s" % inst, reward_rel, "社区组合餐桌")
	var rel_ok := bool(rel_res.get("ok", false)) if not rel_res.is_empty() else false
	var msg2 := "组合餐桌上齐 %d 份：+%d 金%s" % [meals, reward_money,
		("，%s好感 +%d" % [NpcManager.display_name(npc), reward_rel]) if rel_ok else ""]
	GameManager.notify(msg2)
	order_delivered.emit(combo_id, inst)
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