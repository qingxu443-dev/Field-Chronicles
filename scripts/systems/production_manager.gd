extends Node
## ProductionManager —— P3 加工生产内核（磨坊垂直切片）
##
## 设计口径（对《农场食品加工产业链规格》§6 / §14 的最小落地）：
## · 唯一时间入口：订阅 TimeManager.minute_advanced，不建独立计时器；暂停/面板打开时时间不推进，任务自然冻结，
##   睡眠一次推进多分钟时逐分钟结算，不丢任务也不重复产出。
## · 原料在入队时一次性锁定并从仓库扣除，任务快照锁定配方版本与数量；取消只允许未开始的任务并原样退料。
## · 成品先进设施输出槽（有容量上限），玩家领取后才进仓库；输出槽满时任务停在
##   COMPLETED_WAITING_OUTPUT，不丢成品、也不启动下一单（对应规格 §6.1 / §6.2）。
## · 每张任务卡带 tx 幂等键：重复点击/重复事件不会重复扣料或重复产出。
##
## 明确没做（留给后续阶段）：品质数值继承、副产品、能源/用水扣费、多生产槽与设备升级。
## 这些要求先有品质与能源系统，不能在这里先拍数字。

signal production_changed

const DATA_PATH := "res://data/processing_recipes.json"
const SAVE_BLOCK_VERSION := 2
const MAX_QUEUE := 5
const RECENT_CAP := 10
const TX_CACHE_CAP := 64
const STORAGE_CONTAINER := "warehouse"
const STATE_IDLE := "IDLE"
const STATE_RUNNING := "RUNNING"
const STATE_QUEUED := "QUEUED"
const STATE_DELIVERED := "DELIVERED"
## 已完成但输出槽放不下：任务保留在队列，领取后自动落槽，不会重复产出
const STATE_WAITING_OUTPUT := "COMPLETED_WAITING_OUTPUT"
const DEFAULT_OUTPUT_CAPACITY := 20
const STATE_NAMES := {
	"IDLE": "空闲", "RUNNING": "生产中", "QUEUED": "排队中",
	"DELIVERED": "已完成", "COMPLETED_WAITING_OUTPUT": "完成待取",
}

var recipes: Dictionary = {}      # recipe_id -> 定义
var queues: Dictionary = {}       # instance_id -> Array[task]
var buffers: Dictionary = {}      # instance_id -> Array[{item, n, created}] 输出槽（成品权威暂存区）
var recent: Array = []            # 最近完成的成品（只做展示与追溯，不是库存权威）
var _loaded := false
var _tx_cache: Dictionary = {}
var _tx_order: Array = []
var _seq := 0


func _ready() -> void:
	ensure_loaded()
	TimeManager.minute_advanced.connect(_on_minute)


func ensure_loaded() -> void:
	if _loaded:
		return
	_load_recipes()


func _load_recipes() -> void:
	recipes.clear()
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		push_error("[production] 读不到 %s" % DATA_PATH)
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_error("[production] processing_recipes.json 解析失败")
		return
	for raw in data.get("recipes", []):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var r: Dictionary = raw
		var rid := String(r.get("id", ""))
		if rid == "" or (r.get("inputs", []) as Array).is_empty() or (r.get("outputs", []) as Array).is_empty():
			push_warning("[production] 配方缺 id/输入/输出：%s" % rid)
			continue
		recipes[rid] = r.duplicate(true)
	_loaded = true


## 某类设施可用配方：按 recipe.facility == 设施定义 id 过滤
func recipes_for_facility(facility_id: String) -> Array:
	var out: Array = []
	for rid in recipes.keys():
		if String((recipes[rid] as Dictionary).get("facility", "")) != facility_id:
			continue
		out.append(recipe_view(String(rid)))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return String(a.get("id", "")) < String(b.get("id", "")))
	return out


func facility_def_id(instance_id: String) -> String:
	var inst := BuildingManager.get_instance(instance_id)
	if inst == null:
		return ""
	return inst.definition_id


func output_capacity(instance_id: String) -> int:
	var def: Dictionary = BuildingManager.defs.get(facility_def_id(instance_id), {})
	return maxi(1, int(def.get("output_capacity", DEFAULT_OUTPUT_CAPACITY)))


