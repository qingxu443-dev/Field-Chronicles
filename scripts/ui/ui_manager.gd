
extends CanvasLayer
## UIManager —— HUD、工具栏、提示、Toast 与面板调度
## PC 与手机共用同一套界面，手机额外显示虚拟摇杆与触屏按钮

const PANEL_SCRIPT := preload("res://scripts/ui/ui_panels.gd")
const TOUCH_SCRIPT := preload("res://scripts/ui/touch_controls.gd")
const MAP_SCRIPT := preload("res://scripts/ui/map_view.gd")

var theme_res: Theme
var root: Control
var top_bar: PanelContainer
var date_label: Label
var clock_label: Label
var weather_label: Label
var money_label: Label
var energy_label: Label
var speed_button: Button
var toolbar: HBoxContainer
var prompt_label: Label
var toast_box: VBoxContainer
var panels: Control
var touch: Control
var map_view: Control
var item_popup: PanelContainer
var popup_icon: TextureRect
var popup_name: Label
var popup_desc: Label

var _panel_close_hint: Label
var _popup_tween: Tween


func _ready() -> void:
	layer = 10
	_build_theme()
	_build_root()
	_build_top_bar()
	_build_toolbar()
	_build_item_popup()
	_build_prompt()
	_build_toast()
	_build_panels()
	_build_touch()
	GameManager.hud = self

	GameManager.toast_requested.connect(show_toast)
	TimeManager.clock_changed.connect(update_hud)
	TimeManager.speed_changed.connect(func(_i): update_hud())
	WeatherManager.weather_changed.connect(update_hud)
	EconomyManager.money_changed.connect(func(_m): update_hud())
	InventoryManager.bag_changed.connect(refresh_toolbar)
	# 委托完成/接取后立刻改顶栏按钮文案，不用等下一次时钟跳动
	NpcManager.quest_changed.connect(func(_qid, _state): update_quest_button())
	update_hud()
	refresh_toolbar()


# ---------------------------------------------------------------- 全局主题
## 视觉 token（《UI 视觉统一》色板与间距的唯一来源，面板不写散落色值）
const TOKENS := {
	"paper": Color("#f6efdd"),
	"paper_deep": Color("#eaddc2"),
	"ink": Color("#3a2c1c"),
	"ink_soft": Color("#6f5d46"),
	"line": Color("#cbb894"),
	"green": Color("#5f7f4a"),
	"green_dark": Color("#48633a"),
	"wood": Color("#8a6642"),
	"wheat": Color("#c9a24a"),
	"danger": Color("#a4483c"),
	"blue": Color("#4f7d86"),
	"purple": Color("#7a6a8f"),
	"space_s": 8,
	"space_m": 12,
	"space_l": 18,
}


func _build_theme() -> void:
	theme_res = Theme.new()
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei UI", "Microsoft YaHei", "Noto Sans CJK SC", "sans-serif"])
	theme_res.default_font = font
	theme_res.default_font_size = 16

	var panel_tex := load("res://art/ui_panel.png") as Texture2D
	var sb := StyleBoxTexture.new()
	sb.texture = panel_tex
	sb.set_texture_margin_all(12)
	sb.content_margin_left = 20
	sb.content_margin_right = 20
	sb.content_margin_top = 14
	sb.content_margin_bottom = 14
	theme_res.set_stylebox("panel", "PanelContainer", sb)
	var slot_tex := load("res://art/ui_slot.png") as Texture2D
	var slot := StyleBoxTexture.new()
	slot.texture = slot_tex
	slot.set_texture_margin_all(12)
	# 格子卡：背包/商店/图鉴共用的"凹槽"底板，和输入框共用一张九宫格
	theme_res.set_stylebox("panel", "SlotCard", slot)

	var btn_tex := load("res://art/ui_button.png") as Texture2D
	for state in ["normal", "hover", "pressed", "disabled"]:
		var b := StyleBoxTexture.new()
		b.texture = btn_tex
		b.set_texture_margin_all(10)
		b.content_margin_left = 16
		b.content_margin_right = 16
		b.content_margin_top = 9
		b.content_margin_bottom = 9
		if state == "hover":
			b.modulate_color = Color(1.06, 1.04, 0.98)
		elif state == "pressed":
			b.modulate_color = Color(0.86, 0.84, 0.78)
		elif state == "disabled":
			b.modulate_color = Color(0.82, 0.79, 0.74)
		theme_res.set_stylebox(state, "Button", b)
	theme_res.set_color("font_color", "Button", TOKENS["ink"])
	theme_res.set_color("font_hover_color", "Button", TOKENS["green_dark"])
	theme_res.set_color("font_pressed_color", "Button", TOKENS["ink"])
	theme_res.set_color("font_disabled_color", "Button", Color("#5b4a36"))
	theme_res.set_color("font_color", "Label", TOKENS["ink"])
	theme_res.set_color("font_color", "CheckButton", TOKENS["ink"])
	theme_res.set_stylebox("normal", "LineEdit", slot)
	theme_res.set_constant("separation", "HBoxContainer", 10)
	theme_res.set_constant("separation", "VBoxContainer", 8)
	theme_res.set_constant("outline_size", "Label", 0)


