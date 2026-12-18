extends VBoxContainer
## LogisticsPanel —— v1.46.0 全局物流面板（四页签：总览 / 调拨 / 在途 / 日报）
##
## 面板只做「下单 / 催签收 / 取消 / 建补货线」这些动作，所有规则都在 LogisticsManager 里，
## 免得 UI 和结算各算一套容量与运费。触屏模式下按钮自己放大到 44px 高、字放大一档。

var host_panels: Control
var tab := 0
var from_cid := "warehouse"
var to_cid := "grain_bin"
var vehicle_id := ""
var _pick: Dictionary = {}      # item_id -> n
var _msg := ""
var _content: VBoxContainer
var _scroll: ScrollContainer
# 补货线建线态（只在总览页用）
var _sched_open := false
var _sched_from := "warehouse"
var _sched_to := "grain_bin"
var _sched_hour := 8
var _sched_vehicle := ""
var _sched_pick: Dictionary = {}


func setup(panels_ref: Control, focus_tab: int = 0) -> void:
	host_panels = panels_ref
	tab = clampi(focus_tab, 0, 3)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 8)
	build()


func _is_touch() -> bool:
	return GameManager.touch_mode


func build() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_scroll = ScrollContainer.new()
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.custom_minimum_size = Vector2(0, 260 if _is_touch() else 420)
	add_child(_scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 12 if _is_touch() else 10)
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
		b.custom_minimum_size = Vector2(0, 46 if _is_touch() else 34)
		if _is_touch():
			b.add_theme_font_size_override("font_size", 18)
		b.pressed.connect(_on_tab.bind(i))
		row.add_child(b)
	return row


func _on_tab(i: int) -> void:
	tab = i
	_msg = ""
	_sched_open = false
	build()


