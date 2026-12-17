extends Node
## v1.39.0 炉边小馆客流表现（顾客沿炉边巷上门进店）自动化验收：
## 配置与贴图 → 营业时段/购买门槛 → 客流→人数映射 → 路线/淡入淡出/状态机 → 重置与确定性 → 与金币统一口径互不干扰。
## 运行：godot --headless --path <project> res://tests/test_town_shop_crowd.tscn

const CROWD := preload("res://scripts/world/town_shop_crowd.gd")

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 小馆客流表现测试（v1.39.0）========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	TownShopManager.ensure_loaded()
	_test_config_and_art()
	_test_build_geometry()
	_test_open_hours_and_gate()
	_test_guest_count_mapping()
	_test_left_visitor_cycle()
	_test_right_visitor_cycle()
	_test_close_resets_and_determinism()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 小馆客流通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _new_crowd() -> Node:
	var c := CROWD.new()
	add_child(c)
	c.set_process(false)
	return c


func _visible_count(snap: Array) -> int:
	var n := 0
	for s in snap:
		if bool((s as Dictionary).get("visible", false)):
			n += 1
	return n


func _states_seen(snap: Array, idx: int) -> Dictionary:
	var out := {}
	for s in snap:
		if int((s as Dictionary).get("index", -1)) == idx:
			out[String((s as Dictionary).get("state", ""))] = true
	return out


func _test_config_and_art() -> void:
	var cfg: Dictionary = TownShopManager.cfg
	_check("town_shop 配置版本 v5", int(cfg.get("version", 0)) == 5, str(cfg.get("version", 0)))
	var cc: Dictionary = cfg.get("crowd", {})
	_check("crowd 配置块存在", typeof(cc) == TYPE_DICTIONARY and not cc.is_empty())
	_check("营业时段 08:00–20:00", int(cc.get("open_hour", 0)) == 8 and int(cc.get("close_hour", 0)) == 20)
	_check("最多 4 名顾客、每 2 位预估客人 1 名", int(cc.get("max_visitors", 0)) == 4 and int(cc.get("guests_per_visitor", 0)) == 2)
	_check("进店/离场时长配置正确", is_equal_approx(float(cc.get("walk_in_seconds", 0)), 5.5)
		and is_equal_approx(float(cc.get("enter_seconds", 0)), 0.8)
		and is_equal_approx(float(cc.get("hide_seconds", 0)), 1.8)
		and is_equal_approx(float(cc.get("leave_seconds", 0)), 0.8)
		and is_equal_approx(float(cc.get("walk_out_seconds", 0)), 5.5), str(cc))
	_check("门口 [35,35] + 炉边巷 y=37", int((cc.get("door_cell", []) as Array)[0]) == 35 and int((cc.get("door_cell", []) as Array)[1]) == 35 and int(cc.get("lane_cell_y", 0)) == 37)
	var entries: Array = cc.get("entry_cells", [])
	_check("左右两个巷口 (14,37) / (44,37)", entries.size() == 2 and int((entries[0] as Array)[0]) == 14 and int((entries[1] as Array)[0]) == 44)
	var sprites: Array = cc.get("sprites", [])
	_check("配置 3 张顾客贴图", sprites.size() == 3)
	var bad: Array = []
	for raw in sprites:
		var path := String(raw)
		if not FileAccess.file_exists(path):
			bad.append(path + ":missing")
			continue
		var im := Image.new()
		if im.load(ProjectSettings.globalize_path(path)) != OK or im.get_width() != 32 or im.get_height() != 32:
			bad.append(path + ":size")
			continue
		var opaque := 0
		for y in 32:
			for x in 32:
				if im.get_pixel(x, y).a > 0.1:
					opaque += 1
		if opaque < 80:
			bad.append(path + ":empty")
	_check("3 张顾客贴图存在、32×32 且非空", bad.is_empty(), str(bad))
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/art_manifest.json"))
	var found := {}
	for raw in manifest.get("assets", []):
		var a: Dictionary = raw
		if String(a.get("asset_id", "")) in ["art.npc.customer_a", "art.npc.customer_b", "art.npc.customer_c"]:
			found[String(a["asset_id"])] = String(a.get("status", ""))
	_check("3 张顾客贴图登记 art_manifest approved", found.size() == 3 and found.get("art.npc.customer_a", "") == "approved" and found.get("art.npc.customer_b", "") == "approved" and found.get("art.npc.customer_c", "") == "approved")


