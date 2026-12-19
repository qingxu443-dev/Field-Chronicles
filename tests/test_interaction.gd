extends Node
## D5 统一交互路由测试：29 个目标矩阵（D7 两条 NPC 对话、D8 书桌日记改为真实功能入口） / 唯一性 / 分类 / 条件校验 / 反馈 / 出口保护 / 家具占位
## 运行：godot --headless --path <project> res://tests/test_interaction.tscn

var passed := 0
var failed := 0
var lines: Array = []
var modes: Array = []
var exit_hits := 0

const ROOMS := ["house", "warehouse", "shop", "workshop", "storage", "workroom", "hall", "bakery", "inn"]
const NARRATIVE_ONLY := ["say", "wardrobe", "fireplace", "music", "dialogue", "variety_showcase"]


func _ready() -> void:
	print("======== 沃野纪事 交互路由测试（D5）=======")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	InteractionRouter.reload()
	_fresh()
	_test_registry()
	_test_types()
	_test_decorations()
	_test_matrix()
	_test_exit_guard()
	_test_unknown()
	_test_conditions()
	_test_narrative_pure()
	_test_panel_routing()
	_test_exit_semantics()
	_test_legacy_call()
	_test_sleep()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 交互通过 %d / 失败 %d ========" % [passed, failed])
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
	KitchenManager.deserialize({})
	KitchenManager.set_facility("counter")
	EconomyManager.reset()
	modes.clear()
	exit_hits = 0
	InteractionRouter.panel_spy = func(mode: String) -> void: modes.append(mode)


func _bag_count() -> int:
	return InventoryManager.count_in("bag", "crop_corn")


func _money() -> int:
	return int(EconomyManager.money)


# ---------------------------------------------------------------- I1
func _test_registry() -> void:
	print("[I1] 52 个交互目标注册表（含村镇三间房）")
	var rows := InteractionRouter.matrix()
	var ids := InteractionRouter.action_ids()
	var configs := 0
	var doors := 0
	for d in InteractionRouter.definitions():
		if String(d.get("action_type", "")) == "exit":
			doors += 1
		else:
			configs += 1
	_check("目标总数 = 84（73 配置 + 11 自动出口；v1.56 工作间两件 + 旅店推销点，v1.58 农舍书架）", rows.size() == 84 and configs == 73 and doors == 11, "实际 %d（%d+%d）" % [rows.size(), configs, doors])
	_check("action_id 无重复", InteractionRouter.duplicate_ids().is_empty(), str(InteractionRouter.duplicate_ids()))
	_check("action_id 列表与矩阵等长", ids.size() == rows.size())
	_check("三间房出口 ID 齐全", InteractionRouter.has("house_door") and InteractionRouter.has("warehouse_door") and InteractionRouter.has("shop_door"))
	_check("农舍床注册为 sleep", String(InteractionRouter.definition("house_bed").get("action_type", "")) == "sleep")
	_check("冰箱注册为 container 且指向 fridge 容器", String(InteractionRouter.definition("house_fridge").get("container", "")) == "fridge")
	_check("粮桶注册为 grain_storage 且指向 grain_bin", String(InteractionRouter.definition("warehouse_grain").get("container", "")) == "grain_bin")
	var per_room := {"house": 0, "warehouse": 0, "shop": 0, "workshop": 0, "storage": 0, "workroom": 0, "hall": 0, "bakery": 0, "inn": 0}
	for r in ROOMS:
		per_room[r] = InteractionRouter.for_room(String(r)).size()
	_check("house 目标数 = 18 配置 + 门（v1.53 壁炉/衣柜，v1.58 书架）", int(per_room["house"]) == 19, str(per_room["house"]))
	_check("warehouse 目标数 = 6 配置 + 门（v1.53 墙架/记账台）", int(per_room["warehouse"]) == 7, str(per_room["warehouse"]))
	_check("shop 目标数 = 9 配置 + 门（v1.54 铁皮货架/加长柜台）", int(per_room["shop"]) == 10, str(per_room["shop"]))
	_check("workshop 目标数 = 6 配置 + 门（图纸/木工台/材料架/管理站 + v1.53 工具墙/样品架）", int(per_room["workshop"]) == 7, str(per_room["workshop"]))
	_check("工匠对话目标按日程现算", not InteractionRouter.definition("artisan_talk").is_empty())
	_check("storage 目标数 = 3 配置 + 门（v1.54 通风货架/备用货箱）", int(per_room["storage"]) == 4, str(per_room["storage"]))
	_check("workroom 目标数 = 3 配置 + 门（v1.56 书桌/标本柜）", int(per_room["workroom"]) == 4, str(per_room["workroom"]))
	_check("inn 目标数 = 4 配置 + 门（v1.56 老板娘推销点）", int(per_room["inn"]) == 5, str(per_room["inn"]))
	_check("hall 目标数 = 4 配置 + 门（v1.55 餐具墙架/登记台）", int(per_room["hall"]) == 5, str(per_room["hall"]))
	_check("bakery 目标数 = 4 配置 + 门（v1.55 发酵面柜/临街展示柜）", int(per_room["bakery"]) == 5, str(per_room["bakery"]))


