extends Node
## WorkshopManager —— 工坊阶段（W0–W4）与设备/配方解锁
##
## 对应 Notion 08 规格 §11.3 / §12.7：
## - 工坊建成 = level 0（基础工坊）；升级工程由 ConstructionManager 承接，
##   完工时回调 apply_upgrade()，这里只持有「当前等级」这一份权威状态。
## - 等级只增不减；未启用的阶段（缺物品/加工链）不算已实现，读档与 UI 都按 disabled 处理。
## - 这里不扣钱、不扣材料、不生成建筑：那些都由 ConstructionManager 的事务负责。

const STAGES_PATH := "res://data/workshop_upgrades.json"

signal changed

var stages: Dictionary = {}     # level -> stage definition
var stage_levels: Array = []    # 配置顺序
var level: int = 0
var _loaded := false


func _ready() -> void:
	ensure_loaded()


func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var f := FileAccess.open(STAGES_PATH, FileAccess.READ)
	if f == null:
		push_error("无法读取 workshop_upgrades.json")
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		return
	for raw in (data as Dictionary).get("stages", []):
		var d: Dictionary = raw
		var lv := int(d.get("level", 0))
		stages[lv] = d
		stage_levels.append(lv)
	stage_levels.sort()


# ---------------------------------------------------------------- 查询
func stage_def(lv: int) -> Dictionary:
	ensure_loaded()
	return stages.get(lv, {})


func stage_list() -> Array:
	ensure_loaded()
	var out: Array = []
	for lv in stage_levels:
		out.append((stages[lv] as Dictionary).duplicate(true))
	return out


## 当前等级对应的阶段定义（没有配置时返回空字典）
func current_stage() -> Dictionary:
	return stage_def(level)


func level_name(lv: int = -1) -> String:
	var l := level if lv < 0 else lv
	return String(stage_def(l).get("name", "未建工坊" if l < 0 else "工坊"))


func level_label() -> String:
	return "W%d %s" % [level, level_name()]


## 该阶段是否已在配置里登记为可用（缺物品的阶段为 false）
func stage_enabled(lv: int) -> bool:
	return bool(stage_def(lv).get("enabled", false))


func disabled_reason(lv: int) -> String:
	return String(stage_def(lv).get("locked_reason", ""))


## 已解锁的设备站（W0 起包含规划桌/材料架/木工台）
func unlocked_stations() -> Array:
	var out: Array = []
	for lv in stage_levels:
		if lv > level:
			continue
		for s in stage_def(lv).get("stations", []):
			var sid := String(s)
			if not out.has(sid):
				out.append(sid)
	return out


func has_station(station_id: String) -> bool:
	return unlocked_stations().has(station_id)


## 配方要求的等级是否满足；配方不写 requires_level 时按 0 处理
func recipe_level_ok(recipe_def: Dictionary) -> bool:
	return int(recipe_def.get("requires_level", 0)) <= level


# ---------------------------------------------------------------- 变更
## 升级生效：只前进不后退，重复调用幂等
func apply_upgrade(target_level: int) -> Dictionary:
	ensure_loaded()
	var lv := int(target_level)
	if lv <= level:
		return {"ok": true, "message": "%s 已经是当前阶段" % level_label(), "level": level, "changed": false}
	if not stages.has(lv):
		return {"ok": false, "message": "没有 W%d 这个工坊阶段" % lv, "level": level}
	level = lv
	changed.emit()
	return {"ok": true, "message": "工坊升级到 %s" % level_label(), "level": level, "changed": true}


## 读档/完工后对齐：施工记录里已完成的升级工程必须体现在等级上
## （防止等级字段丢失或旧档只有 completed 记录时，工坊退回 W0）
func reconcile(completed_projects: Array) -> void:
	ensure_loaded()
	var best := level
	for lv in stage_levels:
		var pid := String(stage_def(lv).get("project", ""))
		if pid == "":
			continue
		if completed_projects.has(pid) and int(lv) > best:
			best = int(lv)
	if best != level:
		level = best
		changed.emit()


# ---------------------------------------------------------------- 存档
func serialize() -> Dictionary:
	return {"version": 1, "level": level}


func deserialize(d: Dictionary) -> void:
	if d.is_empty():
		return
	level = clampi(int(d.get("level", 0)), 0, maxi(stage_levels.size() - 1, 0))


func reset() -> void:
	level = 0
	changed.emit()
