extends VBoxContainer
## LogisticsPanel —— v1.43.0 全局物流面板（四页签：总览 / 调拨 / 在途 / 日报）
##
## 面板只做「下单 / 催签收 / 取消」这些动作，所有规则都在 LogisticsManager 里，
## 免得 UI 和结算各算一套容量与运费。

var host_panels: Control
var tab := 0
var from_cid := "warehouse"
var to_cid := "grain_bin"
var vehicle_id := ""
var _pick: Dictionary = {}      # item_id -> n
var _msg := ""
var _content: VBoxContainer
var _scroll: ScrollContainer


func setup(panels_ref: Control, focus_tab: int = 0) -> void:
	host_panels = panels_ref
	tab = clampi(focus_tab, 0, 3)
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
	_scroll.custom_minimum_size = Vector2(0, 420)
	add_child(_scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 10)
	_scroll.add_child(_content)

	_content.add_child(_tabs())
	if _msg != "":
		_content.add_child(_hint(_msg))
	match tab:
		0:
			_build_overview()
		1:
			_build_dispatch()
		2:
			_build_orders()
		_:
			_build_report()


func _tabs() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var names := ["总览", "调拨", "在途", "日报"]
	for i in names.size():
		var b := Button.new()
		b.text = ("· %s ·" if i == tab else "%s") % names[i]
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(_on_tab.bind(i))
		row.add_child(b)
	return row


func _on_tab(i: int) -> void:
	tab = i
	_msg = ""
	build()


