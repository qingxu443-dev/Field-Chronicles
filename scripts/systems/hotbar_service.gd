extends Node
## HotbarService —— 快捷栏引用与选择状态（规格 I-3）
## 快捷栏只是选择器：工具固定 1–4 格，种子 5–9 格最多 5 个，只保存种子物品 ID，不保存数量。
## 种子数量唯一来源仍然是 InventoryManager，本服务只负责“哪些种子出现在快捷栏、当前选的是谁”。

signal entries_changed()
signal selection_changed(kind: String, id: String)
signal hint(text: String)

const MAX_SEED_SLOTS := 5

var seed_slots: Array = []          # seed 物品 ID 列表（如 seed_wheat）
var dismissed: Dictionary = {}       # 玩家主动取消的种子，不再自动补回
var selected_kind := "tool"          # tool / seed
var selected_id := "tool_hoe"


func _ready() -> void:
	if not InventoryManager.bag_changed.is_connected(_on_bag_changed):
		InventoryManager.bag_changed.connect(_on_bag_changed)


func _on_bag_changed(_cid: String = "") -> void:
	prune_invalid()


# ---------------------------------------------------------------- 查询
func seed_item_ids_in_bag() -> Array:
	var out: Array = []
	for entry in InventoryManager.list_bag():
		var def: Dictionary = entry["def"]
		if String(def.get("type", "")) == "seed" and int(entry["count"]) > 0:
			out.append(String(entry["id"]))
	return out


func seed_count(seed_id: String) -> int:
	return InventoryManager.get_count(seed_id)


func crop_of(seed_id: String) -> String:
	return String(InventoryManager.get_def(seed_id).get("crop", ""))


func seed_of_crop(crop_id: String) -> String:
	for sid in seed_item_ids_in_bag():
		if crop_of(String(sid)) == crop_id:
			return String(sid)
	return ""


func has_seed(seed_id: String) -> bool:
	return seed_slots.has(seed_id)


## 返回快捷栏可见条目：先 4 件固定工具，再按顺序的种子（含 0 数量剔除）
func entries() -> Array:
	var out: Array = []
	for tid in ToolStateService.order:
		out.append({"kind": "tool", "id": String(tid)})
	for sid in seed_slots:
		var s := String(sid)
		if seed_count(s) <= 0:
			continue
		out.append({"kind": "seed", "id": s})
	return out


## 新档 / 读档缺省布局：按背包种子顺序填满，最多 5 个
func ensure_default_layout() -> void:
	prune_invalid()
	if seed_slots.is_empty():
		for sid in seed_item_ids_in_bag():
			if seed_slots.size() >= MAX_SEED_SLOTS:
				break
			seed_slots.append(String(sid))
	entries_changed.emit()


## 背包新增种子且还有空位时自动补进快捷栏；玩家主动取消过的不再自动补回
func sync_with_inventory() -> void:
	prune_invalid()
	var changed := false
	for sid in seed_item_ids_in_bag():
		if seed_slots.size() >= MAX_SEED_SLOTS:
			break
		var s := String(sid)
		if seed_slots.has(s) or dismissed.has(s):
			continue
		seed_slots.append(s)
		changed = true
	if changed:
		entries_changed.emit()


## 数量归零 / 物品被移除时清引用；当前选中的种子失效则清空选择（不自动换别的种子）
func prune_invalid() -> void:
	var valid := seed_item_ids_in_bag()
	var changed := false
	for sid in seed_slots.duplicate():
		if not valid.has(sid):
			seed_slots.erase(sid)
			changed = true
			if selected_kind == "seed" and selected_id == String(sid):
				selected_kind = "tool"
				selected_id = "tool_seed_bag"
				selection_changed.emit(selected_kind, selected_id)
	if changed:
		entries_changed.emit()


