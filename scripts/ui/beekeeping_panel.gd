extends VBoxContainer
## BeekeepingPanel —— v1.40.0 蜂箱面板
## 顶部标签页切换蜂箱；状态卡展示等级/健康/花源/花蜜/周期/积压/品质；支持收获与升级。

var host_panels: Control
var selected_hive: String = ""
var _show_sources: bool = false
var _scroll: ScrollContainer
var _content: VBoxContainer


func setup(panels_ref: Control, focus_hive: String = "") -> void:
	host_panels = panels_ref
	selected_hive = focus_hive
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 8)
	build()


func build() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_scroll = ScrollContainer.new()
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.custom_minimum_size = Vector2(0, 400)
	add_child(_scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 10)
	_scroll.add_child(_content)
	_content.add_child(_hint("蜂箱放在花源附近才会采蜜：半径 6 格内的开花作物、成熟果树和野花都算；不同花源越多，蜂群越健康。每天 07:00 结算，每 2 天产一轮，最多积压 2 轮。冬季休眠。"))
	var ids := BeekeepingManager.hive_ids()
	if ids.is_empty():
		_content.add_child(_empty_state())
		return
	if selected_hive == "" or not ids.has(selected_hive):
		selected_hive = String(ids[0])
	_content.add_child(_build_tabs(ids))
	var info := BeekeepingManager.hive_info(selected_hive)
	if info.is_empty():
		_content.add_child(_hint("这个蜂箱实例没有状态记录，可能已被拆除。"))
		return
	_content.add_child(_build_status_card(info))
	_content.add_child(_build_actions(info))
	_content.add_child(_build_sources(info))


func _empty_state() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(_label("还没有蜂箱", 19))
	box.add_child(_hint("最多可以养 3 座蜂箱。建造入口在「设施管理 → 建造蜂业设施」；建好后走到蜂箱旁按 E / 点交互就能打开这张面板。"))
	var b := _btn("去设施管理建造蜂箱")
	b.pressed.connect(_on_go_facility)
	box.add_child(b)
	return box


func _build_tabs(ids: Array) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	for i in ids.size():
		var hid := String(ids[i])
		var info := BeekeepingManager.hive_info(hid)
		var b := _btn("%s 蜂箱 %d · Lv%d" % ["●" if hid == selected_hive else "○", i + 1, int(info.get("level", 1))])
		b.disabled = (hid == selected_hive)
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		b.custom_minimum_size = Vector2(150, 36)
		b.pressed.connect(_on_tab_pressed.bind(hid))
		row.add_child(b)
	var free_slots := BeekeepingManager.max_hives() - ids.size()
	if free_slots > 0:
		var empty := _hint("还剩 %d 个空位" % free_slots)
		empty.autowrap_mode = TextServer.AUTOWRAP_OFF
		empty.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(empty)
	return row


