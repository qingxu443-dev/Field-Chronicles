extends Node
## EquipmentManager —— 衣物装备（D22/P6）
##
## 边界：
## - 只管"哪个槽穿了什么"，物品本身仍存在背包里：穿上=从背包拿走一件，脱下=放回背包。
## - 效果全部读物品 def 的 effects 字典，不写死物品 id：speed / cooldown / wear_free_every。
## - 衣柜面板（室内 wardrobe）和背包面板都通过这里换装，只有这一个权威。
## - 存档独立 equipment 块；老档没有这块时按"什么都没穿"开始。

signal equipment_changed

const SLOTS := ["body", "hands", "feet"]
const SLOT_NAMES := {"body": "衣服", "hands": "手套", "feet": "鞋子"}

var equipped: Dictionary = {"body": "", "hands": "", "feet": ""}
## 工具磨损计数：皮围裙那种"每 N 次成功操作免一次磨损"要跨动作累计
var _wear_seq: int = 0
var _ready_done := false


func _ready() -> void:
	reset_new_game()
	_ready_done = true


func reset_new_game() -> void:
	equipped = {"body": "", "hands": "", "feet": ""}
	_wear_seq = 0
	equipment_changed.emit()


# ---------------------------------------------------------------- 查询
func slot_of(item_id: String) -> String:
	var def := InventoryManager.get_def(item_id)
	if String(def.get("type", "")) != "clothing":
		return ""
	var slot := String(def.get("slot", ""))
	return slot if SLOTS.has(slot) else ""


func worn(slot: String) -> String:
	return String(equipped.get(slot, ""))


func worn_name(slot: String) -> String:
	var id := worn(slot)
	return "空" if id == "" else InventoryManager.item_name(id)


func is_wearing(item_id: String) -> bool:
	for slot in SLOTS:
		if worn(slot) == item_id:
			return true
	return false


## 穿在身上的衣服列表（面板用）
func worn_list() -> Array:
	var out: Array = []
	for slot in SLOTS:
		var id := worn(slot)
		if id == "":
			continue
		out.append({"slot": slot, "slot_name": String(SLOT_NAMES.get(slot, slot)), "item": id,
			"name": InventoryManager.item_name(id)})
	return out


## 背包里所有能穿的衣服（按槽位排序）
func owned_clothing() -> Array:
	var out: Array = []
	for entry in InventoryManager.list_bag():
		var id := String((entry as Dictionary).get("id", ""))
		var slot := slot_of(id)
		if slot == "":
			continue
		out.append({"slot": slot, "item": id, "name": InventoryManager.item_name(id),
			"count": int((entry as Dictionary).get("count", 0))})
	out.sort_custom(func(a, b): return SLOTS.find(String(a["slot"])) < SLOTS.find(String(b["slot"])))
	return out


# ---------------------------------------------------------------- 换装
## 穿上一件背包里的衣服；同槽已有衣服时旧衣服回到背包（背包放不下就整单失败，不吞衣服）
func equip(item_id: String) -> Dictionary:
	var slot := slot_of(item_id)
	if slot == "":
		return {"ok": false, "reason": "not_clothing"}
	if is_wearing(item_id):
		return {"ok": false, "reason": "already_worn"}
	if InventoryManager.count_in("bag", item_id) <= 0:
		return {"ok": false, "reason": "not_in_bag"}
	var prev := worn(slot)
	if prev != "" and not InventoryManager.can_add_to("bag", prev, 1):
		return {"ok": false, "reason": "bag_full", "need": InventoryManager.item_name(prev)}
	var removed := InventoryManager.remove_item(item_id, 1)
	if removed < 1:
		return {"ok": false, "reason": "not_in_bag"}
	equipped[slot] = item_id
	if prev != "":
		InventoryManager.add_item(prev, 1)
	equipment_changed.emit()
	return {"ok": true, "slot": slot, "item": item_id, "replaced": prev,
		"message": "穿上%s（%s）" % [InventoryManager.item_name(item_id), String(SLOT_NAMES.get(slot, slot))]}


## 脱下某个槽的衣服，放回背包；背包满就拒绝
func unequip(slot: String) -> Dictionary:
	if not SLOTS.has(slot):
		return {"ok": false, "reason": "bad_slot"}
	var id := worn(slot)
	if id == "":
		return {"ok": false, "reason": "empty_slot"}
	if not InventoryManager.can_add_to("bag", id, 1):
		return {"ok": false, "reason": "bag_full", "need": InventoryManager.item_name(id)}
	equipped[slot] = ""
	InventoryManager.add_item(id, 1)
	equipment_changed.emit()
	return {"ok": true, "slot": slot, "item": id,
		"message": "脱下了%s" % InventoryManager.item_name(id)}


# ---------------------------------------------------------------- 效果
## 所有穿戴中物品的同名效果求和（data 驱动，新增衣服不用改代码）
func effect_sum(key: String) -> float:
	var total := 0.0
	for slot in SLOTS:
		var id := worn(slot)
		if id == "":
			continue
		var eff: Dictionary = InventoryManager.get_def(id).get("effects", {})
		total += float(eff.get(key, 0.0))
	return total


## 移动速度倍率：皮靴 +12%
func speed_multiplier() -> float:
	return maxf(0.5, 1.0 + effect_sum("speed"))


## 动作冷却倍率：皮手套让 0.22 秒冷却缩短 25%
func cooldown_multiplier() -> float:
	return clampf(1.0 - effect_sum("cooldown"), 0.4, 1.0)


## 工具磨损免一次：皮围裙每 4 次成功操作用免一次（由 ToolStateService 调用）
func skip_one_wear() -> bool:
	var every := int(effect_sum("wear_free_every"))
	if every <= 0:
		return false
	_wear_seq += 1
	return _wear_seq % every == 0


## 面板用的效果摘要（一行一件）
func effect_lines() -> Array:
	var out: Array = []
	for row in worn_list():
		var eff: Dictionary = InventoryManager.get_def(String(row["item"])).get("effects", {})
		var parts: Array = []
		if eff.has("speed"):
			parts.append("移速 +%d%%" % int(round(float(eff["speed"]) * 100.0)))
		if eff.has("cooldown"):
			parts.append("动作冷却 -%d%%" % int(round(float(eff["cooldown"]) * 100.0)))
		if eff.has("wear_free_every"):
			parts.append("每 %d 次操作省一次工具磨损" % int(eff["wear_free_every"]))
		out.append("%s：%s" % [String(row["slot_name"]), "、".join(PackedStringArray(parts)) if not parts.is_empty() else "无额外效果"])
	return out


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {"version": 1, "equipped": equipped.duplicate(), "wear_seq": _wear_seq}


func deserialize(d: Dictionary) -> void:
	equipped = {"body": "", "hands": "", "feet": ""}
	_wear_seq = 0
	if typeof(d) == TYPE_DICTIONARY and d.has("equipped") and typeof(d["equipped"]) == TYPE_DICTIONARY:
		var src: Dictionary = d["equipped"]
		for slot in SLOTS:
			var id := String(src.get(slot, ""))
			# 只接受真实注册过的衣服，且槽位要对得上；损坏存档不会让玩家穿上不存在的东西
			if id != "" and slot_of(id) == slot:
				equipped[slot] = id
	_wear_seq = maxi(0, int(d.get("wear_seq", 0))) if typeof(d) == TYPE_DICTIONARY else 0
	equipment_changed.emit()