func buffer_units(instance_id: String) -> int:
	var n := 0
	for raw in buffers.get(instance_id, []):
		n += maxi(0, int((raw as Dictionary).get("n", 0)))
	return n


func buffer_space(instance_id: String) -> int:
	return maxi(0, output_capacity(instance_id) - buffer_units(instance_id))


func recipe_list() -> Array:
	var out: Array = []
	for rid in recipes.keys():
		out.append(recipe_view(String(rid)))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return String(a.get("id", "")) < String(b.get("id", "")))
	return out


## 单个配方的展示数据：材料够不够、单批耗时、产物
func recipe_view(recipe_id: String) -> Dictionary:
	var r: Dictionary = recipes.get(recipe_id, {})
	if r.is_empty():
		return {}
	var inputs: Array = []
	var ready := true
	for raw in r.get("inputs", []):
		var inp: Dictionary = raw
		var iid := String(inp.get("item", ""))
		var need := maxi(1, int(inp.get("need", 1)))
		var have := InventoryManager.count_in(STORAGE_CONTAINER, iid)
		if have < need:
			ready = false
		inputs.append({"item": iid, "name": InventoryManager.item_name(iid), "need": need, "have": have})
	var outputs: Array = []
	for raw in r.get("outputs", []):
		var o: Dictionary = raw
		var oid := String(o.get("item", ""))
		outputs.append({"item": oid, "name": InventoryManager.item_name(oid), "n": maxi(1, int(o.get("n", 1)))})
	return {
		"id": recipe_id,
		"name": String(r.get("name", recipe_id)),
		"facility": String(r.get("facility", "")),
		"minutes": maxi(1, int(r.get("minutes", 60))),
		"inputs": inputs,
		"outputs": outputs,
		"ready": ready,
		"desc": String(r.get("desc", "")),
	}


## 入队：锁定并扣除全部原料，快照配方；设施当前没任务时立即开始
func enqueue(instance_id: String, recipe_id: String, batches: int = 1, tx_id: String = "") -> Dictionary:
	var tx := tx_id if tx_id != "" else _next_tx()
	var cached: Dictionary = _tx_cache.get(tx, {})
	if not cached.is_empty():
		var dup := cached.duplicate(true)
		dup["repeat"] = true
		return dup
	var r: Dictionary = recipes.get(recipe_id, {})
	if r.is_empty():
		return _fail("没有这个加工配方：%s" % recipe_id)
	if instance_id == "":
		return _fail("没有指定加工设施")
	if BuildingManager.get_instance(instance_id) == null:
		return _fail("设施不存在或已拆除：%s" % instance_id)
	var fac := facility_def_id(instance_id)
	if String(r.get("facility", "")) != fac:
		return _fail("这道配方不能在%s上做（需要 %s）" % [
			String((BuildingManager.defs.get(fac, {}) as Dictionary).get("name", fac)), String(r.get("facility", ""))])
	batches = clampi(batches, 1, 10)
	var q: Array = queues.get(instance_id, [])
	var queued := 0
	for t in q:
		if String((t as Dictionary).get("state", "")) != STATE_DELIVERED:
			queued += 1
	if queued >= MAX_QUEUE:
		return _fail("这台设施已经排了 %d 个任务（上限 %d），等它做完再来" % [queued, MAX_QUEUE])
	# 先整体校验，再原子扣除；任何一项不够都不动库存
	var need_total: Array = []
	for raw in r.get("inputs", []):
		var inp: Dictionary = raw
		var iid := String(inp.get("item", ""))
		var need := maxi(1, int(inp.get("need", 1))) * batches
		var have := InventoryManager.count_in(STORAGE_CONTAINER, iid)
		if have < need:
			return _fail("仓库里的%s不够：要 %d，只有 %d（先把原料放进仓库）" % [
				InventoryManager.item_name(iid), need, have])
		need_total.append({"item": iid, "need": need})
	for n in need_total:
		var removed := InventoryManager.remove_from(STORAGE_CONTAINER, String(n["item"]), int(n["need"]))
		if removed < int(n["need"]):
			# 理论上不会发生（前面已校验）；万一被别的系统插队，按已扣部分全额退回
			for back in need_total:
				InventoryManager.add_to(STORAGE_CONTAINER, String(back["item"]), int(back["need"]), "production_revert")
			return _fail("原料扣除失败，已全部退回")
	_seq += 1
	var snapshot: Dictionary = {
		"recipe_id": recipe_id,
		"recipe_name": String(r.get("name", recipe_id)),
		"minutes": maxi(1, int(r.get("minutes", 60))),
		"inputs": need_total,
		"outputs": (r.get("outputs", []) as Array).duplicate(true),
		"batches": batches,
	}
	var task := {
		"task_id": "prod_%06d" % _seq,
		"recipe_id": recipe_id,
		"state": STATE_QUEUED,
		"batches": batches,
		"minutes_total": int(snapshot["minutes"]) * batches,
		"minutes_left": int(snapshot["minutes"]) * batches,
		"queued_at": int(TimeManager.world_minutes_total),
		"started_at": -1,
		"snapshot": snapshot,
		"tx": tx,
	}
	q.append(task)
	queues[instance_id] = q
	_maybe_start(instance_id)
	var msg := "排队 %s x%d（%d 分钟）" % [String(task["snapshot"]["recipe_name"]), batches, int(task["minutes_total"])]
	GameManager.notify(msg)
	production_changed.emit()
	var res := {"ok": true, "message": msg, "task": task.duplicate(true), "tx": tx}
	_tx_store(tx, res)
	return res


