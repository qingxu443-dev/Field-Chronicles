extends Node
## IndustryManager —— 木材场 / 采石场 / 采铁场的购买、自动生产、升级与现场领取
##
## 设计要点（对齐《木材与矿物产业用地系统》）：
## - 产业设施是"设施"而不是第二类地块：4×4 的占位完整落在已购 Parcel 内即可，
##   不要求先做用途转换；但仍受地形、建筑占位、地块产权三条硬约束。
## - 生产走日结算（TimeManager.day_settled），按 day_index 幂等，
##   不依赖 UI 打开，也不依赖玩家在线时长。
## - 满仓即暂停，不补欠产：昨天满了今天就少产，不给离线补贴。
## - 领取走容器事务：背包装不下就整批留在原地，不会凭空蒸发。

signal industry_changed(site_key: String)

const DATA_PATH := "res://data/industry.json"

var defs: Dictionary = {}        # def_id -> 定义
var order: Array = []            # 定义顺序，UI 展示用
var sites: Dictionary = {}       # site_key("id@x,y") -> 站点状态
var _loaded := false

var site_size: Vector2i = Vector2i(4, 4)
var max_level := 3
var price_scale := 1.5
var price_round := 50
var claim_container := "bag"
## UI 打开时定位到哪一座（玩家点世界里的设施进来）
var focus_key := ""


func _ready() -> void:
	ensure_loaded()
	if TimeManager != null:
		TimeManager.day_settled.connect(_on_day_settled)


func ensure_loaded() -> void:
	if _loaded:
		return
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		push_error("无法读取产业配置：%s" % DATA_PATH)
		return
	var raw: Variant = JSON.parse_string(f.get_as_text())
	if typeof(raw) != TYPE_DICTIONARY:
		push_error("产业配置必须是对象")
		return
	var ss: Array = raw.get("site_size", [4, 4])
	site_size = Vector2i(int(ss[0]), int(ss[1]))
	max_level = int(raw.get("max_level", 3))
	price_scale = float(raw.get("price_scale", 1.5))
	price_round = int(raw.get("price_round", 50))
	claim_container = String(raw.get("claim_container", "bag"))
	defs.clear()
	order.clear()
	for row in (raw.get("sites", []) as Array):
		if typeof(row) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = row
		var id := String(d.get("id", ""))
		if id == "":
			continue
		defs[id] = d
		order.append(id)
	_loaded = true


func reset_new_game() -> void:
	sites.clear()


# ---------------------------------------------------------------- 查询
func def_of(def_id: String) -> Dictionary:
	ensure_loaded()
	return defs.get(def_id, {})


func is_enabled(def_id: String) -> bool:
	return bool(def_of(def_id).get("enabled", false))


func site_key(def_id: String, cell: Vector2i) -> String:
	return "%s@%d,%d" % [def_id, cell.x, cell.y]


func site(site_key_: String) -> Dictionary:
	return sites.get(site_key_, {})


## 由建筑实例反查站点：玩家点的是建筑，业务记的是站点。
func key_of_instance(instance_id: String) -> String:
	for k in sites.keys():
		if String((sites[k] as Dictionary).get("instance_id", "")) == instance_id:
			return String(k)
	return ""


func all_sites() -> Array:
	var out: Array = []
	for k in sites.keys():
		out.append(sites[k])
	return out


func count_of_def(def_id: String) -> int:
	var n := 0
	for k in sites.keys():
		if String((sites[k] as Dictionary).get("def_id", "")) == def_id:
			n += 1
	return n


## 同类第 n 座的价格：首座 × 1.5^(n-1)，向上取整到 price_round。
## 三类独立计数，所以木材场涨价不影响采石场。
func price_for(def_id: String) -> int:
	var d := def_of(def_id)
	if d.is_empty():
		return 0
	var base := float(d.get("base_price", 0))
	var n := count_of_def(def_id)
	var raw := base * pow(price_scale, float(n))
	var step := maxi(price_round, 1)
	return int(ceil(raw / float(step)) * float(step))


func upgrade_price(site_key_: String) -> int:
	var s: Dictionary = site(site_key_)
	if s.is_empty():
		return 0
	var d := def_of(String(s.get("def_id", "")))
	var costs: Array = d.get("upgrade_cost", [])
	var lvl := int(s.get("level", 1))
	var idx := lvl - 1
	if idx < 0 or idx >= costs.size():
		return 0
	return int(costs[idx])


func daily_yield_of(s: Dictionary) -> float:
	var d := def_of(String(s.get("def_id", "")))
	var ys: Array = d.get("daily_yield", [])
	var lvl := clampi(int(s.get("level", 1)), 1, maxi(ys.size(), 1))
	if ys.is_empty():
		return 0.0
	return float(ys[lvl - 1])