# ---------------------------------------------------------------- I2
func _test_types() -> void:
	print("[I2] action_type 与分类")
	var it = preload("res://scripts/world/interior_world.gd").new()
	var known: Array = it.known_action_types()
	it.free()
	var bad_type := 0
	var bad_cat := 0
	var functional := 0
	var narrative := 0
	for d in InteractionRouter.definitions():
		var t := String(d.get("action_type", ""))
		if not known.has(t) or not InteractionRouter.TYPE_DEFS.has(t):
			bad_type += 1
		var cat := String(d.get("category", ""))
		if cat != InteractionRouter.CATEGORY_FUNCTIONAL and cat != InteractionRouter.CATEGORY_NARRATIVE:
			bad_cat += 1
		elif cat == InteractionRouter.CATEGORY_FUNCTIONAL:
			functional += 1
		else:
			narrative += 1
	_check("所有 action_type 都在白名单", bad_type == 0, "越界 %d" % bad_type)
	_check("所有目标都有合法分类", bad_cat == 0, "非法 %d" % bad_cat)
	_check("功能类 80 个 / 叙事类 4 个（含舞台、酒馆四处交互物、商人、四件店内陈设、十七件屋里陈设与旅店推销点）", functional == 80 and narrative == 4, "%d/%d" % [functional, narrative])
	var exit_cat := true
	for r in ROOMS:
		var d := InteractionRouter.definition("%s_door" % String(r))
		if String(d.get("category", "")) != InteractionRouter.CATEGORY_FUNCTIONAL:
			exit_cat = false
	_check("三个出口都是功能类", exit_cat)


# ---------------------------------------------------------------- I3
func _test_decorations() -> void:
	print("[I3] 装饰物不参与交互")
	var f := FileAccess.open("res://data/interiors.json", FileAccess.READ)
	var data: Dictionary = JSON.parse_string(f.get_as_text())
	f.close()
	var deco := 0
	var mislabeled := 0
	for room_id in data.keys():
		for p in (data[room_id] as Dictionary).get("props", []):
			var item: Dictionary = p
			if not (item.has("action_type") or item.has("action")):
				deco += 1
				if String(item.get("action_id", "")) != "":
					mislabeled += 1
	_check("存在装饰物且都没有 action_id", deco > 0 and mislabeled == 0, "装饰 %d / 误标 %d" % [deco, mislabeled])
	_check("装饰物提示为空", InteractionRouter.prompt_for({"action_id": ""}) == "")
	_check("未知 action_id 提示为空", InteractionRouter.prompt_for({"action_id": "no_such_prop"}) == "")
	_check("注册目标的提示非空（样本 5 个）",
		InteractionRouter.prompt_for({"action_id": "house_bed"}) != ""
		and InteractionRouter.prompt_for({"action_id": "house_fridge"}) != ""
		and InteractionRouter.prompt_for({"action_id": "shop_counter"}) != ""
		and InteractionRouter.prompt_for({"action_id": "warehouse_ledger"}) != ""
		and InteractionRouter.prompt_for({"action_id": "shop_door"}) != "")


