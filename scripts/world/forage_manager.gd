extends Node
## ForageManager —— P5 野外采集点的刷新状态（权威）。
## 节点实体由 ForageWorld 按本表摆放；这里只管“这个点今天有没有、采过之后几天再长”。

signal forage_changed

const DATA_PATH := "res://data/forage.json"

var nodes: Array = []        # 定义数组（配置顺序）
var by_id: Dictionary = {}
var picked_day: Dictionary = {}  # node_id -> 最近一次采集的 day_index
var _loaded := false


func _ready() -> void:
	ensure_loaded()
	if not TimeManager.day_started.is_connected(_on_day_started):
		TimeManager.day_started.connect(_on_day_started)


func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("forage.json 无法解析")
		return
	for raw in (parsed as Dictionary).get("nodes", []):
		var n: Dictionary = raw
		var id := String(n.get("id", ""))
		if id == "":
			continue
		n["cell"] = Vector2i(int(n["cell"][0]), int(n["cell"][1]))
		nodes.append(n)
		by_id[id] = n


func get_node_def(node_id: String) -> Dictionary:
	ensure_loaded()
	return by_id.get(node_id, {})


func is_ripe(node_id: String) -> bool:
	var n := get_node_def(node_id)
	if n.is_empty():
		return false
	if not RegionManager.is_discovered(String(n.get("region", ""))):
		return false
	var last := int(picked_day.get(node_id, -9999))
	var respawn := maxi(1, int(n.get("respawn_days", 3)))
	return TimeManager.day_index - last >= respawn


func nodes_in(region_id: String) -> Array:
	ensure_loaded()
	var out: Array = []
	for n in nodes:
		if String((n as Dictionary).get("region", "")) == region_id:
			out.append(n)
	return out


## 采一个点：返回 {ok,item,n,message}；实际入包由调用方负责
func pick(node_id: String) -> Dictionary:
	var n := get_node_def(node_id)
	if n.is_empty():
		return {"ok": false, "message": "这里没有可采的东西"}
	if not is_ripe(node_id):
		return {"ok": false, "message": "这里已经采过了，过几天再来"}
	picked_day[node_id] = TimeManager.day_index
	var amount: Array = n.get("amount", [1, 1])
	var lo := int(amount[0])
	var hi := int(amount[1])
	var got := randi_range(lo, maxi(lo, hi))
	forage_changed.emit()
	return {
		"ok": true,
		"item": String(n.get("item", "")),
		"n": got,
		"message": "采到%s" % InventoryManager.item_name(String(n.get("item", ""))),
	}


func region_ready_count(region_id: String) -> Dictionary:
	var total := 0
	var ripe := 0
	for n in nodes_in(region_id):
		total += 1
		if is_ripe(String((n as Dictionary).get("id", ""))):
			ripe += 1
	return {"total": total, "ripe": ripe}


func _on_day_started(_day: int) -> void:
	forage_changed.emit()


func reset_new_game() -> void:
	picked_day.clear()
	forage_changed.emit()


func serialize() -> Dictionary:
	return {"version": 1, "picked_day": picked_day.duplicate()}


func deserialize(d: Dictionary) -> void:
	picked_day.clear()
	var arr: Dictionary = d.get("picked_day", {})
	for k in arr.keys():
		picked_day[String(k)] = int(arr[k])
	forage_changed.emit()
