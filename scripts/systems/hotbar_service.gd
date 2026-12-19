extends Node
## HotbarService —— 10 格自由物品栏（v1.59.0，照《我的世界》的物品栏改）
## 每一格是真东西：{"kind":"tool","id":"tool_hoe"} 或 {"kind":"item","id":"seed_wheat","count":5}。
## 拖进物品栏 = 从背包整堆搬过来；拖回背包 = 整堆放回去；格子之间可以互换。
## 工具格不占数量，只是 ToolStateService 的入口；物品格的数量就是堆叠数。

signal entries_changed()
signal selection_changed(kind: String, id: String)
signal hint(text: String)

const SLOT_COUNT := 10

var slots: Array = []            # 长度 10，空槽是 {}
var locked: Array = []           # 长度 10，锁住的格：整理不动、拖不走、拖不进
var tutorial_shown := false      # 「把东西拖进物品栏」的首次提示只弹一次
var selected_slot := 0
var selected_kind := "tool"
var selected_id := "tool_hoe"


func _ready() -> void:
	if not InventoryManager.bag_changed.is_connected(_on_bag_changed):
		InventoryManager.bag_changed.connect(_on_bag_changed)
	ensure_default_layout()


func _on_bag_changed(_cid: String = "") -> void:
	prune_invalid()


# ---------------------------------------------------------------- 槽位工具
func _normalize() -> void:
	if slots.size() < SLOT_COUNT:
		while slots.size() < SLOT_COUNT:
			slots.append({})
	elif slots.size() > SLOT_COUNT:
		slots.resize(SLOT_COUNT)
	if locked.size() < SLOT_COUNT:
		while locked.size() < SLOT_COUNT:
			locked.append(false)
	elif locked.size() > SLOT_COUNT:
		locked.resize(SLOT_COUNT)


func is_empty_slot(index: int) -> bool:
	return slot(index).is_empty()


func slot(index: int) -> Dictionary:
	_normalize()
	if index < 0 or index >= slots.size():
		return {}
	var s: Variant = slots[index]
	return s if typeof(s) == TYPE_DICTIONARY else {}


func slot_id(index: int) -> String:
	return String(slot(index).get("id", ""))


func slot_kind(index: int) -> String:
	return String(slot(index).get("kind", ""))


func slot_count(index: int) -> int:
	var s := slot(index)
	if s.is_empty():
		return 0
	if String(s.get("kind", "")) == "tool":
		return -1
	return int(s.get("count", 0))


## 某物品在物品栏里的总堆叠数
func count_of(item_id: String) -> int:
	var total := 0
	for i in SLOT_COUNT:
		var s := slot(i)
		if String(s.get("kind", "")) == "item" and String(s.get("id", "")) == item_id:
			total += int(s.get("count", 0))
	return total


func index_of(item_id: String) -> int:
	for i in SLOT_COUNT:
		if slot_id(i) == item_id:
			return i
	return -1


func has_item(item_id: String) -> bool:
	var idx := index_of(item_id)
	if idx < 0:
		return false
	return String(slot(idx).get("kind", "")) == "item" and int(slot(idx).get("count", 0)) > 0


func has_seed(seed_id: String) -> bool:
	return has_item(seed_id)


func first_empty() -> int:
	for i in SLOT_COUNT:
		if slot(i).is_empty():
			return i
	return -1


# ---------------------------------------------------------------- 默认布局 / 迁移
func _tool_entry(tid: String) -> Dictionary:
	return {"kind": "tool", "id": tid}


## 新档：前 4 格放工具，其余空着；只在整栏全空时铺一次，玩家搬过的不动
func ensure_default_layout() -> void:
	_normalize()
	var any := false
	for i in SLOT_COUNT:
		if not slot(i).is_empty():
			any = true
			break
	if not any:
		var i := 0
		for tid in ToolStateService.order:
			if i >= SLOT_COUNT:
				break
			slots[i] = _tool_entry(String(tid))
			i += 1
	if slot(selected_slot).is_empty():
		selected_slot = 0
	entries_changed.emit()


