extends Node
## 酒馆商人客群与整瓶卖（v1.53.0）
## 运行：godot --headless --path <project> res://tests/test_tavern_merchant.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 商人客群测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_cfg()
	_test_eligibility()
	_test_determinism()
	_test_quality_gate()
	_test_storm_block()
	_test_settle_whole_bottles()
	_test_empty_cups_but_merchant()
	_test_save_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 商人客群通过 %d / 失败 %d ========" % [passed, failed])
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


## 往酒墙第 i 格塞 n 瓶（走正常上墙接口，不直接改字段）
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


# ---------------------------------------------------------------- 配置
func _test_cfg() -> void:
	print("[商人] 配置")
	var mc := TavernManager.merchant_cfg()
	_check("tavern.json 有 merchant 段", not mc.is_empty())
	_check("最多 2 位", int(mc.get("max_guests", 0)) == 2)
	_check("只买 fine 及以上", int(mc.get("min_quality_rank", 0)) == 3)
	_check("整瓶加价 1.35", is_equal_approx(float(mc.get("price_mult", 0.0)), 1.35))
	var f := FileAccess.get_file_as_string("res://data/tavern.json")
	var data: Variant = JSON.parse_string(f)
	_check("数据表版本升到 4（v1.55 议价段）", typeof(data) == TYPE_DICTIONARY and int((data as Dictionary).get("version", 0)) == 4)


# ---------------------------------------------------------------- 资格
func _test_eligibility() -> void:
	print("[商人] 谁够格")
	_open_tavern()
	_stock(0, "wine_red_village", "good", 4)
	_check("good 的酒不会招来商人", TavernManager.merchant_eligible().is_empty())
	_open_tavern()
	_stock(1, "wine_red_village", "fine", 6)
	var el := TavernManager.merchant_eligible()
	_check("fine 的酒够格", el.size() == 1 and int(el[0]) == 1)
	# 只开瓶喝过、瓶都空了 → 不算有货可卖
	var slot: Dictionary = TavernManager.wall_slot(1)
	_check("整瓶数等于瓶数", TavernManager._sealed_bottles(slot) == 6)


# ---------------------------------------------------------------- 同一天必一致
func _test_determinism() -> void:
	print("[商人] 同一晚结果固定")
	_open_tavern()
	_stock(2, "wine_red_village", "fine", 8)
	_stock(3, "wine_white_village", "prime", 8)
	var a := TavernManager.merchant_plan(3, {"weather": 0})
	var b := TavernManager.merchant_plan(3, {"weather": 0})
	_check("同一天两次计划一致", int(a.get("bottles", 0)) == int(b.get("bottles", 0))
		and int(a.get("revenue", 0)) == int(b.get("revenue", 0)))
	var any_merchant := false
	for d in range(0, 40):
		var p := TavernManager.merchant_plan(d, {"weather": 0})
		if int(p.get("count", 0)) > 0:
			any_merchant = true
			break
	_check("40 天里至少有一天来商人", any_merchant)
	# 计划本身不扣酒：只算账，不动酒墙
	_check("预估不动酒墙", TavernManager.slot_qty(TavernManager.wall_slot(2)) == 8)


# ---------------------------------------------------------------- 品质闸门
func _test_quality_gate() -> void:
	print("[商人] 品质闸门")
	_open_tavern()
	_stock(0, "wine_red_village", "common", 6)
	var p0 := TavernManager.merchant_plan(0, {"weather": 0})
	_check("只有 common 的酒没有商人", int(p0.get("count", 0)) == 0)
	_check("只有 common 时 eligible=0", int(p0.get("eligible", -1)) == 0)


# ---------------------------------------------------------------- 雷雨
func _test_storm_block() -> void:
	print("[商人] 雷雨夜不来")
	_open_tavern()
	_stock(1, "wine_red_village", "fine", 9)
	var blocked := false
	for d in range(0, 30):
		var p := TavernManager.merchant_plan(d, {"weather": 3})
		if String(p.get("blocked", "")) == "storm":
			blocked = true
		if int(p.get("bottles", 0)) != 0:
			blocked = false
			break
	_check("weather=3 一律不成交", blocked)


