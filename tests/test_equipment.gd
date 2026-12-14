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
	var expect := {"leather_apron": "body", "leather_gloves": "hands", "leather_boots": "feet"}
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
	for rid in ["tannery_apron", "tannery_gloves", "tannery_boots"]:
		_check("配方存在 %s" % rid, recipes.has(rid))
		if not recipes.has(rid):
			continue
		var rr: Dictionary = recipes[rid]
		var outs: Array = rr.get("outputs", [])
		_check("%s 有产出" % rid, not outs.is_empty())
		_check("%s 在皮骨作坊" % rid, String(rr.get("facility", "")) == "tannery")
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
	_check("读档恢复鞋子", EquipmentManager.worn("feet") == "leather_boots")
	EquipmentManager.deserialize({"version": 1, "equipped": {"body": "no_such_item", "hands": "leather_apron", "feet": ""}})
	_check("损坏存档里的假物品被丢弃", EquipmentManager.worn("body") == "")
	_check("槽位不对的衣物被丢弃", EquipmentManager.worn("hands") == "")


func _test_migration() -> void:
	var old := {"version": 21, "day_index": 3}
	var migrated: Dictionary = SaveManager.call("_migrate_21_to_22", old)
	_check("21→22 迁移补 equipment 块", migrated.has("equipment"), str(migrated.keys()))
	_check("迁移把版本置 22", int(migrated.get("version", 0)) == 22)
	_check("主存档版本为 22", SaveManager.SAVE_VERSION == 22, str(SaveManager.SAVE_VERSION))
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