## SET-3：辅助与缩放即时生效（不触碰存档）
func apply_visual_prefs() -> void:
	if theme_res == null:
		_build_theme()
	var large := SettingsManager != null and SettingsManager.get_bool("accessibility.large_text")
	var contrast := SettingsManager != null and SettingsManager.get_bool("accessibility.high_contrast")
	theme_res.default_font_size = 19 if large else 16
	theme_res.set_color("font_color", "Label", Color("#1d1409") if contrast else TOKENS["ink"])
	theme_res.set_color("font_color", "Button", Color("#1d1409") if contrast else TOKENS["ink"])
	if root != null:
		root.theme = theme_res
	if toast_box != null:
		toast_box.scale = Vector2(1.15, 1.15) if large else Vector2.ONE


func _build_root() -> void:
	root = Control.new()
	root.name = "UIRoot"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = theme_res
	add_child(root)
	_apply_safe_area()
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_apply_safe_area):
		vp.size_changed.connect(_apply_safe_area)


## 刘海屏/挖孔屏/手势条：把整个 HUD 收进安全区，按钮不会被系统栏压住。
## 桌面端没有这类问题，直接归零。
func _apply_safe_area() -> void:
	if root == null:
		return
	var ins := _safe_insets()
	root.offset_left = ins.x
	root.offset_top = ins.y
	root.offset_right = -ins.z
	root.offset_bottom = -ins.w


func _safe_insets() -> Vector4:
	if not (OS.has_feature("android") or OS.has_feature("ios")):
		return Vector4.ZERO
	var win := Vector2(DisplayServer.window_get_size())
	var safe := DisplayServer.get_display_safe_area()
	var vp := get_viewport().get_visible_rect().size
	if win.x <= 0.0 or win.y <= 0.0 or safe.size.x <= 0 or vp.x <= 0.0:
		return Vector4.ZERO
	var sx := vp.x / win.x
	var sy := vp.y / win.y
	var left := maxf(float(safe.position.x) * sx, 0.0)
	var top := maxf(float(safe.position.y) * sy, 0.0)
	var right := maxf((win.x - float(safe.end.x)) * sx, 0.0)
	var bottom := maxf((win.y - float(safe.end.y)) * sy, 0.0)
	# 兜底：安全区读数异常（比如整屏都被判成不安全）时不缩进
	if left + right >= vp.x * 0.5 or top + bottom >= vp.y * 0.5:
		return Vector4.ZERO
	return Vector4(left, top, right, bottom)


func _build_top_bar() -> void:
	top_bar = PanelContainer.new()
	top_bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top_bar.offset_left = 14
	top_bar.offset_top = 10
	top_bar.offset_right = -14
	top_bar.offset_bottom = 62
	top_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(top_bar)

	var h := HBoxContainer.new()
	top_bar.add_child(h)

	date_label = _hud_label("第 1 年 · 春季 · 第 1 天", 18)
	h.add_child(date_label)
	clock_label = _hud_label("06:00", 20)
	h.add_child(clock_label)
	weather_label = _hud_label("晴 18°C", 18)
	h.add_child(weather_label)
	# 精力：干活扣、吃饭补、睡觉回满。放在顶栏里，玩家不用开面板就能看见。
	energy_label = _hud_label("精力 100/100", 18)
	h.add_child(energy_label)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(spacer)

	money_label = _hud_label(EconomyManager.format_money(), 20)
	h.add_child(money_label)

	var map_button := Button.new()
	map_button.text = "探索 (M)"
	map_button.focus_mode = Control.FOCUS_NONE
	map_button.custom_minimum_size = Vector2(88, 34)
	map_button.pressed.connect(func(): open_panel("explore"))
	h.add_child(map_button)

	var facility_button := Button.new()
	facility_button.text = "设施 (B)"
	facility_button.focus_mode = Control.FOCUS_NONE
	facility_button.custom_minimum_size = Vector2(92, 34)
	facility_button.pressed.connect(func(): open_panel("facility"))
	h.add_child(facility_button)

	var land_button := Button.new()
	land_button.text = "土地 (L)"
	land_button.focus_mode = Control.FOCUS_NONE
	land_button.custom_minimum_size = Vector2(80, 34)
	land_button.pressed.connect(func(): open_panel("land"))
	h.add_child(land_button)

	var quest_button := Button.new()
	quest_button.name = "QuestButton"
	quest_button.focus_mode = Control.FOCUS_NONE
	quest_button.custom_minimum_size = Vector2(96, 34)
	quest_button.pressed.connect(func(): open_panel("quests"))
	h.add_child(quest_button)

	var profile_button := Button.new()
	profile_button.text = "档案 (P)"
	profile_button.focus_mode = Control.FOCUS_NONE
	profile_button.custom_minimum_size = Vector2(84, 34)
	profile_button.pressed.connect(func(): open_panel("profile"))
	h.add_child(profile_button)

	speed_button = Button.new()
	speed_button.text = "1x"
	speed_button.focus_mode = Control.FOCUS_NONE
	speed_button.custom_minimum_size = Vector2(64, 34)
	speed_button.pressed.connect(func():
		TimeManager.cycle_speed()
		update_hud())
	h.add_child(speed_button)