## 取消：只允许还没开始的任务，原料原样退回仓库
func cancel(instance_id: String, task_id: String, tx_id: String = "") -> Dictionary:
	var tx := tx_id if tx_id != "" else _next_tx()
	var cached: Dictionary = _tx_cache.get(tx, {})
	if not cached.is_empty():
		return cached
	var q: Array = queues.get(instance_id, [])
	for i in q.size():
		var t: Dictionary = q[i]
		if String(t.get("task_id", "")) != task_id:
			continue
		if String(t.get("state", "")) != STATE_QUEUED:
			return _fail("这个任务已经开工，不能取消（已投入的原料不退）")
		for raw in (t["snapshot"] as Dictionary).get("inputs", []):
			var inp: Dictionary = raw
			InventoryManager.add_to(STORAGE_CONTAINER, String(inp["item"]), int(inp["need"]), "production_cancel")
		q.remove_at(i)
		queues[instance_id] = q
		production_changed.emit()
		var msg := "已取消「%s」，原料退回仓库" % String((t["snapshot"] as Dictionary).get("recipe_name", ""))
		GameManager.notify(msg)
		var res := {"ok": true, "message": msg, "tx": tx}
		_tx_store(tx, res)
		return res
	return _fail("没有这个任务")


func _next_tx() -> String:
	_seq += 1
	return "prod_tx_%06d" % _seq


func _tx_store(tx: String, res: Dictionary) -> void:
	_tx_cache[tx] = res.duplicate(true)
	_tx_order.append(tx)
	while _tx_order.size() > TX_CACHE_CAP:
		var old: String = _tx_order.pop_front()
		_tx_cache.erase(old)


func _fail(message: String) -> Dictionary:
	return {"ok": false, "message": message}


# ---------------------------------------------------------------- 时间推进
func _on_minute(_total: int) -> void:
	for iid in queues.keys():
		_advance_facility(String(iid), 1)
	production_changed.emit()


func _advance_facility(instance_id: String, minutes: int) -> void:
	_try_flush(instance_id)
	var q: Array = queues.get(instance_id, [])
	if q.is_empty():
		return
	_maybe_start(instance_id)
	var running: Dictionary = {}
	for t in q:
		if String((t as Dictionary).get("state", "")) == STATE_RUNNING:
			running = t
			break
	if running.is_empty():
		return
	running["minutes_left"] = maxi(0, int(running.get("minutes_left", 0)) - minutes)
	if int(running["minutes_left"]) > 0:
		return
	_complete(instance_id, running)


func _maybe_start(instance_id: String) -> void:
	var q: Array = queues.get(instance_id, [])
	for t in q:
		if String((t as Dictionary).get("state", "")) == STATE_RUNNING:
			return
	for t in q:
		var task: Dictionary = t
		if String(task.get("state", "")) == STATE_QUEUED:
			task["state"] = STATE_RUNNING
			task["started_at"] = int(TimeManager.world_minutes_total)
			return


