extends Node
## v1.34.0 区块流式加载：自动化验收
## 覆盖 CHUNK-001~006：
##   001 注册表/出口/规模契约（512×512、64×64、8×8=64 块）
##   002 纯数据生成器确定性（同 seed 同世界）
##   003 流式窗口：只加载中心 3×3=9 块、边缘裁剪、跨块自动卸载
##   004 数据与视觉分离：采集后卸载重载不复活；未改动树石按 seed 恢复
##   005 状态持久化：StreamWorldState 存档往返 / SaveManager 真实存读档
##   006 全图 64 块压力遍历：任意时刻 loaded<=9、无节点泄漏、可复现
## 运行：godot --headless --path <project> res://tests/test_chunk_streaming.tscn

const CHUNK_GEN := preload("res://scripts/world/chunk_generator.gd")
const STREAM_WORLD := preload("res://scripts/world/stream_world.gd")

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 512×512 区块流式加载测试 ========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	SaveManager.start_new_game()
	StreamWorldState.reset_new_game()

	_test_registry()
	_test_generator()
	_test_streaming_window()
	_test_state_reload()
	_test_persistence()
	await _test_stress_all_chunks()

	StreamWorldState.reset_new_game()
	MapRouter.handler = Callable()
	GameManager.pending_world_location = {}
	MapRouter.set_current("central_farm", "farm_spawn")
	WorldManager.set_active_map("central_farm")

	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 区块流式加载通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		passed += 1
		lines.append("  [PASS] " + label)
	else:
		failed += 1
		lines.append("  [FAIL] " + label + (" | " + detail if detail != "" else ""))
	print(lines[lines.size() - 1])


func _make_world() -> Node2D:
	var w: Node2D = STREAM_WORLD.new()
	w.name = "StreamWorldUnderTest"
	add_child(w)
	return w


# ---------------------------------------------------------------- 001 注册表 / 契约
func _test_registry() -> void:
	print("[CHUNK-001] 注册表与规模契约")
	MapRegistry.load_defs()
	_check("地图注册表现在有 3 张图", MapRegistry.map_ids().size() == 3, str(MapRegistry.map_ids()))
	_check("south_wilds 已注册", MapRegistry.has_map("south_wilds"))
	_check("南境荒野尺寸 512×512", MapRegistry.size_of("south_wilds") == Vector2i(512, 512),
		str(MapRegistry.size_of("south_wilds")))
	var def := MapRegistry.def_of("south_wilds")
	_check("builder=stream", String(def.get("builder", "")) == "stream", str(def.get("builder", "")))
	_check("chunk_size=64", int(def.get("chunk_size", 0)) == 64, str(def.get("chunk_size", 0)))
	_check("地图已启用", MapRegistry.is_enabled("south_wilds"))
	_check("注册表全表自检通过", MapRegistry.validate().is_empty(), str(MapRegistry.validate()))
	var east := MapRegistry.check_link("central_farm", "farm_south_trail_exit")
	_check("农场南口 → 南境荒野 链接有效", bool(east.get("ok", false)), str(east))
	_check("链接目标入口 wilds_north_trail",
		String(east.get("to_map", "")) == "south_wilds" and String(east.get("to_entry", "")) == "wilds_north_trail",
		str(east))
	var back := MapRegistry.check_link("south_wilds", "wilds_north_exit")
	_check("南境荒野北口 → 农场 链接有效", bool(back.get("ok", false)), str(back))
	_check("回程入口 farm_south_trail 存在", MapRegistry.has_entry("central_farm", "farm_south_trail"))
	var entry := MapRegistry.entry_cell("south_wilds", "wilds_north_trail")
	_check("荒野入口坐标 (256,12)", entry == Vector2i(256, 12), str(entry))