## 数量归零的物品格自动清空（种子用光、菜吃光）
func prune_invalid() -> void:
	_normalize()
	var changed := false
	for i in SLOT_COUNT:
		var s := slot(i)
		if String(s.get("kind", "")) != "item":
			continue
		if int(s.get("count", 0)) <= 0:
			slots[i] = {}
			changed = true
			if selected_slot == i:
				selected_kind = "tool"
				selected_id = "tool_hoe"
	if changed:
		entries_changed.emit()


# ---------------------------------------------------------------- 移动（背包 <-> 物品栏、格与格）
## 背包 -> 指定格：整堆搬过来。目标格有东西就交换（同种合并）。
func move_from_bag(item_id: String, index: int) -> Dictionary:
	_normalize()
	if index < 0 or index >= SLOT_COUNT:
		return {"ok": false, "reason": "BAD_SLOT", "text": "没有这一格"}
	if is_locked(index):
		return {"ok": false, "reason": "SLOT_LOCKED", "text": "第 %d 格锁着，先解锁" % (index + 1)}
	var have := InventoryManager.bag_only_count(item_id)
	if have <= 0:
		return {"ok": false, "reason": "NOT_IN_BAG", "text": "背包里没有这件东西"}
	if String(InventoryManager.get_def(item_id).get("type", "")) == "tool":
		return {"ok": false, "reason": "IS_TOOL", "text": "工具直接用下面的工具格，不用搬"}
	var target := slot(index)
	# 目标堆的是同种：并堆，不交换
	if String(target.get("kind", "")) == "item" and String(target.get("id", "")) == item_id:
		var moved := InventoryManager.take_bag_only(item_id, have)
		slots[index] = {"kind": "item", "id": item_id, "count": int(target.get("count", 0)) + moved}
		entries_changed.emit()
		return {"ok": true, "reason": "OK", "text": "并到第 %d 格：%s ×%d" % [index + 1, InventoryManager.item_name(item_id), int(slots[index]["count"])]}
	# 目标格有别的物品：先把它放回背包（放不下就整笔取消）
	if not target.is_empty():
		if String(target.get("kind", "")) == "tool":
			return {"ok": false, "reason": "TOOL_FIXED", "text": "工具格不能替换，先把它拖到别的格"}
		var old_id := String(target.get("id", ""))
		var old_n := int(target.get("count", 0))
		if InventoryManager.add_item(old_id, old_n) < old_n:
			return {"ok": false, "reason": "BAG_FULL", "text": "背包腾不出格放回 %s" % InventoryManager.item_name(old_id)}
	var took := InventoryManager.take_bag_only(item_id, have)
	if took <= 0:
		return {"ok": false, "reason": "NOT_IN_BAG", "text": "背包里没有这件东西"}
	slots[index] = {"kind": "item", "id": item_id, "count": took}
	entries_changed.emit()
	return {"ok": true, "reason": "OK", "text": "放进第 %d 格：%s ×%d" % [index + 1, InventoryManager.item_name(item_id), took]}


## 物品栏 -> 背包：整堆放回
func take_back(index: int) -> Dictionary:
	_normalize()
	if is_locked(index):
		return {"ok": false, "reason": "SLOT_LOCKED", "text": "第 %d 格锁着，先解锁" % (index + 1)}
	var s := slot(index)
	if s.is_empty():
		return {"ok": false, "reason": "EMPTY", "text": "这一格是空的"}
	if String(s.get("kind", "")) == "tool":
		return {"ok": false, "reason": "TOOL_FIXED", "text": "工具不占背包，不能放回去"}
	var id := String(s.get("id", ""))
	var n := int(s.get("count", 0))
	var added := InventoryManager.add_item(id, n)
	if added <= 0:
		return {"ok": false, "reason": "BAG_FULL", "text": "背包放不下了"}
	if added < n:
		slots[index] = {"kind": "item", "id": id, "count": n - added}
	else:
		slots[index] = {}
	if selected_slot == index and slot(index).is_empty():
		selected_kind = "tool"
		selected_id = "tool_hoe"
	entries_changed.emit()
	return {"ok": true, "reason": "OK", "text": "拿回背包：%s ×%d" % [InventoryManager.item_name(id), added]}


