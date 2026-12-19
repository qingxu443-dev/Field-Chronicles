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
## 背包扩容上限：皮革背包每次 +6 格，最多扩到 48 格
const BAG_SLOTS_MAX := 48
const BAG_EXPAND_STEP := 6
const UNKNOWN := "UNKNOWN"
## 品质五档（v2.0 冻结值）。旧档只有 common/fine/prime，映射为 普通/精致/卓越；
## good 与 perfect 留给育种、熟练度和互动窗口，本版不改变任何现有产出分布。
const QUALITY_ORDER := ["UNKNOWN", "common", "good", "fine", "prime", "perfect"]
const QUALITY_NAMES := {
	"UNKNOWN": "未定",
	"common": "普通",
	"good": "优良",
	"fine": "精致",
	"prime": "卓越",
	"perfect": "完美",
}
## 旧档里出现过中文别名，读档时不改写，只在显示层兼容
const QUALITY_ALIASES := {
	"优": "prime",
	"良": "fine",
	"普通": "common",
	"优良": "good",
	"精致": "fine",
	"卓越": "prime",
	"完美": "perfect",
}
const LEGACY_SOURCE := "legacy_untracked"
## 预留超时（世界分钟）：D3 遗留修复，令牌到期自动释放，避免预留把背包永久锁死
const RESERVE_TTL_MINUTES := 720

var bag: Dictionary = {}          # item_id -> count（旧接口，仍是背包容器的底层数据）
var warehouse: Dictionary = {}    # item_id -> count（旧接口，仍是仓库容器的底层数据）
var item_defs: Dictionary = {}    # item_id -> {name, type, art, icon, price, crop}
var tools: Array = []             # items.json 中的工具定义
var containers: Dictionary = {}   # container_id -> InventoryContainer

