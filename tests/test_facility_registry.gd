extends Node
## P2 设施注册表测试
## 覆盖：定义加载/注册校验、默认字段、占地旋转、端口旋转、实例序列化。
## 运行：godot --headless --path <project> res://tests/test_facility_registry.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 设施注册表测试（P2）========")
	_test_loaded_definitions()
	_test_register_validation()
	_test_rotation_math()
	_test_instance_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 设施注册表通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _custom_definition() -> Dictionary:
	return {
		"id": "test_silo",
		"name": "测试粮仓",
		"category": "test",
		"size": [3, 2],
		"rotation_policy": "free",
		"max_instances": 0,
		"ports": [
			{
				"port_id": "water_in",
				"resource_type": "water",
				"direction": "input",
				"local_anchor": [0, 1],
				"facing": 2,
			},
		],
		"capabilities": ["can_store_resource"],
	}


func _test_loaded_definitions() -> void:
	print("[R1] 已加载定义")
	FacilityRegistry.ensure_loaded()
	_check("至少加载 6 个建筑定义", FacilityRegistry.ids().size() >= 6,
		str(FacilityRegistry.ids().size()))
	_check("农舍定义存在", FacilityRegistry.has("house"))
	var house := FacilityRegistry.definition("house")
	_check("农舍归一化占地", Vector2i(int(house["footprint"][0]), int(house["footprint"][1])) == Vector2i(5, 4),
		str(house.get("footprint", [])))
	_check("农舍有稳定定义版本", int(house.get("definition_version", 0)) >= 1)
	_check("农舍默认存档策略为 instance", String(house.get("save_policy", "")) == "instance")
	_check("未知道具返回空定义", FacilityRegistry.definition("not_a_facility").is_empty())


func _test_register_validation() -> void:
	print("[R2] 定义注册校验")
	var res := FacilityRegistry.register_definition(_custom_definition(), true)
	_check("自定义设施注册成功", bool(res.get("ok", false)), String(res.get("message", "")))
	_check("自定义设施可查询", FacilityRegistry.has("test_silo"))
	var def := FacilityRegistry.definition("test_silo")
	_check("端口被归一化", (def.get("ports", []) as Array).size() == 1)
	_check("自定义设施允许无限实例", FacilityRegistry.max_instances("test_silo") == 0)
	_check("自定义设施可旋转", FacilityRegistry.can_rotate("test_silo"))
	_check("capabilities 不丢", (def.get("capabilities", []) as Array).has("can_store_resource"))

	var dup := FacilityRegistry.register_definition(_custom_definition(), false)
	_check("重复定义默认拒绝", not bool(dup.get("ok", true)))

	var bad := _custom_definition()
	bad["id"] = "test_bad_port"
	bad["ports"] = [{"port_id": "p", "resource_type": "water", "direction": "sideways"}]
	var bad_res := FacilityRegistry.register_definition(bad, true)
	_check("非法端口方向拒绝注册", not bool(bad_res.get("ok", true)))

	var bad_anchor := _custom_definition()
	bad_anchor["id"] = "test_bad_anchor"
	bad_anchor["ports"] = [{"port_id": "p", "local_anchor": [9, 9]}]
	_check("端口锚点越界拒绝注册", not bool(FacilityRegistry.register_definition(bad_anchor, true).get("ok", true)))

	var no_id := _custom_definition()
	no_id["id"] = ""
	_check("缺少 id 拒绝注册", not bool(FacilityRegistry.register_definition(no_id, true).get("ok", true)))


func _test_rotation_math() -> void:
	print("[R3] 占地与端口旋转")
	var size := Vector2i(3, 2)
	_check("0 度尺寸不变", FacilityInstance.rotated_size(size, 0) == Vector2i(3, 2))
	_check("90 度交换宽高", FacilityInstance.rotated_size(size, 1) == Vector2i(2, 3))
	_check("180 度尺寸不变", FacilityInstance.rotated_size(size, 2) == Vector2i(3, 2))
	_check("270 度交换宽高", FacilityInstance.rotated_size(size, 3) == Vector2i(2, 3))
	_check("负角度归一化", FacilityInstance.normalize_orientation(-1) == 3)

	var anchor := Vector2i(0, 1)
	_check("0 度锚点", FacilityInstance.rotate_local_anchor(anchor, size, 0) == Vector2i(0, 1))
	_check("90 度锚点", FacilityInstance.rotate_local_anchor(anchor, size, 1) == Vector2i(0, 0))
	_check("180 度锚点", FacilityInstance.rotate_local_anchor(anchor, size, 2) == Vector2i(2, 0))
	_check("270 度锚点", FacilityInstance.rotate_local_anchor(anchor, size, 3) == Vector2i(1, 2))

	var inst := FacilityInstance.new()
	inst.setup("fi_test", "test_silo", Vector2i(52, 15), 1, FacilityInstance.STATE_STANDBY)
	var def := FacilityRegistry.definition("test_silo")
	_check("实例占地随旋转", inst.footprint(Vector2i(3, 2)) == Rect2i(52, 15, 2, 3),
		str(inst.footprint(Vector2i(3, 2))))
	var ports := inst.port_cells(def)
	_check("端口旋转到世界格", ports.size() == 1 and ports[0]["cell"] == Vector2i(52, 15),
		str(ports))
	_check("交互点随旋转占地移动", inst.interaction_cell(Vector2i(3, 2)) == Vector2i(53, 17),
		str(inst.interaction_cell(Vector2i(3, 2))))


func _test_instance_roundtrip() -> void:
	print("[R4] 实例序列化")
	var inst := FacilityInstance.new()
	inst.setup("fi_round", "test_silo", Vector2i(52, 15), 3, FacilityInstance.STATE_DISABLED)
	inst.configuration = {"label": "北仓"}
	inst.created_world_minutes = 1234
	inst.last_changed_world_minutes = 1300
	var back := FacilityInstance.from_dict(inst.to_dict())
	_check("实例 ID 往返", back.instance_id == "fi_round")
	_check("定义 ID 往返", back.definition_id == "test_silo")
	_check("格子往返", back.cell == Vector2i(52, 15))
	_check("朝向往返", back.orientation == 3)
	_check("状态往返", back.state == FacilityInstance.STATE_DISABLED)
	_check("配置往返", String(back.configuration.get("label", "")) == "北仓")
	_check("时间字段往返", back.created_world_minutes == 1234 and back.last_changed_world_minutes == 1300)
	var legacy := inst.to_legacy_dict()
	_check("兼容投影保留 id/cell", String(legacy.get("id", "")) == "test_silo" and legacy.has("cell"))
