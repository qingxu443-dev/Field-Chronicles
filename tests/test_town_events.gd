extends Node
## 村镇日常随机事件与公告栏周期刷新测试（Alderbrook 04 号规格首期，v1.26）
## 覆盖：数据表结构 / 按世界日确定性（无存档副作用）/ 集市日日历与价格浮动区间 /
##       天气触发氛围事件（标明无奖励）/ 价格事件真实乘数 / 周期通知与过期 /
##       节庆预告 / 公告栏 UI 五段内容。
## 运行：godot --headless --path <project> res://tests/test_town_events.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 村镇日常事件测试 ========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	_test_data()
	_test_fair_calendar()
	_test_determinism()
	_test_weather_and_price_events()
	_test_economy_integration()
	_test_notices()
	_test_activity_preview()
	await _test_board_ui()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 村镇日常事件通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _set_clock(day: int, season: int = 0, weather: int = 0) -> void:
	TimeManager.day_index = day
	TimeManager.season = season
	TimeManager.total_minutes = 600
	WeatherManager.weather = weather


func _find_event_day(event_id: String) -> Dictionary:
	for s in range(4):
		for w in range(4):
			for d in range(3, 120):
				if TownEventsManager.is_fair_day(d):
					continue
				var evs := TownEventsManager.events_for_day(d, s, w)
				if evs.size() == 1 and String((evs[0] as Dictionary).get("id", "")) == event_id:
					return {"day": d, "season": s, "weather": w}
	return {}


func _ids(evs: Array) -> Array:
	var out: Array = []
	for raw in evs:
		out.append(String((raw as Dictionary).get("id", "")))
	return out


# ---------------------------------------------------------------- T1 数据
func _test_data() -> void:
	lines.append("[T1] 事件与通知数据")
	var f: Dictionary = TownEventsManager.fair_def()
	_check("集市定义存在", not f.is_empty())
	_check("集市每 7 天一次", int(f.get("period_days", 0)) == 7, str(f.get("period_days", 0)))
	_check("集市日买卖价浮动 14% 大于平日 8%",
		float(f.get("fair_span", 0.0)) > float(f.get("base_span", 1.0)) and float(f.get("fair_span", 0.0)) == 0.14 and float(f.get("base_span", 0.0)) == 0.08,
		"%s / %s" % [str(f.get("fair_span", 0.0)), str(f.get("base_span", 0.0))])
	_check("集市定义带来源与地点", String(f.get("source", "")) != "" and String(f.get("location", "")) != "")

	var txt := FileAccess.get_file_as_string(TownEventsManager.EVENTS_PATH)
	var parsed: Variant = JSON.parse_string(txt)
	_check("事件表是合法 JSON", typeof(parsed) == TYPE_DICTIONARY, "")
	var events: Array = (parsed as Dictionary).get("events", []) if typeof(parsed) == TYPE_DICTIONARY else []
	_check("事件池至少 5 条", events.size() >= 5, str(events.size()))
	var seen := {}
	var bad_effect := 0
	var bad_text := 0
	var bad_chance := 0
	var ambient_n := 0
	var price_n := 0
	for raw in events:
		var e: Dictionary = raw
		var eid := String(e.get("id", ""))
		if eid == "" or seen.has(eid):
			bad_effect += 1
		seen[eid] = true
		if int(e.get("chance", 0)) <= 0 or int(e.get("chance", 0)) > 100:
			bad_chance += 1
		if String(e.get("title", "")) == "" or String(e.get("body", "")) == "" or String(e.get("effect_text", "")) == "":
			bad_text += 1
		var eff: Dictionary = e.get("effect", {})
		var typ := String(eff.get("type", ""))
		if typ == "ambient":
			ambient_n += 1
			if not String(e.get("effect_text", "")).contains("无奖励"):
				bad_text += 1
		elif typ == "price_mult":
			price_n += 1
			if float(eff.get("mult", 0.0)) <= 1.0 or String(eff.get("category", "")) == "" or String(eff.get("side", "")) == "":
				bad_effect += 1
		else:
			bad_effect += 1
	_check("事件 id 唯一且效果类型合法", bad_effect == 0, str(bad_effect))
	_check("事件概率在 1..100", bad_chance == 0, str(bad_chance))
	_check("事件文案齐全且氛围事件标明无奖励", bad_text == 0, str(bad_text))
	_check("既有氛围事件也有价格事件", ambient_n >= 3 and price_n >= 2, "%d/%d" % [ambient_n, price_n])
	_check("行商收菜是农产品收购 +10%", _effect_mult("caravan_produce") == 1.10 and _effect_cat("caravan_produce") == "produce", "")
	_check("河鲜贩子是鱼类收购 +15%", _effect_mult("fish_buyer") == 1.15 and _effect_cat("fish_buyer") == "fish", "")


