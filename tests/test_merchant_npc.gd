extends Node
## 收货商人是个真人（v1.54.0）：营业时段进店 / 走位 / 聊这一单 / 不在时拒绝
## 运行：godot --headless --path <project> res://tests/test_merchant_npc.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 商人 NPC 测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_hours()
	_test_visiting()
	_test_path()
	_test_brief()
	_test_router()
	_test_art()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 商人 NPC 通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _open_tavern() -> void:
	TavernManager.reset_new_game()
	EconomyManager.money = 200000
	TavernManager.buy_house()
	TavernManager.decorate()


## 往酒墙第 i 格塞 n 瓶（走正常上墙接口）
func _stock(slot_i: int, item_id: String, quality: String, n: int) -> Dictionary:
	var cid := "bag"
	InventoryManager.add_batch_to(cid, item_id, n, 0, "test", quality)
	var first := ""
	for raw in InventoryManager.batches_in(cid, item_id):
		var b: Dictionary = raw
		if String(b.get("quality", "")) == quality:
			first = String(b.get("batch_id", ""))
			break
	if first == "":
		return {"ok": false, "message": "没有这批酒"}
	for k in n:
		var r := TavernManager.place_to_wall(cid, item_id, quality, first, 1, slot_i)
		if not bool(r.get("ok", false)):
			return r
	return {"ok": true}


## 找一个商人真的会来的营业日（按真实天气快照算，遇上雷雨就往后挪）
func _first_merchant_day() -> int:
	_open_tavern()
	_stock(0, "wine_red_reserve", "fine", 6)
	for d in 60:
		if int(TavernManager.merchant_plan(d).get("count", 0)) > 0:
			TavernManager.reset_new_game()
			return d
	TavernManager.reset_new_game()
	return -1


func _at(minute: int) -> void:
	TimeManager.total_minutes = minute


# ---------------------------------------------------------------- 营业时段
func _test_hours() -> void:
	print("[商人NPC] 营业时段")
	_open_tavern()
	_at(20 * 60)
	_check("20:00 开着门", TavernManager.is_open_now())
	_at(23 * 60 + 30)
	_check("23:30 还开着", TavernManager.is_open_now())
	_at(0 * 60 + 40)
	_check("00:40 跨零点仍算营业", TavernManager.is_open_now())
	_at(2 * 60 + 30)
	_check("02:30 打烊了", not TavernManager.is_open_now())
	_at(12 * 60)
	_check("中午不开门", not TavernManager.is_open_now())
	_at(17 * 60 + 59)
	_check("18:00 差一分钟还没开", not TavernManager.is_open_now())


# ---------------------------------------------------------------- 人在不在
func _test_visiting() -> void:
	print("[商人NPC] 谁在店里")
	TavernManager.reset_new_game()
	_at(20 * 60)
	_check("店还没买下来，门口没人", not TavernManager.merchant_visiting())
	_open_tavern()
	_check("店开了但酒墙空着，他不来", not TavernManager.merchant_visiting())
	_check("空单时聊不上", not bool(TavernManager.merchant_brief().get("ok", true)))
	# 只有粗酒（good 以下）：不够格，商人照样不来
	_stock(0, "wine_red_village", "plain", 6)
	_check("只有粗酒他不收", not TavernManager.merchant_visiting())
	TavernManager.reset_new_game()
	_open_tavern()
	# 换成 fine 的整瓶，且定一个商人真的会来的营业日
	var day := _first_merchant_day()
	_check("60 天里总能找到他来的那天", day >= 0)
	_open_tavern()
	_stock(0, "wine_red_reserve", "fine", 6)
	TimeManager.day_index = day
	_at(20 * 60)
	_check("营业时段 + 有 fine 整瓶 → 他在店里", TavernManager.merchant_visiting())
	_at(12 * 60)
	_check("同一单，中午他不在", not TavernManager.merchant_visiting())


