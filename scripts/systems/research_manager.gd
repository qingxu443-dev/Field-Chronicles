extends Node
## D8 研究服务：把「已知信息 / 实物样本 / 行为记录 / 前置研究」四类条件合成一次可校验的开工判定。
## 关键约束：
##  - 研究不能凭空创造玩家没得到的样本：证据全部读真实系统状态（图鉴 / 日记 / 真实收获计数）。
##  - 提交样本走库存事务：先整体校验，再扣除；任何一步不足则回滚，不扣样本。
##  - 完成奖励幂等：同一项目只发一次，重复调用不会重复解锁或重复发奖励。

signal research_changed

const RESEARCH_PATH := "res://data/research.json"
const SAVE_BLOCK_VERSION := 1
const STATUS_LOCKED := "locked"
const STATUS_AVAILABLE := "available"
const STATUS_DONE := "done"

var projects: Array = []
var by_id: Dictionary = {}
var done: Dictionary = {}      # project_id -> {world_minutes, day_index, season, rewards:Array}
var flags: Dictionary = {}     # 研究产生的世界标记（给后续系统读）


func _ready() -> void:
	_load()


func _load() -> void:
	var f := FileAccess.open(RESEARCH_PATH, FileAccess.READ)
	if f == null:
		push_warning("无法读取 research.json")
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("research.json 格式错误")
		return
	projects = data.get("projects", [])
	for p in projects:
		if typeof(p) == TYPE_DICTIONARY:
			by_id[String(p.get("id", ""))] = p


func project_ids() -> Array:
	var out: Array = []
	for p in projects:
		out.append(String(p.get("id", "")))
	return out


func get_project(id: String) -> Dictionary:
	return by_id.get(id, {})


## 哪项研究奖励这道食谱（厨房面板给"未解锁"的菜写解锁提示用）；没有返回 ""
func project_title_for_recipe(recipe_id: String) -> String:
	for p in projects:
		if typeof(p) != TYPE_DICTIONARY:
			continue
		for e in p.get("unlock_effects", []):
			if typeof(e) != TYPE_DICTIONARY:
				continue
			if String(e.get("type", "")) == "recipe" and String(e.get("id", "")) == recipe_id:
				return String(p.get("title", p.get("id", "")))
	return ""


func is_done(id: String) -> bool:
	return done.has(id)


func status(id: String) -> String:
	if is_done(id):
		return STATUS_DONE
	var p := get_project(id)
	if p.is_empty():
		return STATUS_LOCKED
	for pre in p.get("prerequisites", []):
		if not is_done(String(pre)):
			return STATUS_LOCKED
	return STATUS_AVAILABLE


# ---------------------------------------------------------------- 条件校验
## 返回 {ok, code, missing:[中文缺失项], prereq, evidence, items}
func check(id: String) -> Dictionary:
	var p := get_project(id)
	if p.is_empty():
		return {"ok": false, "code": "NO_PROJECT", "missing": ["没有这项研究"], "prereq": [], "evidence": [], "items": []}
	var prereq_missing: Array = []
	for pre in p.get("prerequisites", []):
		if not is_done(String(pre)):
			prereq_missing.append(String(get_project(String(pre)).get("title", pre)))
	var evidence_missing: Array = []
	for e in p.get("required_evidence", []):
		var txt := _evidence_gap(e)
		if txt != "":
			evidence_missing.append(txt)
	var items_missing: Array = []
	for c in p.get("cost_items", []):
		var item := String(c.get("item", ""))
		var need := int(c.get("count", 1))
		var have := _total_of(item)
		if have < need:
			items_missing.append("%s ×%d（现有 %d）" % [InventoryManager.item_name(item), need, have])
	var missing: Array = []
	missing.append_array(prereq_missing)
	missing.append_array(evidence_missing)
	missing.append_array(items_missing)
	var ok := missing.is_empty() and not is_done(id)
	return {
		"ok": ok,
		"code": "OK" if ok else ("DONE" if is_done(id) else "NOT_READY"),
		"missing": missing,
		"prereq": prereq_missing,
		"evidence": evidence_missing,
		"items": items_missing,
	}


func _evidence_gap(e: Dictionary) -> String:
	var t := String(e.get("type", ""))
	match t:
		"codex":
			var kind := String(e.get("kind", ""))
			var id := String(e.get("id", ""))
			if CodexManager.is_discovered(kind, id):
				return ""
			return "图鉴里还没有「%s」" % CodexManager.display_name(kind, id)
		"harvest":
			var crop := String(e.get("crop_id", ""))
			var need := int(e.get("count", 1))
			var have := CodexManager.fact_of("crop", crop, "harvest_count")
			if have >= need:
				return ""
			var nm := String(CropManager.get_def(crop).get("name", crop))
			return "还需要亲手收获 %s（%d/%d）" % [nm, have, need]
		"harvest_any":
			var need2 := int(e.get("count", 1))
			var total := 0
			for crop_id in CropManager.order:
				total += CodexManager.fact_of("crop", String(crop_id), "harvest_count")
			if total >= need2:
				return ""
			return "累计收获还不够（%d/%d）" % [total, need2]
		"event":
			var et := String(e.get("event_type", ""))
			var need3 := int(e.get("count", 1))
			var have2 := JournalManager.count_of_type(et)
			if have2 >= need3:
				return ""
			return "还没有经历过这类事（%s %d/%d）" % [et, have2, need3]
	return ""


