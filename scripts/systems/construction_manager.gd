extends Node
## ConstructionManager —— 施工订单：备料 → 开工 → 工期推进 → 完工交付
##
## 设计要点（对应 Notion《扩建系统与工坊》规格 §9–§12）：
## - 接单不花钱，材料按件交付（背包优先，其次仓库）；开工时才扣金币。
## - 工期按游戏分钟推进，只在 TimeManager.minute_advanced 上结算，不依赖帧率。
## - 完工效果二选一：扩建（InteriorEnvironment 房间等级）或落一栋建筑（BuildingManager）。
## - 施工中的订单不能取消；备料阶段的材料原样退回，退不进背包就进待领取列表。

signal changed
signal order_completed(project_id: String)

const PROJECTS_PATH := "res://data/construction_projects.json"

const STATUS_LABEL := {
	"locked": "尚未解锁",
	"available": "可以接单",
	"collecting": "备料中",
	"ready": "材料已齐，可开工",
	"building": "施工中",
	"blocked": "工地被占，等待腾挪",
	"done": "已完工",
	"built": "已建成",
}

var projects: Dictionary = {}      # project_id -> definition
var project_order: Array = []      # 配置顺序（UI 稳定排序）
var orders: Dictionary = {}        # order_id -> order
var completed: Dictionary = {}     # project_id -> {day, at, order}
var refunds: Array = []            # [{item, n}] 退不进背包时暂存
var _seq: int = 0
var _loaded := false


func _ready() -> void:
	ensure_loaded()
	if TimeManager != null and not TimeManager.minute_advanced.is_connected(_on_minute_advanced):
		TimeManager.minute_advanced.connect(_on_minute_advanced)


func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var f := FileAccess.open(PROJECTS_PATH, FileAccess.READ)
	if f == null:
		push_error("无法读取 construction_projects.json")
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		return
	for p in (data as Dictionary).get("projects", []):
		var d: Dictionary = p
		projects[String(d.get("id", ""))] = d
		project_order.append(String(d.get("id", "")))


# ---------------------------------------------------------------- 查询
func project(pid: String) -> Dictionary:
	ensure_loaded()
	return projects.get(pid, {})


func has_project(pid: String) -> bool:
	return not project(pid).is_empty()


## 工期（游戏分钟）：base_days*1440 + (workload-1)*360 + material_tier*360，
## 按 min/max 天夹取后向上取整到 60 分钟。
func duration_minutes(pid: String) -> int:
	var p := project(pid)
	if p.is_empty():
		return 0
	var base := float(p.get("base_days", 1.0)) * 1440.0
	var work := maxf(0.0, float(int(p.get("workload", 1)) - 1)) * 360.0
	var tier := float(int(p.get("material_tier", 0))) * 360.0
	var gross := base + work + tier
	var reduction := float(p.get("reduction", 0))
	var lo := float(int(p.get("min_days", 1))) * 1440.0
	var hi := float(int(p.get("max_days", 5))) * 1440.0
	var final_min := clampf(gross - reduction, lo, hi)
	return int(ceil(final_min / 60.0)) * 60


func duration_text(pid: String) -> String:
	return minutes_text(duration_minutes(pid))


## 预计交货时间描述："2 天 6 小时"
func minutes_text(mins: int) -> String:
	var d := int(mins) / 1440
	var h := (int(mins) % 1440) / 60
	if d > 0 and h > 0:
		return "%d 天 %d 小时" % [d, h]
	if d > 0:
		return "%d 天" % d
	return "%d 小时" % h


func status_of(pid: String) -> String:
	ensure_loaded()
	if completed.has(pid):
		return "built"
	var o := active_order_of(pid)
	if not o.is_empty():
		return String(o.get("status", "collecting"))
	if not unmet_requirements(pid).is_empty():
		return "locked"
	return "available"


func status_label(pid: String) -> String:
	return String(STATUS_LABEL.get(status_of(pid), status_of(pid)))


func unmet_requirements(pid: String) -> Array:
	var out: Array = []
	for req in project(pid).get("requires", []):
		if not completed.has(String(req)):
			out.append(String(project(String(req)).get("name", req)))
	return out


func active_order_of(pid: String) -> Dictionary:
	for oid in orders.keys():
		var o: Dictionary = orders[oid]
		if String(o.get("project", "")) == pid and String(o.get("status", "")) != "cancelled":
			return o
	return {}


func order(order_id: String) -> Dictionary:
	return orders.get(order_id, {})