# ---------------------------------------------------------------- 走位
func _test_path() -> void:
	print("[商人NPC] 进店走位")
	var path: Array = TavernManager.merchant_path()
	_check("走位至少两段", path.size() >= 2)
	_check("从门口起步", (path[0] as Vector2i) == Vector2i(8, 10))
	_check("终点就是站位", (path[path.size() - 1] as Vector2i) == TavernManager.merchant_spot())
	_check("站位在 [6,9]", TavernManager.merchant_spot() == Vector2i(6, 9))
	# 走位每一格都得是空的，否则商人会从吧台里穿过去
	var raw := FileAccess.get_file_as_string("res://data/interiors.json")
	var data: Variant = JSON.parse_string(raw)
	var occ := {}
	for p in ((data as Dictionary).get("tavern", {}) as Dictionary).get("props", []):
		var c: Array = (p as Dictionary).get("cell", [])
		if c.size() == 2:
			occ[Vector2i(int(c[0]), int(c[1]))] = String((p as Dictionary).get("name", ""))
	var blocked: Array = []
	for i in range(1, path.size()):
		var cell: Vector2i = path[i]
		# 站位那一格本来就是他自己登记的地方，不算穿模
		if occ.has(cell) and String(occ[cell]) != "npc_merchant":
			blocked.append("%s@%s" % [occ[cell], str(cell)])
	_check("走位不穿家具", blocked.is_empty(), str(blocked))


# ---------------------------------------------------------------- 说活
func _test_brief() -> void:
	print("[商人NPC] 聊这一单")
	_open_tavern()
	var day := _first_merchant_day()
	_open_tavern()
	_stock(0, "wine_red_reserve", "fine", 6)
	TimeManager.day_index = day
	_at(20 * 60)
	var b: Dictionary = TavernManager.merchant_brief()
	_check("他愿意聊", bool(b.get("ok", false)), str(b))
	var txt := String(b.get("text", ""))
	_check("提到整瓶", txt.find("整瓶") >= 0, txt)
	_check("报得出瓶数", txt.find("瓶") >= 0)
	var plan: Dictionary = b.get("plan", {})
	_check("带回这一单的计划", int(plan.get("count", 0)) > 0)
	_check("钱进收银台这句在", txt.find("收银台") >= 0)
	_at(12 * 60)
	_check("白天搭不上话", not bool(TavernManager.merchant_brief().get("ok", true)))


# ---------------------------------------------------------------- 路由
func _test_router() -> void:
	print("[商人NPC] 交互路由")
	var tgt := {}
	for t in InteractionRouter.for_room("tavern"):
		if String((t as Dictionary).get("action_id", "")) == "tavern_merchant":
			tgt = t
	_check("酒馆登记了商人这个交互点", not tgt.is_empty(), str(tgt))
	_check("类型是 tavern_merchant", String(tgt.get("action_type", "")) == "tavern_merchant")
	_check("存档归 tavern 块", String(tgt.get("save_field", "")) == "tavern")
	_check("提示是「说话」", String(tgt.get("prompt", "")).find("说话") >= 0)
	# 人不在时点他：拒绝，且不许说成功
	TavernManager.reset_new_game()
	var miss: Dictionary = InteractionRouter.request("tavern_merchant", {"room": "tavern"})
	_check("没开店时点了会被拒", not bool(miss.get("ok", true)), str(miss))


# ---------------------------------------------------------------- 贴图
func _test_art() -> void:
	print("[商人NPC] 贴图")
	var mf := FileAccess.get_file_as_string("res://art/interior.json")
	var man: Variant = JSON.parse_string(mf)
	_check("图集清单可解析", typeof(man) == TYPE_DICTIONARY)
	var has_frame := typeof(man) == TYPE_DICTIONARY and (man as Dictionary).has("npc_merchant")
	_check("图集里有商人这一帧", has_frame)
	if has_frame:
		var rc: Array = (man as Dictionary)["npc_merchant"]
		_check("帧坐标在 32 网格上", int(rc[0]) % 32 == 0 and int(rc[1]) % 32 == 0, str(rc))
		var md5_ok := String(((man as Dictionary).get("_meta", {}) as Dictionary).get("atlas_md5", "")) != ""
		_check("清单带了图集 md5", md5_ok)
	var raw := FileAccess.get_file_as_string("res://data/interiors.json")
	var data: Variant = JSON.parse_string(raw)
	var visitor := {}
	for p in ((data as Dictionary).get("tavern", {}) as Dictionary).get("props", []):
		if String((p as Dictionary).get("action_id", "")) == "tavern_merchant":
			visitor = p
	_check("商人站位标了 visitor（不静态出图）", String(visitor.get("visitor", "")) == "merchant", str(visitor))
	_check("站位不出碰撞", bool(visitor.get("solid", true)) == false)