func storage_cap_of(s: Dictionary) -> int:
	var d := def_of(String(s.get("def_id", "")))
	var caps: Array = d.get("storage_cap", [])
	var lvl := clampi(int(s.get("level", 1)), 1, maxi(caps.size(), 1))
	if caps.is_empty():
		return 0
	return int(caps[lvl - 1])


func stored_of(site_key_: String) -> float:
	return float(site(site_key_).get("stored", 0.0))


func is_full(site_key_: String) -> bool:
	var s: Dictionary = site(site_key_)
	if s.is_empty():
		return false
	return float(s.get("stored", 0.0)) >= float(storage_cap_of(s))


func footprint_rect(cell: Vector2i) -> Rect2i:
	return Rect2i(cell, site_size)


# ---------------------------------------------------------------- 购买
## 买一座产业设施。cell 是 4×4 的左上角格。
## 返回 {ok, reason, detail, price, site}
## 落位校验。预览（ghost 变红）和真买（扣钱前）共用这一条，
## 免得出现"预览是绿的、点下去说放不下"的两套判定。
func check_placement(def_id: String, cell: Vector2i) -> Dictionary:
	ensure_loaded()
	var d := def_of(def_id)
	if d.is_empty():
		return {"ok": false, "reason": "unknown_site", "detail": "没有这种设施"}
	if not is_enabled(def_id):
		return {"ok": false, "reason": "site_disabled",
			"detail": String(d.get("disabled_reason", "这个设施还没开放"))}
	var rect := footprint_rect(cell)
	var land := LandService.can_place_industry(rect)
	if not bool(land.get("ok", false)):
		return {"ok": false, "reason": String(land.get("reason", "land_blocked")),
			"detail": String(land.get("detail", ""))}
	for k in sites.keys():
		var other: Dictionary = sites[k]
		var oc: Array = other.get("cell", [0, 0])
		if footprint_rect(Vector2i(int(oc[0]), int(oc[1]))).intersects(rect):
			return {"ok": false, "reason": "overlap_site", "detail": "这里已经有产业设施了"}
	for fp in BuildingManager.all_footprints():
		if (fp as Rect2i).intersects(rect):
			return {"ok": false, "reason": "blocked", "detail": "这里被建筑占着"}
	# 温室是建在田里的玻璃罩，不是建筑实体，但同样不能被产业设施压住
	if SoilManager.greenhouse_rect.size.x > 0 and SoilManager.greenhouse_rect.intersects(rect):
		return {"ok": false, "reason": "blocked", "detail": "这里被温室占着"}
	# 树石不挡建筑判定（建筑是施工队清的），但产业设施是"就地开工"，
	# 压着一片老橡树开工等于把树种进了屋里——直接拦下让玩家先清障。
	var objs: Array = BuildingManager.world_objects_in(rect)
	if not objs.is_empty():
		return {"ok": false, "reason": "objects_present",
			"detail": "地里还有 %d 处树石，先清掉再开工" % objs.size()}
	return {"ok": true, "parcel_id": String(land.get("parcel_id", "")),
		"use": String(land.get("use", ""))}


func buy_site(def_id: String, cell: Vector2i, request_id: String = "") -> Dictionary:
	ensure_loaded()
	var d := def_of(def_id)
	if d.is_empty():
		return {"ok": false, "reason": "unknown_site"}
	if not is_enabled(def_id):
		return {"ok": false, "reason": "site_disabled",
			"detail": String(d.get("disabled_reason", "这个设施还没开放"))}
	var chk := check_placement(def_id, cell)
	if not bool(chk.get("ok", false)):
		return {"ok": false, "reason": String(chk.get("reason", "blocked")),
			"detail": String(chk.get("detail", ""))}
	var land: Dictionary = chk
	var price := price_for(def_id)
	if not EconomyManager.can_afford(price):
		return {"ok": false, "reason": "no_money", "price": price}
	if not EconomyManager.spend(price, "兴建%s" % String(d.get("name", def_id)), request_id):
		return {"ok": false, "reason": "no_money", "price": price}
	var building_id := String(d.get("building_id", ""))
	var inst_id := ""
	if building_id != "" and BuildingManager.defs.has(building_id):
		inst_id = BuildingManager.force_place_facility(building_id, cell, 0)
	if inst_id == "":
		# 建筑没落下去就退钱，绝不留下"付了钱但地上没东西"的档
		EconomyManager.earn(price, "退回%s（落位失败）" % String(d.get("name", def_id)))
		return {"ok": false, "reason": "place_failed"}
	var key := site_key(def_id, cell)
	sites[key] = {
		"key": key,
		"def_id": def_id,
		"parcel_id": String(land.get("parcel_id", "")),
		"cell": [cell.x, cell.y],
		"level": 1,
		"stored": 0.0,
		# 当天买、当天结算就算一天产出：初始化成"昨天已结"，日结算时补第一天
		"last_day": TimeManager.day_index - 1,
		"instance_id": inst_id,
	}
	industry_changed.emit(key)
	return {"ok": true, "site": (sites[key] as Dictionary).duplicate(true), "price": price}


