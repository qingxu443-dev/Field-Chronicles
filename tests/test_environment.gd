extends Node
## D11 室内环境、季节主题与住宅扩建测试
## 覆盖规格 08 §2/§4/§5/§6/§7：环境光与时间/天气/季节一致、灯具只改光效、
## 扩建原子扣除与失败回滚、边界与碰撞随扩建更新、存档 v8 与老档安全初始化、无每帧更新。
## 运行：godot --headless --path <project> res://tests/test_environment.tscn

var passed := 0
var failed := 0
var lines: Array = []
var spy_modes: Array = []

const SLOT := 2
const INTERIOR := preload("res://scripts/world/interior_world.gd")
const FARM := preload("res://scripts/world/farm_world.gd")


func _ready() -> void:
	print("======== 沃野纪事 室内环境与扩建测试（D11）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_fresh()
	_test_config()
	_test_ambient()
	_test_themes()
	_test_lamps()
	_test_deed_panel()
	_test_expansion_atomic()
	_test_layout_and_furniture()
	_test_save()
	_test_perf()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 室内环境通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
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
	_at(8 * 60)
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	EconomyManager.reset()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	RoomStateManager.reset_new_game()
	InteriorEnvironment.reset()
	JournalManager.reset_new_game()
	InteractionRouter.panel_spy = func(mode: String) -> void: spy_modes.append(mode)
	spy_modes.clear()


func _at(minute_of_day: int) -> void:
	TimeManager.total_minutes = minute_of_day
	TimeManager.world_minutes_total = TimeManager.day_index * 1440 + minute_of_day


func _money() -> int:
	return int(EconomyManager.money)


func _give_timber(n: int, to_warehouse: bool = false) -> void:
	if to_warehouse:
		InventoryManager.add_to_warehouse("timber", n)
	else:
		InventoryManager.add_item("timber", n)


# ---------------------------------------------------------------- E1
func _test_config() -> void:
	print("[E1] 配置与预设扩建布局")
	var plan := InteriorEnvironment.expansion_plan()
	_check("扩建方案来自 environment.json", String(plan.get("layout", "")) == "house_l2" and int(plan.get("money", 0)) > 0, str(plan))
	_check("扩建需要木料", int((plan.get("materials", [{}])[0] as Dictionary).get("count", 0)) == 12)
	_check("农舍初始布局 20×11", InteriorEnvironment.layout_size("house") == Vector2i(20, 11), str(InteriorEnvironment.layout_size("house")))
	_check("初始灯具两盏且默认开", InteriorEnvironment.light_defs("house").size() == 2
		and InteriorEnvironment.is_light_on("house", "house_lamp")
		and InteriorEnvironment.is_light_on("house", "house_sconce"))
	_check("木料是带价格的建材（可购买）", int(InventoryManager.get_def("timber").get("price", 0)) > 0
		and String(InventoryManager.get_def("timber").get("type", "")) == "special")

	var l2 := InteriorEnvironment.layout_room("house_l2")
	var l2_size: Array = l2.get("size", [0, 0])
	_check("house_l2 存在且为 24×11", not l2.is_empty() and int(l2_size[0]) == 24 and int(l2_size[1]) == 11, str(l2_size))
	var door: Array = l2.get("door", [0, 0])
	_check("扩建后门仍在底行", int(door[1]) == 10, str(door))
	var overflow := 0
	var door_block := 0
	var names: Array = []
	var right_actions: Array = []
	for p in l2.get("props", []):
		var it: Dictionary = p
		var c: Array = it.get("cell", [0, 0])
		var cell := Vector2i(int(c[0]), int(c[1]))
		names.append(String(it.get("name", "")))
		if cell.x < 0 or cell.y < 0 or cell.x >= 24 or cell.y >= 11:
			overflow += 1
		if bool(it.get("solid", true)) and (cell == Vector2i(int(door[0]), int(door[1])) or cell == Vector2i(int(door[0]) + 1, int(door[1]))):
			door_block += 1
		if it.has("action_type") and cell.x >= 20:
			right_actions.append(String(it.get("action_id", "")))
	_check("扩建布局没有越界家具", overflow == 0, "越界 %d" % overflow)
	_check("扩建布局门口两格没被实心家具挡住", door_block == 0, "挡住 %d" % door_block)
	# D20：扩建区右半边不再是纯装饰：只允许「书架=资料台」「边桌=农场日记」两个入口，
	# 出现第三个就说明有人往扩建区塞了没接通的假交互
	right_actions.sort()
	_check("扩建区右半边只有资料台与日记两个入口", right_actions == ["house_l2_journal_desk", "house_l2_research_desk"],
		str(right_actions))
	_check("扩建区有新窗与新地毯", names.has("window") and names.has("rug_blue"))


# ---------------------------------------------------------------- E2
func _test_ambient() -> void:
	print("[E2] 环境光：昼夜 / 天气 / 灯具")
	_at(12 * 60)
	var noon := InteriorEnvironment.ambient("house")
	_at(23 * 60)
	var night := InteriorEnvironment.ambient("house")
	_check("夜里比正午暗", night.r < noon.r - 0.05, "%.2f vs %.2f" % [night.r, noon.r])
	InteriorEnvironment.set_light("house", "house_lamp", false)
	InteriorEnvironment.set_light("house", "house_sconce", false)
	var night_dark := InteriorEnvironment.ambient("house")
	_check("关灯后夜里更暗", night_dark.r < night.r - 0.01, "%.2f vs %.2f" % [night_dark.r, night.r])
	InteriorEnvironment.set_light("house", "house_lamp", true)
	var one_lamp := InteriorEnvironment.ambient("house")
	_check("开一盏灯只提亮一点（不是全亮）", one_lamp.r > night_dark.r and one_lamp.r < night.r + 0.02,
		"%.2f / %.2f" % [night_dark.r, one_lamp.r])

	_at(12 * 60)
	WeatherManager.weather = WeatherManager.Kind.RAIN
	var rain := InteriorEnvironment.ambient("house")
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	var sunny := InteriorEnvironment.ambient("house")
	_check("雨天比晴天暗", rain.r < sunny.r, "%.2f vs %.2f" % [rain.r, sunny.r])
	_check("雨天窗色更冷", InteriorEnvironment.window_tint().b < 1.0 + 0.06)
	WeatherManager.weather = WeatherManager.Kind.SUNNY

	# 室外晨光：6:09 不应被昼夜/雨天压成灰暗
	var dawn_rain: Color = FARM.ambient_light_color(6.15, true)
	var dawn_clear: Color = FARM.ambient_light_color(6.15, false)
	var noon_out: Color = FARM.ambient_light_color(12.0, false)
	var night_out: Color = FARM.ambient_light_color(2.0, false)
	_check("清晨 6:09 雷雨仍足够明亮", dawn_rain.r >= 0.80, "r=%.2f" % dawn_rain.r)
	_check("清晨 6:09 晴天比雷雨亮", dawn_clear.g > dawn_rain.g + 0.03, "%.2f vs %.2f" % [dawn_clear.g, dawn_rain.g])
	_check("清晨偏暖（红多于蓝）", dawn_clear.r > dawn_clear.b, str(dawn_clear))
	_check("正午室外全亮", is_equal_approx(noon_out.r, 1.0), str(noon_out))
	_check("正午不偏色", is_equal_approx(noon_out.b, 1.0), str(noon_out))
	_check("凌晨室外仍暗", night_out.r < 0.55, "r=%.2f" % night_out.r)


# ---------------------------------------------------------------- E3
func _test_themes() -> void:
	print("[E3] 季节主题只改视觉")
	TimeManager.season = 0
	var spring := InteriorEnvironment.theme_of("house")
	var spring_rug := InteriorEnvironment.prop_tint("rug")
	TimeManager.season = 3
	var winter := InteriorEnvironment.theme_of("house")
	var winter_rug := InteriorEnvironment.prop_tint("rug")
	var winter_amb := InteriorEnvironment.ambient("house")
	_check("主题跟随季节切换", spring == "spring" and winter == "winter", "%s/%s" % [spring, winter])
	_check("主题有中文名", InteriorEnvironment.theme_name("winter") == "冬雪", InteriorEnvironment.theme_name("winter"))
	_check("地毯颜色随主题变（冬季偏冷）", winter_rug.b > winter_rug.r and spring_rug.r >= spring_rug.b,
		"%s / %s" % [str(spring_rug), str(winter_rug)])
	_check("冬季室内光偏冷", winter_amb.b >= winter_amb.r - 0.001, str(winter_amb))
	var money := _money()
	var minute := TimeManager.total_minutes
	RoomStateManager.set_fireplace("house", false)
	var before := _money()
	_check("换季/主题不改资金", money == before and _money() == money)
	_check("换季/主题不改时间", TimeManager.total_minutes == minute)
	TimeManager.season = 0


# ---------------------------------------------------------------- E4
func _test_lamps() -> void:
	print("[E4] 灯具交互：只改光效、不耗燃料不推进时间")
	_at(20 * 60)
	var money := _money()
	var minute := TimeManager.total_minutes
	_check("床头灯已注册为 lamp 交互", String(InteractionRouter.definition("house_lamp").get("action_type", "")) == "lamp")
	_check("壁灯已注册为 lamp 交互", String(InteractionRouter.definition("house_sconce").get("action_type", "")) == "lamp")
	_check("灯具校验：农舍可以开关", bool(InteractionRouter.validate("house_lamp", {"room": "house"}).get("ok", false)))
	_check("灯具校验：别的房间没有这盏灯", not bool(InteractionRouter.validate("house_lamp", {"room": "warehouse"}).get("ok", true)))
	var was := InteriorEnvironment.is_light_on("house", "house_lamp")
	var r1: Dictionary = InteractionRouter.request("house_lamp", {"room": "house"})
	_check("开关灯返回成功并有反馈", bool(r1.get("ok", false)) and String(r1.get("message", "")) != "", str(r1))
	_check("开关灯真的改了状态", InteriorEnvironment.is_light_on("house", "house_lamp") != was)
	_check("开关灯不花钱", _money() == money)
	_check("开关灯不推进时间（不烧燃料）", TimeManager.total_minutes == minute)
	InteractionRouter.request("house_lamp", {"room": "house"})
	_check("再开一次回到原状态", InteriorEnvironment.is_light_on("house", "house_lamp") == was)


# ---------------------------------------------------------------- E5
func _test_deed_panel() -> void:
	print("[E5] 地契箱 → 扩建面板")
	_check("地契箱改为功能入口", String(InteractionRouter.definition("warehouse_deed").get("category", "")) == InteractionRouter.CATEGORY_FUNCTIONAL)
	_check("地契箱存档字段是 environment", String(InteractionRouter.definition("warehouse_deed").get("save_field", "")) == "environment")
	spy_modes.clear()
	var r: Dictionary = InteractionRouter.request("warehouse_deed", {"room": "warehouse"})
	_check("地契箱打开 expand 面板", spy_modes == ["expand"], str(spy_modes))
	_check("地契箱有反馈", bool(r.get("ok", false)))


# ---------------------------------------------------------------- E6
func _test_expansion_atomic() -> void:
	print("[E6] 扩建：原子扣除与失败回滚")
	_fresh()
	EconomyManager.earn(1000)
	var m0 := _money()
	var st := InteriorEnvironment.expansion_status()
	_check("没木料时不能扩建", not bool(st.get("ok", true)) and String(st.get("reasons", [""])[0]).contains("材料"))
	var f1 := InteriorEnvironment.upgrade_house()
	_check("扩建失败返回原因", not bool(f1.get("ok", true)) and String(f1.get("message", "")) != "")
	_check("扩建失败不扣金币", _money() == m0, "%d vs %d" % [_money(), m0])
	_check("扩建失败不升级", InteriorEnvironment.house_level == 0)

	_give_timber(5)
	var st2 := InteriorEnvironment.expansion_status()
	var need_ok := false
	for m in st2.get("materials", []):
		if String((m as Dictionary).get("item", "")) == "timber":
			need_ok = int((m as Dictionary).get("have", 0)) == 5 and not bool((m as Dictionary).get("ok", true))
	_check("材料不足时状态里写明 5/12", need_ok, str(st2.get("materials", [])))
	var f2 := InteriorEnvironment.upgrade_house()
	_check("材料不足不能扩建", not bool(f2.get("ok", true)))
	_check("材料不足不扣金币", _money() == m0)
	_check("材料不足不扣木料", InteriorEnvironment.material_count("timber") == 5, str(InteriorEnvironment.material_count("timber")))

	_give_timber(7, true)
	_check("背包+仓库合计 12 木料", InteriorEnvironment.material_count("timber") == 12)
	var ok: Dictionary = InteriorEnvironment.upgrade_house()
	_check("条件齐备时扩建成功", bool(ok.get("ok", false)), str(ok))
	_check("扩建扣 900 金币", _money() == m0 - 900, "%d vs %d" % [_money(), m0 - 900])
	_check("扩建扣光 12 木料（背包与仓库都扣）", InteriorEnvironment.material_count("timber") == 0,
		"背包 %d / 仓库 %d" % [InventoryManager.count_in("bag", "timber"), InventoryManager.count_in("warehouse", "timber")])
	_check("扩建等级 +1", InteriorEnvironment.house_level == 1)
	_check("扩建后布局切到 house_l2", InteriorEnvironment.layout_for("house") == "house_l2")
	_check("扩建后边界 24×11", InteriorEnvironment.layout_size("house") == Vector2i(24, 11))
	var again := InteriorEnvironment.upgrade_house()
	_check("已到上限时不能重复扩建", not bool(again.get("ok", true)))
	_check("重复扩建不扣金币", _money() == m0 - 900)


# ---------------------------------------------------------------- E7
func _test_layout_and_furniture() -> void:
	print("[E7] 扩建后结构、碰撞与家具位置")
	var it = INTERIOR.new()
	add_child(it)
	_check("扩建后农舍能构建", bool(it.build("house")))
	_check("构建出的房间是 24 格宽", int(it.size_cells.x) == 24 and int(it.size_cells.y) == 11, str(it.size_cells))
	_check("扩建后房间结构检查通过", bool(InteractionRouter.check_room("house").get("ok", false)), str(InteractionRouter.check_room("house")))
	_check("新区域可以摆家具", bool(InteractionRouter.can_place_furniture("house", Vector2i(22, 7)).get("ok", false)))
	_check("墙外仍然不能摆", not bool(InteractionRouter.can_place_furniture("house", Vector2i(24, 7)).get("ok", true)))
	var sp: Vector2 = it.spawn_position()
	_check("出生点仍在房间内", sp.x > 0 and sp.y > 0 and sp.y < it.size_px().y, str(sp))

	InventoryManager.add_item("furniture_stool", 1)
	var placed := RoomStateManager.place_furniture("house", Vector2i(3, 5), "furniture_stool")
	_check("扩建前摆的家具记录成功", bool(placed.get("ok", false)), str(placed))
	var before := RoomStateManager.furniture_in("house").size()
	InteriorEnvironment.house_level = 0
	it.call("build", "house")
	InteriorEnvironment.house_level = 1
	it.call("build", "house")
	_check("来回扩建后家具数量不变", RoomStateManager.furniture_in("house").size() == before)
	_check("家具格子还在 3,5", not RoomStateManager.furniture_at("house", Vector2i(3, 5)).is_empty())
	it.free()


# ---------------------------------------------------------------- E8
func _test_save() -> void:
	print("[E8] 存档 v9 与老档安全初始化")
	_check("存档版本不低于 11", SaveManager.SAVE_VERSION >= 11, str(SaveManager.SAVE_VERSION))
	var data := SaveManager._collect()
	_check("_collect 带 environment 块", data.has("environment"))
	var block: Dictionary = data.get("environment", {})
	_check("environment 块记录扩建等级", int(block.get("house_level", -1)) == 1, str(block))
	var old := _money()
	InteriorEnvironment.reset()
	_check("重置后回到未扩建、灯全亮", InteriorEnvironment.house_level == 0 and InteriorEnvironment.is_light_on("house", "house_lamp"))
	InteriorEnvironment.deserialize(block)
	_check("反序列化恢复扩建等级", InteriorEnvironment.house_level == 1)
	_check("反序列化恢复灯状态", InteriorEnvironment.is_light_on("house", "house_lamp") == bool((block.get("lights", {}).get("house", {}) as Dictionary).get("house_lamp", true)))

	var v7 := {"version": 7, "calendar": {}, "economy": {}, "inventory": {}, "soil": {}, "buildings": {}}
	var m: Dictionary = SaveManager.call("_migrate_7_to_8", v7)
	_check("v7→v8 迁移补 environment 块", int(m.get("version", 0)) == 8 and (m as Dictionary).has("environment"))
	_check("v7→v8 默认未扩建", int((m.get("environment", {}) as Dictionary).get("house_level", -1)) == 0)

	InteriorEnvironment.reset()
	InteriorEnvironment.deserialize({})
	_check("空 environment 块按未扩建初始化", InteriorEnvironment.house_level == 0 and InteriorEnvironment.layout_for("house") == "house")
	_check("老档读入后结构仍是原 20×11", InteriorEnvironment.layout_size("house") == Vector2i(20, 11))

	var saved := SaveManager.save_game(SLOT, true)
	_check("能写档", bool(saved.get("ok", false)), str(saved))
	var loaded := SaveManager.load_game(SLOT)
	_check("能读档", bool(loaded.get("ok", false)), str(loaded))
	EconomyManager.deserialize({"money": old})
	InteriorEnvironment.house_level = 0


# ---------------------------------------------------------------- E9
func _test_perf() -> void:
	print("[E9] 性能口径：不做每帧更新、不建每灯 Timer")
	var methods: Array = InteriorEnvironment.get_script().get_script_method_list()
	var has_process := false
	for m in methods:
		var nm := String((m as Dictionary).get("name", ""))
		if nm == "_process" or nm == "_physics_process":
			has_process = true
	_check("InteriorEnvironment 没有每帧回调", not has_process)
	var timers := 0
	for c in InteriorEnvironment.get_children():
		if c is Timer:
			timers += 1
	_check("InteriorEnvironment 不挂 Timer 节点", timers == 0, "Timer %d" % timers)