# ---------------------------------------------------------------- 002 纯数据生成器
func _test_generator() -> void:
	print("[CHUNK-002] 512×512 / 64×64 生成器确定性")
	var g1: RefCounted = CHUNK_GEN.new()
	var g2: RefCounted = CHUNK_GEN.new()
	_check("块边长 64", int(CHUNK_GEN.CHUNK_SIZE) == 64)
	_check("每边 8 块", int(CHUNK_GEN.CHUNKS_PER_SIDE) == 8)
	_check("总块数 64", int(CHUNK_GEN.TOTAL_CHUNKS) == 64)
	_check("512 = 64×8", int(CHUNK_GEN.MAP_SIZE) == int(CHUNK_GEN.CHUNK_SIZE) * int(CHUNK_GEN.CHUNKS_PER_SIDE))
	_check("格 (0,0) 属于块 (0,0)", g1.chunk_of(Vector2i(0, 0)) == Vector2i(0, 0))
	_check("格 (63,63) 属于块 (0,0)", g1.chunk_of(Vector2i(63, 63)) == Vector2i(0, 0))
	_check("格 (64,64) 属于块 (1,1)", g1.chunk_of(Vector2i(64, 64)) == Vector2i(1, 1))
	_check("格 (511,511) 属于块 (7,7)", g1.chunk_of(Vector2i(511, 511)) == Vector2i(7, 7))
	_check("越界格不可通行", g1.is_solid(Vector2i(-1, 0)) and g1.is_solid(Vector2i(512, 0)))
	# 主路 / 出口 / 入口全部可通行
	_check("入口 (256,12) 在南北主路上", g1.is_path(Vector2i(256, 12)))
	_check("入口 (256,12) 可通行", not g1.is_solid(Vector2i(256, 12)))
	_check("北出口 (255,4) 可通行", not g1.is_solid(Vector2i(255, 4)))
	_check("南端主路 (256,508) 可通行", not g1.is_solid(Vector2i(256, 508)))
	_check("东西林道 (40,256) 可通行", not g1.is_solid(Vector2i(40, 256)))
	# 跨河处自动成桥：水面不挡路
	var river_cell := Vector2i(g1.river_center_x(256), 256)
	_check("跨河点 (river,256) 是路面", g1.is_path(river_cell))
	_check("跨河点识别为木桥", g1.is_bridge(river_cell))
	_check("桥面不是实心水", not g1.is_solid(river_cell))
	# 非路口自然水面仍是实心水
	var water_cell := Vector2i(-1, -1)
	for y in range(100, 200):
		var rx: int = g1.river_center_x(y)
		if not g1.is_path(Vector2i(rx, y)):
			water_cell = Vector2i(rx, y)
			break
	_check("找到自然水面", water_cell.x >= 0, str(water_cell))
	_check("自然水面是水且实心", g1.is_water(water_cell) and g1.is_solid(water_cell))
	# 同 seed 两次生成完全一致
	var same := true
	for i in 64:
		var ch: Vector2i = g1.chunk_at_index(i)
		if g1.objects_in_chunk(ch) != g2.objects_in_chunk(ch):
			same = false
			break
		if g1.terrain_hash(ch) != g2.terrain_hash(ch):
			same = false
			break
	_check("同 seed 64 块物件与地形指纹完全一致", same)
	# 不同 seed 会得到不同世界（不是写死一张图）
	var g3: RefCounted = CHUNK_GEN.new(42)
	_check("不同 seed 物件/地表不同", g3.objects_in_chunk(Vector2i(1, 1)) != g1.objects_in_chunk(Vector2i(1, 1))
		or g3.terrain_hash(Vector2i(1, 1)) != g1.terrain_hash(Vector2i(1, 1)))
	# 物件清单里同时存在可采集与不可采集项，且位置不落在水面/路上
	var objs: Array = g1.objects_in_chunk(Vector2i(4, 4))
	var harvestables := 0
	var trees := 0
	var bad_place := 0
	for raw in objs:
		var o: Dictionary = raw
		var c: Vector2i = o["cell"]
		if g1.is_water(c) or g1.is_path(c):
			bad_place += 1
		var k := int(o["kind"])
		if g1.object_kind_at(c) != k:
			bad_place += 1
		if k == 3 or k == 4 or k == 5:
			harvestables += 1
		if k == 0 or k == 1:
			trees += 1
	_check("中段块有可采集树石", harvestables > 0, str(harvestables))
	_check("中段块有不可采集的大树", trees > 0, str(trees))
	_check("物件不落在水面/主路上", bad_place == 0, str(bad_place))
	_check("越界块返回空清单", g1.objects_in_chunk(Vector2i(8, 0)).is_empty())


