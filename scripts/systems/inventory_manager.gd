extends Node
## InventoryManager —— 玩家背包 / 农场仓库，统一物品 ID
## 种子、农产品由 crops.json 自动生成条目；工具与特殊物品来自 items.json
##
## D3：在旧 bag / warehouse 字典之上加了容器层（Container）。
## - 旧 API（add_item / remove_item / store_to_warehouse / take_from_warehouse /
##   list_bag / list_warehouse / bag / warehouse）全部保留，行为不变；
## - 新 API 走容器：容量槽位、分类权限、库存事务与回滚、批次预留；
## - 容器只保存数量与元信息，旧存档数量一律标记为 legacy_untracked（来源/品质 UNKNOWN）。

signal bag_changed
signal warehouse_changed
signal container_changed(container_id: String)

const ITEMS_PATH := "res://data/items.json"
const CONTAINERS_PATH := "res://data/containers.json"
## 用 preload 常量实例化容器，避免依赖全局类缓存（干净克隆首次启动也能解析）
const CONTAINER_SCRIPT := preload("res://scripts/systems/inventory_container.gd")
const BAG_SLOTS := 24
const UNKNOWN := "UNKNOWN"
const LEGACY_SOURCE := "legacy_untracked"

var bag: Dictionary = {}          # item_id -> count（旧接口，仍是背包容器的底层数据）
var warehouse: Dictionary = {}    # item_id -> count（旧接口，仍是仓库容器的底层数据）
var item_defs: Dictionary = {}    # item_id -> {name, type, art, icon, price, crop}
var tools: Array = []             # items.json 中的工具定义
var containers: Dictionary = {}   # container_id -> InventoryContainer

var _extra_stores: Dictionary = {} # container_id -> 该容器独立的数据字典（冰箱等）
var _reservations: Dictionary = {} # token -> {container, item, count}
var _reservation_seq := 0


func _ready() -> void:
	_ensure_ready()


func _ensure_ready() -> void:
	if item_defs.is_empty():
		_build_item_defs()
	if containers.is_empty():
		_build_containers()


func _build_item_defs() -> void:
	item_defs.clear()
	tools.clear()
	for crop_id in CropManager.order:
		var def := CropManager.get_def(crop_id)
		var seed_id := CropManager.get_seed_item(crop_id)
		var prod_id := CropManager.get_produce_item(crop_id)
		item_defs[seed_id] = {
			"name": "%s种子" % def.get("name", crop_id),
			"type": "seed",
			"crop": crop_id,
			"art": int(def.get("art", 0)),
			"price": int(def.get("seed_price", 10)),
			"desc": "第 %s 季可种，约 %d 天成熟" % [_season_text(def), int(float(def.get("grow_days", 5.0)) + 0.5)],
		}
		item_defs[prod_id] = {
			"name": String(def.get("name", crop_id)),
			"type": "produce",
			"crop": crop_id,
			"art": int(def.get("art", 0)),
			"price": int(def.get("sell_price", 10)),
			"desc": String(def.get("variety", "")),
		}
	var f := FileAccess.open(ITEMS_PATH, FileAccess.READ)
	if f != null:
		var data: Variant = JSON.parse_string(f.get_as_text())
		if typeof(data) == TYPE_DICTIONARY:
			for t in data.get("tools", []):
				tools.append(t)
				item_defs[String(t["id"])] = {
					"name": String(t.get("name", t["id"])),
					"type": "tool",
					"icon": int(t.get("icon", 0)),
					"price": 0,
					"desc": String(t.get("desc", "")),
				}
			for s in data.get("special", []):
				item_defs[String(s["id"])] = {
					"name": String(s.get("name", s["id"])),
					"type": "special",
					"icon": int(s.get("icon", 0)),
					"price": 0,
					"desc": String(s.get("desc", "")),
				}
	if tools.is_empty():
		tools = [
			{"id": "hoe", "name": "锄头", "icon": 0, "desc": "开垦土地"},
			{"id": "watering_can", "name": "水壶", "icon": 1, "desc": "浇水"},
			{"id": "sickle", "name": "镰刀", "icon": 2, "desc": "收获"},
			{"id": "seed_bag", "name": "种子袋", "icon": 3, "desc": "播种"},
		]