## 施工队列：施工中优先，其次备料，按建单顺序
func order_list() -> Array:
	var out: Array = []
	for oid in orders.keys():
		out.append((orders[oid] as Dictionary).duplicate(true))
	out.sort_custom(func(a, b): return int(a.get("seq", 0)) < int(b.get("seq", 0)))
	return out


func material_status(order_id: String) -> Array:
	var o := order(order_id)
	if o.is_empty():
		return []
	var delivered: Dictionary = o.get("delivered", {})
	var out: Array = []
	for m in project(String(o.get("project", ""))).get("materials", []):
		var md: Dictionary = m
		var item := String(md.get("item", ""))
		var need := int(md.get("need", 0))
		out.append({
			"item": item,
			"name": item_name(item),
			"need": need,
			"have": int(delivered.get(item, 0)),
			"ok": int(delivered.get(item, 0)) >= need,
		})
	return out


func materials_ready(order_id: String) -> bool:
	var rows := material_status(order_id)
	if rows.is_empty():
		return false
	for r in rows:
		if not bool((r as Dictionary).get("ok", false)):
			return false
	return true


# ---------------------------------------------------------------- 工地清障
## 工地上的树石情况：count 处、cost 金币；非建筑类工程恒为 0
func site_info(pid: String) -> Dictionary:
	var p := project(pid)
	var eff: Dictionary = p.get("effect", {})
	if String(eff.get("type", "")) != "building":
		return {"count": 0, "cost": 0, "cells": []}
	var fp := BuildingManager.footprint_at(String(eff.get("building", "")), _cell_of(eff.get("cell", []))).grow(1)
	var cells := BuildingManager.world_objects_in(fp)
	return {
		"count": cells.size(),
		"cost": cells.size() * WorldObjectManager.CLEAR_COST_PER_OBJECT,
		"cells": cells,
	}


## 花钱把工地上的树石一次清干净；清完占用校验自然通过
func clear_site(pid: String) -> Dictionary:
	var info := site_info(pid)
	var count := int(info.get("count", 0))
	if count <= 0:
		return {"ok": false, "message": "工地上没有要清的树石"}
	var cost := int(info.get("cost", 0))
	if not EconomyManager.spend(cost):
		return {"ok": false, "message": "资金不足（清障要 %s）" % EconomyManager.format_money(cost)}
	var world := _farm_world()
	if world == null:
		EconomyManager.earn(cost)
		return {"ok": false, "message": "现在没法清障"}
	var fp := BuildingManager.footprint_at(String(project(pid).get("effect", {}).get("building", "")),
		_cell_of(project(pid).get("effect", {}).get("cell", []))).grow(1)
	var removed := int(world.call("remove_objects_in", fp))
	if removed <= 0:
		EconomyManager.earn(cost)
		return {"ok": false, "message": "工地上没找到要清的树石"}
	changed.emit()
	GameManager.notify("工地清理完成：清掉 %d 处树石，花 %s" % [removed, EconomyManager.format_money(cost)])
	return {"ok": true, "message": "清掉 %d 处树石" % removed, "removed": removed, "cost": cost}


func _farm_world() -> Node:
	if GameManager.world != null and is_instance_valid(GameManager.world) and GameManager.world.has_method("remove_objects_in"):
		return GameManager.world
	return null


# ---------------------------------------------------------------- 建单 / 交料 / 开工
func create_order(pid: String) -> Dictionary:
	ensure_loaded()
	var p := project(pid)
	if p.is_empty():
		return {"ok": false, "message": "没有这个工程"}
	if completed.has(pid):
		return {"ok": false, "message": "%s已经建好了" % String(p.get("name", pid))}
	if not active_order_of(pid).is_empty():
		return {"ok": false, "message": "这个工程已经排在施工队列里了"}
	var missing := unmet_requirements(pid)
	if not missing.is_empty():
		return {"ok": false, "message": "得先完成「%s」" % String(missing[0])}
	var eff: Dictionary = p.get("effect", {})
	if String(eff.get("type", "")) == "building":
		var check: Dictionary = BuildingManager.can_place_building(String(eff.get("building", "")), _cell_of(eff.get("cell", [])))
		if not bool(check.get("ok", false)):
			return {"ok": false, "message": "工地没法动工：%s" % String(check.get("reason", "位置不合适"))}
	_seq += 1
	var oid := "%s_%d" % [pid, _seq]
	orders[oid] = {
		"id": oid,
		"project": pid,
		"status": "collecting",
		"seq": _seq,
		"created_day": TimeManager.day_index if TimeManager != null else 0,
		"started_at": -1,
		"complete_at": -1,
		"delivered": {},
		"paid_gold": 0,
	}
	changed.emit()
	GameManager.notify("接单：%s（%s）" % [String(p.get("name", pid)), duration_text(pid)])
	return {"ok": true, "message": "已接单：%s" % String(p.get("name", pid)), "order_id": oid}


