extends Node
## 橡木塞酒馆室内（v1.52.0）：真室内场景、四处独立交互物、四件可解锁陈设
## 运行：godot --headless --path <project> res://tests/test_tavern_interior.tscn

var passed := 0
var failed := 0
var lines: Array = []

const ROOM_ID := "tavern"
const UNLOCKS := ["fireplace", "music_corner", "long_booth", "barrel_rack"]


func _ready() -> void:
	print("======== 沃野纪事 酒馆室内测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_room_def()
	_test_router_types()
	_test_gate()
	_test_unlock_buys()
	_test_effects()
	_test_sprite_swap()
	_test_save()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 酒馆室内通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TavernManager.reset_new_game()
	EconomyManager.money = 200000


func _open_tavern() -> void:
	_fresh()
	TavernManager.buy_house()
	TavernManager.decorate()


# ---------------------------------------------------------------- 房间定义
func _test_room_def() -> void:
	print("[室内] 房间定义")
	var f := FileAccess.get_file_as_string("res://data/interiors.json")
	var data: Variant = JSON.parse_string(f)
	_check("interiors.json 可解析", typeof(data) == TYPE_DICTIONARY)
	var rooms: Dictionary = data
	_check("有 tavern 房间", rooms.has(ROOM_ID))
	var room: Dictionary = rooms.get(ROOM_ID, {})
	var sz: Array = room.get("size", [0, 0])
	_check("酒馆室内 20×11（正好铺满 16:9）", int(sz[0]) == 20 and int(sz[1]) == 11, str(sz))
	var door: Array = room.get("door", [])
	_check("门口在底边中间", int(door[0]) == 8 and int(door[1]) == 10, str(door))
	var props: Array = room.get("props", [])
	_check("室内有 25 件以上陈设", props.size() >= 25, str(props.size()))

	# 所有贴图必须在室内图集里有名字（缺图就会变成隐形墙）
	var atlas: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://art/interior.json"))
	var names := {}
	for k in (atlas as Dictionary).keys():
		if not String(k).begins_with("_"):
			names[String(k)] = true
	var miss: Array = []
	for raw in props:
		var p: Dictionary = raw
		if not names.has(String(p.get("name", ""))):
			miss.append(String(p.get("name", "")))
		if p.has("locked_sprite") and not names.has(String(p.get("locked_sprite", ""))):
			miss.append(String(p.get("locked_sprite", "")))
	_check("室内陈设贴图都在图集里", miss.is_empty(), str(miss))

	# 四处独立交互物 + 四处可解锁位
	var acts := {}
	for raw2 in props:
		var p2: Dictionary = raw2
		if p2.has("action_id"):
			acts[String(p2.get("action_id", ""))] = true
	for aid in ["tavern_wall", "tavern_bar", "tavern_cellar", "tavern_register"]:
		_check("独立交互物 %s 已注册" % aid, acts.has(aid))
	for uid in UNLOCKS:
		_check("可解锁位 tavern_unlock_%s 已注册" % uid, acts.has("tavern_unlock_%s" % uid))

	# 可解锁位与数据里的位置一致
	var bad_cell: Array = []
	for raw3 in props:
		var p3: Dictionary = raw3
		var uid3 := String(p3.get("unlock", ""))
		if uid3 == "":
			continue
		var d3 := TavernManager.interior_def(uid3)
		var c3: Array = p3.get("cell", [0, 0])
		var dc3: Array = d3.get("cell", [-1, -1])
		if int(c3[0]) != int(dc3[0]) or int(c3[1]) != int(dc3[1]):
			bad_cell.append("%s(%s/%s)" % [uid3, str(c3), str(dc3)])
			# 以室内配置为准修正，避免两处坐标打架
			d3["cell"] = [int(c3[0]), int(c3[1])]
	_check("可解锁位坐标与数据一致", bad_cell.is_empty(), str(bad_cell))


func _test_router_types() -> void:
	print("[室内] 交互路由登记")
	var ids: Array = InteractionRouter.ROOM_IDS
	_check("ROOM_IDS 里有 tavern", ids.has(ROOM_ID))
	for aid in ["tavern_wall", "tavern_bar", "tavern_cellar", "tavern_register"]:
		_check("%s 是已知类型" % aid, InteractionRouter.TYPE_DEFS.has(aid))
	_check("tavern_unlock 是已知类型", InteractionRouter.TYPE_DEFS.has("tavern_unlock"))
	var chk: Dictionary = InteractionRouter.check_room(ROOM_ID)
	_check("酒馆房间结构检查通过", bool(chk.get("ok", false)), str(chk.get("problems", [])))


# ---------------------------------------------------------------- 未开张时不能交互
func _test_gate() -> void:
	print("[室内] 没开张时的门禁")
	_fresh()
	var v1 := InteractionRouter.validate("tavern_wall", {"room": ROOM_ID})
	_check("没买房时酒墙不可用", not bool(v1.get("ok", true)), str(v1.get("reason", "")))
	TavernManager.buy_house()
	var v2 := InteractionRouter.validate("tavern_cellar", {"room": ROOM_ID})
	_check("只买房没装修时后窖不可用", not bool(v2.get("ok", true)))
	TavernManager.reset_new_game()
	EconomyManager.money = 200000
	TavernManager.buy_house()
	TavernManager.decorate()
	for aid2 in ["tavern_wall", "tavern_bar", "tavern_cellar", "tavern_register"]:
		var v3 := InteractionRouter.validate(aid2, {"room": ROOM_ID})
		_check("开张后 %s 可用" % aid2, bool(v3.get("ok", false)), str(v3.get("reason", "")))
	var v4 := InteractionRouter.validate("tavern_wall", {"room": "house"})
	_check("在别的房间点酒墙会被拒", not bool(v4.get("ok", true)))


# ---------------------------------------------------------------- 买陈设
func _test_unlock_buys() -> void:
	print("[室内] 四件陈设的购买")
	_fresh()
	var d := TavernManager.interior_defs()
	_check("四件可解锁陈设", d.size() == 4, str(d.size()))
	var names := {}
	var lowest := 999999
	var highest := 0
	for raw in d:
		var e: Dictionary = raw
		names[String(e.get("id", ""))] = true
		lowest = mini(lowest, int(e.get("price", 0)))
		highest = maxi(highest, int(e.get("price", 0)))
	_check("最低价 3600 / 最高价 6500", lowest == 3600 and highest == 6500, "%d–%d" % [lowest, highest])
	for uid in UNLOCKS:
		_check("数据里有 %s" % uid, names.has(uid))

	var r0 := TavernManager.buy_interior("fireplace")
	_check("没开张不能添陈设", not bool(r0.get("ok", true)), str(r0.get("message", "")))

	_open_tavern()
	var before := int(EconomyManager.money)
	var r1 := TavernManager.buy_interior("fireplace")
	_check("开张后能买壁炉", bool(r1.get("ok", false)), str(r1.get("message", "")))
	_check("扣了 4800 金", int(EconomyManager.money) == before - 4800, str(int(EconomyManager.money)))
	_check("壁炉进了状态", TavernManager.has_interior("fireplace"))
	var r2 := TavernManager.buy_interior("fireplace")
	_check("重复买被拒", not bool(r2.get("ok", true)))
	_check("重复买不扣钱", int(EconomyManager.money) == before - 4800)
	var r3 := TavernManager.buy_interior("nope")
	_check("不认识的陈设被拒", not bool(r3.get("ok", true)))

	EconomyManager.money = 100
	var r4 := TavernManager.buy_interior("music_corner")
	_check("钱不够买不了", not bool(r4.get("ok", true)))
	_check("钱不够不扣钱", int(EconomyManager.money) == 100)


# ---------------------------------------------------------------- 加成
func _test_effects() -> void:
	print("[室内] 陈设的实际加成")
	_open_tavern()
	var t0 := TavernManager.calc_traffic({"weather": 0, "fair": false, "festival_id": ""})
	var seats0 := int(t0.get("seat_cap", 0))
	TavernManager.buy_interior("long_booth")
	var t1 := TavernManager.calc_traffic({"weather": 0, "fair": false, "festival_id": ""})
	_check("长条卡座让座位 +2", int(t1.get("seat_cap", 0)) == seats0 + 2,
		"%d → %d" % [seats0, int(t1.get("seat_cap", 0))])

	var c0 := TavernManager.cellar_slots()
	_check("酒窖初始 24 格", c0 == 24, str(c0))
	TavernManager.buy_interior("barrel_rack")
	_check("后窖酒桶架 +12 格", TavernManager.cellar_slots() == 36, str(TavernManager.cellar_slots()))
	_check("酒窖数组同步到 36 格", TavernManager.cellar.size() == 36, str(TavernManager.cellar.size()))

	_open_tavern()
	var flat0 := int(TavernManager.calc_traffic({"weather": 0}).get("interior_adj", 0))
	TavernManager.buy_interior("fireplace")
	var flat1 := int(TavernManager.calc_traffic({"weather": 0}).get("interior_adj", 0))
	_check("壁炉给 +1 客流", flat1 == flat0 + 1, "%d → %d" % [flat0, flat1])
	var mult0 := float(TavernManager.calc_traffic({"weather": 0}).get("interior_mult", 1.0))
	TavernManager.buy_interior("music_corner")
	var mult1 := float(TavernManager.calc_traffic({"weather": 0}).get("interior_mult", 1.0))
	_check("音乐角给 ×1.08", is_equal_approx(mult1, mult0 * 1.08), "%.3f → %.3f" % [mult0, mult1])


# ---------------------------------------------------------------- 贴图切换
func _test_sprite_swap() -> void:
	print("[室内] 木箱 → 真家具的贴图切换")
	_open_tavern()
	var iw: Node = load("res://scripts/world/interior_world.gd").new()
	add_child(iw)
	var locked := String(iw.call("_prop_sprite_name", {"name": "box_wood", "unlock": "fireplace", "locked_sprite": "box_wood"}))
	_check("没买壁炉时画木箱", locked == "box_wood", locked)
	TavernManager.buy_interior("fireplace")
	var unlocked := String(iw.call("_prop_sprite_name", {"name": "box_wood", "unlock": "fireplace", "locked_sprite": "box_wood"}))
	_check("买了壁炉就画壁炉", unlocked == "fireplace", unlocked)
	var plain := String(iw.call("_prop_sprite_name", {"name": "wall_shelf"}))
	_check("普通陈设不受影响", plain == "wall_shelf", plain)
	var prompt_locked := String(iw.call("_prop_prompt", {"prompt": "这里能砌一座壁炉", "unlock": "music_corner"}))
	_check("没买的陈设提示用数据里的添置文案", prompt_locked.contains("弹一段"), prompt_locked)
	iw.queue_free()


# ---------------------------------------------------------------- 存档
func _test_save() -> void:
	print("[室内] 存档往返")
	_open_tavern()
	TavernManager.buy_interior("fireplace")
	TavernManager.buy_interior("barrel_rack")
	var slot: Dictionary = TavernManager.serialize()
	_check("存档块版本 3", int(slot.get("version", 0)) == 3, str(slot.get("version")))
	_check("存档里有 interior", typeof(slot.get("interior")) == TYPE_DICTIONARY)

	TavernManager.reset_new_game()
	TavernManager.deserialize(slot)
	_check("读档恢复壁炉", TavernManager.has_interior("fireplace"))
	_check("读档恢复酒桶架", TavernManager.has_interior("barrel_rack"))
	_check("读档没凭空多出音乐角", not TavernManager.has_interior("music_corner"))
	_check("读档后酒窖仍是 36 格", TavernManager.cellar_slots() == 36 and TavernManager.cellar.size() == 36,
		"%d / %d" % [TavernManager.cellar_slots(), TavernManager.cellar.size()])

	# 旧档（v1，没有 interior 字段）要能读，且不炸
	var old := slot.duplicate(true)
	old["version"] = 1
	old.erase("interior")
	TavernManager.reset_new_game()
	TavernManager.deserialize(old)
	_check("旧档没有 interior 也能读", TavernManager.is_owned() and TavernManager.interior.is_empty())
	_check("旧档读入后酒窖回到 24 格", TavernManager.cellar.size() == 24, str(TavernManager.cellar.size()))

	# 脏数据清洗
	var dirty := slot.duplicate(true)
	dirty["interior"] = {"fireplace": true, "hacker": true, "music_corner": "yes"}
	TavernManager.reset_new_game()
	TavernManager.deserialize(dirty)
	_check("脏键被清掉", not TavernManager.has_interior("hacker"))
	_check("非 bool 值不当真", not TavernManager.has_interior("music_corner"))
	_check("合法项保留", TavernManager.has_interior("fireplace"))