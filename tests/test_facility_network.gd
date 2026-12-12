extends Node
## P3 端口与增量网络测试
## 覆盖：相邻管道连通、断开/重连、旋转、孤立端口、网络 ID 稳定性、非全图重建的可观察边界。
## 运行：godot --headless --path <project> res://tests/test_facility_network.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 设施端口与网络测试（P3）========")
	_register_test_defs()
	_test_pipe_chain()
	_test_split_and_merge()
	_test_rotation_updates_ports()
	_test_isolated_port()
	_test_components_snapshot()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 设施网络通过 %d / 失败 %d ========" % [passed, failed])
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
		"id": "test_pipe",
		"name": "测试管道",
		"category": "test",
		"size": [1, 1],
		"rotation_policy": "free",
		"max_instances": 0,
		"placement_rules": {"allow_adjacent": true},
		"ports": [
			{"port_id": "left", "resource_type": "water", "direction": "bidirectional", "local_anchor": [0, 0], "facing": 3},
			{"port_id": "right", "resource_type": "water", "direction": "bidirectional", "local_anchor": [0, 0], "facing": 1},
		],
	}, true)
	FacilityRegistry.register_definition({
		"id": "test_bend",
		"name": "测试弯管",
		"category": "test",
		"size": [2, 1],
		"rotation_policy": "free",
		"max_instances": 0,
		"placement_rules": {"allow_adjacent": true},
		"ports": [
			{"port_id": "out", "resource_type": "water", "direction": "bidirectional", "local_anchor": [1, 0], "facing": 1},
		],
	}, true)
	FacilityRegistry.register_definition({
		"id": "test_water_source",
		"name": "测试水源",
		"category": "test",
		"size": [2, 2],
		"rotation_policy": "free",
		"max_instances": 0,
		"placement_rules": {"allow_adjacent": true},
		"ports": [
			{"port_id": "out", "resource_type": "water", "direction": "output", "local_anchor": [1, 1], "facing": 1},
		],
	}, true)
	BuildingManager.reload_defs()


func _clear() -> void:
	BuildingManager.clear_all()
	FacilityNetwork.clear()


func _test_pipe_chain() -> void:
	print("[P1] 相邻管道连通")
	_clear()
	var a := BuildingManager.place_facility("test_pipe", Vector2i(52, 15))
	var b := BuildingManager.place_facility("test_pipe", Vector2i(53, 15))
	_check("第一段管道放置", bool(a.get("ok", false)), String(a.get("message", "")))
	_check("第二段管道放置", bool(b.get("ok", false)), String(b.get("message", "")))
	var ia := String(a.get("instance_id", ""))
	var ib := String(b.get("instance_id", ""))
	var na := FacilityNetwork.network_id("water", ia)
	var nb := FacilityNetwork.network_id("water", ib)
	_check("相邻管道在同一网络", na != "" and na == nb, "%s / %s" % [na, nb])
	_check("网络分量数为 1", FacilityNetwork.components("water").size() == 1, str(FacilityNetwork.components("water").size()))
	_check("共享边只登记一次", FacilityNetwork.edge_count("water") == 3, str(FacilityNetwork.edge_count("water")))
	_check("端口总数为 4", FacilityNetwork.port_count("water") == 4, str(FacilityNetwork.port_count("water")))


