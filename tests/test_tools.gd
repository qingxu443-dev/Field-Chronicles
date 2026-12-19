extends Node
## D18：工具耐久 / 水壶水量 / 快捷栏 / 存档迁移 / BGM 循环
## 运行：godot --headless --path <project> res://tests/test_tools.tscn

var passed := 0
var failed := 0


func _ready() -> void:
	print("======== 工具与快捷栏测试 ========")
	await get_tree().process_frame

	_registry()
	_durability()
	_repair()
	_water()
	_hotbar()
	_save()
	await _player_integration()
	_bgm()

	print("======== 工具与快捷栏通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _registry() -> void:
	print("[I-1] 工具注册表")
	_check("注册 5 件核心工具（含羊毛剪）", ToolStateService.order.size() == 5, str(ToolStateService.order))
	_check("锄头 ID 稳定", ToolStateService.tool_id_for_index(0) == "tool_hoe")
	_check("水壶 ID 稳定", ToolStateService.tool_id_for_index(1) == "tool_watering_can")
	_check("镰刀 ID 稳定", ToolStateService.tool_id_for_index(2) == "tool_sickle")
	_check("种子袋 ID 稳定", ToolStateService.tool_id_for_index(3) == "tool_seed_bag")
	_check("物品 ID 映射回工具 ID", ToolStateService.tool_id_for_item("watering_can") == "tool_watering_can")
	_check("水壶有耐久定义", ToolStateService.max_durability("tool_watering_can") == 100)
	_check("种子袋无耐久", ToolStateService.max_durability("tool_seed_bag") == 0)
	_check("未知工具被拒绝", not bool(ToolStateService.can_use("tool_nope").get("ok", true)))
	_check("工具索引越界返回空", ToolStateService.tool_id_for_index(9) == "")


func _durability() -> void:
	print("[I-2] 耐久")
	ToolStateService.reset_to_defaults()
	_check("新档锄头满耐久", ToolStateService.durability("tool_hoe") == 100)
	ToolStateService.apply_success("tool_hoe")
	_check("成功开垦扣 1 耐久", ToolStateService.durability("tool_hoe") == 99)
	for i in 99:
		ToolStateService.apply_success("tool_hoe")
	_check("耐久降到 0", ToolStateService.durability("tool_hoe") == 0)
	_check("耐久 0 进入损坏", ToolStateService.is_broken("tool_hoe"))
	var blocked := ToolStateService.can_use("tool_hoe")
	_check("损坏工具被拦截", not bool(blocked.get("ok", true)))
	_check("损坏 reason 为 TOOL_BROKEN", String(blocked.get("reason", "")) == "TOOL_BROKEN")
	ToolStateService.set_durability("tool_hoe", 150)
	_check("耐久不得超过上限", ToolStateService.durability("tool_hoe") == 100)
	ToolStateService.set_durability("tool_hoe", -5)
	_check("耐久不得为负", ToolStateService.durability("tool_hoe") == 0)
	_check("已损坏仍保留拥有与槽位", ToolStateService.index_for_tool("tool_hoe") == 0)
	_check("种子袋不扣耐久", int(ToolStateService.apply_success("tool_seed_bag").get("durability", -1)) == 0)


func _repair() -> void:
	print("[I-7] 维修")
	EconomyManager.money = 500
	ToolStateService.set_durability("tool_hoe", 60)
	var q := ToolStateService.repair_quote("tool_hoe")
	_check("维修有报价", bool(q.get("ok", false)))
	_check("维修报价按缺失耐久计价", int(q.get("cost", 0)) == 80, str(q))
	var r := ToolStateService.repair("tool_hoe")
	_check("维修成功", bool(r.get("ok", false)))
	_check("维修恢复满耐久", ToolStateService.durability("tool_hoe") == 100)
	_check("维修扣金币", EconomyManager.money == 420, str(EconomyManager.money))
	var q2 := ToolStateService.repair_quote("tool_hoe")
	_check("满耐久不重复报价", not bool(q2.get("ok", true)))
	EconomyManager.money = 10
	ToolStateService.set_durability("tool_hoe", 0)
	var r2 := ToolStateService.repair("tool_hoe")
	_check("金币不足维修失败", not bool(r2.get("ok", true)))
	_check("失败不扣钱", EconomyManager.money == 10)
	_check("失败不恢复耐久", ToolStateService.durability("tool_hoe") == 0)


func _water() -> void:
	print("[I-5] 水壶与水源")
	ToolStateService.reset_to_defaults()
	_check("新档水壶满水", ToolStateService.resource_current("tool_watering_can") == 20)
	var spent := ToolStateService.apply_success("tool_watering_can")
	_check("浇水扣 1 水", ToolStateService.resource_current("tool_watering_can") == 19)
	_check("浇水扣 1 耐久", ToolStateService.durability("tool_watering_can") == 99)
	_check("结算结构返回水量消耗", int((spent.get("resources", {}) as Dictionary).get("resource_water", 0)) == 1)
	ToolStateService.set_resource("tool_watering_can", "resource_water", 0)
	var r := ToolStateService.can_use("tool_watering_can")
	_check("无水不能浇", not bool(r.get("ok", true)))
	_check("无水 reason 为 INSUFFICIENT_RESOURCE", String(r.get("reason", "")) == "INSUFFICIENT_RESOURCE")
	var src := WaterSourceProvider.get_source("source_farm_well")
	_check("水源有稳定 source_id", not src.is_empty())
	var before_dur := ToolStateService.durability("tool_watering_can")
	var refill := WaterSourceProvider.refill("tool_watering_can", src)
	_check("水井一次补满", bool(refill.get("ok", false)) and ToolStateService.resource_current("tool_watering_can") == 20)
	_check("补水不修耐久", ToolStateService.durability("tool_watering_can") == before_dur)
	_check("满水不再补", String(WaterSourceProvider.refill("tool_watering_can", src).get("reason", "")) == "RESOURCE_ALREADY_FULL")
	var far := WaterSourceProvider.nearest_source(Vector2(2000, 2000))
	_check("远处找不到水源", far.is_empty())
	var near := WaterSourceProvider.nearest_source(WorldManager.cell_to_world(Vector2i(2, 9)))
	_check("水井旁能找到水源", not near.is_empty())
	ToolStateService.set_resource("tool_watering_can", "resource_water", 999)
	_check("水量不得超过容量", ToolStateService.resource_current("tool_watering_can") == 20)


func _hotbar() -> void:
	print("[I-3] 10 格自由物品栏")
	InventoryManager.bag.clear()
	for i in HotbarService.SLOT_COUNT:
		HotbarService.slots[i] = {}
	var crop_a := String(CropManager.order[0])
	var crop_b := String(CropManager.order[1]) if CropManager.order.size() > 1 else crop_a
	var seed_a := CropManager.get_seed_item(crop_a)
	var seed_b := CropManager.get_seed_item(crop_b)
	InventoryManager.add_item(seed_a, 5)
	InventoryManager.add_item(seed_b, 3)
	InventoryManager.add_item("timber", 2)
	HotbarService.ensure_default_layout()
	var tool_n := ToolStateService.order.size()
	_check("空栏铺满工具格", HotbarService.slot_kind(0) == "tool" and HotbarService.slot_kind(tool_n - 1) == "tool")
	_check("工具之后的格子是空的", HotbarService.slot(tool_n).is_empty() and HotbarService.slot(9).is_empty())
	var mv := HotbarService.move_from_bag(seed_a, 5)
	_check("种子能拖进物品栏", bool(mv.get("ok", false)), String(mv.get("text", "")))
	_check("拖进去是整堆", HotbarService.slot_count(5) == 5 and InventoryManager.bag_only_count(seed_a) == 0,
		"%d / %d" % [HotbarService.slot_count(4), InventoryManager.bag_only_count(seed_a)])
	_check("手上总量不变", InventoryManager.get_count(seed_a) == 5)
	InventoryManager.add_item(seed_a, 2)
	var merge := HotbarService.move_from_bag(seed_a, 5)
	_check("同种再拖进去会并堆", bool(merge.get("ok", false)) and HotbarService.slot_count(5) == 7,
		"%d" % HotbarService.slot_count(5))
	var tb := HotbarService.move_from_bag("timber", 6)
	_check("任意物品（木料）也能进物品栏", bool(tb.get("ok", false)), String(tb.get("text", "")))
	var back := HotbarService.take_back(6)
	_check("拖回背包成功", bool(back.get("ok", false)), String(back.get("text", "")))
	_check("拖回后格空了", HotbarService.slot(6).is_empty())
	_check("木料回到背包", InventoryManager.bag_only_count("timber") == 2)
	var swap := HotbarService.move_slot(5, 7)
	_check("格与格能互换", bool(swap.get("ok", false)) and HotbarService.slot_count(7) == 7)
	HotbarService.select_slot(7)
	_check("选中格记录得住", HotbarService.selected_slot == 7 and HotbarService.selected_id == seed_a)
	# 用掉一部分：扣的是物品栏里的堆
	InventoryManager.remove_item(seed_a, 2)
	_check("消耗先扣物品栏", HotbarService.slot_count(7) == 5 and InventoryManager.bag_only_count(seed_a) == 0,
		"%d" % HotbarService.slot_count(6))
	var empty_ret := HotbarService.take_back(0)
	_check("工具不能拖回背包", String(empty_ret.get("reason", "")) == "TOOL_FIXED")
	HotbarService.move_from_bag(seed_b, 8)
	var data := HotbarService.serialize()
	var before := HotbarService.slots.duplicate(true)
	HotbarService.deserialize({})
	HotbarService.deserialize(data)
	_check("物品栏存档往返一致", str(HotbarService.slots) == str(before))
	var entries := HotbarService.entries()
	_check("固定 10 格", entries.size() == 10, str(entries.size()))
	_check("第一格是工具", String(entries[0]["kind"]) == "tool")
	# v1.60.0：分堆 / 锁格 / 整理
	InventoryManager.add_item(seed_b, 4)
	var half := HotbarService.split_from_bag(seed_b, 9)
	_check("拿一半进物品栏", bool(half.get("ok", false)) and HotbarService.slot_count(9) == 2,
		"%d" % HotbarService.slot_count(9))
	_check("背包还剩一半", InventoryManager.bag_only_count(seed_b) == 2, str(InventoryManager.bag_only_count(seed_b)))
	var one := HotbarService.split_one_from_bag(seed_b, HotbarService.first_empty())
	_check("拿 1 个进物品栏", bool(one.get("ok", false)))
	var half_back := HotbarService.split_to_bag(9)
	_check("拿一半回背包", bool(half_back.get("ok", false)) and InventoryManager.bag_only_count(seed_b) == 2,
		str(InventoryManager.bag_only_count(seed_b)))
	HotbarService.toggle_lock(0)
	_check("锁格生效", HotbarService.is_locked(0))
	_check("锁住的格拖不走", String(HotbarService.take_back(0).get("reason", "")) == "SLOT_LOCKED")
	_check("锁住的格塞不进", String(HotbarService.move_from_bag(seed_a, 0).get("reason", "")) == "SLOT_LOCKED")
	HotbarService.sort_slots()
	_check("整理后工具仍在最前", HotbarService.slot_kind(0) == "tool" and HotbarService.is_locked(0))
	HotbarService.toggle_lock(0)
	var snap_lock := HotbarService.serialize()
	_check("锁格写进存档", (snap_lock.get("locked", []) as Array).size() == 10)


func _save() -> void:
	print("[I-9] 存档迁移")
	ToolStateService.set_durability("tool_sickle", 42)
	ToolStateService.set_resource("tool_watering_can", "resource_water", 7)
	var snap := ToolStateService.serialize()
	ToolStateService.reset_to_defaults()
	ToolStateService.deserialize(snap)
	_check("工具状态往返保留耐久", ToolStateService.durability("tool_sickle") == 42)
	_check("工具状态往返保留水量", ToolStateService.resource_current("tool_watering_can") == 7)
	var v10 := SaveManager._collect()
	v10["version"] = 10
	v10.erase("tool_states")
	v10.erase("hotbar")
	var migrated := SaveManager.migrate(v10)
	_check("旧档迁移到当前版本", int(migrated.get("version", 0)) == SaveManager.SAVE_VERSION, str(migrated.get("version", 0)))
	_check("迁移补出工具状态块", migrated.has("tool_states"))
	_check("迁移补出快捷栏块", migrated.has("hotbar"))
	var again := SaveManager.migrate(migrated)
	_check("迁移幂等", int(again.get("version", 0)) == SaveManager.SAVE_VERSION and again.get("tool_states", null) != null)
	ToolStateService.deserialize({})
	_check("缺工具状态按满耐久初始化", ToolStateService.durability("tool_hoe") == 100)
	ToolStateService.deserialize({"states": {"tool_hoe": {"durability_current": 999}}})
	_check("读档越界耐久被裁剪", ToolStateService.durability("tool_hoe") == 100)
	ToolStateService.deserialize({"states": {"tool_hoe": {"durability_current": -3}}})
	_check("读档负耐久被裁剪为 0", ToolStateService.durability("tool_hoe") == 0)
	ToolStateService.deserialize({"states": {"tool_unknown": {"durability_current": 5}}})
	_check("未知工具不会映射到现有工具", ToolStateService.durability("tool_hoe") == 100)


## 真实玩家链路：只有成功动作才扣耐久/水量，失败动作零消耗
func _player_integration() -> void:
	print("[I-4] 玩家动作结算")
	var main = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	var player = main.get("player")
	_check("主场景生成玩家", player != null)
	if player == null:
		return
	ToolStateService.reset_to_defaults()
	var cell := Vector2i(12, 14)
	if SoilManager.get_cell(cell) != null:
		SoilManager.get_cell(cell).tilled = false
	player.call("set_tool", 0)
	player.call("_tool_hoe", cell)
	_check("真实开垦扣耐久", ToolStateService.durability("tool_hoe") == 99, str(ToolStateService.durability("tool_hoe")))
	player.call("_tool_hoe", cell)
	_check("重复开垦不扣耐久", ToolStateService.durability("tool_hoe") == 99)
	player.call("_tool_hoe", Vector2i(0, 0))
	_check("非农田不扣耐久", ToolStateService.durability("tool_hoe") == 99)
	player.call("set_tool", 1)
	player.call("_tool_water", cell)
	_check("真实浇水扣水", ToolStateService.resource_current("tool_watering_can") == 19)
	_check("真实浇水扣耐久", ToolStateService.durability("tool_watering_can") == 99)
	player.call("_tool_water", Vector2i(0, 0))
	_check("无效目标不扣水", ToolStateService.resource_current("tool_watering_can") == 19)
	_check("无效目标不扣耐久", ToolStateService.durability("tool_watering_can") == 99)
	ToolStateService.set_resource("tool_watering_can", "resource_water", 0)
	player.call("_tool_water", cell)
	_check("没水时不扣耐久", ToolStateService.durability("tool_watering_can") == 99)
	_check("没水时不出现负水量", ToolStateService.resource_current("tool_watering_can") == 0)
	# 镰刀：成熟作物成功收获扣 1；未成熟不扣
	var c2 := Vector2i(13, 14)
	SoilManager.till(c2)
	SoilManager.set_crop(c2, "wheat", TimeManager.day_index)
	var obj := SoilManager.get_cell(c2)
	obj.growth = 0.3
	player.call("set_tool", 2)
	player.call("_tool_sickle", c2)
	_check("未成熟不扣耐久", ToolStateService.durability("tool_sickle") == 100)
	obj.growth = 1.0
	player.call("_tool_sickle", c2)
	_check("成功收获扣耐久", ToolStateService.durability("tool_sickle") == 99)
	_test_touch_aim(player)
	main.queue_free()
	await get_tree().process_frame


## 触屏没有鼠标指针：点哪格就该结算哪格，不能永远结算"角色面前那格"
func _test_touch_aim(player: Node) -> void:
	print("[I-5] 触屏点按瞄准")
	var old_touch: bool = GameManager.touch_mode
	GameManager.touch_mode = true
	var origin := WorldManager.world_to_cell(player.global_position)
	var right := origin + Vector2i(1, 0)
	var up := origin + Vector2i(0, -1)
	player.call("_set_aim", right)
	_check("点右边一格 → 结算右边一格", player.call("_target_cell") == right, str(player.call("_target_cell")))
	player.call("_set_aim", up)
	_check("点上面一格 → 结算上面一格", player.call("_target_cell") == up, str(player.call("_target_cell")))
	_check("瞄准时角色转向该格", int(player.get("facing")) == 3, str(player.get("facing")))
	player.set("_aim_valid", false)
	var got = player.call("_target_cell")
	var want := up
	_check("没有瞄准时回到朝向格", int(got.x) == want.x and int(got.y) == want.y, "want=%s got=%s" % [want, got])
	GameManager.touch_mode = old_touch


func _bgm() -> void:
	print("[音频] BGM 循环")
	var all: Dictionary = AudioManager.call("load_manifest")
	var music: Dictionary = all.get("music.farm", {})
	_check("清单里有农场 BGM", not music.is_empty())
	if music.is_empty():
		return
	_check("BGM 资源存在", ResourceLoader.exists(String(music.get("path", ""))), String(music.get("path", "")))
	var s: AudioStream = AudioManager.call("_stream_of", music)
	_check("BGM 流加载成功", s != null)
	if s != null:
		_check("BGM 流开启循环", bool(s.get("loop")) == true, str(s.get("loop")))
	var amb: Dictionary = all.get("amb.spring_day", {})
	if not amb.is_empty() and ResourceLoader.exists(String(amb.get("path", ""))):
		var a: AudioStream = AudioManager.call("_stream_of", amb)
		_check("环境音流开启循环", a != null and bool(a.get("loop")) == true)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		print("  [PASS] ", name)
	else:
		failed += 1
		print("  [FAIL] ", name, " ", extra)
