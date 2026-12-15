extends Node
## D6 室内生活状态测试：外观（衣柜）/ 壁炉明暗 / 环境光 / 家具摆放 / 存档 v3 与 2→3 迁移
## 运行：godot --headless --path <project> res://tests/test_room_state.tscn

var passed := 0
var failed := 0
var lines: Array = []
var outfit_signals: Array = []
var room_signals: Array = []


func _ready() -> void:
	print("======== 沃野纪事 室内生活状态测试（D6）=======")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	RoomStateManager.outfit_changed.connect(func(id: String) -> void: outfit_signals.append(id))
	RoomStateManager.room_state_changed.connect(func(id: String) -> void: room_signals.append(id))
	_fresh()
	_test_defaults()
	_test_outfits()
	_test_fireplace()
	_test_ambient()
	_test_furniture_place()
	_test_furniture_block()
	_test_furniture_remove()
	_test_inventory_def()
	_test_serialize()
	_test_bad_data()
	_test_migration()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 室内状态通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.total_minutes = 6 * 60
	TimeManager.world_minutes_total = 6 * 60
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	EconomyManager.reset()
	RoomStateManager.reset_new_game()
	outfit_signals.clear()
	room_signals.clear()


## 在 house 里找第一块可摆放的格子
func _first_free_cell(room_id: String = "house") -> Vector2i:
	for y in range(2, 10):
		for x in range(1, 19):
			var cell := Vector2i(x, y)
			if not RoomStateManager.furniture_at(room_id, cell).is_empty():
				continue
			if bool(InteractionRouter.can_place_furniture(room_id, cell).get("ok", false)):
				return cell
	return Vector2i(-1, -1)


# ---------------------------------------------------------------- R1
func _test_defaults() -> void:
	print("[R1] 新游戏默认状态")
	_check("默认穿粗布工装", RoomStateManager.current_outfit_id() == "work_clothes",
		RoomStateManager.current_outfit_id())
	_check("默认工装不染色", RoomStateManager.outfit_tint() == Color(1, 1, 1))
	_check("新游戏房间状态为空", RoomStateManager.serialize().get("rooms", {}).is_empty())
	_check("农舍有壁炉", RoomStateManager.has_fireplace("house"))
	_check("仓库没有壁炉", not RoomStateManager.has_fireplace("warehouse"))
	_check("默认炉子熄着", not RoomStateManager.is_fireplace_lit("house"))


# ---------------------------------------------------------------- R2
func _test_outfits() -> void:
	print("[R2] 衣柜换装")
	# 外观解锁记在账号档案里，跨套件共享：test_wardrobe 会解锁工匠/庆典两套，
	# 跑完再跑这里就会变成五套循环。先清回"只解锁基础三套"，测试不依赖执行顺序。
	PlayerProfileStore.data["cosmetics"] = []
	PlayerProfileStore.dirty = true
	outfit_signals.clear()
	var first := RoomStateManager.cycle_outfit()
	_check("换到过冬厚外套", RoomStateManager.current_outfit_id() == "winter_coat",
		RoomStateManager.current_outfit_id())
	_check("换装返回文案带描述", String(first.get("message", "")).contains("樟木"),
		String(first.get("message", "")))
	_check("换装信号发出 1 次", outfit_signals.size() == 1 and String(outfit_signals[0]) == "winter_coat",
		str(outfit_signals))
	_check("外套染色不是纯白", RoomStateManager.outfit_tint() != Color(1, 1, 1))
	RoomStateManager.cycle_outfit()
	_check("第二套是旧背心", RoomStateManager.current_outfit_id() == "old_vest")
	RoomStateManager.cycle_outfit()
	_check("第三套转回工装（三套循环）", RoomStateManager.current_outfit_id() == "work_clothes")
	_check("非法序号被拒绝", not RoomStateManager.set_outfit(9))
	_check("拒绝后仍是工装", RoomStateManager.current_outfit_id() == "work_clothes")
	_check("按序号设置有效", RoomStateManager.set_outfit(1) and RoomStateManager.current_outfit_id() == "winter_coat")
	RoomStateManager.set_outfit(0)


