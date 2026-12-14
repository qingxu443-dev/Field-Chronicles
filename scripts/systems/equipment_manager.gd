extends Node
## EquipmentManager —— 衣物装备（D22/P6，P6c 加帽子槽与耐久）
##
## 边界：
## - 只管"哪个槽穿了什么"，物品本身仍存在背包里：穿上=从背包拿走一件，脱下=放回背包。
## - 效果全部读物品 def 的 effects 字典，不写死物品 id：speed / cooldown / wear_free_every。
## - 耐久按槽记（不是按物品实例）：换掉一件衣服，该槽重新从 0 开始磨。磨破后效果失效，修好恢复。
## - 衣柜面板和背包面板都通过这里换装，只有这一个权威。
## - 存档独立 equipment 块；老档没有这块时按"什么都没穿"开始。

signal equipment_changed

const SLOTS := ["head", "body", "hands", "feet"]
const SLOT_NAMES := {"head": "帽子", "body": "衣服", "hands": "手套", "feet": "鞋子"}
## 默认耐久（物品没写 durability 时）：约 300 次成功操作
const DEFAULT_DURABILITY := 300
## 修补价：材料由物品 def 的 repair_item 决定（默认按材质），另收一点手工钱
const REPAIR_FEE := 20

var equipped: Dictionary = {"head": "", "body": "", "hands": "", "feet": ""}
## 每个槽已磨损点数（0 = 全新）
var wear: Dictionary = {"head": 0, "body": 0, "hands": 0, "feet": 0}
## 工具磨损计数：皮围裙那种"每 N 次成功操作免一次磨损"要跨动作累计
var _wear_seq: int = 0
var _ready_done := false


func _ready() -> void:
	reset_new_game()
	_ready_done = true


func reset_new_game() -> void:
	equipped = {"head": "", "body": "", "hands": "", "feet": ""}
	wear = {"head": 0, "body": 0, "hands": 0, "feet": 0}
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


# ---------------------------------------------------------------- 耐久
func durability_max(item_id: String) -> int:
	return int(InventoryManager.get_def(item_id).get("durability", DEFAULT_DURABILITY))


func wear_of(slot: String) -> int:
	return int(wear.get(slot, 0))


func durability_left(slot: String) -> int:
	var id := worn(slot)
	if id == "":
		return 0
	return maxi(0, durability_max(id) - wear_of(slot))


func is_broken(slot: String) -> bool:
	var id := worn(slot)
	return id != "" and durability_left(slot) <= 0


func broken_slots() -> Array:
	var out: Array = []
	for slot in SLOTS:
		if is_broken(slot):
			out.append(slot)
	return out


## 每做一次成功操作调用一次：磨损所有穿着的衣物，返回"这一下是否免工具磨损"（皮围裙）
func note_success() -> bool:
	for slot in SLOTS:
		if worn(slot) == "":
			continue
		wear[slot] = wear_of(slot) + 1
	var every := int(effect_sum("wear_free_every"))
	var free := false
	if every > 0:
		_wear_seq += 1
		free = _wear_seq % every == 0
	equipment_changed.emit()
	return free


## 修补价与材料：皮衣补皮革、布衣补毛线（物品 def 的 repair_item 优先）
func repair_item_of(slot: String) -> String:
	var id := worn(slot)
	if id == "":
		return ""
	var def := InventoryManager.get_def(id)
	if def.has("repair_item"):
		return String(def["repair_item"])
	return "leather" if id.begins_with("leather_") else "yarn"


func repair_cost(slot: String) -> Dictionary:
	return {"item": repair_item_of(slot), "need": 1, "money": REPAIR_FEE}