# ---------------------------------------------------------------- 003 流式窗口
func _test_streaming_window() -> void:
	print("[CHUNK-003] 流式窗口与卸载")
	StreamWorldState.reset_new_game()
	var w := _make_world()
	w.call("activate", Vector2i(256, 12))
	_check("初始激活后已加载块数=6（北边界裁剪 3×2）", int(w.call("loaded_chunk_count")) == 6,
		str(w.call("loaded_chunk_count")))
	_check("入口块 (4,0) 已加载", bool(w.call("is_chunk_loaded", Vector2i(4, 0))))
	_check("远处块 (0,0) 未加载", not bool(w.call("is_chunk_loaded", Vector2i(0, 0))))
	_check("初始载入格数 = 块数×4096", int(w.call("loaded_cell_count")) == 6 * 4096,
		str(w.call("loaded_cell_count")))
	var layer: TileMapLayer = w.call("terrain_layer_of", Vector2i(4, 0))
	_check("入口块地形图层存在", layer != null and is_instance_valid(layer))
	if layer != null:
		_check("入口块地形有 4096 格", layer.get_used_cells().size() == 4096,
			str(layer.get_used_cells().size()))
		_check("入口格铺的是主路图块", layer.get_cell_atlas_coords(Vector2i(256, 12)) == Vector2i(4, 0),
			str(layer.get_cell_atlas_coords(Vector2i(256, 12))))
		_check("入口块是 TileMapLayer 节点", w.get("terrain_root").get_child_count() == 6,
			str(w.get("terrain_root").get_child_count()))
	_check("流式世界有树石实体", int(w.call("entity_count")) > 0, str(w.call("entity_count")))
	_check("入口可通行", bool(w.call("is_walkable", Vector2i(256, 12))))
	var water_cell := _find_water()
	_check("自然水面识别为水", bool(w.call("is_water_cell", water_cell)))
	_check("自然水面不可通行", not bool(w.call("is_walkable", water_cell)))

	# 移到地图正中块 (4,4)：应为完整 3×3=9 块，入口块 (4,0) 卸载
	w.call("sync_to_cell", Vector2i(256, 280))
	_check("地图中段恰好加载 3×3=9 块", int(w.call("loaded_chunk_count")) == 9,
		str(w.call("loaded_chunk_count")))
	_check("中心块 (4,4) 已加载", bool(w.call("is_chunk_loaded", Vector2i(4, 4))))
	_check("旧块 (4,0) 已卸载", not bool(w.call("is_chunk_loaded", Vector2i(4, 0))))
	_check("中段载入格数 = 9×4096", int(w.call("loaded_cell_count")) == 9 * 4096,
		str(w.call("loaded_cell_count")))
	_check("场景内只保留 9 个 Chunk 节点", w.get("terrain_root").get_child_count() == 9,
		str(w.get("terrain_root").get_child_count()))
	_check("整张 512×512 未被一次性搭建（9<64）", int(w.call("loaded_chunk_count")) < 64)
	# 同一块内再 sync 不重复加载/卸载
	var loads_before := int(w.call("stats").get("total_loads", 0))
	var unloads_before := int(w.call("stats").get("total_unloads", 0))
	w.call("sync_to_cell", Vector2i(260, 290))
	var st2: Dictionary = w.call("stats")
	_check("块内移动不触发额外加载", int(st2.get("total_loads", 0)) == loads_before,
		str(st2.get("total_loads", 0)))
	_check("块内移动不触发卸载", int(st2.get("total_unloads", 0)) == unloads_before,
		str(st2.get("total_unloads", 0)))

	# 东南角 (7,7)：边界裁剪为 2×2=4 块
	w.call("sync_to_cell", Vector2i(490, 490))
	_check("东南角加载块数=4（2×2 裁剪）", int(w.call("loaded_chunk_count")) == 4,
		str(w.call("loaded_chunk_count")))
	_check("角块 (7,7) 已加载", bool(w.call("is_chunk_loaded", Vector2i(7, 7))))
	_check("中心块 (4,4) 已卸载", not bool(w.call("is_chunk_loaded", Vector2i(4, 4))))
	# 切离地图：deactivate 整图卸载
	w.call("deactivate")
	_check("deactivate 后 loaded=0", int(w.call("loaded_chunk_count")) == 0)
	_check("deactivate 后地形节点清空", w.get("terrain_root").get_child_count() == 0)
	_check("deactivate 后实体清空", int(w.call("entity_count")) == 0)
	# 初始 3×2=6 + 中段 3×3=9 + 东南角 2×2=4 = 19 个不同块，卸载后访问记录必须保留
	_check("卸载不清空探索记录（已访问 19 块）", StreamWorldState.visited_count() == 19,
		str(StreamWorldState.visited_count()))
	# 重新激活：同一状态，按需重建 9 块
	w.call("activate", Vector2i(256, 280))
	_check("重新 activate 后恢复 9 块", int(w.call("loaded_chunk_count")) == 9)
	_check("重新 activate 后地形节点恢复", w.get("terrain_root").get_child_count() == 9)
	_check("重新 activate 后实体恢复", int(w.call("entity_count")) > 0)
	w.call("deactivate")
	w.queue_free()


