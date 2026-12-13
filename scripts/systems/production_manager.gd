extends Node
## ProductionManager —— P3 加工生产内核（磨坊垂直切片）
##
## 设计口径（对《农场食品加工产业链规格》§6 / §14 的最小落地）：
## · 唯一时间入口：订阅 TimeManager.minute_advanced，不建独立计时器；暂停/面板打开时时间不推进，任务自然冻结，
##   睡眠一次推进多分钟时逐分钟结算，不丢任务也不重复产出。
## · 原料在入队时一次性锁定并从仓库扣除，任务快照锁定配方版本与数量；取消只允许未开始的任务并原样退料。
## · 成品直接进仓库（本作仓库无容量上限，等价于"输出槽足够"），同时写入来源批次，便于后续追溯。
## · 每张任务卡带 tx 幂等键：重复点击/重复事件不会重复扣料或重复产出。
##
## 明确没做（留给后续 P3 阶段）：输出槽满导致的 BLOCKED_OUTPUT、品质数值继承、副产品、
## 能源/用水扣费、多设施并行排程。这些都要求先有品质与能源系统，不能在这里先拍数字。

signal production_changed

const DATA_PATH := "res://data/processing_recipes.json"
const SAVE_BLOCK_VERSION := 1
const MAX_QUEUE := 5
const RECENT_CAP := 10
const TX_CACHE_CAP := 64
const STORAGE_CONTAINER := "warehouse"
const STATE_IDLE := "IDLE"
const STATE_RUNNING := "RUNNING"
const STATE_QUEUED := "QUEUED"
const STATE_DELIVERED := "DELIVERED"
const STATE_NAMES := {
	"IDLE": "空闲", "RUNNING": "生产中", "QUEUED": "排队中", "DELIVERED": "已完成",
}

var recipes: Dictionary = {}      # recipe_id -> 定义
var queues: Dictionary = {}       # instance_id -> Array[task]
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
	for raw in snap.get("outputs", []):
		var o: Dictionary = raw
		var iid := String(o.get("item", ""))
		var n := maxi(1, int(o.get("n", 1))) * batches
		var added := InventoryManager.add_to(STORAGE_CONTAINER, iid, n, "processing")
		if added < n:
			# 仓库拒收（理论上本作无上限）：保留任务为待领取，不丢成品
			task["state"] = STATE_QUEUED
			task["minutes_left"] = 1
			GameManager.notify("仓库放不下%s，成品先留在%s" % [InventoryManager.item_name(iid), instance_id])
			return
		produced.append({"item": iid, "n": n})
	task["state"] = STATE_DELIVERED
	task["completed_at"] = int(TimeManager.world_minutes_total)
	var name := String(snap.get("recipe_name", task.get("recipe_id", "")))
	recent.append({
		"instance_id": instance_id,
		"task_id": String(task.get("task_id", "")),
		"recipe_name": name,
		"outputs": produced,
		"completed_at": int(TimeManager.world_minutes_total),
	})
	while recent.size() > RECENT_CAP:
		recent.pop_front()
	GameManager.notify("%s完成：%s" % [name, _outputs_text(produced)])
	AudioManager.play_ui("ui.craft_done")
	var dedupe := "production_done:%s" % String(task.get("task_id", ""))
	JournalManager.log_event("production", "production_done", {"a": name}, instance_id, true, dedupe)
	# 队列里只保留未完成的；已完成任务从活动队列移除（成品已在仓库与 recent 里）
	var q: Array = queues.get(instance_id, [])
	for i in q.size():
		if String((q[i] as Dictionary).get("task_id", "")) == String(task.get("task_id", "")):
			q.remove_at(i)
			break
	queues[instance_id] = q
	_maybe_start(instance_id)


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
	for t in q:
		var task: Dictionary = t
		if String(task.get("state", "")) == STATE_RUNNING:
			running = task.duplicate(true)
		elif String(task.get("state", "")) == STATE_QUEUED:
			queued += 1
	var outputs: Array = []
	for raw in recent:
		var r: Dictionary = raw
		if String(r.get("instance_id", "")) == instance_id:
			outputs.append(r.duplicate(true))
	return {
		"instance_id": instance_id,
		"state": STATE_RUNNING if not running.is_empty() else (STATE_QUEUED if queued > 0 else STATE_IDLE),
		"state_name": STATE_NAMES.get(STATE_RUNNING if not running.is_empty() else (STATE_QUEUED if queued > 0 else STATE_IDLE), ""),
		"running": running,
		"queued": queued,
		"tasks": q.duplicate(true),
		"queue_limit": MAX_QUEUE,
		"recent": outputs,
	}


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"version": SAVE_BLOCK_VERSION,
		"queues": queues.duplicate(true),
		"recent": recent.duplicate(true),
		"seq": _seq,
		"tx": _tx_cache.duplicate(true),
	}


func deserialize(data: Dictionary) -> void:
	queues = {}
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
	recent = []
	_seq = 0
	_tx_cache = {}
	_tx_order = []
	production_changed.emit()