func repair(slot: String) -> Dictionary:
	if worn(slot) == "":
		return {"ok": false, "reason": "empty_slot"}
	var cost := repair_cost(slot)
	var item := String(cost["item"])
	if InventoryManager.count_in("bag", item) <= 0:
		return {"ok": false, "reason": "no_material", "need": InventoryManager.item_name(item)}
	if int(EconomyManager.money) < int(cost["money"]):
		return {"ok": false, "reason": "no_money", "need": str(cost["money"])}
	InventoryManager.remove_item(item, 1)
	EconomyManager.money -= int(cost["money"])
	wear[slot] = 0
	equipment_changed.emit()
	return {"ok": true, "slot": slot, "message": "补好了%s（花 %d 金 + 1 %s）" % [
		InventoryManager.item_name(worn(slot)), int(cost["money"]), InventoryManager.item_name(item)]}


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
	# 换新衣服：这个槽从新开始磨
	wear[slot] = 0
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
	wear[slot] = 0
	InventoryManager.add_item(id, 1)
	equipment_changed.emit()
	return {"ok": true, "slot": slot, "item": id,
		"message": "脱下了%s" % InventoryManager.item_name(id)}


# ---------------------------------------------------------------- 效果
## 所有穿戴中且没磨破的物品同名效果求和（data 驱动，新增衣服不用改代码）
func effect_sum(key: String) -> float:
	var total := 0.0
	for slot in SLOTS:
		var id := worn(slot)
		if id == "" or is_broken(slot):
			continue
		var eff: Dictionary = InventoryManager.get_def(id).get("effects", {})
		total += float(eff.get(key, 0.0))
	return total


## 移动速度倍率：皮靴 +12% / 布衣 +5%
func speed_multiplier() -> float:
	return maxf(0.5, 1.0 + effect_sum("speed"))


## 动作冷却倍率：皮手套 -25% / 毛帽 -10%
func cooldown_multiplier() -> float:
	return clampf(1.0 - effect_sum("cooldown"), 0.4, 1.0)


## 兼容旧调用：等价于 note_success() 的返回值
func skip_one_wear() -> bool:
	return note_success()


## 面板用的效果摘要（一行一件）
func effect_lines() -> Array:
	var out: Array = []
	for row in worn_list():
		var slot := String(row["slot"])
		if is_broken(slot):
			out.append("%s：已磨破，去织机前先在衣柜里补一下" % String(row["slot_name"]))
			continue
		var out_line := "%s：%s" % [String(row["slot_name"]), _effect_text(String(row["item"]))]
		out.append(out_line)
	return out


## 对外：一件衣服的效果文案（衣柜面板列表用）
func effect_text(item_id: String) -> String:
	return _effect_text(item_id)


func _effect_text(item_id: String) -> String:
	var eff: Dictionary = InventoryManager.get_def(item_id).get("effects", {})
	var parts: Array = []
	if eff.has("speed"):
		parts.append("移速 +%d%%" % int(round(float(eff["speed"]) * 100.0)))
	if eff.has("cooldown"):
		parts.append("动作冷却 -%d%%" % int(round(float(eff["cooldown"]) * 100.0)))
	if eff.has("wear_free_every"):
		parts.append("每 %d 次操作省一次工具磨损" % int(eff["wear_free_every"]))
	return "、".join(PackedStringArray(parts)) if not parts.is_empty() else "无额外效果"


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {"version": 2, "equipped": equipped.duplicate(), "wear": wear.duplicate(), "wear_seq": _wear_seq}


func deserialize(d: Dictionary) -> void:
	equipped = {"head": "", "body": "", "hands": "", "feet": ""}
	wear = {"head": 0, "body": 0, "hands": 0, "feet": 0}
	_wear_seq = 0
	if typeof(d) == TYPE_DICTIONARY:
		if d.has("equipped") and typeof(d["equipped"]) == TYPE_DICTIONARY:
			var src: Dictionary = d["equipped"]
			for slot in SLOTS:
				var id := String(src.get(slot, ""))
				# 只接受真实注册过的衣服，且槽位要对得上；损坏存档不会让玩家穿上不存在的东西
				if id != "" and slot_of(id) == slot:
					equipped[slot] = id
		if d.has("wear") and typeof(d["wear"]) == TYPE_DICTIONARY:
			var w: Dictionary = d["wear"]
			for slot in SLOTS:
				var left := durability_max(worn(slot)) if worn(slot) != "" else 0
				wear[slot] = clampi(int(w.get(slot, 0)), 0, left)
		_wear_seq = maxi(0, int(d.get("wear_seq", 0)))
	equipment_changed.emit()