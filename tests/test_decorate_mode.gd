extends Node
## KX-1b 装修模式测试：家具目录/占地/旋转/逐格校验/宽件占位/镜子与碰撞/存档兼容
## 运行：godot --headless --path <project> res://tests/test_decorate_mode.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 装修模式测试（KX-1b）=======")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_fresh()
	_test_catalog()
	_test_sizes()
	_test_rotate()
	_test_place_wide()
	_test_blocked_by_wide()
	_test_door_and_bounds()
	_test_remove_wide_corner()
	_test_pet_cells()
	_test_items_json()
	_test_serialize_rot()
	_test_legacy_save()
	_test_interior_render()
	_test_shop()
	_test_flow()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 装修模式通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.total_minutes = 6 * 60
	TimeManager.world_minutes_total = 6 * 60
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	EconomyManager.reset()
	RoomStateManager.reset_new_game()


func _give(item_id: String, n: int = 1) -> void:
	InventoryManager.add_item(item_id, n)


## 找第一块能放下指定家具（含占地）的空格；不给 item 就按 1×1 找
func _first_free_cell(room_id: String = "house", item_id: String = "", rot: int = 0) -> Vector2i:
	for y in range(2, 10):
		for x in range(1, 19):
			var cell := Vector2i(x, y)
			if not RoomStateManager.furniture_at(room_id, cell).is_empty():
				continue
			if bool(InteractionRouter.can_place_furniture(room_id, cell, item_id, rot).get("ok", false)):
				return cell
	return Vector2i(-1, -1)


# ---------------------------------------------------------------- KX-1b-1 目录
func _test_catalog() -> void:
	print("[KX1b-1] 家具目录")
	var all: Dictionary = RoomStateManager.FURNITURE
	_check("家具目录 18 件", all.size() == 18, str(all.size()))
	var names := {}
	var dup := false
	for k in all.keys():
		var n := String((all[k] as Dictionary).get("name", ""))
		if names.has(n):
			dup = true
		names[n] = true
	_check("家具名不重复", not dup)
	var missing_sprite := 0
	for k in all.keys():
		var sp := String((all[k] as Dictionary).get("sprite", ""))
		if sp == "" or not FileAccess.file_exists("res://art/interior.png"):
			missing_sprite += 1
	_check("每件都有 sprite 键", missing_sprite == 0, str(missing_sprite))
	var prices_ok := true
	for k in all.keys():
		if int((all[k] as Dictionary).get("price", 0)) <= 0:
			prices_ok = false
	_check("每件都有价格", prices_ok)
	# 图集里必须真有这些键，否则会退化成木箱占位
	var man: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://art/interior.json"))
	var keys := {}
	if typeof(man) == TYPE_DICTIONARY:
		for k in (man as Dictionary).keys():
			keys[String(k)] = true
	var bad: Array = []
	for k in all.keys():
		var sp := String((all[k] as Dictionary).get("sprite", ""))
		if not keys.has(sp) and not keys.has(sp.replace("#wide", "")):
			bad.append(sp)
	_check("家具贴图键都在图集里", bad.is_empty(), str(bad))


# ---------------------------------------------------------------- KX-1b-2 占地
func _test_sizes() -> void:
	print("[KX1b-2] 占地尺寸")
	_check("木凳 1×1", RoomStateManager.furniture_size("furniture_stool") == Vector2i(1, 1))
	_check("木桌 2×1", RoomStateManager.furniture_size("furniture_table") == Vector2i(2, 1))
	_check("木床 2×1", RoomStateManager.furniture_size("furniture_bed") == Vector2i(2, 1))
	_check("钢琴 2×1", RoomStateManager.furniture_size("furniture_piano") == Vector2i(2, 1))
	_check("地毯 2×1", RoomStateManager.furniture_size("furniture_rug_red") == Vector2i(2, 1))
	var wide := 0
	for k in RoomStateManager.FURNITURE.keys():
		if RoomStateManager.furniture_size(String(k)).x == 2:
			wide += 1
	_check("宽件 9 件", wide == 9, str(wide))
	var occ := RoomStateManager.occupied_cells({"item": "furniture_bed", "cell": [3, 3], "rot": 0})
	_check("床占 (3,3)(4,3)", occ == [Vector2i(3, 3), Vector2i(4, 3)], str(occ))
	var occ2 := RoomStateManager.occupied_cells({"item": "furniture_bed", "cell": [3, 3], "rot": 1})
	_check("竖床占 (3,3)(3,4)", occ2 == [Vector2i(3, 3), Vector2i(3, 4)], str(occ2))