func _effect_mult(eid: String) -> float:
	return float((TownEventsManager.event_by_id(eid).get("effect", {}) as Dictionary).get("mult", 0.0))


func _effect_cat(eid: String) -> String:
	return String((TownEventsManager.event_by_id(eid).get("effect", {}) as Dictionary).get("category", ""))


# ---------------------------------------------------------------- T2 集市日历
func _test_fair_calendar() -> void:
	lines.append("[T2] 集市日日历")
	_check("第 2 天（第 3 天）是头集", TownEventsManager.is_fair_day(2))
	_check("第 9 天是第二次集市", TownEventsManager.is_fair_day(9))
	_check("第 16 天是第三次集市", TownEventsManager.is_fair_day(16))
	_check("第 0/1 天不是集市", not TownEventsManager.is_fair_day(0) and not TownEventsManager.is_fair_day(1))
	_check("第 8 天不是集市", not TownEventsManager.is_fair_day(8))
	_check("第 10 天不是集市", not TownEventsManager.is_fair_day(10))
	_check("第 12 天不是集市", not TownEventsManager.is_fair_day(12))
	_check("集市当天倒计时 0", TownEventsManager.fair_left(9) == 0, str(TownEventsManager.fair_left(9)))
	_check("集市次日倒计时 6", TownEventsManager.fair_left(10) == 6, str(TownEventsManager.fair_left(10)))
	_check("头集前倒计时 1", TownEventsManager.fair_left(1) == 1, str(TownEventsManager.fair_left(1)))
	_check("集市日浮动 0.14", is_equal_approx(TownEventsManager.day_span(2), 0.14), str(TownEventsManager.day_span(2)))
	_check("平日浮动 0.08", is_equal_approx(TownEventsManager.day_span(3), 0.08), str(TownEventsManager.day_span(3)))
	var fair_evs := TownEventsManager.events_for_day(9, 0, 0)
	_check("集市日当天只排集市", _ids(fair_evs) == ["fair_day"], str(_ids(fair_evs)))
	_check("集市事件不是氛围事件", not bool((fair_evs[0] as Dictionary).get("ambient", true)))
	_check("集市事件带真实效果文案", String((fair_evs[0] as Dictionary).get("effect_text", "")).contains("14%"),
		String((fair_evs[0] as Dictionary).get("effect_text", "")))
	_check("开春头两天不排随机事件", TownEventsManager.events_for_day(0, 0, 0).is_empty() and TownEventsManager.events_for_day(1, 0, 0).is_empty())


