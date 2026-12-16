extends Node
## KX-10 建造品质测试
## 覆盖：品质→耐久倍率表、订单记最差成色、完工写入建筑配置、耐久上限按成色提升、
##      未定级材料行为不变、老档已有上限不被覆盖。
## 运行：godot --headless --path <project> res://tests/test_build_quality.tscn

var passed := 0
var failed := 0
var lines: Array = []

const PID := "workshop_build"      # 施工项目：工坊，timber 18
const BID := "workshop"            # 建筑定义 id
const SHOP := "storage"            # 储藏室：timber 20 + stone 8

var stage: Node2D


func _ready() -> void:
	print("======== 沃野纪事 建造品质测试（KX-10）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	stage = Node2D.new()
	stage.name = "BuildQualityStage"
	add_child(stage)
	BuildingManager.container = stage
	_test_factor()
	_test_merge()
	_test_order_records_quality()
	_test_durability_applied()
	_test_unknown_unchanged()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 建造品质通过 %d / 失败 %d ========" % [passed, failed])
	BuildingManager.clear_all()
	stage.queue_free()
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 8 * 60
	TimeManager.world_minutes_total = 8 * 60
	EconomyManager.reset()
	EconomyManager.money = 8000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	ConstructionManager.reset()
	BuildingManager.deserialize({"placements": []})


# ---------------------------------------------------------------- B1 倍率表
func _test_factor() -> void:
	print("[B1] 品质→耐久倍率")
	_check("未定级 1.0", is_equal_approx(InventoryManager.quality_durability_factor("UNKNOWN"), 1.0))
	_check("普通 1.0", is_equal_approx(InventoryManager.quality_durability_factor("common"), 1.0))
	_check("优良 1.08", is_equal_approx(InventoryManager.quality_durability_factor("good"), 1.08),
		str(InventoryManager.quality_durability_factor("good")))
	_check("精致 1.15", is_equal_approx(InventoryManager.quality_durability_factor("fine"), 1.15))
	_check("卓越 1.25", is_equal_approx(InventoryManager.quality_durability_factor("prime"), 1.25))
	_check("完美 1.35", is_equal_approx(InventoryManager.quality_durability_factor("perfect"), 1.35))
	_check("倍率随档位单调不降",
		InventoryManager.quality_durability_factor("perfect") > InventoryManager.quality_durability_factor("prime")
		and InventoryManager.quality_durability_factor("prime") > InventoryManager.quality_durability_factor("fine"))


# ---------------------------------------------------------------- B2 木桶规则
func _test_merge() -> void:
	print("[B2] 多材料取最差")
	_check("首件直接采用", ConstructionManager._merge_worst_quality("", "fine") == "fine",
		ConstructionManager._merge_worst_quality("", "fine"))
	_check("好料遇到差料取差料",
		ConstructionManager._merge_worst_quality("perfect", "good") == "good",
		ConstructionManager._merge_worst_quality("perfect", "good"))
	_check("差料遇到好料仍取差料",
		ConstructionManager._merge_worst_quality("common", "perfect") == "common",
		ConstructionManager._merge_worst_quality("common", "perfect"))
	_check("未定级不压过已知成色",
		ConstructionManager._merge_worst_quality("fine", "UNKNOWN") == "fine",
		ConstructionManager._merge_worst_quality("fine", "UNKNOWN"))


# ---------------------------------------------------------------- B3 订单记成色
func _test_order_records_quality() -> void:
	print("[B3] 交料时记下成色")
	_fresh()
	InventoryManager.add_batch_to("bag", "timber", 20, 0, "test", "fine")
	var o: Dictionary = ConstructionManager.create_order(PID)
	_check("施工单已建", bool(o.get("ok", false)), str(o))
	var oid := String(ConstructionManager.active_order_of(PID).get("id", ""))
	_check("拿到订单号", oid != "", oid)
	var d: Dictionary = ConstructionManager.deliver(oid, "timber", 18)
	_check("交料成功", bool(d.get("ok", false)), str(d))
	var o2 := ConstructionManager.order(oid)
	_check("订单记下了精致成色", String(o2.get("build_quality", "")) == "fine",
		String(o2.get("build_quality", "")))
	_check("交够料后状态为 ready", String(o2.get("status", "")) == "ready", String(o2.get("status", "")))


# ---------------------------------------------------------------- B4 耐久生效
func _test_durability_applied() -> void:
	print("[B4] 建筑的耐久上限按成色提升")
	_fresh()
	# 走的就是完工时那条路：place_building 把 configuration 透传给实例
	var res: Dictionary = BuildingManager.place_building(BID, Vector2i(35, 18), {"configuration": {"build_quality": "perfect"}})
	_check("建筑落位成功", bool(res.get("ok", false)), str(res))
	var iid: String = String(FacilityDurability.building_instance_id(BID))
	_check("拿到建筑实例", iid != "", iid)
	var info: Dictionary = FacilityDurability.ensure(iid)
	var base_max := int(FacilityDurability._def_cfg(BID).get("max", 100))
	_check("耐久上限高于基础值", int(info.get("max", 0)) > base_max,
		"%d vs %d" % [int(info.get("max", 0)), base_max])
	_check("倍率按完美档 1.35 计算",
		int(info.get("max", 0)) == int(round(float(base_max) * 1.35)),
		"%d 期望 %d" % [int(info.get("max", 0)), int(round(float(base_max) * 1.35))])
	_check("当前耐久等于新上限", int(info.get("current", 0)) == int(info.get("max", 0)),
		"%d / %d" % [int(info.get("current", 0)), int(info.get("max", 0))])
	var inst := BuildingManager.get_instance(iid)
	_check("建筑上留了成色记录",
		String(inst.configuration.get("build_quality", "")) == "perfect",
		str(inst.configuration))
	# 老档（已有 durability_max）不该被重算覆盖
	inst.configuration["durability_max"] = 90
	inst.configuration["durability"] = 90
	inst.configuration.erase("build_quality")
	var info2: Dictionary = FacilityDurability.ensure(iid)
	_check("已有上限的老档不被覆盖", int(info2.get("max", 0)) == 90, str(info2.get("max", 0)))


# ---------------------------------------------------------------- B5 未定级不变
func _test_unknown_unchanged() -> void:
	print("[B5] 未定级材料行为与旧版一致")
	_fresh()
	InventoryManager.add_item("timber", 20)      # add_item 不带品质 → UNKNOWN
	ConstructionManager.create_order(PID)
	var oid := String(ConstructionManager.active_order_of(PID).get("id", ""))
	ConstructionManager.deliver(oid, "timber", 18)
	var q := String(ConstructionManager.order(oid).get("build_quality", ""))
	_check("未定级材料不在订单上留下成色", q == "" or q == "UNKNOWN", q)
	var res: Dictionary = BuildingManager.place_building(BID, Vector2i(35, 18), {})
	_check("无成色时建筑照常落位", bool(res.get("ok", false)), str(res))
	var iid: String = String(FacilityDurability.building_instance_id(BID))
	var info: Dictionary = FacilityDurability.ensure(iid)
	var base_max := int(FacilityDurability._def_cfg(BID).get("max", 100))
	_check("未定级时耐久仍是基础值", int(info.get("max", 0)) == base_max,
		"%d vs %d" % [int(info.get("max", 0)), base_max])