func _test_build_geometry() -> void:
	var c := _new_crowd()
	_check("默认构建 4 个顾客精灵", c.call("sprite_nodes").size() == 4, str(c.call("sprite_nodes").size()))
	var nodes: Array = c.call("sprite_nodes")
	var tex_ok := true
	for raw in nodes:
		var spr := raw as Sprite2D
		if spr == null or spr.texture == null or spr.texture.get_width() != 32 or spr.texture.get_height() != 32:
			tex_ok = false
	_check("每个顾客精灵加载 32×32 贴图", tex_ok)
	_check("初始全部隐藏", _visible_count(c.call("snapshot")) == 0 and not bool(c.call("is_showing")))
	_check("门口中心坐标 (1136, 1130)", (c.call("door_position") as Vector2).is_equal_approx(Vector2(1136, 1130)), str(c.call("door_position")))
	_check("巷口转角 (1136, 1194)", (c.call("corner_position") as Vector2).is_equal_approx(Vector2(1136, 1194)), str(c.call("corner_position")))
	var eps: Array = c.call("entry_positions")
	_check("左巷口 (464,1194) / 右巷口 (1424,1194)", eps.size() == 2 and (eps[0] as Vector2).is_equal_approx(Vector2(464, 1194)) and (eps[1] as Vector2).is_equal_approx(Vector2(1424, 1194)), str(eps))
	_check("周期总长 14.4 秒", is_equal_approx(float(c.call("crowd_config").get("walk_in_seconds", 0)) + float(c.call("crowd_config").get("enter_seconds", 0)) + float(c.call("crowd_config").get("hide_seconds", 0)) + float(c.call("crowd_config").get("leave_seconds", 0)) + float(c.call("crowd_config").get("walk_out_seconds", 0)), 14.4))
	c.queue_free()


func _test_open_hours_and_gate() -> void:
	var c := _new_crowd()
	_check("07:59 未到营业时间", not bool(c.call("is_open_minute", 7 * 60 + 59)))
	_check("08:00 开门", bool(c.call("is_open_minute", 8 * 60)))
	_check("12:00 营业中", bool(c.call("is_open_minute", 12 * 60)))
	_check("19:59 仍营业", bool(c.call("is_open_minute", 19 * 60 + 59)))
	_check("20:00 打烊", not bool(c.call("is_open_minute", 20 * 60)))
	_check("23:00 夜间不营业", not bool(c.call("is_open_minute", 23 * 60)))
	# 未购买
	c.call("advance", 0.1, 10 * 60, false, 8)
	var snap_u: Array = c.call("snapshot")
	var unowned_ok := int(c.call("visitor_count")) == 0 and not bool(c.call("is_showing")) and _visible_count(snap_u) == 0
	for s in snap_u:
		if String((s as Dictionary).get("state", "")) != "unowned":
			unowned_ok = false
	_check("未购买小馆：全部隐藏且 state=unowned", unowned_ok)
	# 营业前 / 营业后
	c.call("advance", 0.1, 7 * 60 + 59, true, 8)
	var snap_c: Array = c.call("snapshot")
	var closed_ok := int(c.call("visitor_count")) == 0 and not bool(c.call("is_showing")) and _visible_count(snap_c) == 0
	for s in snap_c:
		if String((s as Dictionary).get("state", "")) != "closed":
			closed_ok = false
	_check("已购但未到点：全部隐藏且 state=closed", closed_ok)
	c.call("advance", 0.1, 20 * 60, true, 8)
	_check("已购但已打烊：不显示顾客", int(c.call("visitor_count")) == 0 and _visible_count(c.call("snapshot")) == 0)
	# 营业中 8 位客人 → 4 人，至少 3 人同屏可见
	c.call("advance", 0.1, 10 * 60, true, 8)
	var snap_o: Array = c.call("snapshot")
	_check("营业中 8 位客人：4 名顾客上场", bool(c.call("is_showing")) and int(c.call("visitor_count")) == 4, str(c.call("visitor_count")))
	_check("错峰出场：同屏至少 3 名可见", _visible_count(snap_o) >= 3, str(_visible_count(snap_o)))
	var has_hidden := false
	var has_walk := false
	for s in snap_o:
		var st := String((s as Dictionary).get("state", ""))
		if st == "hidden" or st == "inactive":
			has_hidden = true
		if st == "walking_in" or st == "walking_out" or st == "entering":
			has_walk = true
	_check("同屏包含行走与隐藏/候场状态（错峰）", has_hidden and has_walk)
	c.queue_free()


