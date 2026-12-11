extends Node
## UI 冒烟测试：真实加载主场景，打开所有面板，走一遍玩家工具流程
## 运行：godot --headless --path <project> res://tests/ui_smoke.tscn

var passed := 0
var failed := 0
var main: Node


func _ready() -> void:
	print("======== UI 冒烟测试 ========")
	main = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame

	var hud: CanvasLayer = main.get("hud")
	_check("主场景加载出世界", main.get("world") != null)
	_check("玩家已生成", main.get("player") != null)
	_check("HUD 已生成", hud != null)

	var toolbar: Node = hud.get("toolbar")
	_check("工具栏有槽位", toolbar.get_child_count() >= 4, "children=%d" % toolbar.get_child_count())

	var panels: Control = hud.get("panels")
	for mode in ["inventory", "warehouse", "shop", "pause", "save"]:
		hud.call("open_panel", mode)
		await get_tree().process_frame
		_check("面板可打开: %s" % mode, panels.visible)
		panels.call("close")
		await get_tree().process_frame

	hud.call("toggle_map")
	await get_tree().process_frame
	_check("地图可切换", hud.get("map_view").visible)
	hud.call("toggle_map")

	# 玩家工具流程
	var player: Node = main.get("player")
	player.call("set_tool", 0)
	var cell: Vector2i = WorldManager.FARM_RECT.position + Vector2i(11, 2)
	player.call("_tool_hoe", cell)
	var c = SoilManager.get_cell(cell)
	_check("锄头开垦成功", c != null and c.tilled)

	InventoryManager.add_item("seed_wheat", 3)
	var seeds_before := InventoryManager.get_count("seed_wheat")
	player.call("set_seed", "wheat")
	player.call("_tool_seed", cell)
	_check("播种成功", c.crop_id == "wheat")
	_check("播种消耗种子", InventoryManager.get_count("seed_wheat") == seeds_before - 1)

	player.call("set_tool", 1)
	var m0: float = c.moisture
	player.call("_tool_water", cell)
	_check("水壶提升湿度", c.moisture > m0)

	c.growth = 1.0
	player.call("set_tool", 2)
	player.call("_tool_sickle", cell)
	_check("镰刀收获入包", InventoryManager.get_count("crop_wheat") > 0)

	# 滚轮切栏 + 物品说明浮层
	var entries: Array = hud.call("hotbar_entries")
	var start_idx: int = hud.call("current_hotbar_index", entries)
	hud.call("cycle_hotbar", 1)
	await get_tree().process_frame
	var next_idx: int = hud.call("current_hotbar_index", entries)
	_check("滚轮向下切到下一格", next_idx == (start_idx + 1) % entries.size(), "idx=%d" % next_idx)
	hud.call("cycle_hotbar", -1)
	await get_tree().process_frame
	_check("滚轮向上切回原格", hud.call("current_hotbar_index", entries) == start_idx)
	var popup: Control = hud.get("item_popup")
	_check("物品说明浮层出现", popup != null and popup.visible)
	var popup_name: Label = hud.get("popup_name")
	_check("浮层显示物品名称", popup_name != null and popup_name.text != "")

	# 作息限制：深夜还在屋外会提醒回家睡觉
	TimeManager.total_minutes = 23 * 60 + 30
	main.call("_process", 0.0)
	await get_tree().process_frame
	var toast_box: VBoxContainer = hud.get("toast_box")
	var reminded := false
	if toast_box != null:
		for ch in toast_box.get_children():
			if ch is Label and (ch as Label).text.contains("回农舍"):
				reminded = true
	_check("深夜在外提醒回家睡觉", reminded)
	TimeManager.total_minutes = 6 * 60

	# 触摸模式切换
	hud.call("set_touch_mode", true)
	await get_tree().process_frame
	_check("触屏模式可开启", hud.get("touch").visible)
	hud.call("set_touch_mode", false)

	print("======== UI 通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		print("  [PASS] ", name)
	else:
		failed += 1
		print("  [FAIL] ", name, " ", extra)