## 交材料：不传 count 就尽量交满；返回实际交了多少
func deliver(order_id: String, item_id: String, count: int = -1) -> Dictionary:
	var o := order(order_id)
	if o.is_empty():
		return {"ok": false, "message": "没有这张施工单"}
	if not ["collecting", "ready"].has(String(o.get("status", ""))):
		return {"ok": false, "message": "这张单子现在不收材料"}
	var rows := material_status(order_id)
	var need := -1
	for r in rows:
		if String((r as Dictionary).get("item", "")) == item_id:
			need = int((r as Dictionary).get("need", 0)) - int((r as Dictionary).get("have", 0))
	if need < 0:
		return {"ok": false, "message": "这个工程不需要%s" % item_name(item_id)}
	if need == 0:
		return {"ok": false, "message": "%s已经交够了" % item_name(item_id)}
	var want := need if count < 0 else mini(count, need)
	if want <= 0:
		return {"ok": false, "message": "数量不对"}
	# 交料这一刻把成色记下来：材料马上会被搬进工地，事后再查就查不到了
	var q_now := _worst_storage_quality(item_id)
	var got := _take_from_storage(item_id, want)
	if got <= 0:
		return {"ok": false, "message": "背包和仓库里都没有%s" % item_name(item_id)}
	orders[order_id]["build_quality"] = _merge_worst_quality(String(o.get("build_quality", "")), q_now)
	var delivered: Dictionary = o.get("delivered", {})
	delivered[item_id] = int(delivered.get(item_id, 0)) + got
	orders[order_id]["delivered"] = delivered
	_refresh_status(order_id)
	changed.emit()
	var row := {}
	for r in material_status(order_id):
		if String((r as Dictionary).get("item", "")) == item_id:
			row = r
	return {
		"ok": true,
		"message": "交付 %s ×%d（%d/%d）" % [item_name(item_id), got, int(row.get("have", 0)), int(row.get("need", 0))],
		"delivered": got,
	}


func start(order_id: String) -> Dictionary:
	var o := order(order_id)
	if o.is_empty():
		return {"ok": false, "message": "没有这张施工单"}
	if String(o.get("status", "")) == "building":
		return {"ok": false, "message": "已经在施工了"}
	if not ["collecting", "ready"].has(String(o.get("status", ""))):
		return {"ok": false, "message": "这张单子现在开不了工"}
	if not materials_ready(order_id):
		var miss: Array = []
		for r in material_status(order_id):
			var row: Dictionary = r
			if not bool(row.get("ok", false)):
				miss.append("%s %d/%d" % [String(row.get("name", "")), int(row.get("have", 0)), int(row.get("need", 0))])
		return {"ok": false, "message": "材料还没齐：%s" % "、".join(miss)}
	var p := project(String(o.get("project", "")))
	var cost := int(p.get("cost", 0))
	if cost > 0 and not EconomyManager.spend(cost):
		return {"ok": false, "message": "资金不足（需要 %s）" % EconomyManager.format_money(cost)}
	var dur := duration_minutes(String(o.get("project", "")))
	orders[order_id]["status"] = "building"
	orders[order_id]["paid_gold"] = cost
	orders[order_id]["started_at"] = _now()
	orders[order_id]["complete_at"] = _now() + dur
	JournalManager.log_event("construction", "construction_started", {"a": String(p.get("name", ""))},
		order_id, true, "construction:%s" % order_id)
	changed.emit()
	GameManager.notify("%s 开工，预计 %s 后完工" % [String(p.get("name", "")), minutes_text(dur)])
	return {"ok": true, "message": "已开工", "complete_at": int(orders[order_id]["complete_at"]), "minutes": dur}