func upgrade_site(site_key_: String, request_id: String = "") -> Dictionary:
	var s: Dictionary = site(site_key_)
	if s.is_empty():
		return {"ok": false, "reason": "unknown_site"}
	var lvl := int(s.get("level", 1))
	if lvl >= max_level:
		return {"ok": false, "reason": "max_level"}
	var fee := upgrade_price(site_key_)
	if fee <= 0:
		return {"ok": false, "reason": "no_upgrade"}
	if not EconomyManager.can_afford(fee):
		return {"ok": false, "reason": "no_money", "price": fee}
	if not EconomyManager.spend(fee, "升级%s" % String(def_of(String(s.get("def_id", ""))).get("name", "")), request_id):
		return {"ok": false, "reason": "no_money", "price": fee}
	s["level"] = lvl + 1
	industry_changed.emit(site_key_)
	return {"ok": true, "site": (sites[site_key_] as Dictionary).duplicate(true), "price": fee}


## 领取现场库存。容器装不下时整批留在原地（不半领、不蒸发）。
func claim(site_key_: String) -> Dictionary:
	var s: Dictionary = site(site_key_)
	if s.is_empty():
		return {"ok": false, "reason": "unknown_site"}
	var d := def_of(String(s.get("def_id", "")))
	var item := String(d.get("output_item", ""))
	var have := int(floor(float(s.get("stored", 0.0))))
	if have <= 0 or item == "":
		return {"ok": false, "reason": "empty"}
	var got := InventoryManager.add_to(claim_container, item, have)
	if got <= 0:
		return {"ok": false, "reason": "container_full", "detail": "背包放不下，货还留在地上"}
	s["stored"] = maxf(float(s.get("stored", 0.0)) - float(got), 0.0)
	industry_changed.emit(site_key_)
	return {"ok": true, "item": item, "amount": got, "left": int(floor(float(s.get("stored", 0.0))))}


# ---------------------------------------------------------------- 日结算
func _on_day_settled(day_index: int) -> void:
	settle_day(day_index)


func settle_day(day_index: int) -> void:
	for k in sites.keys():
		_settle_site(String(k), day_index)


func _settle_site(site_key_: String, day_index: int) -> void:
	var s: Dictionary = sites.get(site_key_, {})
	if s.is_empty():
		return
	if int(s.get("last_day", -1)) == day_index:
		return
	s["last_day"] = day_index
	var cap := float(storage_cap_of(s))
	var stored := float(s.get("stored", 0.0))
	# 满仓暂停：已经满了就不再累加，也不记欠产
	if stored >= cap:
		return
	var y := daily_yield_of(s)
	s["stored"] = minf(stored + y, cap)
	industry_changed.emit(site_key_)


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	var out: Dictionary = {}
	for k in sites.keys():
		var s: Dictionary = sites[k]
		out[k] = {"def_id": String(s.get("def_id", "")), "parcel_id": String(s.get("parcel_id", "")),
			"cell": (s.get("cell", [0, 0]) as Array).duplicate(),
			"level": int(s.get("level", 1)), "stored": float(s.get("stored", 0.0)),
			"last_day": int(s.get("last_day", -1)),
			"instance_id": String(s.get("instance_id", ""))}
	return {"version": 1, "sites": out}


func deserialize(d: Dictionary) -> void:
	reset_new_game()
	if d.is_empty():
		return
	var raw: Dictionary = d.get("sites", {})
	for k in raw.keys():
		var s: Dictionary = raw[k]
		var cell: Array = s.get("cell", [0, 0])
		sites[String(k)] = {
			"key": String(k),
			"def_id": String(s.get("def_id", "")),
			"parcel_id": String(s.get("parcel_id", "")),
			"cell": [int(cell[0]), int(cell[1])],
			"level": clampi(int(s.get("level", 1)), 1, max_level),
			"stored": float(s.get("stored", 0.0)),
			"last_day": int(s.get("last_day", -1)),
			"instance_id": String(s.get("instance_id", "")),
		}