func _find_water() -> Vector2i:
	var g: RefCounted = CHUNK_GEN.new()
	for y in range(100, 200):
		var rx: int = g.river_center_x(y)
		if not g.is_path(Vector2i(rx, y)):
			return Vector2i(rx, y)
	return Vector2i(0, 0)


# ---------------------------------------------------------------- 004 数据与视觉分离
func _test_state_reload() -> void:
	print("[CHUNK-004] 数据与视觉分离：卸载重载状态一致")
	StreamWorldState.reset_new_game()
	var w := _make_world()
	w.sync_to_cell(Vector2i(256, 280))
	_check("中段加载 9 块", int(w.call("loaded_chunk_count")) == 9)
	var objs: Array = w.call("live_objects")
	var target := {}
	for raw in objs:
		var o: Dictionary = raw
		if WorldObjectManager.is_harvestable(int(o.get("kind", -1))):
			target = o
			break
	_check("找到可采集树石", not target.is_empty())
	if target.is_empty():
		w.call("deactivate")
		w.queue_free()
		return
	var cell: Vector2i = target["cell"]
	var kind := int(target["kind"])
	var key := StreamWorldState.key_of(cell)
	var gen: RefCounted = CHUNK_GEN.new()
	var chunk: Vector2i = gen.chunk_of(cell)
	var chunk_flags_before := w.call("decor_layer_of", chunk) != null
	var tree_cell := Vector2i(-1, -1)
	for raw in gen.objects_in_chunk(chunk):
		var o: Dictionary = raw
		if int(o["kind"]) == 0 or int(o["kind"]) == 1:
			tree_cell = o["cell"]
			break
	_check("同块找到不可采集大树作为幸存对照", tree_cell.x >= 0, str(tree_cell))
	var before_count := int(w.call("entity_count"))
	# 通过 nearest_object 找到目标（真实玩家交互入口）
	var node: Node2D = target.get("node", null)
	if node == null:
		# live_objects 不带 node；从 nearest_object 按底边坐标定位
		var gpos := Vector2(cell.x * 32 + 16, (cell.y + 1) * 32)
		var near: Dictionary = w.call("nearest_object", gpos, 80.0)
		_check("nearest_object 命中目标", not near.is_empty() and near.get("cell", Vector2i(-1, -1)) == cell,
			str(near.get("cell", "")))
		if not near.is_empty():
			_check("nearest_object 标记 harvestable", bool(near.get("harvestable", false)))
			_check("nearest_object 带提示文案", String(near.get("prompt", "")) != "")
			var r1: Dictionary = w.call("harvest_object", near)
			_check("采集成功", bool(r1.get("ok", false)), str(r1))
			_check("采集返回物品与数量",
				String(r1.get("item", "")) != "" and int(r1.get("n", 0)) > 0, str(r1))
			var r2: Dictionary = w.call("harvest_object", near)
			_check("重复采集同一处被拒", not bool(r2.get("ok", false)), str(r2))
			var trees_cant: Dictionary = w.call("harvest_object", {"cell": tree_cell, "kind": 0})
			_check("大树不可徒手采集", not bool(trees_cant.get("ok", false)), str(trees_cant))
	_check("采集后逻辑状态记录已清理", StreamWorldState.is_cleared(cell))
	_check("采集后实体数减少 1", int(w.call("entity_count")) == before_count - 1,
		str(w.call("entity_count")))
	# 卸载整块区域再重载
	w.sync_to_cell(Vector2i(490, 490))
	_check("已离开目标块", not bool(w.call("is_chunk_loaded", chunk)))
	_check("离开后清理数据仍在", StreamWorldState.is_cleared(cell))
	w.sync_to_cell(Vector2i(256, 280))
	_check("回到目标块后重新加载", bool(w.call("is_chunk_loaded", chunk)))
	var exists_cleared := false
	var exists_tree := false
	var exists_other := false
	for raw in w.call("live_objects"):
		var o: Dictionary = raw
		if o["cell"] == cell:
			exists_cleared = true
		if o["cell"] == tree_cell and tree_cell.x >= 0:
			exists_tree = true
		if int(o.get("kind", -1)) >= 3 and o["cell"] != cell and WorldObjectManager.is_harvestable(int(o["kind"])):
			exists_other = true
	_check("重载后已采集格不复活", not exists_cleared)
	_check("重载后未改动大树原样恢复", tree_cell.x < 0 or exists_tree)
	_check("重载后其他可采集树石仍在", exists_other)
	_check("重载后地形仍铺满 9 块", int(w.call("loaded_cell_count")) == 9 * 4096)
	# 新节点实例直接按状态恢复（等价于退出地图再进）
	w.call("deactivate")
	w.queue_free()
	var w2 := _make_world()
	w2.sync_to_cell(Vector2i(256, 280))
	var still_cleared := false
	for raw in w2.call("live_objects"):
		var o: Dictionary = raw
		if o["cell"] == cell:
			still_cleared = true
	_check("新建世界节点按持久状态重建（不复活）", not still_cleared)
	w2.call("deactivate")
	w2.queue_free()