func _hint(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


func _btn(text: String) -> Button:
	var b := Button.new()
	b.text = text
	return b


func _row(text: String, buttons: Array = []) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	var l := _hint(text)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(l)
	for b in buttons:
		h.add_child(b)
	return h


# ---------------------------------------------------------------- 总览
func _build_overview() -> void:
	_content.add_child(_hint("物流节点就是家里的仓库：农场内调拨 10 分钟、不要运费；去村镇要走马车、45 分钟、每趟 8 金。发车前可以取消（运费全退），上路后只能等到了再退回（运费不退）。"))
	_content.add_child(_section("载具"))
	for vid in LogisticsManager.vehicle_ids():
		var cap := LogisticsManager.vehicle_capacity(vid)
		var line := "%s · %d 样 / %d 单位 · %d 金%s" % [
			LogisticsManager.vehicle_name(vid), int(cap["slots"]), int(cap["load"]),
			LogisticsManager.vehicle_price(vid), "（能装鲜货）" if bool(cap["cold"]) else ""]
		if LogisticsManager.owns_vehicle(vid):
			_content.add_child(_row(line + "  —— 已拥有"))
		else:
			var b := _btn("买下")
			b.pressed.connect(_on_buy_vehicle.bind(vid))
			_content.add_child(_row(line, [b]))
	_content.add_child(_section("仓库与扩容"))
	for cid in ["warehouse", "fridge"]:
		var e := LogisticsManager.expansion_def(cid)
		if e.is_empty():
			continue
		var c = InventoryManager.get_container(cid)
		var slots := int(c.slots) if c != null else 0
		var line2 := "%s · 现在 %d 格 / 封顶 %d 格 · 扩建 %d 金（+%d 格）" % [
			LogisticsManager.node_label(cid), slots, int(e.get("max_slots", 0)),
			int(e.get("cost", 0)), int(e.get("step", 0))]
		var eb := _btn("扩建")
		eb.pressed.connect(_on_expand.bind(cid))
		_content.add_child(_row(line2, [eb]))
	_content.add_child(_section("今天"))
	var rep := LogisticsManager.daily_report()
	_content.add_child(_hint(String(rep.get("line", ""))))
	_content.add_child(_hint("在途 %d 单 · %d 单位；累计发出 %d 单、到货 %d 单、退回 %d 单、取消 %d 单。" % [
		LogisticsManager.orders.size(), LogisticsManager.in_transit_units(),
		int(LogisticsManager.stats.get("dispatched", 0)), int(LogisticsManager.stats.get("arrived", 0)),
		int(LogisticsManager.stats.get("returned", 0)), int(LogisticsManager.stats.get("cancelled", 0))]))


func _on_buy_vehicle(vid: String) -> void:
	var r := LogisticsManager.buy_vehicle(vid)
	_msg = String(r.get("message", ""))
	build()


func _on_expand(cid: String) -> void:
	var r := LogisticsManager.expand_node(cid)
	_msg = String(r.get("message", ""))
	build()


# ---------------------------------------------------------------- 调拨
func _build_dispatch() -> void:
	var nodes := LogisticsManager.node_ids()
	if nodes.is_empty():
		_content.add_child(_hint("没有可用的物流节点。"))
		return
	if not nodes.has(from_cid):
		from_cid = String(nodes[0])
	if not nodes.has(to_cid) or to_cid == from_cid:
		for n in nodes:
			if String(n) != from_cid:
				to_cid = String(n)
				break
	var fb := _btn("换一个")
	fb.pressed.connect(_on_cycle_from)
	_content.add_child(_row("起点：%s" % LogisticsManager.node_label(from_cid), [fb]))
	var tb2 := _btn("换一个")
	tb2.pressed.connect(_on_cycle_to)
	_content.add_child(_row("终点：%s" % LogisticsManager.node_label(to_cid), [tb2]))
	var vname := vehicle_id if vehicle_id != "" else LogisticsManager.default_vehicle()
	if vname == "":
		_content.add_child(_hint("还没有载具，先在总览里买一辆手推车。"))
		return
	_content.add_child(_hint("载具：%s（%d 样 / %d 单位）" % [LogisticsManager.vehicle_name(vname),
		int(LogisticsManager.vehicle_capacity(vname)["slots"]), int(LogisticsManager.vehicle_capacity(vname)["load"])]))
	_content.add_child(_section("要运什么"))
	var any := false
	for e in InventoryManager.list_container(from_cid):
		var item := String(e.get("id", ""))
		var n := int(e.get("count", 0))
		if n <= 0:
			continue
		any = true
		var have := int(_pick.get(item, 0))
		var plus := _btn("+1")
		plus.pressed.connect(_on_add_line.bind(item, 1))
		var plus5 := _btn("+5")
		plus5.pressed.connect(_on_add_line.bind(item, 5))
		var minus := _btn("-")
		minus.pressed.connect(_on_add_line.bind(item, -1))
		_content.add_child(_row("%s ×%d%s" % [InventoryManager.item_name(item), n,
			("（已选 %d）" % have) if have > 0 else ""], [plus, plus5, minus]))
	if not any:
		_content.add_child(_hint("这个仓库是空的。"))
	_content.add_child(_section("这一单"))
	var lines := _lines()
	if lines.is_empty():
		_content.add_child(_hint("还没选东西。"))
	else:
		var parts: Array = []
		for l in lines:
			parts.append("%s×%d" % [InventoryManager.item_name(String((l as Dictionary).get("item", ""))), int((l as Dictionary).get("n", 0))])
		_content.add_child(_hint("、".join(PackedStringArray(parts))))
		var q := LogisticsManager.quote(from_cid, to_cid, lines, vname)
		_content.add_child(_hint(String(q.get("message", "")) if not bool(q.get("ok", false))
			else "%s · %d 分钟 · 运费 %d 金 · 预计 %s 到" % [String(q.get("route_name", "")),
				int(q.get("minutes", 0)), int(q.get("fee", 0)), _clock(int(q.get("arrive_at", 0)))]))
		var send := _btn("发货")
		send.pressed.connect(_on_dispatch.bind(lines, vname))
		var clear := _btn("清空")
		clear.pressed.connect(_on_clear)
		_content.add_child(_row("", [send, clear]))


func _on_cycle_from() -> void:
	var nodes := LogisticsManager.node_ids()
	var i := nodes.find(from_cid)
	for k in range(1, nodes.size() + 1):
		var cand := String(nodes[(i + k) % nodes.size()])
		if cand != to_cid:
			from_cid = cand
			break
	build()


func _on_cycle_to() -> void:
	var nodes := LogisticsManager.node_ids()
	var i := nodes.find(to_cid)
	for k in range(1, nodes.size() + 1):
		var cand := String(nodes[(i + k) % nodes.size()])
		if cand != from_cid:
			to_cid = cand
			break
	build()


func _lines() -> Array:
	var out: Array = []
	for item in _pick.keys():
		var n := int(_pick[item])
		if n > 0:
			out.append({"item": String(item), "n": n})
	return out


func _on_add_line(item: String, delta: int) -> void:
	var have := InventoryManager.available_in(from_cid, item)
	var cur := int(_pick.get(item, 0))
	var nxt := clampi(cur + delta, 0, have)
	if nxt <= 0:
		_pick.erase(item)
	else:
		_pick[item] = nxt
	build()


func _on_clear() -> void:
	_pick.clear()
	build()


func _on_dispatch(lines: Array, vid: String) -> void:
	var r := LogisticsManager.dispatch(from_cid, to_cid, lines, vid)
	_msg = String(r.get("message", ""))
	if bool(r.get("ok", false)):
		_pick.clear()
	build()


func _clock(world_minutes: int) -> String:
	var m := int(world_minutes) % 1440
	return "%02d:%02d" % [m / 60, m % 60]


# ---------------------------------------------------------------- 在途
func _build_orders() -> void:
	var rows := LogisticsManager.active_orders()
	if rows.is_empty():
		_content.add_child(_hint("现在没有在途单。"))
	for raw in rows:
		var o: Dictionary = raw
		var st := String(o.get("status", ""))
		var st_names: Dictionary = {"queued": "备货中", "in_transit": "在路上", "waiting": "等待库位"}
		var st_name := String(st_names.get(st, st))
		var head := "#%s %s → %s · %d 单位 · 运费 %d 金 · %s" % [
			String(o.get("id", "")), LogisticsManager.node_label(String(o.get("from", ""))),
			LogisticsManager.node_label(String(o.get("to", ""))), int(o.get("units", 0)),
			int(o.get("fee", 0)), st_name]
		var btns: Array = []
		if st == "queued":
			var cb := _btn("取消（退运费）")
			cb.pressed.connect(_on_cancel.bind(String(o.get("id", ""))))
			btns.append(cb)
		elif st == "waiting":
			var rb := _btn("签收")
			rb.pressed.connect(_on_receive.bind(String(o.get("id", ""))))
			var tb := _btn("退回")
			tb.pressed.connect(_on_return.bind(String(o.get("id", ""))))
			btns.append(rb)
			btns.append(tb)
		_content.add_child(_row(head, btns))
		var detail: Array = []
		for s in o.get("slices", []):
			var sd: Dictionary = s
			detail.append("%s×%d" % [InventoryManager.item_name(String(sd.get("item", ""))), int(sd.get("n", 0))])
		if not detail.is_empty():
			_content.add_child(_hint("　内容：" + "、".join(PackedStringArray(detail)) + ("　" + String(o.get("note", "")) if String(o.get("note", "")) != "" else "")))
	_content.add_child(_section("最近结束"))
	for raw2 in LogisticsManager.history_rows().slice(maxi(0, LogisticsManager.history_rows().size() - 6)):
		var hd: Dictionary = raw2
		_content.add_child(_hint("%s → %s · %d 单位 · %s" % [
			LogisticsManager.node_label(String(hd.get("from", ""))),
			LogisticsManager.node_label(String(hd.get("to", ""))),
			int(hd.get("units", 0)), String(hd.get("status", ""))]))


func _on_cancel(oid: String) -> void:
	var r := LogisticsManager.cancel(oid)
	_msg = String(r.get("message", ""))
	build()


func _on_receive(oid: String) -> void:
	var r := LogisticsManager.receive_waiting(oid)
	_msg = String(r.get("message", ""))
	build()


func _on_return(oid: String) -> void:
	var r := LogisticsManager.return_waiting(oid)
	_msg = String(r.get("message", ""))
	build()


# ---------------------------------------------------------------- 日报
func _build_report() -> void:
	var rep := LogisticsManager.daily_report()
	_content.add_child(_hint(String(rep.get("line", ""))))
	if (rep.get("rows", []) as Array).is_empty():
		_content.add_child(_hint("今天没有进出货。物流单结束后会记在这里。"))
		return
	for raw in rep.get("rows", []):
		var r: Dictionary = raw
		_content.add_child(_hint("%s → %s · %d 单位 · 运费 %d 金 · %s" % [
			String(r.get("from", "")), String(r.get("to", "")), int(r.get("units", 0)),
			int(r.get("fee", 0)), String(r.get("status", ""))]))


func _section(text: String) -> Label:
	var l := Label.new()
	l.text = "— %s —" % text
	return l