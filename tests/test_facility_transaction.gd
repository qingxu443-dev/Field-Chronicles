extends Node
## P3 单设施建设/拆除事务测试
## 覆盖：材料预留与扣除、材料不足回滚、格子占用回滚、拆除退款、重复调用幂等、不可拆设施。
## 运行：godot --headless --path <project> res://tests/test_facility_transaction.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 设施建设事务测试（P3）========")
	_register_test_defs()
	_reset_inventory()
	_test_build_success()
	_test_insufficient_material()
	_test_occupied_rollback()
	_test_operation_idempotent()
	_test_demolish_refund()
	_test_demolish_idempotent()
	_test_unremovable()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 设施事务通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _register_test_defs() -> void:
	FacilityRegistry.register_definition({
		"id": "test_buildable",
		"name": "测试可建设施",
		"category": "test",
		"size": [2, 2],
		"rotation_policy": "free",
		"max_instances": 0,
		"build_cost": {"stone": 3, "plank": 2},
		"refund": {"stone": 3, "plank": 2},
		"ports": [],
	}, true)
	FacilityRegistry.register_definition({
		"id": "test_unremovable",
		"name": "测试不可拆设施",
		"category": "test",
		"size": [1, 1],
		"rotation_policy": "none",
		"max_instances": 0,
		"removable": false,
		"build_cost": {},
		"refund": {},
	}, true)
	BuildingManager.reload_defs()


func _reset_inventory() -> void:
	BuildingManager.clear_all()
	FacilityNetwork.clear()
	FacilityBuildService.clear_history()
	for item_id in ["stone", "plank"]:
		var have := InventoryManager.count_in("warehouse", item_id)
		if have > 0:
			InventoryManager.remove_from("warehouse", item_id, have)
	InventoryManager.add_to("warehouse", "stone", 20)
	InventoryManager.add_to("warehouse", "plank", 20)


func _test_build_success() -> void:
	print("[T1] 建设成功与材料扣除")
	_reset_inventory()
	var before_stone := InventoryManager.count_in("warehouse", "stone")
	var before_plank := InventoryManager.count_in("warehouse", "plank")
	var res := FacilityBuildService.build("test_buildable", Vector2i(52, 15), 0, {"operation_id": "build-ok"})
	_check("建设成功", bool(res.get("ok", false)), String(res.get("message", "")))
	_check("返回实例 ID", String(res.get("instance_id", "")) != "")
	_check("仓库石料扣 3", InventoryManager.count_in("warehouse", "stone") == before_stone - 3, "%d -> %d" % [before_stone, InventoryManager.count_in("warehouse", "stone")])
	_check("仓库木板扣 2", InventoryManager.count_in("warehouse", "plank") == before_plank - 2, "%d -> %d" % [before_plank, InventoryManager.count_in("warehouse", "plank")])
	_check("预留不泄漏", InventoryManager.reservations_snapshot().is_empty(), str(InventoryManager.reservations_snapshot()))
	_check("实例已落地", BuildingManager.get_instance(String(res.get("instance_id", ""))) != null)


func _test_insufficient_material() -> void:
	print("[T2] 材料不足不落地、不扣料")
	_reset_inventory()
	var count_before := BuildingManager.instances.size()
	var stone_before := InventoryManager.count_in("warehouse", "stone")
	var res := FacilityBuildService.build("test_buildable", Vector2i(57, 15), 0, {
		"operation_id": "build-short",
		"cost": {"stone": 100, "plank": 2},
	})
	_check("材料不足返回失败", not bool(res.get("ok", false)))
	_check("错误码为 insufficient_material", String(res.get("error", "")) == "insufficient_material", String(res.get("error", "")))
	_check("失败不落地", BuildingManager.instances.size() == count_before, str(BuildingManager.instances.size()))
	_check("失败不扣石料", InventoryManager.count_in("warehouse", "stone") == stone_before, str(InventoryManager.count_in("warehouse", "stone")))
	_check("失败无预留泄漏", InventoryManager.reservations_snapshot().is_empty(), str(InventoryManager.reservations_snapshot()))


