extends Node
## P4 肥料闭环：堆肥物品、工具栏肥料槽、施肥动作、库存与目标校验
## 运行：godot --headless --path <project> res://tests/test_fertilizer.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 施肥闭环测试（P4）========")
	await get_tree().process_frame
	TimeManager.running = false
	var main = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	var player = main.get("player")
	_check("主场景生成玩家", player != null)
	if player == null:
		_finish()
		return
	await _run(player)
	_finish()


func _finish() -> void:
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 施肥闭环通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _cell() -> Vector2i:
	for k in SoilManager.cells.keys():
		if SoilManager.cells.has(k + Vector2i(1, 0)):
			return k
	return Vector2i(12, 14)


func _run(player) -> void:
	var cell := _cell()
	var c := SoilManager.get_cell(cell)
	c.tilled = true
	c.crop_id = ""
	SoilManager.set_nutrients(cell, 40, 40, 40)
	InventoryManager.add_item("compost", 2)
	_check("背包拿到 2 袋堆肥", InventoryManager.get_count("compost") == 2)

	player.call("set_fertilizer", "compost")
	_check("选中肥料后清空种子选择", String(player.get("selected_seed")) == "")
	_check("选中肥料后切到种子袋工具位", ToolStateService.tool_id_for_index(int(player.get("selected_tool"))) == "tool_seed_bag")

	player.call("_tool_fertilize", cell)
	_check("施一袋补 N/P/K 各 8", is_equal_approx(c.n, 48.0) and is_equal_approx(c.p, 48.0) and is_equal_approx(c.k, 48.0),
		"n=%.1f p=%.1f k=%.1f" % [c.n, c.p, c.k])
	_check("施肥扣一袋库存", InventoryManager.get_count("compost") == 1)

	player.call("_tool_fertilize", cell)
	_check("第二袋继续叠加", is_equal_approx(c.n, 56.0), "n=%.1f" % c.n)
	_check("用完自动取消选中", String(player.get("selected_fertilizer")) == "" and InventoryManager.get_count("compost") == 0)

	var before := c.n
	player.call("set_fertilizer", "compost")
	player.call("_tool_fertilize", cell)
	_check("没库存时不施肥也不改地", is_equal_approx(c.n, before), "n=%.1f" % c.n)

	var bare := Vector2i(cell.x + 1, cell.y)
	var bc := SoilManager.get_cell(bare)
	bc.tilled = false
	SoilManager.set_nutrients(bare, 20, 20, 20)
	InventoryManager.add_item("compost", 1)
	HotbarService.move_from_bag("compost", HotbarService.first_empty())
	player.call("set_fertilizer", "compost")
	player.call("_tool_fertilize", bare)
	_check("未开垦的地拒绝施肥", is_equal_approx(bc.n, 20.0) and InventoryManager.get_count("compost") == 1,
		"n=%.1f compost=%d" % [bc.n, InventoryManager.get_count("compost")])

	# 工具栏：肥料拖进物品栏后点格能选中
	var entries: Array = GameManager.hud.call("hotbar_entries")
	var fidx := -1
	for i in entries.size():
		if String(entries[i].get("kind", "")) == "fertilizer":
			fidx = i
	_check("工具栏出现肥料槽", fidx >= 0, "entries=%d" % entries.size())
	if fidx >= 0:
		GameManager.hud.call("select_hotbar", fidx)
		_check("点肥料槽即选中堆肥", String(player.get("selected_fertilizer")) == "compost")
		_check("点肥料槽不会误选种子", String(player.get("selected_seed")) == "")
		player.call("_tool_fertilize", cell)
		_check("从工具栏选中后施肥生效", is_equal_approx(c.n, 64.0) and InventoryManager.get_count("compost") == 0,
			"n=%.1f" % c.n)

	# 切换回工具会清掉肥料选择，避免“锄头 + 堆肥”的混合状态
	InventoryManager.add_item("compost", 1)
	player.call("set_fertilizer", "compost")
	player.call("set_tool", 0)
	_check("切回锄头清空肥料选择", String(player.get("selected_fertilizer")) == "")
	_check("切回锄头也不残留种子", String(player.get("selected_seed")) == "")