# ---------------------------------------------------------------- T3 确定性
func _test_determinism() -> void:
	lines.append("[T3] 按世界日确定性（无存档副作用）")
	var stable := true
	for d in range(0, 30):
		for w in [0, 2]:
			var a := _ids(TownEventsManager.events_for_day(d, 0, w))
			var b := _ids(TownEventsManager.events_for_day(d, 0, w))
			if a != b:
				stable = false
	_check("同一天重复调用结果一致", stable)
	_set_clock(12, 1, 0)
	var money_before := EconomyManager.money
	var day_before := TimeManager.day_index
	var season_before := TimeManager.season
	TownEventsManager.events_for_day(-1)
	TownEventsManager.notices_for_day(-1)
	TownEventsManager.price_mult("crop_wheat", "sell")
	TownEventsManager.activity_preview_text(-1)
	_check("调用事件系统不改资金", EconomyManager.money == money_before, "%d -> %d" % [money_before, EconomyManager.money])
	_check("调用事件系统不推动日期", TimeManager.day_index == day_before and TimeManager.season == season_before)
	_check("跨季节同一天也能稳定复现",
		_ids(TownEventsManager.events_for_day(12, 1, 0)) == _ids(TownEventsManager.events_for_day(12, 1, 0)))


# ---------------------------------------------------------------- T4 条件事件
func _test_weather_and_price_events() -> void:
	lines.append("[T4] 天气条件与价格事件")
	var rain := TownEventsManager.events_for_day(4, 0, 2)
	_check("雨天触发雨天慢集", _ids(rain) == ["rain_quiet"], str(_ids(rain)))
	if rain.size() == 1:
		_check("雨天慢集是氛围事件", bool((rain[0] as Dictionary).get("ambient", false)))
		_check("雨天慢集标明无奖励", String((rain[0] as Dictionary).get("effect_text", "")).contains("无奖励"),
			String((rain[0] as Dictionary).get("effect_text", "")))
	var rain_storm := TownEventsManager.events_for_day(5, 0, 3)
	_check("雷雨也算雨天", _ids(rain_storm) == ["rain_quiet"], str(_ids(rain_storm)))
	var sunny := TownEventsManager.events_for_day(4, 0, 0)
	_check("晴天不刷雨天慢集", not _ids(sunny).has("rain_quiet"), str(_ids(sunny)))

	var cd := _find_event_day("caravan_produce")
	_check("事件池里能找到行商收菜日", not cd.is_empty(), str(cd))
	if not cd.is_empty():
		_set_clock(int(cd.get("day", 4)), int(cd.get("season", 0)), int(cd.get("weather", 0)))
		_check("行商收菜日当天事件命中", _ids(TownEventsManager.today_events()) == ["caravan_produce"], str(_ids(TownEventsManager.today_events())))
		_check("农产品收购乘数 1.10", is_equal_approx(TownEventsManager.price_mult("crop_wheat", "sell"), 1.10), str(TownEventsManager.price_mult("crop_wheat", "sell")))
		_check("不影响买入价", is_equal_approx(TownEventsManager.price_mult("crop_wheat", "buy"), 1.0), str(TownEventsManager.price_mult("crop_wheat", "buy")))
		_check("不影响鱼类收购", is_equal_approx(TownEventsManager.price_mult("fish_carp", "sell"), 1.0), str(TownEventsManager.price_mult("fish_carp", "sell")))

	var fd := _find_event_day("fish_buyer")
	_check("事件池里能找到河鲜贩子日", not fd.is_empty(), str(fd))
	if not fd.is_empty():
		_set_clock(int(fd.get("day", 4)), int(fd.get("season", 0)), int(fd.get("weather", 0)))
		_check("鱼贩日鱼类收购 1.15", is_equal_approx(TownEventsManager.price_mult("fish_carp", "sell"), 1.15), str(TownEventsManager.price_mult("fish_carp", "sell")))
		_check("鱼贩日农产品仍是 1.0", is_equal_approx(TownEventsManager.price_mult("crop_wheat", "sell"), 1.0), str(TownEventsManager.price_mult("crop_wheat", "sell")))


