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
## 用途枚举对齐《土地资产、购买与农场扩建系统 1.0》18.3：
## 每个用途必须在这里登记，未登记的一律拒绝写入，避免"看起来能选、实际没有玩法"。
const USE_NAMES := {
	"general": "未指定",
	"crop_field": "农田",
	"orchard": "果园",
	"vineyard": "葡萄园",
	"pasture": "牧场",
	"fishery": "渔场",
	"forestry": "林地",
	"apiary": "蜂场",
	"greenhouse": "温室",
	"nursery": "苗圃",
	"timber_yard": "木材场",
	"quarry": "采石场",
	"iron_mine": "采铁场",
	"other": "其他",
}
## 产能型产业用途：这些用途本身不种不养，只挂基础资源设施。
## 采铁场在熔炼链实装前不出现在可选项里（见 industry.json 的 enabled）。
const INDUSTRY_USES := ["timber_yard", "quarry", "iron_mine"]
## 经营子系统已经实装的用途。不在这个表里的用途可以被"选"，但必须显示为尚未开放。
const USE_IMPLEMENTED := {
	"general": true,
	"crop_field": true,
	"orchard": true,
	"vineyard": true,
	"pasture": true,
	"timber_yard": true,
	"quarry": true,
	"forestry": true,
	"other": true,
}
## 产权状态（文档 3.1）
const OWNERSHIP_LOCKED := "locked"
const OWNERSHIP_AVAILABLE := "available"
const OWNERSHIP_OWNED := "owned"
const OWNERSHIP_RESERVED := "reserved"
## 开发状态（文档 3.2）
const DEV_UNDEVELOPED := "undeveloped"
const DEV_READY := "ready"
## 用途状态（文档 18.3）
const USE_NOT_STARTED := "not_started"
const USE_ACTIVE := "active"
## 首轮 Parcel 都以标准 22×14 布局；home 与现有 FARM_RECT 完全重合。
##
## 价格按"这块地一天能挣回多少"定，不按块数平铺：
## 22×14 的地，一季作物每格日均净收益约 8–14 金（见 data/crops.json），
## 满耕 36 格撑死 300–400 金/天，实际玩家往往只种得动一半。
## 所以一块地定价 2800–6000，等于 10–30 个游戏日才能回本——
## 买地是"攒钱盖大屋"级别的目标，不是开局随手清空菜单。
## 早期 180/220/240/260 的价格让新手一天卖货就能把四块全包了，等于白送产能。
## 顺序也按这个逻辑排：离仓库近、不需要过桥的南坡 A 最便宜，东岸深处最贵。
const PARCEL_DEFS := [
	{"id": "parcel_home", "use_locked": true, "name": "老农场", "rect": [9, 10, 22, 14], "price": 0,
		"use": "crop_field", "region": "farm", "estate": "estate_home", "capacity": 24,
		"desc": "祖上传下来的田和院子，永远属于你。"},
	{"id": "parcel_east_a", "use_locked": true, "name": "东岸 A 地块", "rect": [54, 10, 22, 14], "price": 3600,
		"use": "pasture", "region": "hills", "estate": "estate_east", "capacity": 60,
		"desc": "过桥后北面的缓坡，适合做羊舍和牧场。"},
	{"id": "parcel_east_b", "use_locked": true, "name": "东岸 B 地块", "rect": [54, 27, 22, 14], "price": 4800,
		"use": "orchard", "region": "hills", "estate": "estate_east", "capacity": 0,
		"desc": "过桥后南面那片缓坡，日照足、土不积水，是东岸最适合栽果树的地。清掉树石后能落 4×4 起排的果园。"},
	{"id": "parcel_east_d", "use_locked": true, "name": "南坡葡萄园", "rect": [32, 26, 12, 8], "price": 1800,
		"use": "vineyard", "region": "farm", "estate": "estate_south", "capacity": 0,
		"desc": "老林子东边的一小片向阳坡，只有 12×8 格，但正对南面、排水好，是整片农场最适合栽葡萄的地方。买下就能立架。"},
	{"id": "parcel_east_c", "use_locked": true, "name": "东岸 C 地块", "rect": [54, 41, 22, 14], "price": 7200,
		"use": "crop_field", "region": "hills", "estate": "estate_east", "capacity": 0,
		"desc": "东岸最南端的一块平整地，离桥最远，但土是整片河滩冲出来的，买下就能开垦成第二片农田。"},
	{"id": "parcel_south_a", "use_locked": true, "name": "南坡 A 地块", "rect": [9, 30, 22, 14], "price": 2800,
		"use": "pasture", "region": "forest", "estate": "estate_south", "capacity": 60,
		"desc": "农舍南边的开阔坡地，离仓库近，运料方便。"},
	{"id": "parcel_south_b", "use_locked": true, "name": "南坡 B 地块", "rect": [9, 44, 22, 14], "price": 6000,
		"use": "pasture", "region": "forest", "estate": "estate_south", "capacity": 60,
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
		# 产权 / 开发 / 用途三种状态分开记，不再用一个 owned 布尔代表全部业务状态。
		# 现有六块地买下即可经营，所以新档的默认开发状态是 ready；
		# 将来要加"买了还得清理/修路"的地块，在 PARCEL_DEFS 里单独声明初始开发状态。
		d["development_status"] = String(d.get("development_status", DEV_UNDEVELOPED))
		d["use_status"] = USE_NOT_STARTED
		d["use_history"] = []
		_sync_status(d)
		parcels[String(d["id"])] = d
		_ensure_estate(String(d["estate"]), String(d["id"]))
	land_changed.emit("")


## 由一个地块的 owned / region 推导产权状态，其余状态跟随产权。
## 这是唯一的同步入口：任何改动 owned 的地方都必须走这里，
## 免得出现"显示已拥有但产权是 available"这种两套说法。
func _sync_status(p: Dictionary) -> void:
	var owned := bool(p.get("owned", false))
	if owned:
		p["ownership_status"] = OWNERSHIP_OWNED
		p["use_status"] = USE_ACTIVE
		# 买下即可用的地块直接 ready；有专门开发门槛（清理/修复/通路/许可）的
		# 地块由数据声明，这里不擅自把未完成的地标成可经营。
		if String(p.get("development_status", "")) == DEV_UNDEVELOPED:
			p["development_status"] = DEV_READY
	else:
		var region := String(p.get("region", "farm"))
		var open := true
		if region != "farm" and RegionManager != null:
			open = RegionManager.is_discovered(region)
		p["ownership_status"] = OWNERSHIP_AVAILABLE if open else OWNERSHIP_LOCKED
		p["use_status"] = USE_NOT_STARTED


func ownership_status(parcel_id: String) -> String:
	return String(parcel(parcel_id).get("ownership_status", OWNERSHIP_LOCKED))


func development_status(parcel_id: String) -> String:
	return String(parcel(parcel_id).get("development_status", DEV_UNDEVELOPED))


func use_status(parcel_id: String) -> String:
	return String(parcel(parcel_id).get("use_status", USE_NOT_STARTED))


## 能不能在这块地上经营：已拥有 + 开发完成 + 用途已激活。三者缺一都不算。
func is_operable(parcel_id: String) -> bool:
	var p := parcel(parcel_id)
	if p.is_empty():
		return false
	return bool(p.get("owned", false)) \
		and String(p.get("development_status", "")) == DEV_READY \
		and String(p.get("use_status", "")) == USE_ACTIVE


## 用途可选性：给购买界面用。返回 {use_id, name, selectable, implemented, reason}
## 规则：用途必须已登记；经营子系统未开放的要标出来，不能骗玩家说能用。
func use_options(parcel_id: String) -> Array:
	var p := parcel(parcel_id)
	var out: Array = []
	var current := String(p.get("use", "other"))
	for uid in USE_NAMES.keys():
		var id := String(uid)
		var implemented := bool(USE_IMPLEMENTED.get(id, false))
		var selectable := implemented
		var reason := ""
		if id == "general":
			selectable = true
		if not implemented:
			reason = "经营玩法尚未开放"
		out.append({
			"use_id": id,
			"name": String(USE_NAMES[id]),
			"selectable": selectable,
			"implemented": implemented,
			"current": id == current,
			"reason": reason,
		})
	return out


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
func buy_parcel(parcel_id: String, request_id: String = "", use_choice: String = "") -> Dictionary:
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
	# 购买时选用途：属于购买事务的一部分。剧本地块（use_locked）不接受改写，
	# 因为果园/农田的引导与开垦逻辑绑在固定用途上；新加的经营地块才允许选。
	var wanted := String(use_choice)
	var old_use := String(p.get("use", "other"))
	if wanted != "" and wanted != old_use:
		if bool(p.get("use_locked", false)):
			return _store(key, request_id, {"ok": false, "reason": "use_locked"})
		if not USE_NAMES.has(wanted):
			return _store(key, request_id, {"ok": false, "reason": "unknown_use"})
		if not bool(USE_IMPLEMENTED.get(wanted, false)):
			return _store(key, request_id, {"ok": false, "reason": "use_unavailable"})
	var price := int(p.get("price", 0))
	if not EconomyManager.can_afford(price):
		return _store(key, request_id, {"ok": false, "reason": "no_money", "price": price})
	if not EconomyManager.spend(price, "购买%s" % String(p.get("name", parcel_id)), request_id):
		return _store(key, request_id, {"ok": false, "reason": "no_money", "price": price})
	# 从这里开始进入"已扣款"状态，任何一步失败都必须把钱退回去，
	# 不能留下"扣了钱没产权"的半完成档。
	var before_owned := bool(p.get("owned", false))
	var before_use := String(p.get("use", "other"))
	p["owned"] = true
	p["use"] = wanted if wanted != "" else old_use
	_sync_status(p)
	var ok_open := _open_farmland(p)
	if not ok_open:
		p["owned"] = before_owned
		p["use"] = before_use
		_sync_status(p)
		EconomyManager.earn(price, "退回%s（开垦失败）" % String(p.get("name", parcel_id)))
		return _store(key, request_id, {"ok": false, "reason": "farm_open_failed", "price": price})
	_ensure_estate(String(p.get("estate", "")), parcel_id)
	_raise_orchard_sign(p)
	_raise_land_post(p)
	_record("buy", parcel_id, price, {"use": String(p.get("use", ""))})
	if before_use != String(p.get("use", "")):
		p["use_history"].append({"day": TimeManager.day_index, "from": before_use,
			"to": String(p.get("use", "")), "fee": 0, "kind": "buy"})
	land_changed.emit(parcel_id)
	estate_changed.emit(String(p.get("estate", "")))
	return _store(key, request_id, {"ok": true, "parcel": p.duplicate(true), "price": price})


## 买下"农田"用途的地块就当场把土翻开成可耕地。
## 不做这一步，买来的农田在面板上写着"农田"却一锄头都落不下去，
## 玩家花 7200 买回一块只能看的草地——那就是半残。
func _open_farmland(p: Dictionary) -> bool:
	if String(p.get("use", "")) != "crop_field":
		return true
	var rect: Rect2i = p.get("rect", Rect2i())
	if rect.size.x <= 0 or rect.size.y <= 0:
		return true
	var added := SoilManager.add_farmland(rect)
	# 一块 22×14 的农田至少该开出几十格；一格都没有说明土壤层没接住，
	# 这时候宁可退钱也不能让玩家买回一块"写着农田但下不了锄头"的地。
	return added > 0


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


## 每块买下的地都立一根地界桩：这是土地系统在地图上的第二个入口。
## 只有"农场规划桌"一个入口的话，玩家得先知道点家具才有土地面板，
## 站在一块刚买下的空地前反而没有任何可点的东西。
func _raise_land_post(p: Dictionary) -> void:
	var rect: Rect2i = p.get("rect", Rect2i())
	if rect.size.x <= 0 or rect.size.y <= 0:
		return
	if _count_land_posts() >= 8:
		return
	# 优先放地头外一格（不占耕作格），出界或压水就退回地内左上角
	var cell := Vector2i(rect.position.x - 1, rect.position.y + 1)
	if not WorldManager.is_inside_map(cell):
		cell = Vector2i(rect.position.x + 1, rect.position.y + 1)
	var pid := String(p.get("id", ""))
	for inst in BuildingManager.instances:
		if String(inst.definition_id) != "land_post":
			continue
		if inst.cell == cell:
			return
	# land_post 必须多实例（每块地一根），force_place 是"同一定义只许一栋"的旧语义
	BuildingManager.force_place_facility("land_post", cell, 0)
	# 桩子记住自己属于哪块地，点它才知道该展开谁的账
	p["land_post_cell"] = [cell.x, cell.y]


## 老档补桩：1.9.3 之前买下的地没有界桩，读档时补一次；只补缺的。
func ensure_land_posts() -> int:
	var added := 0
	for raw in parcels.values():
		var p: Dictionary = raw
		if not bool(p.get("owned", false)):
			continue
		var before := _count_land_posts()
		_raise_land_post(p)
		if _count_land_posts() > before:
			added += 1
	return added


func _count_land_posts() -> int:
	var n := 0
	for inst in BuildingManager.instances:
		if String(inst.definition_id) == "land_post":
			n += 1
	return n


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
	# 用途转换的完整预检（文档 16.5 / 18.5）：先把所有占用列清楚，
	# 再决定能不能转。任何一类资产存在都只给原因，不静默删除。
	for fp in BuildingManager.all_footprints():
		if (fp as Rect2i).intersects(pr):
			return _store(key, request_id, {"ok": false, "reason": "assets_present",
				"detail": "地块上有建筑或设施，先拆掉或迁走"})
	if not AnimalManager.animals_in_parcel(parcel_id).is_empty():
		return _store(key, request_id, {"ok": false, "reason": "animals_present",
			"detail": "地块上还有牲畜"})
	var planted := _crops_in_parcel(parcel_id)
	if planted > 0:
		return _store(key, request_id, {"ok": false, "reason": "crops_present",
			"detail": "还有 %d 格作物没收，收完再转用途" % planted})
	var trees := 0
	if OrchardManager != null:
		trees = OrchardManager.count_in_parcel(parcel_id)
	if trees > 0:
		return _store(key, request_id, {"ok": false, "reason": "orchard_present",
			"detail": "地里还有 %d 株果树，先清掉再转用途" % trees})
	var old := String(p.get("use", ""))
	if old == use_id:
		return _store(key, request_id, {"ok": true, "parcel": p.duplicate(true), "price": 0})
	var fee := 40
	if not EconomyManager.can_afford(fee):
		return _store(key, request_id, {"ok": false, "reason": "no_money", "price": fee})
	if not EconomyManager.spend(fee, "变更%s用途" % String(p.get("name", parcel_id)), request_id):
		return _store(key, request_id, {"ok": false, "reason": "no_money", "price": fee})
	p["use"] = use_id
	_sync_status(p)
	if not (p.get("use_history") is Array):
		p["use_history"] = []
	(p["use_history"] as Array).append({"day": TimeManager.day_index, "from": old,
		"to": use_id, "fee": fee, "kind": "set_use"})
	_record("set_use", parcel_id, fee, {"from": old, "to": use_id})
	land_changed.emit(parcel_id)
	return _store(key, request_id, {"ok": true, "parcel": p.duplicate(true), "price": fee})


## 产业设施落位检查（木材场/采石场/采铁场这类 4×4 占位）。
## 与普通建筑的区别：产业设施必须完整落在一块已购且可经营的地块内，
## 但不强制该地块的用途是 resource_industry —— 现有六块地是剧本地块，
## 用途固定，强行要求转换会让产业系统一开始就无处可建。
func can_place_industry(rect: Rect2i) -> Dictionary:
	if rect.size.x <= 0 or rect.size.y <= 0:
		return {"ok": false, "reason": "bad_rect"}
	var holder: Dictionary = {}
	for raw in parcels.values():
		var p: Dictionary = raw
		var pr: Rect2i = p.get("rect", Rect2i())
		if pr.encloses(rect):
			holder = p
			break
	if holder.is_empty():
		for raw in parcels.values():
			if (raw.get("rect", Rect2i()) as Rect2i).intersects(rect):
				return {"ok": false, "reason": "cross_boundary",
					"detail": "设施要整块落在地里，不能压在地界上"}
		return {"ok": false, "reason": "outside_parcel",
			"detail": "只能建在已经买下的地块里"}
	var pid := String(holder.get("id", ""))
	if not bool(holder.get("owned", false)):
		return {"ok": false, "reason": "not_owned",
			"detail": "%s还没买下" % String(holder.get("name", pid))}
	if not is_operable(pid):
		return {"ok": false, "reason": "not_operable",
			"detail": "%s还没开发完，不能挂产业设施" % String(holder.get("name", pid))}
	return {"ok": true, "parcel_id": pid, "use": String(holder.get("use", ""))}


## 某块地里还有多少格长着作物（用途转换预检用）
func _crops_in_parcel(parcel_id: String) -> int:
	var n := 0
	for c in SoilManager.cells.values():
		if String(c.crop_id) == "":
			continue
		if parcel_at(c.cell) == parcel_id:
			n += 1
	return n


func crops_in_parcel(parcel_id: String) -> int:
	return _crops_in_parcel(parcel_id)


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
			"estate": String(p.get("estate", "")),
			"development_status": String(p.get("development_status", DEV_UNDEVELOPED)),
			"use_status": String(p.get("use_status", USE_NOT_STARTED)),
			"use_history": (p.get("use_history", []) as Array).duplicate(true)}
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
		# 开发状态以存档为准（老档没有这个字段时按"买下即可用"的旧语义推导），
		# 产权与用途状态仍由 owned 统一派生，避免两套说法。
		if s.has("development_status"):
			p["development_status"] = String(s.get("development_status", DEV_UNDEVELOPED))
		elif bool(p.get("owned", false)):
			p["development_status"] = DEV_READY
		if s.has("use_history") and (s.get("use_history") is Array):
			p["use_history"] = (s.get("use_history") as Array).duplicate(true)
		_sync_status(p)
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
