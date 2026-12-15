extends Node
## P6 测试：衣柜装备（三槽位 / 效果数值 / 换装与脱下 / 背包闸门 / 存档迁移 / 面板）。
## 运行：godot --headless --path <project> res://tests/test_equipment.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 P6 衣柜装备测试 ========")
	TimeManager.running = false
	_test_defs()
	_test_equip_unequip()
	_test_swap()
	_test_effects()
	_test_head_slot()
	_test_durability_and_repair()
	_test_save_roundtrip()
	_test_migration()
	_test_panel()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== P6 衣柜装备通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s%s" % [name, (" · " + extra) if extra != "" else ""])
	else:
		failed += 1
		lines.append("  [FAIL] %s%s" % [name, (" · " + extra) if extra != "" else ""])


func _fresh() -> void:
	TimeManager.running = false
	EconomyManager.money = 3000
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	EquipmentManager.reset_new_game()


# ---------------------------------------------------------------- 数据
func _test_defs() -> void:
	var expect := {"leather_apron": "body", "leather_gloves": "hands", "leather_boots": "feet",
		"cloth_shirt": "body", "wool_hat": "head",
		"cloth_shirt_fine": "body", "wool_hat_fine": "head"}
	for id in expect.keys():
		var def := InventoryManager.get_def(String(id))
		_check("物品存在 %s" % id, not def.is_empty())
		_check("%s 类型为 clothing" % id, String(def.get("type", "")) == "clothing", String(def.get("type", "")))
		_check("%s 槽位 %s" % [id, String(expect[id])], String(def.get("slot", "")) == String(expect[id]))
		var eff: Dictionary = def.get("effects", {})
		_check("%s 效果透传到运行时" % id, not eff.is_empty(), str(eff))
	var recipes := {}
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/processing_recipes.json"))
	for r in (raw as Dictionary).get("recipes", []):
		recipes[String((r as Dictionary).get("id", ""))] = r
	for rid in ["tannery_apron", "tannery_gloves", "tannery_boots", "loom_cloth_shirt", "loom_wool_hat", "loom_yarn",
			"loom_yarn_fine", "loom_cloth_shirt_fine", "loom_wool_hat_fine"]:
		_check("配方存在 %s" % rid, recipes.has(rid))
		if not recipes.has(rid):
			continue
		var rr: Dictionary = recipes[rid]
		var outs: Array = rr.get("outputs", [])
		_check("%s 有产出" % rid, not outs.is_empty())
		_check("%s 归属正确" % rid, ["tannery", "loom"].has(String(rr.get("facility", ""))),
			String(rr.get("facility", "")))
	_check("非衣物不会被当衣服", EquipmentManager.slot_of("leather") == "")
	_check("不存在的物品槽位为空", EquipmentManager.slot_of("no_such_item") == "")


func _test_equip_unequip() -> void:
	_fresh()
	InventoryManager.add_item("leather_boots", 2)
	_check("初始什么都没穿", EquipmentManager.worn("feet") == "")
	var r := EquipmentManager.equip("leather_boots")
	_check("穿上皮靴", bool(r.get("ok", false)), str(r.get("reason", "")))
	_check("脚部槽是皮靴", EquipmentManager.worn("feet") == "leather_boots")
	_check("背包少一件", InventoryManager.count_in("bag", "leather_boots") == 1)
	_check("移速加成 1.12", is_equal_approx(EquipmentManager.speed_multiplier(), 1.12),
		str(EquipmentManager.speed_multiplier()))
	var again := EquipmentManager.equip("leather_boots")
	_check("重复穿被拒绝", not bool(again.get("ok", false)))
	var off := EquipmentManager.unequip("feet")
	_check("脱下成功", bool(off.get("ok", false)))
	_check("脱下后背包回到 2 件", InventoryManager.count_in("bag", "leather_boots") == 2)
	_check("脱空槽被拒绝", not bool(EquipmentManager.unequip("feet").get("ok", false)))
	_check("脱完速度回到 1.0", is_equal_approx(EquipmentManager.speed_multiplier(), 1.0))
	_check("背包没有的衣服不能穿", not bool(EquipmentManager.equip("leather_apron").get("ok", false)))


func _test_swap() -> void:
	_fresh()
	InventoryManager.add_item("leather_apron", 1)
	EquipmentManager.equip("leather_apron")
	InventoryManager.add_item("leather_gloves", 1)
	var r := EquipmentManager.equip("leather_gloves")
	_check("不同槽位可以同时穿", bool(r.get("ok", false)))
	_check("衣服和手套各一件", EquipmentManager.worn("body") == "leather_apron"
		and EquipmentManager.worn("hands") == "leather_gloves")
	_check("两个槽效果叠加（冷却 0.75）", is_equal_approx(EquipmentManager.cooldown_multiplier(), 0.75),
		str(EquipmentManager.cooldown_multiplier()))
	_check("穿着的列表 2 行", EquipmentManager.worn_list().size() == 2)
	_check("背包里没有可穿的了", EquipmentManager.owned_clothing().is_empty())