## 顶栏"委托"按钮：有进行中的主线时直接显示第几件，让玩家一眼看到当前目标
func update_quest_button() -> void:
	if not is_inside_tree():
		return
	var b := find_child("QuestButton", true, false) as Button
	if b == null:
		return
	var chain: Array = NpcManager.main_chain()
	if chain.is_empty():
		b.text = "委托 (J)"
		return
	var cur: Dictionary = NpcManager.current_main_quest()
	if cur.is_empty():
		b.text = "委托 %d/%d" % [NpcManager.main_done_count(), chain.size()]
		return
	var st := String(cur.get("state", ""))
	if st == "ACCEPTED" and bool(cur.get("ready", false)):
		b.text = "委托 · 可交差"
	elif st == "ACCEPTED":
		b.text = "委托 %d/%d" % [NpcManager.main_done_count(), chain.size()]
	else:
		b.text = "委托 · 有新事"
	b.tooltip_text = String(cur.get("title", ""))


func _hud_label(text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_shadow_color", Color(1, 1, 1, 0.55))
	l.add_theme_constant_override("shadow_offset_x", 0)
	l.add_theme_constant_override("shadow_offset_y", 1)
	return l


func _build_toolbar() -> void:
	toolbar = HBoxContainer.new()
	toolbar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	toolbar.offset_left = -420
	toolbar.offset_right = 420
	toolbar.offset_top = -86
	toolbar.offset_bottom = -22
	toolbar.alignment = BoxContainer.ALIGNMENT_CENTER
	root.add_child(toolbar)


## 室内不显示工具栏：室内没有可耕的地，锄头/水壶在这里没有用处，
## 而工具栏正好压在门口那一格上，站着的人会被挡掉半个身子。
## 背包（Tab）照旧可用，出屋时自动恢复。
func set_hotbar_visible(v: bool) -> void:
	if toolbar == null:
		return
	if toolbar.visible == v:
		return
	toolbar.visible = v
	if not v and item_popup != null:
		item_popup.visible = false
	# 工具栏收起后把提示落到底部，免得「E 离开」正压在门口角色身上
	if prompt_label != null:
		prompt_label.offset_top = -120 if v else -64
		prompt_label.offset_bottom = -92 if v else -36


func hotbar_visible() -> bool:
	return toolbar != null and toolbar.visible


# 切换到某个物品时，在工具栏上方短暂显示它的名字与作用
func _build_item_popup() -> void:
	item_popup = PanelContainer.new()
	item_popup.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	item_popup.offset_left = -250
	item_popup.offset_right = 250
	item_popup.offset_top = -186
	item_popup.offset_bottom = -96
	item_popup.mouse_filter = Control.MOUSE_FILTER_IGNORE
	item_popup.visible = false
	root.add_child(item_popup)

	var h := HBoxContainer.new()
	item_popup.add_child(h)

	popup_icon = TextureRect.new()
	popup_icon.custom_minimum_size = Vector2(40, 40)
	popup_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	popup_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	h.add_child(popup_icon)

	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(v)

	popup_name = Label.new()
	popup_name.add_theme_font_size_override("font_size", 18)
	v.add_child(popup_name)

	popup_desc = Label.new()
	popup_desc.add_theme_font_size_override("font_size", 14)
	popup_desc.add_theme_color_override("font_color", Color("#4b3a24"))
	popup_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(popup_desc)


func _build_prompt() -> void:
	prompt_label = Label.new()
	prompt_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	prompt_label.offset_left = -400
	prompt_label.offset_right = 400
	prompt_label.offset_top = -120
	prompt_label.offset_bottom = -92
	prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	prompt_label.add_theme_font_size_override("font_size", 17)
	prompt_label.add_theme_color_override("font_color", Color("#fff6dc"))
	prompt_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	prompt_label.add_theme_constant_override("shadow_offset_x", 1)
	prompt_label.add_theme_constant_override("shadow_offset_y", 2)
	root.add_child(prompt_label)


func _build_toast() -> void:
	toast_box = VBoxContainer.new()
	toast_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	toast_box.offset_left = -280
	toast_box.offset_right = 280
	toast_box.offset_top = 96
	toast_box.alignment = BoxContainer.ALIGNMENT_CENTER
	toast_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(toast_box)


func _build_panels() -> void:
	map_view = MAP_SCRIPT.new()
	map_view.name = "MapView"
	root.add_child(map_view)
	panels = PANEL_SCRIPT.new()
	panels.name = "Panels"
	root.add_child(panels)
	panels.setup(self)


func toggle_map() -> void:
	if map_view != null:
		map_view.call("toggle")


## 供 InputManager 判断：这点坐标是不是落在摇杆上（触屏移动不该触发用工具）
func touch_blocks_world(pos: Vector2) -> bool:
	if touch != null and touch.has_method("blocks_world_click"):
		return bool(touch.call("blocks_world_click", pos))
	return false


func set_touch_mode(v: bool) -> void:
	GameManager.touch_mode = v
	if touch != null:
		touch.call("set_enabled", v)


func _build_touch() -> void:
	touch = TOUCH_SCRIPT.new()
	touch.name = "TouchControls"
	root.add_child(touch)


# ---------------------------------------------------------------- 数据刷新
func update_hud() -> void:
	if date_label == null:
		return
	# 多地图：顶栏带上当前地图名，玩家切图后能立刻确认「我在哪」
	date_label.text = "%s · %s" % [MapRegistry.display_name(MapRouter.current_map), TimeManager.get_date_string()]
	clock_label.text = TimeManager.get_clock_string()
	weather_label.text = WeatherManager.get_display_summary()
	money_label.text = EconomyManager.format_money()
	if energy_label != null:
		energy_label.text = VitalityManager.status_text()
		energy_label.modulate = Color(1.0, 0.62, 0.55) if VitalityManager.is_low() else Color.WHITE
	# 暂停档位要显眼：手机端手指一滑就点成「暂停」，整局时间原地不动，
	# 玩家只会觉得"这游戏卡死在早上六点"。这里把按钮改成一句能读懂的提示。
	var time_paused := TimeManager.speed_index == 0
	speed_button.text = "▶ 继续" if time_paused else TimeManager.get_speed_name()
	speed_button.modulate = Color(1.0, 0.74, 0.68) if time_paused else Color.WHITE
	speed_button.tooltip_text = "时间已暂停，点这里继续" if time_paused else "点一下切换 暂停 / 1x / 2x"
	update_quest_button()


## 屏幕上最多同时叠 3 条提示：连续挥锄头时同一句话会合并成「… ×N」，
## 而不是一条条往上堆，把整块屏幕糊住
const MAX_TOASTS := 3
var _toasts: Array = []


func show_toast(text: String) -> void:
	if toast_box == null or text.strip_edges() == "":
		return
	_prune_toasts()
	if not _toasts.is_empty():
		var last: Dictionary = _toasts[_toasts.size() - 1]
		if String(last.get("text", "")) == text and is_instance_valid(last.get("panel", null)):
			last["n"] = int(last.get("n", 1)) + 1
			var lbl: Label = last.get("label", null)
			if lbl != null and is_instance_valid(lbl):
				lbl.text = "%s ×%d" % [text, int(last["n"])]
			var old_tw: Tween = last.get("tween", null)
			if old_tw != null and old_tw.is_valid():
				old_tw.kill()
			last["tween"] = _fade_toast(last)
			return
	while _toasts.size() >= MAX_TOASTS:
		var first: Dictionary = _toasts.pop_front()
		if is_instance_valid(first.get("panel", null)):
			(first["panel"] as Node).queue_free()
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.12, 0.1, 0.07, 0.66)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 7
	sb.content_margin_bottom = 7
	panel.add_theme_stylebox_override("panel", sb)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 17)
	l.add_theme_color_override("font_color", Color("#fff8e2"))
	l.add_theme_color_override("font_outline_color", Color(0.15, 0.1, 0.05, 0.9))
	l.add_theme_constant_override("outline_size", 3)
	panel.add_child(l)
	toast_box.add_child(panel)
	var entry := {"panel": panel, "label": l, "text": text, "n": 1, "tween": null}
	entry["tween"] = _fade_toast(entry)
	_toasts.append(entry)


