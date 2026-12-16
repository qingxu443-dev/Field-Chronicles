extends Node
## 精力（V1.10）
##
## 为什么要有这一条：农场里所有"做事"都该有成本，不然吃饭、睡觉、请人帮忙
## 都没有意义，料理也只是一堆能卖钱的数字。这里只做最小但闭合的一条——
## 干活扣精力、睡一觉回满、吃一份料理补一段、全家共餐把当天上限顶高一点。
##
## 刻意不做"饿死"：精力见底只是干不动活（工具挥不动、走慢一点），
## 不会掉血也不会强行读档，避免把种田变成紧迫的资源管理。

signal changed(energy: float, max_energy: int)

const BASE_MAX := 100.0
const EAT_MIN := 8.0
const EAT_MAX := 45.0
## 精力低于这个值时走不快，也不允许再动工具
const EXHAUSTED := 1.0
const LOW := 25.0

var energy: float = BASE_MAX
var max_bonus: int = 0          # 全家共餐当天给的上限加成
var ate_today: Dictionary = {}   # item_id -> 份数，只用于当日统计
var last_reset_day: int = -1

var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	TimeManager.day_started.connect(on_day_started)


func max_energy() -> int:
	return int(BASE_MAX) + max_bonus


func ratio() -> float:
	return clampf(energy / maxf(float(max_energy()), 1.0), 0.0, 1.0)


func is_exhausted() -> bool:
	return energy < EXHAUSTED


func is_low() -> bool:
	return energy <= LOW


## 扣精力。不够就一分不扣并返回 false——宁可让玩家"干不动"，
## 也不要出现精力负数然后工具照挥的漏洞。
func spend(amount: float = 1.0) -> bool:
	if amount <= 0.0:
		return true
	if energy < amount:
		return false
	energy = maxf(0.0, energy - amount)
	changed.emit(energy, max_energy())
	return true


func restore(amount: float) -> float:
	var before := energy
	energy = clampf(energy + amount, 0.0, float(max_energy()))
	changed.emit(energy, max_energy())
	return energy - before


## 吃一份料理：恢复量按售价折算，贵的菜补得多，便宜的当零嘴。
## 同一天重复吃同一道菜，收益递减（第二份起打七折，第三份起五折），
## 免得玩家靠囤最便宜的一道菜无限续命。
func eat(item_id: String) -> Dictionary:
	var def := InventoryManager.get_def(item_id)
	if def.is_empty():
		return {"ok": false, "message": "这东西不能吃"}
	if String(def.get("type", "")) != "food":
		return {"ok": false, "message": "%s不是吃的" % InventoryManager.item_name(item_id)}
	if InventoryManager.get_count(item_id) < 1:
		return {"ok": false, "message": "背包里没有%s" % InventoryManager.item_name(item_id)}
	if energy >= float(max_energy()) - 0.5:
		return {"ok": false, "message": "现在不饿，留着待会儿吃"}
	var price := float(def.get("price", 10))
	var base := clampf(price * 0.30, EAT_MIN, EAT_MAX)
	var had := int(ate_today.get(item_id, 0))
	var mult := 1.0 if had <= 0 else (0.7 if had == 1 else 0.5)
	var gained := restore(base * mult)
	ate_today[item_id] = had + 1
	InventoryManager.remove_item(item_id, 1)
	return {"ok": true, "message": "%s下肚，精力 +%d（%d/%d）" % [
		InventoryManager.item_name(item_id), int(round(gained)), int(round(energy)), max_energy()]}


## 全家共餐：一顿吃掉 3 份同一道菜，三个人一起吃完，
## 换来当天精力上限 +N（谁也没法一个人吃完三人份，所以这是"家"的机制）。
func family_meal(item_id: String, servings_need: int = 3) -> Dictionary:
	if String(InventoryManager.get_def(item_id).get("type", "")) != "food":
		return {"ok": false, "message": "桌上得是正经菜"}
	if InventoryManager.get_count(item_id) < servings_need:
		return {"ok": false, "message": "三人份要 %d 份%s，背包里不够" % [servings_need, InventoryManager.item_name(item_id)]}
	if max_bonus >= 20:
		return {"ok": false, "message": "今天的胃口已经到顶了"}
	InventoryManager.remove_item(item_id, servings_need)
	max_bonus = mini(max_bonus + 10, 20)
	restore(25.0)
	changed.emit(energy, max_energy())
	return {"ok": true, "message": "一家三口吃完了%s，今天的精力上限 +%d（%d/%d）" % [
		InventoryManager.item_name(item_id), max_bonus, int(round(energy)), max_energy()]}


## 睡觉：回满。当天上限改由「卧室舒适度」决定——屋子摆得好，第二天就更有精神。
## 全家共餐的加成是当天现挣的，睡着就清掉；这两条互不叠加，靠 max_bonus 一个口子出。
func sleep_reset() -> void:
	var bonus := 0
	if RoomStateManager != null:
		bonus = int(RoomStateManager.comfort("house").get("bonus", 0))
	max_bonus = clampi(bonus, 0, 20)
	energy = float(max_energy())
	ate_today.clear()
	changed.emit(energy, max_energy())


func on_day_started(day_index: int) -> void:
	if day_index == last_reset_day:
		return
	last_reset_day = day_index
	ate_today.clear()
	restore(20.0)


func reset_new_game() -> void:
	energy = BASE_MAX
	max_bonus = 0
	ate_today.clear()
	last_reset_day = -1
	changed.emit(energy, max_energy())


func serialize() -> Dictionary:
	return {
		"energy": snappedf(energy, 0.1),
		"max_bonus": max_bonus,
		"ate_today": ate_today.duplicate(true),
		"last_reset_day": last_reset_day,
	}


func deserialize(d: Dictionary) -> void:
	energy = clampf(float(d.get("energy", BASE_MAX)), 0.0, 120.0)
	max_bonus = clampi(int(d.get("max_bonus", 0)), 0, 20)
	ate_today = (d.get("ate_today", {}) as Dictionary).duplicate(true)
	last_reset_day = int(d.get("last_reset_day", -1))
	changed.emit(energy, max_energy())


func status_text() -> String:
	return "精力 %d/%d" % [int(round(energy)), max_energy()]