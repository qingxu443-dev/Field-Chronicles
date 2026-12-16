extends Node
## 铁链端到端测试（v1.26 采铁场开放 + 熔炼线打通）
## 覆盖：采铁场配置与开放状态 / 选址建成扣款 / 日结出铁矿石 / 现场领取进背包 /
##       工坊 W3 金属区炼铁锭（2 矿石 → 1 锭，60 分钟）/ 铁锭换精钢锄 / 存档往返。
## 运行：godot --headless --path <project> res://tests/test_iron_chain.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 铁链端到端测试 ========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	_test_defs()
	_test_chain()
	_test_save_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 铁链端到端通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	SaveManager.start_new_game()
	BuildingManager.clear_all()
	WorldObjectManager.reset()
	IndustryManager.reset_new_game()
	ConstructionManager.reset()
	CraftingManager.reset()
	WorkshopManager.reset()
	ToolStateService.reset_to_defaults()
	TimeManager.day_index = 3
	TimeManager.season = 0
	TimeManager.total_minutes = 600
	EconomyManager.money = 50000


## 在老农场里找一块合法 4×4 的产业用地（候选格的树石当场清掉）
func _free_cell() -> Vector2i:
	var r := Rect2i(9, 10, 22, 14)
	var y := r.position.y
	while y + 4 <= r.end.y:
		var x := r.position.x
		while x + 4 <= r.end.x:
			var c := Vector2i(x, y)
			for yy in range(c.y, c.y + 4):
				for xx in range(c.x, c.x + 4):
					var cell := Vector2i(xx, yy)
					if not WorldObjectManager.is_cleared(cell):
						WorldObjectManager.mark_cleared(cell)
			if bool(IndustryManager.check_placement("iron_mine", c).get("ok", false)):
				return c
			x += 4
		y += 4
	return Vector2i(-1, -1)


# ---------------------------------------------------------------- I1 配置
func _test_defs() -> void:
	lines.append("[I1] 采铁场与熔炼线配置")
	var d: Dictionary = IndustryManager.def_of("iron_mine")
	_check("采铁场定义存在", not d.is_empty())
	_check("采铁场已开放", IndustryManager.is_enabled("iron_mine"))
	_check("没有 disabled_reason", String(d.get("disabled_reason", "")) == "", String(d.get("disabled_reason", "")))
	_check("采铁场产出铁矿石", String(d.get("output_item", "")) == "iron_ore", String(d.get("output_item", "")))
	_check("首座 2400", int(d.get("base_price", 0)) == 2400, str(d.get("base_price", 0)))
	_check("日产 0.5/1.0/2.0", str(d.get("daily_yield", [])) == "[0.5, 1.0, 2.0]" or (d.get("daily_yield", []) as Array).size() == 3 and absf(float((d.get("daily_yield", []) as Array)[0]) - 0.5) < 0.001,
		str(d.get("daily_yield", [])))
	_check("建筑表有采铁场实体", BuildingManager.has_def("industry_iron_mine"))
	_check("建筑表采铁场占 4×4", str(BuildingManager.defs["industry_iron_mine"].get("size", [])) == "[4, 4]",
		str(BuildingManager.defs["industry_iron_mine"].get("size", [])))
	var rec: Dictionary = CraftingManager.recipe("workshop_smelt_iron")
	_check("炼铁配方存在", not rec.is_empty())
	var cost: Array = rec.get("cost", [])
	var out_d: Dictionary = rec.get("out", {})
	_check("炼铁是 2 矿 → 1 锭", cost.size() == 1 and String((cost[0] as Dictionary).get("item", "")) == "iron_ore"
		and int((cost[0] as Dictionary).get("need", 0)) == 2 and String(out_d.get("item", "")) == "iron_ingot"
		and int(out_d.get("n", 0)) == 1, str(cost) + " / " + str(out_d))
	_check("炼铁耗时 60 分钟", int(rec.get("minutes", 0)) == 60, str(rec.get("minutes", 0)))
	_check("炼铁要求工坊 W3", int(rec.get("requires_level", 0)) == 3, str(rec.get("requires_level", 0)))
	_check("金属区 W3 施工项目存在", ConstructionManager.has_project("workshop_upgrade_w3"))
	var w3: Dictionary = ConstructionManager.project("workshop_upgrade_w3")
	var needs_ore := false
	for m in w3.get("materials", []):
		if String((m as Dictionary).get("item", "")) == "iron_ore":
			needs_ore = true
	_check("W3 施工要铁矿石", needs_ore, str(w3.get("materials", [])))
	var steel: Dictionary = ToolStateService.tier_defs("tool_hoe")[1]
	var up: Dictionary = steel.get("upgrade", {})
	_check("钢制锄头要 2 铁锭 + 1 木板", String(up.get("requires_building", "")) == "workshop" and int(up.get("requires_level", 0)) == 3
		and _mat_need(up, "iron_ingot") == 2 and _mat_need(up, "plank") == 1, str(up.get("materials", [])))


func _mat_need(up: Dictionary, item: String) -> int:
	for m in up.get("materials", []):
		if String((m as Dictionary).get("item", "")) == item:
			return int((m as Dictionary).get("need", 0))
	return 0