func _test_guest_count_mapping() -> void:
	var c := _new_crowd()
	var cases := [[0, 0], [1, 1], [2, 1], [3, 2], [4, 2], [6, 3], [8, 4], [99, 4]]
	var bad: Array = []
	for raw in cases:
		var g := int(raw[0])
		var expect := int(raw[1])
		c.call("advance", 0.0, 10 * 60, true, g)
		if int(c.call("visitor_count")) != expect:
			bad.append("%d→%d(期望%d)" % [g, int(c.call("visitor_count")), expect])
	_check("客流→人数映射（每 2 位 1 人，上限 4，0 客不上街）", bad.is_empty(), str(bad))
	c.call("advance", 0.1, 10 * 60, true, 0)
	var all_inactive := true
	for s in c.call("snapshot"):
		if bool((s as Dictionary).get("visible", false)) or String((s as Dictionary).get("state", "")) != "inactive":
			all_inactive = false
	_check("0 客时全部隐藏 state=inactive", all_inactive and _visible_count(c.call("snapshot")) == 0)
	c.queue_free()


func _test_left_visitor_cycle() -> void:
	var c := _new_crowd()
	# 2 位客人 → 1 名顾客（左巷口出发，offset=0）
	c.call("advance", 0.0, 10 * 60, true, 2)
	_check("起始帧：左巷口、alpha=0、walking_in", bool((c.call("snapshot")[0] as Dictionary).get("visible")) == false and String((c.call("snapshot")[0] as Dictionary).get("state", "")) == "walking_in")
	c.call("advance", 0.5, 10 * 60, true, 2)
	var s1: Dictionary = c.call("snapshot")[0]
	_check("淡入 0.5 秒后 alpha≈1、沿巷向右走", bool(s1.visible) and absf(float(s1.alpha) - 1.0) < 0.01 and float((s1.pos as Vector2).x) > 464.0 and is_equal_approx(float((s1.pos as Vector2).y), 1194.0), str(s1))
	# 走到巷口转角附近
	c.call("advance", 4.5, 10 * 60, true, 2)
	var s2: Dictionary = c.call("snapshot")[0]
	_check("5 秒时已接近小馆门口转角", String(s2.state) == "walking_in" and float((s2.pos as Vector2).x) > 1060.0 and is_equal_approx(float((s2.pos as Vector2).y), 1194.0), str(s2))
	var d_before := (s2.pos as Vector2).distance_to(Vector2(1136, 1130))
	# 6.1 秒进入 entering 段，向门口移动并逐渐透明
	c.call("advance", 1.1, 10 * 60, true, 2)
	var s3: Dictionary = c.call("snapshot")[0]
	var d_after := (s3.pos as Vector2).distance_to(Vector2(1136, 1130))
	_check("进入门口阶段：state=entering、alpha 在 0–1 之间", String(s3.state) == "entering" and float(s3.alpha) > 0.0 and float(s3.alpha) < 1.0, str(s3))
	_check("进店途中离门口更近", d_after < d_before - 1.0, "%.1f→%.1f" % [d_before, d_after])
	# 6.8 秒 hidden 段
	c.call("advance", 0.7, 10 * 60, true, 2)
	var s4: Dictionary = c.call("snapshot")[0]
	_check("进店完成：state=hidden、不可见、alpha=0", String(s4.state) == "hidden" and not bool(s4.visible) and float(s4.alpha) == 0.0, str(s4))
	# 8.5 秒 exiting 段
	c.call("advance", 1.7, 10 * 60, true, 2)
	var s5: Dictionary = c.call("snapshot")[0]
	_check("离场淡入：state=exiting、alpha 在 0–1 之间", String(s5.state) == "exiting" and float(s5.alpha) > 0.0 and float(s5.alpha) < 1.0, str(s5))
	# 9.5 秒 walking_out 段
	c.call("advance", 1.0, 10 * 60, true, 2)
	var s6: Dictionary = c.call("snapshot")[0]
	_check("沿巷走回左巷口：state=walking_out、y=1194", String(s6.state) == "walking_out" and is_equal_approx(float((s6.pos as Vector2).y), 1194.0) and float((s6.pos as Vector2).x) < 1136.0, str(s6))
	# 走完整周期：收集状态、检查路径范围与最低接近门口距离
	c.call("advance", 0.0, 10 * 60, true, 2)
	c.call("advance", 0.0, 10 * 60, true, 2)
	c.queue_free()
	var c2 := _new_crowd()
	c2.call("advance", 0.0, 10 * 60, true, 2)
	var seen := {}
	var min_dist := 99999.0
	var route_ok := true
	var alpha_ok := true
	for step in 64:
		c2.call("advance", 0.25, 10 * 60, true, 2)
		var st: Dictionary = c2.call("snapshot")[0]
		seen[String(st.state)] = true
		var pos: Vector2 = st.pos
		min_dist = minf(min_dist, pos.distance_to(Vector2(1136, 1130)))
		if pos.x < 463.0 or pos.x > 1137.0 or pos.y < 1129.0 or pos.y > 1195.0:
			route_ok = false
		if String(st.state) == "entering" or String(st.state) == "exiting":
			if float(st.alpha) < 0.0 or float(st.alpha) > 1.0:
				alpha_ok = false
	for st_name in ["walking_in", "entering", "hidden", "exiting", "walking_out"]:
		_check("整周期经过状态 %s" % st_name, seen.has(st_name), str(seen.keys()))
	_check("左巷口顾客始终在炉边巷与小馆门口的路径范围内", route_ok)
	_check("进店阶段确实走到门口（最近距离 < 2px）", min_dist < 2.0, "%.2f" % min_dist)
	_check("进出场 alpha 始终在 0–1", alpha_ok)
	c2.queue_free()


