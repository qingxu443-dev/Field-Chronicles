extends Node
## MapRouter —— 室外地图切换事务（Alderbrook 05 §3 / 06 A2）
##
## 设计要点：切换是「事务」，不是「传送玩家」。
##   1. 校验目标地图/入口是否注册且开放（非法输入直接拒绝，当前场景不动）
##   2. 锁住重复触发（busy），记录来源地图、出口、玩家原位置
##   3. 交给 Main 的 handler 真正构建目标地图
##   4. 入口被阻挡/构建失败时，按备用入口列表逐个回退；全部失败则不提交，
##      调用方（Main）负责恢复来源地图和原位置，玩家不会留在空场景里
##   5. 只有成功后 current_map 才改写，存档与 UI 地图名都读它
##
## 所有对外结果统一为 {ok, code, message}，错误码沿用 05 文档的稳定命名。

const CODE_OK := "OK"
const CODE_MAP_NOT_FOUND := "MAP_NOT_FOUND"
const CODE_MAP_LOCKED := "MAP_LOCKED"
const CODE_ENTRY_NOT_FOUND := "ENTRY_NOT_FOUND"
const CODE_SPAWN_BLOCKED := "SPAWN_BLOCKED"
const CODE_SCENE_LOAD_FAILED := "SCENE_LOAD_FAILED"
const CODE_TRANSITION_ALREADY_RUNNING := "TRANSITION_ALREADY_RUNNING"
const CODE_SAVE_LOCATION_INVALID := "SAVE_LOCATION_INVALID"

signal travel_started(from_map: String, to_map: String, entry_id: String)
signal travel_finished(ok: bool, code: String, map_id: String, entry_id: String)

## Main 注册的切换实现：func(to_map: String, entry_id: String) -> Dictionary
var handler: Callable = Callable()

var current_map: String = "central_farm"
var current_entry: String = "farm_spawn"
var busy: bool = false
var last_error: String = ""
var history: Array = []       # [{from_map, from_exit, to_map, to_entry, ok, code, at}]
var transition_count: int = 0

## 诊断日志（测试与交付证据都要能读到，不写文件）
var log_lines: Array = []


func _log(text: String) -> void:
	log_lines.append(text)
	if log_lines.size() > 200:
		log_lines.pop_front()
	print("[map] ", text)


func set_current(map_id: String, entry_id: String = "") -> void:
	current_map = map_id
	if entry_id != "":
		current_entry = entry_id


func _fail(code: String, message: String, to_map: String, entry_id: String) -> Dictionary:
	last_error = message
	_log("拒绝切换 %s → %s(%s)：%s [%s]" % [current_map, to_map, entry_id, message, code])
	travel_finished.emit(false, code, to_map, entry_id)
	return {"ok": false, "code": code, "message": message}


## 校验一次切换是否合法（不发信号、不改状态）
func can_travel(to_map: String, entry_id: String) -> Dictionary:
	MapRegistry.ensure_loaded()
	if not MapRegistry.has_map(to_map):
		return {"ok": false, "code": CODE_MAP_NOT_FOUND, "message": "没有这张地图：%s" % to_map}
	if not MapRegistry.is_enabled(to_map):
		return {"ok": false, "code": CODE_MAP_LOCKED, "message": "这条路还没开通"}
	if entry_id != "" and not MapRegistry.has_entry(to_map, entry_id):
		return {"ok": false, "code": CODE_ENTRY_NOT_FOUND, "message": "入口不存在：%s" % entry_id}
	return {"ok": true, "code": CODE_OK, "message": ""}


## 切换请求：同步执行；失败时当前地图保持原样（handler 内部已回滚）
func request(to_map: String, entry_id: String = "") -> Dictionary:
	if busy:
		return {"ok": false, "code": CODE_TRANSITION_ALREADY_RUNNING, "message": "正在切换地图，稍等一下"}
	if not handler.is_valid():
		return {"ok": false, "code": CODE_SCENE_LOAD_FAILED, "message": "地图切换服务未就绪"}
	var check := can_travel(to_map, entry_id)
	if not bool(check.get("ok", false)):
		return _fail(String(check.get("code", "MAP_NOT_FOUND")), String(check.get("message", "")), to_map, entry_id)
	var entry := entry_id
	if entry == "":
		entry = MapRegistry.default_entry(to_map)
	var from_map := current_map
	busy = true
	travel_started.emit(from_map, to_map, entry)
	_log("开始切换 %s → %s(%s)" % [from_map, to_map, entry])
	var res: Dictionary = handler.call(to_map, entry)
	var code := String(res.get("code", CODE_SCENE_LOAD_FAILED))
	if bool(res.get("ok", false)):
		current_map = to_map
		current_entry = entry
		transition_count += 1
		busy = false
		history.append({"from_map": from_map, "to_map": to_map, "to_entry": entry, "ok": true, "code": "OK"})
		_log("切换成功 → %s(%s)" % [to_map, entry])
		travel_finished.emit(true, CODE_OK, to_map, entry)
		return {"ok": true, "code": CODE_OK, "message": ""}
	# 入口被挡 / 构建失败：按备用入口逐个试（不含刚失败的那个）
	var tried: Array = [entry]
	var fallbacks := _fallback_entries(to_map, entry)
	for alt in fallbacks:
		var alt_id := String(alt)
		if tried.has(alt_id):
			continue
		tried.append(alt_id)
		_log("备用入口回退：%s(%s)" % [to_map, alt_id])
		var res2: Dictionary = handler.call(to_map, alt_id)
		if bool(res2.get("ok", false)):
			current_map = to_map
			current_entry = alt_id
			transition_count += 1
			busy = false
			history.append({"from_map": from_map, "to_map": to_map, "to_entry": alt_id, "ok": true, "code": "FALLBACK"})
			_log("备用入口成功 → %s(%s)" % [to_map, alt_id])
			travel_finished.emit(true, "FALLBACK", to_map, alt_id)
			return {"ok": true, "code": "FALLBACK", "message": "原入口被挡住了，换了个落脚点"}
	busy = false
	var msg := String(res.get("message", "地图没能打开"))
	if code == CODE_SPAWN_BLOCKED:
		msg = "入口被挡住了，附近也没有空位"
	history.append({"from_map": from_map, "to_map": to_map, "to_entry": entry, "ok": false, "code": code})
	_fail(code, msg, to_map, entry)
	return {"ok": false, "code": code, "message": msg}


## 备用入口顺序：先同地图其它入口，再 default_entry
func _fallback_entries(map_id: String, exclude: String) -> Array:
	var out: Array = []
	var d := MapRegistry.def_of(map_id)
	var entries: Dictionary = d.get("entries", {})
	for k in entries.keys():
		var eid := String(k)
		if eid != exclude:
			out.append(eid)
	var def_e := MapRegistry.default_entry(map_id)
	if def_e != "" and not out.has(def_e):
		out.append(def_e)
	return out


## 地图内某格是否踩到出口：返回 {exit_id, to_map, to_entry} 或空
func exit_at_cell(map_id: String, cell: Vector2i) -> Dictionary:
	var ex := MapRegistry.exit_at(map_id, cell)
	if ex.is_empty():
		return {}
	return {"exit_id": String(ex.get("exit_id", "")), "to_map": String(ex.get("to_map", "")),
		"to_entry": String(ex.get("to_entry", "")), "prompt": String(ex.get("prompt", ""))}


func reset() -> void:
	busy = false
	last_error = ""
	history.clear()
	transition_count = 0
	log_lines.clear()