var _extra_stores: Dictionary = {} # container_id -> 该容器独立的数据字典（冰箱等）
var _reservations: Dictionary = {} # token -> {container, item, count, expires_at}
## 读档时 inventory 块与 containers 块数量不一致的条数（D3 遗留：过去静默忽略，现在记账）
var last_load_mismatches := 0
var _reservation_seq := 0
var _batch_seq := 0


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
				var special_def := {
					"name": String(s.get("name", s["id"])),
					"type": String(s.get("type", "special")),
					"icon": int(s.get("icon", 0)),
					"price": int(s.get("price", 0)),
					"desc": String(s.get("desc", "")),
				}
				# 加工成品（果酱/果泥/果干）需要保质期参与腐败结算
				if s.has("shelf_hours"):
					special_def["shelf_hours"] = float(s.get("shelf_hours", 24.0))
				# 饲料：保留 feed_bonus，喂食时按它叠加精神加成（混合 +4 / 骨粉强化 +8）
				if s.has("feed_bonus"):
					special_def["feed_bonus"] = int(s.get("feed_bonus", 0))
				# 衣物：保留槽位与效果字典，EquipmentManager 靠它们判断能不能穿、加成多少
				if s.has("slot"):
					special_def["slot"] = String(s.get("slot", ""))
				if s.has("effects"):
					special_def["effects"] = (s.get("effects", {}) as Dictionary).duplicate()
				# 耐久：衣服的总耐久点（每成功操作磨 1 点），以及修补用的材料
				if s.has("durability"):
					special_def["durability"] = int(s.get("durability", 0))
				if s.has("repair_item"):
					special_def["repair_item"] = String(s.get("repair_item", ""))
				# 肥料：保留 nutrient 字典，施肥动作按它补 N/P/K
				if s.has("nutrient"):
					special_def["nutrient"] = (s.get("nutrient", {}) as Dictionary).duplicate()
				# P4h 改土剂：石灰/硫磺/草木灰存 pH 增量，堆肥/厩肥存有机质增量
				if s.has("ph_delta"):
					special_def["ph_delta"] = float(s.get("ph_delta", 0.0))
				if s.has("om_delta"):
					special_def["om_delta"] = float(s.get("om_delta", 0.0))
				item_defs[String(s["id"])] = special_def
			# D6：室内可摆放家具（背包物品，摆进房间后转为房间状态）
			for s in data.get("furniture", []):
				item_defs[String(s["id"])] = {
					"name": String(s.get("name", s["id"])),
					"type": "furniture",
					"icon": int(s.get("icon", 5)),
					"price": int(s.get("price", 0)),
					"desc": String(s.get("desc", "")),
					"sprite": String(s.get("sprite", "")),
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


## D22：需要施工完工才开放的容器（地窖等），cid -> 工程 id
var _container_requires: Dictionary = {}
## v1.53.0：建容器时的原始格位（不含陈设加成），读档后重算加成用
var _container_base_slots: Dictionary = {}


func _build_containers() -> void:
	containers.clear()
	_container_requires.clear()
	_container_base_slots.clear()
	for d in _load_container_defs():
		var cid := String(d.get("id", ""))
		if cid == "" or containers.has(cid):
			continue
		var req := String(d.get("requires_construction", ""))
		if req != "":
			_container_requires[cid] = req
		# v1.53.0：屋里买的陈设可以给某个容器加格位（仓库墙架、储藏箱衣柜…）
		var slot_bonus := 0
		if FurnitureManager != null and FurnitureManager.has_method("slots_bonus"):
			slot_bonus = int(FurnitureManager.slots_bonus(cid))
		_container_base_slots[cid] = int(d.get("slots", 24))
		containers[cid] = CONTAINER_SCRIPT.new(
			cid,
			String(d.get("name", cid)),
			int(d.get("slots", 24)) + slot_bonus,
			d.get("allow", []),
			bool(d.get("open", true)),
			_store_for(cid),
			float(d.get("fresh_factor", 1.0)),
			int(d.get("stack_limit", 99))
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


## 施工未完工就不存在的容器（地窖）：区别于 open:false 的经营库存容器，
## 那些是"存在但玩家不能直接开"，这些是"还没挖出来"。
func _construction_locked(cid: String) -> bool:
	var req := String(_container_requires.get(cid, ""))
	if req == "":
		return false
	return ConstructionManager == null or not ConstructionManager.completed.has(req)


func is_container_open(cid: String) -> bool:
	var c = get_container(cid)
	if c == null or not c.is_open:
		return false
	if _construction_locked(cid):
		return false
	return true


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
		"fresh_factor": c.fresh_factor,
		"requires_construction": String(_container_requires.get(cid, "")),
	}


## v1.53.0：读档后按陈设重算格位（建容器时还不知道买了什么）
func refresh_furniture_slots() -> void:
	_ensure_ready()
	var bonus_total := 0
	for cid in containers.keys():
		var c = containers[cid]
		var base := int(_container_base_slots.get(cid, int(c.slots)))
		var bonus := 0
		if FurnitureManager != null and FurnitureManager.has_method("slots_bonus"):
			bonus = int(FurnitureManager.slots_bonus(String(cid)))
		c.slots = base + bonus
		bonus_total += bonus
	return


## v1.53.0：陈设加格位（买完当场生效，不用重进房间）
## 返回 {ok, slots, added}
func add_container_slots(cid: String, n: int) -> Dictionary:
	var c = get_container(cid)
	if c == null:
		return {"ok": false, "slots": 0, "added": 0}
	var add := maxi(0, n)
	c.slots = int(c.slots) + add
	return {"ok": add > 0, "slots": int(c.slots), "added": add}


func bag_slots() -> int:
	var c = get_container("bag")
	return c.slots if c != null else BAG_SLOTS


## 背包扩容：消耗一个皮革背包，格位 +6，封顶 BAG_SLOTS_MAX。
## 返回 {ok, slots, added}；已满时 added=0。
func expand_bag(step: int = BAG_EXPAND_STEP) -> Dictionary:
	var c = get_container("bag")
	if c == null:
		return {"ok": false, "reason": "no_bag", "slots": BAG_SLOTS, "added": 0}
	var before: int = int(c.slots)
	c.slots = clampi(before + maxi(1, step), BAG_SLOTS, BAG_SLOTS_MAX)
	var added: int = int(c.slots) - before
	return {"ok": added > 0, "reason": "" if added > 0 else "bag_full", "slots": c.slots, "added": added}


## 仓库扩容：物流扩建把某个容器的格位加上去（只增不减，封顶 max_slots）。
## 返回 {ok, slots, added}；已到顶时 added=0。
func expand_container(cid: String, step: int, max_slots: int = 0) -> Dictionary:
	_ensure_ready()
	var c = get_container(cid)
	if c == null:
		return {"ok": false, "reason": "no_container", "slots": 0, "added": 0}
	var before: int = int(c.slots)
	var cap := before + maxi(1, step)
	if max_slots > 0:
		cap = mini(cap, max_slots)
	c.slots = cap
	var added := int(c.slots) - before
	if added > 0:
		_emit_changed(cid)
	return {"ok": added > 0, "reason": "" if added > 0 else "at_cap", "slots": c.slots, "added": added}


func _emit_changed(cid: String) -> void:
	container_changed.emit(cid)
	if cid == "bag":
		bag_changed.emit()
	elif cid == "warehouse":
		warehouse_changed.emit()


# ---------------------------------------------------------------- 旧接口（兼容适配器）
## 背包字典里的数量（不含 10 格物品栏）
func bag_only_count(item_id: String) -> int:
	return int(bag.get(item_id, 0))


## 10 格物品栏里的数量
func hotbar_count(item_id: String) -> int:
	var hb = get_node_or_null("/root/HotbarService")
	if hb == null:
		return 0
	return int(hb.call("count_of", item_id))


## 玩家手上的总量 = 背包 + 10 格物品栏（v1.59.0 起物品栏是真实堆放点）
func get_count(item_id: String) -> int:
	return bag_only_count(item_id) + hotbar_count(item_id)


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
	# 东西可能放在 10 格物品栏里：先整堆拿回背包，再走原子转移
	if bag_only_count(item_id) < n:
		pull_hotbar_to_bag(item_id)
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
	if _construction_locked(cid):
		GameManager.notify("%s还没建好" % c.display_name)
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
	if _construction_locked(cid):
		return 0
	# 背包 + 物品栏是同一只手：扣东西先掏物品栏，不够再从背包拿
	if cid == "bag" and n > 0:
		var hb = get_node_or_null("/root/HotbarService")
		if hb != null:
			var drained := int(hb.call("drain", item_id, n))
			if drained > 0:
				bag_changed.emit("bag")
				n -= drained
			if n <= 0:
				return drained
			var rest: int = int(c.remove_raw(item_id, n))
			if rest > 0:
				bag_changed.emit("bag")
			return drained + rest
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
	if _construction_locked(from_id) or _construction_locked(to_id):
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
	var now := TimeManager.get_world_minutes_total()
	# 先结算旧环境：列出要走的批次（最老优先），再真正扣减
	var plan: Array = src.plan_consume(item_id, take)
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
	# 再应用新环境：批次带着自己的年龄换环境，等效常温时间 = 年龄 × 旧倍率 / 新倍率
	var carried := 0
	for p in plan:
		if carried >= moved:
			break
		var c := mini(int(p["count"]), moved - carried)
		if c <= 0:
			continue
		var age: float = float(now - int(p["created"])) * float(src.fresh_factor)
		var nc: int = now - int(round(age / float(dst.fresh_factor)))
		dst.push_batch_slice(item_id, c, nc, String(p["source"]), String(p["quality"]), false, String(p["batch_id"]), float(p.get("keeping", 1.0)), (p.get("attributes", {}) as Dictionary))
		carried += c
	_emit_changed(from_id)
	_emit_changed(to_id)
	return moved


func can_add_to(cid: String, item_id: String, n: int) -> bool:
	_ensure_ready()
	if n <= 0 or not item_defs.has(item_id):
		return false
	var c = get_container(cid)
	if c == null:
		return false
	if _construction_locked(cid):
		return false
	return c.can_accept(item_id, _type_of(item_id), n)


func count_in(cid: String, item_id: String) -> int:
	var c = get_container(cid)
	var base: int = c.count(item_id) if c != null else 0
	if cid == "bag":
		base += hotbar_count(item_id)
	return base


## 只从背包字典里取（不碰物品栏），给“拖进物品栏”用
func take_bag_only(item_id: String, n: int) -> int:
	_ensure_ready()
	n = mini(n, bag_only_count(item_id))
	if n <= 0:
		return 0
	var now := bag_only_count(item_id) - n
	if now <= 0:
		bag.erase(item_id)
	else:
		bag[item_id] = now
	bag_changed.emit("bag")
	return n


## 把物品栏里这件东西整堆拿回背包（给存仓库/吃/卖之前用）
func pull_hotbar_to_bag(item_id: String) -> int:
	var hb = get_node_or_null("/root/HotbarService")
	if hb == null:
		return 0
	return int(hb.call("pull_to_bag", item_id))


func available_in(cid: String, item_id: String) -> int:
	var c = get_container(cid)
	return c.available(item_id) if c != null else 0


# ---------------------------------------------------------------- 预留（D4 批次结算用）
func reserve(cid: String, item_id: String, n: int) -> String:
	_ensure_ready()
	sweep_reservations()
	var c = get_container(cid)
	if c == null or n <= 0:
		return ""
	var take = c.reserve(item_id, n)
	if take <= 0:
		return ""
	_reservation_seq += 1
	var token := "rsv_%d" % _reservation_seq
	_reservations[token] = {"container": cid, "item": item_id, "count": take, "expires_at": _now_minutes() + RESERVE_TTL_MINUTES}
	container_changed.emit(cid)
	return token


func release_reservation(token: String) -> bool:
	sweep_reservations()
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
	sweep_reservations()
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


func _now_minutes() -> int:
	return int(TimeManager.get_world_minutes_total())


## 释放过期预留（D3 遗留修复）。返回释放的令牌数；预留到期不会自己消失，必须有地方触发
func sweep_reservations(now: int = -1) -> int:
	var t := now if now >= 0 else _now_minutes()
	var expired: Array = []
	for token in _reservations.keys():
		var r: Dictionary = _reservations[token]
		if int(r.get("expires_at", t + 1)) <= t:
			expired.append(token)
	for token in expired:
		var r: Dictionary = _reservations[token]
		_reservations.erase(token)
		var c = get_container(String(r["container"]))
		if c != null:
			c.release(String(r["item"]), int(r["count"]))
			container_changed.emit(c.id)
	return expired.size()


func reservation_info(token: String) -> Dictionary:
	var r: Dictionary = _reservations.get(token, {})
	return r.duplicate(true)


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
	var order := {"seed": "10", "produce": "20", "food": "25", "tool": "30", "furniture": "35", "special": "40"}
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
		# inventory 块是数量的唯一权威：读档时先把所有容器的数量与批次清空，
		# 再由旧 inventory 块重建背包/仓库、由 containers 块补其余容器（D4）
		containers[cid].clear_reservations()
		containers[cid].meta.clear()
		containers[cid].clear_batches()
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
	_reservations.clear()
	last_load_mismatches = 0
	if typeof(d) != TYPE_DICTIONARY or d.is_empty():
		# 空块（新游戏 / 极旧存档）：背包格位回到基础值，别把上一局的扩容带过来
		var base_bag = get_container("bag")
		if base_bag != null:
			base_bag.slots = BAG_SLOTS
		return
	for key in d.keys():
		var cid := String(key)
		var c = get_container(cid)
		if c == null:
			push_warning("存档里有未知容器，已跳过: %s" % cid)
			continue
		var keep := cid == "bag" or cid == "warehouse"
		var blk: Dictionary = d[key] if typeof(d[key]) == TYPE_DICTIONARY else {}
		c.deserialize(blk, keep)
		if cid == "bag":
			# 背包扩容（皮革背包）要跟着存档走：只接受 base..max 之间的值，旧存档无此字段就保持 24
			c.slots = clampi(int(blk.get("slots", BAG_SLOTS)), BAG_SLOTS, BAG_SLOTS_MAX)
		if keep:
			# D3 遗留：过去 containers 块与 inventory 块数量不一致时静默以 inventory 为准，现在记账
			var items: Dictionary = blk.get("items", {})
			var seen: Dictionary = {}
			for k in items.keys():
				seen[String(k)] = true
			for k in c.data.keys():
				seen[String(k)] = true
			for iid in seen.keys():
				if int(items.get(iid, 0)) != c.count(String(iid)):
					last_load_mismatches += 1
	# D3 遗留：令牌不跨会话。按容器里恢复出来的预留量重建令牌，并给新的超时窗口
	var now := _now_minutes()
	for cid2 in containers.keys():
		var cc = containers[cid2]
		for iid2 in cc.reserved.keys():
			var cnt := int(cc.reserved[iid2])
			if cnt <= 0:
				continue
			_reservation_seq += 1
			_reservations["rsv_%d" % _reservation_seq] = {
				"container": String(cid2),
				"item": String(iid2),
				"count": cnt,
				"expires_at": now + RESERVE_TTL_MINUTES,
			}
	bag_changed.emit()
	warehouse_changed.emit()

# ---------------------------------------------------------------- 批次与保鲜（D4）
## 批次号：同一时间点多次产出也不会撞号（序号 + 产出分钟）
func next_batch_id(created: int) -> String:
	_batch_seq += 1
	return "b%d_%d" % [_batch_seq, created]


## 读档后把发号器推到已有序号之后，避免新旧批次同号
func _sync_batch_seq() -> void:
	var best := _batch_seq
	for cid in containers.keys():
		for iid in containers[cid].batches.keys():
			for s in containers[cid].batches[iid]:
				var bid := String(s.get("batch_id", ""))
				if not bid.begins_with("b"):
					continue
				var cut := bid.find("_")
				if cut <= 1:
					continue
				best = maxi(best, bid.substr(1, cut - 1).to_int())
	_batch_seq = best


## 产出/买入时记一个批次；带容量与分类判定，装不下则整体失败
func add_batch_to(cid: String, item_id: String, n: int, created: int, source: String, quality: String = UNKNOWN, legacy: bool = false, keeping: float = 1.0, attributes: Dictionary = {}) -> int:
	_ensure_ready()
	if n <= 0:
		return 0
	var c = get_container(cid)
	if c == null or not item_defs.has(item_id):
		return 0
	if not c.can_accept(item_id, _type_of(item_id), n):
		return 0
	c.add_batch(item_id, n, created, source, quality, legacy, next_batch_id(created), keeping, attributes)
	_emit_changed(cid)
	return n


func batches_in(cid: String, item_id: String) -> Array:
	var c = get_container(cid)
	return c.batch_slices(item_id) if c != null else []


func untracked_in(cid: String, item_id: String) -> int:
	var c = get_container(cid)
	return c.untracked_count(item_id) if c != null else 0


## 品质对保鲜的加成：优品组织更紧实，耐放一点
## 五档扩展后保持 prime=1.35 / fine=1.15 不变，避免旧档与既有经济发生漂移
## 品质对卖价的乘数。UNKNOWN 与「普通」都是 1.0——没定级的货不该凭空溢价。
## 数值刻意保守（≤1.5），不越过经济侧 ±60% 的日内价格带。
func quality_price_factor(quality: String) -> float:
	match _canon_quality(quality):
		"good": return 1.10
		"fine": return 1.22
		"prime": return 1.36
		"perfect": return 1.50
		_: return 1.0


## 品质对建筑耐久的倍率。比卖价那条更保守：耐久是「一次投入、长期收益」，
## 给到 1.35 已经让完美料明显划算，又不至于把普通料比成废物。
func quality_durability_factor(quality: String) -> float:
	match _canon_quality(quality):
		"good": return 1.08
		"fine": return 1.15
		"prime": return 1.25
		"perfect": return 1.35
		_: return 1.0


func quality_shelf_factor(quality: String) -> float:
	match _canon_quality(quality):
		"perfect": return 1.45
		"prime": return 1.35
		"fine": return 1.15
		"good": return 1.08
		_: return 1.0


## 把旧档的中文别名折叠回规范 id，未知值统一归为 UNKNOWN
func _canon_quality(quality: String) -> String:
	var q := String(quality)
	if QUALITY_NAMES.has(q):
		return q
	return String(QUALITY_ALIASES.get(q, UNKNOWN))


## 品质排序用（越大越好）；未知值排最前，保证 min/max 比较稳定
func quality_rank(quality: String) -> int:
	return QUALITY_ORDER.find(_canon_quality(quality))


## 给 UI 用的中文品质名。UNKNOWN 显示“未定”，不伪造档位
func quality_display(quality: String) -> String:
	return String(QUALITY_NAMES.get(_canon_quality(quality), "未定"))


## 档位数量（含 UNKNOWN）。外部不要直接读 QUALITY_ORDER 常量，走这两个方法更稳
func quality_tier_count() -> int:
	return QUALITY_ORDER.size()


func quality_id_at(index: int) -> String:
	if index < 0 or index >= QUALITY_ORDER.size():
		return UNKNOWN
	return String(QUALITY_ORDER[index])


## 单个批次的保质分钟数（基础保质 × 品种耐储 × 品质）
## 某个批次的业务属性快照（鱼种/阶段/规格等由业务层写入）
func batch_attributes(cid: String, item_id: String, batch_id: String) -> Dictionary:
	var c = get_container(cid)
	if c == null:
		return {}
	for s in c.batch_slices(item_id):
		if String(s.get("batch_id", "")) == batch_id:
			return (s.get("attributes", {}) as Dictionary).duplicate(true)
	return {}


## 按属性条件挑批次（返回第一个 count>0 且全部键匹配的切片）
func find_batch_by_attributes(cid: String, item_id: String, want: Dictionary) -> Dictionary:
	var c = get_container(cid)
	if c == null:
		return {}
	for s in c.batch_slices(item_id):
		if int(s.get("count", 0)) <= 0:
			continue
		var a: Dictionary = s.get("attributes", {})
		var ok := true
		for k in want.keys():
			if String(a.get(k, "")) != String(want[k]):
				ok = false
				break
		if ok:
			return s.duplicate(true)
	return {}


func batch_shelf_minutes(item_id: String, batch: Dictionary) -> float:
	var base := shelf_minutes(item_id)
	if base <= 0.0:
		return -1.0
	return base * maxf(0.2, float(batch.get("keeping", 1.0))) * quality_shelf_factor(String(batch.get("quality", UNKNOWN)))


## 容器里该物品的平均品质（按批次数量加权；没有批次的旧库存按 UNKNOWN）
func quality_in(cid: String, item_id: String) -> String:
	var c = get_container(cid)
	if c == null:
		return UNKNOWN
	var best := 0
	for s in c.batch_slices(item_id):
		best = maxi(best, quality_rank(String(s.get("quality", UNKNOWN))))
	for k in QUALITY_ORDER:
		if quality_rank(k) == best:
			return String(k)
	return UNKNOWN


## 容器里达到某档位（含更高）的数量。没有批次记录的旧库存按未定级算，
## 所以它不能冒充高档货——只有 min_quality 为 UNKNOWN 时才会被算进去。
func quality_count_at_least(cid: String, item_id: String, min_quality: String) -> int:
	var c = get_container(cid)
	if c == null:
		return 0
	var need := quality_rank(min_quality)
	var n := 0
	for s in c.batch_slices(item_id):
		if int(s.get("count", 0)) <= 0:
			continue
		if quality_rank(String(s.get("quality", UNKNOWN))) >= need:
			n += int(s.get("count", 0))
	return n


## 只从达标批次里扣 n 个，并且从最低的达标档开始扣——不能拿完美的去顶"精致就够"的单子。
func remove_at_least(cid: String, item_id: String, n: int, min_quality: String) -> int:
	_ensure_ready()
	if n <= 0:
		return 0
	var c = get_container(cid)
	if c == null or _construction_locked(cid):
		return 0
	var need := quality_rank(min_quality)
	var cands: Array = []
	for s in c.batch_slices(item_id):
		if int(s.get("count", 0)) <= 0:
			continue
		if quality_rank(String(s.get("quality", UNKNOWN))) >= need:
			cands.append(s)
	cands.sort_custom(func(a, b):
		return quality_rank(String((a as Dictionary).get("quality", UNKNOWN))) < quality_rank(String((b as Dictionary).get("quality", UNKNOWN))))
	var left := n
	var done := 0
	for raw in cands:
		if left <= 0:
			break
		var sl: Dictionary = raw
		var take := mini(left, int(sl.get("count", 0)))
		var got := int(c.remove_batch_slice(item_id, String(sl.get("batch_id", "")), take))
		done += got
		left -= got
	if done > 0:
		_emit_changed(cid)
	return done


## v1.35.0：按指定批次精准扣减并通知容器变化（橱窗上架/取回用）
func remove_batch_from(cid: String, item_id: String, batch_id: String, n: int) -> int:
	_ensure_ready()
	if n <= 0 or item_id == "" or batch_id == "":
		return 0
	var c = get_container(cid)
	if c == null or _construction_locked(cid):
		return 0
	var got := int(c.remove_batch_slice(item_id, batch_id, n))
	if got > 0:
		_emit_changed(cid)
	return got


## 容器里该物品批次的最大耐储倍率（没有批次按 1.0）
func keeping_in(cid: String, item_id: String) -> float:
	var c = get_container(cid)
	if c == null:
		return 1.0
	var best := 1.0
	for s in c.batch_slices(item_id):
		best = maxf(best, float(s.get("keeping", 1.0)))
	return best


## 物品的保质时长（分钟）；没有 shelf_hours 的物品不衰减，返回 -1
func shelf_minutes(item_id: String) -> float:
	var d := get_def(item_id)
	if not d.has("shelf_hours"):
		return -1.0
	return maxf(1.0, float(d.get("shelf_hours", 24.0))) * 60.0


func _now_or(now: int) -> int:
	return now if now >= 0 else TimeManager.get_world_minutes_total()


## 某容器里该物品最差批次的保鲜档位：fresh / aging / stale / spoiled
func item_state(cid: String, item_id: String, now: int = -1) -> String:
	var c = get_container(cid)
	if c == null:
		return "fresh"
	var shelf := shelf_minutes(item_id)
	if shelf <= 0.0:
		return "fresh"
	var t := _now_or(now)
	var worst := 0.0
	for s in c.batch_slices(item_id):
		var bs := batch_shelf_minutes(item_id, s)
		if bs <= 0.0:
			continue
		var age: float = float(t - int(s["created"])) * float(c.fresh_factor)
		worst = maxf(worst, age / bs)
	if worst >= 1.0:
		return "spoiled"
	if worst >= 0.75:
		return "stale"
	if worst >= 0.4:
		return "aging"
	return "fresh"


## 最早到期批次还剩多少小时（UI 用最紧迫的那个）
func hours_left_in(cid: String, item_id: String, now: int = -1) -> float:
	var c = get_container(cid)
	if c == null:
		return 0.0
	var shelf := shelf_minutes(item_id)
	if shelf <= 0.0:
		return 0.0
	var t := _now_or(now)
	var arr: Array = c.batch_slices(item_id)
	if arr.is_empty():
		return shelf / 60.0
	var worst := 0.0
	var limiting := shelf
	for s in arr:
		var bs := batch_shelf_minutes(item_id, s)
		if bs <= 0.0:
			continue
		var age: float = float(t - int(s["created"])) * float(c.fresh_factor)
		var ratio := age / bs
		if ratio > worst:
			worst = ratio
			limiting = bs
	return maxf(0.0, (limiting - worst * limiting) / 60.0)


## 丢弃某容器里已经腐坏的批次，返回丢掉的数量；新鲜批次一条不动
func discard_spoiled(cid: String, item_id: String, now: int = -1, limit: int = -1) -> int:
	var c = get_container(cid)
	if c == null:
		return 0
	var shelf := shelf_minutes(item_id)
	if shelf <= 0.0:
		return 0
	var t := _now_or(now)
	var doomed: Array = []
	var left := limit
	for s in c.batch_slices(item_id):
		if limit >= 0 and left <= 0:
			break
		var bs := batch_shelf_minutes(item_id, s)
		if bs <= 0.0:
			continue
		var age: float = float(t - int(s["created"])) * float(c.fresh_factor)
		if age / bs >= 1.0:
			var take := int(s["count"]) if limit < 0 else mini(int(s["count"]), left)
			if take <= 0:
				continue
			doomed.append({"id": String(s["batch_id"]), "n": take})
			left -= take
	var gone := 0
	for d in doomed:
		gone += c.remove_batch_slice(item_id, String(d["id"]), int(d["n"]))
	if gone > 0:
		_emit_changed(cid)
	return gone


## 老存档的 kitchen.made_at 迁移：只给「完全没有批次信息」的料理补一条 legacy 批次
## created 沿用旧记录，来源标 legacy_made_at，quality 保持 UNKNOWN，不伪造历史
func apply_legacy_made_at(made_at: Dictionary, cid: String = "bag") -> int:
	_ensure_ready()
	if typeof(made_at) != TYPE_DICTIONARY:
		return 0
	var c = get_container(cid)
	if c == null:
		return 0
	var tagged := 0
	for key in made_at.keys():
		var iid := String(key)
		if not item_defs.has(iid):
			continue
		var n: int = c.count(iid)
		if n <= 0:
			continue
		if c.batched_total(iid) > 0:
			continue
		c.push_batch_slice(iid, n, int(made_at[key]), "legacy_made_at", UNKNOWN, true, "legacy_%s" % iid)
		tagged += n
	return tagged