func _hint(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if _is_touch():
		l.add_theme_font_size_override("font_size", 17)
	return l


func _btn(text: String) -> Button:
	var b := Button.new()
	b.text = text
	if _is_touch():
		# 触屏：手指要够得着，最小 44px 高、字也放大一档
		b.custom_minimum_size = Vector2(64, 44)
		b.add_theme_font_size_override("font_size", 17)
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


func _section(text: String) -> Label:
	var l := Label.new()
	l.text = "— %s —" % text
	if _is_touch():
		l.add_theme_font_size_override("font_size", 17)
	return l


# ---------------------------------------------------------------- 总览
func _build_overview() -> void:
	if _sched_open:
		# 建线时只显示表单，别让玩家在长列表里找输入框
		_build_schedule_form(4)
		return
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
	_build_schedule_section()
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


# ---------------------------------------------------------------- 补货线
func _build_schedule_section() -> void:
	_content.add_child(_section("定时补货线"))
	var ids := LogisticsManager.schedule_ids()
	var max_n := 4
	if ids.is_empty():
		_content.add_child(_hint("还没有补货线。建一条之后，每天到点会自动从起点仓库装货运到终点；货不够就跳过、不扣运费。"))
	for sid in ids:
		var sch := LogisticsManager.schedule(String(sid))
		var parts: Array = []
		for l in sch.get("lines", []):
			var ld: Dictionary = l
			parts.append("%s×%d" % [InventoryManager.item_name(String(ld.get("item", ""))), int(ld.get("n", 0))])
		var mot := int(sch.get("minute", 0))
		var head := "%s → %s · 每天 %02d:%02d · %s · %s · 已发 %d 次" % [
			LogisticsManager.node_label(String(sch.get("from", ""))),
			LogisticsManager.node_label(String(sch.get("to", ""))),
			mot / 60, mot % 60, "、".join(PackedStringArray(parts)),
			LogisticsManager.vehicle_name(String(sch.get("vehicle", ""))),
			int(sch.get("dispatch_count", 0))]
		var db := _btn("删除")
		db.pressed.connect(_on_remove_schedule.bind(String(sid)))
		_content.add_child(_row(head, [db]))
	if _sched_open:
		_build_schedule_form(max_n)
	else:
		if ids.size() < max_n:
			var nb := _btn("新建补货线")
			nb.pressed.connect(_on_open_sched)
			_content.add_child(_row("", [nb]))
		else:
			_content.add_child(_hint("已经有 %d 条补货线了，先删一条再建。" % max_n))


func _on_open_sched() -> void:
	_sched_open = true
	_sched_pick.clear()
	if _sched_vehicle == "":
		_sched_vehicle = LogisticsManager.default_vehicle()
	_msg = ""
	build()


func _build_schedule_form(max_n: int) -> void:
	_content.add_child(_hint("新建补货线（最多 %d 条）：选起点终点、装什么、每天几点发、用哪辆车，保存后每天到点自动跑。" % max_n))
	var fb := _btn("换一个")
	fb.pressed.connect(_on_sched_cycle_from)
	_content.add_child(_row("起点：%s" % LogisticsManager.node_label(_sched_from), [fb]))
	var tb := _btn("换一个")
	tb.pressed.connect(_on_sched_cycle_to)
	_content.add_child(_row("终点：%s" % LogisticsManager.node_label(_sched_to), [tb]))
	var hm := _btn("−1 小时")
	hm.pressed.connect(_on_sched_hour.bind(-1))
	var hp := _btn("+1 小时")
	hp.pressed.connect(_on_sched_hour.bind(1))
	_content.add_child(_row("每天发车：%02d:00" % _sched_hour, [hm, hp]))
	var vb := _btn("换车")
	vb.pressed.connect(_on_sched_cycle_vehicle)
	_content.add_child(_row("载具：%s" % LogisticsManager.vehicle_name(_sched_vehicle), [vb]))
	# 保存/取消放两处：表单顶部一处、底部一处，长列表里不用来回滚
	var save_top := _btn("保存补货线")
	save_top.pressed.connect(_on_save_schedule)
	var cancel_top := _btn("取消")
	cancel_top.pressed.connect(_on_close_sched)
	_content.add_child(_row("", [save_top, cancel_top]))
	_content.add_child(_section("装什么"))
	var any := false
	for e in InventoryManager.list_container(_sched_from):
		var item := String(e.get("id", ""))
		var n := int(e.get("count", 0))
		if n <= 0:
			continue
		any = true
		var have := int(_sched_pick.get(item, 0))
		var p1 := _btn("+1")
		p1.pressed.connect(_on_sched_add.bind(item, 1))
		var p5 := _btn("+5")
		p5.pressed.connect(_on_sched_add.bind(item, 5))
		var mm := _btn("-")
		mm.pressed.connect(_on_sched_add.bind(item, -1))
		_content.add_child(_row("%s ×%d%s" % [InventoryManager.item_name(item), n,
			("（已选 %d）" % have) if have > 0 else ""], [p1, p5, mm]))
	if not any:
		_content.add_child(_hint("这个起点仓库现在是空的，先装点货再建线。"))
	var save := _btn("保存补货线")
	save.pressed.connect(_on_save_schedule)
	var cancel := _btn("取消")
	cancel.pressed.connect(_on_close_sched)
	_content.add_child(_row("", [save, cancel]))


func _on_sched_cycle_from() -> void:
	var nodes := LogisticsManager.node_ids()
	var i := nodes.find(_sched_from)
	for k in range(1, nodes.size() + 1):
		var cand := String(nodes[(i + k) % nodes.size()])
		if cand != _sched_to:
			_sched_from = cand
			_sched_pick.clear()
			break
	build()


func _on_sched_cycle_to() -> void:
	var nodes := LogisticsManager.node_ids()
	var i := nodes.find(_sched_to)
	for k in range(1, nodes.size() + 1):
		var cand := String(nodes[(i + k) % nodes.size()])
		if cand != _sched_from:
			_sched_to = cand
			break
	build()


func _on_sched_hour(delta: int) -> void:
	_sched_hour = clampi(_sched_hour + delta, 0, 23)
	build()


func _on_sched_cycle_vehicle() -> void:
	var owned := LogisticsManager.owned_vehicles()
	if owned.is_empty():
		_msg = "还没有载具，先去上面买一辆"
		return
	var i := owned.find(_sched_vehicle)
	_sched_vehicle = String(owned[(i + 1) % owned.size()])
	build()


func _on_sched_add(item: String, delta: int) -> void:
	var have := InventoryManager.available_in(_sched_from, item)
	var cur := int(_sched_pick.get(item, 0))
	var nxt := clampi(cur + delta, 0, have)
	if nxt <= 0:
		_sched_pick.erase(item)
	else:
		_sched_pick[item] = nxt
	build()


func _on_save_schedule() -> void:
	var lines: Array = []
	for item in _sched_pick.keys():
		var n := int(_sched_pick[item])
		if n > 0:
			lines.append({"item": String(item), "n": n})
	var r := LogisticsManager.make_schedule(_sched_from, _sched_to, lines,
		_sched_vehicle if _sched_vehicle != "" else LogisticsManager.default_vehicle(), _sched_hour * 60)
	_msg = String(r.get("message", ""))
	if bool(r.get("ok", false)):
		_sched_open = false
		_sched_pick.clear()
	build()


func _on_close_sched() -> void:
	_sched_open = false
	_sched_pick.clear()
	build()


func _on_remove_schedule(sid: String) -> void:
	var r := LogisticsManager.remove_schedule(sid)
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