## 物品栏里这件东西整堆回背包（存仓库/卖掉前调）
func pull_to_bag(item_id: String) -> int:
	var total := 0
	for i in SLOT_COUNT:
		var s := slot(i)
		if String(s.get("kind", "")) != "item" or String(s.get("id", "")) != item_id:
			continue
		var n := int(s.get("count", 0))
		var added := InventoryManager.add_item(item_id, n)
		total += added
		if added >= n:
			slots[i] = {}
		else:
			slots[i] = {"kind": "item", "id": item_id, "count": n - added}
	entries_changed.emit()
	return total


## 格与格互换（工具也能挪位置）
func move_slot(from_index: int, to_index: int) -> Dictionary:
	_normalize()
	if from_index == to_index:
		return {"ok": false, "reason": "SAME", "text": "同一格"}
	if from_index < 0 or from_index >= SLOT_COUNT or to_index < 0 or to_index >= SLOT_COUNT:
		return {"ok": false, "reason": "BAD_SLOT", "text": "没有这一格"}
	if is_locked(from_index) or is_locked(to_index):
		return {"ok": false, "reason": "SLOT_LOCKED", "text": "锁着的格子不能换位"}
	var a := slot(from_index)
	var b := slot(to_index)
	slots[from_index] = b.duplicate()
	slots[to_index] = a.duplicate()
	entries_changed.emit()
	return {"ok": true, "reason": "OK", "text": "换好了"}


# ---------------------------------------------------------------- 锁格 / 分堆 / 整理
func is_locked(index: int) -> bool:
	_normalize()
	if index < 0 or index >= SLOT_COUNT:
		return false
	return bool(locked[index])


func toggle_lock(index: int) -> bool:
	_normalize()
	if index < 0 or index >= SLOT_COUNT:
		return false
	locked[index] = not bool(locked[index])
	entries_changed.emit()
	return bool(locked[index])


## 背包里这一堆的一半（向上取整）放进指定格
func split_from_bag(item_id: String, index: int) -> Dictionary:
	var have := InventoryManager.bag_only_count(item_id)
	if have <= 0:
		return {"ok": false, "reason": "NOT_IN_BAG", "text": "背包里没有这件东西"}
	if is_locked(index):
		return {"ok": false, "reason": "SLOT_LOCKED", "text": "第 %d 格锁着" % (index + 1)}
	var half := int(ceil(float(have) / 2.0))
	return _put_count(item_id, half, index)


## 背包里只放 1 个进指定格
func split_one_from_bag(item_id: String, index: int) -> Dictionary:
	return _put_count(item_id, 1, index)


func _put_count(item_id: String, n: int, index: int) -> Dictionary:
	_normalize()
	var target := slot(index)
	if not target.is_empty():
		if String(target.get("kind", "")) == "item" and String(target.get("id", "")) == item_id:
			var took := InventoryManager.take_bag_only(item_id, n)
			if took <= 0:
				return {"ok": false, "reason": "NOT_IN_BAG", "text": "背包里没有这件东西"}
			slots[index] = {"kind": "item", "id": item_id, "count": int(target.get("count", 0)) + took}
			entries_changed.emit()
			return {"ok": true, "reason": "OK", "text": "并到第 %d 格：%s ×%d" % [index + 1, InventoryManager.item_name(item_id), int(slots[index]["count"])]}
		return {"ok": false, "reason": "SLOT_OCCUPIED", "text": "第 %d 格有别的物品，先拖走" % (index + 1)}
	var took2 := InventoryManager.take_bag_only(item_id, n)
	if took2 <= 0:
		return {"ok": false, "reason": "NOT_IN_BAG", "text": "背包里没有这件东西"}
	slots[index] = {"kind": "item", "id": item_id, "count": took2}
	entries_changed.emit()
	return {"ok": true, "reason": "OK", "text": "放进第 %d 格：%s ×%d" % [index + 1, InventoryManager.item_name(item_id), took2]}


## 物品栏这一格的一半放回背包
func split_to_bag(index: int) -> Dictionary:
	var s := slot(index)
	if s.is_empty():
		return {"ok": false, "reason": "EMPTY", "text": "这一格是空的"}
	if String(s.get("kind", "")) == "tool":
		return {"ok": false, "reason": "TOOL_FIXED", "text": "工具不能放回背包"}
	var id := String(s.get("id", ""))
	var n := int(s.get("count", 0))
	var half := int(ceil(float(n) / 2.0))
	var added := InventoryManager.add_item(id, half)
	if added <= 0:
		return {"ok": false, "reason": "BAG_FULL", "text": "背包放不下了"}
	if n - added <= 0:
		slots[index] = {}
	else:
		slots[index] = {"kind": "item", "id": id, "count": n - added}
	entries_changed.emit()
	return {"ok": true, "reason": "OK", "text": "拿回背包：%s ×%d" % [InventoryManager.item_name(id), added]}