func _test_occupied_rollback() -> void:
	print("[T3] 格子被占时回滚")
	_reset_inventory()
	FacilityBuildService.build("test_buildable", Vector2i(52, 15), 0, {"operation_id": "build-occupied-first"})
	var count_before := BuildingManager.instances.size()
	var stone_before := InventoryManager.count_in("warehouse", "stone")
	var plank_before := InventoryManager.count_in("warehouse", "plank")
	var res := FacilityBuildService.build("test_buildable", Vector2i(52, 15), 0, {"operation_id": "build-occupied"})
	_check("占用格建设失败", not bool(res.get("ok", false)))
	_check("错误码为 placement_failed", String(res.get("error", "")) == "placement_failed", String(res.get("error", "")))
	_check("占用失败不新增实例", BuildingManager.instances.size() == count_before, str(BuildingManager.instances.size()))
	_check("占用失败不扣石料", InventoryManager.count_in("warehouse", "stone") == stone_before, str(InventoryManager.count_in("warehouse", "stone")))
	_check("占用失败不扣木板", InventoryManager.count_in("warehouse", "plank") == plank_before, str(InventoryManager.count_in("warehouse", "plank")))
	_check("占用失败无预留泄漏", InventoryManager.reservations_snapshot().is_empty(), str(InventoryManager.reservations_snapshot()))


func _test_operation_idempotent() -> void:
	print("[T4] 建设操作幂等")
	_reset_inventory()
	var first := FacilityBuildService.build("test_buildable", Vector2i(57, 15), 0, {"operation_id": "build-once"})
	var count_after_first := BuildingManager.instances.size()
	var second := FacilityBuildService.build("test_buildable", Vector2i(57, 15), 0, {"operation_id": "build-once"})
	_check("首次建设成功", bool(first.get("ok", false)))
	_check("重复操作返回同一实例", String(first.get("instance_id", "")) == String(second.get("instance_id", "")), "%s / %s" % [first.get("instance_id", ""), second.get("instance_id", "")])
	_check("重复操作不新增实例", BuildingManager.instances.size() == count_after_first, str(BuildingManager.instances.size()))


func _test_demolish_refund() -> void:
	print("[T5] 拆除退款")
	_reset_inventory()
	var built := FacilityBuildService.build("test_buildable", Vector2i(57, 15), 0, {"operation_id": "build-for-demolish"})
	var iid := String(built.get("instance_id", ""))
	var stone_before := InventoryManager.count_in("warehouse", "stone")
	var plank_before := InventoryManager.count_in("warehouse", "plank")
	var res := FacilityBuildService.demolish(iid, {"operation_id": "demolish-ok"})
	_check("拆除成功", bool(res.get("ok", false)), String(res.get("message", "")))
	_check("实例已移除", BuildingManager.get_instance(iid) == null)
	_check("石料退款 3", InventoryManager.count_in("warehouse", "stone") == stone_before + 3, "%d -> %d" % [stone_before, InventoryManager.count_in("warehouse", "stone")])
	_check("木板退款 2", InventoryManager.count_in("warehouse", "plank") == plank_before + 2, "%d -> %d" % [plank_before, InventoryManager.count_in("warehouse", "plank")])


func _test_demolish_idempotent() -> void:
	print("[T6] 拆除重复调用不重复退款")
	_reset_inventory()
	var built := FacilityBuildService.build("test_buildable", Vector2i(57, 15), 0, {"operation_id": "build-for-double-demolish"})
	var iid := String(built.get("instance_id", ""))
	FacilityBuildService.demolish(iid, {"operation_id": "demolish-once"})
	var stone_after := InventoryManager.count_in("warehouse", "stone")
	var plank_after := InventoryManager.count_in("warehouse", "plank")
	var again := FacilityBuildService.demolish(iid, {"operation_id": "demolish-once"})
	_check("重复拆除返回幂等结果", bool(again.get("already_removed", false)), str(again))
	_check("重复拆除不重复退石料", InventoryManager.count_in("warehouse", "stone") == stone_after, str(InventoryManager.count_in("warehouse", "stone")))
	_check("重复拆除不重复退木板", InventoryManager.count_in("warehouse", "plank") == plank_after, str(InventoryManager.count_in("warehouse", "plank")))


func _test_unremovable() -> void:
	print("[T7] 不可拆设施")
	_reset_inventory()
	var placed := BuildingManager.place_facility("test_unremovable", Vector2i(57, 15))
	var iid := String(placed.get("instance_id", ""))
	var res := FacilityBuildService.demolish(iid, {"operation_id": "demolish-unremovable"})
	_check("不可拆返回失败", not bool(res.get("ok", false)))
	_check("错误码为 not_removable", String(res.get("error", "")) == "not_removable", String(res.get("error", "")))
	_check("不可拆实例仍在", BuildingManager.get_instance(iid) != null)
