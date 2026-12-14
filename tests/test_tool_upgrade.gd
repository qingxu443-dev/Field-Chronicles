extends Node
## P6f 工具换钢刃测试：档位数据、工坊门槛、材料与费用校验、耐久比例继承、存档往返、材料链闭环。
## 运行：godot --headless --path <project> res://tests/test_tool_upgrade.tscn

var passed := 0
var failed := 0
var lines: Array = []

const SICKLE := "tool_sickle"
const HOE := "tool_hoe"
const SHEARS := "tool_shears"


func _ready() -> void:
	print("======== 沃野纪事 工具升级测试（P6f）========")
	TimeManager.running = false
	SaveManager.start_new_game()
	TimeManager.day_index = 1
	_test_defs()
	_test_gates()
	_test_upgrade_flow()
	_test_ratio_and_repair()
	_test_save_roundtrip()
	_test_material_chain()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 工具升级通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _reset() -> void:
	ToolStateService.reset_to_defaults()
	WorkshopManager.level = 0
	EconomyManager.money = 8000


func _workshop_and_metal() -> void:
	if not BuildingManager.is_placed("workshop"):
		BuildingManager.force_place("workshop", Vector2i(48, 10))
	WorkshopManager.apply_upgrade(3)


func _stock(need_ingot: int, need_plank: int) -> void:
	InventoryManager.add_to_warehouse("iron_ingot", need_ingot)
	InventoryManager.add_to_warehouse("plank", need_plank)


func _test_defs() -> void:
	lines.append("[P6f] 档位数据")
	for tid in [HOE, SICKLE, SHEARS]:
		_check("%s 有 2 档" % tid, ToolStateService.tier_defs(tid).size() == 2,
			str(ToolStateService.tier_defs(tid).size()))
	_check("普通镰刀耐久 100", ToolStateService.max_durability(SICKLE) == 100,
		str(ToolStateService.max_durability(SICKLE)))
	_check("普通羊毛剪耐久 60", ToolStateService.max_durability(SHEARS) == 60,
		str(ToolStateService.max_durability(SHEARS)))
	_check("水壶没有档位（本版不升级）", ToolStateService.tier_defs("tool_watering_can").is_empty())
	_check("种子袋没有档位", ToolStateService.tier_defs("tool_seed_bag").is_empty())
	_check("普通镰刀名字不带前缀", ToolStateService.display_name(SICKLE) == "镰刀",
		ToolStateService.display_name(SICKLE))
	var up: Array = ToolStateService.tier_defs(SICKLE)[1].get("upgrade", {}).get("materials", [])
	_check("精钢镰刀要 3 个铁锭", int((up[0] as Dictionary).get("need", 0)) == 3, str(up))


func _test_gates() -> void:
	lines.append("[P6f] 门槛")
	_reset()
	var q := ToolStateService.upgrade_quote(SICKLE)
	_check("没工坊时升不了", String(q.get("reason", "")) == "NEED_WORKSHOP", String(q.get("reason", "")))
	_workshop_and_metal()
	q = ToolStateService.upgrade_quote(SICKLE)
	_check("W3 后只差材料", String(q.get("reason", "")) == "INSUFFICIENT_MATERIALS", String(q.get("reason", "")))
	_check("报价里带每样材料的需求", (q.get("materials", []) as Array).size() == 2,
		"%s / %s" % [String(q.get("reason", "")), str(q.get("materials", []))])
	_stock(3, 1)
	EconomyManager.money = 10
	q = ToolStateService.upgrade_quote(SICKLE)
	_check("材料够但钱不够会拦住", String(q.get("reason", "")) == "INSUFFICIENT_MONEY", String(q.get("reason", "")))
	var r := ToolStateService.upgrade(SICKLE)
	_check("钱不够时升级失败", not bool(r.get("ok", true)))
	_check("失败后还是普通镰刀", ToolStateService.tier(SICKLE) == 0)


func _test_upgrade_flow() -> void:
	lines.append("[P6f] 升级事务")
	_reset()
	_workshop_and_metal()
	_stock(3, 1)
	EconomyManager.money = 400
	var ingot_before := InventoryManager.count_in("warehouse", "iron_ingot")
	var plank_before := InventoryManager.count_in("warehouse", "plank")
	ToolStateService.set_durability(SICKLE, 50)
	var money_before := EconomyManager.money
	var r := ToolStateService.upgrade(SICKLE)
	_check("镰刀升级成功", bool(r.get("ok", false)), String(r.get("text", "")))
	_check("档位变成 1", ToolStateService.tier(SICKLE) == 1, str(ToolStateService.tier(SICKLE)))
	_check("名字变精钢镰刀", ToolStateService.display_name(SICKLE) == "精钢镰刀",
		ToolStateService.display_name(SICKLE))
	_check("耐久上限变 180", ToolStateService.max_durability(SICKLE) == 180,
		str(ToolStateService.max_durability(SICKLE)))
	_check("扣了 140 金", money_before - EconomyManager.money == 140, str(money_before - EconomyManager.money))
	_check("扣掉 3 个铁锭", ingot_before - InventoryManager.count_in("warehouse", "iron_ingot") == 3,
		str(ingot_before - InventoryManager.count_in("warehouse", "iron_ingot")))
	_check("扣掉 1 块木板", plank_before - InventoryManager.count_in("warehouse", "plank") == 1,
		str(plank_before - InventoryManager.count_in("warehouse", "plank")))
	_check("耐久按比例继承 50/100 → 90/180", ToolStateService.durability(SICKLE) == 90,
		str(ToolStateService.durability(SICKLE)))
	var again := ToolStateService.upgrade_quote(SICKLE)
	_check("满档后再报价返回 NO_MORE_TIER", String(again.get("reason", "")) == "NO_MORE_TIER",
		String(again.get("reason", "")))
	# 锄头 / 剪刀各自独立
	_check("锄头仍是普通", ToolStateService.tier(HOE) == 0)
	_stock(6, 2)
	EconomyManager.money = 400
	var rh := ToolStateService.upgrade(HOE)
	var rs := ToolStateService.upgrade(SHEARS)
	_check("锄头升级成功", bool(rh.get("ok", false)), String(rh.get("text", "")))
	_check("剪刀升级成功", bool(rs.get("ok", false)), String(rs.get("text", "")))
	_check("精钢锄头耐久 180", ToolStateService.max_durability(HOE) == 180)
	_check("精钢羊毛剪耐久 110", ToolStateService.max_durability(SHEARS) == 110)


