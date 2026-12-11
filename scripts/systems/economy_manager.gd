extends Node
## EconomyManager —— 资金、种子购买、农产品销售（价格随季节与日期浮动）

signal money_changed(amount: int)

const START_MONEY := 600

var money: int = START_MONEY


func reset() -> void:
	money = START_MONEY
	money_changed.emit(money)


func can_afford(n: int) -> bool:
	return money >= n


func spend(n: int) -> bool:
	if n <= 0:
		return false
	if money < n:
		return false
	money -= n
	money_changed.emit(money)
	return true


func earn(n: int) -> void:
	if n <= 0:
		return
	money += n
	money_changed.emit(money)


## 当日价格波动系数：0.92 ~ 1.08，按日期确定，读档后仍然一致
func _day_factor(item_id: String) -> float:
	var h := absi(hash(item_id) + TimeManager.day_index * 37) % 1000
	return 0.92 + 0.16 * (float(h) / 1000.0)


func seed_price(crop_id: String) -> int:
	var def := CropManager.get_def(crop_id)
	var base := float(def.get("seed_price", 10))
	return maxi(1, int(round(base * _day_factor("seed_" + crop_id))))


func sell_price(item_id: String) -> int:
	var d := InventoryManager.get_def(item_id)
	var base := float(d.get("price", 1))
	var crop_id := String(d.get("crop", ""))
	var factor := _day_factor(item_id)
	if crop_id != "":
		var def := CropManager.get_def(crop_id)
		var seasons: Array = def.get("season", [])
		if not seasons.has(TimeManager.season):
			factor *= 1.3  # 反季节溢价
	return maxi(1, int(round(base * factor)))


func buy_seed(crop_id: String, qty: int = 1) -> bool:
	if qty <= 0:
		return false
	var unit := seed_price(crop_id)
	var total := unit * qty
	if not can_afford(total):
		GameManager.notify("资金不足：需要 %d 金币" % total)
		return false
	if not spend(total):
		return false
	var added := InventoryManager.add_item(CropManager.get_seed_item(crop_id), qty)
	if added < qty:
		# 背包放不下，退回差额
		earn(unit * (qty - added))
	GameManager.notify("购买 %s x%d，花费 %d 金币" % [CropManager.get_def(crop_id).get("name", crop_id), qty, total])
	return true


func sell_item(item_id: String, qty: int = 1) -> int:
	var d := InventoryManager.get_def(item_id)
	if String(d.get("type", "")) != "produce":
		return 0
	var have := InventoryManager.get_count(item_id)
	var n := mini(qty, have)
	if n <= 0:
		return 0
	var unit := sell_price(item_id)
	InventoryManager.remove_item(item_id, n)
	var gained := unit * n
	earn(gained)
	GameManager.notify("售出 %s x%d，收入 %d 金币" % [InventoryManager.item_name(item_id), n, gained])
	return gained


## 全部出售背包内所有农产品
func sell_all_produce() -> int:
	var total := 0
	for entry in InventoryManager.list_bag():
		if String(entry["def"].get("type", "")) == "produce":
			total += sell_item(String(entry["id"]), int(entry["count"]))
	return total


func serialize() -> Dictionary:
	return {"money": money}


func deserialize(d: Dictionary) -> void:
	money = int(d.get("money", START_MONEY))
	money_changed.emit(money)
