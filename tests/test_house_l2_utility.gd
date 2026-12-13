extends Node
## 东厢（house_l2）实用化测试
## 规格：《08｜室内环境、季节与住宅扩建规格》§10.2「既有空间功能补完」
##   东厢书桌 = 住宅规划/施工订单入口；书架 = 资料整理台（研究）；
##   整理柜 = 真实容器（不是装饰贴图）。
## 运行：godot --headless --path <project> res://tests/test_house_l2_utility.tscn

var passed := 0
var failed := 0
var lines: Array = []
var spy_modes: Array = []


func _ready() -> void:
	print("======== 沃野纪事 东厢实用化测试 ========")
	TimeManager.running = false
	InteractionRouter.panel_spy = func(mode: String) -> void:
		spy_modes.append(mode)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_test_props()
	_test_router()
	_test_panels()
	_test_container()
	_test_no_feature_loss()
	_test_save()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 东厢实用化通过 %d / 失败 %d ========" % [passed, failed])
	InteractionRouter.panel_spy = Callable()
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _props() -> Array:
	var f := FileAccess.open("res://data/interiors_l2.json", FileAccess.READ)
	var data: Dictionary = JSON.parse_string(f.get_as_text())
	return (data["house_l2"] as Dictionary).get("props", [])


func _prop(name: String, cell: Vector2i) -> Dictionary:
	for raw in _props():
		var p: Dictionary = raw
		var c: Array = p.get("cell", [0, 0])
		if String(p.get("name", "")) == name and Vector2i(int(c[0]), int(c[1])) == cell:
			return p
	return {}


# ---------------------------------------------------------------- H1 布局配置
func _test_props() -> void:
	print("[H1] 东厢家具的交互定义")
	var desk := _prop("table_wood", Vector2i(11, 4))
	_check("主书桌存在", not desk.is_empty())
	_check("书桌改为住宅规划入口", String(desk.get("action_type", "")) == "house_plan", str(desk.get("action_type", "")))
	_check("书桌有提示文案", String(desk.get("prompt", "")) != "")

	var side := _prop("table_wood", Vector2i(20, 4))
	_check("农场日记仍可翻开（移到边桌）", String(side.get("action_type", "")) == "journal", str(side.get("action_type", "")))

	var shelf := _prop("bookshelf", Vector2i(22, 2))
	_check("书架成为资料整理台", String(shelf.get("action_type", "")) == "research_desk", str(shelf.get("action_type", "")))

	var cab := _prop("dresser", Vector2i(5, 2))
	_check("整理柜已摆进东厢", not cab.is_empty())
	_check("整理柜是容器交互", String(cab.get("action_type", "")) == "container")
	_check("整理柜指向真实容器 id", String(cab.get("action_id", "")) == "cabinet_storage")

	var known := 0
	for raw in _props():
		if (raw as Dictionary).has("action_id"):
			known += 1
	_check("东厢仍有 12 个交互点（未删减旧入口）", known >= 12, str(known))


# ---------------------------------------------------------------- H2 路由登记
func _test_router() -> void:
	print("[H2] 交互路由登记")
	InteractionRouter.reload()
	_check("住宅规划目标已登记", InteractionRouter.has("house_l2_plan_desk"))
	_check("研究台目标已登记", InteractionRouter.has("house_l2_research_desk"))
	_check("整理柜目标已登记", InteractionRouter.has("cabinet_storage"))
	_check("没有重复交互 id", InteractionRouter.duplicate_ids().is_empty(), str(InteractionRouter.duplicate_ids()))

	var plan := InteractionRouter.definition("house_l2_plan_desk")
	_check("住宅规划属于功能类", String(plan.get("category", "")) == "functional", str(plan.get("category", "")))
	_check("住宅规划类型已知", bool(plan.get("known_type", false)))
	var cab := InteractionRouter.definition("cabinet_storage")
	_check("整理柜映射到 house_cabinet", String(cab.get("container", "")) == "house_cabinet", str(cab.get("container", "")))

	var l2 := InteractionRouter.for_room("house_l2")
	_check("东厢房间可查询交互", l2.size() >= 3, str(l2.size()))
	_check("主屋的床没有被重复登记到东厢", not InteractionRouter.has("house_l2_bed"))