func _season_text(def: Dictionary) -> String:
	var names := ["春", "夏", "秋", "冬"]
	var out: Array = []
	for s in def.get("season", []):
		out.append(names[int(s) % 4])
	return "/".join(out)


## 其他系统（如厨房的料理）向统一物品表登记自己的物品定义
func register_item_def(item_id: String, def: Dictionary) -> void:
	if item_id == "":
		return
	item_defs[item_id] = def


func get_def(item_id: String) -> Dictionary:
	return item_defs.get(item_id, {})


func item_name(item_id: String) -> String:
	return String(get_def(item_id).get("name", item_id))


func _type_of(item_id: String) -> String:
	return String(get_def(item_id).get("type", ""))


# ---------------------------------------------------------------- 容器定义
func _load_container_defs() -> Array:
	var f := FileAccess.open(CONTAINERS_PATH, FileAccess.READ)
	if f != null:
		var data: Variant = JSON.parse_string(f.get_as_text())
		if typeof(data) == TYPE_DICTIONARY and typeof(data.get("containers", null)) == TYPE_ARRAY:
			return data["containers"]
	# 文件缺失时回退到最小可用定义，保证旧接口不会因为资源缺失而失效
	return [
		{"id": "bag", "name": "背包", "slots": BAG_SLOTS, "allow": [], "open": true},
		{"id": "warehouse", "name": "农场仓库", "slots": 60, "allow": [], "open": true},
	]


func _build_containers() -> void:
	containers.clear()
	for d in _load_container_defs():
		var cid := String(d.get("id", ""))
		if cid == "" or containers.has(cid):
			continue
		containers[cid] = CONTAINER_SCRIPT.new(
			cid,
			String(d.get("name", cid)),
			int(d.get("slots", 24)),
			d.get("allow", []),
			bool(d.get("open", true)),
			_store_for(cid)
		)
	if not containers.has("bag"):
		containers["bag"] = CONTAINER_SCRIPT.new("bag", "背包", BAG_SLOTS, [], true, bag)
	if not containers.has("warehouse"):
		containers["warehouse"] = CONTAINER_SCRIPT.new("warehouse", "农场仓库", 60, [], true, warehouse)


## 背包/仓库沿用旧字典（同一个引用），其余容器各自持有独立字典
func _store_for(cid: String) -> Dictionary:
	if cid == "bag":
		return bag
	if cid == "warehouse":
		return warehouse
	if not _extra_stores.has(cid):
		_extra_stores[cid] = {}
	return _extra_stores[cid]


func get_container(cid: String):
	_ensure_ready()
	return containers.get(cid)


func has_container(cid: String) -> bool:
	_ensure_ready()
	return containers.has(cid)


func container_ids() -> Array:
	_ensure_ready()
	return containers.keys()


func is_container_open(cid: String) -> bool:
	var c = get_container(cid)
	return c != null and c.is_open


func container_def(cid: String) -> Dictionary:
	var c = get_container(cid)
	if c == null:
		return {}
	return {
		"id": c.id,
		"name": c.display_name,
		"slots": c.slots,
		"allow": c.allow.duplicate(),
		"open": c.is_open,
		"used": c.used_slots(),
	}


func bag_slots() -> int:
	var c = get_container("bag")
	return c.slots if c != null else BAG_SLOTS


func _emit_changed(cid: String) -> void:
	container_changed.emit(cid)
	if cid == "bag":
		bag_changed.emit()
	elif cid == "warehouse":
		warehouse_changed.emit()


# ---------------------------------------------------------------- 旧接口（兼容适配器）
func get_count(item_id: String) -> int:
	return int(bag.get(item_id, 0))


func has_item(item_id: String, n: int = 1) -> bool:
	return get_count(item_id) >= n


