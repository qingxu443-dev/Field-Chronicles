extends Node
## P2 设施实例放置测试
## 覆盖：同类多实例、稳定 ID、按实例删除、旋转、空间索引、状态、存档往返、旧 placements 兼容。
## 运行：godot --headless --path <project> res://tests/test_facility_placement.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 设施实例放置测试（P2）========")
	_register_test_defs()
	_test_multi_instance()
	_test_rotation()
	_test_state_and_spatial()
	_test_save_roundtrip()
	_test_legacy_placements()
	_test_legacy_api()
	_test_max_instances()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 设施放置通过 %d / 失败 %d ========" % [passed, failed])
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
		"id": "test_silo",
		"name": "测试粮仓",
		"category": "test",
		"size": [2, 2],
		"rotation_policy": "free",
		"max_instances": 0,
		"ports": [{"port_id": "water_in", "resource_type": "water", "direction": "input", "local_anchor": [0, 1]}],
	}, true)
	FacilityRegistry.register_definition({
		"id": "test_turner",
		"name": "测试转台",
		"category": "test",
		"size": [3, 2],
		"rotation_policy": "free",
		"max_instances": 0,
	}, true)
	FacilityRegistry.register_definition({
		"id": "test_unique",
		"name": "测试唯一设施",
		"category": "test",
		"size": [2, 2],
		"rotation_policy": "none",
		"max_instances": 1,
	}, true)
	BuildingManager.reload_defs()


func _test_multi_instance() -> void:
	print("[P1] 同类多实例")
	BuildingManager.clear_all()
	var chk := BuildingManager.can_place_building("test_silo", Vector2i(52, 15))
	_check("东侧空地可放粮仓", bool(chk.get("ok", false)), String(chk.get("reason", "")))
	var a := BuildingManager.place_facility("test_silo", Vector2i(52, 15))
	var b := BuildingManager.place_facility("test_silo", Vector2i(57, 15))
	_check("第一台放置成功", bool(a.get("ok", false)), String(a.get("message", "")))
	_check("第二台同类放置成功", bool(b.get("ok", false)), String(b.get("message", "")))
	var ia := String(a.get("instance_id", ""))
	var ib := String(b.get("instance_id", ""))
	_check("两台实例 ID 不同", ia != "" and ib != "" and ia != ib, "%s / %s" % [ia, ib])
	_check("实例总数 2", BuildingManager.instances.size() == 2, str(BuildingManager.instances.size()))
	_check("空间索引记录 2 台", BuildingManager.spatial.size() == 2, str(BuildingManager.spatial.size()))
	_check("按格查询命中第一台", BuildingManager.instances_at(Vector2i(52, 15)).size() == 1)
	_check("兼容 placements 有两项", BuildingManager.placements.size() == 2)
	_check("兼容 placements 保留定义 id", String(BuildingManager.placements[0].get("id", "")) == "test_silo")
	_check("兼容 placements 带 instance_id", BuildingManager.placements[0].has("instance_id"))

	var removed := BuildingManager.remove_facility(ia)
	_check("按实例删除成功", removed)
	_check("只删除指定实例", BuildingManager.instances.size() == 1 and BuildingManager.get_instance(ib) != null)
	_check("删除后空间索引同步", BuildingManager.spatial.size() == 1 and BuildingManager.instances_at(Vector2i(52, 15)).is_empty())
	_check("删除不存在的实例返回 false", not BuildingManager.remove_facility("fi_missing"))


func _test_rotation() -> void:
	print("[P2] 旋转与占地")
	BuildingManager.clear_all()
	var res := BuildingManager.place_facility("test_turner", Vector2i(52, 15))
	_check("转台放置成功", bool(res.get("ok", false)), String(res.get("message", "")))
	var iid := String(res.get("instance_id", ""))
	var inst := BuildingManager.get_instance(iid)
	_check("初始朝向 0", inst.orientation == 0)
	_check("初始占地 3×2", inst.footprint(Vector2i(3, 2)) == Rect2i(52, 15, 3, 2))
	var rot := BuildingManager.rotate_facility(iid)
	_check("旋转成功", bool(rot.get("ok", false)), String(rot.get("message", "")))
	_check("旋转后朝向 1", inst.orientation == 1)
	_check("旋转后占地 2×3", inst.footprint(Vector2i(3, 2)) == Rect2i(52, 15, 2, 3))
	_check("旋转后空间索引更新", BuildingManager.spatial.footprint_of(iid) == Rect2i(52, 15, 2, 3))
	var back := BuildingManager.rotate_facility(iid, 3)
	_check("反向旋转回到 0", bool(back.get("ok", false)) and inst.orientation == 0)