# ---------------------------------------------------------------- I2 全链路
func _test_chain() -> void:
	lines.append("[I2] 采铁场 → 铁矿石 → 铁锭 → 精钢锄")
	_fresh()
	var cell := _free_cell()
	_check("老农场里有合法 4×4 产业用地", cell.x >= 0, str(cell))
	if cell.x < 0:
		return
	var b: Dictionary = IndustryManager.buy_site("iron_mine", cell)
	_check("采铁场建成", bool(b.get("ok", false)), str(b))
	_check("扣掉首座 2400 金", EconomyManager.money == 50000 - 2400, str(EconomyManager.money))
	var key := String((b.get("site", {}) as Dictionary).get("key", ""))
	_check("站点可查", not IndustryManager.site(key).is_empty())

	var day := TimeManager.day_index
	for i in range(8):
		IndustryManager.settle_day(day + i)
	_check("8 天攒下 4 块铁矿石", absf(IndustryManager.stored_of(key) - 4.0) < 0.01, str(IndustryManager.stored_of(key)))
	var cl: Dictionary = IndustryManager.claim(key)
	_check("现场领取 4 块", bool(cl.get("ok", false)) and int(cl.get("amount", 0)) == 4, str(cl))
	_check("铁矿石进背包", InventoryManager.count_in("bag", "iron_ore") == 4, str(InventoryManager.count_in("bag", "iron_ore")))

	# 没有工坊时炼不了
	var early: Dictionary = CraftingManager.can_start("workshop_smelt_iron")
	_check("没建成工坊时炼铁被拦下", not bool(early.get("ok", false)), str(early))

	BuildingManager.force_place("workshop", Vector2i(48, 10))
	WorkshopManager.apply_upgrade(3)
	_check("工坊升到 W3", WorkshopManager.level == 3, str(WorkshopManager.level))
	_check("炼铁配方已解锁", CraftingManager.is_unlocked("workshop_smelt_iron"), CraftingManager.lock_reason("workshop_smelt_iron"))

	TimeManager.total_minutes = 600
	for round_i in range(2):
		var st: Dictionary = CraftingManager.start("workshop_smelt_iron")
		_check("第 %d 炉开工" % (round_i + 1), bool(st.get("ok", false)), str(st))
		_check("第 %d 炉开工即扣 2 矿石" % (round_i + 1),
			InventoryManager.count_in("bag", "iron_ore") == 2 - round_i * 2, str(InventoryManager.count_in("bag", "iron_ore")))
		TimeManager.advance_minutes(59)
		_check("第 %d 炉 59 分钟还没出" % (round_i + 1), CraftingManager.output_rows().is_empty(), str(CraftingManager.output_rows()))
		TimeManager.advance_minutes(1)
		var rows: Array = CraftingManager.output_rows()
		var has_ingot := false
		for raw in rows:
			if String((raw as Dictionary).get("item", "")) == "iron_ingot" and int((raw as Dictionary).get("n", 0)) >= 1:
				has_ingot = true
		_check("第 %d 炉 60 分钟出锅铁锭" % (round_i + 1), has_ingot, str(rows))
		var got: Dictionary = CraftingManager.collect()
		_check("第 %d 炉取走铁锭" % (round_i + 1), bool(got.get("ok", false)), str(got))
	_check("背包有 2 块铁锭", InventoryManager.count_in("bag", "iron_ingot") == 2, str(InventoryManager.count_in("bag", "iron_ingot")))
	_check("矿石已用完", InventoryManager.count_in("bag", "iron_ore") == 0, str(InventoryManager.count_in("bag", "iron_ore")))

	InventoryManager.add_to("bag", "plank", 1)
	var q: Dictionary = ToolStateService.upgrade_quote("tool_hoe")
	_check("精钢锄可以升级", bool(q.get("ok", false)), str(q))
	var up: Dictionary = ToolStateService.upgrade("tool_hoe")
	_check("锄头换成精钢档", bool(up.get("ok", false)) and ToolStateService.tier("tool_hoe") == 1, str(up))
	_check("精钢锄耐久上限 180", ToolStateService.max_durability("tool_hoe") == 180, str(ToolStateService.max_durability("tool_hoe")))
	_check("铁锭被扣光", InventoryManager.count_in("bag", "iron_ingot") == 0 and InventoryManager.count_in("warehouse", "iron_ingot") == 0, "bag=%d" % InventoryManager.count_in("bag", "iron_ingot"))


# ---------------------------------------------------------------- I3 存档往返
func _test_save_roundtrip() -> void:
	lines.append("[I3] 存档往返")
	var site_snap: Dictionary = IndustryManager.serialize()
	var tool_snap: Dictionary = ToolStateService.serialize()
	var ws_snap: Dictionary = WorkshopManager.serialize()
	var keys_before: Array = IndustryManager.sites.keys()
	_check("存档里有采铁场", keys_before.size() >= 1, str(keys_before))
	var k := String(keys_before[0])
	var stored_before := IndustryManager.stored_of(k)

	IndustryManager.reset_new_game()
	WorkshopManager.reset()
	ToolStateService.reset_to_defaults()
	IndustryManager.deserialize(site_snap)
	WorkshopManager.deserialize(ws_snap)
	ToolStateService.deserialize(tool_snap)

	_check("读档后站点回来", not IndustryManager.site(k).is_empty(), k)
	_check("读档后定义仍是 iron_mine", String(IndustryManager.site(k).get("def_id", "")) == "iron_mine", str(IndustryManager.site(k)))
	_check("读档后现场库存不变", absf(IndustryManager.stored_of(k) - stored_before) < 0.01, "%s vs %s" % [str(IndustryManager.stored_of(k)), str(stored_before)])
	_check("读档后工坊仍是 W3", WorkshopManager.level == 3, str(WorkshopManager.level))
	_check("读档后锄头仍是精钢档", ToolStateService.tier("tool_hoe") == 1, str(ToolStateService.tier("tool_hoe")))