func _test_right_visitor_cycle() -> void:
	# 4 位客人 → 2 名顾客，1 号顾客从右巷口出发，错峰 offset=3.6s
	var c := _new_crowd()
	c.call("advance", 0.0, 10 * 60, true, 4)
	var v1: Dictionary = c.call("snapshot")[1]
	var x0 := float((v1.pos as Vector2).x)
	_check("右巷口顾客起点在炉边巷右侧（x>1136）", x0 > 1136.0 and is_equal_approx(float((v1.pos as Vector2).y), 1194.0), str(v1))
	var saw_entering := false
	var min_dist := 99999.0
	var route_ok := true
	for step in 80:
		c.call("advance", 0.25, 10 * 60, true, 4)
		var st: Dictionary = c.call("snapshot")[1]
		if String(st.state) == "entering":
			saw_entering = true
		var pos: Vector2 = st.pos
		min_dist = minf(min_dist, pos.distance_to(Vector2(1136, 1130)))
		if pos.x < 1135.0 or pos.x > 1425.0 or pos.y < 1129.0 or pos.y > 1195.0:
			route_ok = false
	_check("右巷口顾客会走到门口进店", saw_entering and min_dist < 2.0, "%.2f" % min_dist)
	_check("右巷口顾客不越过小馆门口（1136..1424）", route_ok)
	# 2 号顾客在 8 位客人（4 人上场）时仍按左巷口循环
	c.call("advance", 0.0, 10 * 60, true, 8)
	var v2_pos: Vector2 = (c.call("snapshot")[2] as Dictionary).get("pos", Vector2.ZERO)
	_check("2 号顾客在左巷口方向路径范围内", v2_pos.x >= 463.0 and v2_pos.x <= 1137.0 and v2_pos.y >= 1129.0 and v2_pos.y <= 1195.0, str(v2_pos))
	c.queue_free()


func _test_close_resets_and_determinism() -> void:
	var a := _new_crowd()
	a.call("advance", 0.0, 10 * 60, true, 8)
	a.call("advance", 2.2, 10 * 60, true, 8)
	var b := _new_crowd()
	b.call("advance", 0.0, 10 * 60, true, 8)
	b.call("advance", 2.2, 10 * 60, true, 8)
	var snap_a: Array = a.call("snapshot")
	var snap_b: Array = b.call("snapshot")
	var same := true
	for i in snap_a.size():
		var da: Dictionary = snap_a[i]
		var db: Dictionary = snap_b[i]
		if bool(da.visible) != bool(db.visible) or String(da.state) != String(db.state) or not (da.pos as Vector2).is_equal_approx(db.pos as Vector2) or absf(float(da.alpha) - float(db.alpha)) > 0.0001:
			same = false
	_check("相同输入序列输出完全确定", same)
	# 打烊重置
	a.call("advance", 0.5, 20 * 60, true, 8)
	_check("打烊后清空在场人数与可见性", int(a.call("visitor_count")) == 0 and _visible_count(a.call("snapshot")) == 0)
	a.call("advance", 0.0, 10 * 60, true, 2)
	var re: Dictionary = a.call("snapshot")[0]
	_check("再次开门从周期起点重新开始", String(re.state) == "walking_in" and float(re.alpha) == 0.0 and (re.pos as Vector2).is_equal_approx(Vector2(464, 1194)), str(re))
	a.queue_free()
	b.queue_free()