func _complete(instance_id: String, task: Dictionary) -> void:
	var snap: Dictionary = task.get("snapshot", {})
	var batches := maxi(1, int(task.get("batches", 1)))
	var produced: Array = []
	var units := 0
	for raw in snap.get("outputs", []):
		var o: Dictionary = raw
		var iid := String(o.get("item", ""))
		var n := maxi(1, int(o.get("n", 1))) * batches
		produced.append({"item": iid, "n": n})
		units += n
	task["outputs_pending"] = produced
	task["completed_at"] = int(TimeManager.world_minutes_total)
	if units > buffer_space(instance_id):
		task["state"] = STATE_WAITING_OUTPUT
		GameManager.notify("%s完成，但输出槽只剩 %d 格：先领取成品再继续" % [
			String(snap.get("recipe_name", task.get("recipe_id", ""))), buffer_space(instance_id)])
		production_changed.emit()
		return
	_deliver_task(instance_id, task, produced)


## 把任务成品真正放进输出槽，并从活动队列移除（只有这里会写成品，重复推进不会二次产出）
func _deliver_task(instance_id: String, task: Dictionary, produced: Array) -> void:
	var created := int(TimeManager.world_minutes_total)
	var buf: Array = buffers.get(instance_id, [])
	for raw in produced:
		var o: Dictionary = raw
		buf.append({"item": String(o.get("item", "")), "n": int(o.get("n", 0)),
			"created": created, "task_id": String(task.get("task_id", ""))})
	buffers[instance_id] = buf
	task["state"] = STATE_DELIVERED
	task.erase("outputs_pending")
	var snap: Dictionary = task.get("snapshot", {})
	var name := String(snap.get("recipe_name", task.get("recipe_id", "")))
	recent.append({
		"instance_id": instance_id,
		"task_id": String(task.get("task_id", "")),
		"recipe_name": name,
		"outputs": produced,
		"completed_at": created,
	})
	while recent.size() > RECENT_CAP:
		recent.pop_front()
	GameManager.notify("%s完成：%s（在输出槽，记得领取）" % [name, _outputs_text(produced)])
	AudioManager.play_ui("ui.craft_done")
	var dedupe := "production_done:%s" % String(task.get("task_id", ""))
	JournalManager.log_event("production", "production_done", {"a": name}, instance_id, true, dedupe)
	var q: Array = queues.get(instance_id, [])
	for i in q.size():
		if String((q[i] as Dictionary).get("task_id", "")) == String(task.get("task_id", "")):
			q.remove_at(i)
			break
	queues[instance_id] = q
	_maybe_start(instance_id)


## 输出槽腾出空间后，把"完成待取"的任务依次落槽
func _try_flush(instance_id: String) -> void:
	var q: Array = queues.get(instance_id, [])
	for t in q:
		var task: Dictionary = t
		if String(task.get("state", "")) != STATE_WAITING_OUTPUT:
			continue
		var pending: Array = task.get("outputs_pending", [])
		var units := 0
		for raw in pending:
			units += int((raw as Dictionary).get("n", 0))
		if units > buffer_space(instance_id):
			return
		_deliver_task(instance_id, task, pending)
		return


## 领取输出槽成品：按条目转移到仓库，放不下的留在槽里；领取后自动尝试恢复待取任务
func claim(instance_id: String, tx_id: String = "") -> Dictionary:
	var tx := tx_id if tx_id != "" else _next_tx()
	var cached: Dictionary = _tx_cache.get(tx, {})
	if not cached.is_empty():
		return cached
	var buf: Array = buffers.get(instance_id, [])
	if buf.is_empty():
		return _fail("输出槽是空的")
	var moved: Array = []
	var keep: Array = []
	for raw in buf:
		var b: Dictionary = raw
		var iid := String(b.get("item", ""))
		var n := int(b.get("n", 0))
		var added := InventoryManager.add_to(STORAGE_CONTAINER, iid, n, "processing_claim")
		if added > 0:
			moved.append({"item": iid, "n": added})
		if added < n:
			keep.append({"item": iid, "n": n - added, "created": int(b.get("created", 0)), "task_id": String(b.get("task_id", ""))})
	buffers[instance_id] = keep
	_try_flush(instance_id)
	production_changed.emit()
	var msg := "领取：%s" % (_outputs_text(moved) if not moved.is_empty() else "仓库放不下，成品仍在输出槽")
	GameManager.notify(msg)
	var res := {"ok": true, "message": msg, "moved": moved, "tx": tx,
		"remaining": buffer_units(instance_id)}
	_tx_store(tx, res)
	return res


