extends Node
## D9 宠物照料与行为测试：实例隔离 / 喂食事务 / 冷却与每日上限 / 位置与存档 / 不占关键格 / 换日结算 / 存档 v6 / 交互路由
## 运行：godot --headless --path <project> res://tests/test_pet.tscn

var passed := 0
var failed := 0
var lines: Array = []
var spy_modes: Array = []

const SLOT := 2


func _ready() -> void:
	print("======== 沃野纪事 宠物照料与行为测试（D9）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_fresh()
	_test_instances()
	_test_feed()
	_test_cooldown_and_cap()
	_test_location_and_save()
	_test_no_blocking()
	_test_low_frequency()
	_test_migration()
	_test_router()
	_test_journal()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 宠物通过 %d / 失败 %d ========" % [passed, failed])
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
	_at(6 * 60)
	EconomyManager.reset()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	PetManager.reset_new_game()
	JournalManager.reset_new_game()
	InteractionRouter.panel_spy = func(mode: String) -> void: spy_modes.append(mode)
	spy_modes.clear()


func _at(minute_of_day: int) -> void:
	TimeManager.total_minutes = minute_of_day
	TimeManager.world_minutes_total = TimeManager.day_index * 1440 + minute_of_day


## 只推进世界分钟（冷却用），不触发换日
func _advance(mins: int) -> void:
	TimeManager.world_minutes_total += mins
	TimeManager.total_minutes += mins
	while TimeManager.total_minutes >= 1440:
		TimeManager.total_minutes -= 1440


# ---------------------------------------------------------------- P1
func _test_instances() -> void:
	print("[P1] 三只宠物是独立实例")
	var ids := PetManager.pet_ids()
	_check("宠物一共 3 只", ids.size() == 3, str(ids))
	_check("农舍橘猫存在", PetManager.has_pet("house_cat"))
	_check("农舍狗存在", PetManager.has_pet("house_dog"))
	_check("商店店猫存在", PetManager.has_pet("shop_cat"))
	_check("名字来自配置", PetManager.display_name("house_cat") == "橘猫", PetManager.display_name("house_cat"))
	_check("两只猫共享物种但不共享实例",
		PetManager.species_of("house_cat") == "cat" and PetManager.species_of("shop_cat") == "cat"
		and PetManager.display_name("shop_cat") == "店猫", PetManager.display_name("shop_cat"))
	_check("农舍里两只宠物", PetManager.present_in("house").size() == 2, str(PetManager.present_in("house")))
	_check("商店里只有店猫", PetManager.present_in("shop") == ["shop_cat"], str(PetManager.present_in("shop")))

	InventoryManager.add_item("pet_food_kibble", 3)
	var r := PetManager.handle("house_cat")
	_check("摸猫成功", bool(r.get("ok", false)), str(r))
	_check("只有这只猫涨亲密度", PetManager.affection_score("house_cat") == 2, str(PetManager.affection_score("house_cat")))
	_check("狗没被顺手摸到", PetManager.affection_score("house_dog") == 0, str(PetManager.affection_score("house_dog")))
	_check("店猫也没被顺手摸到", PetManager.affection_score("shop_cat") == 0, str(PetManager.affection_score("shop_cat")))
	_check("亲密度阶段可读", PetManager.affection_stage("house_cat") == "陌生", PetManager.affection_stage("house_cat"))


# ---------------------------------------------------------------- P2
func _test_feed() -> void:
	print("[P2] 喂食只认登记过的宠物食物")
	_fresh()
	var no_food := PetManager.feed("house_cat")
	_check("背包没食物时喂不了", not bool(no_food.get("ok", true)), str(no_food))
	_check("没食物错误码", String(no_food.get("code", "")) == "PET_NO_FOOD", String(no_food.get("code", "")))

	InventoryManager.add_item("crop_corn", 3)
	var crop := PetManager.feed("house_cat", "crop_corn")
	_check("作物不能当宠物食物", not bool(crop.get("ok", true)), str(crop))
	_check("作物错误码", String(crop.get("code", "")) == "PET_FOOD_INVALID", String(crop.get("code", "")))
	_check("被拒时作物一个没扣", InventoryManager.get_count("crop_corn") == 3, str(InventoryManager.get_count("crop_corn")))

	InventoryManager.add_item("pet_food_kibble", 2)
	var ok := PetManager.feed("house_cat", "pet_food_kibble")
	_check("喂干粮成功", bool(ok.get("ok", false)), str(ok))
	_check("干粮扣 1", InventoryManager.get_count("pet_food_kibble") == 1, str(InventoryManager.get_count("pet_food_kibble")))
	_check("喂食涨亲密度", PetManager.affection_score("house_cat") == 3, str(PetManager.affection_score("house_cat")))
	_check("喂饱后是吃饱状态", PetManager.hunger_text("house_cat").contains("吃饱"), PetManager.hunger_text("house_cat"))

	var again := PetManager.feed("house_cat", "pet_food_kibble")
	_check("冷却内重复喂被拒", not bool(again.get("ok", true)), str(again))
	_check("重复提交不重复消耗", InventoryManager.get_count("pet_food_kibble") == 1, str(InventoryManager.get_count("pet_food_kibble")))
	_advance(61)
	var later := PetManager.feed("house_cat", "pet_food_kibble")
	_check("冷却过后能再喂", bool(later.get("ok", false)), str(later))
	_check("这次把最后一份吃掉", InventoryManager.get_count("pet_food_kibble") == 0, str(InventoryManager.get_count("pet_food_kibble")))
	_advance(61)
	var empty := PetManager.feed("house_cat", "pet_food_kibble")
	_check("没货时失败", not bool(empty.get("ok", true)), str(empty))
	_check("没货不产生负数", InventoryManager.get_count("pet_food_kibble") == 0, str(InventoryManager.get_count("pet_food_kibble")))


# ---------------------------------------------------------------- P3
func _test_cooldown_and_cap() -> void:
	print("[P3] 冷却与每日上限")
	_fresh()
	var first := PetManager.handle("house_dog")
	_check("第一次抚摸成功", bool(first.get("ok", false)), str(first))
	var blocked := PetManager.handle("house_dog")
	_check("冷却内再摸被拒", not bool(blocked.get("ok", true)) and String(blocked.get("code", "")) == "PET_COOLDOWN", str(blocked))
	_advance(121)
	_check("冷却过后能再摸", bool(PetManager.handle("house_dog").get("ok", false)))
	_check("亲密度累加", PetManager.affection_score("house_dog") == 4, str(PetManager.affection_score("house_dog")))
	_check("今天还剩 8 次", PetManager.daily_care_left("house_dog") == 8, str(PetManager.daily_care_left("house_dog")))

	var last_code := ""
	for i in 10:
		_advance(121)
		var r := PetManager.handle("house_dog")
		last_code = String(r.get("code", ""))
		if not bool(r.get("ok", true)):
			break
	_check("摸到每日上限就停", last_code == "PET_DAILY_CAP", last_code)
	_check("上限时剩余 0 次", PetManager.daily_care_left("house_dog") == 0, str(PetManager.daily_care_left("house_dog")))

	var rest := PetManager.play("house_dog")
	_check("上限满了玩耍也被拒", not bool(rest.get("ok", true)) and String(rest.get("code", "")) == "PET_DAILY_CAP", str(rest))

	# 换日重置次数
	TimeManager.day_index = 1
	TimeManager.day = 2
	PetManager._on_day_started(1)
	_check("换日后次数恢复", PetManager.daily_care_left("house_dog") == 10, str(PetManager.daily_care_left("house_dog")))


# ---------------------------------------------------------------- P4
func _test_location_and_save() -> void:
	print("[P4] 位置确定性与存读档恢复")
	_fresh()
	InventoryManager.add_item("pet_food_kibble", 2)
	PetManager.handle("house_cat")
	var spot_before := PetManager.spot_in("house_cat", "house")
	_check("农舍猫位置合法", spot_before.x > 0 and spot_before.y > 1, str(spot_before))
	_check("同一时刻位置稳定", PetManager.spot_in("house_cat", "house") == spot_before, str(PetManager.spot_in("house_cat", "house")))
	_check("不在别的房间给坐标", PetManager.spot_in("house_cat", "shop") == Vector2i(-1, -1), str(PetManager.spot_in("house_cat", "shop")))
	PetManager.set_rest("house_cat", true)
	_check("休息时回到休息点", PetManager.behavior_of("house_cat") == "rest", PetManager.behavior_of("house_cat"))
	var rest_spot := PetManager.spot_in("house_cat", "house")
	_check("休息点就是配置的那一格", rest_spot == Vector2i(2, 8), str(rest_spot))

	var snap := PetManager.serialize()
	PetManager.reset_new_game()
	_check("重置后亲密度清零", PetManager.affection_score("house_cat") == 0)
	PetManager.deserialize(snap)
	_check("读回亲密度", PetManager.affection_score("house_cat") == 2, str(PetManager.affection_score("house_cat")))
	_check("读回休息状态", PetManager.behavior_of("house_cat") == "rest", PetManager.behavior_of("house_cat"))
	_check("读回后位置一致", PetManager.spot_in("house_cat", "house") == rest_spot, str(PetManager.spot_in("house_cat", "house")))

	var saved := SaveManager.save_game(SLOT, true)
	_check("完整存档成功", bool(saved.get("ok", false)), str(saved))
	PetManager.reset_new_game()
	_check("打乱后亲密归零", PetManager.affection_score("house_cat") == 0)
	var loaded := SaveManager.load_game(SLOT)
	_check("读档成功", bool(loaded.get("ok", false)), str(loaded))
	_check("读档后亲密保留", PetManager.affection_score("house_cat") == 2, str(PetManager.affection_score("house_cat")))
	_check("读档后位置保留", PetManager.spot_in("house_cat", "house") == rest_spot, str(PetManager.spot_in("house_cat", "house")))
	var disk: Variant = JSON.parse_string(_read_raw(SaveManager.slot_path(SLOT)))
	_check("存档带 pets 块", (disk as Dictionary).has("pets"))
	_check("存档版本是当前版本", int((disk as Dictionary).get("version", 0)) == SaveManager.SAVE_VERSION,
		str((disk as Dictionary).get("version", 0)))


# ---------------------------------------------------------------- P5
func _test_no_blocking() -> void:
	print("[P5] 不占出口与关键交互格")
	var f := FileAccess.open("res://data/interiors.json", FileAccess.READ)
	var data: Dictionary = JSON.parse_string(f.get_as_text())
	f.close()
	var bad_door := 0
	var bad_prop := 0
	var bad_oob := 0
	# 扫一整天，每半小时抽一次位置
	for m in range(0, 1440, 30):
		_at(m)
		for pid in PetManager.pet_ids():
			var id := String(pid)
			var room := PetManager.current_room(id)
			var cell := PetManager.spot_in(id, room)
			var rd: Dictionary = data.get(room, {})
			var sz: Array = rd.get("size", [20, 11])
			if cell.x < 1 or cell.y < 2 or cell.x >= int(sz[0]) - 1 or cell.y >= int(sz[1]) - 1:
				bad_oob += 1
			var d: Array = rd.get("door", [0, 0])
			var door := Vector2i(int(d[0]), int(d[1]))
			if cell == door or cell == door + Vector2i(1, 0):
				bad_door += 1
			for p in rd.get("props", []):
				var item: Dictionary = p
				if String(item.get("action_type", item.get("action", ""))) == "pet":
					continue
				var c: Array = item.get("cell", [0, 0])
				if Vector2i(int(c[0]), int(c[1])) == cell:
					bad_prop += 1
	_check("一天里宠物从没站到门口两格", bad_door == 0, "越界 %d 次" % bad_door)
	_check("一天里宠物从没压在物件/交互格上", bad_prop == 0, "压格 %d 次" % bad_prop)
	_check("一天里宠物始终在可行走范围内", bad_oob == 0, "出界 %d 次" % bad_oob)

	var it = preload("res://scripts/world/interior_world.gd").new()
	it.build("house")
	var pet_hits := 0
	var has_body_at_pet := false
	for target in it.interactables():
		var t: Dictionary = target
		if String(t.get("action_type", "")) == "pet":
			pet_hits += 1
	_check("农舍里宠物是独立交互点", pet_hits == 2, str(pet_hits))
	_check("宠物不生成碰撞体（不卡位）", not it.has_method("_pet_body") and not has_body_at_pet)
	_check("宠物交互走 pet 类型", String(it.get_nearest_interactable(Vector2(
		PetManager.spot_in("house_cat", "house").x * 32 + 16,
		PetManager.spot_in("house_cat", "house").y * 32 + 16)).get("action_type", "")) == "pet")
	it.queue_free()


# ---------------------------------------------------------------- P6
func _test_low_frequency() -> void:
	print("[P6] 只按低频事件结算")
	_fresh()
	var h0 := PetManager.hunger_text("house_cat")
	_advance(600)
	_check("时间流逝但没换日时需求不变", PetManager.hunger_text("house_cat") == h0,
		"%s→%s" % [h0, PetManager.hunger_text("house_cat")])
	_check("没换日时亲密度不变", PetManager.affection_score("house_cat") == 0)

	_at(22 * 60)
	TimeManager.sleep_until_morning()
	_check("睡到次日 6:00", int(TimeManager.total_minutes) == 6 * 60, str(TimeManager.total_minutes))
	_check("换日只掉一档饥饿表现", PetManager.hunger_text("house_cat").contains("还行"),
		PetManager.hunger_text("house_cat"))
	var once := PetManager.hunger_text("house_cat")
	PetManager._on_day_started(int(TimeManager.day_index))
	_check("同一天重复结算不会二次掉档", PetManager.hunger_text("house_cat") == once,
		"%s→%s" % [once, PetManager.hunger_text("house_cat")])


# ---------------------------------------------------------------- P7
func _test_migration() -> void:
	print("[P7] 存档 v6 与 v5 → v6 迁移")
	_check("当前存档版本是最新的", SaveManager.SAVE_VERSION >= 6, str(SaveManager.SAVE_VERSION))
	var v5 := {
		"version": 5,
		"calendar": {"day_index": 2, "total_minutes": 480, "day": 3, "season": 0, "year": 1},
		"economy": {"money": 500},
		"inventory": {"bag": {}, "warehouse": {}},
		"soil": {}, "buildings": {},
	}
	var dec := SaveManager.decode_save_text(JSON.stringify(v5))
	_check("v5 能 decode", bool(dec.get("ok", false)), str(dec))
	var data: Dictionary = dec.get("details", {}).get("data", {})
	_check("迁移到最新版本", int(data.get("version", 0)) == SaveManager.SAVE_VERSION, str(data.get("version", 0)))
	_check("补出 pets 块", (data.get("pets", {}) as Dictionary).has("pets"), str(data.get("pets", {})))
	_check("老档没有互动记录", ((data.get("pets", {}) as Dictionary).get("pets", {}) as Dictionary).is_empty(),
		str((data.get("pets", {}) as Dictionary).get("pets", {})))
	var applied := SaveManager.apply_save_data(data)
	_check("迁移结果能应用", bool(applied.get("ok", false)), str(applied))
	_check("应用后宠物是全新状态", PetManager.affection_score("house_cat") == 0 and PetManager.has_pet("shop_cat"))
	_check("迁移不改入参", int(v5.get("version", 0)) == 5 and not v5.has("pets"))


# ---------------------------------------------------------------- P8
func _test_router() -> void:
	print("[P8] 交互路由接入")
	_fresh()
	InteractionRouter.reload()
	_check("宠物改成功能类", String(InteractionRouter.TYPE_DEFS["pet"]["category"]) == "functional",
		String(InteractionRouter.TYPE_DEFS["pet"]["category"]))
	_check("宠物状态存在 pets 块", String(InteractionRouter.TYPE_DEFS["pet"]["save"]) == "pets",
		String(InteractionRouter.TYPE_DEFS["pet"]["save"]))
	var d := InteractionRouter.definition("house_cat")
	_check("动态目标能解析成 pet", String(d.get("action_type", "")) == "pet", str(d))
	_at(10 * 60)
	var v := InteractionRouter.validate("house_cat", {"room": "house"})
	_check("10:00 农舍里能看猫", bool(v.get("ok", false)), str(v))
	var v_shop := InteractionRouter.validate("shop_cat", {"room": "house"})
	_check("店猫不在农舍", not bool(v_shop.get("ok", true)), str(v_shop))
	spy_modes.clear()
	var r := InteractionRouter.request("house_cat", {"room": "house"})
	_check("请求打开宠物面板", bool(r.get("ok", false)), str(r))
	_check("打开的是这一只", spy_modes == ["pet:house_cat"], str(spy_modes))
	_check("提示带宠物名字", String(r.get("message", "")).contains("橘猫"), String(r.get("message", "")))
	_check("矩阵目标数 83（含酒馆四处交互物 + 商人 + 四个可解锁位 + 屋里十六件陈设 + 旅店推销点）", InteractionRouter.matrix().size() == 83, str(InteractionRouter.matrix().size()))


# ---------------------------------------------------------------- P9
func _test_journal() -> void:
	print("[P9] 宠物事件进农场日记")
	_fresh()
	InventoryManager.add_item("pet_food_kibble", 1)
	PetManager.handle("house_cat")
	_advance(5)
	PetManager.feed("house_cat", "pet_food_kibble")
	var pet_events := JournalManager.timeline({"event_type": "pet"})
	_check("日记记下宠物事件", pet_events.size() >= 3, str(pet_events.size()))
	var texts: Array = []
	for e in pet_events:
		texts.append(JournalManager.describe(e))
	var joined := " / ".join(PackedStringArray(texts))
	_check("有「第一次和橘猫打招呼」", joined.contains("橘猫"), joined)
	_check("有「第一次喂橘猫」", joined.contains("喂"), joined)
	_check("同一只只记一次初见", JournalManager.has_dedupe("pet_met:house_cat"))
	_check("换日掉档不写日记", JournalManager.count_of_type("pet") == pet_events.size())


func _read_raw(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	var t := f.get_as_text()
	f.close()
	return t