## 单条提示的生命周期：停留 1.8 秒 → 0.4 秒淡出 → 从列表里摘掉
func _fade_toast(entry: Dictionary) -> Tween:
	var panel: Control = entry.get("panel", null)
	var tw := create_tween()
	tw.tween_interval(1.8)
	tw.tween_property(panel, "modulate:a", 0.0, 0.4)
	tw.tween_callback(_on_toast_faded.bind(entry))
	return tw


func _on_toast_faded(entry: Dictionary) -> void:
	_toasts.erase(entry)
	var panel: Variant = entry.get("panel", null)
	if panel != null and is_instance_valid(panel):
		(panel as Control).queue_free()


## 清掉已经被别的途径销毁的条目，避免列表越攒越长
func _prune_toasts() -> void:
	var kept: Array = []
	for e in _toasts:
		if is_instance_valid((e as Dictionary).get("panel", null)):
			kept.append(e)
	_toasts = kept


func set_prompt(text: String) -> void:
	if prompt_label == null:
		return
	if text == "":
		prompt_label.text = ""
		return
	var key := "[E] " if not GameManager.touch_mode else ""
	prompt_label.text = key + text


## P3：打开某台磨坊设施面板（面板内容按实例读 ProductionManager 状态）
func open_mill(instance_id: String) -> void:
	AudioManager.play_ui("ui.open")
	panels.open_mill(instance_id)


