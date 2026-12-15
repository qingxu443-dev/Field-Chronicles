extends Node
## LandService —— 土地产权、Parcel 标准地块、用途与购买事务。
##
## P1 垂直切片：
## - 首轮 4 块可购买 Parcel，全部与当前农田同尺寸 22×14；
## - 东侧地块因河流占位从候选的 x=52 调整到 x=54，南侧保持 x=9；
## - 产权、用途、Estate、交易流水是权威数据，地图贴图只做表现；
## - 购买先扣款再登记，失败不产生半完成状态；request_id 可重放。

signal land_changed(parcel_id: String)
signal estate_changed(estate_id: String)

const STANDARD_SIZE := Vector2i(22, 14)
const MAX_TRANSACTIONS := 60
const USE_NAMES := {
	"crop_field": "农田",
	"pasture": "牧场",
	"orchard": "果园",
	"forestry": "林地",
	"other": "其他",
}
## 首轮 Parcel 都以标准 22×14 布局；home 与现有 FARM_RECT 完全重合。
##
## 价格按"这块地一天能挣回多少"定，不按块数平铺：
## 22×14 的地，一季作物每格日均净收益约 8–14 ALF（见 data/crops.json），
## 满耕 36 格撑死 300–400 ALF/天，实际玩家往往只种得动一半。
## 所以一块地定价 2800–6000，等于 10–30 个游戏日才能回本——
## 买地是"攒钱盖大屋"级别的目标，不是开局随手清空菜单。
## 早期 180/220/240/260 的价格让新手一天卖货就能把四块全包了，等于白送产能。
## 顺序也按这个逻辑排：离仓库近、不需要过桥的南坡 A 最便宜，东岸深处最贵。
const PARCEL_DEFS := [
	{"id": "parcel_home", "name": "老农场", "rect": [9, 10, 22, 14], "price": 0,
		"use": "crop_field", "region": "farm", "estate": "estate_home", "capacity": 12,
		"desc": "祖上传下来的田和院子，永远属于你。"},
	{"id": "parcel_east_a", "name": "东岸 A 地块", "rect": [54, 10, 22, 14], "price": 3600,
		"use": "pasture", "region": "hills", "estate": "estate_east", "capacity": 36,
		"desc": "过桥后北面的缓坡，适合做羊舍和牧场。"},
	{"id": "parcel_east_b", "name": "东岸 B 地块", "rect": [54, 27, 22, 14], "price": 4800,
		"use": "orchard", "region": "hills", "estate": "estate_east", "capacity": 0,
		"desc": "过桥后南面那片缓坡，日照足、土不积水，是东岸最适合栽果树的地。清掉树石后能落 4×4 起排的果园。"},
	{"id": "parcel_east_c", "name": "东岸 C 地块", "rect": [54, 41, 22, 14], "price": 7200,
		"use": "crop_field", "region": "hills", "estate": "estate_east", "capacity": 0,
		"desc": "东岸最南端的一块平整地，离桥最远，但土是整片河滩冲出来的，买下就能开垦成第二片农田。"},
	{"id": "parcel_south_a", "name": "南坡 A 地块", "rect": [9, 30, 22, 14], "price": 2800,
		"use": "pasture", "region": "forest", "estate": "estate_south", "capacity": 36,
		"desc": "农舍南边的开阔坡地，离仓库近，运料方便。"},
	{"id": "parcel_south_b", "name": "南坡 B 地块", "rect": [9, 44, 22, 14], "price": 6000,
		"use": "pasture", "region": "forest", "estate": "estate_south", "capacity": 36,
		"desc": "老林子最深的一块地，树多，但面积和别处一样。"},
]

var parcels: Dictionary = {}      # parcel_id -> {id,name,rect,price,owned,use,estate,capacity,...}
var estates: Dictionary = {}      # estate_id -> {id,name,parcel_ids}
var transactions: Array = []
var _request_cache: Dictionary = {}
var _request_order: Array = []


func _ready() -> void:
	reset_new_game()