# ---------------------------------------------------------------- R3
func _test_fireplace() -> void:
	print("[R3] 壁炉开关")
	outfit_signals.clear()
	room_signals.clear()
	var bad := RoomStateManager.set_fireplace("warehouse", true)
	_check("仓库点不着壁炉", not bool(bad.get("ok", true)) and not RoomStateManager.is_fireplace_lit("warehouse"))
	var on := RoomStateManager.toggle_fireplace("house")
	_check("农舍点炉成功", bool(on.get("ok", false)) and RoomStateManager.is_fireplace_lit("house"))
	_check("点炉发出房间信号", room_signals.size() == 1 and String(room_signals[0]) == "house", str(room_signals))
	var again := RoomStateManager.set_fireplace("house", true)
	_check("重复点炉是幂等的", bool(again.get("ok", false)) and room_signals.size() == 1)
	var off := RoomStateManager.toggle_fireplace("house")
	_check("压灭炉火", bool(off.get("ok", false)) and not RoomStateManager.is_fireplace_lit("house"))
	_check("压灭发出房间信号", room_signals.size() == 2, str(room_signals))


# ---------------------------------------------------------------- R4
func _test_ambient() -> void:
	print("[R4] 室内环境光")
	TimeManager.total_minutes = 12 * 60
	var noon := RoomStateManager.ambient("house")
	TimeManager.total_minutes = 22 * 60
	var night := RoomStateManager.ambient("house")
	_check("夜里比正午暗", night.r < noon.r - 0.2, "%.2f vs %.2f" % [night.r, noon.r])
	_check("夜里偏冷（蓝分量高于红）", night.b > night.r, "b=%.2f r=%.2f" % [night.b, night.r])
	var lit := RoomStateManager.set_fireplace("house", true)
	_check("点炉成功（环境光前置）", bool(lit.get("ok", false)))
	var warm := RoomStateManager.ambient("house")
	_check("点炉后变亮", warm.r > night.r, "%.2f vs %.2f" % [warm.r, night.r])
	_check("点炉后色温偏暖（蓝红比下降）", warm.b / warm.r < night.b / night.r,
		"%.3f → %.3f" % [night.b / night.r, warm.b / warm.r])
	RoomStateManager.set_fireplace("house", false)
	TimeManager.total_minutes = 18 * 60 + 30
	var dusk := RoomStateManager.ambient("house")
	_check("黄昏比深夜亮", dusk.r > night.r, "%.2f vs %.2f" % [dusk.r, night.r])
	_check("环境光始终不透明", is_equal_approx(dusk.a, 1.0))
	TimeManager.total_minutes = 6 * 60


