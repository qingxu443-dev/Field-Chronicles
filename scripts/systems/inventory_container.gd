class_name InventoryContainer
extends RefCounted
## 单个库存容器（D3/D4）：物品数量 + 来源/品质元信息 + 预留量 + 产出批次
## 数量仍然只是一个 item_id -> 数量 的字典，槽位按“物品种类数”计，不引入重量/体积。
## 批次（batch）是数量的一部分切片：sum(batch.count) <= count，差额就是没有批次信息的旧库存。
## 容器不自行校验分类权限与容量，由 InventoryManager 在事务里统一判定。

const UNKNOWN := "UNKNOWN"
const LEGACY_SOURCE := "legacy_untracked"

var id: String
var display_name: String
var slots: int
var allow: Array            ## 允许的物品 type 列表；空 = 不限
var is_open: bool           ## 是否已对玩法开放
var fresh_factor: float     ## 保鲜环境倍率：1.0 = 常温，<1 更耐放（冰箱 0.25）
var stack_limit: int        ## 单格堆叠上限（D3 遗留修复）：同种物品一格最多放这么多个，超出要占新格
var data: Dictionary        ## item_id -> count，由 InventoryManager 注入并与旧 bag/warehouse 共享同一引用
var meta: Dictionary        ## item_id -> {source, quality, created}
var reserved: Dictionary    ## item_id -> 预留数量
var batches: Dictionary     ## item_id -> Array[{batch_id, count, created, source, quality, legacy, keeping, attributes}]


func _init(p_id: String, p_name: String, p_slots: int, p_allow: Array, p_open: bool, p_data: Dictionary, p_fresh_factor: float = 1.0, p_stack_limit: int = 99) -> void:
	id = p_id
	display_name = p_name
	slots = maxi(0, p_slots)
	allow = p_allow.duplicate()
	is_open = p_open
	fresh_factor = maxf(0.01, p_fresh_factor)
	stack_limit = maxi(1, p_stack_limit)
	data = p_data


# ---------------------------------------------------------------- 查询
func count(item_id: String) -> int:
	return int(data.get(item_id, 0))


## 可动用数量（扣掉被预留的部分）
func available(item_id: String) -> int:
	return maxi(0, count(item_id) - int(reserved.get(item_id, 0)))


func used_slots() -> int:
	var n := 0
	for k in data.keys():
		if int(data[k]) > 0:
			n += 1
	return n


func allows(item_type: String) -> bool:
	if allow.is_empty():
		return true
	return allow.has(item_type)


## 单种物品占几个格：每格最多 stack_limit 个
func slot_units(item_id: String) -> int:
	var n := count(item_id)
	if n <= 0:
		return 0
	return int(ceil(float(n) / float(stack_limit)))


## 真实格位占用（含同种物品溢出到第二格的情况）
func used_slot_units() -> int:
	var total := 0
	for k in data.keys():
		total += slot_units(String(k))
	return total


## 还装不装得下 n 个：种类受限、格位按 ceil(count / stack_limit) 计
func can_accept(item_id: String, item_type: String, n: int) -> bool:
	if n <= 0:
		return false
	if not allows(item_type):
		return false
	var have := count(item_id)
	var before := slot_units(item_id)
	var after := int(ceil(float(have + n) / float(stack_limit)))
	return used_slot_units() - before + after <= slots


func describe(item_id: String) -> Dictionary:
	var m: Dictionary = meta.get(item_id, {})
	return {
		"source": String(m.get("source", LEGACY_SOURCE)),
		"quality": String(m.get("quality", UNKNOWN)),
		"created": m.get("created", UNKNOWN),
	}


func has_item_meta(item_id: String) -> bool:
	return meta.has(item_id)


# ---------------------------------------------------------------- 变更
## 原样加入，不做容量/权限判定（由调用方先校验）
func add_raw(item_id: String, n: int) -> int:
	if n <= 0:
		return 0
	data[item_id] = count(item_id) + n
	return n


func _data_dec(item_id: String, n: int) -> int:
	var have := count(item_id)
	var take := mini(n, have)
	if take <= 0:
		return 0
	if have - take <= 0:
		data.erase(item_id)
		meta.erase(item_id)
		reserved.erase(item_id)
		batches.erase(item_id)
	else:
		data[item_id] = have - take
	return take


