extends Node
## FacilityBuildService —— 单台设施的原子建设与拆除事务。
##
## 分工：
## - 建筑/扩建订单仍由 ConstructionManager 管；
## - 这里只负责“单个设施实例”的落位/拆除、材料预留和回滚；
## - 两者共用 InventoryManager 的预留令牌，不复制订单系统。
##
## 首期只支持普通物品成本，不处理品质/批次；批次化留给后续库存升级。

signal facility_built(result: Dictionary)
signal facility_demolished(result: Dictionary)

const DEFAULT_CONTAINER := "warehouse"
const OP_PREFIX := "fop_"
## 跨重启幂等只需要最近的操作窗口；过大历史会拖慢存档且没有收益。
const HISTORY_CAP := 256

var _op_seq: int = 0
var _operations: Dictionary = {}   # operation_id -> 成功结果
var _demolished: Dictionary = {}   # instance_id -> 拆除结果


func _ready() -> void:
	if is_instance_valid(BuildingManager):
		if not BuildingManager.facilities_cleared.is_connected(_on_facilities_cleared):
			BuildingManager.facilities_cleared.connect(_on_facilities_cleared)


func _on_facilities_cleared() -> void:
	clear_history()


func build(definition_id: String, cell: Vector2i, orientation: int = 0,
		options: Dictionary = {}) -> Dictionary:
	var op_id := String(options.get("operation_id", ""))
	if op_id == "":
		_op_seq += 1
		op_id = "%s%d" % [OP_PREFIX, _op_seq]
	if _operations.has(op_id):
		return (_operations[op_id] as Dictionary).duplicate(true)
	if not BuildingManager.defs.has(definition_id):
		return _fail("unknown_definition", "没有这种设施：%s" % definition_id, op_id)
	var def: Dictionary = BuildingManager.defs[definition_id]
	var container_id := String(options.get("container_id", DEFAULT_CONTAINER))
	var cost: Dictionary = _cost_of(def, options)
	var reservations: Array = []
	# 1) 先做可用量检查，再逐项预留；任何一项不足都释放已预留令牌。
	for item_id in cost.keys():
		var need := int(cost[item_id])
		if need <= 0:
			continue
		if InventoryManager.available_in(container_id, String(item_id)) < need:
			_release_all(reservations)
			return _fail("insufficient_material", "材料不足：%s" % String(item_id), op_id)
		var token := InventoryManager.reserve(container_id, String(item_id), need)
		var info := InventoryManager.reservation_info(token)
		if token == "" or int(info.get("count", 0)) != need:
			if token != "":
				InventoryManager.release_reservation(token)
			_release_all(reservations)
			return _fail("reserve_failed", "预留失败：%s" % String(item_id), op_id)
		reservations.append({"item_id": String(item_id), "count": need, "token": token})

	# 2) 落位；失败时只释放预留，不扣材料。
	var placed := BuildingManager.place_facility(definition_id, cell, orientation, options)
	if not bool(placed.get("ok", false)):
		_release_all(reservations)
		return _fail("placement_failed", String(placed.get("message", "放不下")), op_id)

	var instance_id := String(placed.get("instance_id", ""))
	# 3) 结算预留；若容器状态被外部改变导致少扣，回滚实例并归还已扣部分。
	var spent: Dictionary = {}
	for r in reservations:
		var token := String((r as Dictionary).get("token", ""))
		var need := int((r as Dictionary).get("count", 0))
		var item_id := String((r as Dictionary).get("item_id", ""))
		var got := InventoryManager.consume_reservation(token)
		if got != need:
			if got > 0:
				InventoryManager.add_to(container_id, item_id, got)
			for spent_item in spent.keys():
				InventoryManager.add_to(container_id, String(spent_item), int(spent[spent_item]))
			for rr in reservations:
				var other := rr as Dictionary
				if String(other.get("token", "")) == token:
					continue
				var remaining_token := String(other.get("token", ""))
				if remaining_token != "":
					InventoryManager.release_reservation(remaining_token)
			BuildingManager.remove_facility(instance_id)
			return _fail("consume_failed", "材料结算失败：%s" % item_id, op_id)
		spent[item_id] = int(spent.get(item_id, 0)) + got

	var result := {
		"ok": true,
		"operation_id": op_id,
		"instance_id": instance_id,
		"definition_id": definition_id,
		"spent": spent,
		"reservations": [],
	}
	_operations[op_id] = result.duplicate(true)
	if not bool(options.get("silent_stats", false)):
		ProfileProgress.build_done(definition_id)
	facility_built.emit(result.duplicate(true))
	return result