func reset_new_game() -> void:
	parcels.clear()
	estates.clear()
	transactions.clear()
	_request_cache.clear()
	_request_order.clear()
	for raw in PARCEL_DEFS:
		var d: Dictionary = (raw as Dictionary).duplicate(true)
		var r: Array = d.get("rect", [0, 0, 0, 0])
		d["rect"] = Rect2i(int(r[0]), int(r[1]), int(r[2]), int(r[3]))
		d["owned"] = String(d.get("id", "")) == "parcel_home"
		d["use"] = String(d.get("use", "other"))
		d["estate"] = String(d.get("estate", "estate_home"))
		parcels[String(d["id"])] = d
		_ensure_estate(String(d["estate"]), String(d["id"]))
	land_changed.emit("")


func _ensure_estate(estate_id: String, parcel_id: String) -> void:
	if estate_id == "":
		return
	if not estates.has(estate_id):
		estates[estate_id] = {"id": estate_id, "name": _estate_name(estate_id), "parcel_ids": []}
	var ids: Array = estates[estate_id]["parcel_ids"]
	if not ids.has(parcel_id):
		ids.append(parcel_id)


func _estate_name(estate_id: String) -> String:
	match estate_id:
		"estate_home": return "老农场"
		"estate_east": return "东岸经营区"
		"estate_south": return "南坡经营区"
		_: return "经营区"


func parcel(parcel_id: String) -> Dictionary:
	return parcels.get(parcel_id, {})


func all_parcels() -> Array:
	var out: Array = []
	for raw in parcels.values():
		out.append(raw)
	return out


func ordered_parcels() -> Array:
	var out: Array = []
	for raw in PARCEL_DEFS:
		var id := String((raw as Dictionary).get("id", ""))
		if parcels.has(id):
			out.append(parcels[id])
	return out


func owned_parcels() -> Array:
	var out: Array = []
	for raw in ordered_parcels():
		if bool((raw as Dictionary).get("owned", false)):
			out.append(raw)
	return out


## 某格所属的 Parcel。农田之外的旧院子/道路返回空，由调用方按“老农场附属地”处理。
func parcel_at(cell: Vector2i) -> String:
	for raw in parcels.values():
		var d: Dictionary = raw
		if (d.get("rect", Rect2i()) as Rect2i).has_point(cell):
			return String(d.get("id", ""))
	return ""


func parcel_id_at(cell: Vector2i) -> String:
	return parcel_at(cell)


func is_owned_cell(cell: Vector2i) -> bool:
	var pid := parcel_at(cell)
	if pid == "":
		return false
	return bool(parcel(pid).get("owned", false))


func use_name(use_id: String) -> String:
	return String(USE_NAMES.get(use_id, use_id))


func animal_capacity(parcel_id: String) -> int:
	var p := parcel(parcel_id)
	if p.is_empty():
		return 0
	return maxi(int(p.get("capacity", 0)), 0)


## 建筑/设施落位前的土地检查：
## - 不能压未购买的新 Parcel；
## - 不能跨 Parcel 边界；
## - 老农田仍由 BuildingManager 的耕地规则单独拦截。
func can_place_on_land(rect: Rect2i) -> Dictionary:
	var hits: Array = []
	for raw in parcels.values():
		var p: Dictionary = raw
		var pr: Rect2i = p.get("rect", Rect2i())
		if pr.intersects(rect):
			hits.append(p)
	if hits.is_empty():
		return {"ok": true}
	if hits.size() > 1:
		return {"ok": false, "reason": "建筑不能跨地块边界"}
	var p: Dictionary = hits[0]
	if not bool(p.get("owned", false)):
		return {"ok": false, "reason": "这块地还没买下"}
	var use := String(p.get("use", "other"))
	if use == "other":
		return {"ok": false, "reason": "这块地还没分配用途"}
	return {"ok": true, "parcel_id": String(p.get("id", "")), "use": use}


