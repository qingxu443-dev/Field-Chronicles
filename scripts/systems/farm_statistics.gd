extends Node
## 农场经营统计账本（FarmSave 级）。
##
## 规则来源：《个人档案与农场经营记录界面规格》§6 §7。
##   - 统计按农场隔离：数据随 FarmSave 落地，不进账号档案。
##   - 事件驱动增量累计，打开界面时只读账本，不做全量重算。
##   - 每个事件可带 event_id，去重后只记一次（防止重复调用写两遍）。
##   - 购买不算自产：采购额与销售额分开记，不合并成"利润"。
##   - 旧档没有统计块时从 0 开始，并标记"统计从当前版本开始"，不用现有库存反推历史。

signal stats_changed

const VERSION := 1
const RECENT_LIMIT := 800

## 计数类（次 / 件）
const COUNT_KINDS := [
	"crop_planted", "crop_harvest", "animal_product", "animal_born", "animal_slaughter",
	"fish_catch", "production_batch", "cook_batch", "trade_count", "order_done", "build_done"
]
## 金额类（ALF）
const MONEY_KINDS := ["sale_amount", "purchase_amount"]

var counters: Dictionary = {}
var money: Dictionary = {}
var today_counters: Dictionary = {}
var today_money: Dictionary = {}
var today_day: int = -1
var recent: Dictionary = {}
var since_version: String = ""
var loaded_day: int = -1

func _ready() -> void:
	if not TimeManager.day_started.is_connected(_on_day_started):
		TimeManager.day_started.connect(_on_day_started)

func reset_new_game() -> void:
	counters = {}
	money = {}
	today_counters = {}
	today_money = {}
	today_day = int(TimeManager.day_index)
	recent = {}
	since_version = "1.0.0"
	loaded_day = int(TimeManager.day_index)
	stats_changed.emit()

func _on_day_started(_day: int) -> void:
	_roll_day()

func _roll_day() -> void:
	var d := int(TimeManager.day_index)
	if d == today_day:
		return
	today_day = d
	today_counters = {}
	today_money = {}

## 记一次事件。event_id 非空时按去重处理，重复调用返回 false。
func record(kind: String, amount: int = 1, event_id: String = "") -> bool:
	if amount == 0:
		return false
	_roll_day()
	if event_id != "":
		if recent.has(event_id):
			return false
		recent[event_id] = int(TimeManager.day_index)
		if recent.size() > RECENT_LIMIT:
			var keys := recent.keys()
			for i in range(0, keys.size() - RECENT_LIMIT):
				recent.erase(keys[i])
	if MONEY_KINDS.has(kind):
		money[kind] = int(money.get(kind, 0)) + amount
		today_money[kind] = int(today_money.get(kind, 0)) + amount
	else:
		counters[kind] = int(counters.get(kind, 0)) + amount
		today_counters[kind] = int(today_counters.get(kind, 0)) + amount
	stats_changed.emit()
	return true

func total_of(kind: String) -> int:
	if MONEY_KINDS.has(kind):
		return int(money.get(kind, 0))
	return int(counters.get(kind, 0))

func today_of(kind: String) -> int:
	if MONEY_KINDS.has(kind):
		return int(today_money.get(kind, 0))
	return int(today_counters.get(kind, 0))

func has_any() -> bool:
	return not counters.is_empty() or not money.is_empty()

## 给档案页的分类视图。只输出有数据的行，没做过的类型不显示空壳。
func categories_view() -> Array:
	var groups := [
		{"name": "农业", "rows": [
			["crop_planted", "播种次数", "次"],
			["crop_harvest", "收获次数", "次"]
		]},
		{"name": "畜牧", "rows": [
			["animal_product", "采集畜产品", "次"],
			["animal_born", "新出生", "只"],
			["animal_slaughter", "屠宰处理", "次"]
		]},
		{"name": "水产", "rows": [
			["fish_catch", "捕捞", "次"]
		]},
		{"name": "加工与料理", "rows": [
			["production_batch", "加工批次", "批"],
			["cook_batch", "料理", "份"]
		]},
		{"name": "市场与订单", "rows": [
			["trade_count", "交易笔数", "笔"],
			["sale_amount", "销售额", "榆叶"],
			["purchase_amount", "采购额", "榆叶"],
			["order_done", "完成订单", "单"]
		]},
		{"name": "建设与设施", "rows": [
			["build_done", "建成设施", "座"]
		]}
	]
	var out: Array = []
	for g in groups:
		var rows: Array = []
		for r in g["rows"]:
			var kind := String(r[0])
			var total := total_of(kind)
			if total <= 0:
				continue
			rows.append({
				"kind": kind,
				"label": String(r[1]),
				"unit": String(r[2]),
				"total": total,
				"today": today_of(kind)
			})
		if rows.is_empty():
			continue
		out.append({"name": String(g["name"]), "rows": rows})
	return out

func serialize() -> Dictionary:
	return {
		"version": VERSION,
		"counters": counters.duplicate(true),
		"money": money.duplicate(true),
		"today_counters": today_counters.duplicate(true),
		"today_money": today_money.duplicate(true),
		"today_day": today_day,
		"recent": recent.duplicate(true),
		"since_version": since_version
	}

func deserialize(d: Dictionary) -> void:
	if d.is_empty():
		reset_new_game()
		return
	counters = (d.get("counters", {}) as Dictionary).duplicate(true)
	money = (d.get("money", {}) as Dictionary).duplicate(true)
	today_counters = (d.get("today_counters", {}) as Dictionary).duplicate(true)
	today_money = (d.get("today_money", {}) as Dictionary).duplicate(true)
	today_day = int(d.get("today_day", -1))
	recent = (d.get("recent", {}) as Dictionary).duplicate(true)
	since_version = String(d.get("since_version", ""))
	loaded_day = int(TimeManager.day_index)
	stats_changed.emit()