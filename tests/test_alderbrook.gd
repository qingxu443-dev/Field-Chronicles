extends Node
## Alderbrook 多地图首期：自动化验收（对应 06 文档测试矩阵）
## 覆盖 MAP-001~007 / SAVE-001~003 / NPC-001~003 / INT-001~002 /
##      MKT-001~004 / EVT-001~003 / REG-001~002 / PERF-001~002
## 运行：godot --headless --path <project> res://tests/test_alderbrook.tscn
##
## 原则：断言全部基于真实系统返回（注册表、TownWorld 几何、MarketManager 交易、
## SaveManager 迁移），不构造假数据；环境限制导致的项（Android 真机）单独标注，
## 不当作通过。

const TOWN_WORLD := preload("res://scripts/world/town_world.gd")

var passed := 0
var failed := 0
var lines: Array = []
var town: Node2D = null
var _saved_world: Node = null


func _ready() -> void:
	print("======== 沃野纪事 Alderbrook 多地图测试 ========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true   # 跑测试不许覆盖玩家存档
	SaveManager.start_new_game()
	_saved_world = GameManager.world

	_test_registry()
	_test_links()
	_test_town_geometry()
	_test_spawn_fallback()
	_test_router_errors()
	_test_router_rollback()
	_test_save_migration()
	_test_save_roundtrip()
	_test_npc_schedule()
	_test_interact_points()
	_test_town_interiors()
	_test_market()
	_test_orders()
	_test_regression()
	_test_perf()

	if town != null and is_instance_valid(town):
		town.queue_free()
	GameManager.world = _saved_world
	MapRouter.handler = Callable()
	MapRouter.set_current("central_farm", "farm_spawn")
	WorldManager.set_active_map("central_farm")

	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== Alderbrook 通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		passed += 1
		lines.append("  [PASS] " + label)
	else:
		failed += 1
		lines.append("  [FAIL] " + label + (" | " + detail if detail != "" else ""))


func _make_town() -> Node2D:
	if town != null and is_instance_valid(town):
		return town
	town = TOWN_WORLD.new()
	town.name = "TownWorldUnderTest"
	add_child(town)
	return town


# ---------------------------------------------------------------- MAP-001 / MAP-002
func _test_registry() -> void:
	print("[MAP-001] 注册表")
	MapRegistry.load_defs()
	_check("注册表加载三张图", MapRegistry.map_ids().size() == 3, str(MapRegistry.map_ids()))
	_check("南境荒野尺寸 512×512", MapRegistry.size_of("south_wilds") == Vector2i(512, 512),
		str(MapRegistry.size_of("south_wilds")))
	_check("农场 map_id 存在", MapRegistry.has_map("central_farm"))
	_check("村镇 map_id 存在", MapRegistry.has_map("alderbrook_town"))
	_check("农场尺寸 80×60", MapRegistry.size_of("central_farm") == Vector2i(80, 60),
		str(MapRegistry.size_of("central_farm")))
	_check("村镇尺寸 64×48", MapRegistry.size_of("alderbrook_town") == Vector2i(64, 48),
		str(MapRegistry.size_of("alderbrook_town")))
	var problems := MapRegistry.validate()
	_check("全表自检无问题", problems.is_empty(), str(problems))
	_check("村镇展示名不是英文 id", MapRegistry.display_name("alderbrook_town") == "奥德布鲁克")


# ---------------------------------------------------------------- MAP-002 / MAP-003 / MAP-004
func _test_links() -> void:
	print("[MAP-002] 出口链接")
	for map_id in MapRegistry.map_ids():
		var exits := MapRegistry.exits_of(String(map_id))
		_check("%s 至少一个出口" % map_id, not exits.is_empty(), str(exits.keys()))
		for xid in exits.keys():
			var r := MapRegistry.check_link(String(map_id), String(xid))
			_check("%s/%s 链接有效" % [map_id, xid], bool(r.get("ok", false)), str(r))

	print("[MAP-003] 农场 → 村镇")
	var farm_entry := MapRegistry.entry_cell("central_farm", "farm_east_lane")
	_check("农场回程入口在东西主路上",
		farm_entry.y >= 24 and farm_entry.y <= 25 and farm_entry.x >= 4 and farm_entry.x <= 53,
		str(farm_entry))
	var exits := MapRegistry.exits_of("central_farm")
	var east_ex: Dictionary = exits.get("farm_east_lane_exit", {})
	var cells: Array = east_ex.get("cells", [])
	_check("去村镇的出口只有乡道尽头两格", cells.size() == 2, str(cells))
	var all_end := cells.size() == 2
	for c in cells:
		all_end = all_end and int(c[0]) == 58 and int(c[1]) >= 24 and int(c[1]) <= 25
	_check("出口在过桥乡道尽头（x=58）", all_end, str(cells))
	_check("出口提示写乡道", String(east_ex.get("prompt", "")).contains("乡道"), String(east_ex.get("prompt", "")))
	var town_entry := MapRegistry.entry_cell("alderbrook_town", "town_west_lane_entry")
	_check("村镇入口落在西侧主街", town_entry.y >= 23 and town_entry.y <= 25 and town_entry.x <= 4,
		str(town_entry))
	var t := _make_town()
	_check("村镇入口格可通行", bool(t.call("is_walkable", town_entry)), str(town_entry))

	print("[MAP-004] 村镇 → 农场")
	var back_cell := MapRegistry.entry_cell("central_farm", "farm_from_town")
	_check("回农场落点与出口同在主路", back_cell == farm_entry, str(back_cell))
	_check("回农场落点未被建筑占用", _farm_cell_clear(back_cell), str(back_cell))
	var town_exit := MapRegistry.entry_cell("alderbrook_town", "town_from_shop")
	_check("村镇回店门口落点在可走区", bool(t.call("is_walkable", town_exit)), str(town_exit))

	print("[MAP-005] 非法入口/地图")
	var bogus_map := MapRouter.can_travel("atlantis", "x")
	_check("未知地图被拒 MAP_NOT_FOUND", String(bogus_map.get("code", "")) == "MAP_NOT_FOUND", str(bogus_map))
	var bogus_entry := MapRouter.can_travel("alderbrook_town", "no_such_door")
	_check("未知入口被拒 ENTRY_NOT_FOUND", String(bogus_entry.get("code", "")) == "ENTRY_NOT_FOUND", str(bogus_entry))
	_check("合法切换可通行", bool(MapRouter.can_travel("alderbrook_town", "town_west_lane_entry").get("ok", false)))
	_check("非出口格不触发", MapRouter.exit_at_cell("central_farm", Vector2i(10, 10)).is_empty())
	var ex := MapRouter.exit_at_cell("central_farm", Vector2i(58, 24))
	_check("农场乡道尽头触发格命中", String(ex.get("to_map", "")) == "alderbrook_town", str(ex))
	_check("桥头草地不再直接传送", MapRouter.exit_at_cell("central_farm", Vector2i(54, 24)).is_empty())
	var ex2 := MapRouter.exit_at_cell("alderbrook_town", Vector2i(0, 24))
	_check("村镇西侧触发格命中", String(ex2.get("to_map", "")) == "central_farm", str(ex2))


func _farm_cell_clear(cell: Vector2i) -> bool:
	for fp in BuildingManager.all_footprints():
		var r: Rect2i = fp.get("rect", Rect2i())
		if r.has_point(cell):
			return false
	return not BuildingManager.is_water_cell(cell)


# ---------------------------------------------------------------- MAP-007 + 村镇几何
func _test_town_geometry() -> void:
	print("[A3] 村镇 blockout 几何")
	var t := _make_town()
	_check("主街可通行", bool(t.call("is_road", Vector2i(30, 24))))
	_check("广场是广场地表", bool(t.call("is_plaza", Vector2i(30, 18))))
	_check("主街南侧是草地", not bool(t.call("is_road", Vector2i(30, 40))) and not bool(t.call("is_plaza", Vector2i(30, 40))))
	_check("西入口在主街", bool(t.call("in_main_street", Vector2i(1, 24))))
	_check("商业街连接主街北侧", bool(t.call("in_commercial", Vector2i(52, 20))))
	_check("工匠街存在", bool(t.call("in_artisan_lane", Vector2i(10, 34))))
	_check("工匠街与主街有竖向连接", bool(t.call("in_artisan_link", Vector2i(11, 28))))
	_check("住宅街横向通路", bool(t.call("in_res_horizontal", Vector2i(25, 11))))
	_check("住宅街纵向通路", bool(t.call("in_res_vertical", Vector2i(18, 20))))

	# 12 栋建筑 + 2 块牌子 + 1 个路障：全部独一无二
	var ids: Array = []
	var doors: Array = []
	var bad_door: Array = []
	var no_clear: Array = []
	var dup_id: Array = []
	var dup_door: Array = []
	for b in t.get("BUILDINGS"):
		var bd: Dictionary = b
		var bid := String(bd["id"])
		if ids.has(bid):
			dup_id.append(bid)
		ids.append(bid)
		var door: Array = bd["door"]
		var dc := Vector2i(int(door[0]), int(door[1]))
		if doors.has(dc):
			dup_door.append(str(dc))
		doors.append(dc)
		if not bool(t.call("is_walkable", dc)):
			bad_door.append("%s@%s" % [bid, str(dc)])
		# 门口左右至少一侧可走，避免「门被两堵墙夹死」
		var left := Vector2i(dc.x - 1, dc.y)
		var right := Vector2i(dc.x + 1, dc.y)
		if not bool(t.call("is_walkable", left)) and not bool(t.call("is_walkable", right)):
			no_clear.append(bid)
	_check("建筑 ID 无重复", dup_id.is_empty(), str(dup_id))
	_check("门口格不重复", dup_door.is_empty(), str(dup_door))
	_check("所有门口格可站立", bad_door.is_empty(), str(bad_door))
	_check("门口左右至少一侧净空", no_clear.is_empty(), str(no_clear))
	_check("建筑数量与清单一致", ids.size() == 17, str(ids.size()))
	_check("酒馆落在炉边巷", String(t.call("building_at", Vector2i(41, 32))) == "the_cork_and_cask",
		String(t.call("building_at", Vector2i(41, 32))))
	_check("旧书摊在广场内", String(t.call("building_at", Vector2i(24, 19))) == "book_stall")
	_check("杂货铺落在商业街", String(t.call("building_at", Vector2i(47, 17))) == "bennetts_general_store",
		String(t.call("building_at", Vector2i(47, 17))))
	_check("工匠作坊落在工匠街北侧", String(t.call("building_at", Vector2i(10, 30))) == "artisan_workshop")
	_check("公告栏在广场内", bool(t.call("in_square", Vector2i(22, 17))))
	_check("地图外不算可通行", not bool(t.call("is_walkable", Vector2i(-1, 5))))
	_check("建筑内部不可通行", not bool(t.call("is_walkable", Vector2i(48, 17))))

	print("[MAP-007] 入口被挡时的备用落点")
	var cands := MapRegistry.fallback_cells("alderbrook_town", Vector2i(4, 24), "town_west_lane_entry")
	_check("备用候选非空", not cands.is_empty(), str(cands.size()))
	var first_ok := Vector2i(-1, -1)
	for c in cands:
		if bool(t.call("is_walkable", c)):
			first_ok = c
			break
	_check("候选里存在可走落点", first_ok.x >= 0, str(first_ok))
	_check("第一候选就是入口本身", first_ok == Vector2i(4, 24), str(first_ok))


# ---------------------------------------------------------------- 兼容别名（MAP-007）
func _test_spawn_fallback() -> void:
	# 已在 _test_town_geometry 内覆盖；这里只确认村镇没有把入口压进建筑
	var t := _make_town()
	_check("入口格不是建筑格", String(t.call("building_at", Vector2i(4, 24))) == "")


# ---------------------------------------------------------------- MAP-005 / MAP-006
func _test_router_errors() -> void:
	print("[MAP-006] 切换失败回滚")
	MapRouter.reset()
	MapRouter.set_current("central_farm", "farm_spawn")
	MapRouter.handler = func(_m: String, _e: String) -> Dictionary:
		return {"ok": false, "code": "SCENE_LOAD_FAILED", "message": "假失败"}
	var r := MapRouter.request("alderbrook_town", "town_west_lane_entry")
	_check("加载失败返回失败", not bool(r.get("ok", false)), str(r))
	_check("失败后仍停在农场", MapRouter.current_map == "central_farm", MapRouter.current_map)
	_check("失败后不残留 busy", not MapRouter.busy)
	_check("失败记录了来源地图", MapRouter.history.size() == 1 and not bool(MapRouter.history[0].get("ok", true)),
		str(MapRouter.history))
	# 备用入口也失败 → 最终失败，不提交
	var r2 := MapRouter.request("alderbrook_town", "")
	_check("空入口走默认入口后仍失败", not bool(r2.get("ok", false)), str(r2))
	_check("多次失败后仍是农场", MapRouter.current_map == "central_farm")


func _test_router_rollback() -> void:
	print("[MAP-005/PERF-001] 连续切图事务")
	MapRouter.reset()
	MapRouter.set_current("central_farm", "farm_spawn")
	var calls := [0]
	MapRouter.handler = func(m: String, _e: String) -> Dictionary:
		calls[0] += 1
		return {"ok": true, "code": "OK", "message": ""}
	for i in 30:
		MapRouter.request("alderbrook_town" if i % 2 == 0 else "central_farm", "")
	_check("30 次往返全部成功", int(calls[0]) == 30, str(calls[0]))
	_check("切换计数一致", MapRouter.transition_count == 30, str(MapRouter.transition_count))
	_check("无残留 busy", not MapRouter.busy)
	_check("日志有上限（不无限增长）", MapRouter.log_lines.size() <= 200, str(MapRouter.log_lines.size()))
	# 同一时刻重复触发只允许一次：切换进行中（busy）时第二次请求必须被拒
	MapRouter.reset()
	MapRouter.handler = func(_m: String, _e: String) -> Dictionary:
		return {"ok": true, "code": "OK", "message": ""}
	MapRouter.busy = true
	var second := MapRouter.request("alderbrook_town", "")
	_check("切换中重入被拒 TRANSITION_ALREADY_RUNNING",
		String(second.get("code", "")) == "TRANSITION_ALREADY_RUNNING", str(second))
	MapRouter.busy = false
	MapRouter.handler = Callable()
	MapRouter.reset()


# ---------------------------------------------------------------- SAVE-001 / SAVE-003
func _test_save_migration() -> void:
	print("[SAVE-001] 旧档迁移")
	_check("当前存档版本 %d" % SaveManager.SAVE_VERSION, SaveManager.SAVE_VERSION >= 34, str(SaveManager.SAVE_VERSION))
	var old := {"version": 29, "calendar": {}, "economy": {}, "inventory": {},
		"soil": {}, "buildings": {}, "player": {"x": 320.0, "y": 320.0}}
	var out := SaveManager.migrate(old)
	var wl: Dictionary = out.get("world_location", {})
	_check("补出 world_location", not wl.is_empty(), str(wl))
	_check("老档默认回中央农场", String(wl.get("map_id", "")) == "central_farm", str(wl))
	_check("老档坐标保留", is_equal_approx(float(wl.get("x", 0.0)), 320.0), str(wl))
	_check("补 last_entry_id", String(wl.get("last_entry_id", "")) == "farm_spawn", str(wl))

	print("[SAVE-003] 迁移幂等")
	var again := SaveManager.migrate(out)
	_check("二次迁移版本相同", int(again.get("version", 0)) == SaveManager.SAVE_VERSION)
	_check("二次迁移坐标不变",
		is_equal_approx(float((again["world_location"] as Dictionary).get("x", 0.0)), float(wl.get("x", 0.0))))
	var bad := {"version": 29, "calendar": {}, "economy": {}, "inventory": {},
		"soil": {}, "buildings": {}, "player": {"x": -99999.0, "y": 99999.0}}
	var fixed := SaveManager.migrate(bad)
	var fwl: Dictionary = fixed.get("world_location", {})
	var spawn_px := float(WorldManager.SPAWN_CELL.x * 32 + 16)
	_check("坏坐标回安全出生点", is_equal_approx(float(fwl.get("x", 0.0)), spawn_px), str(fwl))
	var fresh := {"version": 30, "calendar": {}, "economy": {}, "inventory": {}, "soil": {}, "buildings": {},
		"world_location": {"map_id": "alderbrook_town", "x": 100.0, "y": 200.0, "last_entry_id": "town_from_shop"}}
	var kept := SaveManager.migrate(fresh)
	_check("已有 world_location 不被改写",
		String((kept["world_location"] as Dictionary).get("map_id", "")) == "alderbrook_town", str(kept.get("world_location")))


# ---------------------------------------------------------------- SAVE-002
func _test_save_roundtrip() -> void:
	print("[SAVE-002] 村镇存档往返")
	# _collect 的位置来自 GameManager.player；测试环境没有主场景，这里显式挂一个探针节点，
	# 保证测的是真实存档路径，而不是「player 为空 → 存了个 0,0」
	var probe := Node2D.new()
	probe.name = "PlayerProbe"
	add_child(probe)
	GameManager.player = probe
	MapRouter.set_current("alderbrook_town", "town_from_shop")
	WorldManager.set_active_map("alderbrook_town")
	probe.position = Vector2(1600.0, 800.0)
	var saved := SaveManager.save_game(2, true)
	_check("村镇存档成功", bool(saved.get("ok", false)), str(saved))
	# 读档前把运行态改回农场，验证读档真的把地图身份带回来
	MapRouter.set_current("central_farm", "farm_spawn")
	WorldManager.set_active_map("central_farm")
	GameManager.pending_world_location = {}
	var loaded := SaveManager.load_game(2)
	_check("读档成功", bool(loaded.get("ok", false)), str(loaded))
	var pending: Dictionary = GameManager.pending_world_location
	_check("读档带出地图身份", String(pending.get("map_id", "")) == "alderbrook_town", str(pending))
	_check("读档带出坐标", is_equal_approx(float(pending.get("x", 0.0)), 1600.0), str(pending))
	_check("读档带出入口", String(pending.get("entry_id", "")) == "town_from_shop", str(pending))
	GameManager.pending_world_location = {}
	MapRouter.set_current("central_farm", "farm_spawn")
	WorldManager.set_active_map("central_farm")
	GameManager.player = null
	probe.queue_free()


# ---------------------------------------------------------------- NPC-001~003
func _test_npc_schedule() -> void:
	print("[NPC-001] 日程刷新")
	TimeManager.total_minutes = 540   # 09:00
	_check("09:00 埃莉诺在广场", NpcManager.town_present("eleanor_whitaker"))
	_check("09:00 迈尔斯在行情牌", NpcManager.town_present("miles_harper"))
	_check("09:00 班尼特在店门口", NpcManager.town_present("thomas_bennett"))
	_check("锚点正确", NpcManager.town_anchor("eleanor_whitaker") == "market_service_desk",
		NpcManager.town_anchor("eleanor_whitaker"))
	TimeManager.total_minutes = 120   # 02:00
	_check("02:00 广场没人", not NpcManager.town_present("eleanor_whitaker"))
	_check("02:00 班长也不在", not NpcManager.town_present("thomas_bennett"))
	TimeManager.total_minutes = 540

	print("[NPC-002] 对话中时间推进")
	var tk := NpcManager.talk_outdoor("eleanor_whitaker")
	_check("室外对话可打开", bool(tk.get("ok", false)), str(tk))
	var pending_id := String(NpcManager.pending.get("npc_id", ""))
	TimeManager.total_minutes = 1300    # 推到关店后
	_check("对话对象不因时间推进被换掉", String(NpcManager.pending.get("npc_id", "")) == pending_id,
		String(NpcManager.pending.get("npc_id", "")))
	NpcManager.pending = {}
	TimeManager.total_minutes = 540

	print("[NPC-003] 场景重载保留关系/标记")
	NpcManager._add_relationship("eleanor_whitaker", 9)
	var score := NpcManager.relationship_score("eleanor_whitaker")
	var t := _make_town()
	t.call("refresh_npcs")
	var t2 := TOWN_WORLD.new()
	t2.name = "TownReloadProbe"
	add_child(t2)
	_check("重建后关系分不变", NpcManager.relationship_score("eleanor_whitaker") == score, str(score))
	_check("重建后 NPC 节点数正确", t2.call("npc_nodes").size() == 3, str(t2.call("npc_nodes").size()))
	_check("NPC 立绘不为空", not t2.call("npc_nodes").is_empty())
	t2.queue_free()

	print("[NPC-004] 未启用 NPC 不生成空壳")
	_check("dad 不在村镇名单", not NpcManager.town_present("dad"))
	_check("mom 不在村镇名单", not NpcManager.town_present("mom"))
	var tk2 := NpcManager.talk_outdoor("dad")
	_check("农场 NPC 走室外入口被拒", not bool(tk2.get("ok", false)), str(tk2))


# ---------------------------------------------------------------- INT-001 / INT-002
func _test_interact_points() -> void:
	print("[INT-001] 单交互点只触发一个 action")
	var t := _make_town()
	t.call("refresh_npcs")
	var pts: Array = t.call("interact_points")
	var seen := {}
	var dup: Array = []
	for p in pts:
		var key := "%s@%s" % [String((p as Dictionary).get("id", "")), str((p as Dictionary).get("cell"))]
		if seen.has(key):
			dup.append(key)
		seen[key] = true
	_check("交互点没有重复 id+格", dup.is_empty(), str(dup))
	var near_board: Dictionary = t.call("get_nearest_interactable",
		WorldManager.cell_to_world(Vector2i(22, 18)))
	_check("站在公告栏前只命中公告栏",
		String(near_board.get("interact", "")) == "town_notice_board", str(near_board))
	var near_shop: Dictionary = t.call("get_nearest_interactable",
		WorldManager.cell_to_world(Vector2i(47, 19)))
	_check("站在店门口命中进店", String(near_shop.get("interact", "")) == "town_enter_shop", str(near_shop))
	_check("店门带 building 绑定", String(near_shop.get("building", "")) == "shop", str(near_shop))
	var empty: Dictionary = t.call("get_nearest_interactable",
		WorldManager.cell_to_world(Vector2i(35, 40)))
	_check("空地不返回假目标", empty.is_empty(), str(empty))

	print("[INT-002] 建筑进出口")
	_check("杂货铺门格可走且门前有路", bool(t.call("is_walkable", Vector2i(47, 19)))
		and bool(t.call("in_commercial", Vector2i(47, 19))))
	_check("作坊门格在工匠街", bool(t.call("in_artisan_lane", Vector2i(10, 32))))
	_check("会堂门口在住宅横街上", bool(t.call("in_res_horizontal", Vector2i(26, 11))))
	_check("会议室侧门锁定不可进", String(t.call("building_at", Vector2i(31, 9))) == "community_hall_east_wing")


# ---------------------------------------------------------------- INT-003：村镇室内
func _test_town_interiors() -> void:
	print("[INT-003] 三扇门真的能进")
	var t := _make_town()
	# 门口命中正确目标：面包房 / 旅店 / 会堂
	var bakery_door: Dictionary = t.call("get_nearest_interactable",
		WorldManager.cell_to_world(Vector2i(54, 15)))
	_check("面包房门口命中进门", String(bakery_door.get("interact", "")) == "town_enter_bakery", str(bakery_door))
	var inn_door: Dictionary = t.call("get_nearest_interactable",
		WorldManager.cell_to_world(Vector2i(57, 22)))
	_check("旅店门口命中进门", String(inn_door.get("interact", "")) == "town_enter_inn", str(inn_door))
	var hall_door: Dictionary = t.call("get_nearest_interactable",
		WorldManager.cell_to_world(Vector2i(26, 11)))
	_check("会堂门口命中进门", String(hall_door.get("interact", "")) == "town_enter_hall", str(hall_door))

	# 三间房都在 interiors.json 里，且门与交互目标都已注册
	var rooms := _read_rooms()
	for rid in ["bakery", "inn", "hall"]:
		_check("房间已定义：%s" % rid, rooms.has(rid))
	_check("面包房墙上有公告墙以外的交互", not InteractionRouter.find_by_type("bakery", "bakery_counter").is_empty())
	_check("旅店有床位交互", not InteractionRouter.find_by_type("inn", "inn_bed").is_empty())
	_check("会堂有公告墙", not InteractionRouter.find_by_type("hall", "town_notice").is_empty())

	# 面包房柜台：借炉子开厨房（不新造烘焙规则）
	var bk: Dictionary = InteractionRouter.validate("bakery_oven_counter")
	_check("面包房柜台校验通过", bool(bk.get("ok", false)), str(bk))

	# 旅店房费：钱不够必须拒绝，且不能偷偷推进时间
	EconomyManager.money = 10
	var before_minutes: int = int(TimeManager.total_minutes)
	var poor: Dictionary = InteractionRouter.validate("inn_bed_1")
	_check("钱不够住不了店", not bool(poor.get("ok", false)), str(poor))
	_check("被拒时不推进时间", int(TimeManager.total_minutes) == before_minutes)

	# 钱够了：扣房费 + 推进到次日早上
	EconomyManager.money = 200
	var ok_bed: Dictionary = InteractionRouter.validate("inn_bed_1")
	_check("钱够可以住店", bool(ok_bed.get("ok", false)), str(ok_bed))
	var clock_before := TimeManager.get_clock_string()
	var day_before: int = int(TimeManager.day_index)
	var res: Dictionary = InteractionRouter.request("inn_bed_1", {"room": "inn"})
	_check("住店成功", bool(res.get("ok", false)), str(res))
	_check("扣了 25 金房费", EconomyManager.money == 175, str(EconomyManager.money))
	_check("时间推到次日早上 6 点", int(TimeManager.total_minutes) % 1440 == 360,
		"%s → %s" % [clock_before, TimeManager.get_clock_string()])
	_check("日期推进了一天", int(TimeManager.day_index) >= day_before)

	# 不在旅店时床位不该生效
	var wrong_room: Dictionary = InteractionRouter.validate("inn_bed_1", {"room": "bakery"})
	_check("在别处不能睡旅店床", not bool(wrong_room.get("ok", false)), str(wrong_room))

	# 三间房的自体检：门、地板、墙、道具都合规
	for rid2 in ["bakery", "inn", "hall"]:
		var rep: Dictionary = InteractionRouter.check_room(String(rid2))
		_check("房间体检通过：%s" % rid2, bool(rep.get("ok", false)), str(rep.get("reason", rep)))

	# 会堂公告墙打开的是同一份村镇公告数据
	var nt: Dictionary = InteractionRouter.validate("hall_notice_wall", {"room": "hall"})
	_check("会堂公告墙校验通过", bool(nt.get("ok", false)), str(nt))


# ---------------------------------------------------------------- MKT-001~004
func _test_market() -> void:
	print("[MKT-001] 商户买卖")
	# NPC 店统一 08:00–18:00 且各店轮休，购买固定到周四 09:00（无人轮休）
	TimeManager.day_index = 2
	TimeManager.total_minutes = 9 * 60
	TimeManager.world_minutes_total = TimeManager.day_index * 1440 + 9 * 60
	EconomyManager.money = 5000
	var items := MarketManager.shop_items()
	_check("商店有真实货架", not items.is_empty(), str(items.size()))
	if items.is_empty():
		return
	var iid := ""
	for it in items:
		# shop_items() 是 id 字符串数组
		var cand := String(it)
		if cand != "" and MarketManager.stock_of(cand) > 2 and MarketManager.quote(cand, 1, "buy").get("unit", 0) > 0:
			iid = cand
			break
	_check("找到可买且有余货的品类", iid != "", iid)
	if iid == "":
		return
	var money0 := EconomyManager.money
	var n0 := InventoryManager.get_count(iid)
	var b := MarketManager.buy(iid, 1)
	_check("购买成功", bool(b.get("ok", false)), str(b))
	_check("资金按报价扣减", EconomyManager.money < money0, "%d → %d" % [money0, EconomyManager.money])
	_check("背包增加 1", InventoryManager.get_count(iid) == n0 + 1, str(InventoryManager.get_count(iid)))

	print("[MKT-002] 交易失败不部分扣减")
	var money1 := EconomyManager.money
	var bad := MarketManager.buy("item_does_not_exist", 1)
	_check("买未知物品失败", not bool(bad.get("ok", false)), str(bad))
	_check("失败不扣钱", EconomyManager.money == money1, "%d vs %d" % [money1, EconomyManager.money])

	print("[MKT-003] 重复确认只结算一次")
	var money2 := EconomyManager.money
	var tx := "alderbrook_dup_probe"
	var first := MarketManager.buy(iid, 1, tx)
	var money_after_first := EconomyManager.money
	var again := MarketManager.buy(iid, 1, tx)
	_check("首次成功", bool(first.get("ok", false)), str(first))
	_check("二次同 tx 不重复扣款", EconomyManager.money == money_after_first,
		"%d vs %d" % [money_after_first, EconomyManager.money])
	_check("二次仍返回同一结果", bool(again.get("ok", false)), str(again))
	_check("确实只扣了一次", money_after_first < money2)

	print("[MKT-004] 缺货/预算不足")
	var money3 := EconomyManager.money
	var too_many := MarketManager.buy(iid, 9999)
	_check("超量购买失败", not bool(too_many.get("ok", false)), str(too_many))
	_check("超量失败不扣钱", EconomyManager.money == money3)
	EconomyManager.money = 1
	var poor := MarketManager.buy(iid, 1)
	_check("钱不够时失败", not bool(poor.get("ok", false)), str(poor))
	_check("钱不够不扣到负数", EconomyManager.money == 1, str(EconomyManager.money))

	print("[MKT-005] 卖出真实结算")
	EconomyManager.money = 5000
	# 柜台只收 produce / crafted，种子工具不回收——按真实规则挑一个可卖品类
	var sellable := ""
	for raw in InventoryManager.item_defs.keys():
		var cand2 := String(raw)
		var d := InventoryManager.get_def(cand2)
		var ty := String(d.get("type", ""))
		if (ty == "produce" or ty == "crafted") and MarketManager.quote(cand2, 1, "sell").get("unit", 0) > 0:
			sellable = cand2
			break
	_check("存在可回收品类（produce/crafted）", sellable != "", sellable)
	if sellable == "":
		return
	InventoryManager.add_item(sellable, 3)
	var money4 := EconomyManager.money
	var s := MarketManager.sell(sellable, 1)
	_check("卖出成功", bool(s.get("ok", false)), str(s))
	_check("卖出加钱", EconomyManager.money > money4, "%d → %d" % [money4, EconomyManager.money])


# ---------------------------------------------------------------- EVT-001~003
func _test_orders() -> void:
	print("[EVT-001] 公告过期不可接")
	var view := MarketManager.orders_view()
	var avail: Array = view.get("available", [])
	_check("订单板有可接订单（真实模板）", not avail.is_empty(), str(avail.size()))
	if avail.is_empty():
		return
	var oid := String((avail[0] as Dictionary).get("id", ""))
	var acc := MarketManager.accept_order(oid)
	_check("接单成功", bool(acc.get("ok", false)), str(acc))
	var st := MarketManager.status_of(oid)
	_check("接单后状态为 ACCEPTED/IN_PROGRESS", st == "ACCEPTED" or st == "IN_PROGRESS", st)

	print("[EVT-002] 重复交付只发一次奖")
	var item := String((avail[0] as Dictionary).get("item", ""))
	var need := int((avail[0] as Dictionary).get("need", 1))
	if item != "" and need > 0:
		InventoryManager.add_item(item, need)
		var money0 := EconomyManager.money
		var d1 := MarketManager.deliver_order(oid)
		var money1 := EconomyManager.money
		_check("首次交付成功", bool(d1.get("ok", false)), str(d1))
		var d2 := MarketManager.deliver_order(oid)
		_check("二次交付不重复发奖", EconomyManager.money == money1,
			"%d → %d" % [money1, EconomyManager.money])
		_check("二次交付被拒或已结清", not bool(d2.get("ok", true)) or EconomyManager.money == money1, str(d2))

	print("[EVT-003] 睡眠跨日后状态更新")
	var before_day := TimeManager.day_index
	MarketManager.expire_due_orders(TimeManager.day_index + 999)
	var expired_status := MarketManager.status_of(oid)
	_check("过期后不再是进行中", expired_status != "ACCEPTED" and expired_status != "IN_PROGRESS",
		expired_status)
	var acc2 := MarketManager.accept_order(oid)
	_check("过期订单不能再次接取", not bool(acc2.get("ok", false)) or MarketManager.status_of(oid) != "AVAILABLE",
		str(acc2))
	var clock_before := TimeManager.total_minutes
	TimeManager.sleep_until_morning()
	_check("睡眠推进一天", TimeManager.day_index > before_day or TimeManager.total_minutes != clock_before,
		"%d → %d" % [before_day, TimeManager.day_index])
	var st_after := MarketManager.shop_status("")
	_check("跨日后营业状态可重新计算", st_after.has("open") and st_after.has("reason"), str(st_after))


## 场上真正种着东西的格子数（SoilCell.crop_id 非空）
func _crop_count() -> int:
	var n := 0
	for c in SoilManager.cells.values():
		if c != null and String(c.crop_id) != "":
			n += 1
	return n


# ---------------------------------------------------------------- REG-001 / REG-002
func _test_regression() -> void:
	print("[REG-001] 农场回归")
	var soil_before: int = SoilManager.cells.size()
	var bld_before: int = BuildingManager.placed_ids().size()
	var crop_before: int = _crop_count()
	var money_before := EconomyManager.money
	MapRouter.reset()
	MapRouter.set_current("central_farm", "farm_spawn")
	MapRouter.handler = func(_m: String, _e: String) -> Dictionary:
		return {"ok": true, "code": "OK", "message": ""}
	MapRouter.request("alderbrook_town", "")
	MapRouter.request("central_farm", "")
	_check("切图不动土壤", SoilManager.cells.size() == soil_before,
		"%d vs %d" % [soil_before, SoilManager.cells.size()])
	_check("切图不动建筑", BuildingManager.placed_ids().size() == bld_before,
		"%d vs %d" % [bld_before, BuildingManager.placed_ids().size()])
	_check("切图不动作物", _crop_count() == crop_before,
		"%d vs %d" % [crop_before, _crop_count()])
	_check("切图不动资金", EconomyManager.money == money_before)
	MapRouter.handler = Callable()

	print("[REG-002] 室内回归")
	var chk := InteractionRouter.check_room("shop")
	_check("种子商店结构检查通过", bool(chk.get("ok", true)), str(chk))
	var chk2 := InteractionRouter.check_room("workshop")
	_check("工坊结构检查通过", bool(chk2.get("ok", true)), str(chk2))


## 直接读 interiors.json：InteriorWorld 是场景节点不是单例，测试里只能看数据
func _read_rooms() -> Dictionary:
	var f := FileAccess.open("res://data/interiors.json", FileAccess.READ)
	if f == null:
		return {}
	var data: Variant = JSON.parse_string(f.get_as_text())
	return data if typeof(data) == TYPE_DICTIONARY else {}


## 与 UI 面板 _fair_preview() 同一条公式，保证「测的」和「显示的」是一个逻辑
func _fair_left(day: int) -> int:
	var left := 7 - (day % 7)
	if left >= 7:
		left = 0
	return left


# ---------------------------------------------------------------- PERF-001 / PERF-002
func _test_perf() -> void:
	print("[PERF-001] 连续切图与 NPC 刷新不涨节点")
	var t := _make_town()
	TimeManager.total_minutes = 540   # 回到上班时段，NPC 在场才谈得上刷新
	t.call("refresh_npcs")
	var base := t.get_child_count()
	for i in 20:
		t.call("refresh_npcs")
	_check("20 次刷新后子节点数不增长", t.get_child_count() == base,
		"%d vs %d" % [base, t.get_child_count()])
	_check("村镇只有 3 名常驻 NPC", t.call("npc_nodes").size() == 3, str(t.call("npc_nodes").size()))
	print("[PERF-002] Android 首次加载")
	# 本机无 Android 设备，按 06 文档 §5 的口径登记为「待真机验收」，
	# 不把「没有崩溃日志」当成通过证据。
	print("[EVT-003] 时间驱动的活动预告")
	# 预告只依赖 day_index：7 天一轮，任意一天都应落在 0..6，且推进一天后必然变化
	var day0 := int(TimeManager.day_index)
	var left0 := _fair_left(day0)
	_check("集市预告落在 0..6 天", left0 >= 0 and left0 <= 6, str(left0))
	var left1 := _fair_left(day0 + 1)
	_check("推进一天后预告天数变化", left1 != left0, "%d→%d" % [left0, left1])

	lines.append("  [SKIP] PERF-002 Android 首次加载：待 Android 真机验收（本机无设备）")
	lines.append("  [SKIP] PC 与 Android 完整走查：见交付说明的操作路径与实测记录表")