## 购买地块。region 未解锁、资金不足、重复购买都会明确失败且不扣款。
func buy_parcel(parcel_id: String, request_id: String = "") -> Dictionary:
	var key := "buy_parcel:%s" % parcel_id
	var cached := _lookup(key, request_id)
	if bool(cached.get("hit", false)):
		return (cached.get("result", {}) as Dictionary).duplicate(true)
	var p := parcel(parcel_id)
	if p.is_empty():
		return _store(key, request_id, {"ok": false, "reason": "unknown_parcel"})
	if bool(p.get("owned", false)):
		return _store(key, request_id, {"ok": false, "reason": "already_owned"})
	var region := String(p.get("region", "farm"))
	if region != "farm" and not RegionManager.is_discovered(region):
		var rname := String(RegionManager.get_region(region).get("name", region))
		return _store(key, request_id, {"ok": false, "reason": "region_locked", "region_name": rname})
	var price := int(p.get("price", 0))
	if not EconomyManager.can_afford(price):
		return _store(key, request_id, {"ok": false, "reason": "no_money", "price": price})
	if not EconomyManager.spend(price, "购买%s" % String(p.get("name", parcel_id)), request_id):
		return _store(key, request_id, {"ok": false, "reason": "no_money", "price": price})
	p["owned"] = true
	_ensure_estate(String(p.get("estate", "")), parcel_id)
	_open_farmland(p)
	_raise_orchard_sign(p)
	_record("buy", parcel_id, price)
	land_changed.emit(parcel_id)
	estate_changed.emit(String(p.get("estate", "")))
	return _store(key, request_id, {"ok": true, "parcel": p.duplicate(true), "price": price})


## 买下"农田"用途的地块就当场把土翻开成可耕地。
## 不做这一步，买来的农田在面板上写着"农田"却一锄头都落不下去，
## 玩家花 7200 买回一块只能看的草地——那就是半残。
func _open_farmland(p: Dictionary) -> void:
	if String(p.get("use", "")) != "crop_field":
		return
	var rect: Rect2i = p.get("rect", Rect2i())
	if rect.size.x <= 0 or rect.size.y <= 0:
		return
	SoilManager.add_farmland(rect)


## 买下"果园"用途的地块，就在地头竖一块告示牌。
## 果园跟农田不一样：农田不种就没东西，玩家自然会去翻地；
## 果园空着就是一片草地，没有任何视觉提示"这里可以栽树"，
## 第一次玩的玩家根本不知道该按什么。牌子既是地标也是入口。
func _raise_orchard_sign(p: Dictionary) -> void:
	if String(p.get("use", "")) != "orchard":
		return
	var rect: Rect2i = p.get("rect", Rect2i())
	if rect.size.x <= 0 or rect.size.y <= 0:
		return
	# 放在地块左侧外面一格：不占可栽格，也不会压住玩家常走的田埂
	var cell := Vector2i(rect.position.x - 2, rect.position.y + 1)
	var have := 0
	for inst in BuildingManager.instances:
		if String(inst.definition_id) != "orchard_sign":
			continue
		have += 1
		if inst.cell == cell:
			return
	if have >= 6:
		return
	BuildingManager.force_place("orchard_sign", cell)


## 老存档补牌：1.9.1 之前买下的果园地块没有告示牌，
## 读档时补一次，免得老玩家看着一片空白草地不知道该按什么。
## 只补缺的，已有牌子不动；超过上限也不补，避免异常档把牌子刷满地图。
func ensure_orchard_signs() -> int:
	var added := 0
	for raw in parcels.values():
		var p: Dictionary = raw
		if String(p.get("use", "")) != "orchard" or not bool(p.get("owned", false)):
			continue
		var before := 0
		for inst in BuildingManager.instances:
			if String(inst.definition_id) == "orchard_sign":
				before += 1
		_raise_orchard_sign(p)
		var after := 0
		for inst in BuildingManager.instances:
			if String(inst.definition_id) == "orchard_sign":
				after += 1
		if after > before:
			added += 1
	return added