## 数量减少后，批次切片的合计不能超过实际数量：从最老的批次开始裁掉
func _trim_batches(item_id: String) -> void:
	if not batches.has(item_id):
		return
	var arr: Array = batches[item_id]
	var total := count(item_id)
	var sum := 0
	for s in arr:
		sum += int(s["count"])
	while sum > total and not arr.is_empty():
		var s0: Dictionary = arr[0]
		var take := mini(sum - total, int(s0["count"]))
		s0["count"] = int(s0["count"]) - take
		sum -= take
		if int(s0["count"]) <= 0:
			arr.pop_front()
	if arr.is_empty():
		batches.erase(item_id)
	else:
		batches[item_id] = arr


## 原样扣除，最多扣到 0
func remove_raw(item_id: String, n: int) -> int:
	if n <= 0:
		return 0
	var take := _data_dec(item_id, n)
	if take > 0:
		_trim_batches(item_id)
	return take


## 只扣除未被预留的部分
func take_available(item_id: String, n: int) -> int:
	return remove_raw(item_id, mini(n, available(item_id)))


## 记录来源与品质；已存在则不覆盖（不伪造历史）
func mark(item_id: String, source: String, quality: String = UNKNOWN, created: Variant = UNKNOWN) -> void:
	if item_id == "" or meta.has(item_id):
		return
	meta[item_id] = {"source": source, "quality": quality, "created": created}


## 把当前全部物品标记为旧存档遗留（来源未知）
func mark_all_legacy() -> void:
	for k in data.keys():
		if int(data[k]) > 0:
			mark(String(k), LEGACY_SOURCE)


# ---------------------------------------------------------------- 批次（D4）
func batch_slices(item_id: String) -> Array:
	return batches.get(item_id, [])


func batched_total(item_id: String) -> int:
	var n := 0
	for s in batch_slices(item_id):
		n += int(s["count"])
	return n


## 没有批次信息的数量（旧库存 / 尚未接入批次的产出）
func untracked_count(item_id: String) -> int:
	return maxi(0, count(item_id) - batched_total(item_id))


## 加入 n 个并记为一个新批次（batch_id 一般由 InventoryManager 统一发号）
func add_batch(item_id: String, n: int, created: int, source: String, quality: String = UNKNOWN, legacy: bool = false, batch_id: String = "", keeping: float = 1.0, attributes: Dictionary = {}) -> Dictionary:
	if n <= 0:
		return {}
	add_raw(item_id, n)
	mark(item_id, source, quality, created)
	var bid := batch_id
	if bid == "":
		bid = "b_%d_%d" % [created, Time.get_ticks_usec()]
	var slice := {
		"batch_id": bid,
		"count": n,
		"created": created,
		"source": source,
		"quality": quality,
		"legacy": legacy,
		"keeping": maxf(0.2, keeping),
		# 业务属性（鱼种/阶段/规格/来源池…）：只随批次走，不塞进 item_id
		"attributes": attributes.duplicate(true),
	}
	var arr: Array = batches.get(item_id, [])
	arr.append(slice)
	batches[item_id] = arr
	return slice


## 只挂一个批次切片，不改变数量（数量已由 add_raw 加过）
func push_batch_slice(item_id: String, n: int, created: int, source: String, quality: String, legacy: bool, batch_id: String, keeping: float = 1.0, attributes: Dictionary = {}) -> void:
	if n <= 0:
		return
	var arr: Array = batches.get(item_id, [])
	arr.append({
		"batch_id": batch_id,
		"count": n,
		"created": created,
		"source": source,
		"quality": quality,
		"legacy": legacy,
		"keeping": maxf(0.2, keeping),
		"attributes": attributes.duplicate(true),
	})
	batches[item_id] = arr


## 精准扣掉某个批次里的 n 个（丢弃腐坏料理用）
func remove_batch_slice(item_id: String, batch_id: String, n: int) -> int:
	var arr: Array = batches.get(item_id, [])
	for i in range(arr.size()):
		var s: Dictionary = arr[i]
		if String(s["batch_id"]) != batch_id:
			continue
		var take := mini(n, int(s["count"]))
		if take <= 0:
			return 0
		var removed := _data_dec(item_id, take)
		if not data.has(item_id):
			batches.erase(item_id)
			return removed
		s["count"] = int(s["count"]) - take
		if int(s["count"]) <= 0:
			arr.remove_at(i)
		batches[item_id] = arr
		return removed
	return 0