func _build_status_card(info: Dictionary) -> Control:
	var card := PanelContainer.new()
	card.theme_type_variation = "SlotCard"
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	card.add_child(v)
	var title_row := HBoxContainer.new()
	v.add_child(title_row)
	var hive_no := BeekeepingManager.hive_ids().find(selected_hive) + 1
	var name_lbl := _label("%s · 蜂箱 %d" % [String(info.get("level_name", "蜂箱")), maxi(1, hive_no)], 19)
	name_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(name_lbl)
	var status := "冬季休眠"
	if not bool(info.get("dormant", false)):
		if int(info.get("settle_days_left", 0)) > 0:
			status = "新蜂群安家中（还需 %d 天）" % int(info.get("settle_days_left", 0))
		elif int(info.get("pending_cycles", 0)) >= int(info.get("pending_cap", 2)):
			status = "积压已满"
		elif float(info.get("source_points", 0)) <= 0.0:
			status = "附近没有花源"
		else:
			status = "采蜜中"
	var status_lbl := _label(status, 16)
	status_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
	status_lbl.size_flags_horizontal = Control.SIZE_SHRINK_END
	status_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title_row.add_child(status_lbl)

	# 健康
	var hb := int(info.get("health", 0))
	var hmax := int(info.get("health_max", 100))
	var hrow := HBoxContainer.new()
	v.add_child(hrow)
	var hl := _label("蜂群健康 %d/%d" % [hb, hmax], 15)
	hl.autowrap_mode = TextServer.AUTOWRAP_OFF
	hl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hl.custom_minimum_size = Vector2(170, 0)
	hrow.add_child(hl)
	var hp := ProgressBar.new()
	hp.min_value = 0
	hp.max_value = hmax
	hp.value = hb
	hp.show_percentage = false
	hp.custom_minimum_size = Vector2(0, 14)
	hp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hrow.add_child(hp)

	# 花蜜
	var nr := HBoxContainer.new()
	v.add_child(nr)
	var nl := _label("花蜜 %.1f/%d（今日预计 +%.1f）" % [
		float(info.get("nectar", 0.0)), int(info.get("nectar_cap", 12)), float(info.get("nectar_gain_estimate", 0.0))], 15)
	nl.autowrap_mode = TextServer.AUTOWRAP_OFF
	nl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	nl.custom_minimum_size = Vector2(260, 0)
	nr.add_child(nl)
	var np := ProgressBar.new()
	np.min_value = 0
	np.max_value = maxi(1, int(info.get("nectar_cap", 12)))
	np.value = float(info.get("nectar", 0.0))
	np.show_percentage = false
	np.custom_minimum_size = Vector2(0, 14)
	np.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nr.add_child(np)

	v.add_child(_label("花源：%d 种 · 基础 %d 点 · 多样性 +%d%% · 天气 ×%.2f · 季节 ×%.2f" % [
		int(info.get("diversity_count", 0)), int(info.get("source_points", 0)),
		int(round((float(info.get("diversity_factor", 1.0)) - 1.0) * 100.0)),
		float(info.get("weather_factor", 1.0)), float(info.get("season_factor", 1.0))], 15))
	var pending: Dictionary = info.get("pending", {})
	var pending_parts: Array = []
	if int(pending.get("honey", 0)) > 0:
		pending_parts.append("蜂蜜 ×%d" % int(pending.get("honey", 0)))
	if int(pending.get("beeswax", 0)) > 0:
		pending_parts.append("蜂蜡 ×%d" % int(pending.get("beeswax", 0)))
	if int(pending.get("royal_jelly", 0)) > 0:
		pending_parts.append("蜂王浆 ×%d" % int(pending.get("royal_jelly", 0)))
	var pending_text := "、".join(PackedStringArray(pending_parts)) if not pending_parts.is_empty() else "暂无"
	v.add_child(_label("积压 %d/%d 轮：%s" % [
		int(info.get("pending_cycles", 0)), int(info.get("pending_cap", 2)), pending_text], 15))
	var cycle_text := "周期：冬季不推进"
	if not bool(info.get("dormant", false)):
		var next_min := int(info.get("next_harvest_minutes", 0))
		if next_min <= 0:
			cycle_text = "周期：已到产蜜时点，等花蜜足够 / 积压腾位"
		else:
			cycle_text = "距离下一次产蜜约 %d 天 %d 小时（每轮需花蜜 %d）" % [
				int(next_min) / 1440, (int(next_min) % 1440) / 60, int(info.get("nectar_cost", 6))]
	v.add_child(_label(cycle_text, 15))
	v.add_child(_label("预估品质：%s（评分 %.1f）" % [
		String(info.get("estimated_quality_name", "普通")), BeekeepingManager.quality_score(selected_hive)], 15))
	if int(info.get("zero_days", 0)) > 0 and not bool(info.get("dormant", false)):
		v.add_child(_hint("连续 %d 天花蜜不足，健康会下降；补种开花作物/果树或把蜂箱挪到花源附近。健康最低保底 %d，不会死亡。" % [
			int(info.get("zero_days", 0)), BeekeepingManager.health_min()]))
	return card