## 用途变更：P1 先保留接口；有建筑/动物时拒绝，避免静默抹资产。
func set_use(parcel_id: String, use_id: String, request_id: String = "") -> Dictionary:
	var key := "set_use:%s:%s" % [parcel_id, use_id]
	var cached := _lookup(key, request_id)
	if bool(cached.get("hit", false)):
		return (cached.get("result", {}) as Dictionary).duplicate(true)
	var p := parcel(parcel_id)
	if p.is_empty():
		return _store(key, request_id, {"ok": false, "reason": "unknown_parcel"})
	if not bool(p.get("owned", false)):
		return _store(key, request_id, {"ok": false, "reason": "not_owned"})
	if not USE_NAMES.has(use_id):
		return _store(key, request_id, {"ok": false, "reason": "unknown_use"})
	var pr: Rect2i = p.get("rect", Rect2i())
	for fp in BuildingManager.all_footprints():
		if (fp as Rect2i).intersects(pr):
			return _store(key, request_id, {"ok": false, "reason": "assets_present"})
	if not AnimalManager.animals_in_parcel(parcel_id).is_empty():
		return _store(key, request_id, {"ok": false, "reason": "animals_present"})
	var old := String(p.get("use", ""))
	if old == use_id:
		return _store(key, request_id, {"ok": true, "parcel": p.duplicate(true), "price": 0})
	var fee := 40
	if not EconomyManager.can_afford(fee):
		return _store(key, request_id, {"ok": false, "reason": "no_money", "price": fee})
	if not EconomyManager.spend(fee, "变更%s用途" % String(p.get("name", parcel_id)), request_id):
		return _store(key, request_id, {"ok": false, "reason": "no_money", "price": fee})
	p["use"] = use_id
	_record("set_use", parcel_id, fee, {"from": old, "to": use_id})
	land_changed.emit(parcel_id)
	return _store(key, request_id, {"ok": true, "parcel": p.duplicate(true), "price": fee})


func _record(kind: String, parcel_id: String, amount: int, extra: Dictionary = {}) -> void:
	var e := {"kind": kind, "parcel_id": parcel_id, "amount": amount,
		"day": TimeManager.day_index, "y": TimeManager.year, "season": TimeManager.season,
		"extra": extra.duplicate(true)}
	transactions.append(e)
	while transactions.size() > MAX_TRANSACTIONS:
		transactions.pop_front()


func serialize() -> Dictionary:
	var ps: Dictionary = {}
	for id in parcels.keys():
		var p: Dictionary = parcels[id]
		ps[id] = {"owned": bool(p.get("owned", false)), "use": String(p.get("use", "")),
			"estate": String(p.get("estate", ""))}
	var es: Dictionary = {}
	for id in estates.keys():
		var e: Dictionary = estates[id]
		es[id] = {"name": String(e.get("name", "")), "parcel_ids": (e.get("parcel_ids", []) as Array).duplicate()}
	return {"version": 1, "parcels": ps, "estates": es,
		"transactions": transactions.duplicate(true)}


func deserialize(d: Dictionary) -> void:
	reset_new_game()
	if d.is_empty():
		return
	var ps: Dictionary = d.get("parcels", {})
	for id in ps.keys():
		if not parcels.has(String(id)):
			continue
		var p: Dictionary = parcels[String(id)]
		var s: Dictionary = ps[id]
		p["owned"] = bool(s.get("owned", p.get("owned", false)))
		if USE_NAMES.has(String(s.get("use", ""))):
			p["use"] = String(s.get("use", p.get("use", "other")))
		if String(s.get("estate", "")) != "":
			p["estate"] = String(s.get("estate", ""))
		_ensure_estate(String(p.get("estate", "")), String(id))
	var es: Dictionary = d.get("estates", {})
	for id in es.keys():
		if estates.has(String(id)):
			var names: Dictionary = es[id]
			estates[String(id)]["parcel_ids"] = (names.get("parcel_ids", []) as Array).duplicate()
	var tx: Array = d.get("transactions", [])
	transactions.clear()
	for e in tx:
		if typeof(e) == TYPE_DICTIONARY:
			transactions.append((e as Dictionary).duplicate(true))
	# 强制老农场归玩家，避免坏档把唯一落脚点也锁掉
	parcels["parcel_home"]["owned"] = true
	land_changed.emit("")


func _lookup(key: String, request_id: String) -> Dictionary:
	if request_id == "":
		return {"hit": false}
	var k := "%s|%s" % [key, request_id]
	if _request_cache.has(k):
		return {"hit": true, "result": (_request_cache[k] as Dictionary).duplicate(true)}
	return {"hit": false}


func _store(key: String, request_id: String, result: Dictionary) -> Dictionary:
	var copy := result.duplicate(true)
	if request_id == "":
		return copy
	var k := "%s|%s" % [key, request_id]
	if not _request_cache.has(k):
		_request_order.append(k)
		while _request_order.size() > 64:
			var old := String(_request_order.pop_front())
			_request_cache.erase(old)
	_request_cache[k] = copy
	return copy.duplicate(true)