## 备料阶段可以反悔：材料原样退回（背包满了就进待领取）
func cancel(order_id: String) -> Dictionary:
	var o := order(order_id)
	if o.is_empty():
		return {"ok": false, "message": "没有这张施工单"}
	if String(o.get("status", "")) == "building":
		return {"ok": false, "message": "已经开工了，不能撤单"}
	if String(o.get("status", "")) == "blocked":
		return {"ok": false, "message": "工地被占，先腾出地方"}
	var delivered: Dictionary = o.get("delivered", {})
	for item in delivered.keys():
		_give_back(String(item), int(delivered[item]))
	orders.erase(order_id)
	changed.emit()
	return {"ok": true, "message": "已撤单，材料退回"}


# ---------------------------------------------------------------- 完工
func _on_minute_advanced(total: int) -> void:
	if orders.is_empty():
		return
	var due: Array = []
	for oid in orders.keys():
		var o: Dictionary = orders[oid]
		if String(o.get("status", "")) == "building" and total >= int(o.get("complete_at", 1 << 30)):
			due.append(oid)
	for oid in due:
		_complete(String(oid))


func _complete(order_id: String) -> void:
	var o := order(order_id)
	if o.is_empty():
		return
	var pid := String(o.get("project", ""))
	var p := project(pid)
	var eff: Dictionary = p.get("effect", {})
	var kind := String(eff.get("type", ""))
	if kind == "building":
		var bq := String(o.get("build_quality", ""))
		var bopts: Dictionary = {}
		if bq != "":
			bopts["configuration"] = {"build_quality": bq}
		var res: Dictionary = BuildingManager.place_building(String(eff.get("building", "")), _cell_of(eff.get("cell", [])), bopts)
		if not bool(res.get("ok", false)):
			# 工地被临时占用：不吞钱也不吞材料，一小时后重试并提示
			orders[order_id]["status"] = "blocked"
			orders[order_id]["complete_at"] = _now() + 60
			orders[order_id]["blocked_reason"] = String(res.get("message", "位置被占"))
			GameManager.notify("「%s」完工受阻：%s" % [String(p.get("name", pid)), String(res.get("message", ""))])
			changed.emit()
			return
	elif kind == "expansion":
		InteriorEnvironment.apply_expansion(int(eff.get("level", 1)))
	elif kind == "workshop_upgrade":
		# 工坊阶段只由这里推进：等级是权威状态，升级工程本身已经过交料与扣款事务
		WorkshopManager.apply_upgrade(int(eff.get("level", 1)))
	elif kind == "kitchen_extension":
		# 厨房扩展：只加灶位，不动房间平面（平面另行处理）
		KitchenManager.apply_kitchen_extension(int(eff.get("slots", 1)))
	elif kind == "greenhouse":
		# 温室：写入地块范围与温度下限，作物与季节判定都读它
		var r: Array = eff.get("rect", [])
		if r.size() == 4:
			SoilManager.build_greenhouse(Rect2i(int(r[0]), int(r[1]), int(r[2]), int(r[3])), float(eff.get("temp_floor", 12.0)))
			GameManager.notify("温室搭好了：这块地可以跨季种植")
	elif kind == "container_unlock":
		# 地窖这类：容器定义里写 requires_construction，完工记录本身就是开关
		var cid := String(eff.get("container", ""))
		if cid != "":
			var cname := String(InventoryManager.container_def(cid).get("name", cid))
			GameManager.notify("工程完工，%s 可以用了" % cname)
	completed[pid] = {
		"day": TimeManager.day_index if TimeManager != null else 0,
		"at": _now(),
		"order": order_id,
	}
	orders[order_id]["status"] = "done"
	JournalManager.log_event("construction", "construction_done", {"a": String(p.get("name", pid))},
		order_id, true, "construction:%s" % order_id)
	GameManager.notify("施工完成：%s" % String(p.get("name", pid)))
	order_completed.emit(pid)
	changed.emit()


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {
		"orders": orders.duplicate(true),
		"completed": completed.duplicate(true),
		"refunds": refunds.duplicate(true),
		"seq": _seq,
	}


func deserialize(d: Dictionary) -> void:
	if d.is_empty():
		return
	orders = (d.get("orders", {}) as Dictionary).duplicate(true)
	completed = (d.get("completed", {}) as Dictionary).duplicate(true)
	refunds = (d.get("refunds", []) as Array).duplicate(true)
	_seq = maxi(int(d.get("seq", 0)), orders.size())