# ---------------------------------------------------------------- H3 面板跳转
func _test_panels() -> void:
	print("[H3] 打开的面板")
	spy_modes.clear()
	var r1: Dictionary = InteractionRouter.request("house_l2_plan_desk", {"room": "house_l2"})
	_check("铺开住宅图纸成功", bool(r1.get("ok", false)), String(r1.get("message", "")))
	_check("住宅图纸打开扩建面板", spy_modes.has("expand"), str(spy_modes))

	spy_modes.clear()
	var r2: Dictionary = InteractionRouter.request("house_l2_research_desk", {"room": "house_l2"})
	_check("整理资料成功", bool(r2.get("ok", false)), String(r2.get("message", "")))
	_check("资料台打开研究面板", spy_modes.has("research"), str(spy_modes))

	spy_modes.clear()
	var r3: Dictionary = InteractionRouter.request("cabinet_storage", {"room": "house_l2"})
	_check("打开整理柜成功", bool(r3.get("ok", false)), String(r3.get("message", "")))
	_check("打开的是 house_cabinet 容器", spy_modes.has("container:house_cabinet"), str(spy_modes))


# ---------------------------------------------------------------- H4 容器守恒
func _test_container() -> void:
	print("[H4] 整理柜是真实容器")
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	_check("容器已注册", InventoryManager.has_container("house_cabinet"))
	_check("容器对玩法开放", InventoryManager.is_container_open("house_cabinet"))
	var def := InventoryManager.container_def("house_cabinet")
	_check("整理柜 12 格", int(def.get("slots", 0)) == 12, str(def.get("slots", 0)))
	_check("整理柜名字正确", String(def.get("name", "")) == "整理柜", String(def.get("name", "")))
	var allow: Array = def.get("allow", [])
	_check("整理柜可放材料与种子", allow.has("special") and allow.has("seed"), str(allow))

	InventoryManager.add_item("timber", 20)
	var moved := InventoryManager.transfer("bag", "house_cabinet", "timber", 8)
	_check("放进去 8 件", moved == 8, str(moved))
	_check("背包剩 12 件", InventoryManager.count_in("bag", "timber") == 12, str(InventoryManager.count_in("bag", "timber")))
	_check("柜里 8 件", InventoryManager.count_in("house_cabinet", "timber") == 8, str(InventoryManager.count_in("house_cabinet", "timber")))
	_check("总数守恒 20 件", InventoryManager.count_in("bag", "timber") + InventoryManager.count_in("house_cabinet", "timber") == 20)
	var back := InventoryManager.transfer("house_cabinet", "bag", "timber", 8)
	_check("能全部取回", back == 8 and InventoryManager.count_in("house_cabinet", "timber") == 0, str(back))
	_check("取回后背包 20 件", InventoryManager.count_in("bag", "timber") == 20)

	_check("不允许的物品类型进不去", not InventoryManager.can_add_to("house_cabinet", "furniture_stool", 1))


# ---------------------------------------------------------------- H5 旧入口不丢
func _test_no_feature_loss() -> void:
	print("[H5] 旧入口仍在")
	for aid in ["house_bed", "house_wardrobe", "house_fireplace", "house_bookshelf", "house_piano",
			"house_pantry", "house_fridge", "house_kitchen_counter", "house_kitchen_stove", "house_cat", "house_dog"]:
		_check("东厢入口 %s 仍在" % aid, InteractionRouter.has(aid))


# ---------------------------------------------------------------- H6 存档
func _test_save() -> void:
	print("[H6] 整理柜内容随存档走")
	InventoryManager.deserialize({"bag": {"timber": 5}, "warehouse": {}})
	InventoryManager.deserialize_containers({"house_cabinet": {"items": {"timber": 7}}})
	_check("读档后柜里有 7 件", InventoryManager.count_in("house_cabinet", "timber") == 7)
	var block := InventoryManager.serialize_containers()
	_check("序列化包含整理柜", (block as Dictionary).has("house_cabinet"))
	InventoryManager.deserialize_containers({"house_cabinet": {"items": {}}})
	InventoryManager.deserialize_containers(block)
	_check("再读档恢复 7 件", InventoryManager.count_in("house_cabinet", "timber") == 7)