# ---------------------------------------------------------------- I4
func _test_matrix() -> void:
	print("[I4] 目标表六个字段齐全 + 存档字段可对上")
	var collect: Dictionary = SaveManager.call("_collect")
	var missing_business := 0
	var missing_service := 0
	var missing_prereq := 0
	var missing_ok := 0
	var missing_fail := 0
	var bad_save := 0
	for row in InteractionRouter.matrix():
		var r: Dictionary = row
		if String(r.get("business", "")) == "":
			missing_business += 1
		if String(r.get("service", "")) == "":
			missing_service += 1
		if String(r.get("prerequisite", "")) == "":
			missing_prereq += 1
		if String(r.get("ok_feedback", "")) == "":
			missing_ok += 1
		if String(r.get("fail_feedback", "")) == "":
			missing_fail += 1
		var sf := String(r.get("save_field", ""))
		if not InteractionRouter.SAVE_FIELDS.has(sf):
			bad_save += 1
		elif sf != "none" and not collect.has(sf):
			bad_save += 1
	_check("业务描述齐全", missing_business == 0, "%d 缺" % missing_business)
	_check("所需服务齐全", missing_service == 0, "%d 缺" % missing_service)
	_check("前置条件齐全", missing_prereq == 0, "%d 缺" % missing_prereq)
	_check("成功反馈齐全", missing_ok == 0, "%d 缺" % missing_ok)
	_check("失败反馈齐全", missing_fail == 0, "%d 缺" % missing_fail)
	_check("存档字段都在 _collect 里", bad_save == 0, "%d 个对不上" % bad_save)


# ---------------------------------------------------------------- I5
func _test_exit_guard() -> void:
	print("[I5] 出口保护与家具占位")
	var all := InteractionRouter.check_all_rooms()
	_check("三间房结构检查全过", bool(all.get("ok", false)), str(all))
	var exits_ok := true
	for r in ROOMS:
		var n := 0
		for d in InteractionRouter.for_room(String(r)):
			if String(d.get("action_type", "")) == "exit":
				n += 1
		if n != 1:
			exits_ok = false
	_check("每间房恰好一个出口目标", exits_ok)

	var f := FileAccess.open("res://data/interiors.json", FileAccess.READ)
	var data: Dictionary = JSON.parse_string(f.get_as_text())
	f.close()
	var door_guard := true
	var occ_guard := true
	var oob_guard := true
	for r in ROOMS:
		var room: Dictionary = data[r]
		var sz: Array = room.get("size", [20, 11])
		var dr: Array = room.get("door", [int(sz[0]) / 2 - 1, int(sz[1]) - 1])
		var door := Vector2i(int(dr[0]), int(dr[1]))
		if bool(InteractionRouter.can_place_furniture(String(r), door).get("ok", true)):
			door_guard = false
		if bool(InteractionRouter.can_place_furniture(String(r), door + Vector2i(1, 0)).get("ok", true)):
			door_guard = false
		var first: Dictionary = (room.get("props", []) as Array)[0]
		var fc: Array = first.get("cell", [0, 0])
		if bool(InteractionRouter.can_place_furniture(String(r), Vector2i(int(fc[0]), int(fc[1]))).get("ok", true)):
			occ_guard = false
		if bool(InteractionRouter.can_place_furniture(String(r), Vector2i(-1, 2)).get("ok", true)):
			oob_guard = false
		if bool(InteractionRouter.can_place_furniture(String(r), Vector2i(0, int(sz[1]))).get("ok", true)):
			oob_guard = false
	_check("门口两格禁止放家具", door_guard)
	_check("已有家具的格子禁止重复占位", occ_guard)
	_check("越界坐标禁止摆放", oob_guard)
	_check("合法空格允许摆放", bool(InteractionRouter.can_place_furniture("house", Vector2i(3, 5)).get("ok", false)))


# ---------------------------------------------------------------- I6
func _test_unknown() -> void:
	print("[I6] 未知目标安全失败")
	var r := InteractionRouter.request("no_such_action")
	_check("未知 action_id 请求失败", not bool(r.get("ok", true)))
	_check("未知 action_id 有中文原因", String(r.get("message", "")).contains("没有这个交互目标"))
	var it = preload("res://scripts/world/interior_world.gd").new()
	it.build("house")
	_check("旧入口对未知动作返回 false", not it.activate("no_such_action"))
	_check("未知动作不会打开面板", modes.is_empty(), str(modes))
	it.queue_free()