## 一键整理：工具按固定顺序排前面，物品按类型+名称排；锁住的格原地不动
func sort_slots() -> void:
	_normalize()
	var tools: Array = []
	var items: Array = []
	for i in SLOT_COUNT:
		if is_locked(i):
			continue
		var s := slot(i)
		if s.is_empty():
			continue
		if String(s.get("kind", "")) == "tool":
			tools.append(s.duplicate())
		else:
			items.append(s.duplicate())
	tools.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return ToolStateService.order.find(String(a.get("id", ""))) < ToolStateService.order.find(String(b.get("id", ""))))
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var da := InventoryManager.get_def(String(a.get("id", "")))
		var db := InventoryManager.get_def(String(b.get("id", "")))
		var ta := String(da.get("type", ""))
		var tb := String(db.get("type", ""))
		if ta != tb:
			return ta < tb
		return String(da.get("name", "")) < String(db.get("name", "")))
	var packed: Array = []
	packed.append_array(tools)
	packed.append_array(items)
	var cur := 0
	for i in SLOT_COUNT:
		if is_locked(i):
			continue
		slots[i] = packed[cur].duplicate() if cur < packed.size() else {}
		cur += 1
	entries_changed.emit()


## 背包里的东西被别处扣掉时，物品栏跟着减
func drain(item_id: String, n: int) -> int:
	var left := n
	for i in SLOT_COUNT:
		if left <= 0:
			break
		var s := slot(i)
		if String(s.get("kind", "")) != "item" or String(s.get("id", "")) != item_id:
			continue
		var have := int(s.get("count", 0))
		var take := mini(have, left)
		left -= take
		if have - take <= 0:
			slots[i] = {}
		else:
			slots[i] = {"kind": "item", "id": item_id, "count": have - take}
	entries_changed.emit()
	return n - left


# ---------------------------------------------------------------- 选择
func select_slot(index: int) -> bool:
	_normalize()
	if index < 0 or index >= SLOT_COUNT:
		return false
	var s := slot(index)
	if s.is_empty():
		return false
	selected_slot = index
	selected_kind = String(s.get("kind", ""))
	selected_id = String(s.get("id", ""))
	selection_changed.emit(selected_kind, selected_id)
	return true


## 兼容旧接口：按 kind/id 找格再选中
func select(kind: String, id: String) -> bool:
	for i in SLOT_COUNT:
		var s := slot(i)
		if String(s.get("kind", "")) == kind and String(s.get("id", "")) == id:
			return select_slot(i)
	return false


func selected_entry() -> Dictionary:
	return slot(selected_slot)


## 10 格按顺序给出（含空格），给 HUD / 面板画格子用
func entries() -> Array:
	_normalize()
	var out: Array = []
	for i in SLOT_COUNT:
		var s := slot(i)
		out.append({
			"slot": i,
			"kind": String(s.get("kind", "")),
			"id": String(s.get("id", "")),
			"count": int(s.get("count", 0)),
			"empty": s.is_empty(),
		})
	return out


# ---------------------------------------------------------------- 种子辅助（保留旧接口）
func seed_item_ids_in_bag() -> Array:
	var out: Array = []
	for entry in InventoryManager.list_bag():
		var def: Dictionary = entry["def"]
		if String(def.get("type", "")) == "seed" and int(entry["count"]) > 0:
			out.append(String(entry["id"]))
	for i in SLOT_COUNT:
		var s := slot(i)
		if String(s.get("kind", "")) == "item":
			var sid := String(s.get("id", ""))
			if String(InventoryManager.get_def(sid).get("type", "")) == "seed" and not out.has(sid):
				out.append(sid)
	return out


func seed_count(seed_id: String) -> int:
	return InventoryManager.get_count(seed_id)