# ---------------------------------------------------------------- 分配 / 取消 / 替换
func assign_seed(seed_id: String) -> Dictionary:
	var def := InventoryManager.get_def(seed_id)
	if def.is_empty() or seed_count(seed_id) <= 0:
		return {"ok": false, "reason": "SEED_NOT_IN_INVENTORY", "text": "背包里没有这种种子"}
	if String(def.get("type", "")) != "seed":
		return {"ok": false, "reason": "ITEM_NOT_SEED", "text": "只有种子能进快捷栏"}
	if seed_slots.has(seed_id):
		return {"ok": false, "reason": "SEED_ALREADY_ASSIGNED", "text": "这种种子已经在快捷栏了"}
	if seed_slots.size() >= MAX_SEED_SLOTS:
		return {"ok": false, "reason": "HOTBAR_FULL", "text": "种子快捷栏已满（最多 %d 个），请先取消一个" % MAX_SEED_SLOTS}
	seed_slots.append(seed_id)
	dismissed.erase(seed_id)
	entries_changed.emit()
	return {"ok": true, "reason": "OK", "text": "已加入快捷栏：%s" % InventoryManager.item_name(seed_id)}


func remove_seed(seed_id: String) -> bool:
	if not seed_slots.has(seed_id):
		return false
	seed_slots.erase(seed_id)
	dismissed[seed_id] = true
	if selected_kind == "seed" and selected_id == seed_id:
		selected_kind = "tool"
		selected_id = "tool_seed_bag"
		selection_changed.emit(selected_kind, selected_id)
	entries_changed.emit()
	return true


func replace_seed(old_seed: String, new_seed: String) -> Dictionary:
	var idx := seed_slots.find(old_seed)
	if idx < 0:
		return {"ok": false, "reason": "ENTRY_NOT_FOUND", "text": "快捷栏里没有这种种子"}
	if seed_slots.has(new_seed):
		return {"ok": false, "reason": "SEED_ALREADY_ASSIGNED", "text": "这种种子已经在快捷栏了"}
	if String(InventoryManager.get_def(new_seed).get("type", "")) != "seed" or seed_count(new_seed) <= 0:
		return {"ok": false, "reason": "SEED_NOT_IN_INVENTORY", "text": "背包里没有这种种子"}
	var was_selected := selected_kind == "seed" and selected_id == old_seed
	seed_slots[idx] = new_seed
	if was_selected:
		selected_kind = "seed"
		selected_id = new_seed
		selection_changed.emit(selected_kind, selected_id)
	entries_changed.emit()
	return {"ok": true, "reason": "OK", "text": "已替换为：%s" % InventoryManager.item_name(new_seed)}


func select(kind: String, id: String) -> bool:
	if kind == "tool":
		if not ToolStateService.has_definition(id):
			return false
	elif kind == "seed":
		if not seed_slots.has(id) or seed_count(id) <= 0:
			return false
	else:
		return false
	selected_kind = kind
	selected_id = id
	selection_changed.emit(kind, id)
	return true


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"schema_version": 1,
		"seed_slots": seed_slots.duplicate(),
		"selected_kind": selected_kind,
		"selected_id": selected_id,
	}


func deserialize(data: Dictionary) -> void:
	seed_slots.clear()
	dismissed.clear()
	var seen := {}
	for sid in data.get("seed_slots", []):
		var s := String(sid)
		if seen.has(s) or seed_slots.size() >= MAX_SEED_SLOTS:
			continue
		if String(InventoryManager.get_def(s).get("type", "")) != "seed" or seed_count(s) <= 0:
			continue
		seen[s] = true
		seed_slots.append(s)
	selected_kind = String(data.get("selected_kind", "tool"))
	selected_id = String(data.get("selected_id", "tool_hoe"))
	if selected_kind == "seed":
		if not seed_slots.has(selected_id):
			selected_kind = "tool"
			selected_id = "tool_seed_bag"
	elif not ToolStateService.has_definition(selected_id):
		selected_kind = "tool"
		selected_id = "tool_hoe"
	elif selected_id == "tool_seed_bag":
		selected_kind = "tool"
	ensure_default_layout()
	entries_changed.emit()