# ---------------------------------------------------------------- 结算真扣瓶
func _test_settle_whole_bottles() -> void:
	print("[商人] 结算整瓶扣货")
	var day := -1
	for d in range(0, 60):
		_open_tavern()
		_stock(0, "wine_red_village", "prime", 10)
		TavernManager._snapshot_day(d)
		var plan := TavernManager.merchant_plan(d, TavernManager._snap_for(d))
		if int(plan.get("count", 0)) > 0:
			day = d
			break
	_check("找到一晚有商人的日子", day >= 0)
	if day < 0:
		return
	TavernManager._snapshot_day(day)
	var before := TavernManager.slot_qty(TavernManager.wall_slot(0))
	var cups_before := 0
	for s in TavernManager.wall:
		cups_before += TavernManager.slot_cups(s)
	var r := TavernManager.settle_day(day)
	_check("结算成功", bool(r.get("ok", false)))
	var got := int(r.get("merchant_bottles", 0))
	_check("商人买走至少 1 瓶", got >= 1, str(r.get("merchant_lines", [])))
	_check("账本记了商人条数", int(r.get("merchant_guests", 0)) == (r.get("merchant_lines", []) as Array).size())
	var after := 0
	for s in TavernManager.wall:
		after += TavernManager.slot_qty(s)
	var cups_after := 0
	for s in TavernManager.wall:
		cups_after += TavernManager.slot_cups(s)
	# 整瓶减少 = 商人买走 + 杯卖开掉的新瓶（bottles_used 两样都算在内）
	_check("酒墙整瓶数按成交减少", after == before - int(r.get("bottles_used", 0)),
		"%d → %d（bottles_used %d，其中商人 %d）" % [before, after, int(r.get("bottles_used", 0)), got])
	_check("收入含商人那一笔", int(r.get("revenue", 0)) >= int(r.get("merchant_revenue", 0)))
	_check("待收货款同步增加", TavernManager.pending_cash == int(r.get("revenue", 0)))
	_check("累计整瓶数记账", TavernManager.total_merchant_bottles == got)
	var lines_m: Array = r.get("merchant_lines", [])
	if not lines_m.is_empty():
		var ml: Dictionary = lines_m[0]
		var unit := int(ml.get("unit_price", 0))
		var base := TavernManager.bottle_price(String(ml.get("item_id", "")), String(ml.get("quality", "")), 0)
		_check("整瓶价 = 瓶价 ×1.35", unit >= int(round(float(base) * 1.34)), "%d vs %d" % [unit, base])
	# 同日再结一次：幂等
	var again := TavernManager.settle_day(day)
	_check("同一天不重复结算", bool(again.get("skipped", false)))
	_check("cups 只会因为杯卖减少，不会因为商人减少", cups_after <= cups_before)


# ---------------------------------------------------------------- 没杯了也能卖瓶
func _test_empty_cups_but_merchant() -> void:
	print("[商人] 开过的瓶不算整瓶货")
	_open_tavern()
	# 一格只有「开过、还剩几杯」的瓶：瓶数 0、open 3
	TavernManager.wall[0] = {"item_id": "wine_red_village", "quality": "perfect", "tier": "market",
		"batches": [], "open": 3}
	var plan := TavernManager.merchant_plan(5, {"weather": 0})
	_check("开过的瓶不算整瓶货，商人不会买它", int(plan.get("count", 0)) == 0)
	var r := TavernManager.settle_day(5)
	_check("只有开过的瓶时没有整瓶成交", int(r.get("merchant_bottles", 0)) == 0)
	_check("那瓶还是照常按杯卖", int(r.get("cups_sold", 0)) >= 1)
	_check("商人没动 open", int(TavernManager.wall_slot(0).get("open", 0)) == 0 or int(TavernManager.wall_slot(0).get("open", 0)) == 3)


# ---------------------------------------------------------------- 存档
func _test_save_roundtrip() -> void:
	print("[商人] 存档")
	_open_tavern()
	_stock(4, "wine_red_village", "fine", 5)
	TavernManager.total_merchant_bottles = 7
	TavernManager.total_merchant_revenue = 1234
	var snap := TavernManager.serialize()
	_check("存档块版本 3", int(snap.get("version", 0)) == 3)
	_check("存档带商人累计", int(snap.get("total_merchant_bottles", 0)) == 7)
	TavernManager.reset_new_game()
	_check("重置清空商人累计", TavernManager.total_merchant_bottles == 0)
	TavernManager.deserialize(snap)
	_check("读档带回整瓶累计", TavernManager.total_merchant_bottles == 7)
	_check("读档带回整瓶收入", TavernManager.total_merchant_revenue == 1234)
	var old := snap.duplicate(true)
	old.erase("total_merchant_bottles")
	old.erase("total_merchant_revenue")
	old["version"] = 2
	TavernManager.deserialize(old)
	_check("旧档（无商人字段）照读且归零", TavernManager.total_merchant_bottles == 0
		and TavernManager.total_merchant_revenue == 0)