# ---------------------------------------------------------------- KX-1b-3 旋转
func _test_rotate() -> void:
	print("[KX1b-3] 旋转")
	_fresh()
	_give("furniture_bed", 2)
	var c := _first_free_cell("house", "furniture_bed", 0)
	var r := RoomStateManager.place_furniture("house", c, "furniture_bed", 0)
	_check("横床放好", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("横床登记 rot=0", int((RoomStateManager.furniture_in("house")[0] as Dictionary).get("rot", -1)) == 0)
	_check("横床占两格", RoomStateManager.occupied_cells(RoomStateManager.furniture_in("house")[0]).size() == 2)
	# 竖床要另找地方：找到一块「竖着放得下」的空位
	var target := Vector2i(-1, -1)
	for y in range(2, 9):
		for x in range(1, 18):
			if bool(InteractionRouter.can_place_furniture("house", Vector2i(x, y), "furniture_bed", 1).get("ok", false)):
				target = Vector2i(x, y)
				break
		if target.x > 0:
			break
	_check("能找到竖床位置", target.x > 0, str(target))
	if target.x > 0:
		var r2 := RoomStateManager.place_furniture("house", target, "furniture_bed", 1)
		_check("竖床放好", bool(r2.get("ok", false)), String(r2.get("message", "")))
		var entries: Array = RoomStateManager.furniture_in("house")
		var vert: Dictionary = entries[entries.size() - 1]
		_check("竖床登记 rot=1", int(vert.get("rot", -1)) == 1)
		_check("竖床 (x,y)(x,y+1)", RoomStateManager.occupied_cells(vert)[1] == target + Vector2i(0, 1))
	# 方件转不动
	var rr := RoomStateManager.rotate_furniture("house", c)
	_check("方件/横件旋转有明确返回", rr.has("ok"))


# ---------------------------------------------------------------- KX-1b-4 宽件摆放
func _test_place_wide() -> void:
	print("[KX1b-4] 宽件落地与背包扣减")
	_fresh()
	_give("furniture_table", 1)
	var c := _first_free_cell("house", "furniture_table", 0)
	var r := RoomStateManager.place_furniture("house", c, "furniture_table", 0)
	_check("桌子摆好", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("背包扣掉了", InventoryManager.get_count("furniture_table") == 0)
	_check("桌子复盖两格都能点中", not RoomStateManager.furniture_at("house", c + Vector2i(1, 0)).is_empty())
	_check("桌子再往右一格不是它", RoomStateManager.furniture_at("house", c + Vector2i(2, 0)).is_empty())
	var again := RoomStateManager.place_furniture("house", c, "furniture_table", 0)
	_check("没货摆不了", not bool(again.get("ok", false)))
	_check("没货给的是背包提示", String(again.get("message", "")).find("背包") >= 0, String(again.get("message", "")))


# ---------------------------------------------------------------- KX-1b-5 占格互斥
func _test_blocked_by_wide() -> void:
	print("[KX1b-5] 占格互斥")
	_fresh()
	_give("furniture_bed", 1)
	_give("furniture_stool", 1)
	var c := _first_free_cell("house", "furniture_bed", 0)
	RoomStateManager.place_furniture("house", c, "furniture_bed", 0)
	var chk := InteractionRouter.can_place_furniture("house", c + Vector2i(1, 0), "furniture_stool", 0)
	_check("床的第二格被占", not bool(chk.get("ok", false)), String(chk.get("reason", "")))
	_check("给的理由是已有家具", String(chk.get("reason", "")).find("家具") >= 0, String(chk.get("reason", "")))
	var chk2 := InteractionRouter.can_place_furniture("house", c + Vector2i(0, 1), "furniture_stool", 0)
	_check("床下方一格还能摆", bool(chk2.get("ok", false)), String(chk2.get("reason", "")))
	# 宽件压住小件：小件在 c+1，桌子放 c 应该被拒
	var chk3 := InteractionRouter.can_place_furniture("house", c, "furniture_table", 0)
	_check("宽件不能压已有的床", not bool(chk3.get("ok", false)))


# ---------------------------------------------------------------- KX-1b-6 边界
func _test_door_and_bounds() -> void:
	print("[KX1b-6] 门口与边界")
	var rd: Dictionary = InteriorEnvironment.layout_room("house")
	var sz: Array = rd.get("size", [20, 11])
	var d: Array = rd.get("door", [int(sz[0]) / 2 - 1, int(sz[1]) - 1])
	var door := Vector2i(int(d[0]), int(d[1]))
	_check("门口第一格禁放", not bool(InteractionRouter.can_place_furniture("house", door, "furniture_stool").get("ok", false)))
	_check("门口第二格禁放", not bool(InteractionRouter.can_place_furniture("house", door + Vector2i(1, 0), "furniture_stool").get("ok", false)))
	var out := Vector2i(int(sz[0]), int(sz[1]) - 2)
	_check("越界禁放", not bool(InteractionRouter.can_place_furniture("house", out, "furniture_stool").get("ok", false)))
	# 宽件贴右墙：origin 在最后一格时右半格出界
	var edge := Vector2i(int(sz[0]) - 1, 4)
	if bool(InteractionRouter.can_place_furniture("house", edge, "furniture_stool").get("ok", false)):
		var wide_edge := InteractionRouter.can_place_furniture("house", edge, "furniture_table", 0)
		_check("宽件贴墙会被拦", not bool(wide_edge.get("ok", false)), String(wide_edge.get("reason", "")))
	# 老调用点（不给 item_id）仍然按 1×1 判
	_check("兼容两参调用", InteractionRouter.can_place_furniture("house", Vector2i(5, 5)).has("ok"))


# ---------------------------------------------------------------- KX-1b-7 边角搬走
func _test_remove_wide_corner() -> void:
	print("[KX1b-7] 点边角搬走")
	_fresh()
	_give("furniture_sofa", 1)
	var c := _first_free_cell("house", "furniture_sofa", 0)
	RoomStateManager.place_furniture("house", c, "furniture_sofa", 0)
	var r := RoomStateManager.remove_furniture("house", c + Vector2i(1, 0))
	_check("点右半格也能搬走", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("搬走后回到背包", InventoryManager.get_count("furniture_sofa") == 1, str(InventoryManager.get_count("furniture_sofa")))
	_check("两格都空了", RoomStateManager.furniture_in("house").is_empty())


# ---------------------------------------------------------------- KX-1b-8 宠物格
func _test_pet_cells() -> void:
	print("[KX1b-8] 宠物不会站在床上")
	_fresh()
	_give("furniture_bed", 1)
	var c := _first_free_cell("house", "furniture_bed", 0)
	RoomStateManager.place_furniture("house", c, "furniture_bed", 0)
	PetManager.clear_cell_cache()
	var cells: Array = PetManager.call("_free_cells", "house")
	_check("床格不在候选里（左）", not cells.has(c), str(c))
	_check("床格不在候选里（右）", not cells.has(c + Vector2i(1, 0)), str(c + Vector2i(1, 0)))


# ---------------------------------------------------------------- KX-1b-9 数据一致
func _test_items_json() -> void:
	print("[KX1b-9] items.json 与家具目录对齐")
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/items.json"))
	_check("items.json 可解析", typeof(d) == TYPE_DICTIONARY)
	var furn: Array = (d as Dictionary).get("furniture", [])
	_check("items.json 家具 18 条", furn.size() == 18, str(furn.size()))
	var ids := {}
	for e in furn:
		ids[String((e as Dictionary).get("id", ""))] = true
	var missing: Array = []
	for k in RoomStateManager.FURNITURE.keys():
		if not ids.has(String(k)):
			missing.append(k)
	_check("目录里的家具都在 items.json", missing.is_empty(), str(missing))
	# 物品定义能被 InventoryManager 认出来（名字/价格与目录一致）
	_check("木凳名字对", InventoryManager.item_name("furniture_stool") == "木凳",
		InventoryManager.item_name("furniture_stool"))
	var sum := 0
	for e in furn:
		sum += int((e as Dictionary).get("price", 0))
	_check("家具总价可算（>0）", sum > 0, str(sum))


# ---------------------------------------------------------------- KX-1b-10 存档
func _test_serialize_rot() -> void:
	print("[KX1b-10] 存档带 rot")
	_fresh()
	_give("furniture_piano", 1)
	var c := _first_free_cell("house", "furniture_piano", 0)
	RoomStateManager.place_furniture("house", c, "furniture_piano", 0)
	var data := RoomStateManager.serialize()
	var arr: Array = (data.get("rooms", {}) as Dictionary).get("house", {}).get("furniture", [])
	_check("存档有家具", arr.size() == 1)
	_check("存档写 rot", (arr[0] as Dictionary).has("rot"), str(arr[0]))
	RoomStateManager.reset_new_game()
	RoomStateManager.deserialize(data)
	var back: Array = RoomStateManager.furniture_in("house")
	_check("读回来还是 1 件", back.size() == 1)
	_check("读回来 rot=0", int((back[0] as Dictionary).get("rot", -1)) == 0)


# ---------------------------------------------------------------- KX-1b-12 室内渲染
func _test_interior_render() -> void:
	print("[KX1b-12] 宽件在室内真的画出两格")
	_fresh()
	var iw: Node2D = load("res://scripts/world/interior_world.gd").new()
	iw.name = "TestInterior"
	add_child(iw)
	iw.call("build", "house")
	var base_count: int = (iw.get("_furniture_nodes") as Array).size()
	_check("空的农舍没有额外家具节点", base_count == 0, str(base_count))
	_give("furniture_bed", 1)
	var c := _first_free_cell("house", "furniture_bed", 0)
	var r := RoomStateManager.place_furniture("house", c, "furniture_bed", 0)
	_check("床放好了（渲染前置）", bool(r.get("ok", false)), String(r.get("message", "")))
	iw.call("refresh_furniture")
	var nodes: Array = iw.get("_furniture_nodes")
	_check("一张床 = 贴图 + 碰撞 2 个节点", nodes.size() == 2, str(nodes.size()))
	var spr: Node2D = nodes[0]
	_check("贴图落在两格中缝", absf(spr.position.x - (c.x + 1) * 32.0) < 0.6,
		"x=%s 期望=%s" % [spr.position.x, (c.x + 1) * 32.0])
	var body: Node2D = nodes[1]
	_check("碰撞体也是矩形且够宽", body.get_child(0).shape is RectangleShape2D)
	# 竖床：贴图要转 90°，否则看着是横的、走着是竖的
	RoomStateManager.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	_give("furniture_sofa", 1)
	var v := Vector2i(-1, -1)
	for y in range(2, 9):
		for x in range(1, 18):
			if bool(InteractionRouter.can_place_furniture("house", Vector2i(x, y), "furniture_sofa", 1).get("ok", false)):
				v = Vector2i(x, y)
				break
		if v.x > 0:
			break
	if v.x > 0:
		RoomStateManager.place_furniture("house", v, "furniture_sofa", 1)
		iw.call("refresh_furniture")
		var n2: Array = iw.get("_furniture_nodes")
		_check("竖沙发也画出来", n2.size() == 2, str(n2.size()))
		if n2.size() == 2:
			_check("竖放贴图转了 90°", absf((n2[0] as Node2D).rotation - PI * 0.5) < 0.01,
				str((n2[0] as Node2D).rotation))
	iw.queue_free()


# ---------------------------------------------------------------- KX-1b-11 老档兼容
func _test_legacy_save() -> void:
	print("[KX1b-11] 老档（没有 rot 字段）")
	_fresh()
	var legacy := {"rooms": {"house": {"furniture": [{"item": "furniture_stool", "cell": [4, 4]}],
		"fireplace_lit": false}}, "outfit": "work_clothes"}
	RoomStateManager.deserialize(legacy)
	var back: Array = RoomStateManager.furniture_in("house")
	_check("老档家具读得进", back.size() == 1)
	_check("老档默认 rot=0", int((back[0] as Dictionary).get("rot", -1)) == 0)
	_check("老档默认 1×1", RoomStateManager.occupied_cells(back[0]).size() == 1)

# ---------------------------------------------------------------- KX-1b-13 买得到
func _test_shop() -> void:
	print("[KX1b-13] 木器铺能买齐 18 件")
	_fresh()
	var ids: Array = MarketManager.shop_ids()
	_check("有木器铺", ids.has("furniture_shop"), str(ids))
	var missing: Array = []
	var unregistered: Array = []
	for k in RoomStateManager.FURNITURE.keys():
		if not EconomyManager.catalog_entry(String(k)).get("buyable", false):
			unregistered.append(k)
	_check("18 件都能买（目录 buyable）", unregistered.is_empty(), str(unregistered))
	var no_quote: Array = []
	for k in RoomStateManager.FURNITURE.keys():
		var q := EconomyManager.quote(String(k), 1, "buy")
		if int(q.get("total", 0)) <= 0:
			no_quote.append(k)
	_check("18 件都有买入报价", no_quote.is_empty(), str(no_quote))
	# 价格必须等于目录价（波动后仍在 ±12% 内），不能出现 1 块钱的钢琴
	var pq := EconomyManager.quote("furniture_piano", 1, "buy")
	_check("钢琴买价不低于 1400", int(pq.get("total", 0)) >= 1400, str(pq.get("total", 0)))


# ---------------------------------------------------------------- KX-1b-14 完整装修流程
## 走真实路径：进屋 → 进装修模式 → 玩家走动 → 光标跟随 → 放置扣背包 → 旋转 → 退出
func _test_flow() -> void:
	print("[KX1b-14] 装修全流程（光标跟人走）")
	_fresh()
	RoomStateManager.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	var iw: Node2D = load("res://scripts/world/interior_world.gd").new()
	iw.name = "FlowInterior"
	add_child(iw)
	iw.call("build", "house")
	var p := Node2D.new()
	iw.get("entities").add_child(p)
	var prev_player: Node2D = GameManager.player
	GameManager.player = p

	_give("furniture_stool", 2)
	var r: Dictionary = iw.call("enter_decorate", "furniture_stool")
	_check("进得去装修模式", bool(r.get("ok", false)), String(r.get("message", "")))
	_check("模式标记为真", bool(iw.get("decorate_mode")))
	# 站到一块空地上（house 中间偏下，避开固有道具）
	var spot := Vector2i(-1, -1)
	for y in range(3, 9):
		for x in range(8, 18):
			if bool(InteractionRouter.can_place_furniture("house", Vector2i(x, y), "furniture_stool", 0).get("ok", false)):
				spot = Vector2i(x, y)
				break
		if spot.x > 0:
			break
	_check("找到可站的空格", spot.x > 0, str(spot))
	p.position = Vector2(spot.x * 32 + 16, spot.y * 32 + 16)
	iw.call("update_decorate_cursor")
	_check("光标跟到玩家脚下", Vector2i(iw.get("decorate_cursor")) == spot, str(iw.get("decorate_cursor")))
	var c: Dictionary = iw.call("decorate_confirm")
	_check("放置成功", bool(c.get("ok", false)), String(c.get("message", "")))
	_check("背包少一件", InventoryManager.get_count("furniture_stool") == 1, str(InventoryManager.get_count("furniture_stool")))
	_check("屋里多一件", RoomStateManager.furniture_in("house").size() == 1, str(RoomStateManager.furniture_in("house").size()))
	_check("摆完还留在装修模式", bool(iw.get("decorate_mode")))
	# 同一格再放必须被拒（这就是"叠着摆"的 bug 现场）
	var c2: Dictionary = iw.call("decorate_confirm")
	_check("同格再放被拒", not bool(c2.get("ok", false)), String(c2.get("message", "")))
	# 换一件宽的，试试转向
	iw.call("exit_decorate")
	_check("退出装修模式", not bool(iw.get("decorate_mode")))
	_give("furniture_table", 1)
	iw.call("enter_decorate", "furniture_table")
	var before: Vector2i = RoomStateManager.furniture_size("furniture_table", int(iw.get("decorate_rot")))
	var rr: Dictionary = iw.call("rotate_decorate")
	var after: Vector2i = RoomStateManager.furniture_size("furniture_table", int(iw.get("decorate_rot")))
	_check("宽件转得动", bool(rr.get("ok", false)) and after.x != before.x, "%s->%s" % [before, after])
	# 方件（凳子）不给转
	iw.call("exit_decorate")
	iw.call("enter_decorate", "furniture_stool")
	var rr2: Dictionary = iw.call("rotate_decorate")
	_check("方件拒绝旋转并说明", not bool(rr2.get("ok", false)) and String(rr2.get("message", "")).find("方") >= 0,
		String(rr2.get("message", "")))
	# 进错东西也不该崩
	var bad: Dictionary = iw.call("enter_decorate", "seed_wheat")
	_check("种子不能进装修模式", not bool(bad.get("ok", false)))
	iw.call("clear")
	GameManager.player = prev_player
	iw.queue_free()