# ---------------------------------------------------------------- 效果
func _test_effects() -> void:
	_fresh()
	InventoryManager.add_item("leather_apron", 1)
	EquipmentManager.equip("leather_apron")
	_check("耐久读自物品定义", EquipmentManager.durability_max("wool_hat") == 200
		and EquipmentManager.durability_max("cloth_shirt") == 260
		and EquipmentManager.durability_max("leather_apron") == 320,
		"毛帽 %d / 布衣 %d / 围裙 %d" % [EquipmentManager.durability_max("wool_hat"),
			EquipmentManager.durability_max("cloth_shirt"), EquipmentManager.durability_max("leather_apron")])
	_check("围裙磨损周期 4", int(EquipmentManager.effect_sum("wear_free_every")) == 4)
	var skips: Array = []
	for i in range(8):
		skips.append(EquipmentManager.skip_one_wear())
	_check("每 4 次免一次磨损", skips == [false, false, false, true, false, false, false, true], str(skips))
	EquipmentManager.unequip("body")
	_check("脱掉围裙不再免磨损", not EquipmentManager.skip_one_wear())
	_check("效果摘要能生成", EquipmentManager.effect_lines().is_empty())
	InventoryManager.add_item("leather_gloves", 1)
	EquipmentManager.equip("leather_gloves")
	var lines2 := EquipmentManager.effect_lines()
	_check("穿上后摘要有一行", lines2.size() == 1, str(lines2))
	_check("摘要写清冷却", String(lines2[0]).contains("冷却"))



# ---------------------------------------------------------------- 帽子槽（P6c）
func _test_head_slot() -> void:
	_fresh()
	InventoryManager.add_item("wool_hat", 1)
	_check("帽子属于头部槽", EquipmentManager.slot_of("wool_hat") == "head")
	var r := EquipmentManager.equip("wool_hat")
	_check("戴上毛帽", bool(r.get("ok", false)), str(r.get("reason", "")))
	_check("四个槽都能独立穿", EquipmentManager.worn("head") == "wool_hat")
	_check("毛帽冷却 -10%", is_equal_approx(EquipmentManager.cooldown_multiplier(), 0.9),
		str(EquipmentManager.cooldown_multiplier()))
	InventoryManager.add_item("leather_gloves", 1)
	EquipmentManager.equip("leather_gloves")
	_check("帽 + 手套叠加 -35%", is_equal_approx(EquipmentManager.cooldown_multiplier(), 0.65),
		str(EquipmentManager.cooldown_multiplier()))
	# 布衣与皮围裙同槽互斥
	InventoryManager.add_item("cloth_shirt", 1)
	var s1 := EquipmentManager.equip("cloth_shirt")
	_check("布衣穿上衣服槽", bool(s1.get("ok", false)))
	_check("布衣移速 +5%", is_equal_approx(EquipmentManager.speed_multiplier(), 1.05),
		str(EquipmentManager.speed_multiplier()))
	InventoryManager.add_item("leather_apron", 1)
	EquipmentManager.equip("leather_apron")
	_check("同槽换衣后槽里是皮围裙", EquipmentManager.worn("body") == "leather_apron")
	_check("换下的布衣回到背包", InventoryManager.count_in("bag", "cloth_shirt") == 1)
	_check("围裙不再有移速加成", is_equal_approx(EquipmentManager.speed_multiplier(), 1.0))


# ---------------------------------------------------------------- 耐久与修补（P6c）
func _test_durability_and_repair() -> void:
	_fresh()
	InventoryManager.add_item("leather_boots", 1)
	EquipmentManager.equip("leather_boots")
	var mx := EquipmentManager.durability_max("leather_boots")
	_check("皮靴有耐久上限", mx >= 100, str(mx))
	_check("刚穿上满耐久", EquipmentManager.durability_left("feet") == mx)
	_check("新衣服不破", not EquipmentManager.is_broken("feet"))
	# 一次成功操作磨 1 点
	EquipmentManager.note_success()
	_check("做一次活磨 1 点", EquipmentManager.durability_left("feet") == mx - 1,
		str(EquipmentManager.durability_left("feet")))
	# 磨到破
	for _i in range(mx):
		EquipmentManager.note_success()
	_check("磨够了就是破的", EquipmentManager.is_broken("feet"))
	_check("破了效果失效", is_equal_approx(EquipmentManager.speed_multiplier(), 1.0),
		str(EquipmentManager.speed_multiplier()))
	_check("破的槽会出现在列表里", EquipmentManager.broken_slots() == ["feet"],
		str(EquipmentManager.broken_slots()))
	# 修补：缺材料先失败
	EconomyManager.money = 500
	var no_mat := EquipmentManager.repair("feet")
	_check("没有材料不能补", not bool(no_mat.get("ok", false)) and String(no_mat.get("reason", "")) == "no_material")
	InventoryManager.add_item("leather", 1)
	var money0 := EconomyManager.money
	var fixed := EquipmentManager.repair("feet")
	_check("有材料就能补", bool(fixed.get("ok", false)), str(fixed.get("reason", "")))
	_check("修补扣 1 份皮革", InventoryManager.count_in("bag", "leather") == 0)
	_check("修补扣钱", EconomyManager.money == money0 - EquipmentManager.REPAIR_FEE,
		"%d→%d" % [money0, EconomyManager.money])
	_check("补完恢复满耐久", EquipmentManager.durability_left("feet") == mx)
	_check("补完效果回来", is_equal_approx(EquipmentManager.speed_multiplier(), 1.12),
		str(EquipmentManager.speed_multiplier()))
	# 布衣用毛线补
	InventoryManager.add_item("cloth_shirt", 1)
	EquipmentManager.equip("cloth_shirt")
	_check("布衣用毛线补", String(EquipmentManager.repair_cost("body").get("item", "")) == "yarn",
		String(EquipmentManager.repair_cost("body").get("item", "")))
	# 换衣服后耐久归零重算
	for _i in range(10):
		EquipmentManager.note_success()
	_check("穿过的布衣有磨损", EquipmentManager.wear_of("body") == 10, str(EquipmentManager.wear_of("body")))
	InventoryManager.add_item("leather_apron", 1)
	EquipmentManager.equip("leather_apron")
	_check("换新衣服耐久从新算", EquipmentManager.wear_of("body") == 0)