# ---------------------------------------------------------------- T5 经济接入
func _test_economy_integration() -> void:
	lines.append("[T5] 集市日浮动区间与报价接入")
	var items: Array = []
	for k in EconomyManager._catalog.keys():
		var e: Dictionary = EconomyManager._catalog[k]
		if bool(e.get("sellable", false)) and float(e.get("base_sell", 0.0)) > 0.0:
			items.append(String(k))
	_check("目录里有足够多的可卖商品", items.size() >= 30, str(items.size()))

	_set_clock(3, 0, 0)
	var normal_lo := 9.0
	var normal_hi := 0.0
	for it in items:
		var q: Dictionary = EconomyManager.quote(String(it), 1, "sell")
		if q.is_empty():
			continue
		var f := float(q.get("day", 1.0))
		normal_lo = minf(normal_lo, f)
		normal_hi = maxf(normal_hi, f)
	_check("平日日浮动不超过 ±8%", normal_lo >= 0.92 - 0.0005 and normal_hi <= 1.08 + 0.0005, "%.3f~%.3f" % [normal_lo, normal_hi])
	_check("报价回传的 event 与当前价格乘数一致",
		is_equal_approx(float(EconomyManager.quote("crop_wheat", 1, "sell").get("event", -1.0)), TownEventsManager.price_mult("crop_wheat", "sell")))

	_set_clock(9, 1, 0)
	var fair_lo := 9.0
	var fair_hi := 0.0
	for it in items:
		var q: Dictionary = EconomyManager.quote(String(it), 1, "sell")
		if q.is_empty():
			continue
		var f := float(q.get("day", 1.0))
		fair_lo = minf(fair_lo, f)
		fair_hi = maxf(fair_hi, f)
	_check("集市日日浮动不超过 ±14%", fair_lo >= 0.86 - 0.0005 and fair_hi <= 1.14 + 0.0005, "%.3f~%.3f" % [fair_lo, fair_hi])
	_check("集市日波动区间确实比平日晚宽", (fair_hi - fair_lo) > (normal_hi - normal_lo) + 0.02,
		"fair %.3f~%.3f vs normal %.3f~%.3f" % [fair_lo, fair_hi, normal_lo, normal_hi])

	var cd := _find_event_day("caravan_produce")
	if not cd.is_empty():
		_set_clock(int(cd.get("day", 4)), int(cd.get("season", 0)), int(cd.get("weather", 0)))
		var q2: Dictionary = EconomyManager.quote("crop_wheat", 1, "sell")
		_check("报价回传 event 乘数 1.10", is_equal_approx(float(q2.get("event", 0.0)), 1.10), str(q2.get("event", 0.0)))
	_check("报价校验仍以最新计算结果为准", EconomyManager.is_quote_valid(EconomyManager.quote("crop_wheat", 1, "sell")))
	_set_clock(1, 0, 0)