## 加入背包，返回实际加入数量
func add_item(item_id: String, n: int) -> int:
	return add_to("bag", item_id, n, UNKNOWN)


## 从背包扣除
func remove_item(item_id: String, n: int) -> int:
	return remove_from("bag", item_id, n)


func add_to_warehouse(item_id: String, n: int) -> int:
	return add_to("warehouse", item_id, n, UNKNOWN)


func remove_from_warehouse(item_id: String, n: int) -> int:
	return remove_from("warehouse", item_id, n)


## 背包 -> 仓库
func store_to_warehouse(item_id: String, n: int) -> int:
	return transfer("bag", "warehouse", item_id, n, LEGACY_SOURCE)


## 仓库 -> 背包
func take_from_warehouse(item_id: String, n: int) -> int:
	return transfer("warehouse", "bag", item_id, n, LEGACY_SOURCE)


# ---------------------------------------------------------------- 容器事务
func add_to(cid: String, item_id: String, n: int, source: String = UNKNOWN) -> int:
	_ensure_ready()
	if n <= 0:
		return 0
	if not item_defs.has(item_id):
		push_warning("未知物品: %s" % item_id)
		return 0
	var c = get_container(cid)
	if c == null:
		push_warning("未知容器: %s" % cid)
		return 0
	if not c.can_accept(item_id, _type_of(item_id), n):
		GameManager.notify("%s放不下 %s（容量或分类限制）" % [c.display_name, item_name(item_id)])
		return 0
	c.add_raw(item_id, n)
	c.mark(item_id, source)
	_emit_changed(cid)
	return n


func remove_from(cid: String, item_id: String, n: int) -> int:
	_ensure_ready()
	var c = get_container(cid)
	if c == null:
		return 0
	var take = c.remove_raw(item_id, n)
	if take > 0:
		_emit_changed(cid)
	return take


## 原子转移：目标装不下全部则整笔失败，两端都不变化
func transfer(from_id: String, to_id: String, item_id: String, n: int, source: String = UNKNOWN) -> int:
	_ensure_ready()
	if n <= 0 or from_id == to_id:
		return 0
	var src = get_container(from_id)
	var dst = get_container(to_id)
	if src == null or dst == null:
		return 0
	if not item_defs.has(item_id):
		push_warning("未知物品: %s" % item_id)
		return 0
	var take = mini(n, src.available(item_id))
	if take <= 0:
		return 0
	if not dst.can_accept(item_id, _type_of(item_id), take):
		GameManager.notify("%s放不下 %s x%d（容量或分类限制）" % [dst.display_name, item_name(item_id), take])
		return 0
	var moved = src.take_available(item_id, take)
	if moved <= 0:
		return 0
	var added = dst.add_raw(item_id, moved)
	if added < moved:
		# 防御性回滚：理论上不可达（add_raw 不设上限），保证失败时源容器数量复原
		src.add_raw(item_id, moved - added)
		moved = added
	if moved <= 0:
		return 0
	dst.mark(item_id, source)
	_emit_changed(from_id)
	_emit_changed(to_id)
	return moved


func count_in(cid: String, item_id: String) -> int:
	var c = get_container(cid)
	return c.count(item_id) if c != null else 0


func available_in(cid: String, item_id: String) -> int:
	var c = get_container(cid)
	return c.available(item_id) if c != null else 0


# ---------------------------------------------------------------- 预留（D4 批次结算用）
func reserve(cid: String, item_id: String, n: int) -> String:
	_ensure_ready()
	var c = get_container(cid)
	if c == null or n <= 0:
		return ""
	var take = c.reserve(item_id, n)
	if take <= 0:
		return ""
	_reservation_seq += 1
	var token := "rsv_%d" % _reservation_seq
	_reservations[token] = {"container": cid, "item": item_id, "count": take}
	container_changed.emit(cid)
	return token