## 按最老优先列出「扣 n 个会动到哪些批次」，不修改数据
func plan_consume(item_id: String, n: int) -> Array:
	var out: Array = []
	var left := n
	var arr: Array = batch_slices(item_id).duplicate()
	arr.sort_custom(func(a, b): return int(a["created"]) < int(b["created"]))
	for s in arr:
		if left <= 0:
			break
		var take := mini(left, int(s["count"]))
		if take > 0:
			out.append({"batch_id": String(s["batch_id"]), "count": take, "created": int(s["created"]), "source": String(s["source"]), "quality": String(s["quality"]), "keeping": float(s.get("keeping", 1.0))})
			left -= take
	return out


# ---------------------------------------------------------------- 预留
func reserve(item_id: String, n: int) -> int:
	if n <= 0:
		return 0
	var take := mini(n, available(item_id))
	if take <= 0:
		return 0
	reserved[item_id] = int(reserved.get(item_id, 0)) + take
	return take


func release(item_id: String, n: int) -> int:
	if n <= 0:
		return 0
	var have := int(reserved.get(item_id, 0))
	var back := mini(n, have)
	if back <= 0:
		return 0
	if have - back <= 0:
		reserved.erase(item_id)
	else:
		reserved[item_id] = have - back
	return back


func reserved_count(item_id: String) -> int:
	return int(reserved.get(item_id, 0))


func clear_reservations() -> void:
	reserved.clear()


# ---------------------------------------------------------------- 环境结算
## 把批次搬到另一个保鲜环境的容器前调用：按旧环境折算已消耗的时间，再换算成新环境的等效时间
## created 是「等效常温时间」：age_std = (now - created) * fresh_factor
func rebase_batches(now: int, factor_to: float) -> void:
	var f_to := maxf(0.01, factor_to)
	for item_id in batches.keys():
		for s in batches[item_id]:
			var age := float(now - int(s["created"])) * fresh_factor
			s["created"] = now - int(round(age / f_to))


func clear_batches() -> void:
	batches.clear()


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"name": display_name,
		"slots": slots,
		"fresh_factor": fresh_factor,
		"stack_limit": stack_limit,
		"items": data.duplicate(),
		"meta": meta.duplicate(true),
		"reserved": reserved.duplicate(),
		"batches": batches.duplicate(true),
	}


## keep_counts=true 时只恢复元信息、预留与批次，数量以旧 inventory 块为准
func deserialize(d: Dictionary, keep_counts: bool = false) -> void:
	if typeof(d) != TYPE_DICTIONARY:
		return
	meta.clear()
	reserved.clear()
	batches.clear()
	if not keep_counts:
		data.clear()
		var items: Dictionary = d.get("items", {})
		for k in items.keys():
			var v := int(items[k])
			if v > 0:
				data[String(k)] = v
	var m: Dictionary = d.get("meta", {})
	for k in m.keys():
		var mm: Dictionary = m[k]
		meta[String(k)] = {
			"source": String(mm.get("source", LEGACY_SOURCE)),
			"quality": String(mm.get("quality", UNKNOWN)),
			"created": mm.get("created", UNKNOWN),
		}
	var r: Dictionary = d.get("reserved", {})
	for k in r.keys():
		var rv := int(r[k])
		if rv > 0:
			reserved[String(k)] = rv
	var b: Dictionary = d.get("batches", {})
	for iid in b.keys():
		var arr: Array = []
		for raw in b[iid]:
			var s: Dictionary = raw
			var n := int(s.get("count", 0))
			if n <= 0:
				continue
			arr.append({
				"batch_id": String(s.get("batch_id", "")),
				"count": n,
				"created": int(s.get("created", 0)),
				"source": String(s.get("source", UNKNOWN)),
				"quality": String(s.get("quality", UNKNOWN)),
				"legacy": bool(s.get("legacy", false)),
				"keeping": maxf(0.2, float(s.get("keeping", 1.0))),
			})
		if not arr.is_empty():
			batches[String(iid)] = arr
	mark_all_legacy()
	# 批次合计不能超过实际数量
	for iid in data.keys():
		_trim_batches(String(iid))