# ---------------------------------------------------------------- T6 通知
func _test_notices() -> void:
	lines.append("[T6] 村镇通知周期与过期")
	_set_clock(2, 0, 0)
	var n2 := _notice_by_id(TownEventsManager.notices_for_day(2), "notice_fair_rule")
	_check("发布日当天通知出现", not n2.is_empty())
	_check("当天状态进行中", String(n2.get("status", "")) == "active", str(n2.get("status", "")))
	_check("发布日是第 2 天", int(n2.get("publish_day", -1)) == 2, str(n2.get("publish_day", -1)))
	_check("有效期到第 3 天", int(n2.get("expire_day", -1)) == 3, str(n2.get("expire_day", -1)))
	var n3 := _notice_by_id(TownEventsManager.notices_for_day(3), "notice_fair_rule")
	_check("次日仍进行中", String(n3.get("status", "")) == "active" and int(n3.get("days_left", 0)) == 1, str(n3))
	var n4 := _notice_by_id(TownEventsManager.notices_for_day(4), "notice_fair_rule")
	_check("过期后保留并标已过期", String(n4.get("status", "")) == "expired", str(n4))
	var n5 := _notice_by_id(TownEventsManager.notices_for_day(5), "notice_fair_rule")
	_check("保留期内仍显示已过期", String(n5.get("status", "")) == "expired", str(n5))
	var n6 := _notice_by_id(TownEventsManager.notices_for_day(6), "notice_fair_rule")
	_check("超过保留期后下架", n6.is_empty(), str(n6))

	var ok_fields := true
	for d in [4, 10, 15]:
		for raw in TownEventsManager.notices_for_day(d):
			var n: Dictionary = raw
			for key in ["id", "title", "source", "body", "location", "status", "publish_day", "expire_day", "days_left"]:
				if not n.has(key):
					ok_fields = false
			if String(n.get("title", "")) == "" or String(n.get("source", "")) == "":
				ok_fields = false
	_check("每条通知字段齐全（类型/标题/发布者/日期/有效期/状态/地点）", ok_fields)
	var active_limit := true
	for d in range(0, 40):
		var ns := TownEventsManager.notices_for_day(d)
		if ns.size() > 6:
			active_limit = false
	_check("任意一天通知条数不超过 6 条", active_limit)

	# 节庆预告：秋 14 日 = day_index 41
	_set_clock(41, 2, 0)
	var f41 := _notice_by_id(TownEventsManager.notices_for_day(41), "dyn_festival_harvest_festival")
	_check("秋收节当天贴出通知", not f41.is_empty() and String(f41.get("title", "")).contains("今天就是"),
		str(f41.get("title", "")))
	_set_clock(40, 2, 0)
	var f40 := _notice_by_id(TownEventsManager.notices_for_day(40), "dyn_festival_harvest_festival")
	_check("秋收节前一天预告还有 1 天", not f40.is_empty() and String(f40.get("title", "")).contains("还有 1 天"),
		str(f40.get("title", "")))
	_set_clock(20, 1, 0)
	var f20 := _notice_by_id(TownEventsManager.notices_for_day(20), "dyn_festival_harvest_festival")
	_check("离节庆还远时不贴预告", f20.is_empty(), str(f20))

	# 雨天动态提醒
	_set_clock(10, 0, 2)
	var rain_n := _notice_by_id(TownEventsManager.notices_for_day(10), "dyn_rain")
	_check("雨天贴出今日有雨提醒", not rain_n.is_empty() and String(rain_n.get("status", "")) == "active", str(rain_n))
	_set_clock(10, 0, 0)
	var dry_n := _notice_by_id(TownEventsManager.notices_for_day(10), "dyn_rain")
	_check("晴天没有雨天提醒", dry_n.is_empty(), str(dry_n))
	_set_clock(1, 0, 0)


func _notice_by_id(list: Array, nid: String) -> Dictionary:
	for raw in list:
		if String((raw as Dictionary).get("id", "")) == nid:
			return raw
	return {}


# ---------------------------------------------------------------- T7 活动预告
func _test_activity_preview() -> void:
	lines.append("[T7] 广场活动预告")
	_check("集市当天预告说今天", TownEventsManager.fair_preview_text(9).contains("今天就是集市日"), TownEventsManager.fair_preview_text(9))
	_check("集市次日预告还有 6 天", TownEventsManager.fair_preview_text(10).contains("还有 6 天"), TownEventsManager.fair_preview_text(10))
	_check("秋收节当天预告说今天", TownEventsManager.festival_preview_text(41).contains("今天就是「秋收节」"), TownEventsManager.festival_preview_text(41))
	_check("秋收节前一天预告还有 1 天", TownEventsManager.festival_preview_text(40).contains("「秋收节」还有 1 天"), TownEventsManager.festival_preview_text(40))
	var both := TownEventsManager.activity_preview_text(2)
	_check("早春期的活动预告同时含集市与「早春蜂蜜集」", both.contains("集市") and both.contains("早春蜂蜜集"), both)
	var late := TownEventsManager.activity_preview_text(20)
	_check("过了蜜集之后下一场是秋收节", late.contains("秋收节"), late)
	_check("活动预告不含未实装的承诺", not both.contains("免费") and not both.contains("奖励"), both)