func _test_state_and_spatial() -> void:
	print("[P3] 状态与区域查询")
	BuildingManager.clear_all()
	var a := BuildingManager.place_facility("test_silo", Vector2i(52, 15),
		0, {"state": FacilityInstance.STATE_STANDBY})
	var iid := String(a.get("instance_id", ""))
	_check("自定义初始状态", BuildingManager.get_instance(iid).state == FacilityInstance.STATE_STANDBY)
	_check("切换到 disabled", BuildingManager.set_instance_state(iid, FacilityInstance.STATE_DISABLED))
	_check("拒绝非法状态", not BuildingManager.set_instance_state(iid, "not_a_state"))
	var in_rect := BuildingManager.instances_in(Rect2i(51, 14, 5, 5))
	_check("区域查询命中设施", in_rect.size() == 1)
	var outside := BuildingManager.instances_in(Rect2i(0, 0, 4, 4))
	_check("区域外不命中", outside.is_empty())
	_check("区域查询去重", BuildingManager.instances_in(Rect2i(52, 15, 2, 2)).size() == 1)


func _test_save_roundtrip() -> void:
	print("[P4] 实例存档往返")
	BuildingManager.clear_all()
	var a := BuildingManager.place_facility("test_silo", Vector2i(52, 15))
	var b := BuildingManager.place_facility("test_turner", Vector2i(57, 15))
	var ia := String(a.get("instance_id", ""))
	var ib := String(b.get("instance_id", ""))
	BuildingManager.set_instance_state(ia, FacilityInstance.STATE_DISABLED)
	BuildingManager.rotate_facility(ib)
	var snap := BuildingManager.serialize()
	_check("存档 schema 为 2", int(snap.get("schema_version", 0)) == 2)
	_check("存档包含 instances", snap.get("instances", []) is Array)
	_check("存档同时保留 placements", snap.get("placements", []) is Array)

	BuildingManager.clear_all()
	BuildingManager.deserialize(snap)
	_check("读档恢复 2 台", BuildingManager.instances.size() == 2, str(BuildingManager.instances.size()))
	var ia2 := BuildingManager.get_instance(ia)
	var ib2 := BuildingManager.get_instance(ib)
	_check("实例 ID 稳定", ia2 != null and ib2 != null)
	_check("格子恢复", ia2 != null and ia2.cell == Vector2i(52, 15))
	_check("朝向恢复", ib2 != null and ib2.orientation == 1)
	_check("状态恢复", ia2 != null and ia2.state == FacilityInstance.STATE_DISABLED)
	_check("空间索引重建", BuildingManager.spatial.size() == 2)
	_check("新实例继续递增不复用", _next_id_after(ia, ib) != ia and _next_id_after(ia, ib) != ib)


func _next_id_after(ia: String, ib: String) -> String:
	var res := BuildingManager.place_facility("test_silo", Vector2i(57, 20))
	var iid := String(res.get("instance_id", ""))
	BuildingManager.remove_facility(iid)
	return iid


func _test_legacy_placements() -> void:
	print("[P5] 旧 placements 兼容")
	BuildingManager.deserialize({"placements": [{"id": "house", "cell": [3, 4]}]})
	_check("旧档可读", BuildingManager.instances.size() == 1, str(BuildingManager.instances.size()))
	var inst: FacilityInstance = BuildingManager.instances[0]
	_check("旧档定义 id 保留", inst.definition_id == "house")
	_check("旧档格子保留", inst.cell == Vector2i(3, 4))
	_check("旧档生成稳定 legacy ID", inst.instance_id.begins_with("legacy_house_3_4"), inst.instance_id)
	_check("旧档可查足迹", BuildingManager.footprint_of("house") == Rect2i(3, 4, 5, 4))


func _test_legacy_api() -> void:
	print("[P6] 旧 API 兼容")
	BuildingManager.clear_all()
	var res := BuildingManager.place_building("workshop", Vector2i(35, 18))
	_check("旧 placement API 仍可用", bool(res.get("ok", false)), String(res.get("message", "")))
	_check("旧 API 仍拒绝重复定义", not bool(BuildingManager.place_building("workshop", Vector2i(35, 18)).get("ok", true)))
	_check("旧 is_placed 仍可用", BuildingManager.is_placed("workshop"))
	_check("旧 remove_building 仍可用", BuildingManager.remove_building("workshop"))
	_check("旧 API 删除后未放置", not BuildingManager.is_placed("workshop"))
	BuildingManager.force_place("storage", Vector2i(40, 10))
	var before := BuildingManager.instances.size()
	BuildingManager.force_place("storage", Vector2i(40, 10))
	_check("force_place 保持单实例", BuildingManager.instances.size() == before)


func _test_max_instances() -> void:
	print("[P7] 实例上限")
	BuildingManager.clear_all()
	var first := BuildingManager.place_facility("test_unique", Vector2i(52, 15))
	_check("唯一设施第一台成功", bool(first.get("ok", false)), String(first.get("message", "")))
	var second := BuildingManager.place_facility("test_unique", Vector2i(57, 15))
	_check("超过 max_instances 被拒绝", not bool(second.get("ok", true)))
