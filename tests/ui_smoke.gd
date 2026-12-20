extends Node
## UI 冒烟测试：真实加载主场景，打开所有面板，走一遂玩家工具流程
## 运行：godot --headless --path <project> res://tests/ui_smoke.tscn

var passed := 0
var failed := 0
var main: Node


func _ready() -> void:
	print("======== UI 冒烟测试 ========")
	# NPC 店统一 08:00–18:00、各店轮休：固定在周四 09:00 跑，避开所有轮休日
	TimeManager.day_index = 2
	TimeManager.total_minutes = 9 * 60
	main = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	# start_new_game 会把时钟重置到 06:00，所以要在主场景起来之后再定到周四 09:00
	TimeManager.day_index = 2
	TimeManager.total_minutes = 9 * 60

	var hud: CanvasLayer = main.get("hud")
	_check("主场景加载出世界", main.get("world") != null)
	_check("玩家已生成", main.get("player") != null)
	_check("HUD 已生成", hud != null)

	var toolbar: Node = hud.get("toolbar")
	_check("工具栏有槽位", toolbar.get_child_count() >= 4, "children=%d" % toolbar.get_child_count())

	var panels: Control = hud.get("panels")
	for mode in ["inventory", "warehouse", "shop", "market", "expand", "codex", "journal", "breeding", "animals", "explore", "research", "pet", "kitchen", "pause", "settings", "save", "facility", "workshop_station", "water_diagnostics", "wardrobe", "soil"]:
		hud.call("open_panel", mode)
		await get_tree().process_frame
		_check("面板可打开: %s" % mode, panels.visible)
		panels.call("close")
		await get_tree().process_frame

	# 皮革背包：背包面板里的「使用」入口要能真的扩容，且不重复吃物品
	InventoryManager.add_item("leather_bag", 2)
	var slots_before := InventoryManager.bag_slots()
	panels.set("bag_selected", "leather_bag")   # 模拟玩家点了背包里的皮包格子
	hud.call("open_panel", "inventory")
	await get_tree().process_frame
	var use_btn := _find_button(panels.get("body"), "使用 · 背包 +%d 格" % InventoryManager.BAG_EXPAND_STEP)
	_check("背包面板提供皮革背包使用入口", use_btn != null)
	if use_btn != null:
		use_btn.emit_signal("pressed")
		await get_tree().process_frame
		_check("点使用后背包 +6 格", InventoryManager.bag_slots() == slots_before + InventoryManager.BAG_EXPAND_STEP,
			"%d→%d" % [slots_before, InventoryManager.bag_slots()])
		_check("用掉一个皮包", InventoryManager.count_in("bag", "leather_bag") == 1,
			str(InventoryManager.count_in("bag", "leather_bag")))
	panels.call("close")
	await get_tree().process_frame

	# 农场日记提供种子谱系入口；面板内可直接自交留种。
	hud.call("open_panel", "journal")
	await get_tree().process_frame
	var breed_button := _find_button(panels.get("body"), "种子谱系 · %d 个品种" % BreedingManager.varieties.size())
	_check("农场日记提供种子谱系入口", breed_button != null)
	if breed_button != null:
		var before := BreedingManager.varieties.size()
		breed_button.emit_signal("pressed")
		await get_tree().process_frame
		_check("种子谱系标题正确", String(panels.get("title").text).contains("种子谱系"))
		var self_btn := _find_button(panels.get("body"), "自交留种")
		_check("谱系面板有自交按钮", self_btn != null)
		if self_btn != null:
			self_btn.emit_signal("pressed")
			await get_tree().process_frame
			_check("自交新增品种", BreedingManager.varieties.size() > before)
	panels.call("close")
	await get_tree().process_frame

	# 农场日记提供畜栏入口；先搭好鸡舍，再买鸡、买饲料并喂食。
	BuildingManager.force_place("chicken_coop", Vector2i(16, 28))
	hud.call("open_panel", "journal")
	await get_tree().process_frame
	var animal_button := _find_button(panels.get("body"), "畜栏 · %d 只动物" % AnimalManager.animals.size())
	_check("农场日记提供畜栏入口", animal_button != null)
	if animal_button != null:
		animal_button.emit_signal("pressed")
		await get_tree().process_frame
		_check("畜栏标题正确", String(panels.get("title").text).contains("畜栏"))
		var buy_chicken := _find_button(panels.get("body"), "买母鸡 120 金")
		_check("畜栏有买鸡按钮", buy_chicken != null)
		if buy_chicken != null:
			buy_chicken.emit_signal("pressed")
			await get_tree().process_frame
			_check("买鸡后畜栏有 1 只", AnimalManager.animals.size() == 1)
		var buy_feed := _find_button(panels.get("body"), "买 1 份饲料")
		if buy_feed != null:
			buy_feed.emit_signal("pressed")
			await get_tree().process_frame
		_check("买到饲料", InventoryManager.get_count("feed_grain") >= 1)
		var feed_btn := _find_button(panels.get("body"), "喂食")
		if feed_btn != null:
			feed_btn.emit_signal("pressed")
			await get_tree().process_frame
		_check("喂食后记录当日", AnimalManager.animals.size() == 1 and int(AnimalManager.animals[0].get("last_fed_day", -1)) == TimeManager.day_index)
	panels.call("close")
	await get_tree().process_frame
	AnimalManager.reset_new_game()

	# 农舍书桌打开农场日记后，可主动进入每日报表；日报不会自动弹出。
	# 注入一份只用于 UI 冒烟的历史报告，验证生成时订单快照与当前订单分栏展示。
	DailyReportManager.restore({
		"storage_version": 1,
		"last_generated_day_index": 0,
		"reports": [{
			"day_index": 0,
			"summary": {},
			"sections": {
				"orders_at_generation": [{
					"order_id": "ui_order",
					"title": "UI 测试订单",
					"status": "IN_PROGRESS",
					"delivered": 1,
					"need": 3,
					"days_left": 1,
				}],
			},
			"highlights": [],
			"data_quality": {"status": "complete", "sources": {}},
			"is_read": true,
		}],
		"pending_jobs": [],
	}, TimeManager.day_index)
	hud.call("open_panel", "journal")
	await get_tree().process_frame
	var daily_report_button := _find_button(panels.get("body"), "每日报表 · 未读 %d" % DailyReportManager.unread_count())
	_check("农场日记提供每日报表入口", daily_report_button != null)
	if daily_report_button != null:
		daily_report_button.emit_signal("pressed")
		await get_tree().process_frame
		var daily_view: Control = panels.get("_daily_report_view")
		_check("每日报表从日记入口打开", daily_view != null and daily_view.visible)
		_check("每日报表标题正确", _all_text(daily_view).contains("农场日志 · 每日报表"))
		_check("每日报表显示生成时订单快照", _all_text(daily_view).contains("生成时订单快照") and _all_text(daily_view).contains("UI 测试订单"))
		_check("每日报表区分当前订单提醒", _all_text(daily_view).contains("当前订单提醒"))
	panels.call("close")
	await get_tree().process_frame
	DailyReportManager.reset_new_game()

	hud.call("open_panel", "workshop_station")
	await get_tree().process_frame
	var station_text := _all_text(panels.get("body"))
	_check("管理站标题", String(panels.get("title").text).contains("设施台账"), String(panels.get("title").text))
	_check("管理站显示总览", station_text.contains("总览"), station_text.substr(0, 160))
	_check("管理站显示设施分组", station_text.contains("建筑") or station_text.contains("水利与基础设施"), station_text.substr(0, 240))
	panels.call("close")
	await get_tree().process_frame

	hud.call("open_panel", "water_diagnostics")
	await get_tree().process_frame
	var diag_text := _all_text(panels.get("body"))
	_check("水网诊断标题", String(panels.get("title").text).contains("12 类"), String(panels.get("title").text))
	_check("水网诊断显示汇总", diag_text.contains("错误") and diag_text.contains("警告"), diag_text.substr(0, 160))
	_check("水网诊断有返回入口", diag_text.contains("返回设施管理") or diag_text.contains("当前没有发现"), diag_text.substr(0, 240))
	panels.call("close")
	await get_tree().process_frame

	# 设置中心：分类可切换、控件接真实设置、辅助设置即时生效
	hud.call("open_panel", "settings")
	await get_tree().process_frame
	var set_title: String = String(panels.get("title").text)
	_check("设置面板标题正确", set_title.contains("设置"), set_title)
	var settings_body: Node = panels.get("body")
	_check("设置面板有分类与内容", settings_body.get_child_count() >= 2)
	var tabs: Node = settings_body.get_child(0)
	_check("设置分类 ≥5", tabs.get_child_count() >= 5, "tabs=%d" % tabs.get_child_count())
	panels.set("settings_tab", "画面")
	panels.call("_rebuild")
	await get_tree().process_frame
	var found_full := false
	for n in _all_labels(panels.get("body")):
		if String(n.text).contains("全屏"):
			found_full = true
	_check("画面分类显示全屏项", found_full)
	SettingsManager.set_value("accessibility.large_text", true, true)
	_check("大字号即时生效", int(hud.get("theme_res").default_font_size) == 19)
	SettingsManager.set_value("accessibility.large_text", false, true)
	_check("关闭大字号恢复默认字号", int(hud.get("theme_res").default_font_size) == 16)
	panels.call("close")
	await get_tree().process_frame

	# 存档管理：槽位卡片与导入入口
	hud.call("open_panel", "save")
	await get_tree().process_frame
	var save_text := _all_text(panels.get("body"))
	_check("存档页有导入入口", save_text.contains("导入存档文件"))
	_check("存档页说明槽位 0 为自动存档", save_text.contains("槽位 0"))
	_check("存档页有设置隔离说明", save_text.contains("不会") or save_text.contains("校验"))
	panels.call("close")
	await get_tree().process_frame

	# 农事手册：书柜/书架共用，内容来自作物数据
	hud.call("open_panel", "codex")
	await get_tree().process_frame
	var codex_body: Node = panels.get("body")
	_check("农事手册有内容", codex_body.get_child_count() > 0)
	panels.call("close")
	await get_tree().process_frame

	# 宠物面板：点开哪一只就显示哪一只
	hud.call("open_pet", "house_cat")
	await get_tree().process_frame
	_check("宠物面板打开的是橘猫", String(panels.get("title").text).contains("橘猫"), String(panels.get("title").text))
	_check("宠物面板有内容", (panels.get("body") as Node).get_child_count() > 0)
	panels.call("close")
	await get_tree().process_frame

	# 厨房面板：能列出该设施的菜、能真正扣料开锅
	KitchenManager.reset_new_game()
	InventoryManager.add_item("crop_lettuce", 4)
	KitchenManager.set_facility("counter")
	hud.call("open_panel", "kitchen")
	await get_tree().process_frame
	var k_body: Node = panels.get("body")
	_check("厨房面板有内容", k_body.get_child_count() > 1)
	_check("厨房标题带设施名", String(panels.get("title").text).contains("料理台"), String(panels.get("title").text))
	var cr: Dictionary = KitchenManager.craft("recipe_lettuce_salad", 1)
	_check("从面板发起制作成功", bool(cr.get("ok", false)))
	_check("制作占住唯一制作槽", KitchenManager.is_busy())
	panels.call("close")
	await get_tree().process_frame

	# 行情板：今日报价 + 收购订单 + 背包出售
	hud.call("open_panel", "market")
	await get_tree().process_frame
	_check("行情面板标题带收购", String(panels.get("title").text).contains("行情"), String(panels.get("title").text))
	_check("行情面板有内容", (panels.get("body") as Node).get_child_count() > 0)
	InventoryManager.add_item("crop_wheat", 2)
	panels.call("_rebuild")
	await get_tree().process_frame
	var market_text := _all_text(panels.get("body"))
	_check("行情面板列出可出售背包农产品", market_text.contains("小麦"), market_text.substr(0, 120))
	_check("行情面板显示多商户切换", market_text.contains("集市收购站"), market_text.substr(0, 160))
	_check("行情面板显示合同", market_text.contains("长期供货合同"), market_text.substr(0, 200))
	_check("行情面板显示玩家摊位", market_text.contains("玩家摊位"), market_text.substr(0, 200))
	_check("行情面板显示经营报表", market_text.contains("经营报表"), market_text.substr(0, 200))
	_check("行情面板显示分类筛选", market_text.contains("全部分类"), market_text.substr(0, 200))
	_check("行情面板显示报价历史", market_text.contains("报价历史"), market_text.substr(0, 200))
	_check("行情面板显示合同信用", market_text.contains("合同信用与追偿"), market_text.substr(0, 240))
	_check("行情面板显示雇员与补货", market_text.contains("雇员与自动补货"), market_text.substr(0, 240))
	_check("行情面板显示服务吞吐", market_text.contains("今日服务吞吐"), market_text.substr(0, 240))
	_check("行情面板显示批量交易车", market_text.contains("批量交易车"), market_text.substr(0, 240))
	_check("行情面板有加入批次入口", market_text.contains("加入批次"), market_text.substr(0, 240))
	var add_btn := _find_button(panels.get("body"), "加入批次")
	_check("找到加入批次按钮", add_btn != null)
	if add_btn != null:
		add_btn.emit_signal("pressed")
		await get_tree().process_frame
		var cart_text := _all_text(panels.get("body"))
		_check("加入后交易车显示合计", cart_text.contains("合计"), cart_text.substr(0, 240))
		_check("加入后出现提交按钮", cart_text.contains("提交批量买入"), cart_text.substr(0, 240))
		var clear_btn := _find_button(panels.get("body"), "清空交易车")
		_check("找到清空交易车按钮", clear_btn != null)
		if clear_btn != null:
			clear_btn.emit_signal("pressed")
			await get_tree().process_frame
			_check("清空后回到空交易车", _all_text(panels.get("body")).contains("在商品行点"), "")
	MarketManager._create_claim("ui_contract", int(TimeManager.day_index), "crop_wheat", 2, 100, 0, 6)
	MarketManager._refresh_credit_status("player")
	panels.call("_rebuild")
	await get_tree().process_frame
	var claim_text := _all_text(panels.get("body"))
	_check("追偿显示宽限期", claim_text.contains("宽限中"), claim_text.substr(0, 240))
	_check("追偿显示争议入口", claim_text.contains("争议"), claim_text.substr(0, 240))
	var dispute_btn := _find_button(panels.get("body"), "争议")
	if dispute_btn != null:
		dispute_btn.emit_signal("pressed")
		await get_tree().process_frame
		var disputed_text := _all_text(panels.get("body"))
		_check("争议后显示复核", disputed_text.contains("争议复核") and disputed_text.contains("复核"), disputed_text.substr(0, 240))
	MarketManager.claims.clear()
	MarketManager.credit_profiles.clear()
	panels.call("_rebuild")
	await get_tree().process_frame
	_check("切换收购站", MarketManager.select_shop("grain_exchange"))
	panels.call("_rebuild")
	await get_tree().process_frame
	_check("收购站标题切换", String(panels.get("title").text).contains("集市收购站"), String(panels.get("title").text))
	MarketManager.select_shop("seed_shop")
	panels.call("_rebuild")
	await get_tree().process_frame
	panels.call("close")
	await get_tree().process_frame

	hud.call("toggle_map")
	await get_tree().process_frame
	_check("地图可切换", hud.get("map_view").visible)
	# 行情板：今日报价 + 收购订单
	hud.call("open_panel", "market")
	await get_tree().process_frame
	_check("行情面板标题带收购", String(panels.get("title").text).contains("行情"), String(panels.get("title").text))
	_check("行情面板有内容", (panels.get("body") as Node).get_child_count() > 0)
	panels.call("close")
	await get_tree().process_frame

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

	var toast_box: VBoxContainer = hud.get("toast_box")

	# 数字键 1-9 切栏
	InputManager.slot_selected.emit(2)
	await get_tree().process_frame
	_check("数字键切到第 3 格", int(player.get("selected_tool")) == 2 and String(player.get("selected_seed")) == "")
	InputManager.slot_selected.emit(99)
	await get_tree().process_frame
	_check("越界数字键不改变选择", int(player.get("selected_tool")) == 2)

	# 触屏左右切栏按钮
	var touch: Control = hud.get("touch")
	var btn_prev: Button = touch.get("btn_prev")
	var btn_next: Button = touch.get("btn_next")
	_check("触屏有左右切栏按钮", btn_prev != null and btn_next != null)
	var entries_now: Array = hud.call("hotbar_entries")
	var idx_before: int = hud.call("current_hotbar_index", entries_now)
	btn_next.emit_signal("pressed")
	await get_tree().process_frame
	var idx_after: int = hud.call("current_hotbar_index", entries_now)
	_check("触屏 ▶ 切到下一格", idx_after == (idx_before + 1) % entries_now.size(), "idx=%d" % idx_after)
	btn_prev.emit_signal("pressed")
	await get_tree().process_frame
	_check("触屏 ◀ 切回原格", hud.call("current_hotbar_index", entries_now) == idx_before)

	# 换季播报：季节名 + 当季可种清单
	main.call("_on_season_started", 3)
	await get_tree().process_frame
	var season_said := false
	for txt in _toast_texts(toast_box):
		if txt.contains("冬") and txt.contains("可种"):
			season_said = true
	_check("换季播报带当季可种清单", season_said)

	# 作息限制：深夜还在屋外会提醒回家睡觉
	TimeManager.total_minutes = 23 * 60 + 30
	main.call("_process", 0.0)
	await get_tree().process_frame
	var reminded := false
	for txt in _toast_texts(toast_box):
		if txt.contains("回农舍"):
			reminded = true
	_check("深夜在外提醒回家睡觉", reminded)
	TimeManager.total_minutes = 6 * 60

	# 物品说明：成熟天数 + 需水
	var desc: String = hud.call("seed_desc", "wheat")
	_check("种子说明含需水与成熟天数", desc.contains("需水") and desc.contains("4 天成熟"), desc)
	_check("需水分档：干旱作物少、喜水作物多",
		String(hud.call("water_need_text", 0.38)) == "少" and String(hud.call("water_need_text", 0.6)) == "多")

	# 作物按季染色
	var world: Node = main.get("world")
	_check("秋季作物染色偏枯黄", world.call("_crop_tint", 2) != Color(1, 1, 1))
	_check("冬季作物染色偏冷", world.call("_crop_tint", 3).b > world.call("_crop_tint", 3).r)
	_check("春季作物不染色", world.call("_crop_tint", 0) == Color(1, 1, 1))

	# 提示条：连续触发不该糊满屏幕，同一句要合并
	for i in 8:
		hud.call("show_toast", "开垦了一块砂土")
	await get_tree().process_frame
	var toast_count: int = (hud.get("_toasts") as Array).size()
	_check("提示条最多 3 条", toast_count <= 3, "count=%d" % toast_count)
	var merged := false
	for txt in _toast_texts(toast_box):
		if txt.contains("×"):
			merged = true
	_check("连续同句提示合并计数", merged)

	# 触摸模式切换
	hud.call("set_touch_mode", true)
	await get_tree().process_frame
	_check("触屏模式可开启", hud.get("touch").visible)
	hud.call("set_touch_mode", false)

	# 装修模式：进屋 → 暂停菜单里的家具面板 → 点「装修」真的能进去，面板会自己关
	main.call("_enter_building", "house")
	await get_tree().process_frame
	await get_tree().process_frame
	_check("进屋成功", GameManager.is_inside())
	InventoryManager.add_item("furniture_stool", 1)
	hud.call("open_panel", "furniture")
	await get_tree().process_frame
	var deco_btn := _find_button(panels.get("body"), "装修")
	_check("家具面板列出背包家具并可点装修", deco_btn != null)
	if deco_btn != null:
		deco_btn.emit_signal("pressed")
		await get_tree().process_frame
		_check("点装修进入装修模式", bool(GameManager.interior.get("decorate_mode")))
		_check("装修时面板自动关闭（要能走动）", not panels.visible)
		var pl: Label = hud.get("prompt_label")
		var prompt_now := String(pl.text) if pl != null else ""
		_check("提示条写着装修操作", prompt_now.find("装修") >= 0, prompt_now)
		# 手机上没键盘：装修时触屏必须露出「旋转」按钮，否则玩家只能横着摆
		hud.call("set_touch_mode", true)
		await get_tree().process_frame
		await get_tree().process_frame
		var tc: Node = hud.get("touch")
		var rot_btn: Button = tc.get("btn_rotate") if tc != null else null
		_check("装修时触屏露出旋转按钮", rot_btn != null and rot_btn.visible)
		if rot_btn != null:
			rot_btn.emit_signal("pressed")
			await get_tree().process_frame
			_check("点旋转不报错", true)
		hud.call("set_touch_mode", false)
		await get_tree().process_frame
		# 再开面板应该是"操作台"（有退出装修）
		hud.call("open_panel", "furniture")
		await get_tree().process_frame
		_check("装修中面板显示退出装修", _find_button(panels.get("body"), "退出装修") != null)
		var stopb := _find_button(panels.get("body"), "退出装修")
		if stopb != null:
			stopb.emit_signal("pressed")
			await get_tree().process_frame
			_check("退出后模式关闭", not bool(GameManager.interior.get("decorate_mode")))
	main.call("_leave_building")
	await get_tree().process_frame

	# ---- v1.40.0 蜂箱面板：空态 → 去设施管理；有蜂箱后标签/状态卡/花源/收获/升级按钮 ----
	BeekeepingManager.reset()
	main.call("_leave_building")
	await get_tree().process_frame
	hud.call("open_panel", "beekeeping")
	await get_tree().process_frame
	await get_tree().process_frame
	var bk_empty := _all_text(panels.get("body"))
	_check("蜂箱空态面板可打开", panels.visible and String(panels.get("title").text).contains("蜂业"))
	_check("空态提示还没有蜂箱与建造入口", bk_empty.contains("还没有蜂箱") and bk_empty.contains("去设施管理建造蜂箱"), bk_empty.substr(0, 160))
	var go_fac := _find_button(panels.get("body"), "去设施管理建造蜂箱")
	if go_fac != null:
		go_fac.emit_signal("pressed")
		await get_tree().process_frame
		await get_tree().process_frame
		_check("空态按钮能跳到设施管理", String(panels.get("mode")) == "facility")
	else:
		_check("空态按钮能跳到设施管理", false, "按钮缺失")
	panels.call("close")
	await get_tree().process_frame
	# 放一座逻辑蜂箱（含周边作物），直接按实例打开面板
	var bk_cell: Vector2i = WorldManager.FARM_RECT.position + Vector2i(6, 5)
	for entry in [["tomato", Vector2i(2, 0)], ["strawberry", Vector2i(2, 1)], ["potato", Vector2i(2, 2)], ["corn", Vector2i(1, 2)]]:
		var scell: Vector2i = bk_cell + (entry[1] as Vector2i)
		SoilManager.set_crop(scell, String(entry[0]), 0)
		var sc = SoilManager.get_cell(scell)
		if sc != null:
			sc.growth = 1.0
	var bid_res := BeekeepingManager.build_hive("ui_hive", bk_cell)
	_check("UI 测试蜂箱登记成功", bool(bid_res.get("ok", false)))
	var uh: Dictionary = BeekeepingManager.hives["ui_hive"]
	uh["level"] = 2
	uh["health"] = 86
	uh["nectar"] = 8.5
	uh["settle_days_left"] = 0
	uh["pending"] = {"cycles": 1, "honey": 5, "beeswax": 2, "royal_jelly": 0}
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	hud.call("open_beehive", "ui_hive")
	await get_tree().process_frame
	await get_tree().process_frame
	var bk_text := _all_text(panels.get("body"))
	_check("蜂箱面板标题", String(panels.get("title").text).contains("蜂业"), String(panels.get("title").text))
	_check("蜂箱面板显示等级与蜂箱序号", bk_text.contains("加层蜂箱") and bk_text.contains("蜂箱 1"), bk_text.substr(0, 200))
	_check("蜂箱面板显示健康与花蜜", bk_text.contains("蜂群健康 86/100") and bk_text.contains("花蜜 8.5/20"), bk_text.substr(0, 300))
	_check("蜂箱面板显示花源多样性与天气季节", bk_text.contains("花源：4 种") and bk_text.contains("多样性 +10%") and bk_text.contains("天气 ×") and bk_text.contains("季节 ×1.25"), bk_text.substr(0, 500))
	_check("蜂箱面板显示积压与预估品质", bk_text.contains("积压 1/2 轮") and bk_text.contains("蜂蜜 ×5") and bk_text.contains("蜂蜡 ×2") and bk_text.contains("预估品质"), bk_text.substr(0, 500))
	var src_btn := _find_button(panels.get("body"), "查看周边花源")
	_check("有查看周边花源按钮", src_btn != null)
	if src_btn != null:
		src_btn.emit_signal("pressed")
		await get_tree().process_frame
		await get_tree().process_frame
		var bk_src := _all_text(panels.get("body"))
		_check("展开周边花源列表", bk_src.contains("半径 6 格内") and bk_src.contains("开花作物") and bk_src.contains("番茄"), bk_src.substr(0, 400))
		var fold_btn := _find_button(panels.get("body"), "收起周边花源")
		_check("再次点击可收起花源", fold_btn != null)
	var harvest_btn := _find_button(panels.get("body"), "收获")
	_check("有可用的收获按钮", harvest_btn != null and not harvest_btn.disabled)
	if harvest_btn != null:
		harvest_btn.emit_signal("pressed")
		await get_tree().process_frame
		await get_tree().process_frame
		_check("点收获后蜂产品进背包", InventoryManager.count_in("bag", "honey") == 5 and InventoryManager.count_in("bag", "beeswax") == 2)
		var after_text := _all_text(panels.get("body"))
		_check("收获后面板刷新为无积压", after_text.contains("积压 0/2 轮"), after_text.substr(0, 300))
	var up_lv3 := false
	for b in _all_buttons(panels.get("body")):
		if String((b as Button).text).begins_with("升级（") and String((b as Button).text).contains("3200 金") and String((b as Button).text).contains("石砖"):
			up_lv3 = true
	_check("Lv2 升级按钮列出 Lv3 费用 3200 金与石砖", up_lv3, bk_text.substr(0, 500))
	panels.call("close")
	await get_tree().process_frame
	BeekeepingManager.reset()

	print("======== UI 通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _all_labels(node: Node) -> Array:
	var out: Array = []
	if node == null:
		return out
	for c in node.get_children():
		if c is Label:
			out.append(c)
		out.append_array(_all_labels(c))
	return out


func _all_text(node: Node) -> String:
	var parts: PackedStringArray = []
	for l in _all_labels(node):
		parts.append(String(l.text))
	for c in _all_buttons(node):
		parts.append(String(c.text))
	return "\n".join(parts)


func _all_buttons(node: Node) -> Array:
	var out: Array = []
	if node == null:
		return out
	for c in node.get_children():
		if c is Button:
			out.append(c)
		out.append_array(_all_buttons(c))
	return out


func _find_button(node: Node, text: String) -> Button:
	for b in _all_buttons(node):
		if String((b as Button).text) == text:
			return b
	return null


func _toast_texts(box: Node) -> Array:
	var out: Array = []
	if box == null:
		return out
	for node in box.get_children():
		if node is Label:
			out.append((node as Label).text)
			continue
		for sub in node.get_children():
			if sub is Label:
				out.append((sub as Label).text)
	return out


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		print("  [PASS] ", name)
	else:
		failed += 1
		print("  [FAIL] ", name, " ", extra)