# ---------------------------------------------------------------- T8 公告栏 UI
func _all_labels(node: Node) -> Array:
	var out: Array = []
	if node == null:
		return out
	for c in node.get_children():
		if c is Label:
			out.append(c)
		out.append_array(_all_labels(c))
	return out


func _all_buttons(node: Node) -> Array:
	var out: Array = []
	if node == null:
		return out
	for c in node.get_children():
		if c is Button:
			out.append(c)
		out.append_array(_all_buttons(c))
	return out


func _all_text(node: Node) -> String:
	var parts: PackedStringArray = []
	for l in _all_labels(node):
		parts.append(String((l as Label).text))
	for b in _all_buttons(node):
		parts.append(String((b as Button).text))
	return "\n".join(parts)


func _test_board_ui() -> void:
	lines.append("[T8] 公告栏面板")
	var main: Node = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	TimeManager.running = false
	var hud: CanvasLayer = main.get("hud")
	var panels: Control = hud.get("panels")
	_check("主场景加载出 HUD", hud != null and panels != null)

	# 集市日
	_set_clock(9, 1, 0)
	hud.call("open_panel", "town_board")
	await get_tree().process_frame
	panels.call("_rebuild")
	await get_tree().process_frame
	var t := _all_text(panels.get("body"))
	for key in ["今日村镇动态", "村镇通知", "已开放的市场订单", "广场活动预告", "近期委托反馈", "刷新公告栏"]:
		_check("公告栏有「%s」" % key, t.contains(key), t.substr(0, 180))
	_check("集市日当天显示广场集市日", t.contains("广场集市日") and t.contains("今天就是集市日"), t.substr(0, 240))
	_check("集市事件写明真实效果", t.contains("实际效果") and t.contains("14%"), t.substr(0, 240))

	# 过期通知 + 雨天氛围事件
	_set_clock(4, 0, 2)
	panels.call("_rebuild")
	await get_tree().process_frame
	t = _all_text(panels.get("body"))
	_check("过期通知标已过期", t.contains("已过期") and t.contains("不再接受办理"), t.substr(0, 240))
	_check("雨天氛围事件标明无奖励", t.contains("雨天慢集") and t.contains("纯氛围事件，没有奖励"), t.substr(0, 240))

	# 价格事件日
	var cd := _find_event_day("caravan_produce")
	if not cd.is_empty():
		_set_clock(int(cd.get("day", 4)), int(cd.get("season", 0)), int(cd.get("weather", 0)))
		panels.call("_rebuild")
		await get_tree().process_frame
		t = _all_text(panels.get("body"))
		_check("行商收菜日显示标题与真实效果", t.contains("行商收菜") and t.contains("农产品收购价 +10%"), t.substr(0, 240))
		_check("说明不改基础价、不另行发奖", t.contains("只影响今天对应品类的成交价"), t.substr(0, 300))

	# 委托反馈：空状态 → 已完成
	NpcManager.quest_state.clear()
	_set_clock(5, 0, 0)
	panels.call("_rebuild")
	await get_tree().process_frame
	t = _all_text(panels.get("body"))
	_check("没有完成委托时给空状态", t.contains("还没有已完成的委托"), t.substr(0, 240))
	var qids: Array = NpcManager.quest_defs.keys()
	_check("NPC 委托表非空", qids.size() > 0)
	if qids.size() > 0:
		var qid := String(qids[0])
		NpcManager.quest_state[qid] = {
			"state": NpcManager.QUEST_COMPLETED,
			"accepted_at": -1,
			"completed_at": 12 * TimeManager.MINUTES_PER_DAY + 600,
			"baseline": 0,
		}
		panels.call("_rebuild")
		await get_tree().process_frame
		t = _all_text(panels.get("body"))
		var qtitle := String(NpcManager.quest_def(qid).get("title", ""))
		_check("已完成委托出现在反馈区", t.contains("已完成：") and t.contains(qtitle), "title=%s" % qtitle)
	panels.call("close")
	main.queue_free()
	await get_tree().process_frame
	_set_clock(1, 0, 0)