## P3：通用加工设施入口（磨坊/果酱作坊/干燥机共用同一面板，按设施 id 过滤配方）
func open_processor(instance_id: String) -> void:
	open_mill(instance_id)


## v1.40.0：打开指定蜂箱的蜂业面板
func open_beehive(instance_id: String) -> void:
	AudioManager.play_ui("ui.open")
	panels.open_beehive(instance_id)


## v1.49.0：打开酿酒棚（压榨 + 三个发酵罐）
func open_winery(instance_id: String) -> void:
	AudioManager.play_ui("ui.open")
	panels.open_winery(instance_id)


func open_logistics(focus_tab: int = 0) -> void:
	AudioManager.play_ui("ui.open")
	panels.open_logistics(focus_tab)


## v1.57.0：翻开背包里的配方书
func open_book(book_id: String) -> void:
	AudioManager.play_ui("ui.open")
	AudioManager.play_sfx("sfx.interior.book_open")
	panels.call("open_book", book_id)


func open_panel(mode: String) -> void:
	AudioManager.play_ui("ui.open")
	if mode == "shop" or mode == "market":
		AudioManager.play_ui("ui.shop_bell")
	panels.open(mode)


## 重画当前面板（数据变了不换面板时用，比如过天后刷新）
func refresh_panel() -> void:
	if panels != null and panels.visible and panels.has_method("refresh"):
		panels.call("refresh")


## 把当前面板滚到底（截图用）
func scroll_panel_end() -> void:
	if panels != null and panels.has_method("scroll_to_end"):
		panels.call("scroll_to_end")


## 面板选中某种设施后进入地图放置模式。真正的材料与落位事务
## 仍由 FacilityBuildService / BuildingManager 负责。
func begin_facility_placement(def_id: String) -> void:
	if panels.visible:
		panels.close()
	var node := get_tree().get_first_node_in_group("facility_placement")
	if node == null:
		GameManager.notify("放置控制器未就绪")
		return
	var res: Dictionary = node.call("begin", def_id)
	if not bool(res.get("ok", false)):
		GameManager.notify(String(res.get("message", "无法开始放置")))


## D6：独立容器面板（冰箱 / 粮桶 / 仓库），不复用仓库界面
func open_container(cid: String) -> void:
	if panels.has_method("open_container"):
		panels.call("open_container", cid)
	else:
		panels.open("warehouse")


## D9：宠物面板（点开哪一只就把那只交给面板）
func open_pet(pid: String) -> void:
	if panels.has_method("open_pet"):
		panels.call("open_pet", pid)
	else:
		panels.open("pet")


func toggle_inventory() -> void:
	if panels.visible:
		panels.close()
	else:
		panels.open("inventory")