# ---------------------------------------------------------------- 005 持久化
func _test_persistence() -> void:
	print("[CHUNK-005] 状态持久化与存档往返")
	StreamWorldState.reset_new_game()
	var c1 := Vector2i(256, 280)
	var c2 := Vector2i(300, 300)
	StreamWorldState.mark_cleared(c1)
	StreamWorldState.mark_cleared(c2)
	StreamWorldState.mark_visited(Vector2i(4, 4))
	StreamWorldState.mark_visited(Vector2i(5, 4))
	var d: Dictionary = StreamWorldState.serialize()
	_check("序列化包含版本/清理格/访问块",
		int(d.get("version", 0)) == 1 and (d.get("cleared", []) as Array).size() == 2
		and (d.get("visited", []) as Array).size() == 2, str(d))
	StreamWorldState.reset_new_game()
	_check("重置后清空", StreamWorldState.cleared_count() == 0 and StreamWorldState.visited_count() == 0)
	StreamWorldState.deserialize(d)
	_check("反序列化恢复清理格", StreamWorldState.is_cleared(c1) and StreamWorldState.is_cleared(c2))
	_check("反序列化恢复访问块", StreamWorldState.is_visited(Vector2i(4, 4)) and StreamWorldState.visited_count() == 2)
	# 真实 SaveManager 存读档（槽位 2，独立测试 XDG）
	# 先补一个最近的可采集格，避免槽位测试依赖世界节点
	var gen: RefCounted = CHUNK_GEN.new()
	var test_cell := Vector2i(-1, -1)
	for raw in gen.objects_in_chunk(Vector2i(6, 6)):
		var o: Dictionary = raw
		if WorldObjectManager.is_harvestable(int(o["kind"])):
			test_cell = o["cell"]
			break
	_check("压力块 (6,6) 有可采集项", test_cell.x >= 0)
	if test_cell.x >= 0:
		StreamWorldState.mark_cleared(test_cell)
	var probe := Node2D.new()
	probe.name = "StreamSaveProbe"
	add_child(probe)
	GameManager.player = probe
	MapRouter.set_current("south_wilds", "wilds_north_trail")
	WorldManager.set_active_map("south_wilds")
	probe.position = WorldManager.cell_to_world(Vector2i(256, 280))
	var saved: Dictionary = SaveManager.save_game(2, true)
	_check("南境荒野存档成功", bool(saved.get("ok", false)), str(saved))
	# 读完清态，再读档验证 stream_world 块与地图身份都回来
	StreamWorldState.reset_new_game()
	MapRouter.set_current("central_farm", "farm_spawn")
	WorldManager.set_active_map("central_farm")
	GameManager.pending_world_location = {}
	var loaded: Dictionary = SaveManager.load_game(2)
	_check("读档成功", bool(loaded.get("ok", false)), str(loaded))
	_check("读档恢复清理格", StreamWorldState.is_cleared(c1) and StreamWorldState.is_cleared(c2))
	_check("读档恢复访问块", StreamWorldState.visited_count() == 2 and StreamWorldState.is_visited(Vector2i(4, 4)))
	if test_cell.x >= 0:
		_check("读档恢复压力块清理格", StreamWorldState.is_cleared(test_cell))
	var pending: Dictionary = GameManager.pending_world_location
	_check("读档带出地图身份 south_wilds", String(pending.get("map_id", "")) == "south_wilds", str(pending))
	_check("读档带出荒野坐标", is_equal_approx(float(pending.get("x", 0.0)), probe.position.x)
		or float(pending.get("x", 0.0)) > 0.0, str(pending))
	GameManager.pending_world_location = {}
	GameManager.player = null
	probe.queue_free()
	MapRouter.set_current("central_farm", "farm_spawn")
	WorldManager.set_active_map("central_farm")
	# 老档没有 stream_world 块：deserialize({}) 回到空状态，不报错
	StreamWorldState.deserialize({})
	_check("缺省 stream_world 块按空状态恢复",
		StreamWorldState.cleared_count() == 0 and StreamWorldState.visited_count() == 0)