func _outputs_text(outputs: Array) -> String:
	var parts: Array = []
	for raw in outputs:
		var o: Dictionary = raw
		parts.append("%s x%d" % [InventoryManager.item_name(String(o.get("item", ""))), int(o.get("n", 0))])
	return "、".join(PackedStringArray(parts))


# ---------------------------------------------------------------- 查询
func status(instance_id: String) -> Dictionary:
	var q: Array = queues.get(instance_id, [])
	var running: Dictionary = {}
	var queued := 0
	var waiting := 0
	for t in q:
		var task: Dictionary = t
		if String(task.get("state", "")) == STATE_RUNNING:
			running = task.duplicate(true)
		elif String(task.get("state", "")) == STATE_QUEUED:
			queued += 1
		elif String(task.get("state", "")) == STATE_WAITING_OUTPUT:
			waiting += 1
	var outputs: Array = []
	for raw in recent:
		var r: Dictionary = raw
		if String(r.get("instance_id", "")) == instance_id:
			outputs.append(r.duplicate(true))
	var state := STATE_IDLE
	if waiting > 0:
		state = STATE_WAITING_OUTPUT
	elif not running.is_empty():
		state = STATE_RUNNING
	elif queued > 0:
		state = STATE_QUEUED
	return {
		"instance_id": instance_id,
		"state": state,
		"state_name": STATE_NAMES.get(state, ""),
		"running": running,
		"queued": queued,
		"waiting": waiting,
		"tasks": q.duplicate(true),
		"queue_limit": MAX_QUEUE,
		"recent": outputs,
		"buffer": buffers.get(instance_id, []).duplicate(true),
		"buffer_units": buffer_units(instance_id),
		"buffer_capacity": output_capacity(instance_id),
	}


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"version": SAVE_BLOCK_VERSION,
		"queues": queues.duplicate(true),
		"buffers": buffers.duplicate(true),
		"recent": recent.duplicate(true),
		"seq": _seq,
		"tx": _tx_cache.duplicate(true),
	}


func deserialize(data: Dictionary) -> void:
	queues = {}
	buffers = {}
	recent = []
	_seq = 0
	_tx_cache = {}
	_tx_order = []
	if data.is_empty():
		return
	var q: Variant = data.get("queues", {})
	if q is Dictionary:
		for iid in (q as Dictionary).keys():
			var arr: Array = []
			for raw in (q as Dictionary)[iid]:
				if typeof(raw) == TYPE_DICTIONARY:
					arr.append((raw as Dictionary).duplicate(true))
			queues[String(iid)] = arr
	var bf: Variant = data.get("buffers", {})
	if bf is Dictionary:
		for iid in (bf as Dictionary).keys():
			var arr2: Array = []
			for raw in (bf as Dictionary)[iid]:
				if typeof(raw) == TYPE_DICTIONARY:
					arr2.append((raw as Dictionary).duplicate(true))
			buffers[String(iid)] = arr2
	var rc: Variant = data.get("recent", [])
	if rc is Array:
		for raw in rc:
			if typeof(raw) == TYPE_DICTIONARY:
				recent.append((raw as Dictionary).duplicate(true))
	_seq = int(data.get("seq", 0))
	var tx: Variant = data.get("tx", {})
	if tx is Dictionary:
		_tx_cache = (tx as Dictionary).duplicate(true)
		_tx_order = (_tx_cache.keys() as Array)


func reset_new_game() -> void:
	queues = {}
	buffers = {}
	recent = []
	_seq = 0
	_tx_cache = {}
	_tx_order = []
	production_changed.emit()