# ---------------------------------------------------------------- R5
func _test_furniture_place() -> void:
	print("[R5] 家具摆放")
	var cell := _first_free_cell()
	_check("找到可摆放的格子", cell.x >= 0, str(cell))
	InventoryManager.add_item("furniture_stool", 1)
	var r := RoomStateManager.place_furniture("house", cell, "furniture_stool")
	_check("木凳摆放成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("房间状态记下木凳", RoomStateManager.furniture_in("house").size() == 1)
	_check("按坐标查得到木凳", String(RoomStateManager.furniture_at("house", cell).get("item", "")) == "furniture_stool")
	_check("背包里的木凳已扣掉", InventoryManager.get_count("furniture_stool") == 0)
	var aid := RoomStateManager.action_id_for("house", cell)
	_check("家具行动 ID 带前缀", aid.begins_with(RoomStateManager.ACTION_PREFIX), aid)
	_check("家具行动 ID 可识别", RoomStateManager.is_furniture_action(aid))
	var p := RoomStateManager.parse_furniture_action(aid)
	_check("行动 ID 能解析回房间与格子",
		String(p.get("room", "")) == "house" and Vector2i(p.get("cell", Vector2i(-9, -9))) == cell, str(p))
	_check("非家具行动 ID 不被误判", not RoomStateManager.is_furniture_action("house_wardrobe"))
	_check("解析非家具行动 ID 返回空", RoomStateManager.parse_furniture_action("house_wardrobe").is_empty())
	_check("没摆过的格子查不到", RoomStateManager.furniture_at("house", Vector2i(1, 2)).is_empty())
	_check("摆放后的行动 ID 能通过路由校验", bool(InteractionRouter.validate(aid).get("ok", false)))


# ---------------------------------------------------------------- R6
func _test_furniture_block() -> void:
	print("[R6] 摆放保护")
	var occ: Dictionary = RoomStateManager.furniture_in("house")[0]
	var occ_c: Array = occ.get("cell", [0, 0])
	var cell := Vector2i(int(occ_c[0]), int(occ_c[1]))
	InventoryManager.add_item("furniture_lamp", 1)
	var dup := RoomStateManager.place_furniture("house", cell, "furniture_lamp")
	_check("同一格不能摆第二件", not bool(dup.get("ok", true)), String(dup.get("message", "")))
	_check("失败不扣背包", InventoryManager.get_count("furniture_lamp") == 1, str(InventoryManager.get_count("furniture_lamp")))
	var not_furniture := RoomStateManager.place_furniture("house", _first_free_cell(), "crop_corn")
	_check("非家具物品不能摆", not bool(not_furniture.get("ok", true)))
	var door := Vector2i(9, 10)
	var at_door := RoomStateManager.place_furniture("house", door, "furniture_lamp")
	_check("门口格不能摆", not bool(at_door.get("ok", true)), String(at_door.get("message", "")))
	var out := RoomStateManager.place_furniture("house", Vector2i(99, 99), "furniture_lamp")
	_check("越界格不能摆", not bool(out.get("ok", true)))
	InventoryManager.remove_item("furniture_lamp", 1)
	var no_item := RoomStateManager.place_furniture("house", _first_free_cell(), "furniture_lamp")
	_check("没库存就摆不了", not bool(no_item.get("ok", true)))
	_check("背包为空时提示缺货", String(no_item.get("message", "")).contains("没有") or String(no_item.get("message", "")).contains("背包"),
		String(no_item.get("message", "")))
	# 摆到房间按钮的自动找格子路径
	InventoryManager.add_item("furniture_lamp", 1)
	var near := RoomStateManager.place_near_player("house", "furniture_lamp")
	_check("自动找空格摆放成功", bool(near.get("ok", false)), String(near.get("message", "")))
	_check("自动摆放也记账", RoomStateManager.furniture_in("house").size() == 2,
		str(RoomStateManager.furniture_in("house").size()))


# ---------------------------------------------------------------- R7
func _test_furniture_remove() -> void:
	print("[R7] 搬走家具走交互路由")
	var cells := RoomStateManager.furniture_in("house")
	_check("屋里有 2 件家具", cells.size() == 2, str(cells))
	var f: Dictionary = cells[0]
	var c: Array = f.get("cell", [0, 0])
	var aid := RoomStateManager.action_id_for("house", Vector2i(int(c[0]), int(c[1])))
	var before := InventoryManager.get_count(String(f.get("item", "")))
	var r := InteractionRouter.request(aid)
	_check("请求家具行动成功", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("家具回到背包", InventoryManager.get_count(String(f.get("item", ""))) == before + 1)
	_check("房间状态少一件", RoomStateManager.furniture_in("house").size() == 1)
	_check("原地再请求失败（已经搬走）", not bool(InteractionRouter.request(aid).get("ok", true)))
	var direct := RoomStateManager.remove_furniture("house", Vector2i(int(c[0]), int(c[1])))
	_check("直接搬空格返回失败", not bool(direct.get("ok", true)))
	_check("非法行动 ID 搬不动", not bool(RoomStateManager.remove_furniture_action("furniture:house:abc").get("ok", true)))


# ---------------------------------------------------------------- R8
func _test_inventory_def() -> void:
	print("[R8] 家具物品定义")
	var def := InventoryManager.get_def("furniture_stool")
	_check("家具定义类型正确", String(def.get("type", "")) == "furniture", String(def.get("type", "")))
	_check("家具带售价", int(def.get("price", 0)) > 0, str(def.get("price", 0)))
	_check("家具带贴图名", String(def.get("sprite", "")) != "")
	var lamp := InventoryManager.get_def("furniture_lamp")
	_check("落地灯已入库", String(lamp.get("name", "")) == "落地灯", String(lamp.get("name", "")))
	_check("家具在包里可查询", InventoryManager.add_item("furniture_stool", 1) == 1)
	_check("家具计数正确", InventoryManager.get_count("furniture_stool") >= 1)


# ---------------------------------------------------------------- R9
func _test_serialize() -> void:
	print("[R9] 状态序列化往返")
	RoomStateManager.set_outfit(1)
	RoomStateManager.set_fireplace("house", true)
	var snap := RoomStateManager.serialize()
	var n_before := RoomStateManager.furniture_in("house").size()
	_check("快照带外观 ID", String(snap.get("outfit", "")) == "winter_coat", String(snap.get("outfit", "")))
	_check("快照带外观序号", int(snap.get("outfit_index", -1)) == 1)
	_check("快照带房间块", (snap.get("rooms", {}) as Dictionary).has("house"))
	_check("快照家具已落成数组",
		typeof((snap.get("rooms", {}) as Dictionary)["house"].get("furniture", null)) == TYPE_ARRAY)
	RoomStateManager.reset_new_game()
	_check("重置后回到工装", RoomStateManager.current_outfit_id() == "work_clothes")
	_check("重置后炉子熄了", not RoomStateManager.is_fireplace_lit("house"))
	RoomStateManager.deserialize(snap)
	_check("读回外套", RoomStateManager.current_outfit_id() == "winter_coat")
	_check("读回炉火", RoomStateManager.is_fireplace_lit("house"))
	_check("读回家具数量", RoomStateManager.furniture_in("house").size() == n_before,
		"%d vs %d" % [RoomStateManager.furniture_in("house").size(), n_before])
	var c: Array = (RoomStateManager.furniture_in("house")[0] as Dictionary).get("cell", [0, 0])
	var cell := Vector2i(int(c[0]), int(c[1]))
	_check("读回家具坐标", String(RoomStateManager.furniture_at("house", cell).get("item", "")) != "")


# ---------------------------------------------------------------- R10
func _test_bad_data() -> void:
	print("[R10] 脏存档安全兜底")
	RoomStateManager.deserialize({})
	_check("空块回到工装", RoomStateManager.current_outfit_id() == "work_clothes")
	_check("空块没有房间状态", RoomStateManager.serialize().get("rooms", {}).is_empty())
	RoomStateManager.deserialize({"outfit": "not_an_outfit", "rooms": {"house": {}}})
	_check("未知外观回落工装", RoomStateManager.current_outfit_id() == "work_clothes")
	_check("缺字段房间补默认", not RoomStateManager.is_fireplace_lit("house"))
	# D22：外观表扩到 5 条（后两条是声望套装，要账号解锁）。越界序号夹到末位后
	# 若那套没解锁，读档会回退工装——这里验的是"夹住 + 不可用就回落"。
	RoomStateManager.deserialize({"outfit_index": 99})
	_check("越界序号夹住并回落到可穿的外观", RoomStateManager.current_outfit_id() == "work_clothes",
		RoomStateManager.current_outfit_id())
	RoomStateManager.deserialize({"rooms": {"house": {"fireplace": false, "furniture": [{"item": "", "cell": ["x", "y"]}]}}})
	_check("坏家具条目被丢弃", RoomStateManager.furniture_in("house").is_empty(),
		str(RoomStateManager.furniture_in("house")))
	_check("存档版本是当前版本", SaveManager.SAVE_VERSION >= 4)


# ---------------------------------------------------------------- R11
func _test_migration() -> void:
	print("[R11] v2 → v3 迁移")
	var v2 := {"version": 2, "calendar": {}, "economy": {}, "inventory": {}, "soil": {}, "buildings": {}}
	var v3: Dictionary = SaveManager._migrate_2_to_3(v2)
	_check("迁移后版本号 3", int(v3.get("version", 0)) == 3)
	_check("迁移补出 room_state 块", (v3.get("room_state", {}) as Dictionary).has("rooms"))
	_check("迁移默认穿工装", String((v3.get("room_state", {}) as Dictionary).get("outfit", "")) == "work_clothes")
	var again: Dictionary = SaveManager._migrate_2_to_3(v3)
	_check("重复迁移不会覆盖已有块",
		String((again.get("room_state", {}) as Dictionary).get("outfit", "")) == "work_clothes")
	var custom := {"version": 2, "room_state": {"outfit": "old_vest", "outfit_index": 2, "rooms": {}}}
	var kept: Dictionary = SaveManager._migrate_2_to_3(custom)
	_check("已有块原样保留",
		String((kept.get("room_state", {}) as Dictionary).get("outfit", "")) == "old_vest")
	_check("必需键不含 room_state（老档缺块也能读）", not SaveManager.REQUIRED_KEYS.has("room_state"))