# ---------------------------------------------------------------- 工具栏
func refresh_toolbar() -> void:
	if toolbar == null:
		return
	for c in toolbar.get_children():
		c.queue_free()

	var player = GameManager.player
	var selected_tool := 0
	var selected_seed := ""
	var selected_fertilizer := ""
	if player != null:
		selected_tool = int(player.get("selected_tool"))
		selected_seed = String(player.get("selected_seed"))
		selected_fertilizer = String(player.get("selected_fertilizer"))

	# 1–4 固定工具：顺序与 ID 来自 ToolStateService / data/tools.json
	for i in ToolStateService.order.size():
		var tid := String(ToolStateService.order[i])
		var dur := ToolStateService.durability(tid)
		var mx := ToolStateService.max_durability(tid)
		var water_cur := -1
		var water_max := -1
		if ToolStateService.has_resource(tid, ToolStateService.WATER):
			water_cur = ToolStateService.resource_current(tid, ToolStateService.WATER)
			water_max = ToolStateService.resource_max(tid, ToolStateService.WATER)
		var selected := (i == selected_tool and selected_seed == "")
		var b := _tool_slot(tool_icon(String(tid)), ToolStateService.display_name(tid),
			str(i + 1), selected, -1, dur, mx, water_cur, water_max)
		var idx := i
		b.pressed.connect(func(): select_hotbar(idx))
		toolbar.add_child(b)

	var sep := VSeparator.new()
	sep.custom_minimum_size = Vector2(12, 0)
	toolbar.add_child(sep)

	# 5–9 种子槽：引用来自 HotbarService，数量实时读背包
	HotbarService.sync_with_inventory()
	var count := 0
	for entry in HotbarService.entries():
		if String(entry["kind"]) != "seed":
			continue
		var sid := String(entry["id"])
		var def := InventoryManager.get_def(sid)
		var crop_id := String(def.get("crop", ""))
		var art := int(def.get("art", 0))
		var is_sel := (selected_tool == ToolStateService.index_for_tool("tool_seed_bag") and selected_seed == crop_id)
		var b2 := _tool_slot(crop_icon(art), String(def.get("name", sid)), "", is_sel, InventoryManager.get_count(sid))
		var slot_index := ToolStateService.order.size() + count
		b2.pressed.connect(func(): select_hotbar(slot_index))
		toolbar.add_child(b2)
		count += 1

	# 肥料槽：只显示背包里现有的肥料，排在种子之后；与种子互斥，选中后种子袋动作变成施肥
	var fert_index := 0
	for entry in InventoryManager.list_bag():
		var fdef: Dictionary = entry["def"]
		if String(fdef.get("type", "")) != "fertilizer":
			continue
		var fid := String(entry["id"])
		if int(entry["count"]) <= 0:
			continue
		var fert_sel := (selected_fertilizer == fid and selected_seed == "")
		var fb := _tool_slot(item_icon(fid), String(fdef.get("name", fid)), "", fert_sel, int(entry["count"]))
		var fidx := ToolStateService.order.size() + count + fert_index
		fb.pressed.connect(func(): select_hotbar(fidx))
		toolbar.add_child(fb)
		fert_index += 1


# ---------------------------------------------------------------- 工具栏切换
## 工具栏条目：4 件工具 + 背包里的种子。滚轮（hotbar_prev/next）与点击都走 select_hotbar
func hotbar_entries() -> Array:
	var out: Array = []
	for i in ToolStateService.order.size():
		var tid := String(ToolStateService.order[i])
		var desc_parts: Array = []
		var mx := ToolStateService.max_durability(tid)
		if mx > 0:
			desc_parts.append("耐久 %d/%d" % [ToolStateService.durability(tid), mx])
			if ToolStateService.is_broken(tid):
				desc_parts.append("已损坏，去工坊维修")
		if ToolStateService.has_resource(tid, ToolStateService.WATER):
			desc_parts.append("水量 %d/%d" % [
				ToolStateService.resource_current(tid, ToolStateService.WATER),
				ToolStateService.resource_max(tid, ToolStateService.WATER)])
		var base_desc := String(InventoryManager.get_def(ToolStateService.item_id_for_tool(tid)).get("desc", ""))
		out.append({
			"kind": "tool",
			"index": i,
			"id": tid,
			"name": ToolStateService.display_name(tid),
			"desc": base_desc if desc_parts.is_empty() else (" · ".join(PackedStringArray(desc_parts)) + "\n" + base_desc),
			"icon": tool_icon(String(tid)),
		})
	for entry in HotbarService.entries():
		if String(entry["kind"]) != "seed":
			continue
		var sid := String(entry["id"])
		var def := InventoryManager.get_def(sid)
		var crop_id := String(def.get("crop", ""))
		out.append({
			"kind": "seed",
			"id": sid,
			"crop": crop_id,
			"name": String(def.get("name", "种子")),
			"desc": seed_desc(crop_id),
			"icon": crop_icon(int(def.get("art", 0))),
		})
	for entry in InventoryManager.list_bag():
		var fdef: Dictionary = entry["def"]
		if String(fdef.get("type", "")) != "fertilizer" or int(entry["count"]) <= 0:
			continue
		var nut: Dictionary = fdef.get("nutrient", {})
		out.append({
			"kind": "fertilizer",
			"id": String(entry["id"]),
			"name": String(fdef.get("name", "肥料")),
			"desc": "氮 +%d / 磷 +%d / 钾 +%d\n选中后对已开垦的地使用种子袋动作施肥" % [
				int(float(nut.get("n", 0.0))), int(float(nut.get("p", 0.0))), int(float(nut.get("k", 0.0)))],
			"icon": item_icon(String(entry["id"])),
		})
	return out


func seed_desc(crop_id: String) -> String:
	var d := CropManager.get_def(crop_id)
	if d.is_empty():
		return ""
	var names: Array = []
	for s in d.get("season", []):
		names.append(TimeManager.SEASON_NAMES[clampi(int(s), 0, 3)])
	var parts: Array = []
	if not names.is_empty():
		parts.append("可种：%s季" % "".join(PackedStringArray(names)))
	parts.append("%.0f 天成熟" % float(d.get("grow_days", 0.0)))
	parts.append("需水%s" % water_need_text(float(d.get("water_need", 0.5))))
	parts.append("售价 %s" % EconomyManager.format_money(int(d.get("sell_price", 0))))
	return " · ".join(PackedStringArray(parts))