func _test_split_and_merge() -> void:
	print("[P2] 拆除断开与重新接上")
	_clear()
	var a := BuildingManager.place_facility("test_pipe", Vector2i(52, 15))
	var b := BuildingManager.place_facility("test_pipe", Vector2i(53, 15))
	var c := BuildingManager.place_facility("test_pipe", Vector2i(54, 15))
	var ia := String(a.get("instance_id", ""))
	var ib := String(b.get("instance_id", ""))
	var ic := String(c.get("instance_id", ""))
	var before := FacilityNetwork.network_id("water", ia)
	_check("三段管道同网", before != "" and before == FacilityNetwork.network_id("water", ic))
	BuildingManager.remove_facility(ib)
	_check("拆除中间段后网络分量拆分", FacilityNetwork.components("water").size() == 2, str(FacilityNetwork.components("water").size()))
	_check("左段网络仍有效", FacilityNetwork.network_id("water", ia) != "")
	_check("右段网络仍有效", FacilityNetwork.network_id("water", ic) != "")
	_check("被拆段不再有网络 ID", FacilityNetwork.network_id("water", ib) == "")
	var d := BuildingManager.place_facility("test_pipe", Vector2i(53, 15))
	var id := String(d.get("instance_id", ""))
	_check("补回中间段后重新合并", FacilityNetwork.components("water").size() == 1, str(FacilityNetwork.components("water").size()))
	_check("重新合并后三段同网", FacilityNetwork.network_id("water", ia) == FacilityNetwork.network_id("water", id) and FacilityNetwork.network_id("water", ia) == FacilityNetwork.network_id("water", ic))


func _test_rotation_updates_ports() -> void:
	print("[P3] 旋转后端口连通性更新")
	_clear()
	var a := BuildingManager.place_facility("test_bend", Vector2i(52, 15))
	var b := BuildingManager.place_facility("test_pipe", Vector2i(54, 15))
	var ia := String(a.get("instance_id", ""))
	var ib := String(b.get("instance_id", ""))
	_check("旋转前同网", FacilityNetwork.network_id("water", ia) == FacilityNetwork.network_id("water", ib), "%s / %s" % [FacilityNetwork.network_id("water", ia), FacilityNetwork.network_id("water", ib)])
	var rot := BuildingManager.rotate_facility(ia, 1)
	_check("旋转成功", bool(rot.get("ok", false)), String(rot.get("message", "")))
	_check("旋转 90 度后与右侧管道断开", FacilityNetwork.network_id("water", ia) != FacilityNetwork.network_id("water", ib), "%s / %s" % [FacilityNetwork.network_id("water", ia), FacilityNetwork.network_id("water", ib)])
	var back := BuildingManager.rotate_facility(ia, 3)
	_check("转回后重新连通", bool(back.get("ok", false)) and FacilityNetwork.network_id("water", ia) == FacilityNetwork.network_id("water", ib), "%s / %s" % [FacilityNetwork.network_id("water", ia), FacilityNetwork.network_id("water", ib)])


func _test_isolated_port() -> void:
	print("[P4] 孤立端口不崩溃")
	_clear()
	var a := BuildingManager.place_facility("test_pipe", Vector2i(57, 15))
	var ia := String(a.get("instance_id", ""))
	_check("孤立管道有独立网络", FacilityNetwork.network_id("water", ia) != "")
	var comps := FacilityNetwork.components("water")
	_check("孤立网络只有一个成员", (comps.values()[0] as Array).size() == 1)
	var source := BuildingManager.place_facility("test_water_source", Vector2i(59, 15))
	_check("只有输出端的水源可放置", bool(source.get("ok", false)), String(source.get("message", "")))


func _test_components_snapshot() -> void:
	print("[P5] 分量快照与查询")
	_clear()
	var a := BuildingManager.place_facility("test_pipe", Vector2i(52, 15))
	var b := BuildingManager.place_facility("test_pipe", Vector2i(53, 15))
	var ia := String(a.get("instance_id", ""))
	var ib := String(b.get("instance_id", ""))
	var comps := FacilityNetwork.components("water")
	var nid := FacilityNetwork.network_id("water", ia)
	_check("快照包含网络 ID", comps.has(nid))
	_check("快照成员完整", comps.has(nid) and (comps[nid] as Array).size() == 2, str(comps.get(nid, [])))
	var ports := FacilityNetwork.ports_of(ia)
	_check("按实例查端口", ports.size() == 2, str(ports.size()))
	_check("端口带世界格", ports.size() == 2 and (ports[0] as FacilityPort).cell == Vector2i(52, 15))
