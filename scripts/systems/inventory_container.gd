class_name InventoryContainer
extends RefCounted
## 单个库存容器（D3）：物品数量 + 来源/品质元信息 + 预留量
## 数量仍然只是一个 item_id -> 数量 的字典，槽位按“物品种类数”计，不引入重量/体积。
## 容器不自行校验分类权限与容量，由 InventoryManager 在事务里统一判定，
## 这样单容器操作可以保持极简、可被回滚。

const UNKNOWN := "UNKNOWN"
const LEGACY_SOURCE := "legacy_untracked"

var id: String
var display_name: String
var slots: int
var allow: Array            ## 允许的物品 type 列表；空 = 不限
var is_open: bool           ## 是否已对玩法开放（冰箱/粮桶在 D4 前为 false）
var data: Dictionary        ## item_id -> count，由 InventoryManager 注入并与旧 bag/warehouse 共享同一引用
var meta: Dictionary        ## item_id -> {source, quality, created}
var reserved: Dictionary    ## item_id -> 预留数量


func _init(p_id: String, p_name: String, p_slots: int, p_allow: Array, p_open: bool, p_data: Dictionary) -> void:
	id = p_id
	display_name = p_name
	slots = maxi(0, p_slots)
	allow = p_allow.duplicate()
	is_open = p_open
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


## 还装不装得下 n 个：已有同类物品可以叠加，不占新槽位
func can_accept(item_id: String, item_type: String, n: int) -> bool:
	if n <= 0:
		return false
	if not allows(item_type):
		return false
	if count(item_id) > 0:
		return true
	return used_slots() < slots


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


## 原样扣除，最多扣到 0
func remove_raw(item_id: String, n: int) -> int:
	if n <= 0:
		return 0
	var have := count(item_id)
	var take := mini(n, have)
	if take <= 0:
		return 0
	if have - take <= 0:
		data.erase(item_id)
		meta.erase(item_id)
		reserved.erase(item_id)
	else:
		data[item_id] = have - take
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


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"name": display_name,
		"slots": slots,
		"items": data.duplicate(),
		"meta": meta.duplicate(true),
		"reserved": reserved.duplicate(),
	}


## keep_counts=true 时只恢复元信息与预留，数量以旧 inventory 块为准
func deserialize(d: Dictionary, keep_counts: bool = false) -> void:
	if typeof(d) != TYPE_DICTIONARY:
		return
	meta.clear()
	reserved.clear()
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
	mark_all_legacy()