## 把 0~1 的需水系数说成人话，避免玩家对着小数猜
func water_need_text(need: float) -> String:
	if need <= 0.42:
		return "少"
	if need <= 0.52:
		return "中"
	return "多"


func current_hotbar_index(entries: Array) -> int:
	var tool := 0
	var seed := ""
	if GameManager.player != null:
		tool = int(GameManager.player.get("selected_tool"))
		seed = String(GameManager.player.get("selected_seed"))
	var fert := ""
	if GameManager.player != null:
		fert = String(GameManager.player.get("selected_fertilizer"))
	for i in entries.size():
		var e: Dictionary = entries[i]
		if String(e["kind"]) == "tool" and int(e["index"]) == tool and seed == "":
			return i
		if String(e["kind"]) == "seed" and tool == 3 and String(e.get("crop", "")) == seed:
			return i
		if String(e["kind"]) == "fertilizer" and tool == 3 and String(e.get("id", "")) == fert and seed == "":
			return i
	return 0


func select_hotbar(index: int) -> void:
	var entries := hotbar_entries()
	if entries.is_empty():
		return
	# 数字键命中空槽/越界时不切换，也不回退到第一个工具
	if index < 0 or index >= entries.size():
		return
	var e: Dictionary = entries[index]
	if GameManager.player != null:
		if String(e["kind"]) == "tool":
			GameManager.player.call("set_tool", int(e["index"]))
		elif String(e["kind"]) == "fertilizer":
			GameManager.player.call("set_fertilizer", String(e.get("id", "")))
		else:
			GameManager.player.call("set_seed", String(e.get("crop", "")))
	refresh_toolbar()
	show_item_popup(e)


func cycle_hotbar(delta: int) -> void:
	var entries := hotbar_entries()
	if entries.is_empty():
		return
	var idx := (current_hotbar_index(entries) + delta + entries.size()) % entries.size()
	select_hotbar(idx)


## 切换物品时在工具栏上方短暂显示名字与作用
func show_item_popup(e: Dictionary) -> void:
	if item_popup == null:
		return
	popup_name.text = String(e.get("name", ""))
	popup_desc.text = String(e.get("desc", ""))
	var icon: Texture2D = e.get("icon", null)
	popup_icon.texture = icon
	popup_icon.visible = icon != null
	item_popup.visible = true
	item_popup.modulate.a = 1.0
	if _popup_tween != null and _popup_tween.is_valid():
		_popup_tween.kill()
	_popup_tween = create_tween()
	_popup_tween.tween_interval(1.5)
	_popup_tween.tween_property(item_popup, "modulate:a", 0.0, 0.45)
	_popup_tween.tween_callback(func(): item_popup.visible = false)


func _tool_slot(icon: Texture2D, tooltip: String, hotkey: String, selected: bool, count: int = -1,
		durability: int = -1, max_durability: int = -1, water_cur: int = -1, water_max: int = -1) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(58, 58)
	b.icon = icon
	b.expand_icon = true
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = tooltip
	if max_durability > 0 and durability <= 0:
		b.modulate = Color(0.62, 0.58, 0.58)
	var slot := StyleBoxTexture.new()
	slot.texture = load("res://art/ui_slot.png")
	slot.set_texture_margin_all(8)
	if selected:
		slot.modulate_color = Color(1.45, 1.28, 0.72)
	b.add_theme_stylebox_override("normal", slot)
	b.add_theme_stylebox_override("hover", slot)
	b.add_theme_stylebox_override("pressed", slot)
	if hotkey != "":
		var k := Label.new()
		k.text = hotkey
		k.add_theme_font_size_override("font_size", 12)
		k.add_theme_color_override("font_color", Color("#ffe9a8"))
		k.position = Vector2(4, 2)
		k.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(k)
	if count >= 0:
		var c := Label.new()
		c.text = "x%d" % count
		c.add_theme_font_size_override("font_size", 12)
		c.add_theme_color_override("font_color", Color("#fff4d0"))
		c.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
		c.add_theme_constant_override("outline_size", 3)
		c.position = Vector2(30, 42)
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(c)
	# 耐久条：颜色 + 数值双重表达，不只靠颜色
	if max_durability > 0:
		var bg := ColorRect.new()
		bg.color = Color(0, 0, 0, 0.62)
		bg.position = Vector2(5, 50)
		bg.size = Vector2(48, 5)
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(bg)
		var ratio := clampf(float(durability) / float(max_durability), 0.0, 1.0)
		var bar := ColorRect.new()
		if ratio > 0.6:
			bar.color = Color("#7fd06a")
		elif ratio > 0.3:
			bar.color = Color("#e8c65a")
		elif ratio > 0.0:
			bar.color = Color("#e08a4a")
		else:
			bar.color = Color("#b04a4a")
		bar.position = Vector2(5, 50)
		bar.size = Vector2(maxf(2.0, 48.0 * ratio), 5)
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(bar)
		if durability <= 0:
			var strip := ColorRect.new()
			strip.color = Color(0.28, 0.06, 0.06, 0.82)
			strip.position = Vector2(0, 22)
			strip.size = Vector2(58, 16)
			strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
			b.add_child(strip)
			var bad := Label.new()
			bad.text = "已损坏"
			bad.add_theme_font_size_override("font_size", 11)
			bad.add_theme_color_override("font_color", Color("#ffc3b6"))
			bad.position = Vector2(10, 22)
			bad.mouse_filter = Control.MOUSE_FILTER_IGNORE
			b.add_child(bad)
	# 水壶水量：与耐久分开显示（右下角 12/20）
	if water_max > 0:
		var w := Label.new()
		w.text = "%d/%d" % [water_cur, water_max]
		w.add_theme_font_size_override("font_size", 11)
		w.add_theme_color_override("font_color", Color("#9fd8ff") if water_cur > 0 else Color("#ff9b8a"))
		w.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
		w.add_theme_constant_override("outline_size", 3)
		w.position = Vector2(26, 38)
		w.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(w)
	return b