func release_reservation(token: String) -> bool:
	var r: Dictionary = _reservations.get(token, {})
	if r.is_empty():
		return false
	var c = get_container(String(r["container"]))
	if c != null:
		c.release(String(r["item"]), int(r["count"]))
	_reservations.erase(token)
	if c != null:
		container_changed.emit(c.id)
	return true


## 结算预留：真正把物品从容器扣掉
func consume_reservation(token: String) -> int:
	var r: Dictionary = _reservations.get(token, {})
	if r.is_empty():
		return 0
	var c = get_container(String(r["container"]))
	_reservations.erase(token)
	if c == null:
		return 0
	var item := String(r["item"])
	var want := int(r["count"])
	c.release(item, want)
	var taken = c.remove_raw(item, want)
	if taken > 0:
		_emit_changed(c.id)
	return taken


func reserved_count_in(cid: String, item_id: String) -> int:
	var c = get_container(cid)
	return c.reserved_count(item_id) if c != null else 0


func reservations_snapshot() -> Dictionary:
	return _reservations.duplicate(true)


# ---------------------------------------------------------------- 列表
## 背包条目（按类型排序）
func list_bag() -> Array:
	return list_container("bag")


func list_warehouse() -> Array:
	return list_container("warehouse")


func list_container(cid: String) -> Array:
	var c = get_container(cid)
	if c == null:
		return []
	var out: Array = []
	for id in c.data.keys():
		var n := int(c.data[id])
		if n <= 0:
			continue
		out.append({"id": id, "count": n, "def": get_def(id), "meta": c.describe(String(id))})
	out.sort_custom(func(a, b): return _sort_key(a) < _sort_key(b))
	return out


func _sort_key(entry: Dictionary) -> String:
	var t := String(entry["def"].get("type", "z"))
	var order := {"seed": "10", "produce": "20", "food": "25", "tool": "30", "special": "40"}
	return "%s_%s" % [order.get(t, "90"), entry["def"].get("name", "")]


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {"bag": bag.duplicate(), "warehouse": warehouse.duplicate()}


## D3 容器数据块（写进存档的 containers 字段）；数量与旧 inventory 块一致，额外带元信息与预留
func serialize_containers() -> Dictionary:
	_ensure_ready()
	var out: Dictionary = {}
	for cid in containers.keys():
		out[cid] = containers[cid].serialize()
	return out


func deserialize(d: Dictionary) -> void:
	_ensure_ready()
	for cid in containers.keys():
		containers[cid].clear_reservations()
		containers[cid].meta.clear()
		# 背包/仓库以旧 inventory 块为准，其余容器的数量来自 containers 块
		if cid != "bag" and cid != "warehouse":
			containers[cid].data.clear()
	_reservations.clear()
	bag.clear()
	warehouse.clear()
	var b: Dictionary = d.get("bag", {}) if typeof(d.get("bag", {})) == TYPE_DICTIONARY else {}
	for k in b.keys():
		bag[String(k)] = int(b[k])
	var w: Dictionary = d.get("warehouse", {}) if typeof(d.get("warehouse", {})) == TYPE_DICTIONARY else {}
	for k in w.keys():
		warehouse[String(k)] = int(w[k])
	# 旧存档里的数量没有批次信息，统一标记为 legacy_untracked / UNKNOWN
	for cid in containers.keys():
		containers[cid].mark_all_legacy()
	bag_changed.emit()
	warehouse_changed.emit()


## 应用存档里的 containers 块：背包/仓库以旧 inventory 块的数量为准，只恢复元信息与预留
func deserialize_containers(d: Dictionary) -> void:
	_ensure_ready()
	if typeof(d) != TYPE_DICTIONARY or d.is_empty():
		return
	for key in d.keys():
		var cid := String(key)
		var c = get_container(cid)
		if c == null:
			push_warning("存档里有未知容器，已跳过: %s" % cid)
			continue
		var keep := cid == "bag" or cid == "warehouse"
		c.deserialize(d[key] if typeof(d[key]) == TYPE_DICTIONARY else {}, keep)
	bag_changed.emit()
	warehouse_changed.emit()