func _build_actions(info: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var preview := BeekeepingManager.preview_harvest(selected_hive)
	var harvest_btn := _btn("收获")
	harvest_btn.disabled = int(preview.get("cycles", 0)) <= 0
	harvest_btn.pressed.connect(_on_harvest_pressed)
	harvest_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(harvest_btn)

	var lv := int(info.get("level", 1))
	if lv < BeekeepingManager.max_level():
		var cost: Dictionary = info.get("upgrade_cost", {})
		var up_btn := _btn("升级（%s）" % _cost_text(cost))
		up_btn.pressed.connect(_on_upgrade_pressed)
		up_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(up_btn)
	else:
		var maxed := _hint("已满级（标准蜂场）")
		maxed.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(maxed)

	var src_btn := _btn("收起周边花源" if _show_sources else "查看周边花源")
	src_btn.pressed.connect(_on_toggle_sources)
	src_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(src_btn)
	return row


func _build_sources(info: Dictionary) -> Control:
	if not _show_sources:
		return Control.new()
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	v.add_child(_label("半径 %d 格内的花源" % BeekeepingManager.flora_radius(), 16))
	var sources: Array = info.get("sources", [])
	if sources.is_empty():
		v.add_child(_hint("这附近没有开花作物、成熟果树或野花。蜂箱不会产出，健康会慢慢下降（保底 35）。"))
	else:
		for raw in sources:
			var s: Dictionary = raw
			var cell_raw: Variant = s.get("cell", Vector2i.ZERO)
			var c: Vector2i = cell_raw if cell_raw is Vector2i else Vector2i(int(cell_raw[0]), int(cell_raw[1]))
			var kind_name: String = {"crop": "开花作物", "orchard": "果树", "forage": "野花/觅食点"}.get(String(s.get("kind", "")), "花源")
			v.add_child(_label("· %s：%s（%s，%d 点，格 %d,%d）" % [
				kind_name, String(s.get("name", s.get("id", ""))), String(s.get("key", "")),
				int(s.get("points", 0)), c.x, c.y], 14))
	v.add_child(_hint("多样性达到 4 种 +10%，6 种 +15%（封顶 15%）；同一种花源重复只按 1 次计。"))
	return v


func _on_go_facility() -> void:
	if host_panels != null and host_panels.has_method("open"):
		host_panels.call("open", "facility")


func _on_tab_pressed(hid: String) -> void:
	selected_hive = hid
	_show_sources = false
	build()


func _on_toggle_sources() -> void:
	_show_sources = not _show_sources
	build()


func _on_harvest_pressed() -> void:
	var res := BeekeepingManager.harvest_hive(selected_hive)
	if bool(res.get("ok", false)):
		var parts: Array = []
		var gained: Dictionary = res.get("gained", {})
		for iid in gained.keys():
			parts.append("%s ×%d" % [InventoryManager.item_name(String(iid)), int(gained[iid])])
		GameManager.notify("收获：%s（%s）" % ["、".join(PackedStringArray(parts)), String(res.get("quality_name", "普通"))])
		AudioManager.play_sfx("sfx.farming.harvest")
		build()
	else:
		GameManager.notify(String(res.get("message", "现在收不了")))


func _on_upgrade_pressed() -> void:
	var res := BeekeepingManager.upgrade_hive(selected_hive)
	if bool(res.get("ok", false)):
		GameManager.notify(String(res.get("message", "蜂箱已升级")))
		AudioManager.play_ui("ui.confirm")
		build()
	else:
		GameManager.notify(String(res.get("message", "升级失败")))


func _cost_text(cost: Dictionary) -> String:
	var parts: Array = []
	for key in cost.keys():
		var v := int(cost[key])
		if v <= 0:
			continue
		if String(key) == "gold":
			parts.append("%d 金" % v)
		else:
			parts.append("%s×%d" % [InventoryManager.item_name(String(key)), v])
	return "、".join(PackedStringArray(parts)) if not parts.is_empty() else "免费"


func _label(text: String, size: int = 16) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	return l


func _hint(text: String) -> Label:
	var l := _label(text, 14)
	l.modulate = Color(0.72, 0.68, 0.6)
	return l


func _btn(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	return b