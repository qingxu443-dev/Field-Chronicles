extends Node
## InventoryManager —— 玩家背包 / 农场仓库，统一物品 ID
## 种子、农产品由 crops.json 自动生成条目；工具与特殊物品来自 items.json

signal bag_changed
signal warehouse_changed

const ITEMS_PATH := "res://data/items.json"
const BAG_SLOTS := 24

var bag: Dictionary = {}          # item_id -> count
var warehouse: Dictionary = {}    # item_id -> count
var item_defs: Dictionary = {}    # item_id -> {name, type, art, icon, price, crop}
var tools: Array = []             # items.json 中的工具定义


func _ready() -> void:
	_build_item_defs()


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


func get_count(item_id: String) -> int:
	return int(bag.get(item_id, 0))


func has_item(item_id: String, n: int = 1) -> bool:
	return get_count(item_id) >= n


## 加入背包，返回实际加入数量
func add_item(item_id: String, n: int) -> int:
	if n <= 0:
		return 0
	if not item_defs.has(item_id):
		push_warning("未知物品: %s" % item_id)
		return 0
	if not bag.has(item_id) and bag.size() >= BAG_SLOTS:
		GameManager.notify("背包已满，无法放入 %s" % item_name(item_id))
		return 0
	bag[item_id] = get_count(item_id) + n
	bag_changed.emit()
	return n


## 从背包扣除
func remove_item(item_id: String, n: int) -> int:
	var have := get_count(item_id)
	var take := mini(n, have)
	if take <= 0:
		return 0
	if have - take <= 0:
		bag.erase(item_id)
	else:
		bag[item_id] = have - take
	bag_changed.emit()
	return take


func add_to_warehouse(item_id: String, n: int) -> int:
	if n <= 0:
		return 0
	warehouse[item_id] = int(warehouse.get(item_id, 0)) + n
	warehouse_changed.emit()
	return n


func remove_from_warehouse(item_id: String, n: int) -> int:
	var have := int(warehouse.get(item_id, 0))
	var take := mini(n, have)
	if take <= 0:
		return 0
	if have - take <= 0:
		warehouse.erase(item_id)
	else:
		warehouse[item_id] = have - take
	warehouse_changed.emit()
	return take


## 背包 -> 仓库
func store_to_warehouse(item_id: String, n: int) -> int:
	var moved := remove_item(item_id, n)
	if moved > 0:
		add_to_warehouse(item_id, moved)
	return moved


## 仓库 -> 背包
func take_from_warehouse(item_id: String, n: int) -> int:
	var have := int(warehouse.get(item_id, 0))
	var moved := remove_from_warehouse(item_id, mini(n, have))
	if moved > 0:
		var added := add_item(item_id, moved)
		if added < moved:
			add_to_warehouse(item_id, moved - added)
		moved = added
	return moved


## 背包条目（按类型排序）
func list_bag() -> Array:
	var out: Array = []
	for id in bag.keys():
		if int(bag[id]) <= 0:
			continue
		var d := get_def(id)
		out.append({"id": id, "count": int(bag[id]), "def": d})
	out.sort_custom(func(a, b): return _sort_key(a) < _sort_key(b))
	return out


func list_warehouse() -> Array:
	var out: Array = []
	for id in warehouse.keys():
		if int(warehouse[id]) <= 0:
			continue
		var d := get_def(id)
		out.append({"id": id, "count": int(warehouse[id]), "def": d})
	out.sort_custom(func(a, b): return _sort_key(a) < _sort_key(b))
	return out


func _sort_key(entry: Dictionary) -> String:
	var t := String(entry["def"].get("type", "z"))
	var order := {"seed": "10", "produce": "20", "food": "25", "tool": "30", "special": "40"}
	return "%s_%s" % [order.get(t, "90"), entry["def"].get("name", "")]


func serialize() -> Dictionary:
	return {"bag": bag.duplicate(), "warehouse": warehouse.duplicate()}


func deserialize(d: Dictionary) -> void:
	bag.clear()
	warehouse.clear()
	var b: Dictionary = d.get("bag", {})
	for k in b.keys():
		bag[String(k)] = int(b[k])
	var w: Dictionary = d.get("warehouse", {})
	for k in w.keys():
		warehouse[String(k)] = int(w[k])
	bag_changed.emit()
	warehouse_changed.emit()