# ---------------------------------------------------------------- 006 全图压力遍历
func _test_stress_all_chunks() -> void:
	print("[CHUNK-006] 全图 64 块压力遍历")
	StreamWorldState.reset_new_game()
	var g: RefCounted = CHUNK_GEN.new()
	var w := _make_world()
	var t0 := Time.get_ticks_msec()
	var max_loaded := 0
	var bad_window := 0
	var bad_center := 0
	var cells_checked := 0
	var visited_seen := {}
	for i in 64:
		var ch: Vector2i = g.chunk_at_index(i)
		var origin: Vector2i = g.chunk_origin(ch)
		var cell := origin + Vector2i(32, 32)
		w.call("sync_to_cell", cell)
		var n := int(w.call("loaded_chunk_count"))
		if n > max_loaded:
			max_loaded = n
		if n > 9:
			bad_window += 1
		if not bool(w.call("is_chunk_loaded", ch)):
			bad_center += 1
		visited_seen[ch] = true
		# 抽查每块只可能加载 4096 格/块（stats 内部统计真实 TileMap 已用格）
		var st: Dictionary = w.call("stats")
		if int(st.get("loaded_cells", 0)) != n * 4096:
			cells_checked += 1
		if i % 8 == 7:
			await get_tree().process_frame
	var elapsed := Time.get_ticks_msec() - t0
	var st_end: Dictionary = w.call("stats")
	print("[PERF] 遍历 64 块耗时 %d ms，累计加载 %d 次 / 卸载 %d 次，峰值同时加载 %d 块，访问记录 %d" % [
		elapsed, int(st_end.get("total_loads", 0)), int(st_end.get("total_unloads", 0)),
		max_loaded, StreamWorldState.visited_count()])
	_check("遍历了全部 64 块", visited_seen.size() == 64 and int(st_end.get("visited_chunks", 0)) == 64,
		"visited=%d" % int(st_end.get("visited_chunks", 0)))
	_check("任意时刻同时加载不超过 9 块", bad_window == 0 and max_loaded <= 9,
		"bad=%d max=%d" % [bad_window, max_loaded])
	_check("任意时刻中心块都在已加载集合", bad_center == 0, str(bad_center))
	_check("任意时刻格数 = 块数×4096", cells_checked == 0, str(cells_checked))
	_check("有真实的卸载发生（不是只增不减）", int(st_end.get("total_unloads", 0)) > 0,
		str(st_end.get("total_unloads", 0)))
	_check("累计加载 > 64（跨块重载可复现）", int(st_end.get("total_loads", 0)) >= 64)
	# 性能护栏：headless 64 块遍历应远低于 20 秒（架构可扩展，不是暴力全图）
	_check("逻辑层遍历耗时 < 20000ms", elapsed < 20000, str(elapsed))
	# 末尾整图卸载，检查节点无泄漏
	w.call("unload_all")
	_check("unload_all 后 loaded=0", int(w.call("loaded_chunk_count")) == 0)
	_check("unload_all 后地形层节点全部释放", w.get("terrain_root").get_child_count() == 0,
		str(w.get("terrain_root").get_child_count()))
	_check("unload_all 后实体全部释放", w.call("entity_count") == 0 and w.get("entities").get_child_count() == 0,
		"entities=%d children=%d" % [int(w.call("entity_count")), w.get("entities").get_child_count()])
	w.queue_free()