## 读档后把老版本「已经扩建过」的农舍补记为已完工，避免界面显示还能再建一次
func reconcile() -> void:
	if InteriorEnvironment == null:
		return
	if not completed.has("house_east_wing") and int(InteriorEnvironment.house_level) >= 1:
		completed["house_east_wing"] = {"day": 0, "at": 0, "order": "migrated"}
	# 已经站在地图上的新建筑同样补记
	for pid in ["workshop_build", "house_storage_room", "house_workroom"]:
		var eff: Dictionary = project(pid).get("effect", {})
		if String(eff.get("type", "")) == "building" and BuildingManager.is_placed(String(eff.get("building", ""))):
			if not completed.has(pid):
				completed[pid] = {"day": 0, "at": 0, "order": "migrated"}
	# 工坊阶段：老档只有等级或只有完工记录时，两边对齐（等级只前进）
	if WorkshopManager != null:
		WorkshopManager.reconcile(completed.keys())
	# 厨房扩展：完工记录在、灶位却没生效时补上（只加不减）
	if completed.has("house_kitchen_extension") and KitchenManager.slots() < 2:
		KitchenManager.apply_kitchen_extension(1)
	# 温室：老档只有完工记录时，把地块重新写回土壤层
	if completed.has("farm_greenhouse") and SoilManager.greenhouse_rect.size.x == 0:
		var geff: Dictionary = project("farm_greenhouse").get("effect", {})
		var gr: Array = geff.get("rect", [])
		if gr.size() == 4:
			SoilManager.build_greenhouse(Rect2i(int(gr[0]), int(gr[1]), int(gr[2]), int(gr[3])), float(geff.get("temp_floor", 12.0)))


func reset() -> void:
	orders.clear()
	completed.clear()
	refunds.clear()
	_seq = 0
	changed.emit()


func claim_refunds() -> Dictionary:
	if refunds.is_empty():
		return {"ok": false, "message": "没有待领取的东西"}
	var left: Array = []
	var got := 0
	for r in refunds:
		var row: Dictionary = r
		var n := int(row.get("n", 0))
		var added := InventoryManager.add_item(String(row.get("item", "")), n)
		got += added
		if added < n:
			left.append({"item": String(row.get("item", "")), "n": n - added})
	refunds = left
	changed.emit()
	if got <= 0:
		return {"ok": false, "message": "背包还是满的"}
	return {"ok": true, "message": "领回 %d 件材料" % got}


# ---------------------------------------------------------------- 内部
func _refresh_status(order_id: String) -> void:
	var o := order(order_id)
	if o.is_empty():
		return
	if String(o.get("status", "")) == "building":
		return
	orders[order_id]["status"] = "ready" if materials_ready(order_id) else "collecting"


func _now() -> int:
	return TimeManager.world_minutes_total if TimeManager != null else 0


func _cell_of(raw: Variant) -> Vector2i:
	if raw is Array and (raw as Array).size() >= 2:
		return Vector2i(int(raw[0]), int(raw[1]))
	return Vector2i.ZERO


func item_name(item_id: String) -> String:
	return InventoryManager.item_name(item_id)


## 背包优先，其次仓库；返回实际取出数量
## 背包/仓库里这件材料当前的最差成色（有货的那一边才算）
func _worst_storage_quality(item_id: String) -> String:
	var q := InventoryManager.UNKNOWN
	if InventoryManager.count_in("bag", item_id) > 0:
		q = InventoryManager.quality_in("bag", item_id)
	elif InventoryManager.count_in("warehouse", item_id) > 0:
		q = InventoryManager.quality_in("warehouse", item_id)
	return q


## 一张单子要交好几种料，整体按最差的那种算——木桶效应，和做菜同一条规则
func _merge_worst_quality(current: String, incoming: String) -> String:
	if current == "":
		return incoming
	var a := InventoryManager.quality_rank(current)
	var b := InventoryManager.quality_rank(incoming)
	# 未定级（rank 0）不该压过已知成色，否则老档材料会把新料一起拉低
	if a <= 0:
		return incoming
	if b <= 0:
		return current
	return current if a <= b else incoming


func _take_from_storage(item_id: String, want: int) -> int:
	var got := 0
	var from_bag := mini(want, InventoryManager.count_in("bag", item_id))
	if from_bag > 0:
		got += InventoryManager.remove_from("bag", item_id, from_bag)
	var left := want - got
	if left > 0:
		var in_wh := mini(left, InventoryManager.count_in("warehouse", item_id))
		if in_wh > 0:
			got += InventoryManager.remove_from("warehouse", item_id, in_wh)
	return got


func _give_back(item_id: String, n: int) -> void:
	if n <= 0:
		return
	var added := InventoryManager.add_item(item_id, n)
	if added < n:
		refunds.append({"item": item_id, "n": n - added})