func _test_ratio_and_repair() -> void:
	lines.append("[P6f] 耐久继承与维修")
	_reset()
	_workshop_and_metal()
	_stock(3, 1)
	EconomyManager.money = 500
	ToolStateService.set_durability(SICKLE, 1)
	ToolStateService.upgrade(SICKLE)
	_check("1/100 升级后至少留 1 点，不会变废铁", ToolStateService.durability(SICKLE) >= 1,
		str(ToolStateService.durability(SICKLE)))
	ToolStateService.set_durability(SICKLE, 0)
	_check("精钢镰刀也能坏", ToolStateService.is_broken(SICKLE))
	var q := ToolStateService.repair_quote(SICKLE)
	_check("维修报价按 180 上限算缺失", int(q.get("missing", 0)) == 180, str(q.get("missing", 0)))
	var before := EconomyManager.money
	ToolStateService.repair(SICKLE)
	_check("修满回到 180/180", ToolStateService.durability(SICKLE) == 180,
		str(ToolStateService.durability(SICKLE)))
	_check("维修不会降上限", ToolStateService.max_durability(SICKLE) == 180)
	_check("维修确实扣钱", EconomyManager.money < before)


func _test_save_roundtrip() -> void:
	lines.append("[P6f] 存档")
	_reset()
	_workshop_and_metal()
	_stock(3, 1)
	EconomyManager.money = 500
	ToolStateService.upgrade(SICKLE)
	ToolStateService.set_durability(SICKLE, 120)
	var data := ToolStateService.serialize()
	var tier_saved := int(((data["states"] as Dictionary)[SICKLE] as Dictionary).get("tier", -1))
	_check("存档里带档位", tier_saved == 1, str(tier_saved))
	ToolStateService.reset_to_defaults()
	_check("重置后回普通", ToolStateService.tier(SICKLE) == 0)
	ToolStateService.deserialize(data)
	_check("读档恢复精钢", ToolStateService.tier(SICKLE) == 1, str(ToolStateService.tier(SICKLE)))
	_check("读档恢复耐久 120", ToolStateService.durability(SICKLE) == 120,
		str(ToolStateService.durability(SICKLE)))
	# 老存档没有 tier 字段：按普通档读，不报错
	var legacy := {"states": {SICKLE: {"durability_current": 70}}}
	ToolStateService.deserialize(legacy)
	_check("老存档默认普通档", ToolStateService.tier(SICKLE) == 0)
	_check("老存档耐久照常", ToolStateService.durability(SICKLE) == 70,
		str(ToolStateService.durability(SICKLE)))


func _test_material_chain() -> void:
	lines.append("[P6f] 材料链")
	var ore_nodes := 0
	ForageManager.ensure_loaded()
	for raw in ForageManager.nodes:
		if String((raw as Dictionary).get("item", "")) == "iron_ore":
			ore_nodes += 1
	_check("野外有铁矿露头", ore_nodes >= 3, str(ore_nodes))
	var stone_block_recipe := {}
	var smelt_recipe := {}
	for r in CraftingManager.recipe_list():
		var rd: Dictionary = r
		if String(rd.get("id", "")) == "workshop_make_stone_block":
			stone_block_recipe = rd
		if String(rd.get("id", "")) == "workshop_smelt_iron":
			smelt_recipe = rd
	_check("有凿石砖配方", not stone_block_recipe.is_empty())
	_check("凿石砖要求 W2", int(stone_block_recipe.get("requires_level", 0)) == 2,
		str(stone_block_recipe.get("requires_level", 0)))
	_check("有炼铁配方", not smelt_recipe.is_empty())
	_check("炼铁要求 W3", int(smelt_recipe.get("requires_level", 0)) == 3,
		str(smelt_recipe.get("requires_level", 0)))
	_check("工坊 W3 已在阶段表启用", WorkshopManager.stage_enabled(3))
	_check("W2 石材区也已启用", WorkshopManager.stage_enabled(2))
	_check("有石材区施工项目", ConstructionManager.has_project("workshop_upgrade_w2"))
	_check("有金属区施工项目", ConstructionManager.has_project("workshop_upgrade_w3"))
	_check("W3 施工依赖 W2", (ConstructionManager.project("workshop_upgrade_w3").get("requires", []) as Array).has("workshop_upgrade_w2"))
	_check("铁矿石可卖", bool(EconomyManager.catalog_entry("iron_ore").get("sellable", false)))
	_check("铁锭可卖", bool(EconomyManager.catalog_entry("iron_ingot").get("sellable", false)))