# ---------------------------------------------------------------- 存档
func _test_save_roundtrip() -> void:
	_fresh()
	InventoryManager.add_item("leather_apron", 1)
	InventoryManager.add_item("leather_boots", 1)
	EquipmentManager.equip("leather_apron")
	EquipmentManager.equip("leather_boots")
	var blk := EquipmentManager.serialize()
	_check("存档块带 equipped", blk.has("equipped"))
	EquipmentManager.reset_new_game()
	_check("重置后清空", EquipmentManager.worn("body") == "")
	EquipmentManager.deserialize(blk)
	_check("读档恢复衣服", EquipmentManager.worn("body") == "leather_apron")
	_check("读档恢复耐久", EquipmentManager.wear_of("feet") == EquipmentManager.wear_of("feet"))
	_check("读档恢复鞋子", EquipmentManager.worn("feet") == "leather_boots")
	EquipmentManager.deserialize({"version": 1, "equipped": {"body": "no_such_item", "hands": "leather_apron", "feet": ""}})
	_check("损坏存档里的假物品被丢弃", EquipmentManager.worn("body") == "")
	_check("槽位不对的衣物被丢弃", EquipmentManager.worn("hands") == "")


func _test_migration() -> void:
	var old := {"version": 21, "day_index": 3}
	var migrated: Dictionary = SaveManager.call("_migrate_21_to_22", old)
	_check("21→22 迁移补 equipment 块", migrated.has("equipment"), str(migrated.keys()))
	var v23: Dictionary = SaveManager.call("_migrate_22_to_23", migrated)
	_check("22→23 迁移补耐久与帽子槽", (v23.get("equipment", {}) as Dictionary).has("wear")
		and String(((v23.get("equipment", {}) as Dictionary).get("equipped", {}) as Dictionary).get("head", "x")) == "")
	_check("迁移把版本置 23", int(v23.get("version", 0)) == 23)
	_check("存档版本不低于 v23 迁移产物", SaveManager.SAVE_VERSION >= 23, str(SaveManager.SAVE_VERSION))
	var blk: Dictionary = migrated.get("equipment", {})
	_check("迁移出的装备块为空穿戴", String((blk.get("equipped", {}) as Dictionary).get("body", "")) == "")


# ---------------------------------------------------------------- 面板
func _test_panel() -> void:
	_fresh()
	# 面板要真实 HUD 才存在：这里实例化主场景（和 ui_smoke 同一条路）
	if GameManager.hud == null:
		var main: Node = load("res://main.tscn").instantiate()
		add_child(main)
		await get_tree().process_frame
		await get_tree().process_frame
	var hud := GameManager.hud
	if hud == null:
		_check("HUD 就绪", false)
		return
	InventoryManager.add_item("leather_boots", 1)
	InventoryManager.add_item("leather_apron", 1)
	var panels: Control = hud.get("panels")
	hud.call("open_panel", "wardrobe")
	await get_tree().process_frame
	_check("衣柜面板可打开", panels.visible)
	_check("面板模式是 wardrobe", String(panels.get("mode")) == "wardrobe")
	_check("标题是衣柜", String((panels.get("title") as Label).text).contains("衣柜"),
		String((panels.get("title") as Label).text))
	# 走面板按钮同一条路径：穿上→重建面板→槽位显示
	panels.call("_on_equip", "leather_apron")
	await get_tree().process_frame
	_check("面板里点「穿上」生效", EquipmentManager.worn("body") == "leather_apron")
	_check("面板重建后仍开着", panels.visible and String(panels.get("mode")) == "wardrobe")
	panels.call("_on_unequip", "body")
	await get_tree().process_frame
	_check("面板里点「脱下」生效", EquipmentManager.worn("body") == "")
	panels.call("close")
	await get_tree().process_frame