# ---------------------------------------------------------------- I7
func _test_conditions() -> void:
	print("[I7] 条件校验")
	_fresh()
	var house = preload("res://scripts/world/interior_world.gd").new()
	house.build("house")
	var wh = preload("res://scripts/world/interior_world.gd").new()
	wh.build("warehouse")

	_check("农舍床可以睡", bool(house.activate("sleep")))
	_fresh()
	_check("仓库里不能睡", not wh.activate("sleep"))
	_check("仓库睡觉不推进时间", int(TimeManager.world_minutes_total) == 6 * 60, str(TimeManager.world_minutes_total))

	# oven 从 v1.8 起是真设施，这里换一个确实不存在的名字来验拒绝
	var bad_fac := InteractionRouter.validate("house_kitchen_stove", {"facility": "sink"})
	_check("未知厨房设施校验失败", not bool(bad_fac.get("ok", true)))
	var good_fac := InteractionRouter.validate("house_kitchen_stove", {"facility": "stove"})
	_check("炉灶设施校验通过", bool(good_fac.get("ok", false)))
	_check("冰箱校验通过（已开放）", bool(InteractionRouter.validate("house_fridge").get("ok", false)))
	var r := InteractionRouter.request("house_fridge")
	_check("冰箱请求走独立容器面板", bool(r.get("ok", false)) and modes == ["container:fridge"], str(modes))

	var wrong_room := InteractionRouter.validate("house_bed", {"room": "warehouse"})
	_check("睡眠目标按房间校验失败", not bool(wrong_room.get("ok", true)))
	house.queue_free()
	wh.queue_free()


# ---------------------------------------------------------------- I8
func _test_narrative_pure() -> void:
	print("[I8] 叙事交互不改库存/资金/时间")
	_fresh()
	InventoryManager.add_item("crop_corn", 3)
	var inv0 := _bag_count()
	var money0 := _money()
	var t0 := int(TimeManager.world_minutes_total)
	var texts_ok := true
	var changed := false
	for aid in InteractionRouter.action_ids():
		var d := InteractionRouter.definition(aid)
		if String(d.get("category", "")) != InteractionRouter.CATEGORY_NARRATIVE:
			continue
		if String(d.get("action_type", "")) == "dialogue":
			# D7：NPC 对话是否成立取决于日程（不在场就该拒绝），不在“永远有文案”的范围内
			continue
		var before_modes := modes.size()
		var r := InteractionRouter.request(String(aid))
		if not bool(r.get("ok", true)):
			texts_ok = false
		if String(r.get("message", "")) == "":
			texts_ok = false
		if modes.size() != before_modes:
			changed = true
		if String(d.get("prop", "")) == "piano" and String(d.get("text", "")) == "":
			pass
	_check("所有叙事交互都有反馈文案", texts_ok)
	_check("叙事交互不打开任何面板", not changed)
	_check("叙事交互不改库存", _bag_count() == inv0, "%d→%d" % [inv0, _bag_count()])
	_check("叙事交互不改资金", _money() == money0, "%d→%d" % [money0, _money()])
	_check("叙事交互不推进时间", int(TimeManager.world_minutes_total) == t0)
	# P6b：衣柜不再直接换染色，而是打开 wardrobe 换装面板（穿衣服 / 脱衣服 / 选外观都在面板里）
	modes.clear()
	var outfit0 := RoomStateManager.current_outfit_id()
	var wardrobe := InteractionRouter.request("house_wardrobe")
	_check("衣柜打开换装面板", bool(wardrobe.get("ok", false)) and modes == ["wardrobe"], str(modes))
	_check("衣柜不擅自换外观", RoomStateManager.current_outfit_id() == outfit0,
		"%s→%s" % [outfit0, RoomStateManager.current_outfit_id()])


# ---------------------------------------------------------------- I9
func _test_panel_routing() -> void:
	print("[I9] 功能交互面板路由")
	_fresh()
	var inv0 := _bag_count()
	var money0 := _money()
	var t0 := int(TimeManager.world_minutes_total)
	InteractionRouter.request("house_kitchen_stove")
	_check("炉灶 → kitchen 面板", modes == ["kitchen"], str(modes))
	_check("炉灶把设施交给厨房系统", String(KitchenManager.facility) == "stove", String(KitchenManager.facility))
	modes.clear()
	InteractionRouter.request("house_kitchen_counter")
	_check("料理台 → kitchen 面板", modes == ["kitchen"], str(modes))
	_check("料理台把设施交给厨房系统", String(KitchenManager.facility) == "counter", String(KitchenManager.facility))
	modes.clear()
	InteractionRouter.request("shop_counter")
	_check("柜台 → shop 面板", modes == ["shop"], str(modes))
	modes.clear()
	InteractionRouter.request("shop_seed_bin")
	_check("种子柜复用 shop 面板", modes == ["shop"], str(modes))
	modes.clear()
	InteractionRouter.request("shop_price_board")
	_check("价目册 → market 面板（D10 订单入口）", modes == ["market"], str(modes))
	modes.clear()
	InteractionRouter.request("warehouse_ledger")
	_check("台账复用 warehouse 面板", modes == ["warehouse"], str(modes))
	modes.clear()
	InteractionRouter.request("shop_bookshelf")
	_check("书柜 → codex 面板", modes == ["codex"], str(modes))
	_check("打开面板不改库存", _bag_count() == inv0)
	_check("打开面板不改资金", _money() == money0)
	_check("打开面板不推进时间", int(TimeManager.world_minutes_total) == t0)