func demolish(instance_id: String, options: Dictionary = {}) -> Dictionary:
	var op_id := String(options.get("operation_id", ""))
	if op_id == "":
		_op_seq += 1
		op_id = "%s%d" % [OP_PREFIX, _op_seq]
	if _demolished.has(instance_id):
		var prev: Dictionary = (_demolished[instance_id] as Dictionary).duplicate(true)
		prev["already_removed"] = true
		return prev
	if _operations.has(op_id):
		return (_operations[op_id] as Dictionary).duplicate(true)
	var inst: FacilityInstance = BuildingManager.get_instance(instance_id)
	if inst == null:
		return _fail("not_found", "没有这个设施实例", op_id)
	var def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
	if not bool(def.get("removable", true)):
		return _fail("not_removable", "这种设施不能拆除", op_id)
	var container_id := String(options.get("container_id", DEFAULT_CONTAINER))
	var refund: Dictionary = _refund_of(def, options)
	# 退款前先确认放得下；放不下就整体失败，不先拆掉设施。
	for item_id in refund.keys():
		var need := int(refund[item_id])
		if need <= 0:
			continue
		if not InventoryManager.can_add_to(container_id, String(item_id), need):
			return _fail("refund_no_space", "仓库放不下退款：%s" % String(item_id), op_id)

	if not BuildingManager.remove_facility(instance_id):
		return _fail("remove_failed", "拆除失败", op_id)
	var refunded: Dictionary = {}
	for item_id in refund.keys():
		var need := int(refund[item_id])
		if need <= 0:
			continue
		var got := InventoryManager.add_to(container_id, String(item_id), need)
		refunded[String(item_id)] = got
	var result := {
		"ok": true,
		"operation_id": op_id,
		"instance_id": instance_id,
		"definition_id": inst.definition_id,
		"refunded": refunded,
		"already_removed": false,
	}
	_operations[op_id] = result.duplicate(true)
	_demolished[instance_id] = result.duplicate(true)
	facility_demolished.emit(result.duplicate(true))
	return result


func operation_result(operation_id: String) -> Dictionary:
	return (_operations.get(operation_id, {}) as Dictionary).duplicate(true)


## 跨重启幂等：保存最近的建设/拆除结果，读档后同一 operation_id 不再重复扣料或落地。
func serialize() -> Dictionary:
	return {
		"schema_version": 1,
		"op_seq": _op_seq,
		"operations": _trim_history(_operations).duplicate(true),
		"demolished": _trim_history(_demolished).duplicate(true),
	}


func deserialize(d: Dictionary) -> void:
	clear_history()
	if typeof(d) != TYPE_DICTIONARY:
		return
	_op_seq = maxi(int(d.get("op_seq", 0)), 0)
	var raw_ops: Variant = d.get("operations", {})
	if raw_ops is Dictionary:
		for key in (raw_ops as Dictionary).keys():
			var value: Variant = (raw_ops as Dictionary)[key]
			if value is Dictionary:
				_operations[String(key)] = (value as Dictionary).duplicate(true)
	var raw_demolished: Variant = d.get("demolished", {})
	if raw_demolished is Dictionary:
		for key in (raw_demolished as Dictionary).keys():
			var value2: Variant = (raw_demolished as Dictionary)[key]
			if value2 is Dictionary:
				_demolished[String(key)] = (value2 as Dictionary).duplicate(true)
	_trim_history(_operations)
	_trim_history(_demolished)


func _trim_history(history: Dictionary) -> Dictionary:
	if history.size() <= HISTORY_CAP:
		return history
	var keys := history.keys()
	var remove_count := history.size() - HISTORY_CAP
	for i in range(remove_count):
		history.erase(keys[i])
	return history


func clear_history() -> void:
	_operations.clear()
	_demolished.clear()
	_op_seq = 0


func _cost_of(def: Dictionary, options: Dictionary) -> Dictionary:
	if options.has("cost") and options["cost"] is Dictionary:
		return (options["cost"] as Dictionary).duplicate(true)
	var raw: Variant = def.get("build_cost", def.get("cost", {}))
	return (raw as Dictionary).duplicate(true) if raw is Dictionary else {}


func _refund_of(def: Dictionary, options: Dictionary) -> Dictionary:
	if options.has("refund") and options["refund"] is Dictionary:
		return (options["refund"] as Dictionary).duplicate(true)
	var raw: Variant = def.get("refund", def.get("build_cost", {}))
	return (raw as Dictionary).duplicate(true) if raw is Dictionary else {}


func _release_all(reservations: Array) -> void:
	for r in reservations:
		var token := String((r as Dictionary).get("token", ""))
		if token != "":
			InventoryManager.release_reservation(token)


func _fail(code: String, message: String, op_id: String) -> Dictionary:
	return {"ok": false, "error": code, "message": message, "operation_id": op_id}