func crop_icon(art: int) -> AtlasTexture:
	var at := AtlasTexture.new()
	at.atlas = load("res://art/crops.png")
	at.region = Rect2(art * 32, 4 * 32, 32, 32)
	return at


## 工具图标：优先走物品图标表（新工具直接画在 item_icons.png 上），
## 老的四件工具仍然落在 art/icons.png 那一行。
func tool_icon(tool_id: String) -> Texture2D:
	# 换过档的工具用档位专属图（精钢镰刀等），没换档仍用原物品图
	var td := ToolStateService.tier_def(tool_id)
	var tier_key := String(td.get("icon", "")) if not td.is_empty() else ""
	if tier_key != "":
		var tc := item_icon(tier_key)
		if tc != null:
			return tc
	var ic := item_icon(ToolStateService.item_id_for_tool(tool_id))
	if ic != null:
		return ic
	var at := AtlasTexture.new()
	at.atlas = load("res://art/icons.png")
	at.region = Rect2(ToolStateService.icon_index(tool_id) * 32, 0, 32, 32)
	return at


## 物品缩略图：优先用素材包合成的 art/item_icons.png（按 item_id 查表），
## 查不到再回退到工具图标 / 作物成熟图，保证缺图也不会把面板打崩。
var _item_icons: Dictionary = {}
var _item_icons_loaded := false


func _load_item_icons() -> void:
	_item_icons_loaded = true
	var f := FileAccess.open("res://art/item_icons.json", FileAccess.READ)
	if f == null:
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		return
	_item_icons = data


func item_icon(item_id: String) -> Texture2D:
	if not _item_icons_loaded:
		_load_item_icons()
	if _item_icons.has(item_id):
		var p: Array = _item_icons[item_id]
		var at := AtlasTexture.new()
		at.atlas = load("res://art/item_icons.png")
		at.region = Rect2(int(p[0]), int(p[1]), 32, 32)
		return at
	return null


func icon_for_item(item_id: String) -> Texture2D:
	var icon := item_icon(item_id)
	if icon != null:
		return icon
	var d := InventoryManager.get_def(item_id)
	if String(d.get("type", "")) == "tool":
		return tool_icon(ToolStateService.tool_id_for_item(item_id))
	# 家具直接用室内图集的真图当缩略图：18 件家具没必要再画 18 张 32×32 小图，
	# 而且这样"背包里看到的"和"摆进屋里看到的"是同一张图
	if String(d.get("type", "")) == "furniture":
		var fi := furniture_icon(item_id)
		if fi != null:
			return fi
	if d.has("art"):
		return crop_icon(int(d["art"]))
	return null


## 家具缩略图：按 sprite 键从 art/interior.png 切一块（宽件是 64×32，交给 TextureRect 等比缩放）
var _interior_rects: Dictionary = {}
var _interior_ready := false

func furniture_icon(item_id: String) -> Texture2D:
	if not _interior_ready:
		_interior_ready = true
		var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://art/interior.json"))
		if typeof(raw) == TYPE_DICTIONARY:
			for k in (raw as Dictionary).keys():
				if String(k).begins_with("_"):
					continue
				var p: Array = (raw as Dictionary)[k]
				var w := 64 if String(k).ends_with("#wide") else 32
				_interior_rects[String(k)] = Rect2(int(p[0]), int(p[1]), w, 32)
	var sprite := String(RoomStateManager.furniture_def(item_id).get("sprite", ""))
	if sprite == "" or not _interior_rects.has(sprite):
		return null
	var at := AtlasTexture.new()
	at.atlas = load("res://art/interior.png")
	at.region = _interior_rects[sprite]
	return at