func crop_of(seed_id: String) -> String:
	return String(InventoryManager.get_def(seed_id).get("crop", ""))


func seed_of_crop(crop_id: String) -> String:
	for i in SLOT_COUNT:
		var s := slot(i)
		if String(s.get("kind", "")) != "item":
			continue
		var sid := String(s.get("id", ""))
		if crop_of(sid) == crop_id:
			return sid
	for sid in seed_item_ids_in_bag():
		if crop_of(String(sid)) == crop_id:
			return String(sid)
	return ""


## 旧接口：把种子放进第一个空物品栏格
func assign_seed(seed_id: String) -> Dictionary:
	var slot_index := first_empty()
	if slot_index < 0:
		return {"ok": false, "reason": "HOTBAR_FULL", "text": "物品栏 10 格放满了，先挪出一格"}
	if has_item(seed_id):
		return {"ok": false, "reason": "SEED_ALREADY_ASSIGNED", "text": "这件东西已经在物品栏了"}
	var r := move_from_bag(seed_id, slot_index)
	if bool(r.get("ok", false)):
		r["text"] = "已放进物品栏：%s" % InventoryManager.item_name(seed_id)
	return r


func remove_seed(seed_id: String) -> bool:
	var idx := index_of(seed_id)
	if idx < 0:
		return false
	return bool(take_back(idx).get("ok", false))


func sync_with_inventory() -> void:
	# v1.59.0 起物品栏是玩家自己摆的，不再自动往空位塞种子
	prune_invalid()


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	_normalize()
	var out: Array = []
	for i in SLOT_COUNT:
		out.append(slot(i).duplicate())
	return {
		"schema_version": 2,
		"slots": out,
		"locked": locked.duplicate(),
		"tutorial_shown": tutorial_shown,
		"selected_slot": selected_slot,
	}


func deserialize(data: Dictionary) -> void:
	slots.clear()
	for i in SLOT_COUNT:
		slots.append({})
	var incoming: Array = data.get("slots", [])
	locked.clear()
	for i in SLOT_COUNT:
		locked.append(false)
	var raw_locked: Array = data.get("locked", [])
	for i in mini(raw_locked.size(), SLOT_COUNT):
		locked[i] = bool(raw_locked[i])
	tutorial_shown = bool(data.get("tutorial_shown", false))
	var version := int(data.get("schema_version", 1))
	if incoming.is_empty() and data.has("seed_slots"):
		# v1 老档：4 件工具 + 种子引用。种子当场从背包整堆搬进空位（老档不会凭空多出东西）
		var i := 0
		for tid in ToolStateService.order:
			if i >= SLOT_COUNT:
				break
			slots[i] = _tool_entry(String(tid))
			i += 1
		for sid in data.get("seed_slots", []):
			var s := String(sid)
			var n := InventoryManager.bag_only_count(s)
			if n <= 0 or i >= SLOT_COUNT:
				continue
			InventoryManager.take_bag_only(s, n)
			slots[i] = {"kind": "item", "id": s, "count": n}
			i += 1
	else:
		for i in mini(incoming.size(), SLOT_COUNT):
			var raw: Variant = incoming[i]
			if typeof(raw) != TYPE_DICTIONARY:
				continue
			var d: Dictionary = raw
			var kind := String(d.get("kind", ""))
			var id := String(d.get("id", ""))
			if id == "":
				continue
			if kind == "tool":
				if ToolStateService.has_definition(id):
					slots[i] = _tool_entry(id)
			elif kind == "item":
				var n := int(d.get("count", 0))
				if n > 0 and not InventoryManager.get_def(id).is_empty():
					slots[i] = {"kind": "item", "id": id, "count": n}
	selected_slot = clampi(int(data.get("selected_slot", 0)), 0, SLOT_COUNT - 1)
	selected_kind = String(data.get("selected_kind", "tool"))
	selected_id = String(data.get("selected_id", "tool_hoe"))
	if version >= 2:
		var s := slot(selected_slot)
		if s.is_empty():
			selected_slot = 0
			selected_kind = "tool"
			selected_id = "tool_hoe"
		else:
			selected_kind = String(s.get("kind", "tool"))
			selected_id = String(s.get("id", ""))
	ensure_default_layout()
	entries_changed.emit()