# ---------------------------------------------------------------- I10
func _test_exit_semantics() -> void:
	print("[I10] 出口请求语义")
	_fresh()
	var it = preload("res://scripts/world/interior_world.gd").new()
	it.build("house")
	it.exit_requested.connect(func() -> void: exit_hits += 1)
	var target: Dictionary = it.get_nearest_interactable(Vector2(it.door_cell.x * 32 + 16, it.door_cell.y * 32 + 16))
	_check("门附近能查到出口交互点", String(target.get("action_id", "")) == "house_door", str(target))
	var r: Dictionary = it.activate_target(target)
	_check("出门请求成功", bool(r.get("ok", false)))
	_check("exit_requested 只发一次", exit_hits == 1, str(exit_hits))
	_check("出门不打开面板", modes.is_empty(), str(modes))
	_check("出门不改库存与时间", _bag_count() == 0 and int(TimeManager.world_minutes_total) == 6 * 60)
	# 门槛那两格是通的（不然走不出去），但迈出门槛应该等于离开，而不是掉进虚空
	_check("门口有离开触发区", it.find_child("ExitZone", true, false) != null)
	it.call("_on_exit_zone_entered", null)
	_check("非玩家碰到门区不触发离开", exit_hits == 1, str(exit_hits))
	it.call("_emit_exit")
	it.call("_emit_exit")
	_check("连续触发只离开一次", exit_hits == 1, str(exit_hits))
	it.queue_free()
	# 玩家真的迈出门槛：触发区要能发离开请求（否则走出门就掉进虚空）
	var it2 = preload("res://scripts/world/interior_world.gd").new()
	it2.build("house")
	var hits2 := [0]
	it2.exit_requested.connect(func() -> void: hits2[0] += 1)
	var body := CharacterBody2D.new()
	body.collision_layer = 2
	add_child(body)
	var old_player = GameManager.player
	GameManager.player = body
	it2.call("_on_exit_zone_entered", body)
	_check("玩家走进门口触发区就离开", hits2[0] == 1, str(hits2[0]))
	GameManager.player = old_player
	body.queue_free()
	it2.queue_free()


# ---------------------------------------------------------------- I11
func _test_legacy_call() -> void:
	print("[I11] 旧 activate(action_type) 调用兼容")
	_fresh()
	var it = preload("res://scripts/world/interior_world.gd").new()
	it.build("house")
	_check("knowledge 仍走 codex", it.activate("knowledge") and modes == ["codex"], str(modes))
	modes.clear()
	_check("container 仍打开容器面板", it.activate("container", "") and modes == ["container:warehouse"], str(modes))
	modes.clear()
	_check("衣柜旧调用仍成功", it.activate("wardrobe", "柜子里是过冬的厚衣服。"))
	_check("衣柜旧调用打开换装面板", modes == ["wardrobe"], str(modes))
	it.queue_free()


# ---------------------------------------------------------------- I12
func _test_sleep() -> void:
	print("[I12] 睡眠跨日与自动存档")
	_fresh()
	var it = preload("res://scripts/world/interior_world.gd").new()
	it.build("house")
	var t0 := int(TimeManager.world_minutes_total)
	var r: Dictionary = it.activate_target({"action_id": "house_bed"})
	_check("床位请求成功", bool(r.get("ok", false)))
	var t1 := int(TimeManager.world_minutes_total)
	_check("睡眠推进到次日 06:00", t1 > t0 and t1 % TimeManager.MINUTES_PER_DAY == 6 * 60, "%d→%d" % [t0, t1])
	_check("睡眠推进量是整天", t1 - t0 == TimeManager.MINUTES_PER_DAY, str(t1 - t0))
	_check("睡眠反馈带存档结果", String(r.get("message", "")).contains("6:00"), String(r.get("message", "")))
	it.queue_free()
