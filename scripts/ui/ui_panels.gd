extends Control

const DAILY_REPORT_PANEL_SCRIPT := preload("res://scripts/daily_report/daily_report_panel.gd")
const DRAG_SLOT_SCRIPT := preload("res://scripts/ui/drag_slot.gd")
const BEEKEEPING_PANEL_SCRIPT := preload("res://scripts/ui/beekeeping_panel.gd")
const LOGISTICS_PANEL_SCRIPT := preload("res://scripts/ui/logistics_panel.gd")
## 面板容器：背包 / 仓库 / 商店 / 农事手册 / 厨房 / 暂停 / 存档读档
## 同一个面板按 mode 重建内容，避免多套界面重复代码

var _slot_menu: PopupMenu = null
var _menu_payload: Dictionary = {}
var _menu_mode := ""
var drag_active := false
var host: CanvasLayer
var dim: ColorRect
var frame: PanelContainer
var title: Label
var body: VBoxContainer
var mode: String = ""
var kitchen_batch: int = 1
var town_shop_active_slot: int = -1   # v1.35.0 炉边小馆：当前正在选菜上架的橱窗格
var town_shop_confirm_remove: int = -1  # v1.35.0 炉边小馆：过期菜取出二次确认格
var journal_filter: String = ""   # D8 日记筛选（空 = 全部）
var pet_id: String = ""          # D9 当前打开的宠物
var settings_tab: String = "音频"   # SET：当前设置分类
var pending_delete_slot: int = -1    # 存档删除二次确认
var pending_import: Dictionary = {}  # 导入预览/确认
var pending_export_slot: int = -1
var pending_make_demo := false      # 演示存档覆盖确认
var _keep_scroll := -1               # 面板重建时要还原的滚动位置（-1 表示不还原）
var pending_demolish: String = ""   # 设施拆除二次确认
var _market_confirm_accept: String = ""  # 市场接单二次确认（订单 id）
var mill_instance_id: String = ""       # 当前打开的磨坊设施实例
var beekeeping_focus_id: String = ""   # v1.40.0 当前打开的蜂箱实例
var winery_focus_id: String = ""      # v1.49.0 当前打开的酿酒棚实例
var logistics_focus_tab: int = 0       # v1.43.0 物流面板默认页签
var profile_page: String = "overview"     # D23 档案页当前分页
const WATER_DEF_IDS := ["water_pump", "water_tank", "water_sprinkler", "water_pipe", "water_valve", "windmill", "water_wheel"]
const AUTOMATION_DEF_IDS := ["seed_drill", "harvester", "auto_care_station"]
const COMPOST_DEF_IDS := ["compost_bin"]
const PROCESSING_DEF_IDS := ["mill", "jam_workshop", "dryer", "slaughterhouse", "tannery", "loom"]
const POND_DEF_IDS := ["pond_natural", "pond_pro"]
const ANIMAL_DEF_IDS := ["chicken_coop", "cow_barn", "sheep_pen", "pig_pen"]
const BEEHIVE_DEF_IDS := ["beehive"]
const WINERY_DEF_IDS := ["winery"]
const MARKET_CATEGORY_NAMES := {
	"produce": "农产品", "seed": "种子", "crafted": "加工品", "tools": "工具",
	"furniture": "家具", "special": "其他",
}
var bag_selected: String = ""      # 背包当前选中的物品（网格点选）
var reader_book: String = ""        # v1.57.0：正在翻的配方书（book_reader 面板）
var _market_category: String = ""   # 市场分类筛选（空 = 全部）
var _market_cat_ids: Array = []
var _market_qty: int = 1            # 单商品批量数量，切换筛选不重置
var _market_cart: Dictionary = {}   # 多商品交易车 item_id -> qty
var _market_cart_side: String = "buy"
var _market_cart_token: String = ""
var _market_history_item: String = ""
var _slaughter_confirm_id: String = ""   # 奶牛宰杀二次确认：记住第二次仍待确认的动物
var export_dialog: FileDialog
var import_dialog: FileDialog
var _daily_report_view: Control
var _daily_report_button: Button = null
var _soil_only_issue: bool = true  # 土壤台账：默认只列需要处理的地
var _breed_a: String = ""          # 育种：杂交父本 A
var _breed_b: String = ""          # 育种：杂交父本 B


func setup(host_ref: CanvasLayer) -> void:
	host = host_ref
	mouse_filter = Control.MOUSE_FILTER_STOP
	# 铺满视口：手机是 20:9 之类的宽屏，写死 1280×720 会只剩中间一块、四周留黑边
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visible = false
	_build_shell()
	_fit_viewport()
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_on_viewport_resized):
		vp.size_changed.connect(_on_viewport_resized)
	if not KitchenManager.task_changed.is_connected(_on_kitchen_changed):
		KitchenManager.task_changed.connect(_on_kitchen_changed)
	if not DailyReportManager.reports_changed.is_connected(_on_daily_reports_changed):
		DailyReportManager.reports_changed.connect(_on_daily_reports_changed)
	if not AnimalManager.animals_changed.is_connected(_on_animals_changed):
		AnimalManager.animals_changed.connect(_on_animals_changed)
	if not LivestockTradeService.orders_changed.is_connected(_on_livestock_orders_changed):
		LivestockTradeService.orders_changed.connect(_on_livestock_orders_changed)
	if not SlaughterService.queue_changed.is_connected(_on_slaughter_changed):
		SlaughterService.queue_changed.connect(_on_slaughter_changed)


func _on_viewport_resized() -> void:
	_fit_viewport()
	if visible:
		_layout_frame()


## 遮罩铺满视口，面板居中并可随屏幕尺寸伸缩（2.2:1 的宽屏也能完整显示）
func _fit_viewport() -> void:
	if get_parent() is Control and (get_parent() as Control).size.x > 0:
		# 挂在 UIRoot 下时跟着 UIRoot 走（它已扣掉刘海/手势条的安全区）
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if dim != null:
		dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_layout_frame()


## 可用的 UI 矩形：优先用父级（已扣安全区），没有父级就退回视口
func _ui_rect_size() -> Vector2:
	if get_parent() is Control:
		var p := (get_parent() as Control).size
		if p.x > 0 and p.y > 0:
			return p
	return get_viewport_rect().size


func _layout_frame() -> void:
	if frame == null:
		return
	var vp := _ui_rect_size()
	# 桌面固定 936×596；屏幕更小时按 94% 收缩，绝不超出可用区域。
	# 旧实现把 custom_minimum_size 写死 936×560，在 960×540 的手机上会顶出屏幕下沿。
	var w := minf(936.0, vp.x * 0.94)
	var h := minf(596.0, vp.y * 0.9)
	frame.custom_minimum_size = Vector2.ZERO
	frame.size = Vector2(w, h)
	# 子内容最小宽度偶尔会把容器撑大几像素（例如 936→942）；
	# 按实际尺寸重新居中，否则面板会整体偏右、看起来像没对齐。
	var real := frame.size
	real.x = minf(real.x, vp.x * 0.98)
	real.y = minf(real.y, vp.y * 0.96)
	frame.position = ((vp - real) * 0.5).round()
	frame.pivot_offset = real * 0.5


func _on_kitchen_changed() -> void:
	if visible and mode == "kitchen":
		call_deferred("_rebuild")


func _on_animals_changed() -> void:
	if visible and mode == "animals":
		call_deferred("_rebuild")


func _on_slaughter_changed() -> void:
	if visible and mode == "slaughter":
		call_deferred("_rebuild")


func _on_livestock_orders_changed() -> void:
	if visible and mode == "livestock_market":
		call_deferred("_rebuild")


func _on_daily_reports_changed() -> void:
	if _daily_report_button != null and is_instance_valid(_daily_report_button):
		_daily_report_button.text = "每日报表 · 未读 %d" % DailyReportManager.unread_count()
	if visible and mode == "daily_report" and _daily_report_view != null:
		_daily_report_view.set_reports(DailyReportManager.get_history(), DailyReportManager.current_orders())
		_daily_report_view.set_processing_status(DailyReportManager.processing_status())


func _build_shell() -> void:
	dim = ColorRect.new()
	dim.color = Color(0.04, 0.05, 0.04, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	# 遮罩必须铺满整个 UI 区，否则宽屏上右半边世界还是亮的，看着像"弹窗贴边"
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	frame = PanelContainer.new()
	frame.name = "PanelFrame"
	# 内容最小宽度再大也不许把面板顶出屏幕；超出部分交给内部滚动
	frame.clip_contents = true
	frame.position = Vector2(172, 62)
	frame.size = Vector2(936, 596)
	frame.custom_minimum_size = Vector2(936, 596)
	add_child(frame)

	var v := VBoxContainer.new()
	frame.add_child(v)

	var head := HBoxContainer.new()
	v.add_child(head)
	title = Label.new()
	title.text = "背包"
	title.add_theme_font_size_override("font_size", 24)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var close_btn := _btn("关闭 (Esc)")
	close_btn.pressed.connect(close)
	head.add_child(close_btn)

	body = VBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(body)


# ---------------------------------------------------------------- 开关
## 当前容器面板指向的容器（D6）
var container_id: String = ""


func open_container(cid: String) -> void:
	container_id = cid
	open("container")


## P3：磨坊面板（按设施实例打开，生产状态在 ProductionManager）
func open_mill(instance_id: String) -> void:
	mill_instance_id = instance_id
	open("mill")


## D9：宠物面板
func open_pet(pid: String) -> void:
	pet_id = pid
	open("pet")


## v1.49.0：酿酒棚面板（按实例打开）
func open_winery(instance_id: String) -> void:
	winery_focus_id = instance_id
	open("winery")


## v1.40.0：蜂箱面板（按实例打开）
func open_beehive(instance_id: String) -> void:
	beekeeping_focus_id = instance_id
	open("beekeeping")


## v1.43.0：物流面板（四页签）
func open_logistics(focus_tab: int = 0) -> void:
	logistics_focus_tab = focus_tab
	open("logistics")


func open(new_mode: String) -> void:
	# 换面板/重开面板都清掉接单确认态，避免上次的待确认订单跨面板残留
	_market_confirm_accept = ""
	_keep_scroll = -1
	if new_mode != "town_shop_pick":
		town_shop_active_slot = -1
	if new_mode != "town_shop_display":
		town_shop_confirm_remove = -1
	if visible and new_mode == mode:
		close()
		return
	_fit_viewport()
	var was_visible := visible
	mode = new_mode
	visible = true
	if not was_visible:
		GameManager.push_ui()
	GameManager.set_paused(true)
	if new_mode == "codex":
		AudioManager.play_sfx("sfx.interior.book_open")
	elif new_mode == "container":
		AudioManager.play_sfx("sfx.interior.storage_open")
	_build()
	# 面板出场：轻微放大 + 淡入，避免硬切；耗时 0.16s，不挡操作
	if not was_visible and frame != null:
		frame.modulate.a = 0.0
		frame.scale = Vector2(0.975, 0.975)
		var tw := create_tween().set_parallel(true)
		tw.tween_property(frame, "modulate:a", 1.0, 0.12)
		tw.tween_property(frame, "scale", Vector2.ONE, 0.16).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


## v1.57.0：从背包里点书翻开（已经在翻另一本就直接换页，不关面板）
func open_book(book_id: String) -> void:
	reader_book = book_id
	if visible and mode == "book_reader":
		_keep_scroll = _current_scroll()
		_build()
		_keep_scroll = -1
		return
	open("book_reader")


func close() -> void:
	if drag_active:
		# 拖拽途中误点关闭：先把拖拽收尾，面板留着
		drag_active = false
		return
	if not visible:
		return
	if _daily_report_view != null:
		_daily_report_view.visible = false
	dim.visible = true
	frame.visible = true
	AudioManager.play_ui("ui.close")
	if mode == "codex":
		AudioManager.play_sfx("sfx.interior.book_close")
	elif mode == "container":
		AudioManager.play_sfx("sfx.interior.storage_close")
	visible = false
	mode = ""
	if GameManager.ui_open_count > 0:
		GameManager.pop_ui()
	GameManager.set_paused(false)


func _rebuild() -> void:
	# 延迟重建可能在面板关闭后才执行；mode 为空时再进 _build 会递归空转
	if not visible or mode == "":
		return
	# 记住当前滚动位置：否则在畜栏喂完一只，列表回到顶部，还得再滑半天找第二只
	_keep_scroll = _current_scroll()
	_build()


# ---------------------------------------------------------------- 构建
func refresh() -> void:
	if not visible:
		return
	_keep_scroll = _current_scroll()
	_build()
	_keep_scroll = -1


func _build() -> void:
	_daily_report_button = null
	if _daily_report_view != null:
		_daily_report_view.visible = false
	dim.visible = true
	frame.visible = true
	for c in body.get_children():
		body.remove_child(c)
		c.queue_free()
	match mode:
		"inventory": _build_inventory()
		"warehouse": _build_warehouse()
		"container": _build_container()
		"shop": _build_shop()
		"market": _build_market()
		"expand": _build_expand()
		"land": _build_land()
		"craft": _build_craft()
		"codex": _build_codex()
		"festival": _build_festival()
		"journal": _build_journal()
		"breeding": _build_breeding()
		"animals": _build_animals()
		"livestock_market": _build_livestock_market()
		"slaughter": _build_slaughter()
		"explore": _build_explore()
		"daily_report": _build_daily_report()
		"research": _build_research()
		"pet": _build_pet()
		"kitchen": _build_kitchen()
		"community_kitchen": _build_community_kitchen()
		"town_shop_buy": _build_town_shop_buy()
		"town_shop_display": _build_town_shop_display()
		"town_shop_pick": _build_town_shop_pick()
		"town_shop_register": _build_town_shop_register()
		"town_shop_upgrade": _build_town_shop_upgrade()
		"town_shop_staff": _build_town_shop_staff()
		"town_shop_promo": _build_town_shop_promo()
		"orchard": _build_orchard()
		"vineyard": _build_vineyard()
		"beekeeping": _build_beekeeping()
		"winery": _build_winery()
		"tavern_buy": _build_tavern_buy()
		"tavern": _build_tavern()
		"tavern_bar": _build_tavern_at("bar")
		"tavern_wall": _build_tavern_at("wall")
		"tavern_cellar": _build_tavern_at("cellar")
		"tavern_register": _build_tavern_at("register")
		"recipe_books": _build_recipe_books()
		"book_reader": _build_book_reader()
		"logistics": _build_logistics()
		"industry": _build_industry()
		"pause": _build_pause()
		"settings": _build_settings()
		"save": _build_save()
		"facility": _build_facility()
		"workshop_station": _build_workshop_station()
		"workshop_upgrade": _build_workshop_upgrade()
		"workshop_craft": _build_workshop_craft()
		"water_diagnostics": _build_water_diagnostics()
		"dialogue": _build_dialogue()
		"mill": _build_mill()
		"wardrobe": _build_wardrobe()
		"soil": _build_soil()
		"pond": _build_pond()
		"profile": _build_profile()
		"town_board": _build_town_board()
		"town_market": _build_town_market()
		"furniture": _build_furniture()
		"quests": _build_quests()
	# 不同面板内容最小尺寸不同；每次重建后重新居中，避免二级面板被内容顶偏
	_layout_frame()
	call_deferred("_layout_frame")
	_restore_scroll()


## 当前面板的滚动位置；没有滚动区或没滚过就返回 0
func _current_scroll() -> int:
	var sc := _first_scroll(body)
	return int(sc.scroll_vertical) if sc != null else 0


func _first_scroll(n: Node) -> ScrollContainer:
	# 取最后一个：_build 是先摘旧节点再加新节点，新滚动区永远排在后面
	var found: ScrollContainer = null
	for c in n.get_children():
		if c is ScrollContainer:
			found = c as ScrollContainer
		else:
			var deep := _first_scroll(c)
			if deep != null:
				found = deep
	return found


## 等一帧让新列表量完高度再设滚动，否则会被 clamp 回 0
func _restore_scroll() -> void:
	if _keep_scroll <= 0:
		_keep_scroll = -1
		return
	var target := _keep_scroll
	_keep_scroll = -1
	var sc := _first_scroll(body)
	if sc == null:
		return
	# 先设一次（内容已按旧尺寸排好），再等一帧布局算完重设一次，
	# 否则内容还没量高度时会被 clamp 回顶部。
	sc.scroll_vertical = target
	await get_tree().process_frame
	if is_instance_valid(sc):
		sc.scroll_vertical = target


# ---------------------------------------------------------------- 家里托付（主线，v1.4）
func _build_quests() -> void:
	var chain: Array = NpcManager.main_chain()
	var done := 0
	for raw in chain:
		if String((raw as Dictionary).get("state", "")) == NpcManager.QUEST_COMPLETED:
			done += 1
	title.text = "家里托付 · %d/%d" % [done, chain.size()]
	var v := _make_scroll()
	v.add_child(_hint("父母托付的事都在这儿。办完回去找他们说话就能交差，交完接着给下一件——不用自己猜下一步干什么。"))
	var cur: Dictionary = NpcManager.current_main_quest()
	if cur.is_empty():
		v.add_child(_section("家里暂时没有别的事了"))
		v.add_child(_hint("该教的都教了。往后自己看着办：图鉴、研究、扩建、声望，哪样都能往下走。"))
	else:
		var st := String(cur.get("state", ""))
		v.add_child(_section("第 %d 件 / 共 %d 件 · %s" % [int(cur.get("chapter", 0)), chain.size(), String(cur.get("npc_name", ""))]))
		v.add_child(_label(String(cur.get("title", "")), 20))
		v.add_child(_hint(String(cur.get("desc", ""))))
		var p: Dictionary = cur.get("progress", {})
		if not p.is_empty():
			v.add_child(_label("进度 %s" % String(p.get("text", "")), 16))
			var bar := ProgressBar.new()
			bar.max_value = maxf(float(p.get("target", 1)), 1.0)
			bar.value = float(mini(int(p.get("current", 0)), int(p.get("target", 1))))
			bar.custom_minimum_size = Vector2(0, 18)
			bar.show_percentage = false
			v.add_child(bar)
		v.add_child(_hint("怎么做：" + String(cur.get("hint", ""))))
		var npc_id := String(cur.get("npc", ""))
		var npc_name := String(cur.get("npc_name", ""))
		var room_id := NpcManager.current_room(npc_id)
		var room_name := String(NpcManager.ROOM_NAMES.get(room_id, room_id))
		if st == NpcManager.QUEST_ACCEPTED:
			if bool(cur.get("ready", false)):
				v.add_child(_hint("办成了。去找%s交差——现在在%s。" % [npc_name, room_name]))
			else:
				v.add_child(_hint("还没办完。%s现在在%s。" % [npc_name, room_name]))
		elif st == NpcManager.QUEST_AVAILABLE and NpcManager.quest_requires_done(String(cur.get("id", ""))):
			v.add_child(_hint("还没接。去%s找他/她说句话（现在在%s）。" % [npc_name, room_name]))
	if not chain.is_empty():
		v.add_child(_section("全部 %d 件" % chain.size()))
		for raw in chain:
			var q: Dictionary = raw
			var st2 := String(q.get("state", ""))
			var mark := "✓"
			if st2 == NpcManager.QUEST_AVAILABLE:
				mark = "·"
			elif st2 == NpcManager.QUEST_ACCEPTED:
				mark = "→"
			v.add_child(_label("%s 第 %d 件　%s" % [mark, int(q.get("chapter", 0)), String(q.get("title", ""))], 15))
		v.add_child(_hint("✓ 已交付 · → 进行中 · · 还没接"))
	# ---- 村镇周期委托（04 号规格二期扩展）：三名居民各一条周常，7 天一轮、5 天期限
	v.add_child(_section("村镇周期委托（每 7 天一轮 · 5 天期限）"))
	var cycles: Array = NpcManager.cycle_quests_current()
	if cycles.is_empty():
		v.add_child(_hint("这周没有居民周期委托。"))
	else:
		var today := int(TimeManager.day_index)
		for raw in cycles:
			var q: Dictionary = raw
			var qst := String(q.get("state", ""))
			var qmark := "·"
			if qst == NpcManager.QUEST_ACCEPTED or qst == NpcManager.QUEST_IN_PROGRESS:
				qmark = "→"
			elif qst == NpcManager.QUEST_COMPLETED:
				qmark = "✓"
			elif qst == NpcManager.QUEST_EXPIRED:
				qmark = "×"
			var qhead := _label("%s %s · %s　[%s]" % [qmark, String(q.get("title", "")),
				String(q.get("npc_name", "")), _cycle_state_text(q)], 16)
			if qst == NpcManager.QUEST_EXPIRED:
				qhead.add_theme_color_override("font_color", Color("#9a8a76"))
			v.add_child(qhead)
			v.add_child(_hint("需：%s　·　报酬：%d 金 + 好感 +%d　·　期限至 %s（第 %d 天）" % [
				String(q.get("deliver_text", "")), int(q.get("reward_money", 0)), int(q.get("reward_rel", 0)),
				TownEventsManager.date_text(int(q.get("deadline_day", today))), int(q.get("deadline_day", today))]))
			var npc_id := String(q.get("npc", ""))
			var npc_name := String(q.get("npc_name", ""))
			var place := _cycle_place_text(npc_id)
			if qst == NpcManager.QUEST_ACCEPTED or qst == NpcManager.QUEST_IN_PROGRESS:
				if bool(q.get("ready", false)):
					v.add_child(_hint("已备齐。去找%s交差——%s。" % [npc_name, place]))
				else:
					v.add_child(_hint("还没备齐。%s；%s。" % [String(q.get("deliver_text", "")), place]))
			elif qst == NpcManager.QUEST_AVAILABLE:
				v.add_child(_hint("还没接。去找%s说句话——%s。" % [npc_name, place]))
			elif qst == NpcManager.QUEST_COMPLETED:
				v.add_child(_hint("这轮已完成。下一轮 %d 天后刷新。" % _cycle_next_days(q)))
			elif qst == NpcManager.QUEST_EXPIRED:
				v.add_child(_hint("这轮已过期，不能再接或交。下一轮 %d 天后刷新（%s）。" % [
					_cycle_next_days(q), TownEventsManager.date_text(int(q.get("start_day", today)) + int(q.get("period_days", 7)))]))
		v.add_child(_hint("✓ 已完成 · → 进行中 · · 可接 · × 已过期"))
	_append_community_orders(v, false)


# ---------------------------------------------------------------- 鱼塘（P7）
func _build_pond() -> void:
	var pid := PondManager.focus_id
	if pid == "" or not PondManager.is_pond(pid):
		var ids: Array = PondManager.pond_ids()
		pid = String(ids[0]) if not ids.is_empty() else ""
	title.text = "鱼塘"
	if pid == "":
		body.add_child(_hint("农场里还没有鱼塘。到设施面板建一座「自然鱼塘」（3×3）或「专业养殖池」（4×4），材料够就能落地。"))
		var go := _btn_wide("去设施面板", func(): open("facility"))
		body.add_child(go)
		return
	var s := PondManager.summary(pid)
	var eff := PondManager.efficiency_of(pid)
	title.text = "鱼塘 · %s" % String(s.get("species_name", ""))
	body.add_child(_hint("鱼塘不接水网，水量自己算：每天蒸发一点，下雨补回来。缺水、断食、水质差只会让鱼长得慢，不会死。"))
	# 第一行：四个关键数
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 18)
	body.add_child(top)
	top.add_child(_pond_stat("存鱼", "%d / %d" % [int(s.get("fish", 0)), int(s.get("capacity", 0))], "#3f6b4a"))
	top.add_child(_pond_stat("水位", "%d%%" % int(round(float(s.get("water", 0.0)) * 100.0)), "#3f6ea8"))
	var q := float(s.get("quality", 0.0))
	top.add_child(_pond_stat("水质", "%d %s" % [int(round(q)), _pond_quality_word(q)], _pond_quality_color(q)))
	top.add_child(_pond_stat("水温", "%.1f℃" % float(s.get("water_temp", 0.0)), "#7a5a2b"))
	top.add_child(_pond_stat("成鱼", "%d 条" % int(s.get("harvestable", 0)), "#8a5a2b"))
	var spacer0 := Control.new()
	spacer0.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(spacer0)

	# 成长进度
	var grow := VBoxContainer.new()
	grow.add_theme_constant_override("separation", 4)
	body.add_child(grow)
	var gline := HBoxContainer.new()
	gline.add_theme_constant_override("separation", 10)
	grow.add_child(gline)
	gline.add_child(_label("成长", 15))
	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.value = float(s.get("grow_ratio", 0.0))
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(240, 14)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gline.add_child(bar)
	var stage_txt := "%s" % String(s.get("stage_name", "空塘"))
	if int(s.get("fish", 0)) > 0:
		stage_txt += " · 约还需 %d 天" % _pond_days_left(pid)
	gline.add_child(_label(stage_txt, 15))
	# 效率与原因
	var eff_line := "今日效率 %d%% · %s" % [int(round(float(eff.get("eff", 0.0)) * 100.0)), String(eff.get("reason", ""))]
	var eff_lab := _label(eff_line, 15)
	var eff_c := float(eff.get("eff", 0.0))
	eff_lab.add_theme_color_override("font_color", Color("#5f8a3f") if eff_c >= 0.99 else (Color("#a8863a") if eff_c >= 0.6 else Color("#b2503f")))
	grow.add_child(eff_lab)
	if int(s.get("specials", 0)) > 0:
		grow.add_child(_hint("塘里还养出了 %d 条少见的大规格鱼，捕捞时会一起算。" % int(s.get("specials", 0))))

	# 操作
	body.add_child(_section("操作"))
	var ops := HBoxContainer.new()
	ops.add_theme_constant_override("separation", 8)
	body.add_child(ops)
	var fill := _btn("打水 +8%")
	fill.pressed.connect(func():
		var r := PondManager.fill_water(pid, float(PondManager.get_pond(pid).get("water_target", 1.0)) * 0.08)
		GameManager.notify(String(r.get("msg", "")))
		_rebuild())
	ops.add_child(fill)
	var pour := _btn("蓄满")
	pour.pressed.connect(func():
		var target := float(PondManager.get_pond(pid).get("water_target", 1.0))
		PondManager.fill_water(pid, target)
		GameManager.notify("水放满了")
		_rebuild())
	ops.add_child(pour)
	var need := PondManager.feed_need(pid)
	var feed_btn := _btn("投喂（需 %d）" % need if need > 0 else "投喂")
	feed_btn.pressed.connect(func():
		var r := PondManager.feed(pid)
		GameManager.notify(String(r.get("msg", "")))
		_rebuild())
	ops.add_child(feed_btn)
	var buy := _btn("买苗 ×10")
	buy.pressed.connect(func():
		var sp := String(PondManager.get_pond(pid).get("species", ""))
		if sp == "":
			GameManager.notify("先选鱼种")
			return
		var r := PondManager.buy_fry(pid, sp, 10)
		GameManager.notify(String(r.get("msg", "")))
		_rebuild())
	ops.add_child(buy)
	var fish_btn := _btn("捕捞成鱼")
	fish_btn.pressed.connect(func():
		var n := PondManager.harvestable(pid, 2)
		if n <= 0:
			GameManager.notify("还没有成鱼")
			return
		var r := PondManager.harvest(pid, n)
		GameManager.notify(String(r.get("msg", "")) + "，已放进背包")
		_rebuild())
	ops.add_child(fish_btn)
	var all_btn := _btn("全部捕捞")
	all_btn.pressed.connect(func():
		var r := PondManager.harvest(pid, PondManager.harvestable(pid, 2))
		if bool(r.get("ok", false)):
			GameManager.notify(String(r.get("msg", "")) + "，已放进背包")
		else:
			GameManager.notify(String(r.get("msg", "")))
		_rebuild())
	ops.add_child(all_btn)
	var codex_btn := _btn("图鉴")
	codex_btn.pressed.connect(func(): open("codex"))
	ops.add_child(codex_btn)

	# 鱼种选择（空塘才显示）
	if int(s.get("fish", 0)) == 0:
		body.add_child(_section("选鱼种"))
		var pick := HBoxContainer.new()
		pick.add_theme_constant_override("separation", 8)
		body.add_child(pick)
		for sp in PondManager.species_ids():
			var cfg := PondManager.species(String(sp))
			var txt := "%s · 苗 %d · %d 天 · 卖 %d" % [String(cfg.get("name", sp)), int(cfg.get("fry_price", 0)), int(cfg.get("grow_days", 0)), int(cfg.get("adult_price", 0))]
			var b := _btn(txt)
			b.pressed.connect(func():
				var r := PondManager.assign_species(pid, String(sp))
				GameManager.notify(String(r.get("msg", "")))
				_rebuild())
			pick.add_child(b)
	# 批次
	body.add_child(_section("塘里的鱼"))
	var batches: Array = s.get("batches", [])
	if batches.is_empty():
		body.add_child(_hint("塘里还没鱼。选好鱼种，到商店买鱼苗，或者直接点「买苗 ×10」从苗钱里扣。"))
	else:
		for raw in batches:
			var b: Dictionary = raw
			body.add_child(_pond_batch_row(b))
	var tail := _hint("投喂一份饲料够 10 条鱼吃 7 天；断食当天效率掉到 45%。成鱼之后不再长，但水质会慢慢变差，捞走比养着划算。")
	body.add_child(tail)


func _pond_stat(name_text: String, value_text: String, color: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	var n := _label(name_text, 13)
	n.add_theme_color_override("font_color", Color("#8a7a64"))
	box.add_child(n)
	var v := _label(value_text, 19)
	v.add_theme_color_override("font_color", Color(color))
	box.add_child(v)
	return box


func _pond_quality_word(q: float) -> String:
	if q >= 80.0:
		return "好"
	if q >= 55.0:
		return "中"
	if q >= 35.0:
		return "差"
	return "很差"


func _pond_quality_color(q: float) -> String:
	if q >= 80.0:
		return "#3f6b4a"
	if q >= 55.0:
		return "#5f6b3f"
	if q >= 35.0:
		return "#a8863a"
	return "#b2503f"


func _pond_days_left(pid: String) -> int:
	var p := PondManager.get_pond(pid)
	var arr: Array = p.get("batches", [])
	if arr.is_empty():
		return 0
	var b: Dictionary = arr[0]
	var total := float(PondManager.species(String(b.get("species", ""))).get("grow_days", 36))
	var left := maxf(0.0, total - float(b.get("grow", 0.0)))
	return int(ceil(left))


func _pond_batch_row(b: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.custom_minimum_size = Vector2(0, 26)
	row.add_child(_label("%s ×%d" % [PondManager.stage_name(int(b.get("stage", 0))), int(b.get("n", 0))], 15))
	var q := float(b.get("quality", 0.0))
	var ql := _label("品质 %d %s" % [int(round(q)), PondManager.quality_tier_name(q)], 15)
	ql.add_theme_color_override("font_color", Color(_pond_quality_color(q)))
	row.add_child(ql)
	var fd := int(b.get("feed_days", 0))
	var fl := _label("饲料还够 %d 天" % fd if fd > 0 else "没喂食", 14)
	fl.add_theme_color_override("font_color", Color("#7a6a55") if fd > 0 else Color("#b2503f"))
	row.add_child(fl)
	return row

# ---------------------------------------------------------------- 土壤台账（P4h）
## 一屏看完 18×11 块地：pH、有机质、三要素与一句建议
## 排序把"最该动手的地"顶上来：偏酸/偏碱 → 有机质太少 → 其余按坐标


## 日记页按钮上的一行状态：只报最要紧的问题，别在按钮上塞三个数
func _soil_health_summary() -> String:
	var acid := 0
	var alk := 0
	var poor := 0
	for raw in SoilManager.cells.values():
		var c = raw
		if c == null or not c.tilled:
			continue
		if c.ph < 5.8:
			acid += 1
		elif c.ph > 7.4:
			alk += 1
		if c.om < 20.0:
			poor += 1
	if acid == 0 and alk == 0 and poor == 0:
		return "酸碱与有机质都还行"
	var parts: Array = []
	if acid > 0:
		parts.append("%d 块偏酸" % acid)
	if alk > 0:
		parts.append("%d 块偏碱" % alk)
	if poor > 0:
		parts.append("%d 块缺有机质" % poor)
	return "，".join(parts)


func _build_soil() -> void:
	var reports: Array = []
	for raw in SoilManager.cells.values():
		var c = raw
		if c == null:
			continue
		reports.append(SoilManager.cell_report(c.cell))
	var acid := 0
	var alkaline := 0
	var poor := 0
	var tilled := 0
	var issues: Array = []
	for r in reports:
		if not bool(r.get("tilled", false)):
			continue
		tilled += 1
		var ph := float(r.get("ph", 6.5))
		if ph < 5.8:
			acid += 1
		elif ph > 7.4:
			alkaline += 1
		if float(r.get("om", 30.0)) < 20.0:
			poor += 1
		if String(r.get("advice_short", "")) != "":
			issues.append(r)
	title.text = "土壤台账 · 已开垦 %d 块" % tilled
	body.add_child(_hint("pH 管养分能不能吸收，有机质管保水与缓释。选中石灰/硫磺粉/草木灰/堆肥后对着田垄使用即可改土。"))
	# 汇总条：把要处理的地先点出来
	var summary := HBoxContainer.new()
	summary.add_theme_constant_override("separation", 14)
	body.add_child(summary)
	for pair in [["偏酸 %d 块" % acid, "#b2503f"], ["偏碱 %d 块" % alkaline, "#3f6ea8"], ["有机质不足 %d 块" % poor, "#8a5a2b"]]:
		var l := _label(String(pair[0]), 15)
		l.add_theme_color_override("font_color", Color(String(pair[1])))
		summary.add_child(l)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	summary.add_child(spacer)
	# 默认只列"需要动手"的地：198 块全铺出来没法看，台账是用来找问题的
	var only := _btn("只看要处理 · %d" % issues.size())
	var all := _btn("全部 · %d" % tilled)
	for b in [only, all]:
		summary.add_child(b)
	only.pressed.connect(func(): _soil_only_issue = true; _rebuild())
	all.pressed.connect(func(): _soil_only_issue = false; _rebuild())
	only.modulate = Color(1.0, 0.95, 0.78) if _soil_only_issue else Color(1, 1, 1)
	all.modulate = Color(1.0, 0.95, 0.78) if not _soil_only_issue else Color(1, 1, 1)
	var shop_btn := _btn("去商店")
	shop_btn.pressed.connect(func(): open("shop"))
	summary.add_child(shop_btn)
	var v := _make_scroll()
	reports.sort_custom(func(a, b):
		return _soil_priority(b) < _soil_priority(a))
	var shown := 0
	for r in reports:
		if not bool(r.get("tilled", false)):
			continue
		if _soil_only_issue and String(r.get("advice_short", "")) == "":
			continue
		v.add_child(_soil_row(r))
		shown += 1
		if shown >= 60:
			v.add_child(_hint("……先处理这些。改完再回来看下一批。"))
			break
	if shown == 0:
		v.add_child(_hint("整片田的酸碱和有机质都在合理区间，暂时不用管。"))
	_sync_list_width(v)


## 把面板正文滚到底：截图验收与"跳到最新一条"用
func scroll_to_end() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	for c in body.get_children():
		if c is ScrollContainer:
			var sc := c as ScrollContainer
			sc.scroll_vertical = int(sc.get_v_scroll_bar().max_value)


## 列表宽度跟随滚动区：ScrollContainer 不会主动把子节点拉满，等一帧量到真实宽度再补上
func _sync_list_width(v: Control) -> void:
	await get_tree().process_frame
	if not is_instance_valid(v):
		return
	var parent := v.get_parent()
	if parent is ScrollContainer:
		v.custom_minimum_size.x = maxf((parent as ScrollContainer).size.x - 14.0, 0.0)


## 排序权重：数值越大越靠前
func _soil_priority(r: Dictionary) -> int:
	var s := 0
	var ph := float(r.get("ph", 6.5))
	if ph < 5.0 or ph > 8.0:
		s += 100
	elif ph < 5.8 or ph > 7.4:
		s += 60
	if float(r.get("om", 30.0)) < 20.0:
		s += 40
	if String(r.get("crop_id", "")) != "":
		s += 5
	return s


func _soil_row(r: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.custom_minimum_size = Vector2(0, 30)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var pos: Array = r.get("cell", [0, 0])
	var where := _label("(%d,%d)" % [int(pos[0]), int(pos[1])], 14)
	where.custom_minimum_size = Vector2(64, 0)
	where.add_theme_color_override("font_color", Color("#7a6a55"))
	row.add_child(where)
	var soil_name := _label(String(r.get("soil_name", "")), 15)
	soil_name.custom_minimum_size = Vector2(52, 0)
	row.add_child(soil_name)
	# pH：用颜色直接表达好坏，别让玩家去记数字
	var ph := float(r.get("ph", 6.5))
	var ph_color := "#5f8a3f"
	if ph < 5.8:
		ph_color = "#b2503f"
	elif ph < 6.1 or ph > 7.2:
		ph_color = "#a8863a"
	elif ph > 7.4:
		ph_color = "#3f6ea8"
	var ph_lab := _label("pH %.2f %s" % [ph, String(r.get("ph_label", ""))], 15)
	ph_lab.custom_minimum_size = Vector2(128, 0)
	ph_lab.add_theme_color_override("font_color", Color(ph_color))
	row.add_child(ph_lab)
	var om := float(r.get("om", 30.0))
	var om_lab := _label("有机质 %.0f %s" % [om, String(r.get("om_label", ""))], 15)
	om_lab.custom_minimum_size = Vector2(140, 0)
	om_lab.add_theme_color_override("font_color", Color("#b2503f") if om < 20.0 else Color("#5f6b3f"))
	row.add_child(om_lab)
	# 手机宽度塞不下七列：三要素收起，只留 pH / 有机质 / 可吸收 / 建议
	# 用真实窗口宽度判断：项目 viewport 固定 1280，手机窗口会被整体缩放，逻辑宽度不会变小
	var narrow := DisplayServer.window_get_size().x < 1100
	if not narrow:
		var npk := _label("N%.0f P%.0f K%.0f" % [float(r.get("n", 0.0)), float(r.get("p", 0.0)), float(r.get("k", 0.0))], 14)
		npk.custom_minimum_size = Vector2(126, 0)
		npk.add_theme_color_override("font_color", Color("#7a6a55"))
		row.add_child(npk)
	# 吸收效率：把 pH 的后果翻成"这块地的肥有几成吃得到"
	var eff := (float(r.get("ph_n", 1.0)) + float(r.get("ph_p", 1.0)) + float(r.get("ph_k", 1.0))) / 3.0
	var eff_lab := _label("可吸收 %d%%" % int(round(eff * 100.0)), 14)
	eff_lab.custom_minimum_size = Vector2(92, 0)
	eff_lab.add_theme_color_override("font_color", Color("#b2503f") if eff < 0.75 else Color("#5f8a3f"))
	row.add_child(eff_lab)
	var advice := _label(String(r.get("advice_short", r.get("advice", ""))), 14)
	advice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	advice.clip_text = true
	advice.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	advice.add_theme_color_override("font_color", Color("#8a5a2b"))
	row.add_child(advice)
	return row


# ---------------------------------------------------------------- 衣柜换装（D22）
func _build_wardrobe() -> void:
	title.text = "衣柜 · 换衣"
	var v := _make_scroll()
	v.add_child(_hint("点衣柜换衣：帽子 / 衣服 / 手套 / 鞋子各穿一件，效果立刻生效。外观只管颜色，不影响数值。"))
	v.add_child(_section("身上穿的"))
	for slot in EquipmentManager.SLOTS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var id := EquipmentManager.worn(slot)
		var nm := _label("%s：%s" % [String(EquipmentManager.SLOT_NAMES.get(slot, slot)), EquipmentManager.worn_name(slot)], 16)
		nm.custom_minimum_size = Vector2(150, 0)
		row.add_child(nm)
		if id == "":
			var tip2 := _label("——", 15)
			tip2.add_theme_color_override("font_color", Color("#8a7c66"))
			row.add_child(tip2)
		else:
			var broken := EquipmentManager.is_broken(slot)
			var eff_text := "已磨破 · 效果失效" if broken else _item_effect_text(id)
			var eff := _label(eff_text, 15)
			eff.add_theme_color_override("font_color", Color("#b2503f") if broken else Color("#6e5a3e"))
			row.add_child(eff)
			var spacer := Control.new()
			spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(spacer)
			var dur := _label("耐久 %d/%d" % [EquipmentManager.durability_left(slot),
				EquipmentManager.durability_max(id)], 14)
			dur.add_theme_color_override("font_color", Color("#8a7c66"))
			row.add_child(dur)
			var repair := _btn("修补")
			repair.tooltip_text = "花 %d 金 + 1 %s，修满耐久" % [EquipmentManager.REPAIR_FEE,
				InventoryManager.item_name(String(EquipmentManager.repair_cost(slot).get("item", "")))]
			repair.pressed.connect(func(): _on_repair_clothing(String(slot)))
			row.add_child(repair)
			var off := _btn("脱下")
			off.pressed.connect(func(): _on_unequip(String(slot)))
			row.add_child(off)
		v.add_child(row)
	v.add_child(_section("背包里的衣服"))
	var owned := EquipmentManager.owned_clothing()
	if owned.is_empty():
		v.add_child(_hint("背包里没有能穿的衣服。皮革可以在皮骨作坊缝成围裙、手套、靴子。"))
	for raw in owned:
		var o: Dictionary = raw
		var row2 := HBoxContainer.new()
		row2.add_theme_constant_override("separation", 10)
		var icon := TextureRect.new()
		icon.texture = host.call("icon_for_item", String(o.get("item", "")))
		icon.custom_minimum_size = Vector2(38, 38)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		row2.add_child(icon)
		var nm2 := _label("%s ×%d" % [String(o.get("name", "")), int(o.get("count", 1))], 16)
		nm2.custom_minimum_size = Vector2(150, 0)
		row2.add_child(nm2)
		var slot_name := String(EquipmentManager.SLOT_NAMES.get(String(o.get("slot", "")), ""))
		var eff2 := _label("（%s）%s" % [slot_name, _item_effect_text(String(o.get("item", "")))], 15)
		eff2.add_theme_color_override("font_color", Color("#6e5a3e"))
		row2.add_child(eff2)
		var wear := _btn("穿上")
		wear.pressed.connect(func(): _on_equip(String(o.get("item", ""))))
		row2.add_child(wear)
		v.add_child(row2)
	v.add_child(_section("外观（只换样子，不动数值）"))
	# 手机上放不下 5 列，用 HFlow 按可用宽度自动折行
	var grid := HFlowContainer.new()
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	v.add_child(grid)
	for i in range(RoomStateManager.OUTFITS.size()):
		grid.add_child(_outfit_card(i))
	v.add_child(_build_outfit_layer_section())
	var worn := RoomStateManager.current_outfit()
	v.add_child(_hint("现在穿的是「%s」：%s" % [String(worn.get("name", "")), String(worn.get("desc", ""))]))
	v.add_child(_hint("后两套不用买、不占格子：声望升级时自动发到账号档案，换农场、开新档都还在。没解锁的卡片是灰的，点一下会告诉你差在哪。"))
	v.add_child(_hint("套装可组合：工匠套与庆典套每个部位都能单独穿脱、跨套混搭；只穿得到的部位才可选，未解锁的整装卡片点击仍会提示解锁条件。"))
	v.add_child(_hint("怎么得到衣服：皮骨作坊缝皮具——围裙 3 皮革 / 60 分钟，手套 2 皮革 / 45 分钟，皮靴 3 皮革 / 50 分钟；织机纺毛线织布——布衣 4 毛线 / 70 分钟，毛帽 2 毛线 / 40 分钟；细毛线 2 细羊毛 / 35 分钟，细布衣 4 细毛线 / 85 分钟（耐久 420）、细毛帽 2 细毛线 / 45 分钟（耐久 320）。"))
	v.add_child(_hint("衣服会越穿越薄：每做一次活磨 1 点耐久，磨破了效果就没了。衣柜里点「修补」花 20 金 + 1 份材料补满。"))


## v1.29.0：套装图层混搭区（预览 + 五个部位独立穿脱/跨套切换）
func _build_outfit_layer_section() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 18)
	box.add_child(gap)
	box.add_child(_section("套装图层（混搭）"))
	box.add_child(_hint("两套声望套装拆成帽子 / 上装 / 围裙·内搭 / 下装 / 鞋五个图层：可以跨套混搭，也可以点「不穿」单独脱掉某一层；点上面的整装卡片回到整套预设。"))

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	box.add_child(top)
	var prev := _layer_composite_preview(68.0)
	top.add_child(prev)
	var info := VBoxContainer.new()
	info.add_theme_constant_override("separation", 2)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(info)
	var summary := RoomStateManager.layer_summary_text()
	info.add_child(_label("当前造型：%s" % summary, 15))
	if RoomStateManager.is_layer_mode():
		var cnt := RoomStateManager.outfit_layer_paths().size()
		info.add_child(_hint("混搭中：已穿 %d 个部位%s" % [cnt, "（剩素色内衣）" if cnt == 0 else ""]))
	else:
		info.add_child(_hint("整装预设中；点任一部位就会先把整套拆进图层再改那一件。"))
	var clear := _btn("全部脱掉")
	clear.tooltip_text = "五个图层全脱掉，只剩素色内衣"
	clear.pressed.connect(_on_clear_layers_pressed)
	info.add_child(clear)

	for raw_slot in RoomStateManager.OUTFIT_LAYER_SLOTS:
		var slot_def: Dictionary = raw_slot
		var slot := String(slot_def.get("id", ""))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		box.add_child(row)
		var slot_name := _label(String(slot_def.get("name", slot)), 15)
		slot_name.custom_minimum_size = Vector2(92, 0)
		row.add_child(slot_name)
		var cur: String = String(RoomStateManager.effective_layer(slot))
		var none_btn := _btn("✓ 不穿" if cur == "" else "不穿")
		none_btn.tooltip_text = "脱掉这个部位"
		none_btn.pressed.connect(func(): _on_layer_pressed(slot, ""))
		row.add_child(none_btn)
		for raw_suit in ["artisan_suit", "festival_suit"]:
			var suit_id := String(raw_suit)
			var unlocked: bool = RoomStateManager.layer_suit_unlocked(suit_id)
			var piece: String = String(RoomStateManager.layer_piece_name(slot, suit_id))
			var active: bool = cur == suit_id
			var label: String = ("✓ " if active else "") + piece
			if not unlocked:
				label += "（未解锁）"
			var b := _btn(label)
			if unlocked:
				b.tooltip_text = piece
			else:
				b.tooltip_text = "%s 还没解锁" % String(RoomStateManager.outfit_at(RoomStateManager.layer_suit_index(suit_id)).get("unlock_text", ""))
			b.pressed.connect(func(): _on_layer_pressed(slot, suit_id))
			row.add_child(b)
	return box


## 68×68 的当前造型小预览：整装用整张贴图+染色；混搭用中性底模 + 当前已穿图层逐层叠
func _layer_composite_preview(px_size: float) -> Control:
	var wrap := Control.new()
	wrap.custom_minimum_size = Vector2(px_size, px_size)
	wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if RoomStateManager.is_layer_mode():
		_add_preview_layer(wrap, RoomStateManager.LAYER_BASE_SPRITE, Color(1, 1, 1, 1))
		for p in RoomStateManager.outfit_layer_paths():
			_add_preview_layer(wrap, String(p), Color(1, 1, 1, 1))
	else:
		var path := RoomStateManager.outfit_sprite()
		if path == "" or not ResourceLoader.exists(path):
			path = "res://art/player.png"
		_add_preview_layer(wrap, path, RoomStateManager.outfit_tint())
	return wrap


func _add_preview_layer(parent: Control, path: String, modulate: Color) -> void:
	if path == "" or not ResourceLoader.exists(path):
		return
	var tex := load(path) as Texture2D
	if tex == null:
		return
	var at := AtlasTexture.new()
	at.atlas = tex
	at.region = Rect2(0, 0, 32, 32)
	var tr := TextureRect.new()
	tr.texture = at
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.modulate = modulate
	parent.add_child(tr)
	tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _on_layer_pressed(slot: String, suit_id: String) -> void:
	var res := RoomStateManager.set_layer_ex(slot, suit_id)
	if not bool(res.get("ok", false)):
		var reason := String(res.get("reason", ""))
		if reason == "locked":
			GameManager.notify("「%s」还没解锁：%s。档案 (P) → 声望与奖励 里能看见进度。" % [
				String(res.get("name", "")), String(res.get("unlock_text", ""))])
		else:
			GameManager.notify("这个部位现在换不了（%s）" % reason)
		return
	if GameManager.player != null and GameManager.player.has_method("refresh_outfit"):
		GameManager.player.call("refresh_outfit")
	GameManager.notify(String(res.get("message", "换好了")))
	_rebuild()


func _on_clear_layers_pressed() -> void:
	var r := RoomStateManager.clear_layers()
	if GameManager.player != null and GameManager.player.has_method("refresh_outfit"):
		GameManager.player.call("refresh_outfit")
	GameManager.notify(String(r.get("message", "全脱了")))
	_rebuild()


## 一件衣服的效果说明（面板列表与身上那行共用）
func _item_effect_text(item_id: String) -> String:
	return EquipmentManager.effect_text(item_id)


func _on_equip(item_id: String) -> void:
	var r := EquipmentManager.equip(item_id)
	GameManager.notify(String(r.get("message", "")) if bool(r.get("ok", false))
		else _wardrobe_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_unequip(slot: String) -> void:
	var r := EquipmentManager.unequip(slot)
	GameManager.notify(String(r.get("message", "")) if bool(r.get("ok", false))
		else _wardrobe_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_repair_clothing(slot: String) -> void:
	var r := EquipmentManager.repair(slot)
	if not bool(r.get("ok", false)):
		var reason := String(r.get("reason", ""))
		if reason == "no_material":
			GameManager.notify("缺 1 份%s" % String(r.get("need", "材料")))
		elif reason == "no_money":
			GameManager.notify("钱不够，修补要 %s 金" % String(r.get("need", "20")))
		else:
			GameManager.notify(_wardrobe_reason(reason))
	else:
		GameManager.notify(String(r.get("message", "补好了")))
	_rebuild()


## 衣柜里的一张外观卡：左预览、右文字，锁定状态灰掉但仍然可点（点了给原因）
func _outfit_card(index: int) -> Control:
	var o := RoomStateManager.outfit_at(index)
	var unlocked := RoomStateManager.outfit_unlocked(index)
	var active := int(RoomStateManager.outfit_index) == index
	var card := Button.new()
	card.custom_minimum_size = Vector2(168, 56)
	card.focus_mode = Control.FOCUS_NONE
	var tip := "%s\n%s\n%s" % [String(o.get("name", "")), String(o.get("desc", "")),
		String(o.get("unlock_text", "")) if not unlocked else "可以穿"]
	card.tooltip_text = tip
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#f6efdf") if unlocked else Color("#e8e2d4")
	sb.border_color = Color("#b98a4a") if active else (Color("#cfc3a8") if unlocked else Color("#c9c0ae"))
	sb.set_border_width_all(3 if active else 1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(6)
	var sb_hover := sb.duplicate() as StyleBoxFlat
	sb_hover.bg_color = sb.bg_color.lightened(0.06)
	card.add_theme_stylebox_override("normal", sb)
	card.add_theme_stylebox_override("hover", sb_hover)
	card.add_theme_stylebox_override("pressed", sb_hover)
	card.add_theme_stylebox_override("focus", sb)

	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 6)
	card.add_child(row)
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 6)

	var prev := Control.new()
	prev.mouse_filter = Control.MOUSE_FILTER_IGNORE
	prev.custom_minimum_size = Vector2(38, 38)
	row.add_child(prev)
	# 预览：基础外观用默认工装贴图 + 染色，套装用专属贴图；锁定只降透明度
	var sprite_path := String(o.get("sprite", ""))
	if sprite_path == "" or not ResourceLoader.exists(sprite_path):
		sprite_path = "res://art/player.png"
	var at := AtlasTexture.new()
	at.atlas = load(sprite_path)
	at.region = Rect2(0, 0, 32, 32)
	var icon := TextureRect.new()
	icon.texture = at
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.modulate = RoomStateManager.outfit_tint_of(index)
	if not unlocked:
		icon.modulate = Color(icon.modulate.r, icon.modulate.g, icon.modulate.b, 0.3)
	prev.add_child(icon)
	icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 1)
	row.add_child(col)
	var nm := _label(String(o.get("name", "外观")), 15)
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	nm.add_theme_color_override("font_color", Color("#3b2f1e") if unlocked else Color("#8a7c66"))
	col.add_child(nm)
	var state_text := "正穿着" if active else ("可穿" if unlocked else "未解锁")
	if not unlocked:
		state_text = "未解锁 · Lv.%d" % int(_outfit_unlock_level(String(o.get("unlock", ""))))
	var st := _label(state_text, 12)
	st.mouse_filter = Control.MOUSE_FILTER_IGNORE
	st.clip_text = true
	st.custom_minimum_size = Vector2(112, 0)
	st.add_theme_color_override("font_color",
		Color("#b2503f") if not unlocked else (Color("#4a7a45") if active else Color("#8a7c66")))
	col.add_child(st)

	card.pressed.connect(func(): _on_outfit_card_pressed(index))
	return card


## 外观的解锁等级（读声望配置，读不到就给 0 表示没有门槛）
func _outfit_unlock_level(cosmetic_id: String) -> int:
	if cosmetic_id == "":
		return 0
	for raw in ReputationManager.config.get("cosmetics", []):
		var c := raw as Dictionary
		if String(c.get("id", "")) == cosmetic_id:
			return int(c.get("level", 0))
	return 0


func _on_outfit_card_pressed(index: int) -> void:
	var res := RoomStateManager.set_outfit_ex(index)
	if not bool(res.get("ok", false)):
		if String(res.get("reason", "")) == "locked":
			GameManager.notify("「%s」还没解锁：%s。档案 (P) → 声望与奖励 里能看见进度。" % [
				String(res.get("name", "")), String(res.get("unlock_text", ""))])
		return
	if GameManager.player != null and GameManager.player.has_method("refresh_outfit"):
		GameManager.player.call("refresh_outfit")
	GameManager.notify("换上了「%s」" % String(res.get("name", "")))
	_rebuild()


func _on_set_outfit(index: int) -> void:
	_on_outfit_card_pressed(index)


func _wardrobe_reason(reason: String) -> String:
	match reason:
		"not_clothing":
			return "这件不是衣服"
		"not_in_bag":
			return "背包里没有这件"
		"already_worn":
			return "已经穿在身上了"
		"bag_full":
			return "背包满了，先腾一格"
		"empty_slot":
			return "这一格本来就没穿"
	return reason


func _build_inventory() -> void:
	var slots := InventoryManager.bag_slots()
	title.text = "背包 · %d/%d 格%s" % [InventoryManager.bag.size(), slots,
		"（已扩容）" if slots > InventoryManager.BAG_SLOTS else ""]
	var entries := InventoryManager.list_bag()
	if not HotbarService.tutorial_shown:
		HotbarService.tutorial_shown = true
		GameManager.notify("物品栏有 10 格：把背包里的东西拖下来就能用，数字键 1–0 直接选")
	if entries.is_empty():
		body.add_child(_empty_state("背包是空的", "去种子商店买些种子，或到田里收点作物。"))
		body.add_child(HSeparator.new())
		body.add_child(_hotbar_strip())
		return
	var top := HBoxContainer.new()
	body.add_child(top)
	var tip := _hint("点格子查看详情；出售请在种子商店进行。")
	tip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(tip)
	var grid := GridContainer.new()
	grid.columns = 8
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	# 背包格可能超出面板高度：放进固定高度的滚动区，别让它压住下面的 10 格物品栏
	var grid_scroll := ScrollContainer.new()
	grid_scroll.custom_minimum_size = Vector2(0, 246)
	grid_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	grid_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(grid_scroll)
	grid_scroll.add_child(grid)
	var ids: Array = []
	for e in entries:
		var iid := String(e["id"])
		var n := int(e["count"])
		ids.append(iid)
		var tex: Texture2D = host.call("icon_for_item", iid)
		var cell: Button = _drag_cell(tex, n, 56, {"from": "bag", "id": iid}, true)
		cell.tooltip_text = "%s ×%d\n拖到下面的物品栏就整堆搬过去" % [InventoryManager.item_name(iid), n]
		cell.pressed.connect(func() -> void:
			bag_selected = iid
			_rebuild())
		cell.dropped.connect(func(src: Dictionary) -> void: _on_bag_drop(src))
		cell.context_requested.connect(func(src: Dictionary, at: Vector2) -> void: _open_slot_menu(src, at, "bag"))
		cell.drag_started.connect(func() -> void: drag_active = true)
		cell.drag_ended.connect(func() -> void: drag_active = false)
		grid.add_child(cell)
	for _i in range(entries.size(), slots):
		var empty_cell: Button = _drag_cell(null, 0, 56, {}, true)
		empty_cell.dropped.connect(func(src: Dictionary) -> void: _on_bag_drop(src))
		grid.add_child(empty_cell)
	body.add_child(_hotbar_strip())
	if not ids.has(bag_selected):
		# 验收截图（--bag-demo）直接停在皮革背包上，方便看「使用 · 背包 +6 格」
		bag_selected = "leather_bag" if ids.has("leather_bag") and OS.get_cmdline_user_args().has("--bag-demo") else String(ids[0])
	body.add_child(_bag_detail(bag_selected))


## 10 格自由物品栏：背包下方的拖放区（v1.59.0，照《我的世界》）
func _hotbar_strip() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	box.add_child(head)
	var tip2 := _hint("物品栏 · 10 格（拖进拖出、格间互换；右键 / 长按可拿一半或锁格）")
	tip2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(tip2)
	var sort_btn := _btn("整理")
	sort_btn.tooltip_text = "工具排前面，其余按类型和名称排；锁住的格不动"
	sort_btn.pressed.connect(_on_sort_hotbar)
	head.add_child(sort_btn)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(row)
	for i in HotbarService.SLOT_COUNT:
		var st := HotbarService.slot(i)
		var tex: Texture2D = null
		var n := -1
		if not st.is_empty():
			var id := String(st.get("id", ""))
			if String(st.get("kind", "")) == "tool":
				tex = host.call("icon_for_item", ToolStateService.item_id_for_tool(id))
			else:
				tex = host.call("icon_for_item", id)
				n = int(st.get("count", 0))
		var payload := {} if st.is_empty() else {"from": "hotbar", "slot": i}
		var cell: Button = _drag_cell(tex, n, 56, payload, true)
		var hotkey := "0" if i == 9 else str(i + 1)
		if st.is_empty():
			cell.text = hotkey
			cell.add_theme_font_size_override("font_size", 14)
			cell.tooltip_text = "第 %d 格 · 空\n把背包里的东西拖进来，或者把这里的东西拖回背包" % (i + 1)
		else:
			cell.tooltip_text = "%s（第 %d 格）\n拖回背包 / 拖到别的格" % [
				ToolStateService.display_name(String(st.get("id", ""))) if String(st.get("kind", "")) == "tool" else InventoryManager.item_name(String(st.get("id", ""))),
				i + 1]
		var slot_index := i
		cell.dropped.connect(func(src: Dictionary) -> void: _on_hotbar_drop(src, slot_index))
		cell.context_requested.connect(func(src: Dictionary, at: Vector2) -> void: _open_slot_menu(src, at, "hotbar"))
		cell.drag_started.connect(func() -> void: drag_active = true)
		cell.drag_ended.connect(func() -> void: drag_active = false)
		cell.pressed.connect(func() -> void:
			if HotbarService.select_slot(slot_index):
				GameManager.hud.call("refresh_toolbar"))
		row.add_child(cell)
	return box


## 拖进某个物品栏格：背包来的整堆搬入；物品栏内部来的就换位
func _on_hotbar_drop(src: Dictionary, target: int) -> void:
	var r := {}
	if String(src.get("from", "")) == "bag":
		r = HotbarService.move_from_bag(String(src.get("id", "")), target)
	elif String(src.get("from", "")) == "hotbar":
		r = HotbarService.move_slot(int(src.get("slot", -1)), target)
	if not r.is_empty():
		GameManager.notify(String(r.get("text", "")))
	GameManager.hud.call("refresh_toolbar")
	_rebuild()


## 拖回背包（落在任何一个背包格上）：物品栏那格整堆放回去
func _on_bag_drop(src: Dictionary) -> void:
	if String(src.get("from", "")) != "hotbar":
		return
	var r := HotbarService.take_back(int(src.get("slot", -1)))
	GameManager.notify(String(r.get("text", "")))
	GameManager.hud.call("refresh_toolbar")
	_rebuild()


func _on_sort_hotbar() -> void:
	HotbarService.sort_slots()
	GameManager.notify("物品栏整理好了（锁住的格没动）")
	GameManager.hud.call("refresh_toolbar")
	_rebuild()


## 右键 / 长按菜单：背包格可「拿一半 / 拿 1 个 / 放进空位」，物品栏格可「拿一半回包 / 整堆回包 / 锁定」
func _open_slot_menu(src: Dictionary, at: Vector2, mode: String) -> void:
	if _slot_menu == null:
		_slot_menu = PopupMenu.new()
		add_child(_slot_menu)
		_slot_menu.id_pressed.connect(_on_slot_menu_id)
	_slot_menu.clear()
	_menu_payload = src
	_menu_mode = mode
	if mode == "bag":
		_slot_menu.add_item("拿一半放进物品栏", 0)
		_slot_menu.add_item("拿 1 个放进物品栏", 1)
		_slot_menu.add_item("放进第一个空位", 2)
	else:
		var idx := int(src.get("slot", -1))
		var st := HotbarService.slot(idx)
		if String(st.get("kind", "")) == "item":
			_slot_menu.add_item("拿一半回背包", 3)
			_slot_menu.add_item("整堆拿回背包", 4)
		_slot_menu.add_item("解锁这一格" if HotbarService.is_locked(idx) else "锁住这一格", 5)
	_slot_menu.position = Vector2i(at)
	_slot_menu.popup()


func _on_slot_menu_id(id: int) -> void:
	var r := {}
	match id:
		0, 1:
			var item_id := String(_menu_payload.get("id", ""))
			var target := HotbarService.first_empty()
			if target < 0:
				GameManager.notify("物品栏 10 格满了，先腾一格")
				return
			r = HotbarService.split_from_bag(item_id, target) if id == 0 else HotbarService.split_one_from_bag(item_id, target)
		2:
			r = HotbarService.move_from_bag(String(_menu_payload.get("id", "")), HotbarService.first_empty())
		3:
			r = HotbarService.split_to_bag(int(_menu_payload.get("slot", -1)))
		4:
			r = HotbarService.take_back(int(_menu_payload.get("slot", -1)))
		5:
			var idx := int(_menu_payload.get("slot", -1))
			var now_locked := HotbarService.toggle_lock(idx)
			r = {"text": "第 %d 格已锁住（整理和拖拽都不动它）" % (idx + 1) if now_locked else "第 %d 格解锁了" % (idx + 1)}
	if not r.is_empty():
		GameManager.notify(String(r.get("text", "")))
	GameManager.hud.call("refresh_toolbar")
	_rebuild()


## 既能拖、也能接的格子：底下是 DragSlot，上面盖一张 SlotCard 当皮
func _drag_cell(tex: Texture2D, count: int, px: int, payload: Dictionary, accept: bool) -> Button:
	var cell: Button = DRAG_SLOT_SCRIPT.new()
	cell.custom_minimum_size = Vector2(px, px)
	cell.flat = true
	cell.focus_mode = Control.FOCUS_NONE
	cell.icon_tex = tex
	cell.payload = payload
	cell.accept_drop = accept
	var card := _slot_card(tex, maxi(count, 0), px)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.set_anchors_preset(Control.PRESET_FULL_RECT)
	cell.add_child(card)
	return cell


## 背包详情：图标 + 名称/数量/说明 + 操作按钮
func _bag_detail(item_id: String) -> Control:
	var def := InventoryManager.get_def(item_id)
	var count := InventoryManager.count_in("bag", item_id)
	var card := PanelContainer.new()
	card.theme_type_variation = "SlotCard"
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 14)
	card.add_child(h)
	h.add_child(_slot_card(host.call("icon_for_item", item_id), 0, 56))
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 2)
	h.add_child(info)
	info.add_child(_label("%s ×%d" % [InventoryManager.item_name(item_id), count], 19))
	var in_hotbar := HotbarService.count_of(item_id)
	if in_hotbar > 0:
		info.add_child(_hint("物品栏里另存 ×%d（合计 ×%d），拖回背包就会并到这里" % [in_hotbar, count]))
	info.add_child(_hint(String(def.get("desc", ""))))
	# 工具：显示权威耐久/水量（来自 ToolStateService，UI 只读）
	if String(def.get("type", "")) == "tool":
		var tid := ToolStateService.tool_id_for_item(item_id)
		var mx := ToolStateService.max_durability(tid)
		if mx > 0:
			var line := "耐久 %d/%d" % [ToolStateService.durability(tid), mx]
			if ToolStateService.is_broken(tid):
				line += " · 已损坏，去工坊「工具维修」修理"
			info.add_child(_hint(line))
		if ToolStateService.has_resource(tid, ToolStateService.WATER):
			info.add_child(_hint("水量 %d/%d · 到农场水井旁按 E 装满" % [
				ToolStateService.resource_current(tid, ToolStateService.WATER),
				ToolStateService.resource_max(tid, ToolStateService.WATER)]))
	var acts := VBoxContainer.new()
	acts.add_theme_constant_override("separation", 6)
	h.add_child(acts)
	var store_btn := _btn("存入仓库")
	store_btn.pressed.connect(_on_store.bind(item_id, count))
	acts.add_child(store_btn)
	if String(def.get("type", "")) == "produce":
		var sell_btn := _btn("出售全部")
		sell_btn.pressed.connect(_on_sell.bind(item_id, count))
		acts.add_child(sell_btn)
	if item_id == "leather_bag":
		var slots_now := InventoryManager.bag_slots()
		var use_btn := _btn("使用 · 背包 +%d 格" % InventoryManager.BAG_EXPAND_STEP)
		use_btn.disabled = slots_now >= InventoryManager.BAG_SLOTS_MAX
		use_btn.tooltip_text = "最多扩到 %d 格（现在 %d 格）" % [InventoryManager.BAG_SLOTS_MAX, slots_now]
		use_btn.pressed.connect(_on_use_leather_bag)
		acts.add_child(use_btn)
	# 料理：当场吃一份补精力，或叫上全家吃三人份把当天上限顶高
	if String(def.get("type", "")) == "food":
		var eat_btn := _btn("吃一份 · 精力 +%d" % int(round(clampf(float(def.get("price", 10)) * 0.30, 8.0, 45.0))))
		eat_btn.pressed.connect(_on_eat_food.bind(item_id))
		acts.add_child(eat_btn)
		var meal_btn := _btn("全家共餐 · 3 份")
		meal_btn.tooltip_text = "一家三口一起吃，当天精力上限 +10（最多 +20）"
		meal_btn.pressed.connect(_on_family_meal.bind(item_id))
		acts.add_child(meal_btn)
	# v1.57.0：手抄配方书——背包里点开就能看这一本的原料与步骤
	if String(def.get("type", "")) == "book":
		var read_btn := _btn("翻开看配方")
		read_btn.tooltip_text = "书不消耗，随时都能翻"
		read_btn.pressed.connect(func() -> void: host.call("open_book", item_id))
		acts.add_child(read_btn)
		info.add_child(_hint("这不是消耗品：留在背包里就能一直查。"))
	if String(def.get("type", "")) == "furniture" and GameManager.is_inside() and GameManager.interior != null:
		var put_btn := _btn("进屋装修摆放")
		put_btn.pressed.connect(_on_place_furniture.bind(item_id))
		acts.add_child(put_btn)
	# 任意物品都能进物品栏（v1.59.0：不再限定种子）
	if String(def.get("type", "")) != "tool":
		if HotbarService.has_item(item_id):
			var off2 := _btn("从物品栏拿回")
			off2.pressed.connect(_on_unquick_seed.bind(item_id))
			acts.add_child(off2)
		else:
			var add2 := _btn("放进物品栏")
			add2.pressed.connect(_on_quick_seed.bind(item_id))
			acts.add_child(add2)
	if String(def.get("type", "")) == "seed":
		var cur := _btn("设为当前种子")
		cur.pressed.connect(_on_select_seed.bind(item_id))
		acts.add_child(cur)
	return card


func _on_quick_seed(item_id: String) -> void:
	var r := HotbarService.assign_seed(item_id)
	GameManager.notify(String(r.get("text", "")))
	GameManager.hud.call("refresh_toolbar")
	_rebuild()


func _on_unquick_seed(item_id: String) -> void:
	if HotbarService.remove_seed(item_id):
		GameManager.notify("已从快捷栏移除：%s（背包数量不变）" % InventoryManager.item_name(item_id))
	GameManager.hud.call("refresh_toolbar")
	_rebuild()


func _on_select_seed(item_id: String) -> void:
	var crop := String(InventoryManager.get_def(item_id).get("crop", ""))
	if crop == "":
		return
	if not HotbarService.has_seed(item_id):
		var r := HotbarService.assign_seed(item_id)
		if not bool(r.get("ok", false)):
			GameManager.notify(String(r.get("text", "")))
			return
	if GameManager.player != null:
		GameManager.player.call("set_seed", crop)
		GameManager.hud.call("refresh_toolbar")
	GameManager.notify("当前种子：%s" % InventoryManager.item_name(item_id))


## 皮革背包：消耗 1 个，背包 +6 格；到上限就提示，不吞物品
func _on_use_leather_bag() -> void:
	if InventoryManager.bag_slots() >= InventoryManager.BAG_SLOTS_MAX:
		GameManager.notify("背包已经扩到 %d 格上限了" % InventoryManager.BAG_SLOTS_MAX)
		return
	if not InventoryManager.has_item("leather_bag", 1):
		GameManager.notify("背包里没有皮革背包")
		_rebuild()
		return
	# 先扩容再扣物品：扩容失败（已满）不消耗
	var r := InventoryManager.expand_bag(InventoryManager.BAG_EXPAND_STEP)
	if not bool(r.get("ok", false)):
		GameManager.notify("背包已经扩到上限了")
		_rebuild()
		return
	InventoryManager.remove_item("leather_bag", 1)
	GameManager.notify("背包扩到 %d 格" % int(r.get("slots", InventoryManager.bag_slots())))
	_rebuild()


func _on_bag_slot(event: InputEvent, item_id: String) -> void:
	if event is InputEventMouseButton and event.pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		bag_selected = item_id
		_rebuild()


func _build_warehouse() -> void:
	title.text = "仓库"
	var cols := HBoxContainer.new()
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_theme_constant_override("separation", 22)
	body.add_child(cols)

	# 背包
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(left)
	left.add_child(_section("背包"))
	var lv := _make_scroll_in(left)
	for e in InventoryManager.list_bag():
		var id := String(e["id"])
		var n := int(e["count"])
		var b := _btn("存入 →")
		b.pressed.connect(_on_store.bind(id, n))
		lv.add_child(_item_row(id, n, [b]))

	# 仓库
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(right)
	right.add_child(_section("农场仓库"))
	var rv := _make_scroll_in(right)
	var wh := InventoryManager.list_warehouse()
	if wh.is_empty():
		rv.add_child(_hint("仓库还是空的。"))
	for e in wh:
		var id2 := String(e["id"])
		var n2 := int(e["count"])
		var b2 := _btn("← 取出")
		b2.pressed.connect(_on_take.bind(id2, n2))
		rv.add_child(_item_row(id2, n2, [b2]))
	var lg := _btn("物流调拨 →")
	lg.pressed.connect(func() -> void: open_logistics(1))
	right.add_child(lg)


## D6：独立容器界面（冰箱 / 粮桶等），左侧背包、右侧容器，双向搬运
func _build_container() -> void:
	var cid := container_id if container_id != "" else "warehouse"
	var def := InventoryManager.container_def(cid)
	var cname := String(def.get("name", cid))
	var c = InventoryManager.get_container(cid)
	var slots := int(c.slots) if c != null else int(def.get("slots", 0))
	var used: int = 0
	if c != null:
		used = int(c.used_slots())
	title.text = "%s · %d/%d 格" % [cname, used, slots]

	var cols := HBoxContainer.new()
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_theme_constant_override("separation", 22)
	body.add_child(cols)

	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(left)
	left.add_child(_section("背包"))
	var lv := _make_scroll_in(left)
	var bag_empty := true
	for e in InventoryManager.list_bag():
		bag_empty = false
		var id := String(e["id"])
		var n := int(e["count"])
		var b := _btn("放入 →")
		b.pressed.connect(_on_container_put.bind(cid, id, n))
		lv.add_child(_item_row(id, n, [b]))
	if bag_empty:
		lv.add_child(_hint("背包是空的。"))

	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(right)
	right.add_child(_section(cname))
	var rv := _make_scroll_in(right)
	var list := InventoryManager.list_container(cid)
	if list.is_empty():
		rv.add_child(_hint("%s还是空的。" % cname))
	for e in list:
		var id2 := String(e["id"])
		var n2 := int(e["count"])
		var b2 := _btn("← 取出")
		b2.pressed.connect(_on_container_take.bind(cid, id2, n2))
		var extra: Array = [b2]
		# v1.58.0：书架上抽一本就能翻，不用先拿回背包
		if String(InventoryManager.get_def(id2).get("type", "")) == "book":
			var rb := _btn("翻开")
			rb.pressed.connect(func() -> void: host.call("open_book", id2))
			extra.append(rb)
		rv.add_child(_item_row(id2, n2, extra))
	if cid == "book_shelf":
		rv.add_child(_hint("书架上只收手抄的菜谱与酒谱；抽下来点「翻开」就能看原料和步骤。"))
		var all := _btn("把背包里的书全部归架")
		all.pressed.connect(func() -> void:
			var moved := RecipeBookManager.shelve_all()
			GameManager.notify("归架 %d 本" % moved if moved > 0 else "背包里没有可归架的书")
			_rebuild())
		rv.add_child(all)
	if cid == "fridge":
		rv.add_child(_hint("冰箱里放着的食材腐坏得慢：同样的时间只算四分之一。"))
	elif cid == "grain_bin":
		rv.add_child(_hint("粮桶阴凉干燥，种子和谷物腐坏速度减半。"))


func _on_container_put(cid: String, item_id: String, _n: int) -> void:
	var moved := InventoryManager.transfer("bag", cid, item_id, 1)
	if moved <= 0:
		GameManager.notify("放不进去（格子不够或分类不允许）")
	else:
		GameManager.notify("放入 %s" % InventoryManager.item_name(item_id))
	_rebuild()


func _on_container_take(cid: String, item_id: String, _n: int) -> void:
	var moved := InventoryManager.transfer(cid, "bag", item_id, 1)
	if moved <= 0:
		GameManager.notify("背包放不下")
	else:
		GameManager.notify("取出 %s" % InventoryManager.item_name(item_id))
	_rebuild()


func _build_shop() -> void:
	title.text = "种子商店 · 资金 %s" % EconomyManager.format_money()
	var v := _make_scroll()

	v.add_child(_section("种子（%s季）" % TimeManager.get_season_name()))
	for crop_id in CropManager.order:
		var def := CropManager.get_def(crop_id)
		var seasons: Array = def.get("season", [])
		var can := seasons.has(TimeManager.season)
		var seed_id := CropManager.get_seed_item(crop_id)
		var sq := EconomyManager.quote(seed_id, 1, "buy")
		var sold_out := MarketManager.is_sold_out(seed_id)
		var btns: Array = []
		var b1 := _btn("售罄" if sold_out else "买 1")
		b1.disabled = sold_out
		b1.pressed.connect(_on_buy.bind(crop_id, 1))
		btns.append(b1)
		var b5 := _btn("买 5")
		b5.disabled = sold_out
		b5.pressed.connect(_on_buy.bind(crop_id, 5))
		btns.append(b5)
		var title := "%s%s" % [def.get("name", crop_id), "" if can else "（当季不可种）"]
		var meta := "%d 天 · %s · %s" % [int(float(def.get("grow_days", 5.0))),
			EconomyManager.format_money(int(sq.get("unit", EconomyManager.seed_price(crop_id)))), MarketManager.stock_text(seed_id)]
		v.add_child(_shop_row(host.call("icon_for_item", seed_id), title, meta, btns, not can))

	_append_repair_section(v, "工坊建好前，种子商店先提供临时维修：按缺失耐久计价，最低 %s；恢复满耐久，不补壶里的水。" % EconomyManager.format_money(40))

	v.add_child(HSeparator.new())
	v.add_child(_section("室内家具"))
	for item_id in RoomStateManager.FURNITURE.keys():
		var idef := InventoryManager.get_def(String(item_id))
		var fq := EconomyManager.quote(String(item_id), 1, "buy")
		var fb := _btn("买 1")
		fb.pressed.connect(_on_buy_item.bind(String(item_id), 1))
		v.add_child(_shop_row(host.call("icon_for_item", String(item_id)),
			String(idef.get("name", item_id)),
			"%s · %s" % [EconomyManager.format_money(int(fq.get("unit", idef.get("price", 0)))), MarketManager.stock_text(String(item_id))],
			[fb], false))
	v.add_child(_hint("家具买下后在背包里，进室内点“摆到房间”就能摆放。"))
	v.add_child(_hint("卧室当前：%s。舒适度越高，睡醒当天精力上限越高（%s）；家具成色也计入。" % [
		RoomStateManager.comfort_text("house"), _comfort_bonus_text()]))

	var mats: Array = []
	for iid in InventoryManager.item_defs.keys():
		var ed: Dictionary = InventoryManager.item_defs[iid]
		if String(ed.get("type", "")) != "special":
			continue
		if int(ed.get("price", 0)) <= 0:
			continue
		mats.append(String(iid))
	if not mats.is_empty():
		v.add_child(HSeparator.new())
		v.add_child(_section("建材"))
		for mid in mats:
			var mq := EconomyManager.quote(String(mid), 1, "buy")
			var mb := _btn("售罄" if MarketManager.is_sold_out(String(mid)) else "买 1")
			mb.disabled = MarketManager.is_sold_out(String(mid))
			mb.pressed.connect(_on_buy_item.bind(String(mid), 1))
			v.add_child(_shop_row(host.call("icon_for_item", String(mid)), InventoryManager.item_name(String(mid)),
				"%s · %s" % [EconomyManager.format_money(int(mq.get("unit", 0))), MarketManager.stock_text(String(mid))], [mb], false))
		v.add_child(_hint("木料用来扩建农舍：地契箱里的图纸会写明要多少。"))

	v.add_child(HSeparator.new())
	v.add_child(_section("宠物用品"))
	for f in PetManager.food_items():
		var fd: Dictionary = f
		var fid := String(fd.get("item", ""))
		var pq := EconomyManager.quote(fid, 1, "buy")
		var pb := _btn("售罄" if MarketManager.is_sold_out(fid) else "买 1")
		pb.disabled = MarketManager.is_sold_out(fid)
		pb.pressed.connect(_on_buy_item.bind(fid, 1))
		v.add_child(_shop_row(host.call("icon_for_item", fid), String(fd.get("name", fid)),
			"%s · %s" % [EconomyManager.format_money(int(pq.get("unit", fd.get("price", 8)))), MarketManager.stock_text(fid)], [pb], false))
	v.add_child(_hint("宠物只吃这里卖的宠物干粮；随便丢作物它是不吃的。"))

	v.add_child(HSeparator.new())
	v.add_child(_section("出售农产品（我的背包）"))
	var any := false
	for e in InventoryManager.list_bag():
		if String(e["def"].get("type", "")) != "produce":
			continue
		any = true
		var item_id := String(e["id"])
		var n := int(e["count"])
		var s1 := _btn("卖 1")
		s1.pressed.connect(_on_sell.bind(item_id, 1))
		var sa := _btn("全部卖出")
		sa.pressed.connect(_on_sell.bind(item_id, n))
		v.add_child(_shop_row(host.call("icon_for_item", item_id), "%s ×%d" % [InventoryManager.item_name(item_id), n],
			"单价 %s（价格随季节浮动）" % EconomyManager.format_money(EconomyManager.sell_price(item_id)), [s1, sa], false))
	if not any:
		v.add_child(_hint("背包里还没有可以出售的农产品。"))


## 商店行：凹槽图标 + 名称/行情 + 右侧按钮组。当季不可种的行整体压暗。
func _shop_row(tex: Texture2D, name_text: String, meta: String, buttons: Array, dim: bool) -> Control:
	var card := PanelContainer.new()
	card.theme_type_variation = "SlotCard"
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 14)
	card.add_child(h)
	h.add_child(_slot_card(tex, 0, 52, dim))
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 2)
	h.add_child(info)
	var nl := _label(name_text, 18)
	if dim:
		nl.modulate = Color(1, 1, 1, 0.6)
	info.add_child(nl)
	info.add_child(_hint(meta))
	for b in buttons:
		var btn: Button = b
		btn.custom_minimum_size = Vector2(64, 0)
		h.add_child(btn)
	return card


## D11：扩建与室内环境（地契箱打开）——先展示新边界 / 费用 / 材料，再原子扣除
func _build_land() -> void:
	title.text = "土地总览 · 已拥有 %d/%d 块" % [LandService.owned_parcels().size(), LandService.ordered_parcels().size()]
	var v := _make_scroll()
	v.add_child(_hint("每块新地都是 22×14 格，和自家农田一样大。余额：%s。" % EconomyManager.format_money()))
	var nav := HBoxContainer.new()
	nav.add_theme_constant_override("separation", 6)
	var nb := _btn("产业设施（%d 座）" % IndustryManager.all_sites().size())
	nb.pressed.connect(func() -> void: open("industry"))
	nav.add_child(nb)
	var eb := _btn("施工订单")
	eb.pressed.connect(func() -> void: open("expand"))
	nav.add_child(eb)
	v.add_child(nav)
	for raw in LandService.ordered_parcels():
		var p: Dictionary = raw
		var owned := bool(p.get("owned", false))
		var card := PanelContainer.new()
		card.theme_type_variation = "SlotCard"
		var cv := VBoxContainer.new()
		cv.add_theme_constant_override("separation", 4)
		card.add_child(cv)
		var head := HBoxContainer.new()
		head.add_child(_label(String(p.get("name", "")), 18))
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(spacer)
		head.add_child(_label(_land_status_text(p), 15))
		cv.add_child(head)
		var r: Rect2i = p.get("rect", Rect2i())
		cv.add_child(_hint("位置 %d,%d · 面积 %d×%d · 用途 %s%s" % [
			r.position.x, r.position.y, r.size.x, r.size.y,
			LandService.use_name(String(p.get("use", "other"))),
			"（剧情固定用途）" if bool(p.get("use_locked", false)) else ""]))
		cv.add_child(_hint(String(p.get("desc", ""))))
		if owned:
			if String(p.get("use", "")) == "orchard":
				var ob := _btn("果园管理 · 已栽 %d 株" % OrchardManager.count_in_parcel(String(p.get("id", ""))))
				ob.pressed.connect(func(): open("orchard"))
				cv.add_child(ob)
				cv.add_child(_hint("果树和灌木都种在这里；首次结果按天走，采完过几天再结一批。"))
			elif String(p.get("use", "")) == "vineyard":
				var vb := _btn("葡萄园管理 · 已栽 %d 株" % VineyardManager.count_in_parcel(String(p.get("id", ""))))
				vb.pressed.connect(func(): open("vineyard"))
				cv.add_child(vb)
				cv.add_child(_hint("先给格子立架（木料×2 + 60 金），再买苗栽下去；不立架也能长，但成色封顶 fine。"))
			else:
				cv.add_child(_hint("产权已登记；设施面板里可以在这块地上建圈舍。"))
			v.add_child(card)
			continue
		var region := String(p.get("region", "farm"))
		var open := region == "farm" or RegionManager.is_discovered(region)
		var price := int(p.get("price", 0))
		var afford := EconomyManager.can_afford(price)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		row.add_child(_label("%d 金" % price, 16))
		var b := _btn("买下")
		b.disabled = not open or not afford
		if not open:
			b.tooltip_text = "先去%s探索" % String(RegionManager.get_region(region).get("name", region))
		b.pressed.connect(func(): _on_buy_parcel(String(p.get("id", ""))))
		row.add_child(b)
		cv.add_child(row)
		if open and not afford:
			cv.add_child(_hint("还差 %d 金。这块地满耕一天大约净收 %d 金，攒够要些日子——先把手上的田种满。" % [
				price - EconomyManager.money, int(p.get("capacity", 36)) * 8]))
		if not open:
			cv.add_child(_hint("区域未解锁：先去%s走一趟。" % String(RegionManager.get_region(region).get("name", region))))
		v.add_child(card)
	v.add_child(_hint("提示：买地后地块边界会变绿；未买的地块是琥珀色，价格直接标在地面上。"))


## 地产卡右上角那行字：产权 → 开发 → 用途，三段各说各的，
## 不再用一个"已拥有"概括所有事情。
func _land_status_text(p: Dictionary) -> String:
	var owned := bool(p.get("owned", false))
	if not owned:
		var region := String(p.get("region", "farm"))
		var open := region == "farm" or RegionManager.is_discovered(region)
		return "待售" if open else "待探索"
	if String(p.get("development_status", "")) != LandService.DEV_READY:
		return "已购 · 待开发"
	if String(p.get("use_status", "")) != LandService.USE_ACTIVE:
		return "已购 · 用途未启动"
	return "已购 · 经营中"


func _on_buy_parcel(pid: String) -> void:
	var r := LandService.buy_parcel(pid)
	if bool(r.get("ok", false)):
		GameManager.notify("买下了 %s" % String((r.get("parcel", {}) as Dictionary).get("name", pid)))
	else:
		GameManager.notify("买不了：%s" % _land_reason(String(r.get("reason", ""))))
	_rebuild()


func _land_reason(code: String) -> String:
	match code:
		"no_money": return "钱不够"
		"already_owned": return "这块地已经是你的"
		"region_locked": return "区域还没解锁，先去对应区域走一趟"
		"unknown_parcel": return "找不到这块地"
		"not_owned": return "这块地还没买"
		"assets_present": return "地上还有建筑，先拆掉再改用途"
		"animals_present": return "地上还有动物，先转移或卖掉"
		"unknown_use": return "没有这种用途"
		"cross_parcel": return "不能跨地块"
		_: return code


func _build_expand() -> void:
	title.text = "农场规划桌 · 资金 %s" % EconomyManager.format_money()
	var v := _make_scroll()

	# ---- 四个分区入口：土地 / 产业 / 住宅 / 施工
	# 以前这张桌子只写"农舍现状 + 施工订单"，三个家具门牌全指向这里，
	# 玩家进来找不到买地和盖产业设施的地方。现在一进来先摆分区。
	v.add_child(_section("先办哪件事"))
	var nav := HBoxContainer.new()
	nav.add_theme_constant_override("separation", 6)
	var land_n := LandService.owned_parcels().size()
	var b_land := _btn("土地总览（%d 块）" % land_n)
	b_land.pressed.connect(func() -> void: open("land"))
	nav.add_child(b_land)
	var b_ind := _btn("产业设施（%d 座）" % IndustryManager.all_sites().size())
	b_ind.pressed.connect(func() -> void: open("industry"))
	nav.add_child(b_ind)
	v.add_child(nav)
	v.add_child(_hint("买地、改用途在「土地总览」；木材场、采石场在「产业设施」；房子和工坊的扩建还在这张桌子下面的施工订单里。"))
	v.add_child(HSeparator.new())

	v.add_child(_section("农舍现状"))
	var st := InteriorEnvironment.expansion_status()
	var cur: Array = st.get("current_size", [20, 11])
	v.add_child(_hint("布局：%s · %d×%d 格 · 扩建等级 %d/%d · 季节主题：%s" % [
		"农舍（东厢）" if int(st.get("level", 0)) >= 1 else "农舍",
		int(cur[0]), int(cur[1]), int(st.get("level", 0)), int(st.get("max_level", 1)),
		InteriorEnvironment.theme_name()]))
	if BuildingManager.is_placed("workshop"):
		v.add_child(_hint("工坊阶段：%s · 升级工程也在下面的施工订单里（木工区、石材区……）" % WorkshopManager.level_label()))

	v.add_child(HSeparator.new())
	v.add_child(_section("施工订单"))
	v.add_child(_hint("接单不花钱：先把材料交到工地，再点「开工」才扣款。工期按游戏时间推进，睡觉时也在施工。"))
	for pid in ConstructionManager.project_order:
		v.add_child(_project_card(String(pid)))
	if not ConstructionManager.refunds.is_empty():
		var total := 0
		for r in ConstructionManager.refunds:
			total += int((r as Dictionary).get("n", 0))
		var rb := _btn_wide("领回退料（%d 件，背包放不下时暂存在工地）" % total, _on_claim_refunds)
		v.add_child(rb)
	v.add_child(HSeparator.new())
	v.add_child(_hint("工坊建好后，里面的木工台能把木料刨成木板；石料由种子商店每天限量出售。这两样是储藏室与工作间的关键材料。"))


## 单个工程卡片：状态 / 材料 / 费用 / 操作
func _project_card(pid: String) -> Control:
	var p := ConstructionManager.project(pid)
	var card := PanelContainer.new()
	card.theme_type_variation = "SlotCard"
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	card.add_child(v)

	var head := HBoxContainer.new()
	head.add_child(_label(String(p.get("name", pid)), 19))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	head.add_child(_label("%s · 约 %s" % [ConstructionManager.status_label(pid), ConstructionManager.duration_text(pid)], 15))
	v.add_child(head)
	v.add_child(_hint(String(p.get("desc", ""))))

	var has_order := not ConstructionManager.active_order_of(pid).is_empty()
	var o := ConstructionManager.active_order_of(pid)
	if has_order:
		var rows := ConstructionManager.material_status(String(o.get("id", "")))
		var line: Array = []
		for r in rows:
			var row: Dictionary = r
			line.append("%s %d/%d" % [String(row.get("name", "")), int(row.get("have", 0)), int(row.get("need", 0))])
		v.add_child(_hint("备料：" + " · ".join(line)))
		for r in rows:
			var row: Dictionary = r
			if bool(row.get("ok", false)):
				continue
			var hb := HBoxContainer.new()
			var lack := _hint("还缺 %s %d 件" % [String(row.get("name", "")),
				int(row.get("need", 0)) - int(row.get("have", 0))])
			lack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			lack.autowrap_mode = TextServer.AUTOWRAP_OFF
			hb.add_child(lack)
			var db := _btn("交付%s" % String(row.get("name", "")))
			db.pressed.connect(_on_construct_deliver.bind(String(o.get("id", "")), String(row.get("item", ""))))
			hb.add_child(db)
			v.add_child(hb)
		if ConstructionManager.status_of(pid) != "building":
			v.add_child(_hint("开工时扣款：%s（现有 %s）" % [EconomyManager.format_money(int(p.get("cost", 0))), EconomyManager.format_money()]))
	else:
		var mats: Array = []
		for m in p.get("materials", []):
			mats.append("%s×%d" % [InventoryManager.item_name(String((m as Dictionary).get("item", ""))), int((m as Dictionary).get("need", 0))])
		v.add_child(_hint("需要：%s · %s" % [EconomyManager.format_money(int(p.get("cost", 0))), "、".join(mats) if not mats.is_empty() else "无材料"]))

	var site := ConstructionManager.site_info(pid)
	if int(site.get("count", 0)) > 0 and ConstructionManager.status_of(pid) != "built":
		var sb := _btn_wide("清理工地：%d 处树石 · %s" % [int(site.get("count", 0)), EconomyManager.format_money(int(site.get("cost", 0)))],
			_on_clear_site.bind(pid))
		sb.disabled = EconomyManager.money < int(site.get("cost", 0))
		v.add_child(sb)

	var status := ConstructionManager.status_of(pid)
	var reason := ""
	if status == "locked":
		reason = "先完成：%s" % "、".join(ConstructionManager.unmet_requirements(pid))
	elif status == "built":
		reason = "已完工"
	elif status == "ready":
		reason = "材料齐了，可以开工"
	if reason != "":
		v.add_child(_hint(reason))

	if status == "available":
		var b := _btn_wide("接单：%s" % String(p.get("name", "")), _on_construct_accept.bind(pid))
		v.add_child(b)
	elif status == "collecting" or status == "ready":
		var hb2 := HBoxContainer.new()
		var oid := String(ConstructionManager.active_order_of(pid).get("id", ""))
		var sb := _btn("开工")
		sb.disabled = status != "ready" or EconomyManager.money < int(p.get("cost", 0))
		sb.pressed.connect(_on_construct_start.bind(oid))
		hb2.add_child(sb)
		var cb := _btn("撤单退料")
		cb.pressed.connect(_on_construct_cancel.bind(oid))
		hb2.add_child(cb)
		v.add_child(hb2)
	elif status == "building":
		var o2 := ConstructionManager.active_order_of(pid)
		v.add_child(_hint("施工中 · 预计第 %s 完工" % _due_day_text(int(o2.get("complete_at", 0)))))
	elif status == "blocked":
		v.add_child(_hint("工地被占：%s。腾出位置后会自动继续。" % String(ConstructionManager.active_order_of(pid).get("blocked_reason", ""))))
	return card


func _due_day_text(total: int) -> String:
	var day := int(total) / 1440 + 1
	var mins := int(total) % 1440
	return "%d 天 %02d:%02d" % [day, mins / 60, mins % 60]


func _on_construct_accept(pid: String) -> void:
	var r := ConstructionManager.create_order(pid)
	GameManager.notify(String(r.get("message", "")))
	_rebuild()


func _on_construct_deliver(order_id: String, item_id: String) -> void:
	var r := ConstructionManager.deliver(order_id, item_id)
	GameManager.notify(String(r.get("message", "")))
	_rebuild()


func _on_construct_start(order_id: String) -> void:
	var r := ConstructionManager.start(order_id)
	GameManager.notify(String(r.get("message", "")))
	_rebuild()


func _on_clear_site(pid: String) -> void:
	var r := ConstructionManager.clear_site(pid)
	GameManager.notify(String(r.get("message", "")))
	_rebuild()


func _on_construct_cancel(order_id: String) -> void:
	var r := ConstructionManager.cancel(order_id)
	GameManager.notify(String(r.get("message", "")))
	_rebuild()


func _on_claim_refunds() -> void:
	var r := ConstructionManager.claim_refunds()
	GameManager.notify(String(r.get("message", "")))
	_rebuild()


## 工坊面板：木工台配方 + 加工队列 + 待领取成品
func _build_craft() -> void:
	title.text = "工坊 · 木工台"
	var v := _make_scroll()
	_craft_body(v)


## 工坊管理站的「材料加工」页签：同一份木工台内容，入口不同
func _build_workshop_craft() -> void:
	title.text = "工坊管理站 · 材料加工"
	var v := _make_scroll()
	v.add_child(_workshop_tabs("craft"))
	_craft_body(v)


## 工坊页签：设施台账 / 工坊升级 / 材料加工 / 施工订单
func _workshop_tabs(active: String) -> Control:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 6)
	var tabs := [
		["facility", "设施台账", "workshop_station"],
		["upgrade", "工坊升级", "workshop_upgrade"],
		["craft", "材料加工", "workshop_craft"],
	]
	for raw in tabs:
		var row: Array = raw
		var b := _btn(String(row[1]))
		var on := String(row[0]) == active
		b.disabled = on
		b.pressed.connect(func() -> void:
			mode = String(row[2])
			_rebuild())
		hb.add_child(b)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(sp)
	var eb := _btn("施工订单")
	eb.pressed.connect(func() -> void:
		mode = "expand"
		_rebuild())
	hb.add_child(eb)
	return hb


## 工坊升级：当前阶段 + W0–W4 阶段表 + 可接的升级工程
func _build_workshop_upgrade() -> void:
	title.text = "工坊管理站 · 工坊升级"
	var v := _make_scroll()
	v.add_child(_workshop_tabs("upgrade"))
	if not BuildingManager.is_placed("workshop"):
		v.add_child(_empty_state("工坊还没建好", "先在「扩建与工坊」里接下工坊工程：备好材料、开工、等工期结束。"))
		return
	v.add_child(_section("当前阶段"))
	v.add_child(_hint("阶段：%s" % WorkshopManager.level_label()))
	var stations := WorkshopManager.unlocked_stations()
	if not stations.is_empty():
		v.add_child(_hint("已解锁设备：%s" % "、".join(stations)))
	var nxt := WorkshopManager.level + 1
	if WorkshopManager.stage_def(nxt).is_empty():
		v.add_child(_hint("已经是当前配置的最高阶段。"))
	else:
		v.add_child(_hint("下一阶段：W%d %s" % [nxt, WorkshopManager.level_name(nxt)]))

	v.add_child(HSeparator.new())
	v.add_child(_section("阶段表"))
	for raw in WorkshopManager.stage_list():
		var st: Dictionary = raw
		var lv := int(st.get("level", 0))
		var card := PanelContainer.new()
		card.theme_type_variation = "SlotCard"
		var cv := VBoxContainer.new()
		cv.add_theme_constant_override("separation", 3)
		card.add_child(cv)
		var head := HBoxContainer.new()
		head.add_child(_label("W%d %s" % [lv, String(st.get("name", ""))], 18))
		var sp := Control.new()
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(sp)
		var state := "当前阶段" if lv == WorkshopManager.level else ("已完成" if lv < WorkshopManager.level else "未解锁")
		if not bool(st.get("enabled", false)):
			state = "暂未开放"
		head.add_child(_label(state, 15))
		cv.add_child(head)
		cv.add_child(_hint(String(st.get("desc", ""))))
		var unlocks: Array = []
		for rid in st.get("recipes", []):
			unlocks.append(String(CraftingManager.recipe(String(rid)).get("name", rid)))
		if not unlocks.is_empty():
			cv.add_child(_hint("新增配方：%s" % "、".join(unlocks)))
		if not bool(st.get("enabled", false)):
			cv.add_child(_hint("未开放原因：%s" % String(st.get("locked_reason", ""))))
		v.add_child(card)

	v.add_child(HSeparator.new())
	v.add_child(_section("升级工程"))
	var any := false
	for pid in ConstructionManager.project_order:
		var eff: Dictionary = ConstructionManager.project(String(pid)).get("effect", {})
		if String(eff.get("type", "")) != "workshop_upgrade":
			continue
		any = true
		v.add_child(_project_card(String(pid)))
	if not any:
		v.add_child(_hint("当前没有可接的工坊升级工程。"))


## 木工台主体：工坊面板与管理站「材料加工」共用
func _craft_body(v: Node) -> void:
	if not BuildingManager.is_placed("workshop"):
		v.add_child(_empty_state("工坊还没建好", "在「扩建与工坊」里接下工坊工程，备好 %s 和木料×18 就能动工。" % EconomyManager.format_money(1500)))
		return
	v.add_child(_hint("当前阶段：%s（在「工坊升级」里提升阶段可解锁更多配方）" % WorkshopManager.level_label()))
	v.add_child(_section("木工台"))
	v.add_child(_hint(CraftingManager.progress_text()))
	var queue := CraftingManager.queue_size()
	if queue > 1:
		v.add_child(_hint("队列里还有 %d 单在等。" % (queue - 1)))
	if not CraftingManager.outputs.is_empty():
		var hb := HBoxContainer.new()
		var outs: Array = []
		for o in CraftingManager.output_rows():
			outs.append("%s×%d" % [String((o as Dictionary).get("name", "")), int((o as Dictionary).get("n", 0))])
		hb.add_child(_hint("待领取：" + "、".join(outs)))
		var sp := Control.new()
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hb.add_child(sp)
		var gb := _btn("取走")
		gb.pressed.connect(_on_craft_collect)
		hb.add_child(gb)
		v.add_child(hb)

	_append_repair_section(v, "工坊负责修理农具：按缺失耐久计价，最低 %s；维修恢复满耐久，不补壶里的水。" % EconomyManager.format_money(40))
	_append_upgrade_section(v)
	v.add_child(HSeparator.new())
	v.add_child(_section("配方"))
	for r in CraftingManager.recipe_list():
		var rd: Dictionary = r
		var card := PanelContainer.new()
		card.theme_type_variation = "SlotCard"
		var cv := VBoxContainer.new()
		cv.add_theme_constant_override("separation", 4)
		card.add_child(cv)
		var head := HBoxContainer.new()
		head.add_child(_label(String(rd.get("name", "")), 18))
		var sp2 := Control.new()
		sp2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(sp2)
		var out: Dictionary = rd.get("out", {})
		head.add_child(_label("→ %s×%d · %d 分钟" % [InventoryManager.item_name(String(out.get("item", ""))),
			int(out.get("n", 1)), int(rd.get("minutes", 60))], 15))
		cv.add_child(head)
		cv.add_child(_hint(String(rd.get("desc", ""))))
		var cost: Array = []
		for c in rd.get("cost", []):
			cost.append("%s×%d" % [InventoryManager.item_name(String((c as Dictionary).get("item", ""))), int((c as Dictionary).get("need", 0))])
		cv.add_child(_hint("材料：" + "、".join(cost)))
		var chk := CraftingManager.can_start(String(rd.get("id", "")))
		var b := _btn_wide("开工", _on_craft_start.bind(String(rd.get("id", ""))))
		b.disabled = not bool(chk.get("ok", false))
		if not bool(chk.get("ok", false)):
			cv.add_child(_hint(String(chk.get("message", ""))))
		cv.add_child(b)
		v.add_child(card)


func _on_craft_start(rid: String) -> void:
	var r := CraftingManager.start(rid)
	GameManager.notify(String(r.get("message", "")))
	_rebuild()


func _on_craft_collect() -> void:
	var r := CraftingManager.collect()
	GameManager.notify(String(r.get("message", "")))
	_rebuild()



## 工具维修区块：工坊与种子商店共用（RepairProvider 两个实现点，报价都来自 ToolStateService）
func _append_repair_section(v: Node, intro: String) -> void:
	v.add_child(HSeparator.new())
	v.add_child(_section("工具维修"))
	v.add_child(_hint(intro))
	var any_repair := false
	for tid in ToolStateService.order:
		var id := String(tid)
		var mx := ToolStateService.max_durability(id)
		if mx <= 0:
			continue
		var q := ToolStateService.repair_quote(id)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		row.custom_minimum_size = Vector2(0, 30)
		row.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		row.add_child(_label("%s %d/%d" % [ToolStateService.display_name(id), ToolStateService.durability(id), mx], 16))
		var sp := Control.new()
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(sp)
		if not bool(q.get("ok", false)):
			row.add_child(_label("耐久已满", 15))
		else:
			any_repair = true
			row.add_child(_label(EconomyManager.format_money(int(q.get("cost", 0))), 15))
			var rb := _btn("维修")
			rb.custom_minimum_size = Vector2(64, 28)
			rb.pressed.connect(_on_repair.bind(id))
			row.add_child(rb)
		v.add_child(row)
	if not any_repair:
		v.add_child(_hint("所有工具状态良好。"))

## 工具换钢刃：需要 W3 金属区、铁锭与木料，一点就换，不走排期（当场换刃）。
func _append_upgrade_section(v: Node) -> void:
	v.add_child(HSeparator.new())
	v.add_child(_section("工具升级"))
	v.add_child(_hint("工坊金属区（W3）建成后，可以给旧工具换钢刃。耐久上限提高，旧耐久按比例带过去；升级不改快捷栏位置。"))
	var any := false
	for tid in ToolStateService.order:
		var id := String(tid)
		if ToolStateService.tier_defs(id).size() <= 1:
			continue
		any = true
		var q := ToolStateService.upgrade_quote(id)
		var card := PanelContainer.new()
		card.theme_type_variation = "SlotCard"
		var cv := VBoxContainer.new()
		cv.add_theme_constant_override("separation", 4)
		card.add_child(cv)
		var head := HBoxContainer.new()
		head.add_child(_label(ToolStateService.display_name(id), 18))
		var sp := Control.new()
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(sp)
		var next_i := mini(ToolStateService.tier(id) + 1, ToolStateService.max_tier(id))
		var nd: Dictionary = ToolStateService.tier_defs(id)[next_i]
		var base_name := String(ToolStateService.get_definition(id).get("name", id))
		var next_name := String(nd.get("name", "")) + base_name
		head.add_child(_label("→ %s · 耐久 %d" % [next_name, int(nd.get("durability_max", 0))], 15))
		cv.add_child(head)
		var up: Dictionary = nd.get("upgrade", {})
		cv.add_child(_hint(String(up.get("desc", ""))))
		var mats: Array = []
		for m in q.get("materials", []):
			mats.append("%s ×%d（现有 %d）" % [InventoryManager.item_name(String((m as Dictionary).get("item", ""))),
				int((m as Dictionary).get("need", 0)), int((m as Dictionary).get("have", 0))])
		cv.add_child(_hint("材料：" + ("、".join(mats) if not mats.is_empty() else "无") +
			("　花费 %s" % EconomyManager.format_money(int(q.get("cost", 0))) if int(q.get("cost", 0)) > 0 else "")))
		var b := _btn_wide("换钢刃" if String(nd.get("id", "")) == "steel" else "升级", _on_upgrade.bind(id))
		b.disabled = not bool(q.get("ok", false))
		if not bool(q.get("ok", false)):
			cv.add_child(_hint(String(q.get("text", ""))))
		cv.add_child(b)
		v.add_child(card)
	if not any:
		v.add_child(_hint("现在的工具都还没有可换的档位。"))


func _on_upgrade(tool_id: String) -> void:
	var r := ToolStateService.upgrade(tool_id)
	GameManager.notify(String(r.get("text", "")))
	_after_tool_change()


func _after_tool_change() -> void:
	if GameManager.hud != null and GameManager.hud.has_method("refresh_toolbar"):
		GameManager.hud.call("refresh_toolbar")
	_rebuild()


func _on_repair(tool_id: String) -> void:
	var r := ToolStateService.repair(tool_id)
	GameManager.notify(String(r.get("text", "")))
	GameManager.hud.call("refresh_toolbar")
	_rebuild()


## 农事手册：农舍书柜 / 商店书架共用同一份作物数据（只读，不改任何状态）
## 节庆面板：一桌上摆什么、交了多少、还缺什么。只在节庆当天有用，平时进来就说明下次什么时候办。
func _build_festival() -> void:
	var today := FestivalManager.today()
	if today.is_empty():
		title.text = "村镇节庆"
		body.add_child(_hint("今天广场上没有节庆。秋收节在秋季最后一天，白天开一整天——错过了就得等明年。"))
		return
	var fid := String(today.get("id", ""))
	var fname := String(today.get("name", fid))
	title.text = "%s · %s" % [fname, "已经开席" if FestivalManager.rewarded(fid) else ("进行中" if FestivalManager.is_open(fid) else "已收摊")]
	body.add_child(_hint(String(today.get("desc", ""))))
	if not FestivalManager.is_open(fid):
		body.add_child(_hint("摊子只在 %02d:00–%02d:00 之间开，今天已经收了。" % [
			int(today.get("open_minute", 480)) / 60, int(today.get("close_minute", 1140)) / 60]))
	var v := _make_scroll()
	v.add_child(_section("长桌上的份例"))
	for raw in FestivalManager.offering_lines(fid):
		var line: Dictionary = raw
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var nm := _label("%s %d / %d" % [String(line.get("name", "")), int(line.get("got", 0)), int(line.get("want", 0))], 17)
		nm.custom_minimum_size = Vector2(190, 0)
		row.add_child(nm)
		var meta := "背包 %d" % int(line.get("have", 0))
		if String(line.get("min_quality", "")) != "":
			meta += " · 要%s以上" % String(line.get("min_quality_name", ""))
		var hint := _hint(meta)
		hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(hint)
		if not bool(line.get("done", false)):
			var b := _btn("交这一样")
			b.disabled = not FestivalManager.is_open(fid)
			b.pressed.connect(_on_festival_deliver.bind(fid, String(line.get("item", ""))))
			row.add_child(b)
		else:
			row.add_child(_hint("已交齐"))
		v.add_child(row)
	var reward: Dictionary = today.get("reward", {})
	var rparts: Array = []
	if int(reward.get("money", 0)) > 0:
		rparts.append("%d 金" % int(reward.get("money", 0)))
	if int(reward.get("reputation", 0)) > 0:
		rparts.append("声望 +%d" % int(reward.get("reputation", 0)))
	for iid in (reward.get("items", {}) as Dictionary).keys():
		rparts.append("%s×%d" % [InventoryManager.item_name(String(iid)), int((reward.get("items", {}) as Dictionary)[iid])])
	v.add_child(_section("开席回礼"))
	v.add_child(_hint("、".join(PackedStringArray(rparts)) if not rparts.is_empty() else "今年只图个热闹"))
	if FestivalManager.rewarded(fid):
		v.add_child(_hint("今年的席已经开了。明年秋天再来。"))
	else:
		v.add_child(_hint("份例交齐就开席；带成色的东西只认达标的那几份，低档货不会被拿去顶。"))


func _on_festival_deliver(festival_id: String, item_id: String) -> void:
	var r := FestivalManager.deliver(festival_id, item_id)
	GameManager.notify(String(r.get("message", "")))
	_rebuild()


func _build_codex() -> void:
	title.text = "农事手册 · 图鉴"
	var intro := _hint("图鉴只记录已经认识的对象；没见过的只显示「尚未研究」，不显示隐藏数值。")
	intro.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(intro)
	var v := _make_scroll()
	var first := true
	for kind in CodexManager.KINDS:
		if kind == "knowledge":
			continue
		var prog := CodexManager.progress(kind)
		var hdr := HBoxContainer.new()
		hdr.add_child(_section("%s（已发现 %d / %d）" % [CodexManager.category_name(kind), int(prog["found"]), int(prog["total"])]))
		if first:
			first = false
			var spacer := Control.new()
			spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			hdr.add_child(spacer)
			var go := _btn("去研究")
			go.pressed.connect(func(): open("research"))
			hdr.add_child(go)
		v.add_child(hdr)
		var grid := GridContainer.new()
		grid.columns = 4
		grid.add_theme_constant_override("h_separation", 10)
		grid.add_theme_constant_override("v_separation", 10)
		v.add_child(grid)
		for id in CodexManager.ids_of(kind):
			grid.add_child(_codex_card(kind, String(id)))
	var kn := CodexManager.discovered_ids("knowledge")
	if not kn.is_empty():
		v.add_child(_section("已掌握的知识（%d）" % kn.size()))
		for id in kn:
			var e2 := CodexManager.entry("knowledge", String(id))
			var row2 := HBoxContainer.new()
			var nl := _label(String(e2.get("name", id)))
			nl.custom_minimum_size = Vector2(200, 0)
			row2.add_child(nl)
			var dl := _hint("；".join(PackedStringArray(e2.get("lines", []))))
			dl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row2.add_child(dl)
			v.add_child(row2)


func _build_journal() -> void:
	title.text = "农场日记"
	_daily_report_button = _btn_wide("每日报表 · 未读 %d" % DailyReportManager.unread_count(), func(): open("daily_report"))
	body.add_child(_daily_report_button)
	var breed_button := _btn_wide("种子谱系 · %d 个品种" % BreedingManager.varieties.size(), func(): open("breeding"))
	body.add_child(breed_button)
	var animal_button := _btn_wide("畜栏 · %d 只动物" % AnimalManager.animals.size(), func(): open("animals"))
	body.add_child(animal_button)
	var soil_button := _btn_wide("土壤台账 · %s" % _soil_health_summary(), func(): open("soil"))
	body.add_child(soil_button)
	var bar := HBoxContainer.new()
	body.add_child(bar)
	var filters := [["", "全部"], ["plant", "播种"], ["harvest", "收获"], ["season", "季节"],
		["research", "研究"], ["dialogue", "对话"], ["quest", "委托"], ["pet", "宠物"], ["order", "订单"]]
	for f in filters:
		var val := String(f[0])
		var b := _btn(String(f[1]))
		b.pressed.connect(func(): journal_filter = val; _rebuild())
		if journal_filter == val:
			b.modulate = Color(1.0, 0.92, 0.7)
		bar.add_child(b)
	var v := _make_scroll()
	var flt := {} if journal_filter == "" else {"event_type": journal_filter}
	v.add_child(_section("最近的事"))
	var rows := JournalManager.timeline(flt)
	rows.reverse()
	if rows.is_empty():
		v.add_child(_hint("还没有记录。去田里播下第一颗种子吧。"))
	for i in range(mini(rows.size(), 60)):
		var e: Dictionary = rows[i]
		var row := HBoxContainer.new()
		var tl := _label(JournalManager.time_label(e), 14)
		tl.custom_minimum_size = Vector2(150, 0)
		tl.add_theme_color_override("font_color", Color("#7a6a55"))
		row.add_child(tl)
		var txt := _label(JournalManager.describe(e))
		txt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(txt)
		v.add_child(row)
	v.add_child(_section("研究进度"))
	for pid in ResearchManager.project_ids():
		var p := ResearchManager.get_project(String(pid))
		v.add_child(_hint("· %s — %s" % [String(p.get("title", pid)), _research_status_text(ResearchManager.status(String(pid)))]))
	v.add_child(_section("图鉴概览"))
	var parts: Array = []
	for kind in ["crop", "soil", "recipe", "knowledge"]:
		var pr := CodexManager.progress(kind)
		parts.append("%s %d/%d" % [CodexManager.category_name(kind), int(pr["found"]), int(pr["total"])])
	v.add_child(_hint("　".join(PackedStringArray(parts))))
	var rb := _btn_wide("查看研究", func(): open("research"))
	v.add_child(rb)



func _build_breeding() -> void:
	title.text = "种子谱系 · %d 个品种" % BreedingManager.varieties.size()
	body.add_child(_hint("每个作物可指定一个当前品种；品种的长势/产量/耐旱会直接进入下一茬的生长与收获。谱系与当前选择随存档保存。"))
	var bar := HBoxContainer.new()
	body.add_child(bar)
	var a_txt := "父本 A：%s" % _breed_name(_breed_a)
	var b_txt := "父本 B：%s" % _breed_name(_breed_b)
	bar.add_child(_hint(a_txt))
	bar.add_child(_hint("　"))
	bar.add_child(_hint(b_txt))
	var cross_btn := _btn("杂交 A×B")
	cross_btn.disabled = _breed_a == "" or _breed_b == ""
	cross_btn.pressed.connect(_on_breed_cross)
	bar.add_child(cross_btn)
	var v := _make_scroll()
	for crop_id in CropManager.order:
		var cname := String(CropManager.get_def(crop_id).get("name", crop_id))
		var active := BreedingManager.active_variety(crop_id)
		v.add_child(_section("%s · 当前「%s」" % [cname, _breed_name(active)]))
		var list: Array = BreedingManager.varieties_for_crop(crop_id)
		for i in range(mini(list.size(), 6)):
			var var_d: Dictionary = list[i]
			var vid := String(var_d.get("id", ""))
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 6)
			var mark := "●" if vid == active else "○"
			var tl := _label("%s %s" % [mark, String(var_d.get("name", vid))], 15)
			tl.custom_minimum_size = Vector2(170, 0)
			row.add_child(tl)
			var traits := _label(_breed_trait_text(vid), 14)
			traits.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			traits.add_theme_color_override("font_color", Color("#6e6252"))
			row.add_child(traits)
			if vid != active:
				var use := _btn("设为当前")
				use.pressed.connect(func(): _on_breed_active(vid))
				row.add_child(use)
			var sel_a := _btn("选A")
			sel_a.pressed.connect(func(): _breed_a = vid; _rebuild())
			row.add_child(sel_a)
			var sel_b := _btn("选B")
			sel_b.pressed.connect(func(): _breed_b = vid; _rebuild())
			row.add_child(sel_b)
			v.add_child(row)
		if list.size() > 6:
			v.add_child(_hint("…… 还有 %d 个品种" % (list.size() - 6)))
		var acts := HBoxContainer.new()
		v.add_child(acts)
		var self_btn := _btn("自交留种")
		self_btn.pressed.connect(func(): _on_breed_self(active))
		acts.add_child(self_btn)
		var nat_btn := _btn("尝试自然授粉")
		nat_btn.pressed.connect(func(): _on_breed_natural(crop_id, active))
		acts.add_child(nat_btn)
		v.add_child(_hint("当前品种：%s" % _breed_trait_text(active)))


func _breed_name(variety_id: String) -> String:
	if variety_id == "":
		return "未选"
	var v := BreedingManager.variety(variety_id)
	return String(v.get("name", variety_id)) if not v.is_empty() else variety_id


func _breed_trait_text(variety_id: String) -> String:
	var t := BreedingManager.trait_summary(variety_id)
	var parts: Array = []
	for key in [["growth", "长势"], ["yield", "产量"], ["water", "耐旱"], ["keeping", "耐储"]]:
		var pct := int(round((float(t.get(key[0], 1.0)) - 1.0) * 100.0))
		if pct != 0:
			parts.append("%s %+d%%" % [key[1], pct])
	if parts.is_empty():
		parts.append("基础性状")
	var stable := "稳定" if bool(t.get("stable", false)) else "分离"
	return "第%d代 · %s · %s" % [int(t.get("generation", 0)), stable, "，".join(PackedStringArray(parts))]


func _on_breed_active(vid: String) -> void:
	var r := BreedingManager.set_active(vid)
	if bool(r.get("ok", false)):
		GameManager.notify("当前品种已切换为「%s」" % _breed_name(vid))
	_rebuild()


func _on_breed_self(vid: String) -> void:
	var r := BreedingManager.self_pollinate(vid)
	if bool(r.get("ok", false)):
		GameManager.notify("自交留种成功：%s" % _breed_name(String((r.get("variety", {}) as Dictionary).get("id", ""))))
	else:
		GameManager.notify("留种失败：%s" % String(r.get("reason", "")))
	_rebuild()


func _on_breed_natural(crop_id: String, vid: String) -> void:
	var r := BreedingManager.natural_pollinate(crop_id, vid, false)
	if bool(r.get("ok", false)):
		GameManager.notify("自然授粉成功：%s" % _breed_name(String((r.get("variety", {}) as Dictionary).get("id", ""))))
	else:
		GameManager.notify("这次没有授粉成功，明天再试试")
	_rebuild()


func _on_breed_cross() -> void:
	var r := BreedingManager.cross(_breed_a, _breed_b)
	if bool(r.get("ok", false)):
		GameManager.notify("杂交成功：%s" % _breed_name(String((r.get("variety", {}) as Dictionary).get("id", ""))))
		_breed_a = ""
		_breed_b = ""
	else:
		GameManager.notify("杂交失败：%s" % String(r.get("reason", "")))
	_rebuild()



func _build_explore() -> void:
	title.text = "探索地图 · 已发现 %d/%d 片" % [RegionManager.discovered_regions().size(), RegionManager.order.size()]
	var v := _make_scroll()
	v.add_child(_hint("走出农场边缘就会探索新区域：南面林地 → 河岸滩地 → 东面山坡。采完的野味过几天会重新长出来。"))
	for raw in RegionManager.region_report():
		var r: Dictionary = raw
		var card := PanelContainer.new()
		card.theme_type_variation = "SlotCard"
		var cv := VBoxContainer.new()
		cv.add_theme_constant_override("separation", 3)
		card.add_child(cv)
		var head := HBoxContainer.new()
		head.add_child(_label(String(r.get("name", "")), 18))
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(spacer)
		head.add_child(_label("已探索" if bool(r.get("discovered", false)) else "未探索", 15))
		cv.add_child(head)
		cv.add_child(_hint(String(r.get("desc", ""))))
		var reqs: Array = r.get("requires", [])
		if not reqs.is_empty() and not bool(r.get("discovered", false)):
			var parts := []
			for req in reqs:
				parts.append("%s%s" % [String((req as Dictionary).get("name", "")), "✓" if bool((req as Dictionary).get("done", false)) else "（未去）"])
			cv.add_child(_hint("前置：%s" % "、".join(PackedStringArray(parts))))
		var fid := String(r.get("forage", ""))
		if fid != "":
			var fr := ForageManager.region_ready_count(fid)
			cv.add_child(_hint("采集点：%d/%d 可采" % [int(fr.get("ripe", 0)), int(fr.get("total", 0))]))
		v.add_child(card)
	v.add_child(_hint("提示：采集点走到旁边按 E；区域不切场景，地图边缘就是外面的世界。"))


## 屠宰说明按 slaughter.json 的物种表拼，以后再加物种不用改文案
func _slaughter_intro(daily_limit: int) -> String:
	return "送宰的牲畜排队进屠宰场，每 60 分钟处理一次，一天最多处理 %d 载重（%s）。肉放久会坏，早点卖或下锅。" % [
		daily_limit, _slaughter_weights()]


## 每种牲畜占几载重，从 animals.json 的 capacity_weight 取，避免两处数值打架
func _slaughter_weights() -> String:
	var out: Array = []
	for raw in SlaughterService.defs.values():
		var cfg: Dictionary = raw
		var sid := String(cfg.get("species", ""))
		out.append("%s %d" % [String(cfg.get("name", sid)),
			int(AnimalManager.get_def(sid).get("capacity_weight", 1))])
	return "、".join(out)


## 每行一个物种：出肉、副产物、人工费
func _slaughter_yield_lines() -> Array:
	var out: Array = []
	for raw in SlaughterService.defs.values():
		var cfg: Dictionary = raw
		var by: Array = []
		for raw_by in cfg.get("byproducts", []):
			var b: Dictionary = raw_by
			by.append("%s ×%d" % [InventoryManager.item_name(String(b.get("item", ""))), int(b.get("count", 1))])
		var text := "%s → %s ×%d" % [
			String(cfg.get("name", "")),
			InventoryManager.item_name(String(cfg.get("meat", ""))),
			int(cfg.get("meat_count", 0))]
		if not by.is_empty():
			text += "，另得 " + "、".join(by)
		text += "（人工 %d）" % int(cfg.get("cost", 0))
		out.append(text)
	return out


func _build_slaughter() -> void:
	var st := SlaughterService.status()
	title.text = "屠宰场 · 待宰 %d 头" % int(st.get("queue", 0))
	if int(st.get("houses", 0)) > 1:
		body.add_child(_hint("已建 %d 座屠宰场，当日额度按座数叠加：%d × %d = %d 载重。" % [
			int(st.get("houses", 0)), int(st.get("daily_limit_cp", 12)), int(st.get("houses", 0)),
			int(st.get("limit_cp", 12))]))
	body.add_child(_hint(_slaughter_intro(int(st.get("limit_cp", 12)))))
	for line in _slaughter_yield_lines():
		body.add_child(_hint(line))
	if not bool(st.get("building", false)):
		body.add_child(_hint("还没建小型屠宰场。到设施面板「加工设施」里建一座（木板 6 / 木料 10 / 石料 6）。"))
		return
	body.add_child(_hint("今日已处理 %d/%d 载重 · 累计处理 %d 头" % [
		int(st.get("processed_cp", 0)), int(st.get("limit_cp", 12)),
		int(st.get("total_processed", 0))]))
	var reason := String(st.get("reason", ""))
	if reason != "":
		body.add_child(_hint("最近一次：%s" % reason))
	var v := _make_scroll()
	v.add_child(_section("待宰队列"))
	var q := SlaughterService.queue_view()
	if q.is_empty():
		v.add_child(_hint("队列是空的。到畜栏面板点某只牲畜的「送宰」就会排进来；奶牛要点两次确认。"))
	for raw in q:
		var row: Dictionary = raw
		var line := _label("%s · %s · %d 载重 · 出 %s ×%d" % [
			String(row.get("name", "")), String(row.get("animal_name", "")),
			int(row.get("weight", 1)), InventoryManager.item_name(String(row.get("meat", ""))),
			int(row.get("meat_count", 0))], 15)
		v.add_child(line)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	v.add_child(bar)
	var run_btn := _btn("处理 1 批")
	run_btn.disabled = q.is_empty() or int(st.get("remaining_cp", 0)) <= 0
	run_btn.pressed.connect(func(): _on_slaughter_run())
	bar.add_child(run_btn)
	v.add_child(_hint("自动处理：屠宰场每 60 分钟自己跑一次，关着面板也会继续。仓库放不下或没钱付人工费时会停下等你。"))
	v.add_child(_section("仓库里的肉与副产品"))
	var meat_ids: Array = []
	for raw_cfg in SlaughterService.defs.values():
		var cfg2: Dictionary = raw_cfg
		var meat_id := String(cfg2.get("meat", ""))
		if meat_id != "" and not meat_ids.has(meat_id):
			meat_ids.append(meat_id)
		for raw_by in cfg2.get("byproducts", []):
			var by_id := String((raw_by as Dictionary).get("item", ""))
			if by_id != "" and not meat_ids.has(by_id):
				meat_ids.append(by_id)
	for iid in meat_ids:
		var n := InventoryManager.count_in("warehouse", iid)
		if n <= 0:
			continue
		var state := InventoryManager.item_state("warehouse", iid)
		var hours := InventoryManager.hours_left_in("warehouse", iid)
		v.add_child(_label("%s ×%d · %s（还剩 %.0f 小时）" % [
			InventoryManager.item_name(iid), n, _fresh_text(state), hours], 15))


func _fresh_text(state: String) -> String:
	match state:
		"fresh": return "新鲜"
		"aging": return "开始走味"
		"stale": return "不太新鲜"
		"spoiled": return "坏了"
	return state


func _on_slaughter_run() -> void:
	var inst: FacilityInstance = null
	for candidate in BuildingManager.instances:
		if candidate is FacilityInstance and candidate.definition_id == "slaughterhouse":
			inst = candidate
			break
	if inst == null:
		GameManager.notify("没有屠宰场")
		return
	var st := SlaughterService.run_once(inst)
	GameManager.notify("屠宰场：%s" % String(st.get("reason", "")))
	_rebuild()


func _build_livestock_market() -> void:
	title.text = "牲畜市场 · 运输中 %d 单" % LivestockTradeService.in_transit_orders().size()
	body.add_child(_hint("市场下单即扣款，供应商按路程送到畜舍：鸡 30 分钟、羊和猪 60 分钟、奶牛 90 分钟。在途订单会先占住畜舍和地块的位置，所以连着下单也不会把圈舍挤爆。送到时畜舍满了会原价退回；中途取消退 90%%。每天清晨补货。资金：%s。" % EconomyManager.format_money()))
	var v := _make_scroll()
	v.add_child(_section("今日供应"))
	for raw_sid in LivestockTradeService.species_order:
		var sid := String(raw_sid)
		var sp := AnimalManager.get_def(sid)
		var sup: Dictionary = LivestockTradeService.supplier_of(sid)
		var q1 := LivestockTradeService.quote(sid, 1)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var name_l := _label("%s ×%d" % [String(sp.get("name", sid)), LivestockTradeService.stock_of(sid)], 16)
		name_l.custom_minimum_size = Vector2(110, 0)
		row.add_child(name_l)
		var hs := AnimalManager.housing_status(sid)
		var state_txt := ""
		if not bool(q1.get("ok", false)):
			state_txt = " · " + _trade_short(String(q1.get("reason", "")))
		var info := _label("%s · %d 金/只 · %d 分钟 · %d/%d%s" % [
			String(sup.get("supplier", "牲畜商行")), LivestockTradeService.price_of(sid),
			LivestockTradeService.delivery_minutes_of(sid),
			int(hs.get("count", 0)), int(hs.get("capacity", 0)), state_txt], 14)
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(info)
		var b1 := _btn("买 1")
		b1.disabled = not bool(q1.get("ok", false))
		b1.tooltip_text = "" if b1.disabled == false else _trade_reason(String(q1.get("reason", "")))
		b1.pressed.connect(func(): _on_order_livestock(sid, 1))
		row.add_child(b1)
		var q3 := LivestockTradeService.quote(sid, 3)
		var b3 := _btn("买 3")
		b3.disabled = not bool(q3.get("ok", false))
		b3.tooltip_text = "" if b3.disabled == false else _trade_reason(String(q3.get("reason", "")))
		b3.pressed.connect(func(): _on_order_livestock(sid, 3))
		row.add_child(b3)
		v.add_child(row)
	v.add_child(_section("车队"))
	var fleet := LivestockTradeService.fleet_snapshot()
	var idle_n := 0
	for raw_v2 in fleet:
		var vv: Dictionary = raw_v2
		if not bool(vv.get("busy", false)):
			idle_n += 1
	var ftext := ""
	for raw_v3 in fleet:
		var v3: Dictionary = raw_v3
		ftext += "%s（%d 载重，%s）  " % [String(v3.get("name", "")), int(v3.get("capacity_cp", 0)),
			"在途 " + String(v3.get("order_id", "")) if bool(v3.get("busy", false)) else "空闲"]
	v.add_child(_hint(ftext + "空闲 %d/%d 辆。每单占一辆车，重货要用板车。" % [idle_n, fleet.size()]))
	v.add_child(_section("在途订单"))
	var pending := LivestockTradeService.in_transit_orders()
	if pending.is_empty():
		v.add_child(_hint("没有在途订单。下完单可以关面板去干活，货到会自己进畜舍并弹提示。"))
	for raw_o in pending:
		var o: Dictionary = raw_o
		var oid := String(o.get("id", ""))
		var orow := HBoxContainer.new()
		orow.add_theme_constant_override("separation", 8)
		var oname := _label("%s ×%d" % [String(AnimalManager.get_def(String(o.get("species", ""))).get("name", "")), int(o.get("count", 0))], 15)
		oname.custom_minimum_size = Vector2(96, 0)
		orow.add_child(oname)
		var oinfo := _label("%s · %s · 还剩 %d 分钟 · %d 金" % [
			String(o.get("supplier", "")), String(o.get("vehicle_name", "车")),
			LivestockTradeService.minutes_left(oid), int(o.get("cost", 0))], 14)
		oinfo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		orow.add_child(oinfo)
		var cb := _btn("取消")
		cb.pressed.connect(func(): _on_cancel_livestock(oid))
		orow.add_child(cb)
		v.add_child(orow)
	var done: Array = []
	for raw_o in LivestockTradeService.orders:
		var o2: Dictionary = raw_o
		if String(o2.get("status", "")) == LivestockTradeService.STATE_IN_TRANSIT:
			continue
		done.append(o2)
	if not done.is_empty():
		v.add_child(_section("最近订单"))
		for i in range(maxi(0, done.size() - 5), done.size()):
			var o3: Dictionary = done[i]
			var drow := HBoxContainer.new()
			drow.add_theme_constant_override("separation", 8)
			var dtext := _label("%s ×%d · %s%s" % [
				String(AnimalManager.get_def(String(o3.get("species", ""))).get("name", "")),
				int(o3.get("count", 0)),
				_trade_status_text(String(o3.get("status", ""))),
				("（退 %d 金）" % int(o3.get("refund", 0))) if int(o3.get("refund", 0)) > 0 else ""], 14)
			dtext.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			drow.add_child(dtext)
			var st3 := String(o3.get("status", ""))
			if st3 == LivestockTradeService.STATE_FAILED or st3 == LivestockTradeService.STATE_PARTIAL:
				var ord_id := String(o3.get("id", ""))
				var rb := _btn("重派")
				rb.pressed.connect(func(): _on_redispatch_livestock(ord_id))
				drow.add_child(rb)
			v.add_child(drow)


func _trade_status_text(status: String) -> String:
	match status:
		LivestockTradeService.STATE_DELIVERED: return "已送到"
		LivestockTradeService.STATE_PARTIAL: return "部分送到，差额已退"
		LivestockTradeService.STATE_FAILED: return "没送到，已退款"
		LivestockTradeService.STATE_CANCELLED: return "已取消"
	return status


func _trade_short(code: String) -> String:
	match code:
		"stock_short": return "今日卖完"
		"housing_missing": return "未建畜舍"
		"housing_full": return "住满"
		"parcel_full": return "地块满"
		"land_not_owned": return "地块未买"
		"no_money": return "钱不够"
		"no_vehicle": return "车队忙"
		"vehicle_too_small": return "车太小"
	return _trade_reason(code)


func _trade_reason(code: String) -> String:
	match code:
		"stock_short": return "今日供应商的份额卖完了，明天清晨补货"
		"no_supplier": return "这家不供这个品种"
		"no_vehicle": return "车队都在跑，等一趟回来或先取消一单"
		"vehicle_too_small": return "这单太重，现有车拉不动；拆成两单或换板车"
		"not_redispatchable": return "这单不在可重派状态"
		"unknown_species": return "没有这个品种"
		"closed": return "牲畜市场未营业（08:00–18:00，周六休市）"
	return _animal_reason(code)


func _on_order_livestock(sid: String, count: int) -> void:
	var r := LivestockTradeService.order(sid, count)
	if not bool(r.get("ok", false)):
		GameManager.notify("下不了单：%s" % _trade_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_redispatch_livestock(order_id: String) -> void:
	var r := LivestockTradeService.redispatch(order_id)
	if not bool(r.get("ok", false)):
		GameManager.notify("重派失败：%s" % _trade_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_cancel_livestock(order_id: String) -> void:
	var r := LivestockTradeService.cancel(order_id)
	if not bool(r.get("ok", false)):
		GameManager.notify("取消失败：%s" % String(r.get("reason", "")))
	_rebuild()


func _build_animals() -> void:
	title.text = "畜栏 · %d/%d 只" % [AnimalManager.animals.size(), AnimalManager.max_animals]
	body.add_child(_hint("每天喂一次、饮一次水，次日收取蛋/奶，羊每三天剪毛。缺水、太脏或饿一天都会掉精神；精神低于 30 停产。购买、饲料与饮水都从家庭资金直接结算。羊和猪可以「送宰」，肉与皮骨进仓库。"))
	var shears_max := ToolStateService.max_durability(AnimalManager.SHEARS_TOOL)
	if shears_max > 0:
		var shears_left := ToolStateService.durability(AnimalManager.SHEARS_TOOL)
		var shears_txt := "羊毛剪：耐久 %d / %d（每剪一只磨 1 点，坏了在工坊或农场修建处补）" % [shears_left, shears_max]
		var shears_hint := _hint(shears_txt)
		if shears_left <= 0:
			shears_hint.add_theme_color_override("font_color", Color("#b2503f"))
		body.add_child(shears_hint)
	var top_bar := HBoxContainer.new()
	top_bar.add_theme_constant_override("separation", 8)
	body.add_child(top_bar)
	var sl_btn := _btn("屠宰场 · 待宰 %d" % SlaughterService.queue.size())
	sl_btn.pressed.connect(func(): open("slaughter"))
	top_bar.add_child(sl_btn)
	var housed := AnimalManager.housing_status("chicken")
	var barn := AnimalManager.housing_status("cow")
	var sheep := AnimalManager.housing_status("sheep")
	var pig := AnimalManager.housing_status("pig")
	body.add_child(_hint("鸡舍：%s（%d/%d） · 牛棚：%s（%d/%d）" % [
			"已建好" if bool(housed.get("built", false)) else "未建",
			int(housed.get("count", 0)), int(housed.get("capacity", 4)),
			"已建好" if bool(barn.get("built", false)) else "未建",
			int(barn.get("count", 0)), int(barn.get("capacity", 2))]))
	body.add_child(_hint("羊舍：%s（%d/%d） · 猪圈：%s（%d/%d）" % [
			"已建好" if bool(sheep.get("built", false)) else "未建（先买东岸 A 地，再建羊舍）",
			int(sheep.get("count", 0)), int(sheep.get("capacity", 4)),
			"已建好" if bool(pig.get("built", false)) else "未建",
			int(pig.get("count", 0)), int(pig.get("capacity", 3))]))
	body.add_child(_hint("谷物饲料：%d 份（每份 %d 金） · 混合饲料：%d 份 · 骨粉强化饲料：%d 份 · 小麦：%d 份" % [
		InventoryManager.get_count("feed_grain"), AnimalManager.feed_price,
		InventoryManager.get_count("feed_mix"), InventoryManager.get_count("feed_bone"),
		InventoryManager.get_count("crop_wheat")]))
	body.add_child(_hint("喂食自动挑最好的：骨粉强化饲料（精神 +8）→ 混合饲料（+4）→ 谷物/作物。加工饲料在磨坊和皮骨作坊做。"))
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	body.add_child(bar)
	var buy_feed := _btn("买 1 份饲料")
	buy_feed.pressed.connect(func(): _on_buy_feed(1))
	bar.add_child(buy_feed)
	var buy_feed5 := _btn("买 5 份")
	buy_feed5.pressed.connect(func(): _on_buy_feed(5))
	bar.add_child(buy_feed5)
	var v := _make_scroll()
	v.add_child(_section("购买动物 · 牲畜市场送货上门"))
	v.add_child(_btn_wide("打开牲畜市场（下单 → 在途 → 到货）", func(): open("livestock_market")))
	# 手机竖窄屏下 4 个购买按钮挤一行会把价格压成半截字，这里改成自动换行流式布局
	var shop := HFlowContainer.new()
	shop.add_theme_constant_override("h_separation", 8)
	shop.add_theme_constant_override("v_separation", 8)
	v.add_child(shop)
	for sid in AnimalManager.order:
		var sp := AnimalManager.get_def(String(sid))
		var h := AnimalManager.housing_status(String(sid))
		var b := _btn("买%s %d 金" % [String(sp.get("name", sid)), int(sp.get("buy_price", 0))])
		b.custom_minimum_size = Vector2(158, 42)
		b.disabled = not bool(h.get("built", false)) or bool(h.get("full", false))
		b.tooltip_text = "" if bool(h.get("built", false)) else "先搭%s" % String(h.get("building_name", "畜舍"))
		b.pressed.connect(func(): _on_buy_animal(String(sid)))
		shop.add_child(b)
	# 手机没有 hover，tooltip 看不到；把"为什么灰"直接写出来
	var any_missing := false
	for sid in AnimalManager.order:
		var hs := AnimalManager.housing_status(String(sid))
		if not bool(hs.get("built", false)):
			any_missing = true
	if any_missing:
		v.add_child(_hint("灰掉的按钮是对应畜舍还没建：鸡舍在「扩建」面板里搭，牛棚要先买下东岸的地。"))
	v.add_child(_section("畜群 · 分群 / 合并 / 配种"))
	var group_rows: Array = AnimalManager.groups_snapshot()
	if group_rows.is_empty():
		v.add_child(_hint("还没有畜群。买下第一只动物后会自动建群。"))
	for raw_g in group_rows:
		var g: Dictionary = raw_g
		var gid := String(g.get("id", ""))
		var grow := HBoxContainer.new()
		grow.add_theme_constant_override("separation", 6)
		var gname := _label("%s · %d 只" % [String(g.get("name", "畜群")), int(g.get("count", 0))], 15)
		gname.custom_minimum_size = Vector2(150, 0)
		grow.add_child(gname)
		var g_shearable := bool(AnimalManager.get_def(String(g.get("species", ""))).get("shearable", false))
		var ginfo := _label("精神 %d · 水 %d · 清洁 %d · 厩肥 %d · %s %d · %s%s" % [
			int(g.get("happiness", 0)), int(g.get("water", 100)), int(g.get("cleanliness", 0)),
			int(g.get("manure", 0)), "羊毛" if g_shearable else "待收", int(g.get("pending", 0)),
			_group_parcel_name(String(g.get("parcel_id", ""))),
			" · 孕期 %d 天" % int(g.get("due_in", 0)) if bool(g.get("pregnant", false)) else ""], 14)
		ginfo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ginfo.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		ginfo.add_theme_color_override("font_color", Color("#6e6252"))
		grow.add_child(ginfo)
		var feed_all := _btn("全喂")
		feed_all.pressed.connect(func(): _on_feed_group(gid))
		grow.add_child(feed_all)
		var group_shearable := bool(AnimalManager.get_def(String(g.get("species", ""))).get("shearable", false))
		var collect_all := _btn("全剪" if group_shearable else "全收")
		collect_all.tooltip_text = "给群里毛长齐的羊剪毛；精神 85 以上多剪一把" if group_shearable else "收取这群的蛋/奶"
		collect_all.pressed.connect(func(): _on_collect_group(gid))
		grow.add_child(collect_all)
		var breed := _btn("配种")
		var bg: Dictionary = g.get("breeding", {})
		breed.disabled = not bool(bg.get("ok", false))
		if bool(g.get("pregnant", false)):
			breed.text = "孕期 %d 天" % int(g.get("due_in", 0))
			breed.disabled = true
		breed.tooltip_text = _animal_reason(String(bg.get("reason", ""))) if not bool(bg.get("ok", false)) else "消耗饲料后配种"
		breed.pressed.connect(func(): _on_breed_group(gid))
		grow.add_child(breed)
		var split := _btn("分群")
		split.disabled = int(g.get("count", 0)) < 2 or bool(g.get("pregnant", false))
		split.pressed.connect(func(): _on_split_group(gid))
		grow.add_child(split)
		var merge := _btn("合并")
		merge.disabled = bool(g.get("pregnant", false)) or AnimalManager.merge_candidate(gid) == ""
		merge.tooltip_text = "找同地块同物种的另一群合并" if not merge.disabled else "没有可合并的同地块同物种畜群"
		merge.pressed.connect(func(): _on_merge_group(gid))
		grow.add_child(merge)
		var purpose := _btn("用途：%s" % _group_purpose_name(String(g.get("purpose", "mixed"))))
		purpose.pressed.connect(func(): _on_cycle_group_purpose(gid))
		grow.add_child(purpose)
		v.add_child(grow)
		var care := HBoxContainer.new()
		care.add_theme_constant_override("separation", 6)
		var watered := int(g.get("watered_today", 0))
		var unwatered := maxi(int(g.get("count", 0)) - watered, 0)
		var drink := _btn("饮水 %d 金" % (unwatered * AnimalManager.water_price))
		drink.disabled = unwatered <= 0
		if unwatered <= 0:
			drink.text = "今日已饮水"
		drink.tooltip_text = "每只 %d 金；水质恢复 100" % AnimalManager.water_price
		drink.pressed.connect(func(): _on_drink_group(gid))
		care.add_child(drink)
		var clean := _btn("清粪 %d" % int(g.get("manure", 0)))
		clean.tooltip_text = "把厩肥收进仓库，并把清洁度恢复到 100"
		clean.pressed.connect(func(): _on_clean_group(gid))
		care.add_child(clean)
		var compost := _btn("沤肥 3→1")
		compost.disabled = InventoryManager.count_in("warehouse", "manure") < AnimalManager.compost_manure_cost
		compost.tooltip_text = "消耗 3 份厩肥，沤 1 袋堆肥（仓库现有 %d 份厩肥）" % InventoryManager.count_in("warehouse", "manure")
		compost.pressed.connect(func(): _on_make_compost)
		care.add_child(compost)
		var care_hint := _label("饮水恢复水值；清粪把厩肥收进仓库；3 份厩肥沤 1 袋堆肥。", 13)
		care_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		care_hint.add_theme_color_override("font_color", Color("#8a7c66"))
		care.add_child(care_hint)
		v.add_child(care)
		if bool(g.get("pregnant", false)):
			v.add_child(_hint("　配种成功，%d 天后产仔；孕期可正常喂食，不参与分群/合并。" % int(g.get("due_in", 0))))
	v.add_child(_section("逐只查看 / 操作"))
	# 验收截图：--cow-confirm 先把第一头奶牛置为"待确认"状态，看清两步送宰
	if _slaughter_confirm_id == "" and OS.get_cmdline_user_args().has("--cow-confirm"):
		for raw_c in AnimalManager.animals:
			if String((raw_c as Dictionary).get("species", "")) == "cow":
				_slaughter_confirm_id = String((raw_c as Dictionary).get("id", ""))
				break
	if AnimalManager.animals.is_empty():
		v.add_child(_hint("畜栏还是空的。先买一只母鸡或奶牛。"))
	for raw in AnimalManager.animals:
		var a: Dictionary = raw
		var sp := AnimalManager.get_def(String(a.get("species", "")))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var nm := _label("%s" % String(a.get("name", a.get("id", ""))), 15)
		nm.custom_minimum_size = Vector2(110, 0)
		row.add_child(nm)
		var a_shearable := bool(sp.get("shearable", false))
		var info := _label("精神 %d · %s · %s %d" % [
			int(a.get("happiness", 0)), AnimalManager.status_text(String(a.get("id", ""))),
			"羊毛" if a_shearable else "待收", int(a.get("pending", 0))], 14)
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.add_theme_color_override("font_color", Color("#6e6252"))
		row.add_child(info)
		var feed_btn := _btn("喂食")
		feed_btn.pressed.connect(func(): _on_feed_animal(String(a.get("id", ""))))
		row.add_child(feed_btn)
		var one_shearable := bool(sp.get("shearable", false))
		var collect_btn := _btn("剪毛" if one_shearable else "收取")
		collect_btn.tooltip_text = "剪下羊毛；毛没长齐时长不出" if one_shearable else "收取这只的产物"
		if one_shearable:
			var sc := ToolStateService.can_use(AnimalManager.SHEARS_TOOL)
			if not bool(sc.get("ok", false)):
				collect_btn.disabled = true
				collect_btn.tooltip_text = String(sc.get("text", "羊毛剪不可用"))
		collect_btn.pressed.connect(func(): _on_collect_animal(String(a.get("id", ""))))
		row.add_child(collect_btn)
		var sell_btn := _btn("出售")
		sell_btn.pressed.connect(func(): _on_sell_animal(String(a.get("id", ""))))
		row.add_child(sell_btn)
		if SlaughterService.can_slaughter(String(a.get("species", ""))):
			var sid2 := String(a.get("species", ""))
			var aid2 := String(a.get("id", ""))
			var is_cow := sid2 == "cow"
			var armed := is_cow and _slaughter_confirm_id == aid2
			var sp_btn := _btn("确认宰杀" if armed else ("宰奶牛" if is_cow else "送宰"))
			sp_btn.tooltip_text = "宰了这头就不再有每日牛奶" if is_cow else "送进屠宰场待宰队列"
			sp_btn.pressed.connect(func(): _on_slaughter_animal(aid2, sid2))
			row.add_child(sp_btn)
		v.add_child(row)
		v.add_child(_hint("　%s" % String(sp.get("bio", ""))))
	v.add_child(_hint("提示：动物在每天清晨结算产出；前一天喂过、饮过，且清洁不低于 30 才会产。"))


func _on_slaughter_animal(animal_id: String, species: String = "") -> void:
	# 奶牛每次能挤奶，宰之前按两次，避免手滑把奶源送走
	if species == "cow" and _slaughter_confirm_id != animal_id:
		_slaughter_confirm_id = animal_id
		GameManager.notify("宰掉这头奶牛就没有每日牛奶了；要宰就再点一次「确认宰杀」")
		_rebuild()
		return
	_slaughter_confirm_id = ""
	var r := SlaughterService.enqueue(animal_id)
	if not bool(r.get("ok", false)):
		var why := String(r.get("reason", ""))
		var text_map := {
			"no_slaughterhouse": "还没建屠宰场，先到设施面板建一座",
			"queue_full": "待宰队列满了，等它消化一批",
			"pending_uncollected": "这只还有产物没收，先收干净",
			"species_unsupported": "这个物种不进屠宰线",
		}
		var text := String(text_map.get(why, _animal_reason(why)))
		GameManager.notify("送不了宰：%s" % text)
	_rebuild()


func _on_buy_animal(sid: String) -> void:
	var gate := AnimalManager.can_buy(sid)
	if not bool(gate.get("ok", false)):
		GameManager.notify("买不了：%s" % _animal_reason(String(gate.get("reason", ""))))
		_rebuild()
		return
	var r := AnimalManager.buy(sid)
	if bool(r.get("ok", false)):
		GameManager.notify("买下了 %s" % String((r.get("animal", {}) as Dictionary).get("name", sid)))
	else:
		GameManager.notify("买不了：%s" % _animal_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_buy_feed(n: int) -> void:
	var r := AnimalManager.buy_feed(n)
	if bool(r.get("ok", false)):
		GameManager.notify("买到 %d 份饲料" % n)
	else:
		GameManager.notify("买不了：%s" % _animal_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_feed_group(gid: String) -> void:
	var r := AnimalManager.feed_group(gid)
	if bool(r.get("ok", false)):
		GameManager.notify("喂了 %d 只，%d 只没喂上" % [int(r.get("fed", 0)), int(r.get("failed", 0))])
	else:
		GameManager.notify("喂不了：%s" % _animal_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_drink_group(gid: String) -> void:
	var r := AnimalManager.drink_group(gid)
	if bool(r.get("ok", false)):
		GameManager.notify("饮了 %d 只，花 %d 金" % [int(r.get("watered", 0)), int(r.get("cost", 0))])
	else:
		GameManager.notify("饮不了：%s" % _animal_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_clean_group(gid: String) -> void:
	var r := AnimalManager.clean_group(gid)
	if bool(r.get("ok", false)):
		var n := int(r.get("manure", 0))
		GameManager.notify("清出 %d 份厩肥，已放进仓库" % n if n > 0 else "畜舍打扫干净")
	else:
		GameManager.notify("清不了：%s" % _animal_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_make_compost() -> void:
	var r := AnimalManager.make_compost(1)
	if bool(r.get("ok", false)):
		GameManager.notify("沤好 1 袋堆肥")
	else:
		GameManager.notify("沤不了：%s" % _animal_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_collect_group(gid: String) -> void:
	var r := AnimalManager.collect_group(gid)
	if bool(r.get("ok", false)):
		var got := int(r.get("amount", 0))
		var extra := int(r.get("bonus", 0))
		var fine := int(r.get("fine", 0))
		var msg := "收到 %s ×%d" % [InventoryManager.item_name(String(r.get("item", ""))), got]
		if extra > 0:
			msg = "剪下 %s ×%d（精神好，多剪了 %d 把）" % [InventoryManager.item_name(String(r.get("item", ""))), got, extra]
		if fine > 0:
			msg += "，另有细羊毛 ×%d" % fine
		GameManager.notify(msg)
	else:
		GameManager.notify("收不了：%s" % _animal_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_breed_group(gid: String) -> void:
	var r := AnimalManager.breed(gid)
	if bool(r.get("ok", false)):
		GameManager.notify("配种成功，%d 天后产仔" % int(r.get("due_day", 0) - TimeManager.day_index))
	else:
		GameManager.notify("配不了：%s" % _animal_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_split_group(gid: String) -> void:
	var g := AnimalManager.animal_group(gid)
	var count := int(g.get("animal_ids", []).size())
	var keep := int(ceil(float(count) / 2.0))
	var r := AnimalManager.split_group(gid, keep)
	if bool(r.get("ok", false)):
		GameManager.notify("分成 %d + %d 只" % [keep, int(r.get("moved", 0))])
	else:
		GameManager.notify("分不了：%s" % _animal_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_merge_group(gid: String) -> void:
	var other := AnimalManager.merge_candidate(gid)
	if other == "":
		GameManager.notify("没有可合并的同地块同物种畜群")
		return
	var r := AnimalManager.merge_groups(gid, other)
	if bool(r.get("ok", false)):
		GameManager.notify("已合并畜群")
	else:
		GameManager.notify("合不了：%s" % _animal_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_cycle_group_purpose(gid: String) -> void:
	var g := AnimalManager.animal_group(gid)
	var next: String = {"mixed": "wool", "wool": "meat", "meat": "breeding", "breeding": "mixed"}.get(
		String(g.get("purpose", "mixed")), "mixed")
	var r := AnimalManager.set_group_purpose(gid, String(next))
	GameManager.notify("畜群用途：%s" % _group_purpose_name(String(r.get("purpose", next))))
	_rebuild()


func _group_purpose_name(purpose: String) -> String:
	match purpose:
		"wool": return "剪毛"
		"meat": return "育肥"
		"breeding": return "留种"
		_: return "混合"


func _group_parcel_name(parcel_id: String) -> String:
	if parcel_id == "":
		return "未分地块"
	var p := LandService.parcel(parcel_id)
	return String(p.get("name", parcel_id))


func _on_feed_animal(aid: String) -> void:
	var r := AnimalManager.feed(aid)
	if bool(r.get("ok", false)):
		GameManager.notify("喂食完成")
	else:
		GameManager.notify("喂不了：%s" % _animal_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_collect_animal(aid: String) -> void:
	var r := AnimalManager.collect(aid)
	if bool(r.get("ok", false)):
		var item := InventoryManager.item_name(String(r.get("item", "")))
		var msg2 := "收到 %s ×%d" % [item, int(r.get("amount", 0))]
		if int(r.get("bonus", 0)) > 0:
			msg2 = "剪下 %s ×%d（精神好，多剪了 %d 把）" % [item, int(r.get("amount", 0)), int(r.get("bonus", 0))]
		if int(r.get("fine", 0)) > 0:
			msg2 += "，另有细羊毛 ×%d" % int(r.get("fine", 0))
		GameManager.notify(msg2)
	else:
		GameManager.notify("收不了：%s" % _animal_reason(String(r.get("reason", ""))))
	_rebuild()


func _on_sell_animal(aid: String) -> void:
	var r := AnimalManager.sell(aid)
	if bool(r.get("ok", false)):
		GameManager.notify("卖出，得到 %d 金" % int(r.get("price", 0)))
	else:
		GameManager.notify("卖不了：%s" % _animal_reason(String(r.get("reason", ""))))
	_rebuild()


func _animal_reason(code: String) -> String:
	match code:
		"no_money": return "钱不够"
		"pen_full": return "畜栏总上限满了（最多 %d 只）" % AnimalManager.max_animals
		"parcel_full": return "这块牧场的总容量满了"
		"land_not_owned": return "这块地还不是你的，先去土地面板买下"
		"housing_missing": return "还没建对应畜舍；鸡舍/牛棚去扩建面板，羊舍要先买东岸 A 再建"
		"housing_full": return "这间畜舍住满了，先卖一只或再盖一间"
		"already_watered": return "今天已经饮过水了"
		"manure_short": return "仓库里的厩肥不够，先清一次粪"
		"warehouse_full": return "仓库放不下了"
		"feed_short": return "饲料不够"
		"already_fed": return "今天已经喂过了"
		"nothing_to_collect": return "现在没有可收的"
		"nothing_to_shear": return "毛还没长齐，过两天再来剪"
		"need_shears": return "羊毛剪坏了，去工坊或农场修建处修一下"
		"not_shearable": return "这只动物不产毛"
		"bag_full": return "背包放不下"
		"pending_uncollected": return "还有产物没收取"
		"unknown_animal": return "找不到这只动物"
		"unknown_group": return "找不到这个畜群"
		"group_too_small": return "至少要有 2 只才能分群"
		"group_pregnant": return "孕期不能分群或合并"
		"species_mismatch": return "不同物种不能合并"
		"parcel_mismatch": return "不同地块不能直接合并"
		"target_housing_missing": return "目标地块还没建对应畜舍"
		"target_housing_full": return "目标畜舍住满了"
		"target_parcel_full": return "目标牧场总容量满了"
		"same_parcel": return "已经在这个地块了"
		"breeding_disabled": return "这个物种暂未开放配种"
		"already_pregnant": return "这个畜群已经在孕期"
		"need_two_animals": return "至少要有 2 只动物才能配种"
		"need_two_adults": return "需要 2 只成年动物"
		"cooldown": return "刚产过仔，还在恢复期"
		"breeding_feed_short": return "配种饲料不足"
		"housing_full": return "这间畜舍住满了，先卖一只或再盖一间"
		"already_watered": return "今天已经饮过水了"
		"manure_short": return "仓库里的厩肥不够，先清一次粪"
		"warehouse_full": return "仓库放不下了"
		_: return code


func _build_daily_report() -> void:
	dim.visible = false
	frame.visible = false
	if _daily_report_view == null:
		_daily_report_view = DAILY_REPORT_PANEL_SCRIPT.new()
		_daily_report_view.name = "DailyReportView"
		add_child(_daily_report_view)
		_daily_report_view.close_requested.connect(_on_daily_report_close_requested)
		_daily_report_view.report_selected.connect(_on_daily_report_selected)
	_daily_report_view.visible = true
	_daily_report_view.set_reports(DailyReportManager.get_history(), DailyReportManager.current_orders())
	_daily_report_view.set_processing_status(DailyReportManager.processing_status())
	_daily_report_view.open()


func _on_daily_report_close_requested() -> void:
	close()


func _on_daily_report_selected(day_index: int) -> void:
	DailyReportManager.mark_read(day_index)
	if _daily_report_view != null:
		_daily_report_view.set_reports(DailyReportManager.get_history(), DailyReportManager.current_orders())


func _build_research() -> void:
	title.text = "研究 · 知识台"
	var v := _make_scroll()
	v.add_child(_hint("研究只认已经发生过的事：图鉴里的发现、亲手收获的作物、日记里的事件。样本提交走库存事务，条件不足不会扣除。"))
	for pid in ResearchManager.project_ids():
		var id := String(pid)
		var p := ResearchManager.get_project(id)
		var st := ResearchManager.status(id)
		v.add_child(_section("%s（%s）" % [String(p.get("title", id)), _research_status_text(st)]))
		if st == "done":
			v.add_child(_hint("已完成，奖励已发放。"))
		else:
			var chk := ResearchManager.check(id)
			var miss: Array = chk.get("missing", [])
			if miss.is_empty():
				v.add_child(_hint("条件已满足，可以开工。"))
			else:
				v.add_child(_hint("还差：" + "；".join(PackedStringArray(miss))))
			var cost: Array = p.get("cost_items", [])
			if not cost.is_empty():
				var cs: Array = []
				for c in cost:
					cs.append("%s ×%d" % [InventoryManager.item_name(String(c.get("item", ""))), int(c.get("count", 1))])
				v.add_child(_label("需要提交样本：%s" % "、".join(PackedStringArray(cs)), 15))
			var b := _btn_wide("开始研究", func(): _on_start_research(id))
			b.disabled = not bool(chk.get("ok", false))
			v.add_child(b)
	var back := _btn_wide("回到图鉴", func(): open("codex"))
	v.add_child(back)


func _on_start_research(id: String) -> void:
	var r := ResearchManager.start(id)
	GameManager.notify(String(r.get("message", "")))
	_rebuild()


func _research_status_text(st: String) -> String:
	match st:
		"done":
			return "已完成"
		"available":
			return "可研究"
	return "未解锁（需前置研究）"


## D9：宠物面板：名字 / 状态 / 最近互动 + 抚摸 / 喂食 / 玩耍 / 休息
func _build_pet() -> void:
	var pid := pet_id
	if pid == "":
		var all: Array = PetManager.pet_ids()
		if not all.is_empty():
			pid = String(all[0])
	if pid == "" or not PetManager.has_pet(pid):
		title.text = "宠物"
		body.add_child(_label("这里还没有宠物。"))
		return
	var view := PetManager.view(pid)
	title.text = "%s · %s" % [String(view.get("name", "宠物")), String(view.get("species_name", ""))]
	var head := VBoxContainer.new()
	head.add_theme_constant_override("separation", 4)
	body.add_child(head)
	head.add_child(_label("在%s · %s · %s" % [
		String(view.get("room_name", "")), String(view.get("behavior_text", "")), String(view.get("hunger_text", ""))], 15))
	head.add_child(_label("亲密度 %d（%s）· 今天还能陪它 %d 次" % [
		int(view.get("affection", 0)), String(view.get("stage", "陌生")), int(view.get("care_left", 0))], 15))
	head.add_child(_hint("最近：%s。%s" % [String(view.get("last_interaction", "")), String(view.get("bio", ""))]))

	var v := _make_scroll()
	v.add_child(_section("能做的事"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	v.add_child(row)
	var b1 := _btn("抚摸")
	b1.pressed.connect(func(): _pet_act(PetManager.handle(pid)))
	row.add_child(b1)

	var foods: Array = view.get("foods", [])
	var feedable: Dictionary = {}
	for f in foods:
		var fc: Dictionary = f
		if int(fc.get("count", 0)) > 0:
			feedable = fc
			break
	var b2 := _btn("喂食" + ("" if feedable.is_empty() else "（%s ×%d）" % [
		String(feedable.get("name", "")), int(feedable.get("count", 0))]))
	b2.disabled = feedable.is_empty()
	b2.pressed.connect(func(): _pet_act(PetManager.feed(pid, String(feedable.get("item", "")))))
	row.add_child(b2)

	var b3 := _btn("玩耍")
	b3.pressed.connect(func(): _pet_act(PetManager.play(pid)))
	row.add_child(b3)

	var b4 := _btn("让它休息")
	b4.pressed.connect(func(): _pet_act(PetManager.set_rest(pid, true)))
	row.add_child(b4)

	var b5 := _btn("叫起来")
	b5.pressed.connect(func(): _pet_act(PetManager.set_rest(pid, false)))
	row.add_child(b5)

	v.add_child(_section("它能吃的"))
	if foods.is_empty():
		v.add_child(_hint("这只还没有登记可吃的食物。"))
	for f in foods:
		var fc2: Dictionary = f
		v.add_child(_hint("· %s（背包 %d）" % [String(fc2.get("name", "")), int(fc2.get("count", 0))]))
	v.add_child(_hint("喂食会先扣背包，扣不到就不算喂过；它们只吃登记过的宠物食物，不拿作物凑。首期不做饥饿死亡，长时间不互动也不会失去它。"))


func _pet_act(r: Dictionary) -> void:
	GameManager.notify(String(r.get("message", "")))
	_rebuild()


func _build_kitchen() -> void:
	var fac := KitchenManager.facility
	if not KitchenManager.is_built(fac):
		fac = "counter"
		KitchenManager.set_facility(fac)
	var fname := KitchenManager.facility_name(fac)
	title.text = "厨房 · %s" % fname
	if KitchenManager.is_borrowed(fac):
		body.add_child(_hint("这口%s是面包房砌在墙里的，不用你自己扩建；出了这扇门就还回去，家里的厨房还是你装成什么样就是什么样。" % fname))

	# ---- 设备切换：四台设备都在同一间厨房里，站进来就能挨个用
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	body.add_child(bar)
	for raw in KitchenManager.built_facilities():
		var fd: Dictionary = raw
		var fid := String(fd.get("id", ""))
		var b := _btn(KitchenManager.facility_name(fid))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if fid == fac:
			b.add_theme_color_override("font_color", Color("#7a4a12"))
		b.pressed.connect(func() -> void:
			KitchenManager.switch_facility(fid)
			_rebuild())
		bar.add_child(b)
	var locked: Array = []
	for raw in KitchenManager.facilities:
		var fd2: Dictionary = raw
		if not KitchenManager.is_built(String(fd2.get("id", ""))):
			locked.append(KitchenManager.facility_name(String(fd2.get("id", ""))))
	if not locked.is_empty():
		body.add_child(_hint("还没装：%s —— 把厨房扩建完才装得上" % "、".join(PackedStringArray(locked))))

	# ---- 燃料：明火设备要烧柴，先让玩家看到还剩多少
	if KitchenManager.needs_fuel(fac):
		var fi := KitchenManager.fuel_item(fac)
		var have := KitchenManager.fuel_stock(fac)
		var parts: Array = []
		for cid in ["bag", "warehouse", "house_storage"]:
			var n := InventoryManager.count_in(cid, fi)
			if n > 0:
				var c = InventoryManager.get_container(cid)
				parts.append("%s %d" % [String(c.display_name) if c != null else cid, n])
		var fuel_line := "柴火 %d 根%s" % [have, "" if parts.is_empty() else "（%s）" % "、".join(PackedStringArray(parts))]
		if have <= 0:
			fuel_line += " · 没柴烧，先去砍点枯枝或买一捆"
		body.add_child(_hint(fuel_line))

	# ---- 顶栏：份数 + 本设备工位状态
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 10)
	body.add_child(top)
	top.add_child(_label("份数"))
	var opt := OptionButton.new()
	opt.focus_mode = Control.FOCUS_NONE
	for i in KitchenManager.MAX_BATCH:
		opt.add_item("%d 份" % (i + 1), i + 1)
	opt.selected = clampi(kitchen_batch - 1, 0, KitchenManager.MAX_BATCH - 1)
	opt.item_selected.connect(func(idx: int) -> void:
		kitchen_batch = idx + 1
		_rebuild())
	top.add_child(opt)
	var status := _label("")
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var busy := KitchenManager.busy_count(fac)
	var cap := KitchenManager.slots_of(fac)
	var slot_text := "%d/%d 工位" % [busy, cap]
	if busy == 0:
		status.text = "%s · 这台空着" % slot_text
		status.add_theme_color_override("font_color", Color("#7a6a55"))
	else:
		status.text = "%s · 正在烧" % slot_text
		status.add_theme_color_override("font_color", Color("#8a5a1e"))
	top.add_child(status)

	# ---- 本设备取货口：成品先落在这里，玩家主动领取
	var outn := KitchenManager.out_count(fac)
	var out_row := HBoxContainer.new()
	out_row.add_theme_constant_override("separation", 10)
	var out_lbl := _label("%s取货口：%s" % [fname, "空着" if outn <= 0 else "有 %d 份成品" % outn], 16)
	out_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	out_row.add_child(out_lbl)
	if outn > 0:
		var cb := _btn("全部收取")
		cb.pressed.connect(func() -> void:
			KitchenManager.collect_from(fac)
			_rebuild())
		out_row.add_child(cb)
	body.add_child(out_row)

	# ---- 本设备正在烧的活：可以倒掉，但退不回材料
	var q := KitchenManager.queue_of(fac)
	if not q.is_empty():
		body.add_child(_section("%s上的活" % fname))
		for raw in q:
			var t: Dictionary = raw
			var rd := KitchenManager.get_recipe(String(t.get("recipe_id", "")))
			var rowl := HBoxContainer.new()
			rowl.add_theme_constant_override("separation", 8)
			var nm := _label("%s x%d" % [String(rd.get("name", "")), int(t.get("batches", 1))], 16)
			nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			rowl.add_child(nm)
			rowl.add_child(_label("还剩 %d 分" % int(t.get("minutes_left", 0)), 14))
			var ab := _btn("倒掉")
			ab.pressed.connect(func() -> void:
				KitchenManager.abandon(String(t.get("recipe_id", "")), fac)
				_rebuild())
			rowl.add_child(ab)
			body.add_child(rowl)

	# ---- 其它设备简报：同一间厨房里，点上面的设备名就能切过去动手
	var bits: Array = []
	for raw in KitchenManager.built_facilities():
		var fid := String((raw as Dictionary).get("id", ""))
		if fid == fac:
			continue
		var ob := KitchenManager.busy_count(fid)
		var oc := KitchenManager.out_count(fid)
		if ob <= 0 and oc <= 0:
			continue
		var seg := "%s：" % KitchenManager.facility_name(fid)
		if ob > 0:
			seg += "%d 道在烧" % ob
		if oc > 0:
			seg += (" · " if ob > 0 else "") + "取货口 %d 份" % oc
		bits.append(seg)
	if not bits.is_empty():
		body.add_child(_hint("别的设备上：" + "　".join(PackedStringArray(bits))))

	# ---- 取货口与背包都满时的台面暂存
	if KitchenManager.pending_count() > 0:
		var pb := _btn("收取台面暂存 x%d" % KitchenManager.pending_count())
		pb.pressed.connect(func() -> void:
			KitchenManager.collect_pending()
			_rebuild())
		body.add_child(pb)

	if KitchenManager.slots_of("stove") < 2:
		body.add_child(_hint("厨房扩展能多砌一个灶台，两样菜同时上灶（在「扩建与工坊」里接单）。"))

	var v := _make_scroll()
	v.add_child(_section("这里能做的菜"))
	var list := KitchenManager.recipes_at(fac)
	if list.is_empty():
		v.add_child(_hint("这个设施做不了菜。"))
	for d in list:
		v.add_child(_recipe_row(d))
	v.add_child(_section("背包里的料理"))
	var foods := 0
	for e in InventoryManager.list_bag():
		if String(e["def"].get("type", "")) != "food":
			continue
		foods += 1
		v.add_child(_food_row(String(e["id"]), int(e["count"])))
	if foods == 0:
		v.add_child(_hint("还没有做好的料理。"))
	v.add_child(_hint("能做什么由设施决定：料理台不动火，炉灶煎炒，烤炉烤制，汤锅慢熬。明火设备每开一锅都要烧柴，柴放在背包、仓库或屋里柜子里都算数。一次最多 5 份，份数与耗时同比例增加。做好的菜先进这台设备的取货口，点「全部收取」才进背包；把在烧的那锅倒掉不退材料也不退柴。成品会随游戏时间变陈，坏了只能丢。"))


# ---------------------------------------------------------------- 产业设施
func _build_industry() -> void:
	title.text = "产业设施"
	var v := _make_scroll()
	v.add_child(_hint("木材场和采石场不用施工队：选好地、付钱，当天就开工。每天结算时产一批货，攒在场地里等你来领。囤满就停，不补昨天欠的。"))

	var list: Array = IndustryManager.all_sites()
	if list.is_empty():
		v.add_child(_hint("场上还没有产业设施。下面挑一种，点「选址新建」，到地图上放下 4×4 的占地。"))
	else:
		v.add_child(_section("场上已有的设施（%d 座）" % list.size()))
		for raw in list:
			v.add_child(_industry_site_row(raw))

	v.add_child(_section("可以兴建的设施"))
	for def_id in IndustryManager.order:
		v.add_child(_industry_def_row(String(def_id)))
	v.add_child(_hint("产业设施占地 4×4，必须整块落在你买下的地里，不能压房子、不能跨地界。同一种每多建一座，价格涨五成（向上取整到 50）。"))


func _fmt_yield(y: float) -> String:
	if absf(y - round(y)) < 0.01:
		return "%d 个" % int(round(y))
	return "%.1f 个（两天一个）" % y


func _industry_reason(reason: String) -> String:
	match reason:
		"no_money": return "钱不够"
		"max_level": return "已经满级"
		"unknown_site": return "没有这种设施"
		"site_disabled": return "这个设施还没开放"
		"overlap_site": return "这里已经有产业设施"
		"blocked": return "这里被建筑占着"
		"not_owned": return "这块地还没买下"
		"cross_boundary": return "设施不能压在地界上"
		"outside_parcel": return "只能建在已买下的地块里"
		"not_operable": return "这块地还没开发完"
		"objects_present": return "地里还有树石，先清掉再开工"
		"container_full": return "背包放不下，货还留在地上"
		"empty": return "现在没货可领"
		_: return reason


func _industry_site_row(raw: Dictionary) -> Control:
	var s: Dictionary = raw
	var key := String(s.get("key", ""))
	var d := IndustryManager.def_of(String(s.get("def_id", "")))
	var lvl := int(s.get("level", 1))
	var stored := int(floor(IndustryManager.stored_of(key)))
	var cap := IndustryManager.storage_cap_of(s)
	var item := String(d.get("output_item", ""))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var full := IndustryManager.is_full(key)
	var head := _label("%s · Lv%d%s" % [String(d.get("name", "")), lvl, "　已囤满" if full else ""])
	head.add_theme_font_size_override("font_size", 18)
	box.add_child(head)
	box.add_child(_hint("现场存着 %s ×%d / %d　日产 %s" % [
		InventoryManager.item_name(item), stored, cap, _fmt_yield(IndustryManager.daily_yield_of(s))]))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var b1 := _btn("领走 %d" % stored if stored > 0 else "暂时没货")
	b1.disabled = stored <= 0
	b1.pressed.connect(func() -> void:
		var r := IndustryManager.claim(key)
		if bool(r.get("ok", false)):
			GameManager.notify("领到 %s ×%d" % [InventoryManager.item_name(String(r.get("item", ""))),
				int(r.get("amount", 0))])
		else:
			GameManager.notify(_industry_reason(String(r.get("reason", ""))))
		_rebuild())
	row.add_child(b1)
	if lvl < IndustryManager.max_level:
		var fee := IndustryManager.upgrade_price(key)
		var b2 := _btn("升级 Lv%d · %d 金" % [lvl + 1, fee])
		b2.pressed.connect(func() -> void:
			var r := IndustryManager.upgrade_site(key)
			if bool(r.get("ok", false)):
				GameManager.notify("升级到 Lv%d，日产跟着涨" % int((r.get("site", {}) as Dictionary).get("level", lvl + 1)))
			else:
				GameManager.notify(_industry_reason(String(r.get("reason", ""))))
			_rebuild())
		row.add_child(b2)
	else:
		row.add_child(_label("已满级"))
	box.add_child(row)
	box.add_child(HSeparator.new())
	return box


func _industry_def_row(def_id: String) -> Control:
	var d := IndustryManager.def_of(def_id)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var n := IndustryManager.count_of_def(def_id)
	var head := _label("%s　已有 %d 座" % [String(d.get("name", "")), n])
	head.add_theme_font_size_override("font_size", 18)
	box.add_child(head)
	if IndustryManager.is_enabled(def_id):
		var ys: Array = d.get("daily_yield", [])
		var caps: Array = d.get("storage_cap", [])
		box.add_child(_hint("首座 %d 金，第二座起每座涨五成。日产 %s（Lv1/2/3），库存上限 %s。" % [
			int(d.get("base_price", 0)),
			"/".join(PackedStringArray(ys.map(func(v): return str(v)))),
			"/".join(PackedStringArray(caps.map(func(v): return str(v))))]))
		box.add_child(_hint(String(d.get("desc", ""))))
		var price := IndustryManager.price_for(def_id)
		var b := _btn("选址新建 · %d 金" % price)
		b.pressed.connect(func() -> void:
			close()
			var c := get_tree().get_first_node_in_group("facility_placement")
			if c == null:
				GameManager.notify("找不到放置控制器")
				return
			var r: Dictionary = c.call("begin_industry", def_id)
			if not bool(r.get("ok", false)):
				GameManager.notify(String(r.get("message", "开不了选址模式")))
				GameManager.hud.call("open_panel", "industry"))
		box.add_child(b)
	else:
		box.add_child(_hint("暂未开放：%s" % String(d.get("disabled_reason", "还没做"))) )
	box.add_child(HSeparator.new())
	return box


# ---------------------------------------------------------------- 果园
func _build_logistics() -> void:
	title.text = "物流 · 仓储调拨"
	var p: Control = LOGISTICS_PANEL_SCRIPT.new()
	body.add_child(p)
	p.call("setup", self, logistics_focus_tab)


func _build_beekeeping() -> void:
	title.text = "蜂业 · 蜂箱"
	var p: Control = BEEKEEPING_PANEL_SCRIPT.new()
	body.add_child(p)
	p.call("setup", self, beekeeping_focus_id)


func _winery_busy_tanks() -> int:
	var n := 0
	for i in WineryManager.tank_count():
		if not WineryManager.tank_state(i).is_empty():
			n += 1
	return n


## v1.49.0：酿酒棚。压榨读葡萄批次成色，发酵读温度——夏天不降温就等着出醋。
func _build_winery() -> void:
	title.text = "酿酒棚 · 压榨与发酵"
	var v := _make_scroll()
	var amb := WineryManager.ambient_temp()
	var ft: Dictionary = WineryManager.cfg.get("ferment", {})
	v.add_child(_hint("今日罐温 %.0f℃（%s季%s）。高于 %d℃ 连着两天就酸败出醋，低于 %d℃ 发酵停 3 天；加冰 %d 金降 %.0f℃，按罐按天算。" % [
			amb, TimeManager.get_season_name(),
			"·下雨" if (WeatherManager != null and WeatherManager.is_raining()) else "",
			int(ft.get("hot_temp", 26)), int(ft.get("stall_temp", 14)),
			int(ft.get("ice_gold", 30)), float(ft.get("ice_drop", 3.0))]))

	# ---------------- 压榨
	v.add_child(_section("压榨机"))
	if WineryManager.press_busy():
		var pct := int(round(WineryManager.press_progress() * 100.0))
		v.add_child(_hint("正在压榨：%s（%s）×%d，进度 %d%%，到点自动出汁进背包。" % [
			InventoryManager.item_name(String(WineryManager.press.get("item", ""))),
			InventoryManager.quality_display(String(WineryManager.press.get("grade", "common"))),
			int(WineryManager.press.get("count", 0)), pct]))
		var bar := ProgressBar.new()
		bar.min_value = 0.0
		bar.max_value = 100.0
		bar.value = float(pct)
		bar.custom_minimum_size = Vector2(0, 14)
		v.add_child(bar)
	else:
		var cands: Array = WineryManager.press_candidates()
		if cands.is_empty():
			v.add_child(_hint("背包和仓库里没有葡萄。先去葡萄园采收，同一成色凑够 %d 串才能上机。" % int((WineryManager.cfg.get("press", {}) as Dictionary).get("grapes", 10))))
		else:
			v.add_child(_hint("一次投 %d 串同成色的葡萄、压 2 小时；成色越好出汁率越高（%d%%–%d%%）。" % [
				int((WineryManager.cfg.get("press", {}) as Dictionary).get("grapes", 10)), 70, 92]))
			for raw in cands:
				var c: Dictionary = raw
				v.add_child(_winery_press_row(c))

	# ---------------- 发酵罐
	v.add_child(_section("发酵罐 · 3 个"))
	var juice_id := String((WineryManager.cfg.get("press", {}) as Dictionary).get("juice_item", "grape_juice"))
	var juice_grades: Array = WineryManager.juice_grades()
	for i in WineryManager.tank_count():
		v.add_child(_winery_tank_row(i, juice_id, juice_grades))
	v.add_child(_hint("原酒继承果汁那一批的成色；一旦出醋味就固定按 common 出葡萄醋，没有救回来的办法。"))

	# ---------------- 酒窖（v1.50.0）
	v.add_child(_section("酒窖 · 橡木桶 %d 个" % WineryManager.barrel_count()))
	v.add_child(_hint("原酒入桶后按天陈酿：新桶一次性 +1 档成色，旧桶不加档但保果香；每 7 天能尝一口，超过 %d 天算过桶，成色 −1 档。" % WineryManager.barrel_over_days()))
	for i in WineryManager.barrel_count():
		v.add_child(_winery_barrel_row(i))

	var bottle_item := String((WineryManager.cfg.get("bottling", {}) as Dictionary).get("bottle_item", "wine_bottle"))
	var per := int((WineryManager.cfg.get("bottling", {}) as Dictionary).get("bottles_per_batch", 12))
	var unit := int((WineryManager.cfg.get("bottling", {}) as Dictionary).get("bottle_gold", 6))
	var br := HBoxContainer.new()
	br.add_theme_constant_override("separation", 8)
	var bl := _label("空瓶：%d 个（装一桶要 %d 个）" % [WineryManager.bottle_count(), per], 15)
	bl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	br.add_child(bl)
	var bb := _btn("买一打（%d 金）" % (unit * per))
	bb.pressed.connect(func() -> void:
		var r := WineryManager.buy_bottles()
		GameManager.notify(String(r.get("message", "")))
		_rebuild())
	br.add_child(bb)
	v.add_child(br)

	var mead: Dictionary = WineryManager.cfg.get("mead", {})
	var mb := _btn("拌一桶蜜醪（蜂蜜×%d）" % int(mead.get("honey", 12)))
	mb.pressed.connect(func() -> void:
		var r := WineryManager.brew_mead()
		GameManager.notify(String(r.get("message", "")))
		_rebuild())
	v.add_child(mb)

	v.add_child(_section("酒款与适饮窗口"))
	var grid := VBoxContainer.new()
	grid.add_theme_constant_override("separation", 2)
	for sid in WineryManager.style_ids():
		var def: Dictionary = WineryManager.cfg.get("styles", {}).get(sid, {})
		var win: Array = def.get("window", [0, 0])
		grid.add_child(_hint("%s · 桶陈 %d 天 · 适饮 %d–%d 天 · %d 金/瓶" % [
			String(def.get("name", sid)), int(def.get("min_days", 28)),
			int(win[0]) if win.size() > 0 else 0, int(win[1]) if win.size() > 1 else 0,
			int(def.get("price", 0))]))
	v.add_child(grid)

	# ---------------- 瓶陈（成瓶后状态）
	var bottled: Array = []
	for cid in ["bag", "warehouse"]:
		for sid in WineryManager.style_ids():
			for raw in InventoryManager.batches_in(cid, String(sid)):
				var b: Dictionary = raw
				var ap := WineryManager.bottle_appraisal(String(sid), b)
				b["_where"] = cid
				b["_style"] = sid
				b["_stage"] = ap
				bottled.append(b)
	if not bottled.is_empty():
		v.add_child(_section("仓里的酒（%d 批）" % bottled.size()))
		for raw in bottled:
			var b: Dictionary = raw
			var ap: Dictionary = b["_stage"]
			v.add_child(_hint("%s · %s ×%d · 装瓶 %d 天 · %s" % [
				String(ap.get("name", "")), InventoryManager.quality_display(String(b.get("quality", ""))),
				int(b.get("count", 0)), int(ap.get("days", 0)),
				WineryManager.bottle_stage_text(String(ap.get("stage", "")))]))

	var shut := _btn("关上棚门")
	shut.pressed.connect(func() -> void: close())
	v.add_child(shut)


func _winery_press_row(c: Dictionary) -> Control:
	var item_id := String(c.get("item", ""))
	var grade := String(c.get("grade", "common"))
	var have := int(c.get("count", 0))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 1)
	info.add_child(_label("%s · %s" % [InventoryManager.item_name(item_id), InventoryManager.quality_display(grade)], 16))
	info.add_child(_hint("现有 %d 串" % have))
	row.add_child(info)
	var b := _btn("压榨")
	b.custom_minimum_size = Vector2(82, 36)
	b.pressed.connect(func() -> void:
		var r := WineryManager.start_press(item_id, grade)
		GameManager.notify(String(r.get("message", "")))
		_rebuild())
	row.add_child(b)
	return row


func _winery_barrel_row(i: int) -> Control:
	var b: Dictionary = WineryManager.barrel_state(i)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	box.add_child(_label("第 %d 号桶" % (i + 1), 16))
	if b.is_empty():
		box.add_child(_hint("　空桶"))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		for use_new: bool in [false, true]:
			var label := "入新桶（+1 档）" if use_new else "入旧桶"
			var btn := _btn(label)
			var flag: bool = use_new
			btn.pressed.connect(func() -> void:
				var r := WineryManager.put_barrel(i, flag)
				GameManager.notify(String(r.get("message", "")))
				_rebuild())
			row.add_child(btn)
		box.add_child(row)
		box.add_child(_hint("　需要背包或仓库里有 1 桶原酒 / 蜜醪。"))
		return box

	var days := WineryManager.barrel_days(i)
	var sid := WineryManager.barrel_style_id(i)
	var def: Dictionary = WineryManager.cfg.get("styles", {}).get(sid, {})
	var need := int(def.get("min_days", 28))
	var q := WineryManager.barrel_quality(i)
	var line := "　%s · %s桶 · 陈了 %d 天 / 要 %d 天 · 预估 %s" % [
		WineryManager.style_name(sid), "新" if WineryManager.barrel_new(i) else "旧",
		days, need, InventoryManager.quality_display(q)]
	box.add_child(_hint(line))
	if WineryManager.barrel_over(i):
		box.add_child(_hint("　已经过桶（>%d 天），成色 −1 档，越放越糟。" % WineryManager.barrel_over_days()))
	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 6)
	var tb := _btn("尝一口")
	tb.pressed.connect(func() -> void:
		var r := WineryManager.taste(i)
		GameManager.notify(String(r.get("message", "")))
		_rebuild())
	row2.add_child(tb)
	var bot := _btn("装瓶（%d 瓶）" % int((WineryManager.cfg.get("bottling", {}) as Dictionary).get("bottles_per_batch", 12)))
	bot.disabled = not WineryManager.barrel_ready(i)
	bot.pressed.connect(func() -> void:
		var r := WineryManager.bottle(i)
		GameManager.notify(String(r.get("message", "")))
		_rebuild())
	row2.add_child(bot)
	box.add_child(row2)
	return box


func _winery_tank_row(i: int, juice_id: String, juice_grades: Array) -> Control:
	var tank: Dictionary = WineryManager.tank_state(i)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	box.add_child(_label("第 %d 号罐" % (i + 1), 16))
	if tank.is_empty():
		box.add_child(_hint("　空罐"))
		if juice_grades.is_empty():
			box.add_child(_hint("　没有果汁可装，先去压榨。"))
			return box
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		for raw in juice_grades:
			var g := String(raw)
			var bb := _btn("装 %s" % InventoryManager.quality_display(g))
			bb.pressed.connect(func() -> void:
				var r := WineryManager.tank_put(i, g)
				GameManager.notify(String(r.get("message", "")))
				_rebuild())
			row.add_child(bb)
		box.add_child(row)
		return box

	var temp := WineryManager.tank_temp(i)
	var left := WineryManager.tank_days_left(i)
	var ft: Dictionary = WineryManager.cfg.get("ferment", {})
	var line := "　%s果汁 · 罐温 %.0f℃" % [InventoryManager.quality_display(String(tank.get("grade", "common"))), temp]
	if temp > float(ft.get("hot_temp", 26.0)):
		line += " · 偏热，今天再热就酸了"
	if bool(tank.get("stalled", false)):
		line += " · 冷过，多等 %d 天" % int(ft.get("stall_extra_days", 3))
	box.add_child(_hint(line))
	if String(tank.get("defect", "")) == "vinegar":
		box.add_child(_hint("　已经走成醋了（酸败），取出来只能按葡萄醋卖。"))
	else:
		box.add_child(_hint("　%s" % ("可以出酒了" if left <= 0 else "还要 %d 天" % left)))
	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 6)
	var iceb := _btn("加冰（%d 金）" % int(ft.get("ice_gold", 30)))
	iceb.pressed.connect(func() -> void:
		var r := WineryManager.tank_ice(i)
		GameManager.notify(String(r.get("message", "")))
		_rebuild())
	row2.add_child(iceb)
	var takeb := _btn("取酒" if String(tank.get("defect", "")) == "" else "取醋")
	takeb.disabled = not WineryManager.tank_ready(i)
	takeb.pressed.connect(func() -> void:
		var r := WineryManager.tank_take(i)
		GameManager.notify(String(r.get("message", "")))
		_rebuild())
	row2.add_child(takeb)
	box.add_child(row2)
	return box


## v1.47.0：葡萄园。每天只照顾几株，但「什么时候采」决定这一年的酒能卖多少钱。
func _build_vineyard() -> void:
	title.text = "葡萄园"
	var plots: Array = []
	for raw in LandService.ordered_parcels():
		var p: Dictionary = raw
		if String(p.get("use", "")) == "vineyard" and bool(p.get("owned", false)):
			plots.append(p)
	if plots.is_empty():
		body.add_child(_hint("还没有葡萄园地块。南坡葡萄园（12×8，1800 金）的用途就是葡萄园，买下才能立架栽苗。"))
		return
	var v := _make_scroll()
	v.add_child(_hint("成色 = 品种基准 + 架面 + 天气 + 采收时机 + 蜂箱授粉，按 KX-10 五档记在批次上，酿酒时只读这批的成色。"))
	for raw in plots:
		var p: Dictionary = raw
		var pid := String(p.get("id", ""))
		var rect: Rect2i = p.get("rect", Rect2i())
		var total := rect.size.x * rect.size.y
		var planted := VineyardManager.count_in_parcel(pid)
		v.add_child(_section("%s · %d×%d · 已栽 %d/%d 格" % [
			String(p.get("name", "")), rect.size.x, rect.size.y, planted, total]))

		var ripe := 0
		for k in VineyardManager.plants.keys():
			var c := _cell_of_key(String(k))
			if rect.has_point(c) and VineyardManager.is_ready(c):
				ripe += 1
		if ripe > 0:
			var hb := _btn("全部采收（%d 株可采）" % ripe)
			hb.pressed.connect(func() -> void:
				var r := VineyardManager.harvest_all(pid)
				if bool(r.get("ok", false)):
					var parts: Array = []
					var gained: Dictionary = r.get("gained", {})
					for it in gained.keys():
						parts.append("%s ×%d" % [InventoryManager.item_name(String(it)), int(gained[it])])
					GameManager.notify("采下 " + "、".join(PackedStringArray(parts)))
				else:
					GameManager.notify("这会儿没有能采的葡萄")
				_rebuild())
			v.add_child(hb)

		v.add_child(_section("立架 · 栽苗"))
		var tr := HBoxContainer.new()
		tr.add_theme_constant_override("separation", 8)
		var tc := VineyardManager.trellis_cfg()
		var tl := _label("架面：木料×%d + %d 金" % [int(tc.get("timber", 2)), int(tc.get("gold", 60))], 15)
		tl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tr.add_child(tl)
		var tb := _btn("给下一格立架")
		tb.pressed.connect(func() -> void:
			var cell := _vineyard_next_cell(rect, true)
			if cell == Vector2i(-1, -1):
				GameManager.notify("这块地每格都有架面了")
				return
			var r := VineyardManager.build_trellis(cell)
			GameManager.notify(String(r.get("message", "")))
			_rebuild())
		tr.add_child(tb)
		v.add_child(tr)

		for vid in VineyardManager.variety_ids():
			v.add_child(_vineyard_seed_row(pid, rect, String(vid)))
		v.add_child(_hint("点「栽」会自动排到这块地最靠前、还没立架也行的空格；想拿高成色，先给这格立架。"))

		# ---- 园务（v1.48.0）：这一季能做的照料动作
		v.add_child(_section("园务 · %s季" % TimeManager.get_season_name()))
		var rain := int(VineyardManager.stats.get("rain_streak", 0))
		var frost := int(VineyardManager.stats.get("frost_nights", 0))
		var tips: Array = []
		tips.append("修剪只在春季、疏果除叶在夏季、埋土在冬季；熏烟要天冷（%d℃以下）才有用。" % int(VineyardManager.care_rule().get("smoke_temp", 2.0)))
		if rain > 2:
			tips.append("已经连下 %d 天雨，再下下去要烂果扣分。" % rain)
		if frost > 0:
			tips.append("这季已经挨过 %d 个霜夜：糖度 +%d 分，产量打九折。" % [frost, int(VineyardManager.care_rule().get("frost_sugar", 6))])
		v.add_child(_hint("".join(PackedStringArray(tips))))
		var cb := _btn("一键照料（这一季能做的都做）")
		cb.pressed.connect(func() -> void:
			var r := VineyardManager.apply_care_all(pid)
			GameManager.notify(String(r.get("message", "")))
			_rebuild())
		v.add_child(cb)

		var cells: Array = []
		for k in VineyardManager.plants.keys():
			var c2 := _cell_of_key(String(k))
			if rect.has_point(c2):
				cells.append(c2)
		if cells.is_empty():
			v.add_child(_hint("这块地还空着。"))
		else:
			v.add_child(_section("地里的葡萄"))
			cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
				return a.y < b.y if a.y != b.y else a.x < b.x)
			for c3 in cells:
				v.add_child(_vineyard_plant_row(c3))


func _cell_of_key(key: String) -> Vector2i:
	var parts := key.split(",")
	if parts.size() != 2:
		return Vector2i(-1, -1)
	return Vector2i(int(parts[0]), int(parts[1]))


func _vineyard_next_cell(rect: Rect2i, want_no_trellis: bool) -> Vector2i:
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var c := Vector2i(x, y)
			if VineyardManager.is_blocked(c):
				continue
			if want_no_trellis and VineyardManager.has_trellis(c):
				continue
			if not want_no_trellis and VineyardManager.has_plant(c):
				continue
			return c
	return Vector2i(-1, -1)


func _vineyard_seed_row(pid: String, rect: Rect2i, vid: String) -> HBoxContainer:
	var d := VineyardManager.variety_def(vid)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(info)
	info.add_child(_label("%s · 苗 %d 金 · 卖 %d 金/串" % [
		String(d.get("name", vid)), int(d.get("sapling_price", 0)), int(d.get("sell_price", 0))], 16))
	info.add_child(_hint("%d 天成熟 · 每株 %d–%d 串 · 基准成色 %d 分" % [
		int(d.get("grow_days", 0)), int((d.get("yield", [0, 0]) as Array)[0]),
		int((d.get("yield", [0, 0]) as Array)[1]), int(d.get("base_score", 0))]))
	var b := _btn("栽")
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.pressed.connect(func() -> void:
		var cell := _vineyard_next_cell(rect, false)
		if cell == Vector2i(-1, -1):
			GameManager.notify("这块地排满了")
			return
		var r := VineyardManager.plant(cell, vid)
		GameManager.notify(String(r.get("message", "")))
		_rebuild())
	row.add_child(b)
	return row


func _vineyard_plant_row(cell: Vector2i) -> HBoxContainer:
	var p := VineyardManager.plant_at(cell)
	var d := VineyardManager.variety_def(String(p.get("id", "")))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var state := "生长 %.0f%%（还 %d 天）" % [VineyardManager.growth(cell) * 100.0, VineyardManager.days_to_ready(cell)]
	if VineyardManager.is_ready(cell):
		state = "可采"
	var nm := _label("%d,%d %s · %s" % [cell.x, cell.y, String(d.get("name", "")), state], 15)
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(nm)
	if not VineyardManager.has_trellis(cell):
		var tb := _btn("立架")
		tb.pressed.connect(func() -> void:
			var r := VineyardManager.build_trellis(cell)
			GameManager.notify(String(r.get("message", "")))
			_rebuild())
		row.add_child(tb)
	if VineyardManager.is_ready(cell):
		var sc := VineyardManager.score_breakdown(cell, "normal")
		row.add_child(_label("%d 分" % int(sc.get("score", 0)), 14))
		for m in VineyardManager.harvest_modes():
			var mode: Dictionary = m
			var mb := _btn(String(mode.get("name", "")))
			mb.tooltip_text = String(mode.get("desc", ""))
			mb.pressed.connect(func() -> void:
				var r := VineyardManager.harvest(cell, String(mode.get("id", "normal")))
				GameManager.notify(String(r.get("message", "")))
				_rebuild())
			row.add_child(mb)
	# 只把「现在能做」的园务摆出来，缩写一格一个字，免得太长
	for raw in VineyardManager.care_actions():
		var act: Dictionary = raw
		var aid := String(act.get("id", ""))
		if not bool(VineyardManager.care_available(cell, aid).get("ok", false)):
			continue
		var sb := _btn(String(act.get("short", act.get("name", aid))))
		sb.tooltip_text = "%s：%s" % [String(act.get("name", aid)), String(act.get("desc", ""))]
		sb.pressed.connect(func() -> void:
			var r := VineyardManager.apply_care(cell, aid)
			GameManager.notify(String(r.get("message", "")))
			_rebuild())
		row.add_child(sb)
	var rb := _btn("拔掉")
	rb.pressed.connect(func() -> void:
		VineyardManager.remove(cell)
		GameManager.notify("拔掉了这一株（苗钱不退）")
		_rebuild())
	row.add_child(rb)
	return row


func _build_orchard() -> void:
	title.text = "果园"
	var plots: Array = []
	for raw in LandService.ordered_parcels():
		var p: Dictionary = raw
		if String(p.get("use", "")) == "orchard" and bool(p.get("owned", false)):
			plots.append(p)
	if plots.is_empty():
		body.add_child(_hint("还没有果园地块。东岸 B 地块的用途是果园，把它买下来才能栽果树。"))
		body.add_child(_hint("果园不需要盖房子，也不收建物钱：买地之后直接在这里栽苗，清掉树石就行。"))
		return

	var v := _make_scroll()
	for raw in plots:
		var p: Dictionary = raw
		var pid := String(p.get("id", ""))
		var rect: Rect2i = p.get("rect", Rect2i())
		var total := rect.size.x * rect.size.y
		var planted := OrchardManager.count_in_parcel(pid)
		v.add_child(_section("%s · %d×%d · 已栽 %d/%d 格" % [
			String(p.get("name", "")), rect.size.x, rect.size.y, planted, total]))

		# ---- 全部采收
		var ready_n := 0
		for k in OrchardManager.plants.keys():
			var c := _orchard_cell_of(String(k))
			if rect.has_point(c) and OrchardManager.is_ready(c):
				ready_n += 1
		if ready_n > 0:
			var hb := _btn("全部采收（%d 株可采）" % ready_n)
			hb.pressed.connect(func() -> void:
				var r := OrchardManager.harvest_all(pid)
				if bool(r.get("ok", false)):
					var parts: Array = []
					for it in (r.get("gained", {}) as Dictionary).keys():
						parts.append("%s ×%d" % [InventoryManager.item_name(String(it)),
							int((r.get("gained", {}) as Dictionary)[it])])
					GameManager.notify("采下 " + "、".join(PackedStringArray(parts)))
				else:
					GameManager.notify("这会儿没有能采的果子")
				_rebuild())
			v.add_child(hb)

		# ---- 栽苗：自动找这块地最靠前的空格，不用玩家逐格点
		v.add_child(_section("栽一株"))
		for plid in OrchardManager.plant_ids():
			v.add_child(_orchard_seedling_row(pid, rect, String(plid)))
		v.add_child(_hint("点「栽」会自动把苗排到这块地最靠前的空格，一株占一格。先清掉树石，不然那格种不下。"))

		# ---- 已栽植株
		var rows: Array = []
		for k in OrchardManager.plants.keys():
			var c2 := _orchard_cell_of(String(k))
			if rect.has_point(c2):
				rows.append(c2)
		if rows.is_empty():
			v.add_child(_hint("这块地还空着。"))
		else:
			v.add_child(_section("地里的树"))
			rows.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
				return a.y < b.y if a.y != b.y else a.x < b.x)
			for c3 in rows:
				v.add_child(_orchard_tree_row(c3))


func _orchard_cell_of(key: String) -> Vector2i:
	var parts := key.split(",")
	if parts.size() != 2:
		return Vector2i(-1, -1)
	return Vector2i(int(parts[0]), int(parts[1]))


func _orchard_first_free(rect: Rect2i) -> Vector2i:
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var c := Vector2i(x, y)
			if OrchardManager.has_plant(c):
				continue
			if OrchardManager.is_blocked(c):
				continue
			return c
	return Vector2i(-1, -1)


func _orchard_seedling_row(pid: String, rect: Rect2i, plid: String) -> HBoxContainer:
	var d := OrchardManager.plant_def(plid)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var sap := OrchardManager.sapling_item(plid)
	var have := InventoryManager.count_in("bag", sap) + InventoryManager.count_in("warehouse", sap)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(info)
	info.add_child(_label("%s（%s）· 苗 %d 金 · 持有 %d" % [
		String(d.get("name", plid)), "果树" if String(d.get("kind", "")) == "tree" else "灌木",
		int(d.get("sapling_price", 0)), have], 16))
	info.add_child(_hint("%d 天首次结果 · 之后每 %d 天结一次 · 每次 %d 个 · 卖 %d 金" % [
		int(d.get("grow_days", 0)), int(d.get("regrow_days", 0)),
		int(d.get("yield", 0)), int(d.get("sell_price", 0))]))
	var b := _btn("栽")
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.disabled = have <= 0
	if have <= 0:
		b.tooltip_text = "没有苗，去种子商店买"
	b.pressed.connect(func() -> void:
		var cell := _orchard_first_free(rect)
		if cell == Vector2i(-1, -1):
			GameManager.notify("这块地已经排满了")
			return
		var r := OrchardManager.plant(cell, plid)
		GameManager.notify(String(r.get("message", "")))
		_rebuild())
	row.add_child(b)
	return row


func _orchard_tree_row(cell: Vector2i) -> HBoxContainer:
	var p := OrchardManager.plant_at(cell)
	var d := OrchardManager.plant_def(String(p.get("id", "")))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var stage := OrchardManager.stage_of(cell)
	var stage_txt := "小苗 %.0f%%" % (OrchardManager.growth(cell) * 100.0)
	if stage == "fruit":
		stage_txt = "结果了"
	elif stage == "resting":
		stage_txt = "歇枝 · %d 天后" % OrchardManager.days_to_ready(cell)
	var nm := _label("%d,%d %s · %s" % [cell.x, cell.y, String(d.get("name", "")), stage_txt], 15)
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(nm)
	if stage == "fruit":
		var hb := _btn("采")
		hb.pressed.connect(func() -> void:
			var r := OrchardManager.harvest(cell)
			GameManager.notify(String(r.get("message", "")))
			_rebuild())
		row.add_child(hb)
	var rb := _btn("清掉")
	rb.pressed.connect(func() -> void:
		OrchardManager.remove(cell)
		GameManager.notify("清掉了这一株（苗钱不退）")
		_rebuild())
	row.add_child(rb)
	return row



func _recipe_row(d: Dictionary) -> HBoxContainer:
	var row := HBoxContainer.new()
	var rid := String(d.get("id", ""))
	var item := String(d.get("item", ""))
	var icon := TextureRect.new()
	icon.texture = host.call("icon_for_item", item)
	icon.custom_minimum_size = Vector2(36, 36)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(icon)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(info)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	info.add_child(head)
	head.add_child(_label(String(d.get("name", rid)), 18))
	# 熟练度：做到 Lv.4 一锅多一份，Lv.5 还快两成。挂在菜名后面，玩家一眼知道练了没练。
	var lv := KitchenManager.mastery_level(rid)
	if lv > 0:
		var lvl := _label("Lv.%d" % lv, 13)
		lvl.add_theme_color_override("font_color", Color("#5c7a3a") if lv >= 4 else Color("#7a6a4a"))
		head.add_child(lvl)
	if not KitchenManager.is_unlocked(rid):
		var lock := _label("未解锁", 13)
		lock.add_theme_color_override("font_color", Color("#a4504a"))
		head.add_child(lock)
	var parts: Array = []
	for i in d.get("inputs", []):
		var iid := String(i.get("item", ""))
		parts.append("%s %d/%d" % [
			InventoryManager.item_name(iid),
			InventoryManager.get_count(iid),
			int(i.get("count", 0)) * kitchen_batch])
	var mins_n := int(d.get("minutes", 0))
	var fuel_n := KitchenManager.fuel_cost(String(d.get("facility", "")), mins_n * kitchen_batch)
	var time_txt := "%d 分钟/份" % mins_n
	if fuel_n > 0:
		time_txt += " · 烧 %d 根柴" % fuel_n
	info.add_child(_label("原料 " + " · ".join(PackedStringArray(parts)) + "　" + time_txt, 14))
	if not KitchenManager.is_unlocked(rid):
		info.add_child(_hint(KitchenManager.unlock_hint(rid)))
	else:
		info.add_child(_hint(String(d.get("desc", ""))))
	var go := _btn("做 %d 份" % kitchen_batch)
	go.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	go.pressed.connect(func() -> void:
		KitchenManager.craft(rid, kitchen_batch)
		_rebuild())
	row.add_child(go)
	return row


func _food_row(item_id: String, count: int) -> HBoxContainer:
	var row := HBoxContainer.new()
	var icon := TextureRect.new()
	icon.texture = host.call("icon_for_item", item_id)
	icon.custom_minimum_size = Vector2(34, 34)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(icon)
	var nm := _label(InventoryManager.item_name(item_id))
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(nm)
	row.add_child(_label("x%d" % count))
	row.add_child(_label("%s · 约剩 %.0f 小时" % [KitchenManager.state_name(item_id), KitchenManager.hours_left(item_id)], 14))
	if KitchenManager.state_of(item_id) == "spoiled":
		var b := _btn("丢弃")
		b.pressed.connect(func() -> void:
			KitchenManager.discard(item_id)
			_rebuild())
		row.add_child(b)
	return row



# ---------------------------------------------------------------- 设施管理（P6）
func _build_facility() -> void:
	title.text = "设施管理 · 水利 / 畜舍 / 加工 / 鱼塘"
	var v := _make_scroll()
	if OS.get_cmdline_user_args().has("--facility-compost-only"):
		v.add_child(_hint("堆肥箱：每 120 分钟把仓库里的 3 份厩肥沤成 1 份堆肥。不吃电力；厩肥或堆肥任一放不下时整批不做，不会吃一半材料。"))
		v.add_child(_section("建造粪肥处理设施"))
		for def_id in COMPOST_DEF_IDS:
			if BuildingManager.defs.has(def_id):
				v.add_child(_facility_build_row(String(def_id)))
		v.add_child(_section("已建成的堆肥箱"))
		var bin_found := false
		for inst in BuildingManager.instances:
			if inst is FacilityInstance and inst.definition_id == "compost_bin":
				bin_found = true
				v.add_child(_facility_instance_row(inst))
		if not bin_found:
			v.add_child(_hint("还没有堆肥箱。"))
		return
	if OS.get_cmdline_user_args().has("--facility-auto-only"):
		v.add_child(_hint("自动照料台：覆盖半径 8 格内的畜群，自动喂料、饮水、收产物、清粪。饲料从仓库扣，饮水按每只 2 金扣。需要半径 4 格内有运转的风车或水轮；动力不足时按比例少照料并逐 tick 轮转。"))
		v.add_child(_section("建造自动照料台"))
		v.add_child(_facility_build_row("auto_care_station"))
		v.add_child(_section("已建设的自动照料台"))
		var found := false
		for inst in BuildingManager.instances:
			if inst is FacilityInstance and inst.definition_id == "auto_care_station":
				found = true
				v.add_child(_facility_instance_row(inst))
		if not found:
			v.add_child(_hint("还没有自动照料台。"))
		return
	v.add_child(_hint("按住 E 操作水泵；松手停止。水泵可切到自动模式：田间缺水或水箱低于 35% 时自行启动，田间不缺水且水箱满 95% 时停机。自动模式必须由半径 4 格内的风车或水轮供能，风越小风车出力越低。手动摇泵不受动力限制。阀门按 E 开关；右键/R 旋转预览，Esc 取消放置。"))
	v.add_child(_section("建造水利与动力设施"))
	for def_id in WATER_DEF_IDS:
		if BuildingManager.defs.has(def_id):
			v.add_child(_facility_build_row(String(def_id)))
	var recs := _recommended_builds()
	if not recs.is_empty():
		v.add_child(_section("该建什么（按仓库现有材料）"))
		for raw_rec in recs:
			var rec: Dictionary = raw_rec
			v.add_child(_hint(String(rec.get("reason", ""))))
			v.add_child(_facility_build_row(String(rec.get("def_id", ""))))
	if not PROCESSING_DEF_IDS.is_empty():
		v.add_child(_section("建造加工设施"))
		for def_id in PROCESSING_DEF_IDS:
			if BuildingManager.defs.has(def_id):
				v.add_child(_facility_build_row(String(def_id)))
	if not AUTOMATION_DEF_IDS.is_empty():
		v.add_child(_section("建造农业自动化设施"))
		v.add_child(_hint("自动照料台覆盖半径 8 格内的畜群：从仓库扣饲料自动喂、按每只 2 金自动饮水、自动收蛋奶毛、厩肥满 3 份自动清粪。需半径 4 格内有运转的风车或水轮，动力不足会降速轮转。"))
		for def_id in AUTOMATION_DEF_IDS:
			if BuildingManager.defs.has(def_id):
				v.add_child(_facility_build_row(String(def_id)))
	if not POND_DEF_IDS.is_empty():
		v.add_child(_section("建造鱼塘"))
		v.add_child(_hint("鱼塘不接灌溉水网，水自己蓄：每天蒸发一点，下雨补回来。建好后走到塘边按 E 打开面板，买苗、投喂、打水、捕捞都在里面。"))
		for def_id in POND_DEF_IDS:
			if BuildingManager.defs.has(def_id):
				v.add_child(_facility_build_row(String(def_id)))
	if not COMPOST_DEF_IDS.is_empty():
		v.add_child(_section("建造粪肥处理设施"))
		v.add_child(_hint("堆肥箱每 120 分钟把仓库里的 3 份厩肥沤成 1 份堆肥；不吃电力，厩肥或堆肥放不下时整批不做。"))
		for def_id in COMPOST_DEF_IDS:
			if BuildingManager.defs.has(def_id):
				v.add_child(_facility_build_row(String(def_id)))
	if not BEEHIVE_DEF_IDS.is_empty():
		v.add_child(_section("建造蜂业设施"))
		v.add_child(_hint("蜂箱最多 3 座、占 2×2 格，建造成本从仓库扣。建好后走到蜂箱旁按 E 打开蜂箱面板；周围 6 格内要有开花作物、成熟果树或野花才会产蜜。"))
		for def_id in BEEHIVE_DEF_IDS:
			if BuildingManager.defs.has(def_id):
				v.add_child(_facility_build_row(String(def_id)))
		var hive_count := 0
		for inst in BuildingManager.instances:
			if inst is FacilityInstance and inst.definition_id == "beehive":
				hive_count += 1
		v.add_child(_hint("　已建蜂箱 %d/%d 座" % [hive_count, BeekeepingManager.max_hives()]))

	if not WINERY_DEF_IDS.is_empty():
		v.add_child(_section("建造酿酒设施"))
		v.add_child(_hint("酿酒棚占 3×3 格、只建一座，材料：木板×8、木料×6、石块×4。建好后走过去按 E 打开：一台压榨机（2 小时出汁）、三个发酵罐（7 天出原酒）。"))
		for def_id in WINERY_DEF_IDS:
			if BuildingManager.defs.has(def_id):
				v.add_child(_facility_build_row(String(def_id)))
		var winery_built := 0
		for inst in BuildingManager.instances:
			if inst is FacilityInstance and inst.definition_id == "winery":
				winery_built += 1
		if winery_built > 0:
			v.add_child(_hint("　已建酿酒棚 %d/1 座 · 罐内 %d 罐在发酵" % [winery_built, _winery_busy_tanks()]))

	# 畜舍：以前只在 buildings.json 里 default_enabled:false，没有任何建造入口，
	# 新开一局永远买不了鸡牛羊猪。这里补上正常建造入口（每种限 1 座）。
	v.add_child(_section("建造畜舍"))
	v.add_child(_hint("畜舍建好就能买牲畜：走到门口按 E 打开畜栏，买回来的动物按畜舍容量入住。每种畜舍只能建一座，四周要留出空地。"))
	for def_id in ANIMAL_DEF_IDS:
		if not BuildingManager.defs.has(def_id):
			continue
		v.add_child(_facility_build_row(String(def_id)))
		var built := 0
		for inst in BuildingManager.instances:
			if inst is FacilityInstance and inst.definition_id == def_id:
				built += 1
		if built > 0:
			var cap := int((BuildingManager.defs[def_id] as Dictionary).get("capacity", 0))
			var sp := _species_for_housing(String(def_id))
			var have := AnimalManager.count_of(sp) if sp != "" else 0
			v.add_child(_hint("　已建成 %d 座 · 容量 %d 只 · 现有 %d 只" % [built, cap, int(have)]))

	var diag := WaterDiagnostics.collect()
	var diag_btn := _btn("查看 12 类水网诊断（%d）" % int(diag.get("total", 0)))
	diag_btn.pressed.connect(func() -> void:
		mode = "water_diagnostics"
		_rebuild())
	v.add_child(diag_btn)
	if int(diag.get("error_count", 0)) > 0:
		v.add_child(_hint("发现 %d 个错误、%d 个警告；打开诊断查看位置与解决建议。" % [
			int(diag.get("error_count", 0)), int(diag.get("warning_count", 0))]))

	var groups := _water_network_groups()
	if groups.is_empty():
		v.add_child(_hint("还没有水利设施。先建一台手动水泵，再用水管连接到水箱和洒水器。"))
	else:
		v.add_child(_section("水网拓扑"))
		for nid in groups.keys():
			var snap: Dictionary = WaterNetwork.get_network_snapshot(String(nid))
			if bool(snap.get("ok", false)):
				v.add_child(_network_card(snap))


	v.add_child(_section("已建设施"))
	var any := false
	for inst in BuildingManager.instances:
		if inst is not FacilityInstance:
			continue
		var inst_def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
		var is_farm_machine := inst_def.has("farm_automation") or inst_def.has("compost_cfg")
		if WaterNetwork.device_role(inst) == "" and not is_farm_machine:
			continue
		any = true
		v.add_child(_facility_instance_row(inst))
	if not any:
		v.add_child(_hint("当前没有可管理的水利设施。"))
	if OS.get_cmdline_user_args().has("--facility-bottom"):
		var sc := v.get_parent() as ScrollContainer
		if sc != null:
			sc.call_deferred("set_scroll_vertical", 999999)


func _build_water_diagnostics() -> void:
	title.text = "水网诊断 · 12 类问题"
	var v := _make_scroll()
	v.add_child(_hint("诊断只读聚合，不修改水量或设施状态。每个问题给出位置、影响范围、原因和解决建议。"))
	var diag := WaterDiagnostics.collect()
	v.add_child(_hint("错误 %d · 警告 %d · 提示 %d · 水网 %d 组" % [
		int(diag.get("error_count", 0)), int(diag.get("warning_count", 0)),
		int(diag.get("total", 0)) - int(diag.get("error_count", 0)) - int(diag.get("warning_count", 0)),
		(diag.get("networks", []) as Array).size()]))
	var issues: Array = diag.get("issues", []) as Array
	if issues.is_empty():
		v.add_child(_hint("当前没有发现水网问题。"))
	else:
		v.add_child(_section("问题列表"))
		for raw in issues:
			v.add_child(_water_issue_card(raw as Dictionary))
	var nets: Array = diag.get("networks", []) as Array
	if not nets.is_empty():
		v.add_child(_section("水网总览"))
		for raw_net in nets:
			var net: Dictionary = raw_net
			v.add_child(_hint("网络 %s：%d 台 · 泵 %d · 箱 %d · 喷 %d · 阀 %d · 管 %d · 储水 %.2f/%.2f WU" % [
				_short_network(String(net.get("network_id", ""))), int(net.get("member_count", 0)),
				int(net.get("pump_count", 0)), int(net.get("tank_count", 0)),
				int(net.get("sprinkler_count", 0)), int(net.get("valve_count", 0)),
				int(net.get("pipe_count", 0)), float(net.get("tank_stored_mwu", 0)) / 1000.0,
				float(net.get("tank_capacity_mwu", 0)) / 1000.0]))
	var back := _btn("返回设施管理")
	back.pressed.connect(func() -> void:
		mode = "facility"
		_rebuild())
	v.add_child(back)


func _water_issue_card(issue: Dictionary) -> Control:
	var card := PanelContainer.new()
	card.theme_type_variation = "SlotCard"
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	card.add_child(box)
	var sev := String(issue.get("severity", "warning"))
	var tag := "错误" if sev == "error" else ("提示" if sev == "info" else "警告")
	box.add_child(_label("%s · %s" % [tag, String(issue.get("name", ""))], 16))
	box.add_child(_hint("位置 %s · %s" % [String(issue.get("location", "")), String(issue.get("scope", ""))]))
	box.add_child(_hint("原因：%s" % String(issue.get("reason", ""))))
	box.add_child(_hint("建议：%s" % String(issue.get("suggestion", ""))))
	return card


func _build_workshop_station() -> void:
	title.text = "工坊管理站 · 设施台账"
	var v := _make_scroll()
	v.add_child(_workshop_tabs("facility"))
	v.add_child(_hint("管理站在工坊规划桌旁：这里统一查看设施状态、位置、网络、产能与统计，并可停用/启用或检修。"))
	var st := FacilityAdmin.stats()
	v.add_child(_section("总览"))
	v.add_child(_hint("设施 %d 台 · 运行 %d · 停用 %d · 故障 %d · 水网 %d 组" % [
		int(st.get("total", 0)), int((st.get("by_state", {}) as Dictionary).get("active", 0)),
		int((st.get("by_state", {}) as Dictionary).get("disabled", 0)),
		int((st.get("by_state", {}) as Dictionary).get("faulted", 0)),
		int(st.get("networks", 0))]))
	v.add_child(_hint("储水 %.2f / %.2f WU · 加工队列 %d%s · 营业商户 %d" % [
		float(st.get("water_stored_mwu", 0)) / 1000.0,
		float(st.get("water_capacity_mwu", 0)) / 1000.0,
		int(st.get("crafting_queue", 0)),
		"（加工中）" if bool(st.get("crafting_busy", false)) else "",
		int(st.get("market_open_shops", 0))]))
	v.add_child(_hint("平均耐久 %.0f%% · 待检修 %d 台 · 检修会消耗背包材料" % [
		float(st.get("avg_durability", 1.0)) * 100.0, int(st.get("need_repair", 0))]))
	var diag := WaterDiagnostics.collect()
	var diag_btn := _btn("水网诊断（%d 个问题）" % int(diag.get("total", 0)))
	diag_btn.pressed.connect(func() -> void:
		mode = "water_diagnostics"
		_rebuild())
	v.add_child(diag_btn)
	var rows := FacilityAdmin.rows()
	if rows.is_empty():
		v.add_child(_hint("还没有已放置的设施。先在地图或工坊里建造设施。"))
		return
	var order := ["building", "infrastructure", "production", "storage", "other"]
	for cat in order:
		var group: Array = []
		for raw in rows:
			if String((raw as Dictionary).get("category", "")) == String(cat):
				group.append(raw)
		if group.is_empty():
			continue
		v.add_child(_section("%s · %d" % [FacilityAdmin.category_label(String(cat)), group.size()]))
		for raw in group:
			v.add_child(_workshop_station_row(raw as Dictionary))
	var status_counts: Dictionary = st.get("by_state", {})
	var parts: Array = []
	for key in status_counts.keys():
		parts.append("%s %d" % [FacilityAdmin.state_label(String(key)), int(status_counts[key])])
	if not parts.is_empty():
		v.add_child(_hint("状态统计：" + " · ".join(parts)))


func _workshop_station_row(r: Dictionary) -> Control:
	var def: Dictionary = BuildingManager.defs.get(String(r.get("definition_id", "")), {})
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var icon := TextureRect.new()
	var tex := load(String(def.get("sprite", "")))
	if tex != null:
		icon.texture = tex
	icon.custom_minimum_size = Vector2(34, 34)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(icon)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 1)
	row.add_child(info)
	var cell: Array = r.get("cell", [0, 0])
	info.add_child(_label("%s · %s · (%d,%d) 朝向 %d" % [
		String(r.get("name", "")), String(r.get("state_label", "")),
		int(cell[0]), int(cell[1]), int(r.get("orientation", 0))], 16))
	var detail := String(r.get("detail", ""))
	var nid := String(r.get("network_id", ""))
	if nid != "":
		detail = "%s · 网络 %s" % [detail, _short_network(nid)]
	if detail.strip_edges() != "":
		info.add_child(_hint(detail))
	info.add_child(_hint("耐久 %d/%d（%.0f%%）%s" % [
		int(r.get("durability", 0)), int(r.get("durability_max", 1)),
		float(r.get("durability_ratio", 1.0)) * 100.0,
		" · 待检修" if bool(r.get("needs_repair", false)) else ""]))
	if int(r.get("maintenance_count", 0)) > 0:
		info.add_child(_hint("检修 %d 次 · 最近第 %d 天" % [
			int(r.get("maintenance_count", 0)), int(r.get("last_maintenance_day", -1))]))
	var iid := String(r.get("instance_id", ""))
	var state := String(r.get("state", ""))
	if bool(r.get("can_repair", false)):
		var rep := _btn("检修")
		rep.pressed.connect(_on_repair_facility.bind(iid))
		row.add_child(rep)
	if state != "faulted" and state != "unavailable":
		var enabled := state != "disabled"
		var tg := _btn("停用" if enabled else "启用")
		tg.pressed.connect(_on_toggle_facility_enabled.bind(iid, enabled))
		row.add_child(tg)
	return row


## 播种机换作物：在“背包里已有种子的作物”之间轮换；一个种子都没有时给出提示。
func _on_cycle_drill_crop(instance_id: String) -> void:
	var crops: Array = SeedDrillService.crops_with_seeds()
	if crops.is_empty():
		GameManager.notify("背包里没有种子，先去种子商店买一些")
		return
	var current := SeedDrillService.crop_of(instance_id)
	var idx := crops.find(current)
	var next: String = String(crops[(idx + 1) % crops.size()])
	var res := SeedDrillService.set_crop(instance_id, next)
	GameManager.notify("播种机改为种%s" % String(res.get("name", next)) if bool(res.get("ok", false)) else String(res.get("message", "设置失败")))
	_rebuild()


func _on_toggle_pump_auto(instance_id: String, currently_auto: bool) -> void:
	var r := WaterNetwork.command_device(instance_id, "set_pump_auto", {"auto": not currently_auto})
	if bool(r.get("ok", false)):
		GameManager.notify("水泵已切到自动模式，田间缺水或水箱见底时自行启动" if not currently_auto else "水泵已切回手动模式")
	else:
		GameManager.notify(String(r.get("message", "切换失败")))
	_rebuild()


func _on_toggle_facility_enabled(instance_id: String, currently_enabled: bool) -> void:
	var r := FacilityAdmin.set_enabled(instance_id, not currently_enabled)
	GameManager.notify(String(r.get("message", "状态切换失败")))
	_rebuild()


func _on_repair_facility(instance_id: String) -> void:
	var r := FacilityAdmin.repair(instance_id)
	GameManager.notify(String(r.get("message", "检修失败")))
	_rebuild()


func _water_network_groups() -> Dictionary:
	var groups := {}
	for inst in BuildingManager.instances:
		if not (inst is FacilityInstance):
			continue
		if WaterNetwork.device_role(inst) == "":
			continue
		var nid := ""
		if is_instance_valid(FacilityNetwork):
			nid = FacilityNetwork.network_id("water", inst.instance_id)
		if nid == "":
			continue
		if not groups.has(nid):
			groups[nid] = []
		(groups[nid] as Array).append(inst.instance_id)
	return groups


## 该建什么：只看事实（有没有建、仓库里有没有原料），最多推两条，避免面板变成广告牌
func _recommended_builds() -> Array:
	var out: Array = []
	var has_loom := false
	var has_tannery := false
	var has_mill := false
	for inst in BuildingManager.instances:
		if not (inst is FacilityInstance):
			continue
		match inst.definition_id:
			"loom": has_loom = true
			"tannery": has_tannery = true
			"mill": has_mill = true
	var wool := InventoryManager.count_in("warehouse", "wool") + InventoryManager.count_in("bag", "wool")
	var yarn := InventoryManager.count_in("warehouse", "yarn") + InventoryManager.count_in("bag", "yarn")
	if not has_loom and (wool >= 2 or yarn >= 1):
		out.append({"def_id": "loom", "reason": "仓库里有 %d 份羊毛、%d 团毛线。织机把羊毛纺成毛线，再织成布衣（移速 +5%%）和毛帽（冷却 -10%%）。" % [wool, yarn]})
	var hide := InventoryManager.count_in("warehouse", "hide") + InventoryManager.count_in("bag", "hide")
	if not has_tannery and hide >= 1:
		out.append({"def_id": "tannery", "reason": "仓库里有 %d 张生皮。皮骨作坊鞣皮、缝皮围裙/手套/靴子，还能磨骨粉做饲料。" % hide})
	var wheat := InventoryManager.count_in("warehouse", "crop_wheat") + InventoryManager.count_in("bag", "crop_wheat")
	if not has_mill and wheat >= 5:
		out.append({"def_id": "mill", "reason": "仓库里有 %d 份小麦。磨坊磨面粉，面粉能进厨房做面包和派。" % wheat})
	if out.size() > 2:
		out = out.slice(0, 2)
	return out


func _facility_build_row(def_id: String) -> Control:
	var def: Dictionary = BuildingManager.defs.get(def_id, {})
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var icon := TextureRect.new()
	icon.texture = load(String(def.get("sprite", "")))
	icon.custom_minimum_size = Vector2(34, 34)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(icon)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 1)
	row.add_child(info)
	info.add_child(_label(String(def.get("name", def_id)), 17))
	var cost: Dictionary = def.get("build_cost", def.get("cost", {}))
	info.add_child(_hint("材料：" + _cost_text(cost)))
	var size: Array = def.get("size", [])
	if size.size() == 2:
		info.add_child(_hint("占地 %d×%d 格，四周要留空地" % [int(size[0]), int(size[1])]))
	var b := _btn("建造")
	b.custom_minimum_size = Vector2(82, 36)
	var build_id := def_id
	b.pressed.connect(func(): host.call("begin_facility_placement", build_id))
	row.add_child(b)
	return row


## 畜舍 def_id → 物种 id（物种定义里的 housing_building 反查）
func _species_for_housing(def_id: String) -> String:
	for sp_id in AnimalManager.defs.keys():
		var sp: Dictionary = AnimalManager.defs[sp_id]
		if String(sp.get("housing_building", "")) == def_id:
			return String(sp_id)
	return ""


func _facility_instance_row(inst: FacilityInstance) -> Control:
	var def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
	var role := WaterNetwork.device_role(inst)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var icon := TextureRect.new()
	icon.texture = load(String(def.get("sprite", "")))
	icon.custom_minimum_size = Vector2(34, 34)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(icon)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 1)
	row.add_child(info)
	var nid := ""
	if is_instance_valid(FacilityNetwork):
		nid = FacilityNetwork.network_id("water", inst.instance_id)
	var iid := inst.instance_id
	var where := "(%d,%d)" % [inst.cell.x, inst.cell.y]
	info.add_child(_label("%s %s" % [String(def.get("name", inst.definition_id)), where], 16))
	if role != "":
		info.add_child(_hint("网络：%s" % (_short_network(nid) if nid != "" else "未接入")))
	if role == "" and def.has("compost_cfg"):
		var pstatus := CompostService.status(iid)
		info.add_child(_hint("堆肥：累计 %d 批 · 出堆肥 %d 份" % [
			int(pstatus.get("total_batches", 0)), int(pstatus.get("total_compost", 0))]))
		if String(pstatus.get("reason", "")) != "":
			info.add_child(_hint(String(pstatus.get("reason", ""))))
	if role == "":
		var farm_def: Variant = def.get("farm_automation", {})
		if farm_def is Dictionary and not (farm_def as Dictionary).is_empty():
			var action := String((farm_def as Dictionary).get("action", "plant"))
			if action == "harvest":
				var hstatus := HarvesterService.status(iid)
				info.add_child(_hint("收割：上次 %d 格" % int(hstatus.get("harvested_last_tick", 0))))
				if String(hstatus.get("reason", "")) != "":
					info.add_child(_hint(String(hstatus.get("reason", ""))))
				var hpower := float(hstatus.get("power_ratio", 1.0))
				if hpower < 0.999:
					info.add_child(_hint("动力 %.0f%%" % (hpower * 100.0)))
			elif action == "livestock_care":
				var cstatus := LivestockCareService.status(iid)
				info.add_child(_hint("自动照料：喂 %d · 饮 %d · 收 %d · 清 %d · 覆盖 %d 群" % [
					int(cstatus.get("fed_last_tick", 0)), int(cstatus.get("watered_last_tick", 0)),
					int(cstatus.get("collected_last_tick", 0)), int(cstatus.get("cleaned_last_tick", 0)),
					int(cstatus.get("groups", 0))]))
				var care_power := float(cstatus.get("power_ratio", 1.0))
				if care_power < 0.999:
					info.add_child(_hint("动力 %.0f%%" % (care_power * 100.0)))
				if String(cstatus.get("reason", "")) != "":
					info.add_child(_hint(String(cstatus.get("reason", ""))))
			else:
				var status := SeedDrillService.status(iid)
				info.add_child(_hint("播种：%s · 背包种子 %d · 上次 %d 格" % [
					String(CropManager.get_def(String(status.get("crop_id", ""))).get("name", "未设置")),
					int(status.get("seeds", 0)), int(status.get("planted_last_tick", 0))]))
				if String(status.get("reason", "")) != "":
					info.add_child(_hint(String(status.get("reason", ""))))
				var power_ratio := float(status.get("power_ratio", 1.0))
				if power_ratio < 0.999:
					info.add_child(_hint("动力 %.0f%%" % (power_ratio * 100.0)))
				var cycle := _btn("换作物")
				cycle.pressed.connect(_on_cycle_drill_crop.bind(iid))
				row.add_child(cycle)
	match role:
		"pump":
			var auto_on := WaterNetwork.pump_auto(iid)
			var reason := WaterNetwork.pump_auto_reason(iid)
			var state_text := "运行中" if WaterNetwork.pump_active(iid) else "未运行"
			if auto_on:
				info.add_child(_hint("自动模式：%s%s" % [
					state_text, " · " + reason if reason != "" else ""]))
			else:
				info.add_child(_hint("手动泵：%s · 需在现场按住 E" % state_text))
			var power_ratio := WaterNetwork.pump_power_ratio(iid)
			if power_ratio < 0.999:
				info.add_child(_hint("动力 %.0f%%%s" % [
					power_ratio * 100.0,
					" · " + WaterNetwork.pump_power_reason(iid) if WaterNetwork.pump_power_reason(iid) != "" else ""]))
			var auto_btn := _btn("切到手动" if auto_on else "开启自动")
			auto_btn.pressed.connect(_on_toggle_pump_auto.bind(iid, auto_on))
			row.add_child(auto_btn)
		"tank":
			var st := WaterNetwork.get_device_connection_state(iid)
			info.add_child(_hint("储水 %.2f / %.2f WU · 进水 %s · 出水 %s" % [
				float(st.get("stored_mwu", 0)) / 1000.0,
				float(st.get("capacity_mwu", 0)) / 1000.0,
				"开" if bool(st.get("inlet_open", true)) else "关",
				"开" if bool(st.get("outlet_open", true)) else "关",
			]))
			var inlet := _btn("进水" + ("关" if bool(st.get("inlet_open", true)) else "开"))
			inlet.pressed.connect(func(): _set_tank_switch(iid, "inlet", not bool(st.get("inlet_open", true))))
			row.add_child(inlet)
			var outlet := _btn("出水" + ("关" if bool(st.get("outlet_open", true)) else "开"))
			outlet.pressed.connect(func(): _set_tank_switch(iid, "outlet", not bool(st.get("outlet_open", true))))
			row.add_child(outlet)
		"sprinkler":
			var cells: Array = WaterNetwork.coverage_cells(inst)
			info.add_child(_hint("覆盖 %d 格 · 朝向 %s" % [cells.size(), _orientation_name(inst.orientation)]))
			var rot := _btn("旋转")
			rot.pressed.connect(func(): _rotate_sprinkler(iid))
			row.add_child(rot)
		"pipe":
			info.add_child(_hint("管道不储水，只负责连通。"))
		"valve":
			var open := WaterNetwork.valve_open(iid)
			info.add_child(_hint("水阀：%s · %s" % [
				"开启" if open else "关闭",
				"已接入水网" if nid != "" else "已隔断（开关仍可用）",
			]))
			var toggle := _btn("关闭" if open else "打开")
			toggle.pressed.connect(func(): _set_valve_open(iid, not open))
			row.add_child(toggle)
	var del := _btn("确认拆除" if pending_demolish == inst.instance_id else "拆除")
	del.pressed.connect(func(): _request_demolish(iid))
	row.add_child(del)
	return row


func _network_card(snap: Dictionary) -> Control:
	var card := PanelContainer.new()
	card.theme_type_variation = "SlotCard"
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	card.add_child(box)
	box.add_child(_label("网络 %s" % _short_network(String(snap.get("network_id", ""))), 16))
	box.add_child(_hint("泵 %d · 箱 %d · 喷 %d · 阀 %d · 管 %d · 成员 %d" % [
		int(snap.get("pump_count", 0)), int(snap.get("tank_count", 0)),
		int(snap.get("sprinkler_count", 0)), int(snap.get("valve_count", 0)),
		int(snap.get("pipe_count", 0)), int(snap.get("member_count", 0)),
	]))
	var delta := int(snap.get("conservation_delta_mwu", 0))
	box.add_child(_hint("储水 %.2f/%.2f WU · 需求 %.1f · 实灌 %.1f · 溢流 %.1f · 守恒Δ %d mWU" % [
		float(snap.get("tank_stored_mwu", 0)) / 1000.0,
		float(snap.get("tank_capacity_mwu", 0)) / 1000.0,
		float(snap.get("demand_mwu", 0)) / 1000.0,
		float(snap.get("accepted_mwu", 0)) / 1000.0,
		float(snap.get("overflow_mwu", 0)) / 1000.0,
		delta,
	]))
	return card


func _set_tank_switch(instance_id: String, which: String, value: bool) -> void:
	var cmd := "set_tank_inlet" if which == "inlet" else "set_tank_outlet"
	var res: Dictionary = WaterNetwork.command_device(instance_id, cmd, {"open": value})
	if not bool(res.get("ok", false)):
		GameManager.notify(String(res.get("message", "水箱开关失败")))
		return
	_rebuild()


func _set_valve_open(instance_id: String, value: bool) -> void:
	var res: Dictionary = WaterNetwork.command_device(instance_id, "set_valve_open", {"open": value})
	if not bool(res.get("ok", false)):
		GameManager.notify(String(res.get("message", "水阀开关失败")))
		return
	_rebuild()


func _rotate_sprinkler(instance_id: String) -> void:
	var res: Dictionary = WaterNetwork.command_device(instance_id, "rotate_sprinkler", {"delta": 1})
	if not bool(res.get("ok", false)):
		GameManager.notify(String(res.get("message", "旋转失败")))
		return
	_rebuild()


func _request_demolish(instance_id: String) -> void:
	if pending_demolish != instance_id:
		pending_demolish = instance_id
		GameManager.notify("再次点击“确认拆除”才会拆除并退还材料")
		_rebuild()
		return
	pending_demolish = ""
	var res := FacilityBuildService.demolish(instance_id)
	if bool(res.get("ok", false)):
		GameManager.notify("已拆除设施并退还材料")
		_rebuild()
	else:
		GameManager.notify(String(res.get("message", "拆除失败")))


func _cost_text(cost: Dictionary) -> String:
	var parts: Array = []
	for item_id in cost.keys():
		parts.append("%s×%d" % [InventoryManager.item_name(String(item_id)), int(cost[item_id])])
	return "、".join(PackedStringArray(parts)) if not parts.is_empty() else "无"


func _short_network(nid: String) -> String:
	if nid.length() <= 16:
		return nid
	return nid.substr(0, 6) + "…" + nid.substr(nid.length() - 4)


func _orientation_name(o: int) -> String:
	match FacilityInstance.normalize_orientation(o):
		0: return "北"
		1: return "东"
		2: return "南"
		_: return "西"

## 装修（KX-1b 的落地形态）：不做自由拖拽，改成"清单 + 收起"。
## 屋内家具本来就能在背包里点「摆到房间」，这里补上另一半——
## 摆错了能收回来，改动立刻生效，不用回存档找后悔药。
func _build_furniture() -> void:
	if not GameManager.is_inside() or GameManager.interior == null:
		title.text = "屋内家具"
		body.add_child(_hint("得先进屋。走到农舍或仓库门口按 E。"))
		return
	var room := String(GameManager.interior.get("building_id"))
	title.text = "屋内家具 · %s" % room
	var list: Array = RoomStateManager.furniture_in(room)
	var decorating := bool(GameManager.interior.get("decorate_mode"))

	# 装修模式开着的时候，面板直接变成"操作台"：说明当前拿着什么、往哪转、怎么退出
	if decorating:
		var cur := String(GameManager.interior.get("decorate_item"))
		var rot := int(GameManager.interior.get("decorate_rot"))
		var sz := RoomStateManager.furniture_size(cur, rot)
		body.add_child(_hint("装修中：%s（%d×%d）。走一步就是换格子，按 A 落地，按 R 转向。" % [
			InventoryManager.item_name(cur), sz.x, sz.y]))
		var row0 := HBoxContainer.new()
		var rotb := _btn("转向")
		rotb.pressed.connect(func() -> void:
			var rr: Dictionary = GameManager.interior.call("rotate_decorate")
			GameManager.notify(String(rr.get("message", "")))
			_rebuild())
		row0.add_child(rotb)
		var stopb := _btn("退出装修")
		stopb.pressed.connect(func() -> void:
			GameManager.interior.call("exit_decorate")
			GameManager.notify("退出装修模式")
			_rebuild())
		row0.add_child(stopb)
		var putb := _btn("就摆这格")
		putb.pressed.connect(func() -> void:
			var res: Dictionary = GameManager.interior.call("decorate_confirm")
			GameManager.notify(String(res.get("message", "")))
			_rebuild())
		row0.add_child(putb)
		body.add_child(row0)
		body.add_child(HSeparator.new())

	body.add_child(_hint("按格子装修：下面挑一件（背包里得有），进屋走动选位置，A 放置、R 转向、Esc 退出。已摆 %d 件。" % list.size()))

	# 背包里的家具 = 可摆清单；没有的显示"缺货"，别让人点了没反应
	var own: Array = []
	for entry in InventoryManager.list_bag():
		# list_container 的 entry 里 id 在顶层，def 里没有 id 字段
		var did := String(entry.get("id", ""))
		if RoomStateManager.is_furniture(did):
			own.append({"id": did, "count": int(entry.get("count", 0))})
	var sc := _make_scroll()
	if own.is_empty():
		sc.add_child(_hint("背包里没有可摆的家具。家具店和工坊能买到木凳、桌床这些。"))
	for e in own:
		var fid := String(e["id"])
		var cnt := int(e["count"])
		var row := HBoxContainer.new()
		var icon := TextureRect.new()
		icon.texture = host.call("icon_for_item", fid)
		icon.custom_minimum_size = Vector2(34, 34)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		row.add_child(icon)
		var sz := RoomStateManager.furniture_size(fid, 0)
		var nl := _label("%s ×%d（%d×%d）" % [InventoryManager.item_name(fid), cnt, sz.x, sz.y])
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(nl)
		var go := _btn("装修")
		go.pressed.connect(func() -> void:
			var r: Dictionary = GameManager.interior.call("enter_decorate", fid)
			GameManager.notify(String(r.get("message", "")))
			close())   # 关面板才能走动选格子
		row.add_child(go)
		sc.add_child(row)

	body.add_child(_hint("已经摆好的（点「搬走」收回背包，点名字选中重新装修）："))
	for raw in list:
		var f: Dictionary = raw
		var item_id := String(f.get("item", ""))
		var cell_arr: Array = f.get("cell", [0, 0])
		var cell := Vector2i(int(cell_arr[0]), int(cell_arr[1]))
		var frot := int(f.get("rot", 0))
		var row := HBoxContainer.new()
		var icon := TextureRect.new()
		icon.texture = host.call("icon_for_item", item_id)
		icon.custom_minimum_size = Vector2(34, 34)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		row.add_child(icon)
		var nl := _label("%s · (%d,%d)%s" % [InventoryManager.item_name(item_id), cell.x, cell.y,
			" 竖放" if frot % 2 == 1 else ""])
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(nl)
		var back := _btn("搬走")
		back.pressed.connect(func() -> void:
			var r := RoomStateManager.remove_furniture(room, cell)
			GameManager.notify(String(r.get("message", "")))
			_rebuild())
		row.add_child(back)
		sc.add_child(row)


func _build_pause() -> void:
	title.text = "暂停菜单"
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	body.add_child(v)

	v.add_child(_btn_wide("继续游戏", close))
	v.add_child(_btn_wide("屋内家具布局", func(): open("furniture")))
	v.add_child(_btn_wide("存档管理", func(): open("save")))
	v.add_child(_btn_wide("设置", func(): open("settings")))
	v.add_child(_btn_wide("触屏操作：%s" % ("开" if GameManager.touch_mode else "关"), func():
		GameManager.touch_mode = not GameManager.touch_mode
		if host.has_method("set_touch_mode"):
			host.call("set_touch_mode", GameManager.touch_mode)
		_rebuild()))
	v.add_child(_btn_wide("时间倍速：%s" % TimeManager.get_speed_name(), func():
		TimeManager.cycle_speed()
		host.call("update_hud")
		_rebuild()))
	v.add_child(_btn_wide("退出游戏", func(): get_tree().quit()))
	v.add_child(HSeparator.new())
	v.add_child(_hint("WASD 移动 · 左键使用工具 · E 互动 · 1-4 切换工具 · Tab 背包 · M 地图 · Esc 暂停 · F5 快速保存 / F9 快速读取"))


func _ensure_file_dialogs() -> void:
	if export_dialog == null:
		export_dialog = FileDialog.new()
		export_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
		export_dialog.access = FileDialog.ACCESS_FILESYSTEM
		export_dialog.use_native_dialog = true
		export_dialog.add_filter("*.fcsave", "沃野纪事存档")
		export_dialog.file_selected.connect(_on_export_path_selected)
		add_child(export_dialog)
	if import_dialog == null:
		import_dialog = FileDialog.new()
		import_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		import_dialog.access = FileDialog.ACCESS_FILESYSTEM
		import_dialog.use_native_dialog = true
		import_dialog.add_filter("*.fcsave", "沃野纪事存档")
		import_dialog.file_selected.connect(_on_import_path_selected)
		add_child(import_dialog)


func _build_save() -> void:
	title.text = "存档管理"
	_ensure_file_dialogs()
	var v := _make_scroll()
	v.add_child(_hint("自动存档在槽位 0，每天清晨写入；槽位 1–3 为手动存档。读取前会校验版本、结构与完整性，失败不会覆盖原文件。"))

	if not pending_import.is_empty():
		v.add_child(_section("导入预览 · 待确认"))
		var pv: Dictionary = pending_import.get("preview", {})
		v.add_child(_label("来源：%s" % String(pending_import.get("file_name", "存档文件"))))
		v.add_child(_label("存档内容：%s · %s" % [String(pv.get("date", "?")), EconomyManager.format_money(int(pv.get("money", 0)))]))
		var target := int(pending_import.get("target_slot", 1))
		v.add_child(_label("将写入：%s" % ("自动存档（槽位 0）" if target == 0 else "存档 %d" % target)))
		if bool(pv.get("will_migrate", false)):
			v.add_child(_hint("该存档来自旧版本（v%d），导入时会自动迁移到当前 v%d。" % [int(pv.get("from_version", 0)), SaveManager.SAVE_VERSION]))
		if bool(pv.get("preview_mismatch", false)):
			v.add_child(_hint("注意：文件清单里的摘要与存档内容不一致，已按真实内容显示。"))
		var exists := bool((SaveManager.slot_info(target)).get("exists", false))
		if exists:
			v.add_child(_hint("目标槽位已有存档：导入前会自动建立可验证备份，备份失败则中止。"))
		var rowi := HBoxContainer.new()
		var okb := _btn("确认导入")
		okb.pressed.connect(func(): _do_import(true))
		rowi.add_child(okb)
		var nob := _btn("取消")
		nob.pressed.connect(func():
			pending_import = {}
			_rebuild())
		rowi.add_child(nob)
		v.add_child(rowi)
		v.add_child(HSeparator.new())

	for slot in SaveManager.SLOT_COUNT:
		var info := SaveManager.slot_info(slot)
		var card := PanelContainer.new()
		var cv := VBoxContainer.new()
		card.add_child(cv)
		var head := HBoxContainer.new()
		var nm := _label(String(info.get("name", "存档")), 20)
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(nm)
		if info.get("exists", false) and not info.get("corrupt", false):
			head.add_child(_label("%s" % String(info.get("saved_at", "")), 13))
		cv.add_child(head)
		var desc := "空槽位 · 可保存"
		if info.get("exists", false):
			if info.get("corrupt", false):
				desc = "存档损坏（%s），原文件已保留" % String(info.get("code", ""))
			else:
				desc = "%s · %s · 存档版本 v%d" % [String(info.get("date", "?")), EconomyManager.format_money(int(info.get("money", 0))), int(info.get("version", 0))]
		cv.add_child(_label(desc, 15))
		if pending_delete_slot == slot:
			cv.add_child(_hint("删除后该槽位存档与备份都会移除，无法恢复。"))
			var cd := HBoxContainer.new()
			var yes := _btn("确认删除")
			yes.pressed.connect(func():
				SaveManager.delete_slot(slot)
				pending_delete_slot = -1
				_rebuild())
			cd.add_child(yes)
			var no := _btn("取消")
			no.pressed.connect(func():
				pending_delete_slot = -1
				_rebuild())
			cd.add_child(no)
			cv.add_child(cd)
		else:
			var btnrow := HBoxContainer.new()
			if slot != 0:
				var sb := _btn("保存到此槽")
				sb.pressed.connect(_on_save_slot.bind(slot))
				btnrow.add_child(sb)
			if info.get("exists", false) and not info.get("corrupt", false):
				var lb := _btn("读取")
				lb.pressed.connect(_on_load_slot.bind(slot))
				btnrow.add_child(lb)
				var eb := _btn("导出 .fcsave")
				eb.pressed.connect(func():
					pending_export_slot = slot
					export_dialog.current_file = "field_chronicles_%s_%s.fcsave" % ["auto" if slot == 0 else str(slot), TimeManager.get_date_string().replace(" ", "_")]
					export_dialog.popup_centered_ratio(0.7))
				btnrow.add_child(eb)
				var db := _btn("删除")
				db.pressed.connect(func():
					if SettingsManager.get_bool("gameplay.confirm_destructive"):
						pending_delete_slot = slot
						_rebuild()
					else:
						SaveManager.delete_slot(slot)
						AudioManager.play_ui("ui.error")
						_rebuild())
				btnrow.add_child(db)
			cv.add_child(btnrow)
		v.add_child(card)

	v.add_child(HSeparator.new())
	var imp := _btn_wide("导入存档文件（.fcsave）", func(): import_dialog.popup_centered_ratio(0.7))
	v.add_child(imp)
	v.add_child(_hint("导入只写入目标槽位，不会立刻改变当前世界；导入完成后请点该槽位的「读取」。槽位 0 为自动存档，导入需额外确认。"))

	v.add_child(HSeparator.new())
	if pending_make_demo:
		v.add_child(_section("确认覆盖槽位 1"))
		v.add_child(_hint("槽位 1 现有存档会被覆盖（旧档仍可用 .fcsave 备份）。声望会一并写入账号档案。"))
		var crow := HBoxContainer.new()
		var dby := _btn("确认生成")
		dby.pressed.connect(_on_make_demo_save)
		crow.add_child(dby)
		var dbn := _btn("取消")
		dbn.pressed.connect(func():
			pending_make_demo = false
			_rebuild())
		crow.add_child(dbn)
		v.add_child(crow)
	else:
		var demo := _btn_wide("生成演示存档（满声望 · 满资金 · 牛羊鱼齐备）", func():
			pending_make_demo = true
			_rebuild())
		v.add_child(demo)
		v.add_child(_hint("写入槽位 1，并同时把声望提到 10 级「乡野传奇」、解锁两套外观。生成后点槽位 1 的「读取」即可开局。"))


func _on_make_demo_save() -> void:
	pending_make_demo = false
	var b: RefCounted = load("res://scripts/core/demo_save_builder.gd").new()
	var r: Dictionary = b.build(1)
	if not bool(r.get("ok", false)):
		GameManager.notify("生成失败：%s" % String(r.get("message", "")))
		AudioManager.play_ui("ui.error")
		_rebuild()
		return
	# 构建过程会重置内存里的世界，所以生成后立刻切到这份存档，
	# 避免玩家看到"田没了但存档还在"的中间态。
	AudioManager.play_ui("ui.confirm")
	_on_load_slot(1)
	GameManager.notify("已载入演示存档：满声望 · 满资金 · 牛羊鱼齐备")


func _on_export_path_selected(path: String) -> void:
	if pending_export_slot < 0:
		return
	var r := SaveTransferService.export_slot_to_file(pending_export_slot, path, false)
	pending_export_slot = -1
	if r.get("ok", false):
		GameManager.notify("已导出到 %s" % path)
		AudioManager.play_ui("ui.confirm")
	else:
		GameManager.notify("导出失败：%s" % String(r.get("message", "")))
		AudioManager.play_ui("ui.error")
	_rebuild()


func _on_import_path_selected(path: String) -> void:
	var r := SaveTransferService.inspect_file(path)
	if not r.get("ok", false):
		GameManager.notify("无法导入：%s" % String(r.get("message", "")))
		AudioManager.play_ui("ui.error")
		return
	var target := 1
	pending_import = {"path": path, "file_name": path.get_file(), "preview": r.get("preview", {}), "target_slot": target}
	AudioManager.play_ui("ui.confirm")
	_rebuild()


func _do_import(confirmed: bool) -> void:
	if pending_import.is_empty():
		return
	var r := SaveTransferService.import_file(String(pending_import["path"]), int(pending_import["target_slot"]),
		{"require_confirm": true, "confirm_overwrite": confirmed, "confirm_auto_slot": confirmed})
	if r.get("ok", false):
		GameManager.notify(String(r.get("message", "导入完成")))
		AudioManager.play_ui("ui.confirm")
		pending_import = {}
	else:
		if String(r.get("code", "")) == SaveTransferService.CODE_NEEDS_CONFIRM:
			pending_import["needs_confirm"] = true
			_rebuild()
			return
		GameManager.notify("导入失败：%s" % String(r.get("message", "")))
		AudioManager.play_ui("ui.error")
	_rebuild()


# ---------------------------------------------------------------- 设置中心（SET-2）
func _build_settings() -> void:
	title.text = "游戏设置"
	var tabs := HBoxContainer.new()
	body.add_child(tabs)
	for cat in SettingsManager.categories():
		var cid := String(cat.get("id", ""))
		var b := _btn(String(cat.get("label", cid)))
		b.toggle_mode = true
		b.button_pressed = cid == settings_tab
		b.pressed.connect(func():
			settings_tab = cid
			_rebuild())
		tabs.add_child(b)
	var v := _make_scroll()
	var any := false
	for def in SettingsManager.entries_of(settings_tab):
		any = true
		v.add_child(_setting_row(def))
	if not any:
		v.add_child(_hint("这个分类暂时没有可调项。"))
	v.add_child(HSeparator.new())
	var foot := HBoxContainer.new()
	var reset := _btn("恢复默认")
	reset.pressed.connect(func():
		var r := SettingsManager.reset_defaults()
		GameManager.notify("已恢复默认设置" if r.get("ok", false) else "恢复默认失败：%s" % String(r.get("message", "")))
		_rebuild())
	foot.add_child(reset)
	var saveb := _btn("保存设置")
	saveb.pressed.connect(func():
		var r := SettingsManager.save_settings()
		GameManager.notify("设置已保存" if r.get("ok", false) else "设置保存失败：%s" % String(r.get("message", "")))
		if r.get("ok", false):
			AudioManager.play_ui("ui.confirm"))
	foot.add_child(saveb)
	v.add_child(foot)
	v.add_child(_hint("设置保存在 user://settings.cfg，与任何存档槽位完全分离：导入、读取、删除存档都不会改动本机设置。滑杆拖动即时生效，松手才写盘。"))


func _setting_row(def: Dictionary) -> Control:
	var id := String(def.get("id", ""))
	var row := VBoxContainer.new()
	var head := HBoxContainer.new()
	var nm := _label(String(def.get("label", id)), 17)
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(nm)
	var support := String(def.get("support", "supported"))
	var kind := String(def.get("type", "bool"))
	if support != "supported":
		head.add_child(_label("当前平台不可用", 13))
		row.add_child(head)
		if String(def.get("note", "")) != "":
			row.add_child(_hint(String(def.get("note", ""))))
		return row
	# float 滑杆；int 也走滑杆（step=1，档位可带文字选项），不再被误渲染成开关
	if kind == "float" or kind == "int":
		var val := _label(_fmt_setting(id), 15)
		val.custom_minimum_size = Vector2(52, 0)
		head.add_child(val)
		row.add_child(head)
		var slider := HSlider.new()
		slider.min_value = float(def.get("min", 0.0))
		slider.max_value = float(def.get("max", 1.0))
		slider.step = 1.0 if kind == "int" else float(def.get("step", 0.01))
		slider.value = float(SettingsManager.get_value(id))
		slider.custom_minimum_size = Vector2(0, 26)
		slider.value_changed.connect(func(x: float):
			if kind == "int":
				SettingsManager.set_value(id, int(round(x)), true)
			else:
				SettingsManager.set_value(id, x, true)
			val.text = _fmt_setting(id))
		slider.drag_ended.connect(func(_changed: bool):
			SettingsManager.save_settings())
		row.add_child(slider)
		if kind == "int":
			var opts: Array = def.get("options", [])
			if not opts.is_empty():
				row.add_child(_hint("档位：%s" % " / ".join(opts.map(func(o: Variant) -> String: return String(o)))))
	else:
		var cb := CheckButton.new()
		cb.button_pressed = SettingsManager.get_bool(id)
		cb.text = "开启" if cb.button_pressed else "关闭"
		cb.toggled.connect(func(on: bool):
			cb.text = "开启" if on else "关闭"
			SettingsManager.set_value(id, on, true)
			SettingsManager.save_settings()
			AudioManager.play_ui("ui.toggle"))
		head.add_child(cb)
		row.add_child(head)
	if String(def.get("note", "")) != "":
		row.add_child(_hint(String(def.get("note", ""))))
	return row


## 空状态：缺图时用现有纸签纹理占位，说明文字始终可读
func _empty_state(headline: String, detail: String) -> Control:
	var panel := PanelContainer.new()
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	panel.add_child(v)
	var art := TextureRect.new()
	var tex := load("res://art/ui_slot.png") as Texture2D
	if tex != null:
		art.texture = tex
	art.custom_minimum_size = Vector2(140, 96)
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art.modulate = Color(1, 1, 1, 0.55)
	v.add_child(art)
	var h := _label(headline, 19)
	h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(h)
	var d := _hint(detail)
	d.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(d)
	return panel


func _fmt_setting(id: String) -> String:
	var d := SettingsManager.def_of(id)
	if String(d.get("type", "")) == "int":
		var opts: Array = d.get("options", [])
		var v := int(SettingsManager.get_value(id))
		if not opts.is_empty():
			return String(opts[clampi(v, 0, opts.size() - 1)])
		return str(v)
	return "%d%%" % int(round(SettingsManager.get_float(id) * 100.0))


# ---------------------------------------------------------------- 回调
func _on_store(item_id: String, count: int) -> void:
	var moved := InventoryManager.store_to_warehouse(item_id, count)
	if moved > 0:
		GameManager.notify("存入仓库 %s x%d" % [InventoryManager.item_name(item_id), moved])
	_rebuild()


func _on_take(item_id: String, count: int) -> void:
	var moved := InventoryManager.take_from_warehouse(item_id, count)
	if moved > 0:
		GameManager.notify("取出 %s x%d" % [InventoryManager.item_name(item_id), moved])
	_rebuild()


func _on_sell(item_id: String, count: int) -> void:
	MarketManager.sell(item_id, count)
	host.call("update_hud")
	_rebuild()


func _on_buy(crop_id: String, count: int) -> void:
	MarketManager.buy(CropManager.get_seed_item(crop_id), count)
	host.call("update_hud")
	_rebuild()


func _on_buy_item(item_id: String, count: int) -> void:
	MarketManager.buy(item_id, count)
	host.call("update_hud")
	_rebuild()


## 行情板：今日报价、库存与收购订单（订单交付只在这里和面板按钮走同一条事务）
func _build_market_cart(v: VBoxContainer) -> void:
	v.add_child(HSeparator.new())
	var side_name := "买入" if _market_cart_side == "buy" else "出售"
	v.add_child(_section("批量交易车 · %s" % side_name))
	if _market_cart.is_empty():
		v.add_child(_hint("在商品行点“加入批次”，可把不同商品放进同一笔交易；每个商品数量可单独调整。"))
		return
	var items: Array = []
	for raw_id in _market_cart.keys():
		items.append({"id": String(raw_id), "qty": int(_market_cart[raw_id])})
	var preview := MarketManager.preview_batch(items, _market_cart_side)
	var by_id: Dictionary = {}
	for raw_line in preview.get("lines", []):
		var line: Dictionary = raw_line
		by_id[String(line.get("id", ""))] = line
	for raw_id2 in _market_cart.keys():
		var iid := String(raw_id2)
		var qty := int(_market_cart[iid])
		var row := HBoxContainer.new()
		var nm := _label("%s ×%d" % [InventoryManager.item_name(iid), qty])
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(nm)
		if by_id.has(iid):
			var ln: Dictionary = by_id[iid]
			row.add_child(_label("%s / 件 · 小计 %s" % [
				EconomyManager.format_money(int(ln.get("unit", 0))),
				EconomyManager.format_money(int(ln.get("total", 0)))]))
		var minus := _btn("-1")
		minus.pressed.connect(_on_market_cart_adjust.bind(iid, -1))
		row.add_child(minus)
		var plus := _btn("+1")
		plus.pressed.connect(_on_market_cart_adjust.bind(iid, 1))
		row.add_child(plus)
		var rm := _btn("移除")
		rm.pressed.connect(_on_market_cart_remove.bind(iid))
		row.add_child(rm)
		v.add_child(row)
	if bool(preview.get("ok", false)):
		v.add_child(_hint("共 %d 种 / %d 件，合计 %s。提交前会按同一份报价重新校验资金、库存与背包。" % [
			int(preview.get("item_count", 0)), int(preview.get("total_qty", 0)),
			EconomyManager.format_money(int(preview.get("total", 0)))]))
	else:
		v.add_child(_hint("当前不能提交：%s" % String(preview.get("message", "预检失败"))))
	var actions := HBoxContainer.new()
	var commit := _btn("提交批量%s" % side_name)
	commit.disabled = not bool(preview.get("ok", false))
	commit.pressed.connect(_on_market_cart_commit)
	actions.add_child(commit)
	var clear := _btn("清空交易车")
	clear.pressed.connect(_on_market_cart_clear)
	actions.add_child(clear)
	v.add_child(actions)


func _market_cart_touch() -> void:
	_market_cart_token = "cart_%d_%d" % [Time.get_ticks_msec(), randi() % 100000]


func _on_market_cart_add(item_id: String, qty: int, side: String) -> void:
	if qty <= 0:
		return
	if not _market_cart.is_empty() and side != _market_cart_side:
		_market_cart.clear()
		GameManager.notify("买入与出售不能混在同一笔批次，已切换为%s" % ("买入" if side == "buy" else "出售"))
	_market_cart_side = side
	_market_cart[item_id] = int(_market_cart.get(item_id, 0)) + qty
	_market_cart_touch()
	_rebuild()


func _on_market_cart_adjust(item_id: String, delta: int) -> void:
	var next := int(_market_cart.get(item_id, 0)) + delta
	if next <= 0:
		_market_cart.erase(item_id)
	else:
		_market_cart[item_id] = next
	_market_cart_touch()
	_rebuild()


func _on_market_cart_remove(item_id: String) -> void:
	_market_cart.erase(item_id)
	_market_cart_touch()
	_rebuild()


func _on_market_cart_clear() -> void:
	_market_cart.clear()
	_market_cart_token = ""
	_rebuild()


func _on_market_cart_commit() -> void:
	var items: Array = []
	for raw_id in _market_cart.keys():
		items.append({"id": String(raw_id), "qty": int(_market_cart[raw_id])})
	if items.is_empty():
		return
	var res: Dictionary
	if _market_cart_side == "buy":
		res = MarketManager.buy_batch(items, _market_cart_token)
	else:
		res = MarketManager.sell_batch(items, _market_cart_token)
	if bool(res.get("ok", false)):
		_market_cart.clear()
		_market_cart_token = ""
		_rebuild()
	else:
		GameManager.notify(String(res.get("message", "批量交易失败")))
		_rebuild()


func _build_market() -> void:
	title.text = "行情与收购 · %s · 资金 %s" % [MarketManager.shop_name, EconomyManager.format_money()]
	var v := _make_scroll()
	var shop_ids := MarketManager.shop_ids()
	if shop_ids.size() > 1:
		var tabs := HBoxContainer.new()
		for sid in shop_ids:
			var tb := _btn(MarketManager.shop_label(String(sid)))
			tb.toggle_mode = true
			tb.button_pressed = String(sid) == MarketManager.shop_id
			tb.pressed.connect(_on_select_shop.bind(String(sid)))
			tabs.add_child(tb)
		v.add_child(tabs)
	var narrow := get_viewport_rect().size.x < 820
	var st := MarketManager.shop_status()
	var status_text := "营业中" if bool(st.get("open", false)) else MarketManager.next_open_text()
	v.add_child(_section("商户状态 · %s（%s）" % [status_text, String(st.get("profile_id", "")) if String(st.get("profile_id", "")) != "" else "未配置营业时间"]))
	v.add_child(_hint("当班雇员 %d 人 · 工资已付 %s / 未付 %s" % [int(st.get("on_duty", 0)),
		EconomyManager.format_money(int(MarketManager.wage_report().get("paid_total", 0))),
		EconomyManager.format_money(int(MarketManager.wage_report().get("unpaid_total", 0)))]))
	if not bool(st.get("open", true)):
		v.add_child(_hint("闭店期间不能提交买卖；内部合同与补货结算不因闭店中断。"))
	var cat_set := {}
	for iid0 in MarketManager.shop_items():
		var ce := EconomyManager.catalog_entry(String(iid0))
		var cat0 := String(ce.get("category", ""))
		if cat0 != "":
			cat_set[cat0] = true
	for entry0 in InventoryManager.list_bag():
		var ce2 := EconomyManager.catalog_entry(String((entry0 as Dictionary).get("id", "")))
		var cat2 := String(ce2.get("category", ""))
		if cat2 != "":
			cat_set[cat2] = true
	var cat_order := ["seed", "produce", "crafted", "tools", "furniture", "special"]
	_market_cat_ids = [""]
	var filter_row := HBoxContainer.new()
	var opt := OptionButton.new()
	opt.add_item("全部分类", 0)
	var sel := 0
	for cat in cat_order:
		if not cat_set.has(cat):
			continue
		_market_cat_ids.append(String(cat))
		opt.add_item(String(MARKET_CATEGORY_NAMES.get(cat, cat)), _market_cat_ids.size() - 1)
		if String(cat) == _market_category:
			sel = _market_cat_ids.size() - 1
	opt.selected = sel
	opt.item_selected.connect(_on_market_category)
	filter_row.add_child(opt)
	var qty_label := _label("数量")
	filter_row.add_child(qty_label)
	var qty_box := SpinBox.new()
	qty_box.min_value = 1
	qty_box.max_value = 99
	qty_box.step = 1
	qty_box.value = _market_qty
	qty_box.value_changed.connect(_on_market_qty)
	filter_row.add_child(qty_box)
	v.add_child(filter_row)
	if _market_category != "":
		v.add_child(_hint("当前筛选：%s；切换分类不会清空数量。" % String(MARKET_CATEGORY_NAMES.get(_market_category, _market_category))))
	_build_market_cart(v)

	if not MarketManager.is_buyer_shop():
		v.add_child(_section("今日行情 · %s（%s）" % [MarketManager.shop_name, TimeManager.get_date_string()]))
		var shown := 0
		for item_id in MarketManager.shop_items():
			var iid := String(item_id)
			if not _market_matches(iid):
				continue
			shown += 1
			var q := MarketManager.quote(iid, 1, "buy")
			var sold_out := MarketManager.is_sold_out(iid)
			if narrow:
				var card := VBoxContainer.new()
				var top := HBoxContainer.new()
				var icon0 := _market_icon(iid)
				top.add_child(icon0)
				var nm0 := _label(InventoryManager.item_name(iid))
				nm0.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				top.add_child(nm0)
				top.add_child(_label("%s · %s" % [EconomyManager.format_money(int(q.get("unit", 0))), MarketManager.stock_text(iid)]))
				card.add_child(top)
				var acts := HBoxContainer.new()
				var b0 := _btn("售罄" if sold_out else "买 %d" % _market_qty)
				b0.disabled = sold_out
				b0.pressed.connect(_on_buy_item.bind(iid, _market_qty))
				acts.add_child(b0)
				var cb0 := _btn("加入批次")
				cb0.disabled = sold_out
				cb0.pressed.connect(_on_market_cart_add.bind(iid, _market_qty, "buy"))
				acts.add_child(cb0)
				var hb := _btn("历史")
				hb.pressed.connect(_on_market_history.bind(iid))
				acts.add_child(hb)
				card.add_child(acts)
				v.add_child(card)
			else:
				var row := HBoxContainer.new()
				row.add_child(_market_icon(iid))
				var nm := _label(InventoryManager.item_name(iid))
				nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				row.add_child(nm)
				row.add_child(_label("%s · %s" % [EconomyManager.format_money(int(q.get("unit", 0))), MarketManager.stock_text(iid)]))
				var b := _btn("售罄" if sold_out else "买 %d" % _market_qty)
				b.disabled = sold_out
				b.pressed.connect(_on_buy_item.bind(iid, _market_qty))
				row.add_child(b)
				var cb := _btn("加入批次")
				cb.disabled = sold_out
				cb.pressed.connect(_on_market_cart_add.bind(iid, _market_qty, "buy"))
				row.add_child(cb)
				var hb2 := _btn("历史")
				hb2.pressed.connect(_on_market_history.bind(iid))
				row.add_child(hb2)
				v.add_child(row)
		if shown == 0:
			v.add_child(_hint("这个分类下暂时没有商品。"))
			var clear := _btn("清除筛选")
			clear.pressed.connect(_on_market_clear_filter)
			v.add_child(clear)
		v.add_child(_hint("报价 = 基准价 × 季节 × 供需 × 当日浮动，%d 分钟一档；库存每天清晨补货，售罄要等明天。" % EconomyManager.QUOTE_TTL_MINUTES))

	v.add_child(HSeparator.new())
	v.add_child(_section("出售背包"))
	var sellable := 0
	for entry in InventoryManager.list_bag():
		var row_bag: Dictionary = entry
		var iid_sell := String(row_bag.get("id", ""))
		var have_sell := int(row_bag.get("count", 0))
		if iid_sell == "" or have_sell <= 0:
			continue
		if not EconomyManager.is_tradeable(iid_sell, "sell"):
			continue
		if not _market_matches(iid_sell):
			continue
		var qs := MarketManager.quote(iid_sell, 1, "sell")
		if not bool(qs.get("ok", false)):
			continue
		sellable += 1
		var rs := HBoxContainer.new()
		var ns := _label("%s ×%d" % [InventoryManager.item_name(iid_sell), have_sell])
		ns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rs.add_child(ns)
		rs.add_child(_label(EconomyManager.format_money(int(qs.get("unit", 0)))))
		var sb := _btn("卖 %d" % _market_qty)
		sb.pressed.connect(_on_sell_item.bind(iid_sell, _market_qty))
		rs.add_child(sb)
		var scb := _btn("加入批次")
		scb.pressed.connect(_on_market_cart_add.bind(iid_sell, _market_qty, "sell"))
		rs.add_child(scb)
		v.add_child(rs)
	if sellable == 0:
		v.add_child(_hint("背包里暂时没有可出售的农产品或加工品。"))
	v.add_child(_hint("出售与柜台共用同一份报价和事务；背包不足整笔失败，不产生部分交易。"))

	v.add_child(HSeparator.new())
	var view := MarketManager.orders_view()
	v.add_child(_section("进行中的收购订单"))
	var act: Array = view["active"]
	if act.is_empty():
		v.add_child(_hint("现在没有接下的订单。"))
	for o in act:
		var od: Dictionary = o
		var r1 := HBoxContainer.new()
		var t1 := _label("%s · %s x%d" % [String(od["title"]), String(od["item_name"]), int(od["need"])])
		t1.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		r1.add_child(t1)
		r1.add_child(_label("进度 %d/%d · 剩 %d 份 · %d 天" % [int(od["delivered"]), int(od["need"]),
			int(od["remaining"]), int(od["days_left"])]))
		var p1 := _btn("交 1")
		p1.disabled = int(od["remaining"]) <= 0 or int(od["have"]) < 1
		p1.pressed.connect(_on_deliver_order.bind(String(od["id"]), 1))
		r1.add_child(p1)
		var db := _btn("交完")
		db.disabled = not bool(od["ready"])
		db.pressed.connect(_on_deliver_order.bind(String(od["id"]), 0))
		r1.add_child(db)
		var cb := _btn("取消")
		cb.pressed.connect(_on_cancel_order.bind(String(od["id"])))
		r1.add_child(cb)
		v.add_child(r1)

	v.add_child(_section("可接的收购订单（进行中 %d/%d）" % [int(view["active_count"]), int(view["limit"])]))
	var av: Array = view["available"]
	if bool(view["full"]):
		v.add_child(_hint("手上已有 %d 单没交完（上限 %d）：交完或取消一单之后才能接新单。" % [
			int(view["active_count"]), int(view["limit"])]))
	if av.is_empty():
		v.add_child(_hint("今天的收购单都接完了，明天再来看看。"))
	for o in av:
		var od2: Dictionary = o
		var r2 := HBoxContainer.new()
		var t2 := _label("%s · %s x%d" % [String(od2["title"]), String(od2["item_name"]), int(od2["need"])])
		t2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		r2.add_child(t2)
		r2.add_child(_label("报酬 %s · %d 天内" % [EconomyManager.format_money(int(od2["reward"])), int(od2["days"])]))
		var oid2 := String(od2["id"])
		var ab := _btn("确认接下" if _market_confirm_accept == oid2 else "接下")
		ab.disabled = bool(view["full"])
		ab.pressed.connect(_on_accept_order.bind(oid2))
		r2.add_child(ab)
		v.add_child(r2)

	var done: Array = view["done"]
	if not done.is_empty():
		v.add_child(_section("已完成 / 已过期"))
		for o in done:
			var od3: Dictionary = o
			v.add_child(_hint("· %s — %s" % [String(od3["title"]), String(od3["status_name"])]))

	v.add_child(HSeparator.new())
	v.add_child(_section("长期供货合同"))
	var any_active := false
	for tid in MarketManager.contracts.keys():
		var c: Dictionary = MarketManager.contracts[tid]
		if String(c.get("status", "")) != "ACTIVE":
			continue
		any_active = true
		var rc := HBoxContainer.new()
		var tc := _label("%s · %s x%d/日" % [String(c.get("title", tid)),
			InventoryManager.item_name(String(c.get("item", ""))), int(c.get("qty_per_day", 0))])
		tc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rc.add_child(tc)
		rc.add_child(_label("第 %d-%d 天 · 已交 %d · 缺 %d" % [int(c.get("start_day", 0)),
			int(c.get("end_day", 0)), int(c.get("delivered_total", 0)), int(c.get("missed_total", 0))]))
		v.add_child(rc)
	if not any_active:
		v.add_child(_hint("暂无执行中的合同。合同从次日起每日结算，缺货会扣违约金。"))
	for tid in MarketManager.contract_template_ids():
		if not MarketManager.active_contract(String(tid)).is_empty():
			continue
		var t := MarketManager.contract_template(String(tid))
		var rt := HBoxContainer.new()
		var tt := _label("%s · %s x%d/日" % [String(t.get("title", tid)),
			InventoryManager.item_name(String(t.get("item", ""))), int(t.get("qty_per_day", 0))])
		tt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rt.add_child(tt)
		rt.add_child(_label("%d 天 · 单价 %s · 缺 1 份罚 %s" % [int(t.get("days", 0)),
			EconomyManager.format_money(int(t.get("unit_price", 0))),
			EconomyManager.format_money(int(t.get("penalty_per_missing", 0)))]))
		var ab := _btn("接下")
		ab.pressed.connect(_on_accept_contract.bind(String(tid)))
		rt.add_child(ab)
		v.add_child(rt)

	v.add_child(HSeparator.new())
	v.add_child(_section("报价历史"))
	if _market_history_item == "" and not MarketManager.shop_items().is_empty():
		_market_history_item = String(MarketManager.shop_items()[0])
	if _market_history_item == "":
		v.add_child(_hint("暂无商品可查报价历史。"))
	else:
		v.add_child(_hint("查看：%s · 仅来自真实报价快照；旧存档没有记录时显示暂无历史。" % InventoryManager.item_name(_market_history_item)))
		var hist := MarketManager.quote_history_view(_market_history_item, 10)
		if hist.is_empty():
			v.add_child(_hint("暂无历史记录。"))
		for raw_h in hist:
			var h: Dictionary = raw_h
			var side_name := "买入" if String(h.get("side", "")) == "buy" else "卖出"
			v.add_child(_hint("· 第 %d 天 %02d:%02d · %s %s · v%d" % [int(h.get("day_index", 0)),
				int(h.get("world_minutes", 0)) / 60 % 24, int(h.get("world_minutes", 0)) % 60,
				side_name, EconomyManager.format_money(int(h.get("unit", 0))), int(h.get("version", 0))]))

	v.add_child(HSeparator.new())
	v.add_child(_section("合同信用与追偿"))
	var credit := MarketManager.credit_view("player")
	v.add_child(_hint("信用状态：%s · 分数 %d · 连续按期 %d/%d 天 · 按期 %d 天 / 部分 %d 天 / 违约 %d 天 · 未结 %s" % [
		String(credit.get("status", "neutral")), int(credit.get("credit_score", 0)),
		int(credit.get("fulfilled_streak", 0)), int(credit.get("recovery_target", 3)),
		int(credit.get("fulfilled_days", 0)),
		int(credit.get("partial_days", 0)), int(credit.get("missed_days", 0)),
		EconomyManager.format_money(int(credit.get("outstanding_alf", 0)))]))
	v.add_child(_hint(String(credit.get("recovery_hint", ""))))
	var open_claims: Array = credit.get("open_claims", [])
	if open_claims.is_empty():
		v.add_child(_hint("没有未结追偿。"))
	for raw_cl in open_claims:
		var cl: Dictionary = raw_cl
		var cr := HBoxContainer.new()
		var left := MarketManager.claim_outstanding(cl)
		var cst := String(cl.get("status", ""))
		var st_txt: String = {"GRACE": "宽限中", "OPEN": "逾期", "DISPUTED": "争议复核"}.get(cst, cst)
		var clt := _label("%s · %s · 未结 %s · 到期第 %d 天 · 利息 %s" % [
			String(cl.get("claim_id", "")), st_txt, EconomyManager.format_money(left),
			int(cl.get("due_day", 0)), EconomyManager.format_money(int(cl.get("interest_alf", 0)))])
		clt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cr.add_child(clt)
		if cst == "DISPUTED":
			var rb := _btn("复核")
			rb.pressed.connect(_on_resolve_dispute.bind(String(cl.get("claim_id", ""))))
			cr.add_child(rb)
		elif cst == "GRACE" or cst == "OPEN":
			var db := _btn("争议")
			db.pressed.connect(_on_dispute_claim.bind(String(cl.get("claim_id", ""))))
			cr.add_child(db)
			var wb := _btn("放弃")
			wb.tooltip_text = "主动放弃这笔应付：状态变已放弃，钱不动，信用分不动（规格未定）"
			wb.pressed.connect(_on_waive_claim.bind(String(cl.get("claim_id", ""))))
			cr.add_child(wb)
			var ob := _btn("核销")
			ob.tooltip_text = "判定收不回来，作为坏账核销；记账面，不产生也不销毁资金"
			ob.pressed.connect(_on_write_off_claim.bind(String(cl.get("claim_id", ""))))
			cr.add_child(ob)
		var pb := _btn("清偿")
		pb.disabled = int(EconomyManager.money) <= 0 or cst == "DISPUTED"
		pb.pressed.connect(_on_pay_claim.bind(String(cl.get("claim_id", ""))))
		cr.add_child(pb)
		v.add_child(cr)

	v.add_child(HSeparator.new())
	v.add_child(_section("雇员与自动补货"))
	for emp in MarketManager.employee_roster():
		var e: Dictionary = emp
		v.add_child(_hint("· %s（%s）· %s · 日薪 %s" % [String(e.get("name", "")), String(e.get("role", "")),
			"当班" if bool(e.get("on_duty", false)) else "不在班",
			EconomyManager.format_money(int(e.get("wage_alf", 0)))]))
	var svc := MarketManager.service_report()
	v.add_child(_hint("今日服务吞吐 %d / %d 件 · 当班 %d 人 · 剩余 %d 件" % [
		int(svc.get("used", 0)), int(svc.get("capacity", 0)),
		int(svc.get("on_duty", 0)), int(svc.get("remaining", 0))]))
	var fails := MarketManager.restock_failures
	if fails.is_empty():
		v.add_child(_hint("最近没有补货失败记录。"))
	else:
		var last_f: Dictionary = fails[fails.size() - 1]
		v.add_child(_hint("最近补货异常：%s · %s" % [String(last_f.get("reason", "")),
			InventoryManager.item_name(String(last_f.get("item", ""))) if String(last_f.get("item", "")) != "" else "整店"]))

	v.add_child(HSeparator.new())
	v.add_child(_section("玩家摊位"))
	v.add_child(_hint("标价可以手动改；家庭最高价就是建议价，标价高于它时当天不会成交。上架与下架都能选数量，不用一件一件点。"))
	if MarketManager.stall_stock.is_empty():
		v.add_child(_hint("摊位上没有货。可从背包上架，家庭会优先买摊位上的农产品与加工品。"))
	for iid in MarketManager.stall_stock.keys():
		var siid := String(iid)
		var stock_now := int(MarketManager.stall_stock[siid])
		var price_now := MarketManager.stall_price(siid)
		var cap_now := HouseholdManager.retail_unit(siid)
		if price_now <= 0:
			price_now = cap_now
		var card := VBoxContainer.new()
		card.add_theme_constant_override("separation", 2)
		var top := HBoxContainer.new()
		top.add_child(_market_icon(siid))
		var sn := _label("%s ×%d" % [InventoryManager.item_name(siid), stock_now])
		sn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		top.add_child(sn)
		var price_lbl := _label("标价 %s · 家庭最高 %s" % [EconomyManager.format_money(price_now),
			EconomyManager.format_money(cap_now)], 14)
		if price_now > cap_now:
			price_lbl.add_theme_color_override("font_color", Color("#9b3b2a"))
		top.add_child(price_lbl)
		card.add_child(top)
		var acts := HBoxContainer.new()
		acts.add_child(_label("改价", 14))
		var price_field := _stall_number(price_now, 99999)
		acts.add_child(price_field)
		var pb := _btn("改价")
		pb.custom_minimum_size = Vector2(64, 40)
		pb.pressed.connect(_on_stall_price_from_field.bind(siid, price_field))
		acts.add_child(pb)
		acts.add_child(_label("下架", 14))
		var withdraw_field := _stall_number(1, stock_now)
		acts.add_child(withdraw_field)
		var wb := _btn("下架")
		wb.custom_minimum_size = Vector2(64, 40)
		wb.pressed.connect(_on_stall_withdraw_from_field.bind(siid, withdraw_field))
		acts.add_child(wb)
		card.add_child(acts)
		v.add_child(card)
	for entry in InventoryManager.list_bag():
		var row_bag2: Dictionary = entry
		var biid := String(row_bag2.get("id", ""))
		var bag_now := int(row_bag2.get("count", 0))
		if biid == "" or bag_now <= 0 or not EconomyManager.is_tradeable(biid, "sell"):
			continue
		var bag_cap := HouseholdManager.retail_unit(biid)
		var bag_price := MarketManager.stall_price(biid)
		if bag_price <= 0:
			bag_price = bag_cap
		var bag_card := VBoxContainer.new()
		bag_card.add_theme_constant_override("separation", 2)
		var bag_top := HBoxContainer.new()
		bag_top.add_child(_market_icon(biid))
		var bn := _label("背包：%s ×%d" % [InventoryManager.item_name(biid), bag_now])
		bn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bag_top.add_child(bn)
		bag_top.add_child(_label("家庭最高 %s" % EconomyManager.format_money(bag_cap), 14))
		bag_card.add_child(bag_top)
		var bag_acts := HBoxContainer.new()
		bag_acts.add_child(_label("数量", 14))
		var stock_field := _stall_number(1, bag_now)
		bag_acts.add_child(stock_field)
		bag_acts.add_child(_label("标价", 14))
		var stock_price_field := _stall_number(bag_price, 99999)
		bag_acts.add_child(stock_price_field)
		var sb := _btn("上架")
		sb.custom_minimum_size = Vector2(64, 40)
		sb.pressed.connect(_on_stall_stock_from_field.bind(biid, stock_field, stock_price_field))
		bag_acts.add_child(sb)
		bag_card.add_child(bag_acts)
		v.add_child(bag_card)

	v.add_child(HSeparator.new())
	v.add_child(_section("经营报表（近 7 天）"))
	var rep := MarketManager.report(7)
	var rep_row := HBoxContainer.new()
	rep_row.add_child(_label("收入 %s" % EconomyManager.format_money(int(rep.get("income", 0)))))
	rep_row.add_child(_label("支出 %s" % EconomyManager.format_money(int(rep.get("expense", 0)))))
	rep_row.add_child(_label("净额 %s" % EconomyManager.format_money(int(rep.get("net", 0)))))
	rep_row.add_child(_label("交易 %d 笔" % int(rep.get("trade_count", 0))))
	v.add_child(rep_row)
	v.add_child(_hint("库存估值 %s · 商户周转金 %s · 摊位累计 %s · 执行中合同 %d · 家庭未满足 %d" % [
		EconomyManager.format_money(int(rep.get("stock_value", 0))),
		EconomyManager.format_money(int(rep.get("merchant_funds", 0))),
		EconomyManager.format_money(int(rep.get("stall_revenue", 0))),
		int(rep.get("active_contracts", 0)), int(rep.get("household_unmet", 0))]))

	v.add_child(HSeparator.new())
	v.add_child(_section("最近交易"))
	var trs := MarketManager.trade_log(5)
	if trs.is_empty():
		v.add_child(_hint("还没有交易记录。"))
	for t in trs:
		var tr: Dictionary = t
		var delta := int(tr.get("money_delta", 0))
		var delta_text := EconomyManager.format_money(delta)
		if delta > 0:
			delta_text = "+" + delta_text
		v.add_child(_hint("· %s %s x%d · %s（第 %d 天）" % [String(tr.get("result", "")),
			InventoryManager.item_name(String(tr.get("item", ""))), int(tr.get("count", 0)),
			delta_text, int(tr.get("day_index", 0))]))
	v.add_child(_hint("交易日志只用于核对与日记摘要，真实状态以背包、库存和资金为准。"))


func _market_matches(item_id: String) -> bool:
	if _market_category == "":
		return true
	var e := EconomyManager.catalog_entry(item_id)
	return String(e.get("category", "")) == _market_category


func _market_icon(item_id: String) -> TextureRect:
	var icon := TextureRect.new()
	icon.texture = host.call("icon_for_item", item_id)
	icon.custom_minimum_size = Vector2(32, 32)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	return icon


## 摊位数量/标价都用数字输入框：桌面可滚轮或直接输入，手机点开后是数字键盘。
func _stall_number(value: int, _max_value: int) -> LineEdit:
	var le := LineEdit.new()
	le.text = str(maxi(1, value))
	le.max_length = 6
	le.custom_minimum_size = Vector2(88, 40)
	le.alignment = HORIZONTAL_ALIGNMENT_CENTER
	le.add_theme_color_override("font_color", Color("#fff3d2"))
	le.add_theme_color_override("font_selected_color", Color("#1d1409"))
	le.add_theme_color_override("selection_color", Color("#c9a97a"))
	return le


func _stall_value(field: LineEdit, fallback: int = 1) -> int:
	var raw := field.text.strip_edges()
	if raw.is_valid_int():
		return maxi(1, int(raw))
	return maxi(1, fallback)


func _on_market_category(index: int) -> void:
	if index >= 0 and index < _market_cat_ids.size():
		_market_category = String(_market_cat_ids[index])
	_rebuild()


func _on_market_qty(value: float) -> void:
	_market_qty = clampi(int(value), 1, 99)


func _on_market_clear_filter() -> void:
	_market_category = ""
	_rebuild()


func _on_market_history(item_id: String) -> void:
	_market_history_item = item_id
	_rebuild()


func _on_pay_claim(claim_id: String) -> void:
	var r := MarketManager.pay_claim(claim_id)
	GameManager.notify(String(r.get("message", "追偿处理失败")))
	host.call("update_hud")
	_rebuild()


func _on_dispute_claim(claim_id: String) -> void:
	var r := MarketManager.dispute_claim(claim_id, "玩家在面板提交争议")
	GameManager.notify(String(r.get("message", "提交争议失败")))
	_rebuild()


func _on_resolve_dispute(claim_id: String) -> void:
	var r := MarketManager.resolve_dispute(claim_id)
	GameManager.notify(String(r.get("message", "复核失败")))
	_rebuild()


func _on_waive_claim(claim_id: String) -> void:
	var r := MarketManager.waive_claim(claim_id, "玩家在面板主动放弃")
	GameManager.notify(String(r.get("message", "操作失败")))
	_rebuild()


func _on_write_off_claim(claim_id: String) -> void:
	var r := MarketManager.write_off_claim(claim_id, "玩家在面板核销坏账")
	GameManager.notify(String(r.get("message", "操作失败")))
	_rebuild()


func _on_accept_contract(tid: String) -> void:
	var r := MarketManager.accept_contract(tid)
	if not bool(r.get("ok", false)):
		GameManager.notify(String(r.get("message", "接合同失败")))
	host.call("update_hud")
	_rebuild()


func _on_stall_stock_from_field(item_id: String, qty_field: LineEdit, price_field: LineEdit) -> void:
	_on_stall_stock(item_id, _stall_value(qty_field), _stall_value(price_field))


func _on_stall_stock(item_id: String, count: int, unit_price: int = -1) -> void:
	var price := unit_price
	if price <= 0:
		price = HouseholdManager.retail_unit(item_id)
	var r := MarketManager.stock_stall(item_id, count, price)
	GameManager.notify(String(r.get("message", "上架失败" if not bool(r.get("ok", false)) else "已上架")))
	host.call("update_hud")
	_rebuild()


func _on_stall_withdraw_from_field(item_id: String, qty_field: LineEdit) -> void:
	_on_stall_withdraw(item_id, _stall_value(qty_field))


func _on_stall_withdraw(item_id: String, count: int) -> void:
	var r := MarketManager.withdraw_stall(item_id, count)
	GameManager.notify(String(r.get("message", "下架失败" if not bool(r.get("ok", false)) else "已下架")))
	host.call("update_hud")
	_rebuild()


func _on_stall_price_from_field(item_id: String, price_field: LineEdit) -> void:
	_on_stall_set_price(item_id, _stall_value(price_field))


func _on_stall_set_price(item_id: String, unit_price: int) -> void:
	var price := clampi(unit_price, 1, 99999)
	if not MarketManager.set_stall_price(item_id, price):
		GameManager.notify("改价失败：摊位上已经没有这件货")
		_rebuild()
		return
	var cap := HouseholdManager.retail_unit(item_id)
	var msg := "标价改为 %s" % EconomyManager.format_money(price)
	if price > cap:
		msg += "；高于家庭最高价 %s，今天不会成交" % EconomyManager.format_money(cap)
	GameManager.notify(msg)
	host.call("update_hud")
	_rebuild()


func _on_accept_order(order_id: String) -> void:
	# 手机端误触代价最小化：第一次点只进入确认态，第二次点同一条才真正接单
	if _market_confirm_accept != order_id:
		_market_confirm_accept = order_id
		_rebuild()
		return
	_market_confirm_accept = ""
	var r := MarketManager.accept_order(order_id)
	if not bool(r.get("ok", false)):
		GameManager.notify(String(r.get("message", "接单失败")))
	host.call("update_hud")
	_rebuild()


func _on_deliver_order(order_id: String, qty: int = 0) -> void:
	MarketManager.deliver_order(order_id, "", qty)
	host.call("update_hud")
	_rebuild()


func _on_cancel_order(order_id: String) -> void:
	var r := MarketManager.cancel_order(order_id)
	if not bool(r.get("ok", false)):
		GameManager.notify(String(r.get("message", "取消失败")))
	host.call("update_hud")
	_rebuild()


func _on_sell_item(item_id: String, count: int) -> void:
	MarketManager.sell(item_id, count)
	host.call("update_hud")
	_rebuild()


func _on_select_shop(sid: String) -> void:
	if not MarketManager.select_shop(sid):
		return
	_rebuild()


func _on_eat_food(item_id: String) -> void:
	var r := VitalityManager.eat(item_id)
	GameManager.notify(String(r.get("message", "")))
	host.call("update_hud")
	_rebuild()


func _on_family_meal(item_id: String) -> void:
	var r := VitalityManager.family_meal(item_id, 3)
	GameManager.notify(String(r.get("message", "")))
	host.call("update_hud")
	_rebuild()


## 背包里的「进屋装修摆放」：不再自动塞到脚边，直接进格子装修模式，
## 让玩家自己选位置和朝向（自动摆放只在无解时才用 place_near_player 兜底）
func _on_place_furniture(item_id: String) -> void:
	if GameManager.interior == null:
		GameManager.notify("得先进屋才能摆家具")
		return
	var r: Dictionary = GameManager.interior.call("enter_decorate", item_id)
	GameManager.notify(String(r.get("message", "")))
	if bool(r.get("ok", false)):
		close()


func _on_save_slot(slot: int) -> void:
	var r := SaveManager.save_game(slot, false)
	if not bool(r.get("ok", false)):
		GameManager.notify(String(r.get("message", "保存失败")))
	_rebuild()


func _on_load_slot(slot: int) -> void:
	var r := SaveManager.load_game(slot)
	if not bool(r.get("ok", false)):
		GameManager.notify(String(r.get("message", "读取失败")))
		return
	host.call("update_hud")
	host.call("refresh_toolbar")
	close()


# ---------------------------------------------------------------- 小工具
# ---------------------------------------------------------------- 对话面板（D7）
func _build_dialogue() -> void:
	var p: Dictionary = NpcManager.pending
	if p.is_empty():
		title.text = "对话"
		body.add_child(_label("对方已经走开了。"))
		body.add_child(_hint("NPC 只在日程安排的地点和时段出现。"))
		return
	var npc_id := String(p.get("npc_id", ""))
	title.text = "%s · %s" % [String(p.get("display_name", "")), String(p.get("activity", ""))]
	var v := VBoxContainer.new()
	v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for line in p.get("lines", []):
		v.add_child(_label(String(line), 20))
	v.add_child(_hint("关系：%s（%d）" % [NpcManager.relationship_text(npc_id), NpcManager.relationship_score(npc_id)]))
	body.add_child(v)

	var row := HBoxContainer.new()
	var choices: Array = p.get("choices", [])
	for i in choices.size():
		var c: Dictionary = choices[i]
		var b := _btn(String(c.get("label", "……")))
		b.pressed.connect(_on_dialogue_choice.bind(npc_id, i))
		row.add_child(b)
	body.add_child(row)

	for q in NpcManager.deliverable_quests(npc_id):
		var qd: Dictionary = q
		var qb := _btn("交付：%s" % String(qd.get("title", "")))
		qb.pressed.connect(_on_deliver_quest.bind(String(qd.get("id", ""))))
		body.add_child(qb)


func _on_dialogue_choice(npc_id: String, index: int) -> void:
	var r := NpcManager.choose(npc_id, index)
	GameManager.notify(String(r.get("message", "")))
	if bool(r.get("ok", false)):
		close()
	else:
		_rebuild()


func _on_deliver_quest(quest_id: String) -> void:
	var r := NpcManager.deliver_quest(quest_id)
	GameManager.notify(String(r.get("message", "")))
	_rebuild()


func _make_scroll() -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# 横向也拉满：否则滚动区只按内容最小宽排布，右侧会留一条莫名其妙的空白
	sc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(sc)
	_enable_drag_scroll(sc)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 6)
	sc.add_child(v)
	return v


func _make_scroll_in(parent: Control) -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(sc)
	_enable_drag_scroll(sc)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 6)
	sc.add_child(v)
	return v


## 手机没有滚轮：列表要能"按住往下拖"。这里给每个滚动容器补一层拖拽滚动，
## 鼠标拖拽在桌面也顺手，不影响原有的滚轮。
func _enable_drag_scroll(sc: ScrollContainer) -> void:
	sc.gui_input.connect(_on_drag_scroll.bind(sc))


func _on_drag_scroll(ev: InputEvent, sc: ScrollContainer) -> void:
	if not is_instance_valid(sc):
		return
	var dy := 0.0
	if ev is InputEventScreenDrag:
		dy = (ev as InputEventScreenDrag).relative.y
	elif ev is InputEventMouseMotion and ((ev as InputEventMouseMotion).button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
		dy = (ev as InputEventMouseMotion).relative.y
	if dy != 0.0:
		sc.scroll_vertical -= int(round(dy))
		sc.accept_event()


func _item_row(item_id: String, count: int, actions: Array) -> HBoxContainer:
	var row := HBoxContainer.new()
	var icon := TextureRect.new()
	icon.texture = host.call("icon_for_item", item_id)
	icon.custom_minimum_size = Vector2(34, 34)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(icon)
	var nl := _label(InventoryManager.item_name(item_id))
	nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(nl)
	row.add_child(_label("x%d" % count))
	for a in actions:
		row.add_child(a)
	return row


## 图鉴卡：缩略图 + 名称/要点；没发现的对象用压暗的剪影 + 尚未研究
func _codex_card(kind: String, id: String) -> Control:
	var e := CodexManager.entry(kind, id)
	var card := PanelContainer.new()
	card.theme_type_variation = "SlotCard"
	card.custom_minimum_size = Vector2(206, 104)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	card.add_child(h)
	var tex: Texture2D = null
	if kind == "crop":
		var cd := CropManager.get_def(id)
		if not cd.is_empty():
			tex = host.call("crop_icon", int(cd.get("art", 0)))
	h.add_child(_slot_card(tex, 0, 44, e.is_empty()))
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 2)
	h.add_child(info)
	if e.is_empty():
		var un := _label("尚未研究", 17)
		un.add_theme_color_override("font_color", Color("#8b7a62"))
		info.add_child(un)
		var miss := _hint("还没见过")
		miss.autowrap_mode = TextServer.AUTOWRAP_OFF
		info.add_child(miss)
	else:
		var nm := _label(String(e.get("name", id)), 17)
		nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		nm.custom_minimum_size = Vector2(70, 0)
		info.add_child(nm)
		for line in e.get("lines", []):
			var ln := _hint(String(line))
			ln.add_theme_font_size_override("font_size", 13)
			info.add_child(ln)
	return card


## 格子卡：凹槽底板 + 居中图标 + 右下角数量。背包 / 商店 / 图鉴共用同一套外观。
func _slot_card(tex: Texture2D, count: int = 0, px: int = 64, dim: bool = false) -> PanelContainer:
	var card := PanelContainer.new()
	card.theme_type_variation = "SlotCard"
	card.custom_minimum_size = Vector2(px, px)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(px, px)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(holder)
	if tex != null:
		var icon := TextureRect.new()
		icon.texture = tex
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.set_anchors_preset(Control.PRESET_FULL_RECT)
		icon.offset_left = 10
		icon.offset_top = 10
		icon.offset_right = -10
		icon.offset_bottom = -18
		if dim:
			icon.modulate = Color(0.32, 0.27, 0.2, 0.5)
		holder.add_child(icon)
	if count > 1:
		var n := _label("×%d" % count, 14)
		n.mouse_filter = Control.MOUSE_FILTER_IGNORE
		n.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		n.offset_left = 6
		n.offset_top = -20
		n.offset_right = -6
		n.offset_bottom = -2
		n.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		n.add_theme_color_override("font_color", Color("#4a3620"))
		holder.add_child(n)
	return card


func _label(text: String, size: int = 17) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	return l


func _section(text: String) -> Label:
	var l := _label(text, 20)
	l.add_theme_color_override("font_color", Color("#6b4a26"))
	return l


func _hint(text: String) -> Label:
	var l := _label(text, 14)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", Color("#7a6a55"))
	return l


func _btn(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	return b


func _btn_wide(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 46)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	return b

# ---------------------------------------------------------------- 磨坊（P3）
func _build_mill() -> void:
	var st := ProductionManager.status(mill_instance_id)
	var inst := BuildingManager.get_instance(mill_instance_id)
	var fac_def: Dictionary = BuildingManager.defs.get(inst.definition_id, {}) if inst != null else {}
	var fac_name := String(fac_def.get("name", "加工设施"))
	title.text = "%s · %s" % [fac_name, String(st.get("state_name", "空闲"))]
	var v := _make_scroll()
	v.add_child(_hint("按世界时间生产：暂停或打开面板时时间冻结，睡觉会照常推进；原料从仓库扣除，成品先进输出槽，领取后才进仓库。当前队列 %d/%d，输出槽 %d/%d。" % [
		int(st.get("queued", 0)) + (1 if not (st.get("running", {}) as Dictionary).is_empty() else 0), int(st.get("queue_limit", 0)),
		int(st.get("buffer_units", 0)), int(st.get("buffer_capacity", 0))]))

	var running: Dictionary = st.get("running", {})
	if not running.is_empty():
		var snap: Dictionary = running.get("snapshot", {})
		v.add_child(_section("正在生产"))
		var r := HBoxContainer.new()
		var nm := _label("%s x%d" % [String(snap.get("recipe_name", "")), int(running.get("batches", 1))])
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		r.add_child(nm)
		r.add_child(_label("还剩 %d 分钟" % int(running.get("minutes_left", 0))))
		v.add_child(r)

	v.add_child(_section("选择配方"))
	for rv in ProductionManager.recipes_for_facility(ProductionManager.facility_def_id(mill_instance_id)):
		var recipe: Dictionary = rv
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 2)
		var line := HBoxContainer.new()
		var t := _label("%s · %d 分钟" % [String(recipe.get("name", "")), int(recipe.get("minutes", 0))], 16)
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(t)
		var rid := String(recipe.get("id", ""))
		var bb := _btn("做 1 批")
		bb.disabled = not bool(recipe.get("ready", false))
		bb.pressed.connect(_on_mill_enqueue.bind(rid, 1))
		line.add_child(bb)
		row.add_child(line)
		var mats: Array = []
		for inp in recipe.get("inputs", []):
			mats.append("%s %d/%d" % [String(inp["name"]), int(inp["have"]), int(inp["need"])])
		var outs: Array = []
		for o in recipe.get("outputs", []):
			outs.append("%s x%d" % [String(o["name"]), int(o["n"])])
		row.add_child(_hint("投入：%s → 产出：%s" % ["、".join(PackedStringArray(mats)), "、".join(PackedStringArray(outs))]))
		var bps: Array = []
		for bpo in recipe.get("byproducts", []):
			bps.append("%s x%d" % [String(bpo.get("name", "")), int(bpo.get("n", 0))])
		var extra := []
		if not bps.is_empty():
			extra.append("副产品：%s" % "、".join(PackedStringArray(bps)))
		if int(recipe.get("energy_cost", 0)) > 0:
			extra.append("电费 %s" % EconomyManager.format_money(int(recipe.get("energy_cost", 0))))
		extra.append("品质继承 %d%%" % int(float(recipe.get("quality_inherit", 1.0)) * 100.0))
		row.add_child(_hint(" · ".join(PackedStringArray(extra))))
		if String(recipe.get("desc", "")) != "":
			row.add_child(_hint(String(recipe.get("desc", ""))))
		v.add_child(row)

	var tasks: Array = st.get("tasks", [])
	if not tasks.is_empty():
		v.add_child(_section("队列"))
		for raw in tasks:
			var task: Dictionary = raw
			var tr := HBoxContainer.new()
			var tn := _label("%s x%d" % [String((task.get("snapshot", {}) as Dictionary).get("recipe_name", "")), int(task.get("batches", 1))])
			tn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			tr.add_child(tn)
			tr.add_child(_label("%s · %d 分钟" % [String(ProductionManager.STATE_NAMES.get(String(task.get("state", "")), "")), int(task.get("minutes_left", 0))]))
			if String(task.get("state", "")) == ProductionManager.STATE_QUEUED:
				var cb := _btn("取消")
				cb.pressed.connect(_on_mill_cancel.bind(String(task.get("task_id", ""))))
				tr.add_child(cb)
			v.add_child(tr)

	var buf: Array = st.get("buffer", [])
	if not buf.is_empty():
		v.add_child(_section("输出槽"))
		for raw in buf:
			var b: Dictionary = raw
			var br := HBoxContainer.new()
			var suffix := ""
			if not bool(b.get("byproduct", false)):
				var qid := String(b.get("quality", "common"))
				if qid == "common":
					suffix = ""
				else:
					suffix = " · " + InventoryManager.quality_display(qid)
			var bn := _label("%s x%d%s" % [InventoryManager.item_name(String(b.get("item", ""))), int(b.get("n", 0)), suffix])
			bn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			br.add_child(bn)
			v.add_child(br)
		var cb := _btn("全部领到仓库")
		cb.pressed.connect(_on_mill_claim)
		v.add_child(cb)

	var recent: Array = st.get("recent", [])
	if not recent.is_empty():
		v.add_child(_section("最近产出"))
		for raw in recent:
			var rec: Dictionary = raw
			var parts: Array = []
			for o in rec.get("outputs", []):
				var oid := String((o as Dictionary).get("item", ""))
				parts.append("%s x%d" % [InventoryManager.item_name(oid), int((o as Dictionary).get("n", 0))])
			v.add_child(_hint("%s：%s" % [String(rec.get("recipe_name", "")), "、".join(PackedStringArray(parts))]))


func _on_mill_enqueue(recipe_id: String, batches: int) -> void:
	var r := ProductionManager.enqueue(mill_instance_id, recipe_id, batches)
	if not bool(r.get("ok", false)):
		GameManager.notify(String(r.get("message", "排产失败")))
	host.call("update_hud")
	_rebuild()


func _on_mill_cancel(task_id: String) -> void:
	var r := ProductionManager.cancel(mill_instance_id, task_id)
	if not bool(r.get("ok", false)):
		GameManager.notify(String(r.get("message", "取消失败")))
	host.call("update_hud")
	_rebuild()


func _on_mill_claim() -> void:
	var r := ProductionManager.claim(mill_instance_id)
	if not bool(r.get("ok", false)):
		GameManager.notify(String(r.get("message", "领取失败")))
	host.call("update_hud")
	_rebuild()


# ---------------------------------------------------------------- 农场档案（D23）
## 六个一级页：总览 / 个人资料 / 声望与奖励 / 农场统计 / 成就与收藏 / 农场历程。
## 只读视图：所有数字都来自 PlayerProfileStore / ReputationManager / FarmStatisticsService /
## MilestoneLedger / PlaySessionTracker 的既有状态，不在这里重算业务规则。
func _build_profile() -> void:
	title.text = "农场档案"
	var v := _make_scroll()
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 6)
	var defs := [
		["overview", "总览"], ["me", "个人资料"], ["rep", "声望与奖励"],
		["stats", "农场统计"], ["collect", "成就与收藏"], ["history", "农场历程"]
	]
	# 项目用 1280×720 逻辑分辨率 + canvas_items 拉伸，逻辑宽恒定，六个 tab 一行放得下；
	# 关键是每个 tab 允许等比压缩（size_flags_expand），窄设备上只会变窄，不会横向溢出。
	for d in defs:
		tabs.add_child(_profile_tab(String(d[0]), String(d[1])))
	v.add_child(tabs)
	match profile_page:
		"me": _profile_page_me(v)
		"rep": _profile_page_rep(v)
		"stats": _profile_page_stats(v)
		"collect": _profile_page_collect(v)
		"history": _profile_page_history(v)
		_: _profile_page_overview(v)


func _profile_tab(key: String, label_text: String) -> Button:
	var b := _btn(label_text)
	b.custom_minimum_size = Vector2(96, 40)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if key == profile_page:
		b.add_theme_color_override("font_color", Color("#6b4a26"))
		b.text = "· " + label_text + " ·"
	b.pressed.connect(func():
		profile_page = key
		_rebuild())
	return b


func _profile_progress_bar(ratio: float) -> ProgressBar:
	var pb := ProgressBar.new()
	pb.max_value = 100.0
	pb.value = clampf(ratio, 0.0, 1.0) * 100.0
	pb.show_percentage = false
	pb.custom_minimum_size = Vector2(0, 18)
	pb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return pb


func _profile_kv(v: VBoxContainer, key: String, value: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var k := _label(key, 15)
	k.add_theme_color_override("font_color", Color("#7a6a55"))
	k.custom_minimum_size = Vector2(120, 0)
	row.add_child(k)
	var val := _label(value, 16)
	val.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(val)
	v.add_child(row)


func _profile_page_overview(v: VBoxContainer) -> void:
	var prog := ReputationManager.progress()
	var day := int(TimeManager.day_index) + 1
	v.add_child(_section("总览"))
	v.add_child(_label("%s · %s" % [PlayerProfileStore.display_name(), PlayerProfileStore.profile_id()], 16))
	_profile_kv(v, "声望等级", "Lv.%d %s（累计 %d 经验）" % [int(prog.get("level", 1)), String(prog.get("title", "")), int(prog.get("xp", 0))])
	v.add_child(_profile_progress_bar(float(prog.get("ratio", 0.0))))
	if bool(prog.get("maxed", false)):
		v.add_child(_hint("已经到本版本最高等级。继续积累经验不会产生更高级奖励，进度条不再显示虚假的下一级。"))
	else:
		v.add_child(_hint("距离 Lv.%d 还差 %d 经验。" % [int(prog.get("level", 1)) + 1,
			maxi(0, int(prog.get("next_xp", 0)) - int(prog.get("xp", 0)))]))

	var claim := ReputationManager.claimable_levels()
	if not claim.is_empty():
		var names := PackedStringArray()
		for lv in claim:
			names.append("Lv.%d" % int(lv))
		var b := _btn_wide("领取等级奖励（%s）" % ", ".join(names), func():
			profile_page = "rep"
			_rebuild())
		v.add_child(b)

	v.add_child(_section("这座农场"))
	var season := String(TimeManager.get_season_name())
	_profile_kv(v, "日历", "第 %d 年 %s季 第 %d 天" % [int(TimeManager.year), season, day])
	_profile_kv(v, "农场编号", SaveManager.ensure_farm_id())
	_profile_kv(v, "今日游玩", PlaySessionTracker.today_text())
	_profile_kv(v, "累计游玩", PlaySessionTracker.total_text())
	_profile_kv(v, "本次会话", PlaySessionTracker.session_text())

	v.add_child(_section("经营概览"))
	var pairs := [
		["收获次数", FarmStatisticsService.total_of("crop_harvest"), "次"],
		["交易笔数", FarmStatisticsService.total_of("trade_count"), "笔"],
		["完成订单", FarmStatisticsService.total_of("order_done"), "单"],
		["建成设施", FarmStatisticsService.total_of("build_done"), "座"],
		["历程记录", MilestoneLedger.count(), "条"]
	]
	var any := false
	for p in pairs:
		if int(p[1]) > 0:
			_profile_kv(v, String(p[0]), "%d %s" % [int(p[1]), String(p[2])])
			any = true
	if not any:
		v.add_child(_hint("这座农场还没有经营记录。收一次菜、卖一次货，这里就会开始累计。"))
	v.add_child(_hint("游戏天数来自时间系统，真实游玩时长单独计时；两者不互相换算。"))


func _profile_page_me(v: VBoxContainer) -> void:
	v.add_child(_section("个人资料"))
	v.add_child(_hint("档案属于账号，跨农场共用：声望等级、外观解锁、动物凭证都在这里。农场的钱、库存、统计各存各的，不跟着档案走。"))
	var edit := HBoxContainer.new()
	edit.add_theme_constant_override("separation", 8)
	var le := LineEdit.new()
	le.text = PlayerProfileStore.display_name()
	le.max_length = 16
	le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.add_child(le)
	var save_btn := _btn("保存")
	save_btn.custom_minimum_size = Vector2(88, 0)
	save_btn.pressed.connect(func():
		PlayerProfileStore.set_display_name(le.text)
		GameManager.notify("档案名已改为「%s」" % PlayerProfileStore.display_name())
		_rebuild())
	edit.add_child(save_btn)
	v.add_child(edit)
	_profile_kv(v, "档案编号", PlayerProfileStore.profile_id())
	_profile_kv(v, "建档时间", _profile_time_text(PlayerProfileStore.created_at()))
	var saves := PlayerProfileStore.farm_saves()
	_profile_kv(v, "登记农场", "%d 个" % saves.size())
	for s in saves:
		var row := (s as Dictionary)
		_profile_kv(v, "· " + String(row.get("name", "农场")),
			"%s · 最后第 %d 天" % [String(row.get("farm_save_id", "")), int(row.get("last_day", 0)) + 1])
	v.add_child(_section("声望经验来源"))
	var by := PlayerProfileStore.xp_by_source()
	if by.is_empty():
		v.add_child(_hint("还没有获得过声望经验。第一次收获、第一次加工、交付订单都会给经验。"))
	else:
		var keys := by.keys()
		keys.sort_custom(func(a, b): return int(by[a]) > int(by[b]))
		for k in keys:
			_profile_kv(v, _profile_source_name(String(k)), "%d 经验" % int(by[k]))
	v.add_child(_hint("声望不因订单失败、行情下跌或读档回退而减少。"))


func _profile_source_name(key: String) -> String:
	match key:
		"first_crop": return "首次收获作物"
		"first_animal_product": return "首次畜产品"
		"first_recipe": return "首次加工/料理"
		"first_fish": return "首次起鱼"
		"first_region": return "解锁区域"
		"first_facility_type": return "首次建成设施"
		"order_normal": return "完成订单"
		"order_bulk": return "完成批量订单"
		"order_special": return "完成限时订单"
		_: return key


func _profile_time_text(unix: int) -> String:
	if unix <= 0:
		return "未知"
	var d := Time.get_datetime_dict_from_unix_time(unix)
	return "%04d-%02d-%02d %02d:%02d" % [int(d.get("year", 0)), int(d.get("month", 0)), int(d.get("day", 0)),
		int(d.get("hour", 0)), int(d.get("minute", 0))]


func _profile_page_rep(v: VBoxContainer) -> void:
	var prog := ReputationManager.progress()
	v.add_child(_section("声望与等级"))
	v.add_child(_label("Lv.%d · %s" % [int(prog.get("level", 1)), String(prog.get("title", ""))], 20))
	v.add_child(_profile_progress_bar(float(prog.get("ratio", 0.0))))
	if bool(prog.get("maxed", false)):
		v.add_child(_hint("累计 %d 经验 · 已达最高等级" % int(prog.get("xp", 0))))
	else:
		v.add_child(_hint("累计 %d 经验 · 本级 %d，距离下一级还差 %d" % [
			int(prog.get("xp", 0)), int(prog.get("into_level", 0)),
			maxi(0, int(prog.get("next_xp", 0)) - int(prog.get("xp", 0)))]))
	var pools := ReputationManager.daily_pools_view()
	if not pools.is_empty():
		var segs: Array = []
		for raw in pools:
			var p: Dictionary = raw
			segs.append("%s %d/%d" % [String(p.get("name", "")), int(p.get("used", 0)), int(p.get("cap", 0))])
		v.add_child(_hint("今日日常经验：%s（每项各有上限，合计 %d；刷满就不再加，第二天恢复）"
			% [" · ".join(PackedStringArray(segs)), ReputationManager.daily_total_cap()]))
	if not ReputationManager.config_errors.is_empty():
		v.add_child(_hint("奖励配置有 %d 处需要修：%s" % [ReputationManager.config_errors.size(),
			"；".join(ReputationManager.config_errors.slice(0, 3))]))
	for row in ReputationManager.levels_view():
		v.add_child(_profile_reward_row(row as Dictionary))


func _profile_reward_row(r: Dictionary) -> Control:
	var lv := int(r.get("level", 0))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	var name_l := _label("Lv.%d %s" % [lv, String(r.get("title", ""))], 18)
	name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(name_l)
	var st := String(r.get("status", "LOCKED"))
	var st_text := _profile_reward_status_text(st, bool(r.get("reached", false)))
	var st_l := _label(st_text, 14)
	st_l.add_theme_color_override("font_color", _profile_reward_status_color(st, bool(r.get("reached", false))))
	head.add_child(st_l)
	box.add_child(head)
	var reward: Dictionary = r.get("reward", {})
	var summary := _profile_reward_summary(reward)
	box.add_child(_hint("%d 经验 · %s" % [int(r.get("required", 0)), summary]))
	if st == "READY":
		var row_btn := HBoxContainer.new()
		var spacer_l := Control.new()
		spacer_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row_btn.add_child(spacer_l)
		var b := _btn("领取")
		b.custom_minimum_size = Vector2(104, 38)
		b.pressed.connect(func():
			var res := ReputationManager.claim(lv)
			if bool(res.get("ok", false)):
				var got: Array = res.get("delivered", [])
				var blocked: Array = res.get("blocked", [])
				var msg := "Lv.%d 奖励：%s" % [lv, "、".join(PackedStringArray(got)) if not got.is_empty() else "已交付"]
				if not blocked.is_empty():
					msg += "（%s）" % "；".join(PackedStringArray(blocked))
				GameManager.notify(msg)
			else:
				GameManager.notify("领取失败：%s" % _profile_reward_reason(String(res.get("reason", ""))))
			_rebuild())
		row_btn.add_child(b)
		box.add_child(row_btn)
	elif st == "DELIVERY_PENDING":
		var row_btn2 := HBoxContainer.new()
		var spacer_r := Control.new()
		spacer_r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row_btn2.add_child(spacer_r)
		var b2 := _btn("重试交付")
		b2.custom_minimum_size = Vector2(112, 38)
		b2.pressed.connect(func():
			var res2 := ReputationManager.claim(lv)
			if bool(res2.get("ok", false)):
				GameManager.notify("Lv.%d 继续交付：%s" % [lv, "、".join(PackedStringArray(res2.get("delivered", [])))])
			else:
				GameManager.notify("还是没交付成功：%s" % _profile_reward_reason(String(res2.get("reason", ""))))
			_rebuild())
		row_btn2.add_child(b2)
		box.add_child(row_btn2)
	var sep := HSeparator.new()
	box.add_child(sep)
	return box


func _profile_codex_kind_name(kind: String) -> String:
	match kind:
		"crop": return "作物图鉴"
		"soil": return "土壤图鉴"
		"recipe": return "食谱图鉴"
		"fish": return "水产图鉴"
		"knowledge": return "知识图鉴"
		_: return kind


func _profile_reward_status_text(st: String, reached: bool) -> String:
	match st:
		"LOCKED": return "未达成" if not reached else "待生成"
		"PENDING_CONFIG": return "奖励内容待配置"
		"READY": return "待领取"
		"CLAIMED": return "已领取"
		"DELIVERY_PENDING": return "交付待重试"
		"DELIVERED": return "已领取"
		_: return st


func _profile_reward_status_color(st: String, reached: bool) -> Color:
	match st:
		"READY": return Color("#a3651d")
		"DELIVERED", "CLAIMED": return Color("#3f6b46")
		"PENDING_CONFIG", "DELIVERY_PENDING": return Color("#8a4a4a")
		_: return Color("#7a6a55") if reached else Color("#9b8f7d")


func _profile_reward_summary(reward: Dictionary) -> String:
	var parts := PackedStringArray()
	var money := int(reward.get("money", 0))
	if money > 0:
		parts.append(EconomyManager.format_money(money))
	for it in reward.get("items", []):
		var row := it as Dictionary
		parts.append("%s×%d" % [InventoryManager.item_name(String(row.get("item", ""))), int(row.get("count", 0))])
	var an: Dictionary = reward.get("animal", {})
	if not an.is_empty():
		var sp := String(an.get("species", ""))
		var d := AnimalManager.get_def(sp)
		parts.append("%s 凭证" % String(d.get("name", sp)))
	var cos := String(reward.get("cosmetic", ""))
	if cos != "":
		parts.append("外观「%s」" % ReputationManager.cosmetic_name(cos))
	return "、".join(parts) if not parts.is_empty() else "奖励内容待配置"


func _profile_reward_reason(reason: String) -> String:
	match reason:
		"no_record": return "还没有这级记录"
		"pending_config": return "奖励内容还没配置，不能发"
		"already_delivered": return "已经领过了"
		"nothing_left": return "没有可领的内容了"
		"duplicate": return "这笔经验已经结算过"
		_: return reason


func _profile_page_stats(v: VBoxContainer) -> void:
	v.add_child(_section("农场统计"))
	v.add_child(_hint("这些数字只属于当前农场（%s），不跟账号声望混在一起。累计与今日分开记；没做过的类别不显示空壳。" % SaveManager.ensure_farm_id()))
	var cats := FarmStatisticsService.categories_view()
	if cats.is_empty():
		v.add_child(_hint("暂无记录。统计从存档版本 v26 开始累计，旧档不会用现有库存反推历史。"))
	else:
		for c in cats:
			var cat := c as Dictionary
			if v.get_child_count() > 2:
				v.add_child(HSeparator.new())
			v.add_child(_section(String(cat.get("name", ""))))
			for raw in cat.get("rows", []):
				var row := raw as Dictionary
				var line := "%s：%d %s" % [String(row.get("label", "")), int(row.get("total", 0)), String(row.get("unit", ""))]
				if int(row.get("today", 0)) > 0:
					line += "（今日 +%d）" % int(row.get("today", 0))
				v.add_child(_label(line, 16))
	var since := FarmStatisticsService.since_version
	if since != "":
		v.add_child(_hint("统计起点：版本 %s 之后的存档。" % since))


func _profile_page_collect(v: VBoxContainer) -> void:
	v.add_child(_section("成就与收藏"))
	v.add_child(_hint("图鉴沿用已有分类：作物 / 土壤 / 食谱 / 水产 / 知识。这里只汇总进度，详细条目仍看图鉴页。"))
	var all := CodexManager.all_progress()
	for kind in CodexManager.KINDS:
		var p: Dictionary = all.get(kind, {})
		var found := int(p.get("found", 0))
		var total := int(p.get("total", 0))
		if total <= 0:
			continue
		_profile_kv(v, _profile_codex_kind_name(String(kind)), "%d / %d" % [found, total])

	v.add_child(_section("外观收藏"))
	var cos_list: Array = ReputationManager.config.get("cosmetics", [])
	if cos_list.is_empty():
		v.add_child(_hint("暂无外观奖励配置。"))
	for raw in cos_list:
		var c := raw as Dictionary
		var cid := String(c.get("id", ""))
		var have := PlayerProfileStore.has_cosmetic(cid)
		var line := "%s（Lv.%d）" % [String(c.get("name", cid)), int(c.get("level", 0))]
		line += " · 已解锁" if have else " · 未解锁"
		var outfit_id := String(c.get("outfit_id", ""))
		var wearing := have and String(RoomStateManager.current_outfit_id()) == outfit_id
		if wearing:
			line += " · 正穿着"
		v.add_child(_label(line, 16))
		v.add_child(_hint("主题：%s。部件：%s。%s" % [String(c.get("theme", "")),
			"、".join(PackedStringArray(c.get("parts", []))),
			("纯外观，不带数值加成。去衣柜（家里）就能换上。" if have else "达到等级并领取后进入账号外观收藏，之后在衣柜里换。")]))
	v.add_child(_hint("说明：两套套装是账号级外观——解锁记在账号档案里，换农场、开新档都还在；穿脱在自家衣柜，和买来的衣物互不干扰。"))

	v.add_child(_section("牲畜交付凭证"))
	var vs := PlayerProfileStore.pending_vouchers()
	if vs.is_empty():
		v.add_child(_hint("没有待交付的凭证。等级奖励里的鸡/羊/猪/牛会先变成凭证，再选择农场交付。"))
	for raw in vs:
		var vv := raw as Dictionary
		var sp := String(vv.get("species", ""))
		var d := AnimalManager.get_def(sp)
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 2)
		box.add_child(_label("%s（Lv.%d 奖励）" % [String(d.get("name", sp)), int(vv.get("level", 0))], 16))
		var gate := AnimalManager.can_buy(sp, "")
		var hint_text := "可以交付到当前农场" if bool(gate.get("ok", false)) else _profile_housing_reason(String(gate.get("reason", "")))
		box.add_child(_hint(hint_text))
		var b := _btn("交付到当前农场")
		b.custom_minimum_size = Vector2(160, 38)
		b.disabled = not bool(gate.get("ok", false))
		b.pressed.connect(func(): _profile_deliver_voucher(vv))
		box.add_child(b)
		v.add_child(box)


func _profile_housing_reason(reason: String) -> String:
	match reason:
		"housing_missing": return "当前农场还没有对应畜舍，先建一座再来认领"
		"housing_full": return "畜舍已经满了，腾出容量再交付"
		"parcel_full": return "这块地的牧容量到上限了"
		"pen_full": return "全场动物数量到上限了"
		"unknown_species": return "这个物种在当前版本还没开放"
		_: return "暂时交付不了（%s）" % reason


func _profile_deliver_voucher(vv: Dictionary) -> void:
	var sp := String(vv.get("species", ""))
	var res := AnimalManager.receive(sp, "", "voucher:%s" % String(vv.get("id", "")))
	if bool(res.get("ok", false)):
		PlayerProfileStore.mark_voucher_delivered(String(vv.get("id", "")), SaveManager.ensure_farm_id())
		PlayerProfileStore.save_now()
		var animal: Dictionary = res.get("animal", {})
		GameManager.notify("%s 已经到场：%s" % [String(animal.get("name", "新动物")), "记得喂水喂料"])
	else:
		GameManager.notify("交付失败：%s" % _profile_housing_reason(String(res.get("reason", ""))))
	_rebuild()


func _profile_page_history(v: VBoxContainer) -> void:
	v.add_child(_section("农场历程"))
	var rows := MilestoneLedger.ordered()
	if rows.is_empty():
		v.add_child(_hint("还没有历程记录。第一次收获、第一次加工、第一笔交易、第一座设施都会留在这条时间线上。"))
		return
	var seasons := ["春", "夏", "秋", "冬"]
	# 最新的在最上面
	for i in range(rows.size() - 1, -1, -1):
		var e: Dictionary = rows[i]
		var s := clampi(int(e.get("season", 0)), 0, 3)
		var when := "第 %d 年 %s季 第 %d 天" % [int(e.get("year", 1)), seasons[s], int(e.get("day", 0)) + 1]
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 1)
		box.add_child(_label("◆ %s · %s" % [when, String(e.get("title", ""))], 16))
		var detail := String(e.get("detail", ""))
		if detail != "":
			box.add_child(_hint(detail))
		v.add_child(box)


# ================================================================ 村镇（Alderbrook）
func _cycle_state_text(q: Dictionary) -> String:
	var st := String(q.get("state", ""))
	if st == NpcManager.QUEST_COMPLETED:
		return "本周已完成"
	if st == NpcManager.QUEST_EXPIRED:
		return "已过期"
	if st == NpcManager.QUEST_ACCEPTED or st == NpcManager.QUEST_IN_PROGRESS:
		if bool(q.get("ready", false)):
			return "可交付"
		return "进行中（剩 %d 天）" % maxi(0, int(q.get("deadline_day", 0)) - int(TimeManager.day_index) + 1)
	if st == NpcManager.QUEST_AVAILABLE:
		return "可接（剩 %d 天）" % maxi(0, int(q.get("deadline_day", 0)) - int(TimeManager.day_index) + 1)
	return st


func _cycle_place_text(npc_id: String) -> String:
	var act := String(NpcManager.current_activity(npc_id))
	if act != "":
		return "去村镇找%s（这会儿%s）" % [NpcManager.display_name(npc_id), act]
	return "去村镇找%s" % NpcManager.display_name(npc_id)


func _cycle_next_days(q: Dictionary) -> int:
	var next_start := int(q.get("start_day", 0)) + int(q.get("period_days", 7))
	return maxi(1, next_start - int(TimeManager.day_index))


## 公告栏：只读信息入口。公告数据全部来自真实系统（订单状态机 / 营业状态 / 世界时间），
## 没有可接订单时显示明确空状态，不生成假订单、假奖励。
## 社区餐桌周常区：公告栏 / 委托面板只读展示，社区厨房面板带交付按钮
func _append_community_orders(parent: VBoxContainer, interactive: bool) -> void:
	CommunityKitchenManager.ensure_loaded()
	var orders: Array = CommunityKitchenManager.weekly_orders_current()
	parent.add_child(_section("社区餐桌周常（%d 条 · 每 7 天一轮 · 5 天期限）" % orders.size()))
	parent.add_child(_hint("社区会堂公共灶台接的邻里餐食单，累计已送出 %d 份社区餐食。做好社区餐食后到会堂公共灶台交付；餐食要放在背包里。" % CommunityKitchenManager.delivered_total))
	if orders.is_empty():
		parent.add_child(_hint("这周社区餐桌没有贴出采购单。"))
		return
	var today := int(TimeManager.day_index)
	for raw in orders:
		var o: Dictionary = raw
		var ost := String(o.get("state", ""))
		var mark := "·"
		if ost == CommunityKitchenManager.ORDER_DELIVERED:
			mark = "✓"
		elif ost == CommunityKitchenManager.ORDER_EXPIRED:
			mark = "×"
		var status_text := "进行中"
		if ost == CommunityKitchenManager.ORDER_DELIVERED:
			status_text = "本周已完成"
		elif ost == CommunityKitchenManager.ORDER_EXPIRED:
			status_text = "已过期"
		var head := _label("%s %s　·　发布：%s　[%s]" % [mark, String(o.get("title", "")),
			String(o.get("npc_name", "")), status_text], 16)
		if ost == CommunityKitchenManager.ORDER_EXPIRED:
			head.add_theme_color_override("font_color", Color("#9a8a76"))
		parent.add_child(head)
		parent.add_child(_hint(String(o.get("desc", ""))))
		parent.add_child(_hint("需：%s　·　报酬：%d 金 + %s好感 +%d　·　期限至 %s（第 %d 天）" % [
			String(o.get("needs_text", "")), int(o.get("reward_money", 0)),
			String(o.get("npc_name", "")), int(o.get("reward_rel", 0)),
			TownEventsManager.date_text(int(o.get("deadline_day", today))), int(o.get("deadline_day", today))]))
		var have_parts: Array = []
		for raw_item in o.get("items", []):
			var it: Dictionary = raw_item
			have_parts.append("%s %d/%d" % [String(it.get("name", "")), int(it.get("have", 0)), int(it.get("need", 0))])
		if ost == CommunityKitchenManager.ORDER_DELIVERED:
			parent.add_child(_hint("本周这份订单已交付。下一轮 7 天后刷新。"))
		elif ost == CommunityKitchenManager.ORDER_EXPIRED:
			parent.add_child(_hint("本周已截止，不能交付。下一轮 7 天后刷新。"))
		elif interactive:
			parent.add_child(_hint("背包现状：%s。%s" % ["、".join(PackedStringArray(have_parts)),
				"已经备齐，可以交付" if bool(o.get("ready", false)) else "还没备齐，先去上面公共灶台做几锅"]))
			var tid := String(o.get("template_id", ""))
			var btn := _btn("交付 · 需 %s" % String(o.get("needs_text", "")))
			var tid_copy := tid
			btn.pressed.connect(func() -> void:
				CommunityKitchenManager.deliver_order(tid_copy)
				_rebuild())
			parent.add_child(btn)
		else:
			parent.add_child(_hint("背包现状：%s。%s" % ["、".join(PackedStringArray(have_parts)),
				"已备齐，到会堂公共灶台交付" if bool(o.get("ready", false)) else "还没备齐，到会堂公共灶台现做"]))
	parent.add_child(_hint("✓ 本周已交付 · · 进行中 · × 已过期"))
	_append_community_combos(parent, interactive)


## 组合餐桌：一桌两三道菜，凑齐才收，奖励比单菜高
func _append_community_combos(parent: VBoxContainer, interactive: bool) -> void:
	var combos: Array = CommunityKitchenManager.weekly_combos_current()
	if combos.is_empty():
		return
	parent.add_child(_section("社区组合餐桌（%d 桌 · 一桌凑齐才收）" % combos.size()))
	parent.add_child(_hint("组合单要两三道菜一起交，报酬和好感都比单菜高；成品放背包或社区配膳柜都算。"))
	for raw in combos:
		var c: Dictionary = raw
		var cst := String(c.get("state", ""))
		var mark := "·"
		if cst == CommunityKitchenManager.ORDER_DELIVERED:
			mark = "✓"
		elif cst == CommunityKitchenManager.ORDER_EXPIRED:
			mark = "×"
		var status_text := "进行中"
		if cst == CommunityKitchenManager.ORDER_DELIVERED:
			status_text = "本周已完成"
		elif cst == CommunityKitchenManager.ORDER_EXPIRED:
			status_text = "已过期"
		parent.add_child(_label("%s %s　·　发布：%s　[%s]" % [mark, String(c.get("title", "")),
			String(c.get("npc_name", "")), status_text], 16))
		parent.add_child(_hint(String(c.get("desc", ""))))
		parent.add_child(_hint("需：%s　·　报酬：%d 金 + %s好感 +%d　·　期限至 第 %d 天" % [
			String(c.get("needs_text", "")), int(c.get("reward_money", 0)),
			String(c.get("npc_name", "")), int(c.get("reward_rel", 0)),
			int(c.get("deadline_day", 0))]))
		var have_parts: Array = []
		for raw_item in c.get("items", []):
			var it: Dictionary = raw_item
			have_parts.append("%s %d/%d" % [String(it.get("name", "")), int(it.get("have", 0)), int(it.get("need", 0))])
		if cst == CommunityKitchenManager.ORDER_DELIVERED:
			parent.add_child(_hint("这桌已经上过了，下一轮 7 天后刷新。"))
		elif cst == CommunityKitchenManager.ORDER_EXPIRED:
			parent.add_child(_hint("这桌本周已截止。"))
		else:
			parent.add_child(_hint("背包现状：%s。%s" % ["、".join(PackedStringArray(have_parts)),
				"已经备齐，可以上桌" if bool(c.get("ready", false)) else "还没备齐"]))
			if interactive:
				var cid := String(c.get("template_id", ""))
				var btn := _btn("上这一桌 · 需 %s" % String(c.get("needs_text", "")))
				var cid_copy := cid
				btn.pressed.connect(func() -> void:
					CommunityKitchenManager.deliver_combo(cid_copy)
					_rebuild())
				parent.add_child(btn)


func _build_community_kitchen() -> void:
	CommunityKitchenManager.ensure_loaded()
	CommunityKitchenManager.sync_day()
	title.text = "社区厨房 · 会堂公共灶台"
	var v := _make_scroll()
	var cap := CommunityKitchenManager.batches_cap()
	var bonus := CommunityKitchenManager.batch_bonus()
	v.add_child(_hint("会堂西侧的公共灶台对所有街坊开放：不用扩建自家厨房，也不用带柴火。"
		+ "每锅从背包扣食材、成品直接进背包，今天最多开 %d 锅%s，隔天清晨重新计数。"
		% [cap, ("（累计送出 %d 份，多开 %d 锅）" % [CommunityKitchenManager.delivered_total, bonus]) if bonus > 0 else ""]))
	var used := CommunityKitchenManager.batches_today_used()
	var left := CommunityKitchenManager.batches_left()
	var top := _label("今日公共灶台：%d / %d 锅（还剩 %d 锅）　·　累计送出社区餐食：%d 份" % [
		used, cap, left, CommunityKitchenManager.delivered_total], 16)
	top.add_theme_color_override("font_color", Color("#6b4a26") if left > 0 else Color("#9a8a76"))
	v.add_child(top)
	v.add_child(_hint("食材放在仓库或冰箱里的话，先取到背包里再来；一锅出 2 份，做好的社区餐食 48 小时内交付最新鲜。"))

	v.add_child(_section("公共食谱（每锅 2 份）"))
	for raw in CommunityKitchenManager.recipes_view():
		var r: Dictionary = raw
		var rid := String(r.get("id", ""))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var season_tag := String(r.get("season_text", "四季"))
		var nm := _label("%s　[%s]　·　需：%s" % [String(r.get("output_text", "")), season_tag,
			String(r.get("inputs_text", ""))], 16)
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.add_child(nm)
		var reason := String(r.get("reason", ""))
		var btn_text := "做一锅（剩 %d 锅）" % left if left > 0 else "今日份额用完"
		if not bool(r.get("in_season", true)):
			btn_text = "过季 · %s再做" % season_tag
		var btn := _btn(btn_text)
		btn.disabled = not bool(r.get("can_cook", false))
		var rid_copy := rid
		btn.pressed.connect(func() -> void:
			CommunityKitchenManager.cook(rid_copy)
			_rebuild())
		row.add_child(btn)
		v.add_child(row)
		var desc := _hint("%s　背包已有成品 %d 份。" % [String(r.get("desc", "")), int(r.get("have", 0))])
		v.add_child(desc)
		if not bool(r.get("can_cook", false)) and reason != "":
			var why := _hint("现在做不了：%s" % reason)
			why.add_theme_color_override("font_color", Color("#a2543a"))
			v.add_child(why)

	v.add_child(_section("本周社区餐桌（交给会堂公共灶台）"))
	_append_community_orders(v, true)
	v.add_child(_hint("社区餐食也可以留在背包里自己吃或送人；交到社区餐桌会换成金和发布居民的好感。"))


# ---------------------------------------------------------------- v1.35.0 炉边小馆（Hearth & Ladle）
func _shop_btn(text: String) -> Button:
	var b := _btn(text)
	b.custom_minimum_size = Vector2(0, 44)
	return b


func _shop_back_to_display() -> void:
	mode = "town_shop_display"
	town_shop_active_slot = -1
	_shop_clear_body()
	_build()
	_layout_frame()


func _shop_clear_body() -> void:
	for c in body.get_children():
		body.remove_child(c)
		c.queue_free()


func _build_town_shop_buy() -> void:
	TownShopManager.ensure_loaded()
	title.text = "Hearth & Ladle 炉边小馆 · 待售"
	var v := _make_scroll()
	v.add_child(_hint("村镇南街有一间空着的旧小馆，门前挂着待售木牌。买下后，它就是你在村镇里的第一家店："
		+ "在灶台做出成品菜，摆进六格临街橱窗，定好价位，第二天清晨自动按当日客流结算，"
		+ "货款先存进店里的收银台，等你亲自去领。开业后还能继续升级大橱窗、暖灯招牌与堂食角。"))
	v.add_child(_section("购房契约"))
	v.add_child(_label("房产：Hearth & Ladle 炉边小馆（永久产权）", 18))
	v.add_child(_label("价格：%d 金　·　一次性买断，无日租、不赊账" % TownShopManager.shop_price(), 18))
	v.add_child(_label("你现在的钱袋：%d 金" % int(EconomyManager.money), 18))
	v.add_child(_hint("包含：20×11 小馆室内、北墙 %d 格陈列橱窗（每格最多 %d 份，共 %d 份）、收银台与账本。"
		% [TownShopManager.slots_count(), TownShopManager.stack_limit(), TownShopManager.stack_limit() * TownShopManager.slots_count()]))
	v.add_child(_hint("经营口径：只收背包里做好的成品食物（生食材、材料不收）；每格只能放同菜品、同品质；"
		+ "按成色与保鲜定价，实惠 / 市价 / 精品三档会影响客流；过期菜会在结算时自动下架记损耗。"))
	var can_buy := not TownShopManager.is_owned() and EconomyManager.can_afford(TownShopManager.shop_price())
	var buy_btn := _btn_wide("确认买下 · 支付 %d 金" % TownShopManager.shop_price(), func() -> void:
		var res := TownShopManager.buy_shop()
		GameManager.notify(String(res.get("message", "")))
		if bool(res.get("ok", false)):
			close()
			GameManager.request_enter("town_shop")
		else:
			_rebuild())
	buy_btn.disabled = not can_buy
	v.add_child(buy_btn)
	if not TownShopManager.is_owned() and not can_buy:
		var warn := _hint("还差 %d 金。多种地、做菜或去市场卖货，攒够了再来。" % (TownShopManager.shop_price() - int(EconomyManager.money)))
		warn.add_theme_color_override("font_color", Color("#a2543a"))
		v.add_child(warn)
	var back_btn := _btn_wide("先不买，回村镇看看", func() -> void: close())
	v.add_child(back_btn)


func _build_town_shop_display() -> void:
	TownShopManager.ensure_loaded()
	title.text = "炉边小馆 · 临街橱窗"
	if not TownShopManager.is_owned():
		body.add_child(_hint("这间小馆还没买下，先去门前看看待售木牌。"))
		body.add_child(_btn_wide("关闭", func() -> void: close()))
		return
	var v := _make_scroll()
	var pv := TownShopManager.preview_traffic()
	var snap: Dictionary = pv.get("snap", {})
	var top := _label("今日预估客流：约 %d 人　·　收银台待领：%d 金" % [int(pv.get("guests", 0)), TownShopManager.pending_cash], 17)
	top.add_theme_color_override("font_color", Color("#6b4a26"))
	v.add_child(top)
	var tags: Array = []
	tags.append("天气 %s" % String(snap.get("weather_name", "晴")))
	if bool(snap.get("fair", false)):
		tags.append("集市日 +2")
	if String(snap.get("festival_name", "")) != "":
		tags.append("%s +4" % String(snap.get("festival_name", "")))
	tags.append("品类多样性 +%d%%" % int(round(float(pv.get("diversity_bonus", 0.0)) * 100.0)))
	var up_names: Array = []
	for raw_uid in TownShopManager.owned_upgrades():
		up_names.append(TownShopManager.upgrade_name(String(raw_uid)))
	if not up_names.is_empty():
		tags.append("升级 " + "、".join(up_names))
	v.add_child(_hint("客流口径：基础 6 + 声望加成，%s；最终人数还会乘各格定价档的加权倍率。" % " · ".join(tags)))
	v.add_child(_hint("每格只能放同菜品、同品质，最多 %d 份；从背包取出时质量按原批次走。点「选菜上架」从背包挑成品，"
		% TownShopManager.stack_limit() + "上架后随时可改档或整格取回。明日 00:00 自动结算，过期菜会先自动下架记损耗。"))
	var up_row := HBoxContainer.new()
	up_row.add_theme_constant_override("separation", 8)
	var up_btn := _shop_btn("小馆升级")
	up_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	up_btn.pressed.connect(func() -> void:
		mode = "town_shop_upgrade"
		town_shop_active_slot = -1
		town_shop_confirm_remove = -1
		_shop_clear_body()
		_build()
		_layout_frame())
	up_row.add_child(up_btn)
	var staff_btn := _shop_btn("看店学徒")
	staff_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	staff_btn.pressed.connect(func() -> void:
		mode = "town_shop_staff"
		town_shop_active_slot = -1
		town_shop_confirm_remove = -1
		_shop_clear_body()
		_build()
		_layout_frame())
	up_row.add_child(staff_btn)
	var promo_btn := _shop_btn("套餐促销")
	promo_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	promo_btn.pressed.connect(func() -> void:
		mode = "town_shop_promo"
		town_shop_active_slot = -1
		town_shop_confirm_remove = -1
		_shop_clear_body()
		_build()
		_layout_frame())
	up_row.add_child(promo_btn)
	var refresh_btn := _shop_btn("刷新")
	refresh_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	refresh_btn.pressed.connect(func() -> void: _rebuild())
	up_row.add_child(refresh_btn)
	v.add_child(up_row)
	var staff_line := "看店学徒：%s（每天清晨自动代收并补货）" % ("已上岗 · " + TownShopManager.staff_name() if TownShopManager.staff_hired else "未雇佣")
	v.add_child(_hint(staff_line))
	var cur_combo := TownShopManager.current_combo_id()
	var combo_text := "未挂套餐牌"
	if cur_combo != "":
		combo_text = "「%s」%s" % [TownShopManager.combo_name(cur_combo), "（已备齐，结算生效）" if TownShopManager.is_combo_ready_now(cur_combo) else "（尚未备齐）"]
	v.add_child(_hint("今日促销：%s（客流 ×%.2f / 售价 ×%.2f）　·　套餐牌：%s" % [
		TownShopManager.promo_name(TownShopManager.current_promo_id()),
		float(TownShopManager.promo_def(TownShopManager.current_promo_id()).get("traffic_mult", 1.0)),
		float(TownShopManager.promo_def(TownShopManager.current_promo_id()).get("price_mult", 1.0)), combo_text]))
	v.add_child(_hint("目前开放 %d 格橱窗，共可摆 %d 份成品；升级后立刻生效。" % [TownShopManager.slots_count(), TownShopManager.slots_count() * TownShopManager.stack_limit()]))
	for i in TownShopManager.slots_count():
		v.add_child(_shop_slot_card(i))
	v.add_child(_hint("今日已结算过？账本在收银台；同一营业日只会结算一次。"))


func _shop_slot_card(i: int) -> Control:
	var tv := TownShopManager.tray_view(i)
	var card := PanelContainer.new()
	card.theme_type_variation = "SlotCard"
	card.custom_minimum_size = Vector2(0, 60)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	card.add_child(v)
	if bool(tv.get("empty", true)):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var lab := _label("第 %d 格　·　空（最多 %d 份）" % [i + 1, TownShopManager.stack_limit()], 16)
		lab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(lab)
		var pick := _shop_btn("选菜上架")
		pick.pressed.connect(func() -> void:
			town_shop_active_slot = i
			town_shop_confirm_remove = -1
			mode = "town_shop_pick"
			_shop_clear_body()
			_build()
			_layout_frame())
		row.add_child(pick)
		v.add_child(row)
		return card
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	var icon := TextureRect.new()
	icon.texture = host.call("icon_for_item", String(tv.get("item_id", "")))
	icon.custom_minimum_size = Vector2(42, 42)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	top.add_child(icon)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 1)
	info.add_child(_label("%s　·　%s　·　%d/%d 份" % [String(tv.get("name", "")), String(tv.get("quality_name", "")), int(tv.get("qty", 0)), int(tv.get("cap", 12))], 16))
	var base_line_price := int(tv.get("unit_price", 0))
	var sale_line_price := int(tv.get("sale_price", base_line_price))
	var fresh_line := "单价 %d 金　·　保鲜 %d%%" % [sale_line_price, int(tv.get("fresh_percent", 100))]
	if sale_line_price != base_line_price:
		fresh_line = "标价 %d 金 → 促销预估 %d 金　·　保鲜 %d%%" % [base_line_price, sale_line_price, int(tv.get("fresh_percent", 100))]
	if int(tv.get("expired", 0)) > 0:
		fresh_line += "　·　变质 %d 份（取出将丢弃）" % int(tv.get("expired", 0))
	var sub := _hint(fresh_line)
	info.add_child(sub)
	top.add_child(info)
	if int(tv.get("qty", 0)) < int(tv.get("cap", 12)):
		var add_btn := _shop_btn("补货")
		add_btn.pressed.connect(func() -> void:
			town_shop_active_slot = i
			town_shop_confirm_remove = -1
			mode = "town_shop_pick"
			_shop_clear_body()
			_build()
			_layout_frame())
		top.add_child(add_btn)
	var confirming := town_shop_confirm_remove == i
	var rm_btn := _shop_btn("确认丢弃并取出" if confirming else "取出")
	rm_btn.pressed.connect(func() -> void:
		var res := TownShopManager.remove_tray(i, confirming)
		if String(res.get("reason", "")) == "expired_confirm":
			town_shop_confirm_remove = i
			GameManager.notify(String(res.get("message", "")))
			_rebuild()
		else:
			town_shop_confirm_remove = -1
			GameManager.notify(String(res.get("message", "")))
			if bool(res.get("ok", false)):
				_rebuild())
	top.add_child(rm_btn)
	v.add_child(top)
	var tier_row := HBoxContainer.new()
	tier_row.add_theme_constant_override("separation", 6)
	var tl := _label("定价档：", 15)
	tier_row.add_child(tl)
	for raw_tid in TownShopManager.tier_ids():
		var tid := String(raw_tid)
		var td := TownShopManager.tier_def(tid)
		var b := _shop_btn("%s%s ×%.2f" % ["● " if tid == String(tv.get("tier", "market")) else "", String(td.get("name", tid)), float(td.get("price_mult", 1.0))])
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.disabled = tid == String(tv.get("tier", "market"))
		var idx := i
		var nt := tid
		b.pressed.connect(func() -> void:
			var rr := TownShopManager.change_tier(idx, nt)
			GameManager.notify(String(rr.get("message", "")))
			_rebuild())
		tier_row.add_child(b)
	v.add_child(tier_row)
	var tip := _hint("客流倍率：实惠 ×1.20，市价 ×1.00，精品 ×0.80；售价基准按原价 × 品质系数 × 档位倍率。")
	tip.add_theme_font_size_override("font_size", 12)
	v.add_child(tip)
	return card


func _build_town_shop_upgrade() -> void:
	TownShopManager.ensure_loaded()
	title.text = "炉边小馆 · 小馆升级"
	if not TownShopManager.is_owned():
		body.add_child(_hint("还没买下炉边小馆。"))
		body.add_child(_btn_wide("关闭", func() -> void: close()))
		return
	var v := _make_scroll()
	var pv := TownShopManager.preview_traffic()
	v.add_child(_label("当前橱窗：%d 格（每格 %d 份，共 %d 份）" % [
		TownShopManager.slots_count(), TownShopManager.stack_limit(),
		TownShopManager.slots_count() * TownShopManager.stack_limit()], 18))
	v.add_child(_label("当前钱袋：%d 金　·　升级后今日预估客流：约 %d 人" % [int(EconomyManager.money), int(pv.get("guests", 0))], 16))
	v.add_child(_hint("小馆升级一次买断、永久生效；三项可任意顺序升级，升级费用直接从钱袋扣除。"))
	for raw_uid in TownShopManager.upgrade_ids():
		var uid := String(raw_uid)
		var def := TownShopManager.upgrade_def(uid)
		var card := PanelContainer.new()
		card.theme_type_variation = "SlotCard"
		var cv := VBoxContainer.new()
		cv.add_theme_constant_override("separation", 6)
		card.add_child(cv)
		var owned_now := TownShopManager.upgrade_owned(uid)
		var head := _label("%s%s" % [String(def.get("name", uid)), "（已升级）" if owned_now else "　·　%d 金" % TownShopManager.upgrade_cost(uid)], 17)
		if owned_now:
			head.add_theme_color_override("font_color", Color("#5c7a45"))
		cv.add_child(head)
		cv.add_child(_hint(String(def.get("desc", ""))))
		if owned_now:
			var done := _shop_btn("已生效")
			done.disabled = true
			cv.add_child(done)
		else:
			var can_buy := EconomyManager.can_afford(TownShopManager.upgrade_cost(uid))
			var ub := _shop_btn("升级「%s」 · 支付 %d 金" % [String(def.get("name", uid)), TownShopManager.upgrade_cost(uid)])
			ub.disabled = not can_buy
			var up_id := uid
			ub.pressed.connect(func() -> void:
				var res := TownShopManager.buy_upgrade(up_id)
				GameManager.notify(String(res.get("message", "")))
				if bool(res.get("ok", false)):
					_rebuild())
			cv.add_child(ub)
			if not can_buy:
				cv.add_child(_hint("还差 %d 金。" % (TownShopManager.upgrade_cost(uid) - int(EconomyManager.money))))
		v.add_child(card)
	v.add_child(_btn_wide("返回橱窗", func() -> void: _shop_back_to_display()))


func _build_town_shop_staff() -> void:
	TownShopManager.ensure_loaded()
	title.text = "炉边小馆 · 看店学徒"
	if not TownShopManager.is_owned():
		body.add_child(_hint("还没买下炉边小馆。"))
		body.add_child(_btn_wide("关闭", func() -> void: close()))
		return
	var v := _make_scroll()
	v.add_child(_label("当前钱袋：%d 金　·　状态：%s" % [int(EconomyManager.money), "已上岗" if TownShopManager.staff_hired else "未雇佣"], 18))
	if TownShopManager.staff_hired:
		v.add_child(_label("%s正在看店" % TownShopManager.staff_name(), 17))
	else:
		v.add_child(_hint("雇一位可靠学徒，让你不用每天亲自跑收银台和补货。"))
	v.add_child(_section("学徒说明"))
	v.add_child(_hint(TownShopManager.staff_desc()))
	v.add_child(_hint("雇佣费：%d 金（一次性）　·　日薪：%d 金（每天清晨从待领货款里扣，待领不足时暂不代收，余额继续累计）" % [TownShopManager.staff_hire_cost(), TownShopManager.staff_daily_wage()]))
	v.add_child(_hint("自动补货规则：只从背包取做好的成品，过期菜不上架；空格按「%s」档上架，已有同菜同品质的格优先补齐，每格最多 %d 份。" % [TownShopManager.tier_name(TownShopManager.staff_default_tier()), TownShopManager.stack_limit()]))
	if TownShopManager.staff_hired:
		var ok_btn := _shop_btn("%s · 已上岗" % TownShopManager.staff_name())
		ok_btn.disabled = true
		v.add_child(ok_btn)
		v.add_child(_section("上岗累计"))
		v.add_child(_label("已代收净额 %d 金　·　已扣日薪 %d 金　·　已自动补货 %d 份" % [
			TownShopManager.staff_total_collected, TownShopManager.staff_total_wages, TownShopManager.staff_total_restocked], 16))
		v.add_child(_hint("学徒会在每天清晨日切结算后自动工作；今天已经跑过就不会重复执行。"))
	else:
		var can_hire := EconomyManager.can_afford(TownShopManager.staff_hire_cost())
		var hire_btn := _shop_btn("雇佣学徒 · 支付 %d 金" % TownShopManager.staff_hire_cost())
		hire_btn.disabled = not can_hire
		hire_btn.pressed.connect(func() -> void:
			var res := TownShopManager.hire_staff()
			GameManager.notify(String(res.get("message", "")))
			_rebuild())
		v.add_child(hire_btn)
		if not can_hire:
			v.add_child(_hint("还差 %d 金。" % (TownShopManager.staff_hire_cost() - int(EconomyManager.money))))
	v.add_child(_btn_wide("返回橱窗", func() -> void: _shop_back_to_display()))


func _build_town_shop_promo() -> void:
	TownShopManager.ensure_loaded()
	title.text = "炉边小馆 · 套餐牌与促销"
	if not TownShopManager.is_owned():
		body.add_child(_hint("还没买下炉边小馆。"))
		body.add_child(_btn_wide("关闭", func() -> void: close()))
		return
	var v := _make_scroll()
	var cur_pid := TownShopManager.current_promo_id()
	var cur_cid := TownShopManager.current_combo_id()
	var pv := TownShopManager.preview_traffic()
	v.add_child(_label("当前促销：%s　·　今日套餐牌：%s" % [
		TownShopManager.promo_name(cur_pid), TownShopManager.combo_name(cur_cid) if cur_cid != "" else "未挂"], 18))
	v.add_child(_label("今日预估客流：约 %d 人　·　收银台待领：%d 金" % [int(pv.get("guests", 0)), TownShopManager.pending_cash], 16))
	v.add_child(_hint("促销和套餐牌都免费切换，明天 00:00 结算刚结束的营业日时生效；同一天结算只结一次。"
		+ "套餐牌要在开卖时「套餐里的每道菜都还有货」才算备齐，备齐后加客流、套餐成员菜还享受套餐加价。"))
	v.add_child(_section("今日促销（对全部橱窗菜生效）"))
	for raw_pid in TownShopManager.promo_ids():
		var pid := String(raw_pid)
		var pdef := TownShopManager.promo_def(pid)
		var card := PanelContainer.new()
		card.theme_type_variation = "SlotCard"
		var cv := VBoxContainer.new()
		cv.add_theme_constant_override("separation", 6)
		card.add_child(cv)
		var head := _label("%s%s" % [String(pdef.get("name", pid)), "（使用中）" if pid == cur_pid else ""], 17)
		if pid == cur_pid:
			head.add_theme_color_override("font_color", Color("#5c7a45"))
		cv.add_child(head)
		cv.add_child(_hint(String(pdef.get("desc", ""))))
		if pid == cur_pid:
			var cur_btn := _shop_btn("正在使用")
			cur_btn.disabled = true
			cv.add_child(cur_btn)
		else:
			var pb := _shop_btn("使用「%s」" % String(pdef.get("name", pid)))
			var use_id := pid
			pb.pressed.connect(func() -> void:
				var res := TownShopManager.set_promo(use_id)
				GameManager.notify(String(res.get("message", "")))
				if bool(res.get("ok", false)):
					_rebuild())
			cv.add_child(pb)
		v.add_child(card)
	v.add_child(_section("今日套餐牌（备齐全部套餐菜才生效）"))
	if cur_cid != "":
		var off_btn := _shop_btn("撤下当前套餐牌")
		off_btn.pressed.connect(func() -> void:
			var res := TownShopManager.set_combo("")
			GameManager.notify(String(res.get("message", "")))
			_rebuild())
		v.add_child(off_btn)
	for raw_cid in TownShopManager.combo_ids():
		var cid := String(raw_cid)
		var cdef := TownShopManager.combo_def(cid)
		var card2 := PanelContainer.new()
		card2.theme_type_variation = "SlotCard"
		var cv2 := VBoxContainer.new()
		cv2.add_theme_constant_override("separation", 6)
		card2.add_child(cv2)
		var cname := String(cdef.get("name", cid))
		var selected := cid == cur_cid
		var head2 := _label("%s%s" % [cname, "（已挂牌）" if selected else ""], 17)
		if selected:
			head2.add_theme_color_override("font_color", Color("#5c7a45"))
		cv2.add_child(head2)
		cv2.add_child(_hint(String(cdef.get("desc", ""))))
		var missing := TownShopManager.combo_missing_items(cid)
		var item_parts: Array = []
		var items := TownShopManager.combo_items(cid)
		for j in items.size():
			var it := String(items[j])
			var nm := String(InventoryManager.get_def(it).get("name", it))
			item_parts.append("%s %s" % ["✓" if not missing.has(it) else "✗", nm])
		var ready_now := missing.is_empty()
		var state_txt := "已备齐" if ready_now else "还缺 %d 样" % missing.size()
		var bonus_txt := "客流 +%d 人 · 套餐菜售价 ×%.2f · 当前：%s" % [
			int(cdef.get("traffic_bonus", 0)), float(cdef.get("price_mult", 1.0)), state_txt]
		var line_lab := _hint("套餐菜：" + " + ".join(item_parts) + "　·　" + bonus_txt)
		if ready_now:
			line_lab.add_theme_color_override("font_color", Color("#5c7a45"))
		cv2.add_child(line_lab)
		if selected:
			var done2 := _shop_btn("当前套餐牌")
			done2.disabled = true
			cv2.add_child(done2)
		else:
			var cb := _shop_btn("挂上「%s」" % cname)
			var use_cid := cid
			cb.pressed.connect(func() -> void:
				var res := TownShopManager.set_combo(use_cid)
				GameManager.notify(String(res.get("message", "")))
				if bool(res.get("ok", false)):
					_rebuild())
			cv2.add_child(cb)
		v.add_child(card2)
	v.add_child(_btn_wide("返回橱窗", func() -> void: _shop_back_to_display()))


func _build_town_shop_pick() -> void:
	TownShopManager.ensure_loaded()
	if not TownShopManager.is_owned():
		title.text = "炉边小馆"
		body.add_child(_hint("还没买下炉边小馆。"))
		body.add_child(_btn_wide("返回", func() -> void: close()))
		return
	var si := town_shop_active_slot
	if si < 0 or si >= TownShopManager.slots_count():
		si = 0
	title.text = "选择上架菜品 · 第 %d 格" % (si + 1)
	var tv := TownShopManager.tray_view(si)
	var v := _make_scroll()
	var free := int(tv.get("cap", 12)) - int(tv.get("qty", 0)) if not bool(tv.get("empty", true)) else int(tv.get("cap", 12))
	var occ_text := "空格，可放任意成品食物"
	if not bool(tv.get("empty", true)):
		occ_text = "已有【%s · %s】，只能补同菜品、同品质（还可补 %d 份）" % [String(tv.get("name", "")), String(tv.get("quality_name", "")), free]
	v.add_child(_hint("第 %d 格：%s。" % [si + 1, occ_text]))
	var entries := TownShopManager.bag_food_entries()
	var shown := 0
	for raw in entries:
		var e: Dictionary = raw
		if free <= 0:
			break
		if not bool(tv.get("empty", true)):
			if String(e.item_id) != String(tv.item_id) or String(e.quality) != String(tv.quality):
				continue
		shown += 1
		var card := PanelContainer.new()
		card.theme_type_variation = "SlotCard"
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		card.add_child(row)
		var icon := TextureRect.new()
		icon.texture = host.call("icon_for_item", String(e.item_id))
		icon.custom_minimum_size = Vector2(42, 42)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		row.add_child(icon)
		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.add_theme_constant_override("separation", 1)
		info.add_child(_label("%s　·　%s　×%d" % [String(e.name), String(e.quality_name), int(e.count)], 16))
		var fl := "品类：%s　·　保鲜 %d%%（剩 %.1f 小时）" % [String(e.category), int(e.fresh_percent), float(e.hours_left)] if float(e.hours_left) < 990.0 else "品类：%s　·　旧批次（无保鲜衰减）" % String(e.category)
		info.add_child(_hint(fl))
		row.add_child(info)
		var n := mini(int(e.count), free)
		var es := _shop_btn("变质，不可上架" if bool(e.expired) else "上架 %d 份" % n)
		es.disabled = bool(e.expired) or n <= 0
		var item_id := String(e.item_id)
		var qual := String(e.quality)
		var bid := String(e.batch_id)
		var count := n
		var slot_i := si
		es.pressed.connect(func() -> void:
			var r := TownShopManager.place_from_bag(item_id, qual, bid, "market", count, slot_i)
			GameManager.notify(String(r.get("message", "")))
			if bool(r.get("ok", false)):
				_shop_back_to_display()
			else:
				_rebuild())
		row.add_child(es)
		v.add_child(card)
	if shown == 0:
		v.add_child(_hint("背包里没有能上架到这一格的成品食物。先去厨房或作坊做点菜、装进背包再来。"))
	v.add_child(_btn_wide("返回橱窗", func() -> void: _shop_back_to_display()))


func _build_town_shop_register() -> void:
	TownShopManager.ensure_loaded()
	title.text = "炉边小馆 · 收银台与账本"
	if not TownShopManager.is_owned():
		body.add_child(_hint("还没买下炉边小馆。"))
		body.add_child(_btn_wide("关闭", func() -> void: close()))
		return
	var v := _make_scroll()
	var top := _label("收银台待领：%d 金" % TownShopManager.pending_cash, 20)
	top.add_theme_color_override("font_color", Color("#6b4a26"))
	v.add_child(top)
	v.add_child(_hint("昨日营业款先存在这里，点「全部领取」才会进钱袋；不领取没有利息，也不会丢。"))
	if TownShopManager.staff_hired:
		v.add_child(_hint("看店学徒已上岗：每天清晨结算后会自动代收待领货款（先扣 %d 金日薪；待领不足时先累计，够了再结），并自动把背包成品补进橱窗。" % TownShopManager.staff_daily_wage()))
	else:
		v.add_child(_hint("还没有雇看店学徒；在橱窗顶部点「看店学徒」可以雇佣，之后每天清晨自动代收与补货。"))
	var collect_btn := _btn_wide("全部领取（%d 金）" % TownShopManager.pending_cash if TownShopManager.pending_cash > 0 else "暂无可领货款", func() -> void:
		var res := TownShopManager.collect_cash()
		GameManager.notify(String(res.get("message", "")))
		_rebuild())
	collect_btn.disabled = TownShopManager.pending_cash <= 0
	v.add_child(collect_btn)
	v.add_child(_section("累计经营"))
	v.add_child(_label("累计售出 %d 份　·　累计营业额 %d 金　·　钱袋现有 %d 金" % [
		TownShopManager.total_sold, TownShopManager.total_revenue, int(EconomyManager.money)], 16))
	v.add_child(_hint("每日 00:00 自动结算刚结束的营业日：过期菜先下架记损耗，剩余存货按客流分配卖出；"
		+ "同一天只结一次。没上架的日子不会产生空账本。"))
	v.add_child(_section("最近结算（近 7 个营业日）"))
	var entries := TownShopManager.ledger_recent()
	if entries.is_empty():
		v.add_child(_hint("账本还是空的。在橱窗上架成品菜，过一夜再来收银台看第一笔流水。"))
	else:
		var idx := entries.size() - 1
		while idx >= 0:
			var e: Dictionary = entries[idx]
			var head := "%s　·　客流 %d 人　·　售出 %d 份　·　入账 %d 金" % [
				String(e.get("date_text", "第%d天" % int(e.get("day", 0)))),
				int(e.get("guests", 0)), int(e.get("sold", 0)), int(e.get("revenue", 0))]
			var hl := _label(head, 16)
			hl.add_theme_color_override("font_color", Color("#6b4a26"))
			v.add_child(hl)
			var tags: Array = ["天气 %s" % String(e.get("weather_name", ""))]
			if bool(e.get("fair", false)):
				tags.append("集市日")
			if String(e.get("festival_name", "")) != "":
				tags.append(String(e.get("festival_name", "")))
			tags.append("品类多样性 +%d%%" % int(round(float(e.get("diversity_bonus", 0.0)) * 100.0)))
			if String(e.get("promo_id", "none")) != "none":
				tags.append("促销 %s" % String(e.get("promo_name", "")))
			if bool(e.get("combo_active", false)):
				tags.append("套餐 %s +%d 人" % [String(e.get("combo_name", "")), int(e.get("combo_bonus_guests", 0))])
			v.add_child(_hint("　".join(tags)))
			for raw in e.get("lines", []):
				var l: Dictionary = raw
				if int(l.get("sold", 0)) <= 0 and int(l.get("lost", 0)) <= 0:
					continue
				var txt := "　·　第%d格 %s（%s · %s）售 %d 份 × %d 金 = %d 金；剩 %d 份" % [
					int(l.get("slot", 0)) + 1, String(l.get("name", "")), String(l.get("quality_name", "")),
					String(l.get("tier_name", "")), int(l.get("sold", 0)), int(l.get("unit_price", 0)),
					int(l.get("subtotal", 0)), int(l.get("remaining", 0))]
				if int(l.get("combo_bonus", 0)) > 0:
					txt += "（含套餐加成 +%d 金）" % int(l.get("combo_bonus", 0))
				if int(l.get("lost", 0)) > 0:
					txt += "；损耗 %d 份（按标价约 %d 金）" % [int(l.get("lost", 0)), int(l.get("lost_value", 0))]
				v.add_child(_hint(txt))
			if int(e.get("lost", 0)) > 0:
				var ll := _hint("本日过期下架损耗：%d 份（约 %d 金未售出）" % [int(e.get("lost", 0)), int(e.get("lost_value", 0))])
				ll.add_theme_color_override("font_color", Color("#a2543a"))
				v.add_child(ll)
			idx -= 1
	v.add_child(_btn_wide("刷新账本", func() -> void: _rebuild()))


func _build_town_board() -> void:
	title.text = "奥德布鲁克 · 公告栏"
	body.add_child(_hint("公告栏只负责「看」。接单、签约都要在市场服务台二次确认——"
		+ "这里是入口，不是业务状态的权威存储。公告每天清晨按世界日重算，同一天读档结果一致。"))
	var st := MarketManager.shop_status("")
	var open_text := "营业中" if bool(st.get("open", false)) else String(st.get("reason", "闭店"))
	body.add_child(_hint("今日商店：%s　·　%s　·　%s" % [open_text, TimeManager.get_clock_string(),
		WeatherManager.get_display_summary()]))

	# ---- 一、今日村镇动态（04 号规格：世界日确定性派生，只做通报与真实价格修正）
	var today := int(TimeManager.day_index)
	body.add_child(_section("今日村镇动态 · %s" % TownEventsManager.date_text(today)))
	var evs := TownEventsManager.today_events()
	if evs.is_empty():
		body.add_child(_hint("今天村里安安静静，没有特别的事。"))
	else:
		for raw in evs:
			var e: Dictionary = raw
			var tag := "集市日" if String(e.get("kind", "")) == "fair" else "村镇动态"
			var head := _label("【%s】%s" % [tag, String(e.get("title", ""))], 17)
			head.add_theme_color_override("font_color", Color("#6b4a26"))
			body.add_child(head)
			body.add_child(_hint("发布：%s　·　地点：%s　·　日期：%s" % [
				String(e.get("source", "")), String(e.get("location", "")), TownEventsManager.date_text(today)]))
			body.add_child(_hint(String(e.get("body", ""))))
			body.add_child(_hint("实际效果：%s" % String(e.get("effect_text", ""))))
			if bool(e.get("ambient", false)):
				body.add_child(_hint("说明：纯氛围事件，没有奖励，也不影响价格。"))
			else:
				body.add_child(_hint("说明：只影响今天对应品类的成交价，不改基础价；系统不会另行发奖。"))
	body.add_child(_btn_wide("刷新公告栏", func(): _rebuild()))

	# ---- 二、村镇通知（周期模板 + 节庆/雨天动态通知，带发布日与有效期）
	var notices := TownEventsManager.notices_for_day(today)
	var active_n := 0
	for raw in notices:
		if String((raw as Dictionary).get("status", "")) == "active":
			active_n += 1
	body.add_child(_section("村镇通知（进行中 %d 条 / 共 %d 条）" % [active_n, notices.size()]))
	if notices.is_empty():
		body.add_child(_hint("公告栏今天空着。"))
	else:
		for raw in notices:
			var n: Dictionary = raw
			var expired := String(n.get("status", "")) == "expired"
			var line := _label("【%s】%s" % ["已过期" if expired else "进行中", String(n.get("title", ""))], 16)
			line.add_theme_color_override("font_color", Color("#9a8a76") if expired else Color("#4d3a22"))
			body.add_child(line)
			var period_text := "发布日 %s（第 %d 天）　·　有效期至 %s（第 %d 天）" % [
				TownEventsManager.date_text(int(n.get("publish_day", 0))),
				int(n.get("publish_day", 0)),
				TownEventsManager.date_text(int(n.get("expire_day", 0))),
				int(n.get("expire_day", 0))]
			body.add_child(_hint(period_text))
			body.add_child(_hint(String(n.get("body", ""))))
			var tail := "发布者：%s　·　相关地点：%s" % [String(n.get("source", "")), String(n.get("location", ""))]
			if expired:
				tail += "　·　状态：已过期，不再接受办理"
			else:
				tail += "　·　状态：进行中，还剩 %d 天" % int(n.get("days_left", 0))
			body.add_child(_hint(tail))

	# ---- 二·五、本周居民委托（04 号规格二期扩展：周期模板只读展示，接取仍找 NPC 对话）
	var cquests: Array = NpcManager.cycle_quests_current()
	body.add_child(_section("本周居民委托（%d 条 · 每 7 天一轮）" % cquests.size()))
	if cquests.is_empty():
		body.add_child(_hint("这周公告栏上没有居民委托。"))
	else:
		for raw in cquests:
			var cq: Dictionary = raw
			var cst := String(cq.get("state", ""))
			var expired_q := cst == NpcManager.QUEST_EXPIRED
			var chead := _label("【%s】%s　·　发布：%s" % [_cycle_state_text(cq),
				String(cq.get("title", "")), String(cq.get("npc_name", ""))], 16)
			chead.add_theme_color_override("font_color", Color("#9a8a76") if expired_q else Color("#4d3a22"))
			body.add_child(chead)
			body.add_child(_hint("需：%s　·　报酬：%d 金 + 好感 +%d" % [
				String(cq.get("deliver_text", "")), int(cq.get("reward_money", 0)), int(cq.get("reward_rel", 0))]))
			var dline := "期限：%s（第 %d 天）至 %s（第 %d 天）" % [
				TownEventsManager.date_text(int(cq.get("start_day", 0))), int(cq.get("start_day", 0)),
				TownEventsManager.date_text(int(cq.get("deadline_day", 0))), int(cq.get("deadline_day", 0))]
			if cst == NpcManager.QUEST_AVAILABLE or cst == NpcManager.QUEST_ACCEPTED or cst == NpcManager.QUEST_IN_PROGRESS:
				dline += "　·　还剩 %d 天" % maxi(0, int(cq.get("deadline_day", today)) - today + 1)
			body.add_child(_hint(dline))
			var cline := "接取地点：%s" % _cycle_place_text(String(cq.get("npc", "")))
			if cst == NpcManager.QUEST_ACCEPTED or cst == NpcManager.QUEST_IN_PROGRESS:
				cline += "　·　状态：进行中，带着货找%s交付" % String(cq.get("npc_name", ""))
			elif cst == NpcManager.QUEST_COMPLETED:
				cline += "　·　状态：本周已完成，下周刷新"
			elif cst == NpcManager.QUEST_EXPIRED:
				cline += "　·　状态：已过期，不再接受接取或交付"
			body.add_child(_hint(cline))

	# ---- 二·六、社区餐桌周常（v1.32.0：社区厨房交付，可同公告栏查看）
	_append_community_orders(body, false)

	# ---- 三、已开放的市场订单
	var view := MarketManager.orders_view()
	var avail: Array = view.get("available", [])
	body.add_child(_section("已开放的市场订单（%d 条）" % avail.size()))
	if avail.is_empty():
		body.add_child(_hint("今天没有新的公开订单。公告栏不会凭空生成任务——"
			+ "农场的日常委托仍按原路径在 NPC 对话里接。"))
	else:
		var v := _make_scroll()
		for i in range(mini(avail.size(), 8)):
			var o: Dictionary = avail[i]
			var row := _btn_wide("%s · 需 %s×%d · 报酬 %d 金 · 剩 %d 天" % [
				String(o.get("title", "委托")), String(o.get("item_name", "")),
				int(o.get("need", 1)), int(o.get("reward", 0)), int(o.get("days_left", 0))],
				func(): open("market"))
			v.add_child(row)

	# ---- 四、广场活动预告（集市日 + 节庆）
	body.add_child(_section("广场活动预告"))
	body.add_child(_hint(TownEventsManager.activity_preview_text(today)))

	# ---- 五、委托反馈（只列真实已完成的 NPC 委托，不改任何业务状态）
	body.add_child(_section("近期委托反馈"))
	var done: Array = []
	for qid in NpcManager.quest_state.keys():
		var qs: Dictionary = NpcManager.quest_state[qid]
		if String(qs.get("state", "")) == NpcManager.QUEST_COMPLETED:
			done.append({"id": String(qid), "at": int(qs.get("completed_at", -1))})
	if done.is_empty():
		body.add_child(_hint("还没有已完成的委托。完成 NPC 委托后，村里会在这里留一句谢意。"))
	else:
		done.sort_custom(func(a, b): return int((a as Dictionary).get("at", 0)) > int((b as Dictionary).get("at", 0)))
		for i in range(mini(done.size(), 3)):
			var rec: Dictionary = done[i]
			var qdef := NpcManager.quest_def(String(rec.get("id", "")))
			var qtitle := String(qdef.get("title", ""))
			if qtitle == "":
				qtitle = String(rec.get("id", ""))
			var at := int(rec.get("at", -1))
			var when := "日期未记录"
			if at >= 0:
				when = TownEventsManager.date_text(int(at / TimeManager.MINUTES_PER_DAY))
			body.add_child(_hint("已完成：%s　·　完成于 %s　·　村里已致谢" % [qtitle, when]))

	body.add_child(_section("服务台"))
	body.add_child(_hint("广场东侧的木质服务台是村镇业务的唯一确认点："
		+ "订单接取、行情核对、村镇消息都在那里二次确认。"))
	body.add_child(_btn_wide("打开市场面板（接单/交付）", func(): open("market")))
	body.add_child(_btn_wide("看行情牌", func(): open("town_market")))


## 集市预告：统一读 TownEventsManager（每 7 天一次，由世界日推算）
func _fair_preview() -> String:
	return TownEventsManager.fair_preview_text()


## 行情牌：只读 MarketManager/EconomyManager 算出来的真实参考价。
## 拿不到报价就写「暂无行情」，绝不编一个数字糊弄玩家。
func _build_town_market() -> void:
	title.text = "奥德布鲁克 · 行情牌"
	body.add_child(_hint("牌上只写系统当前算得出的成交参考价；没有数据的品类就空着。"
		+ "价格会随库存与供需变化，最终以柜台确认为准。"))
	var items := MarketManager.shop_items()
	var rows: Array = []
	for it in items:
		# shop_items() 返回的是物品 id 字符串数组，不是字典
		var iid := String(it)
		if iid == "":
			continue
		var q: Dictionary = MarketManager.quote(iid, 1, "sell")
		var unit := int(q.get("unit", 0))
		var stock := MarketManager.stock_of(iid)
		if unit <= 0:
			continue
		rows.append({"id": iid, "name": InventoryManager.item_name(iid), "unit": unit, "stock": stock})
	body.add_child(_section("今日参考价（%d 个品类）" % rows.size()))
	if rows.is_empty():
		body.add_child(_hint("暂无行情：今天还没有可报价的品类。"))
	else:
		var v := _make_scroll()
		for r in rows:
			var d: Dictionary = r
			var row := HBoxContainer.new()
			var nm := _label(String(d["name"]), 16)
			nm.custom_minimum_size = Vector2(220, 0)
			row.add_child(nm)
			var pr := _label("%d 金" % int(d["unit"]), 16)
			pr.custom_minimum_size = Vector2(120, 0)
			row.add_child(pr)
			var sk := _label("店内 %d" % int(d["stock"]), 14)
			sk.add_theme_color_override("font_color", Color("#7a6a55"))
			row.add_child(sk)
			v.add_child(row)
	var st := MarketManager.shop_status("")
	body.add_child(_section("营业状态"))
	body.add_child(_hint("商店：%s　·　下次开门约 %s 分钟后" % [
		"营业中" if bool(st.get("open", false)) else String(st.get("reason", "闭店")),
		str(maxi(0, int(st.get("next_open_minutes", 0))))]))
	body.add_child(_btn_wide("进 Bennett 杂货铺（买卖）", func(): open("shop")))
	body.add_child(_btn_wide("看公告栏", func(): open("town_board")))


## 卧室舒适度对应的精力加成说明（家具铺位面板用）
func _comfort_bonus_text() -> String:
	var c: Dictionary = RoomStateManager.comfort("house")
	var b := int(c.get("bonus", 0))
	if b <= 0:
		return "现在还没有加成，舒适 ≥45 起每档 +5"
	return "现在 +%d" % b


# ================================================================ v1.51.0 橡木塞酒馆
func _build_tavern_buy() -> void:
	TavernManager.ensure_loaded()
	title.text = "橡木塞酒馆 · 炉边巷尽头的旧屋"
	var v := _make_scroll()
	v.add_child(_hint("炉边巷尽头有一栋空了很久的旧屋，窗板钉死、屋顶塌了一角。买下来、再花一笔装修钱，"
		+ "它就是你在村镇的第二家店：白天酿好的酒摆上 12 格酒墙，夜里开门，第二天 00:00 自动结算，"
		+ "货款先落进收银台，等你亲自去领。"))
	v.add_child(_section("买屋与装修"))
	v.add_child(_label("旧屋：%d 金（永久产权，一次买断）" % TavernManager.house_price(), 18))
	v.add_child(_label("装修：%d 金（吧台 / 12 格酒墙 / 24 格酒窖 / 四张卡座）" % TavernManager.decor_price(), 18))
	v.add_child(_label("你现在的钱袋：%d 金" % int(EconomyManager.money), 18))
	v.add_child(_hint("经营口径：酒墙只收装瓶的酒（村庄白 / 村庄红 / 赤岩珍藏 / 桃红 / 霜挂冰酒 / 蜂蜜酒），"
		+ "每格同酒款同品质，最多 12 瓶；一杯按 1/6 瓶算，售价随品质、瓶陈适饮期与定价档浮动。"))
	if not TavernManager.is_owned():
		var can_buy := EconomyManager.can_afford(TavernManager.house_price())
		var bb := _btn_wide("买下旧屋 · 支付 %d 金" % TavernManager.house_price(), func() -> void:
			var r := TavernManager.buy_house()
			GameManager.notify(String(r.get("message", "")))
			_rebuild())
		bb.disabled = not can_buy
		v.add_child(bb)
		if not can_buy:
			var warn := _hint("还差 %d 金。先把酒卖了或多种几茬。" % (TavernManager.house_price() - int(EconomyManager.money)))
			warn.add_theme_color_override("font_color", Color("#a2543a"))
			v.add_child(warn)
	else:
		v.add_child(_label("房子已经买下。", 18))
		if not TavernManager.is_decorated():
			var can_d := EconomyManager.can_afford(TavernManager.decor_price())
			var db := _btn_wide("开始装修 · 支付 %d 金" % TavernManager.decor_price(), func() -> void:
				var r := TavernManager.decorate()
				GameManager.notify(String(r.get("message", "")))
				_rebuild())
			db.disabled = not can_d
			v.add_child(db)
			if not can_d:
				v.add_child(_hint("装修还差 %d 金。" % (TavernManager.decor_price() - int(EconomyManager.money))))
		else:
			v.add_child(_btn_wide("进店看看（已开张）", func() -> void:
				mode = "tavern"
				_rebuild()))
	v.add_child(_btn_wide("先不买，回村镇看看", func() -> void: close()))


var _tavern_focus := ""


## v1.52.0：室内四处独立交互物各自开同一张酒馆面板，但落在对应区块
func _build_tavern_at(which: String) -> void:
	_tavern_focus = which
	_build_tavern()


func _scroll_to_ctrl(ctrl: Control) -> void:
	if ctrl == null or not is_instance_valid(ctrl):
		return
	var n: Node = ctrl.get_parent()
	while n != null and not (n is ScrollContainer):
		n = n.get_parent()
	if n is ScrollContainer:
		(n as ScrollContainer).ensure_control_visible(ctrl)


func _build_tavern() -> void:
	TavernManager.ensure_loaded()
	title.text = "橡木塞酒馆 · 夜色里的酒墙"
	if not TavernManager.can_open():
		body.add_child(_hint("酒馆还没开张，先去门口买屋、装修。"))
		body.add_child(_btn_wide("关闭", func() -> void: close()))
		return
	var v := _make_scroll()
	var tr := TavernManager.preview_traffic()
	var pv := TavernManager.preview_revenue()
	v.add_child(_hint("今晚预估客流约 %d 人（基础 %d + 声望 %d + 天气 %d + 集市/节庆 + 酒款多样性 %d%%），"
		% [int(tr.get("guests", 0)), int(tr.get("base", 0)), int(tr.get("rep_level", 0)),
			int(tr.get("weather_adj", 0)), int(round(float(tr.get("diversity_bonus", 0.0)) * 100.0))]
		+ "每位客人喝 1 杯（1/6 瓶）；酒墙现有 %d 杯，最多能供 %d 人。收银台待领 %d 金。"
		% [int(pv.get("cups", 0)), int(pv.get("servings", 0)), TavernManager.pending_cash]))

	var anchors := {}
	# ---------------- 商人客群（v1.53.0）
	var mc := TavernManager.merchant_cfg()
	var mp := TavernManager.preview_merchant()
	var m_sec := _section("门口收货的商人")
	v.add_child(m_sec)
	v.add_child(_hint("商人只整瓶买 fine 及以上的酒，给瓶价 ×%.2f；一晚最多 %d 位、%d 瓶，雷雨夜不来。"
		% [float(mc.get("price_mult", 1.35)), int(mc.get("max_guests", 2)), int(mc.get("nightly_cap", 6))]))
	if int(mp.get("eligible", 0)) <= 0:
		v.add_child(_hint("　酒墙上还没有 fine 或更好的酒，商人不会进门。"))
	elif String(mp.get("blocked", "")) == "storm":
		v.add_child(_hint("　今晚雷雨，路上没人跑单，商人今晚不来。"))
	else:
		v.add_child(_hint("　预估今晚 %d 位商人，整瓶买走 %d 瓶，约 %d 金（实际按日切前的酒墙算）。" % [
			int(mp.get("count", 0)), int(mp.get("bottles", 0)), int(mp.get("revenue", 0))]))
	# ---------------- 定价
	var bar_sec := _section("今晚的定价档")
	anchors["bar"] = bar_sec
	v.add_child(bar_sec)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	for tid in TavernManager.TIER_IDS:
		var td := TavernManager.tier_def(tid)
		var on: bool = TavernManager.current_tier() == tid
		var btn := _btn("%s%s" % [String(td.get("name", tid)), "（当前）" if on else ""])
		btn.disabled = on
		var target := String(tid)
		btn.pressed.connect(func() -> void:
			var r := TavernManager.set_tier(target)
			GameManager.notify(String(r.get("message", "")))
			_rebuild())
		row.add_child(btn)
	v.add_child(row)
	var cur := TavernManager.tier_def(TavernManager.current_tier())
	v.add_child(_hint("售价 ×%.2f · 客流 ×%.2f。%s" % [
		float(cur.get("price_mult", 1.0)), float(cur.get("traffic_mult", 1.0)),
		String(cur.get("note", ""))]))

	# ---------------- 可上架的酒
	v.add_child(_section("背包与仓库里的酒"))
	var any_wine := false
	for cid in ["bag", "warehouse"]:
		for wid in TavernManager.wine_ids():
			for raw in InventoryManager.batches_in(cid, String(wid)):
				var b: Dictionary = raw
				var n := int(b.get("count", 0))
				if n <= 0:
					continue
				any_wine = true
				var item := String(wid)
				var q := String(b.get("quality", ""))
				var bid := String(b.get("batch_id", ""))
				var created := int(b.get("created", 0))
				var ap := WineryManager.bottle_appraisal(item, b) if WineryManager != null else {}
				var bp := TavernManager.bottle_price(item, q, created)
				var cp := int(round(float(bp) / 6.0))
				var line := "%s · %s ×%d · %d 金/瓶（%d 金/杯）· %s" % [
					TavernManager.wine_name(item), InventoryManager.quality_display(q), n,
					bp, cp, WineryManager.bottle_stage_text(String(ap.get("stage", ""))) if not ap.is_empty() else ""]
				var rr := HBoxContainer.new()
				rr.add_theme_constant_override("separation", 6)
				var lb := _label(line, 15)
				lb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				rr.add_child(lb)
				var up := _btn("上墙")
				var c1 := String(cid)
				up.pressed.connect(func() -> void:
					var r := TavernManager.place_to_wall(c1, item, q, bid)
					GameManager.notify(String(r.get("message", "")))
					_rebuild())
				rr.add_child(up)
				var cc := _btn("存窖")
				cc.pressed.connect(func() -> void:
					var r := TavernManager.place_to_cellar(c1, item, q, bid)
					GameManager.notify(String(r.get("message", "")))
					_rebuild())
				rr.add_child(cc)
				v.add_child(rr)
	if not any_wine:
		v.add_child(_hint("背包和仓库里没有装瓶的酒。先去酿酒棚把桶里的酒装成瓶。"))

	# ---------------- 酒墙
	var wall_sec := _section("酒墙 · %d 格（每格 %d 瓶）" % [TavernManager.wall_slots(), TavernManager.wall_capacity()])
	anchors["wall"] = wall_sec
	v.add_child(wall_sec)
	for i in TavernManager.wall_slots():
		v.add_child(_tavern_wall_row(i))

	# ---------------- 店内陈设（v1.52.0 可解锁独立交互物）
	var up_sec := _section("店里的陈设")
	anchors["upgrade"] = up_sec
	v.add_child(up_sec)
	v.add_child(_hint("墙上、墙角、后窖那几处空位，进去按 E 就能添：壁炉 / 音乐角 / 长条卡座 / 后窖酒桶架。也可以在这里直接点。"))
	for raw_up in TavernManager.interior_defs():
		var ud: Dictionary = raw_up
		var uid := String(ud.get("id", ""))
		var ur := HBoxContainer.new()
		ur.add_theme_constant_override("separation", 6)
		var have := TavernManager.has_interior(uid)
		var ul := _label("%s · %d 金 · %s" % [String(ud.get("name", uid)), int(ud.get("price", 0)),
			"已摆好" if have else String(ud.get("desc", ""))], 15)
		ul.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ur.add_child(ul)
		var ub := _btn("已摆好" if have else "添置")
		ub.disabled = have
		ub.pressed.connect(func() -> void:
			var r := TavernManager.buy_interior(uid)
			GameManager.notify(String(r.get("message", "")))
			_rebuild())
		ur.add_child(ub)
		v.add_child(ur)

	# ---------------- 酒窖
	var cellar_sec := _section("酒窖 · %d 格（存放不衰减）" % TavernManager.cellar_slots())
	anchors["cellar"] = cellar_sec
	v.add_child(cellar_sec)
	var cellar_empty := true
	for i in TavernManager.cellar_slots():
		var s: Dictionary = TavernManager.cellar_slot(i)
		if TavernManager.slot_qty(s) <= 0:
			continue
		cellar_empty = false
		var rr2 := HBoxContainer.new()
		rr2.add_theme_constant_override("separation", 6)
		var lb2 := _label("%d. %s · %s ×%d" % [i + 1, TavernManager.wine_name(String(s.get("item_id", ""))),
			InventoryManager.quality_display(String(s.get("quality", ""))), TavernManager.slot_qty(s)], 15)
		lb2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rr2.add_child(lb2)
		var idx := i
		var to_wall := _btn("上墙")
		to_wall.pressed.connect(func() -> void:
			var r := TavernManager.cellar_to_wall(idx)
			GameManager.notify(String(r.get("message", "")))
			_rebuild())
		rr2.add_child(to_wall)
		var take := _btn("取出")
		take.pressed.connect(func() -> void:
			var r := TavernManager.take_from_cellar(idx)
			GameManager.notify(String(r.get("message", "")))
			_rebuild())
		rr2.add_child(take)
		v.add_child(rr2)
	if cellar_empty:
		v.add_child(_hint("　酒窖还空着。存进来的酒不会因为瓶陈掉价，适合压着等适饮期。"))

	# ---------------- 收银台
	var reg_sec := _section("收银台")
	anchors["register"] = reg_sec
	v.add_child(reg_sec)
	v.add_child(_label("待领营业额：%d 金" % TavernManager.pending_cash, 18))
	var collect := _btn_wide("领取待收货款", func() -> void:
		var r := TavernManager.collect_cash()
		GameManager.notify(String(r.get("message", "")))
		_rebuild())
	collect.disabled = TavernManager.pending_cash <= 0
	v.add_child(collect)
	var hist := TavernManager.ledger_entries(7)
	if hist.is_empty():
		v.add_child(_hint("还没有营业记录。摆上酒，过了今晚 00:00 就会有第一笔账。"))
	else:
		v.add_child(_hint("近 %d 个营业日：" % hist.size()))
		for raw in hist:
			var e: Dictionary = raw
			var tail := "断货" if bool(e.get("stockout", false)) else ""
			if int(e.get("merchant_bottles", 0)) > 0:
				tail += " · 商人 %d 位整瓶 %d 瓶（%d 金）" % [
					int(e.get("merchant_guests", 0)), int(e.get("merchant_bottles", 0)), int(e.get("merchant_revenue", 0))]
			v.add_child(_hint("　%s · %s · %d 位客人 · %d 杯 · %d 金 %s" % [
				String(e.get("date_text", "")), String(e.get("tier_name", "")),
				int(e.get("guests", 0)), int(e.get("cups_sold", 0)), int(e.get("revenue", 0)), tail]))
	v.add_child(_btn_wide("关上店门（Esc）", func() -> void: close()))
	if _tavern_focus != "":
		var target: Control = anchors.get(_tavern_focus, null)
		_tavern_focus = ""
		if target != null:
			await get_tree().create_timer(0.25).timeout
			_scroll_to_ctrl(target)


func _tavern_wall_row(i: int) -> Control:
	var slot: Dictionary = TavernManager.wall_slot(i)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	if slot.is_empty() or TavernManager.slot_cups(slot) <= 0:
		box.add_child(_hint("%d. 空格" % (i + 1)))
		return box
	var item := String(slot.get("item_id", ""))
	var q := String(slot.get("quality", ""))
	var qty := TavernManager.slot_qty(slot)
	var cups := TavernManager.slot_cups(slot)
	var created := 0
	var bs: Array = slot.get("batches", [])
	if not bs.is_empty():
		created = int((bs[0] as Dictionary).get("created", 0))
	var bp := TavernManager.bottle_price(item, q, created)
	var line := "%d. %s · %s · %d 瓶 / %d 杯 · %d 金/瓶" % [
		i + 1, TavernManager.wine_name(item), InventoryManager.quality_display(q), qty, cups, bp]
	box.add_child(_label(line, 16))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var idx := i
	var take := _btn("取下")
	take.pressed.connect(func() -> void:
		var r := TavernManager.take_from_wall(idx)
		GameManager.notify(String(r.get("message", "")))
		_rebuild())
	row.add_child(take)
	var mv := _btn("挪进酒窖")
	mv.disabled = cups != qty * 6
	mv.pressed.connect(func() -> void:
		var r := TavernManager.wall_to_cellar(idx)
		GameManager.notify(String(r.get("message", "")))
		_rebuild())
	row.add_child(mv)
	box.add_child(row)
	return box


# ================================================================ v1.51.0 旧书摊
## v1.57.0：背包里的书翻开后的阅读面板（只这一本，菜谱带原料与步骤，酒谱带全套工序）
func _build_book_reader() -> void:
	var bid := reader_book
	if bid == "" or not RecipeBookManager.is_owned(bid):
		title.text = "翻开的书"
		body.add_child(_empty_state("这本书还没买", "去广场边的旧书摊挑一本。"))
		body.add_child(_btn_wide("合上（Esc）", func() -> void: close()))
		return
	RecipeBookManager.ensure_loaded()
	title.text = "翻书 · %s" % RecipeBookManager.book_name(bid)
	var v := _make_scroll()
	var def := RecipeBookManager.book_def(bid)
	v.add_child(_hint(String(def.get("desc", ""))))
	v.add_child(_hint("书在背包里，随时能翻；纸页抄的是原料多少、几步做完、卖多少钱。"))
	var pages := RecipeBookManager.reader_pages(bid)
	if pages.is_empty():
		v.add_child(_hint("（这本书里还没抄进东西）"))
	for raw in pages:
		var pg: Dictionary = raw
		if pg.has("ingredients"):
			v.add_child(_recipe_page(String(pg.get("id", ""))))
		else:
			v.add_child(_wine_page(String(pg.get("id", ""))))
	v.add_child(_btn_wide("合上书（Esc）", func() -> void: close()))


func _build_recipe_books() -> void:
	RecipeBookManager.ensure_loaded()
	title.text = "旧书摊 · 麦穗与墨"
	var v := _make_scroll()
	v.add_child(_hint("广场边一张旧木桌，摊主把各家各户的方子手抄成册，价压得比酒钱还低。"
		+ "买下一本就等于把那一类菜谱全抄回家——原料多少、几步做完、卖多少钱，书页上都写着。"))
	v.add_child(_label("你现在的钱袋：%d 金" % int(EconomyManager.money), 18))
	for bid in RecipeBookManager.book_ids():
		v.add_child(_recipe_book_block(String(bid)))
	v.add_child(_btn_wide("合上书摊（Esc）", func() -> void: close()))


func _recipe_book_block(book_id: String) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 3)
	var def := RecipeBookManager.book_def(book_id)
	var owned := RecipeBookManager.is_owned(book_id)
	box.add_child(_section("%s　%d 金%s" % [
		RecipeBookManager.book_name(book_id), RecipeBookManager.book_price(book_id),
		"　（已买）" if owned else ""]))
	box.add_child(_hint(String(def.get("desc", ""))))
	var kind := String(def.get("kind", ""))
	if kind == "brewing":
		box.add_child(_hint("收录 %d 款酒的完整酿法（含压榨、发酵、桶陈天数与适饮窗口）。" % RecipeBookManager.item_count(book_id)))
	else:
		var st := RecipeBookManager.learn_stats(book_id)
		box.add_child(_hint("收录 %d 道菜，其中已会做 %d 道。" % [int(st.get("total", 0)), int(st.get("known", 0))]))
	if not owned:
		var can := EconomyManager.can_afford(RecipeBookManager.book_price(book_id))
		var b := _btn("买下 · %d 金" % RecipeBookManager.book_price(book_id))
		var id := book_id
		b.pressed.connect(func() -> void:
			var r := RecipeBookManager.buy(id)
			GameManager.notify(String(r.get("message", "")))
			_rebuild())
		b.disabled = not can
		box.add_child(b)
		if not can:
			box.add_child(_hint("　还差 %d 金。" % (RecipeBookManager.book_price(book_id) - int(EconomyManager.money))))
		return box
	# 已买：书已经进了背包，这里仍展开书页，顺便点明去处
	box.add_child(_hint("书已经放进背包了，随时可以翻开看。"))
	if kind == "brewing":
		for raw in RecipeBookManager.wine_ids(book_id):
			box.add_child(_wine_page(String(raw)))
	else:
		for raw in RecipeBookManager.recipe_ids(book_id):
			box.add_child(_recipe_page(String(raw)))
	return box


func _recipe_page(recipe_id: String) -> Control:
	var pg := RecipeBookManager.recipe_page(recipe_id)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 1)
	if pg.is_empty():
		box.add_child(_hint("（找不到这道菜）"))
		return box
	box.add_child(_label("· %s%s" % [String(pg.get("name", "")),
		"" if bool(pg.get("known", false)) else "（还没做过）"], 16))
	box.add_child(_hint("　原料：%s" % "、".join(PackedStringArray(pg.get("ingredients", [])))))
	for i in (pg.get("steps", []) as Array).size():
		box.add_child(_hint("　%d. %s" % [i + 1, String(pg["steps"][i])]))
	if String(pg.get("desc", "")) != "":
		box.add_child(_hint("　手记：%s" % String(pg.get("desc", ""))))
	return box


func _wine_page(style_id: String) -> Control:
	var pg := RecipeBookManager.wine_page(style_id)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 1)
	if pg.is_empty():
		box.add_child(_hint("（找不到这款酒）"))
		return box
	box.add_child(_label("· %s　%d 金/瓶" % [String(pg.get("name", "")), int(pg.get("price", 0))], 16))
	for i in (pg.get("steps", []) as Array).size():
		box.add_child(_hint("　%d. %s" % [i + 1, String(pg["steps"][i])]))
	return box