# ---------------------------------------------------------------- 开工
func start(id: String) -> Dictionary:
	var p := get_project(id)
	if p.is_empty():
		return {"ok": false, "code": "NO_PROJECT", "message": "没有这项研究"}
	if is_done(id):
		return {"ok": false, "code": "DONE", "message": "「%s」已经研究过了。" % String(p.get("title", id))}
	var chk := check(id)
	if not bool(chk.get("ok", false)):
		var miss: Array = chk.get("missing", [])
		return {"ok": false, "code": "NOT_READY",
			"message": "条件不足：%s" % "；".join(PackedStringArray(miss))}
	# 库存事务：先整体校验（check 已做），再扣除；不足则回滚
	var taken: Array = []   # [{store, item, count}]
	var fail := ""
	for c in p.get("cost_items", []):
		var item := String(c.get("item", ""))
		var need := int(c.get("count", 1))
		var from_bag := mini(need, InventoryManager.get_count(item))
		if from_bag > 0:
			var got := InventoryManager.remove_item(item, from_bag)
			if got < from_bag:
				fail = "%s 扣除失败" % InventoryManager.item_name(item)
				break
			taken.append({"store": "bag", "item": item, "count": got})
		var rest := need - from_bag
		if rest > 0:
			var got2 := InventoryManager.remove_from_warehouse(item, rest)
			if got2 < rest:
				fail = "%s 扣除失败" % InventoryManager.item_name(item)
				if got2 > 0:
					taken.append({"store": "warehouse", "item": item, "count": got2})
				break
			taken.append({"store": "warehouse", "item": item, "count": got2})
	if fail != "":
		_rollback(taken)
		return {"ok": false, "code": "ITEM_FAILED", "message": "提交样本失败：%s（样本未扣除）" % fail}
	var rewards := _apply_effects(p)
	done[id] = {
		"world_minutes": int(TimeManager.world_minutes_total),
		"day_index": int(TimeManager.day_index),
		"season": int(TimeManager.season),
		"rewards": rewards.duplicate(true),
	}
	var title := String(p.get("title", id))
	JournalManager.note_research(title, id)
	research_changed.emit()
	var reward_text := "、".join(PackedStringArray(rewards)) if not rewards.is_empty() else "已记入图鉴"
	return {"ok": true, "code": "OK", "message": "研究完成「%s」：%s" % [title, reward_text], "rewards": rewards}


func _rollback(taken: Array) -> void:
	for t in taken:
		var item := String(t.get("item", ""))
		var n := int(t.get("count", 0))
		if n <= 0:
			continue
		if String(t.get("store", "")) == "bag":
			InventoryManager.add_item(item, n)
		else:
			InventoryManager.add_to_warehouse(item, n)


## 奖励只发一次（done 已存在时不会走到这里）；知识/配方都通过各自系统落库
func _apply_effects(p: Dictionary) -> Array:
	var out: Array = []
	for e in p.get("unlock_effects", []):
		var t := String(e.get("type", ""))
		match t:
			"knowledge":
				var kid := String(e.get("id", ""))
				var k: Dictionary = CodexManager.knowledge.get(kid, {})
				CodexManager.discover("knowledge", kid, "研究：%s" % String(p.get("title", "")))
				out.append("知识「%s」" % String(k.get("title", kid)))
			"recipe":
				var rid := String(e.get("id", ""))
				var res := KitchenManager.grant_recipe(rid, "研究：%s" % String(p.get("title", "")))
				out.append("食谱「%s」" % String(KitchenManager.get_recipe(rid).get("name", rid)))
				if not bool(res.get("ok", false)):
					out.append("（食谱已在手上）")
			"codex":
				var kind := String(e.get("kind", ""))
				var cid := String(e.get("id", ""))
				CodexManager.discover(kind, cid, "研究：%s" % String(p.get("title", "")))
				out.append("图鉴「%s」" % CodexManager.display_name(kind, cid))
			"flag":
				var flag := String(e.get("flag", ""))
				flags[flag] = true
				out.append("解锁标记 %s" % flag)
	return out


func has_flag(flag: String) -> bool:
	return bool(flags.get(flag, false))


func _total_of(item: String) -> int:
	return InventoryManager.get_count(item) + InventoryManager.count_in("warehouse", item)


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"version": SAVE_BLOCK_VERSION,
		"done": done.duplicate(true),
		"flags": flags.duplicate(true),
	}


func deserialize(d: Dictionary) -> void:
	done = {}
	flags = {}
	if typeof(d) == TYPE_DICTIONARY:
		var dd: Dictionary = d.get("done", {})
		if typeof(dd) == TYPE_DICTIONARY:
			for k in dd:
				if typeof(dd[k]) == TYPE_DICTIONARY:
					done[String(k)] = dd[k].duplicate(true)
		var ff: Dictionary = d.get("flags", {})
		if typeof(ff) == TYPE_DICTIONARY:
			for k in ff:
				flags[String(k)] = bool(ff[k])
	research_changed.emit()


func reset_new_game() -> void:
	done = {}
	flags = {}
	research_changed.emit()
