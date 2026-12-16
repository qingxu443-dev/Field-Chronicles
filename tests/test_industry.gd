extends Node
## 土地状态三段化 + 产业设施（木材场 / 采石场 / 采铁场）闭环
##
## 覆盖：
## 1) 产权/开发/用途三种状态分开派生，且买地后立刻可经营；
## 2) 剧本地块用途锁定，购买时不能改写；未实现用途不能被选；
## 3) 产业设施的价格递增、落位校验（必须整块落在地里 / 不压建筑 / 不重叠）；
## 4) 日结算产出、满仓暂停不补欠产、领取后清零；
## 5) 存档往返：站点、库存、等级、累计日进度都能回到原位；
## 6) 采铁场已开放：可购买、日结出铁矿石、可领取进背包。

var passed := 0
var failed := 0
var main: Node


func _ready() -> void:
	print("======== 土地状态与产业设施 ========")
	main = load("res://main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame

	_test_status_model()
	_test_use_lock()
	_test_placement_rules()
	_test_price_scale()
	_test_production()
	_test_claim()
	_test_iron_gate()
	_test_serialize()
	_test_land_post()
	_finish()


func _finish() -> void:
	print("======== 土地状态与产业设施通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit()


func _check(name: String, ok: bool, extra: String = "") -> void:
	if ok:
		passed += 1
		print("  [PASS] %s" % name)
	else:
		failed += 1
		print("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	LandService.reset_new_game()
	IndustryManager.reset_new_game()
	# 测试里不看"走了多久才解锁"，直接把区域全部打通，专注土地与产业逻辑
	for rid in ["forest", "riverbank", "hills"]:
		RegionManager.unlock(rid, "test")
	EconomyManager.money = 100000
	EconomyManager.money_changed.emit(EconomyManager.money)


func _free_cell_in(parcel_id: String) -> Vector2i:
	var p := LandService.parcel(parcel_id)
	var r: Rect2i = p.get("rect", Rect2i())
	for y in range(r.position.y, r.end.y - 3):
		for x in range(r.position.x, r.end.x - 3):
			var rect := Rect2i(Vector2i(x, y), Vector2i(4, 4))
			if bool(IndustryManager.check_placement("timber_yard", rect.position).get("ok", false)):
				return rect.position
	return Vector2i(-1, -1)


# ---------------------------------------------------------------- 1 状态模型
func _test_status_model() -> void:
	_fresh()
	_check("老农场开局就是自己的", LandService.ownership_status("parcel_home") == LandService.OWNERSHIP_OWNED)
	_check("老农场买下即可经营", LandService.is_operable("parcel_home"))
	_check("未买的地产权是 available 或 locked",
		[LandService.OWNERSHIP_AVAILABLE, LandService.OWNERSHIP_LOCKED].has(LandService.ownership_status("parcel_south_a")))
	_check("未买的地不能经营", not LandService.is_operable("parcel_south_a"))
	_check("未买的地用途未启动", LandService.use_status("parcel_south_a") == LandService.USE_NOT_STARTED)

	var buy: Dictionary = LandService.buy_parcel("parcel_south_a", "", "")
	_check("买地成功", bool(buy.get("ok", false)), str(buy))
	_check("买地后产权变成 owned", LandService.ownership_status("parcel_south_a") == LandService.OWNERSHIP_OWNED)
	_check("买地后开发状态是 ready", LandService.development_status("parcel_south_a") == LandService.DEV_READY)
	_check("买地后用途激活", LandService.use_status("parcel_south_a") == LandService.USE_ACTIVE)
	_check("买地后可经营", LandService.is_operable("parcel_south_a"))


# ---------------------------------------------------------------- 2 用途锁定
func _test_use_lock() -> void:
	_fresh()
	var r: Dictionary = LandService.buy_parcel("parcel_south_b", "", "fishery")
	_check("剧本地块拒绝购买时改用途", not bool(r.get("ok", false)) and String(r.get("reason", "")) == "use_locked", str(r))
	_check("拒绝后没有扣钱", EconomyManager.money == 100000)

	var r2: Dictionary = LandService.buy_parcel("parcel_east_b", "", "")
	_check("果园地块照常买下", bool(r2.get("ok", false)), str(r2))
	_check("果园用途保持 orchard", String(LandService.parcel("parcel_east_b").get("use", "")) == "orchard")

	var opts: Array = LandService.use_options("parcel_home")
	var has_impl := false
	var has_unimpl := false
	for o in opts:
		if bool((o as Dictionary).get("implemented", false)):
			has_impl = true
		else:
			has_unimpl = true
	_check("用途列表同时给出已实现与未实现", has_impl and has_unimpl)
	_check("未实现用途标了原因", _first_unimpl_reason(opts) != "")


func _first_unimpl_reason(opts: Array) -> String:
	for o in opts:
		if not bool((o as Dictionary).get("implemented", false)):
			return String((o as Dictionary).get("reason", ""))
	return ""


# ---------------------------------------------------------------- 3 落位
func _test_placement_rules() -> void:
	_fresh()
	var outside := Rect2i(Vector2i(2, 2), Vector2i(4, 4))
	_check("没地的位置放不下", not bool(LandService.can_place_industry(outside).get("ok", false)))

	var p := LandService.parcel("parcel_south_a")
	var rect: Rect2i = p.get("rect", Rect2i())
	_check("未买地块放不下", not bool(LandService.can_place_industry(Rect2i(rect.position + Vector2i(1, 1), Vector2i(4, 4))).get("ok", false)))

	LandService.buy_parcel("parcel_south_a", "", "")
	_check("买下后可放产业设施", bool(LandService.can_place_industry(Rect2i(rect.position + Vector2i(1, 1), Vector2i(4, 4))).get("ok", false)))

	var straddle := Rect2i(rect.end - Vector2i(2, 2), Vector2i(4, 4))
	var r := LandService.can_place_industry(straddle)
	_check("压地界被拒", not bool(r.get("ok", false)), str(r))

	# 压建筑必须拒绝：先在空地上放一栋 4×3 的仓库，再拿同一块 4×4 去问
	var cell := _free_cell_in("parcel_home")
	BuildingManager.force_place_facility("storage", cell, 0)
	var chk := IndustryManager.check_placement("timber_yard", cell)
	_check("压建筑被拒", not bool(chk.get("ok", false)) and String(chk.get("reason", "")) == "blocked", str(chk))
	for inst in BuildingManager.instances.duplicate():
		if String(inst.definition_id) == "storage":
			BuildingManager.remove_facility(String(inst.instance_id))


# ---------------------------------------------------------------- 4 价格
func _test_price_scale() -> void:
	_fresh()
	var p1 := IndustryManager.price_for("timber_yard")
	var p2 := int(ceil((1800.0 * 1.5) / 50.0) * 50.0)
	_check("木材场首座 1800", p1 == 1800, str(p1))
	_check("三座独立计数互不影响", IndustryManager.count_of_def("quarry") == 0)

	var cell := _free_cell_in("parcel_home")
	_check("老农场里有能放 4×4 的空地", cell != Vector2i(-1, -1), str(cell))
	var b1: Dictionary = IndustryManager.buy_site("timber_yard", cell)
	_check("第一座木材场建成", bool(b1.get("ok", false)), str(b1))
	_check("买完价格涨到 2700", IndustryManager.price_for("timber_yard") == p2, str(IndustryManager.price_for("timber_yard")))
	_check("采石场价格不受影响", IndustryManager.price_for("quarry") == 1500, str(IndustryManager.price_for("quarry")))


# ---------------------------------------------------------------- 5 生产
func _test_production() -> void:
	_fresh()
	EconomyManager.money = 100000
	var cell := _free_cell_in("parcel_home")
	var b: Dictionary = IndustryManager.buy_site("quarry", cell)
	_check("采石场建成", bool(b.get("ok", false)), str(b))
	var key := String((b.get("site", {}) as Dictionary).get("key", ""))
	_check("站点键可查", not IndustryManager.site(key).is_empty())

	var day := TimeManager.day_index
	IndustryManager.settle_day(day)
	_check("当天结算就有第一天产出", absf(IndustryManager.stored_of(key) - 1.0) < 0.01, str(IndustryManager.stored_of(key)))
	IndustryManager.settle_day(day)
	_check("同一天重复结算不叠加", absf(IndustryManager.stored_of(key) - 1.0) < 0.01, str(IndustryManager.stored_of(key)))
	IndustryManager.settle_day(day + 1)
	_check("次日再产 1", absf(IndustryManager.stored_of(key) - 2.0) < 0.01, str(IndustryManager.stored_of(key)))

	# 囤满即停
	IndustryManager.settle_day(day + 2)
	IndustryManager.settle_day(day + 3)
	var cap := IndustryManager.storage_cap_of(IndustryManager.site(key))
	var days := 40
	for i in range(days):
		IndustryManager.settle_day(day + 10 + i)
	_check("不会超过库存上限", IndustryManager.stored_of(key) <= float(cap) + 0.001, str(IndustryManager.stored_of(key)))
	_check("囤满后停在 cap 附近", absf(IndustryManager.stored_of(key) - float(cap)) < 1.0, str(IndustryManager.stored_of(key)))


# ---------------------------------------------------------------- 6 领取
func _test_claim() -> void:
	_fresh()
	var cell := _free_cell_in("parcel_home")
	var b: Dictionary = IndustryManager.buy_site("quarry", cell)
	var key := String((b.get("site", {}) as Dictionary).get("key", ""))
	for i in range(5):
		IndustryManager.settle_day(TimeManager.day_index + 1 + i)
	var before := InventoryManager.count_in("bag", "stone")
	var r := IndustryManager.claim(key)
	_check("领取成功", bool(r.get("ok", false)), str(r))
	_check("石料进背包", InventoryManager.count_in("bag", "stone") == before + int(r.get("amount", 0)))
	_check("领取后现场清零", int(floor(IndustryManager.stored_of(key))) == 0, str(IndustryManager.stored_of(key)))
	var r2 := IndustryManager.claim(key)
	_check("空场地领不到东西", not bool(r2.get("ok", false)))


# ---------------------------------------------------------------- 7 采铁场开放
func _test_iron_gate() -> void:
	_fresh()
	var cell := _free_cell_in("parcel_home")
	_check("采铁场已开放", IndustryManager.is_enabled("iron_mine"))
	_check("开放后不再有 disabled_reason", String(IndustryManager.def_of("iron_mine").get("disabled_reason", "")) == "")
	var r: Dictionary = IndustryManager.buy_site("iron_mine", cell)
	_check("采铁场可以购买", bool(r.get("ok", false)), str(r))
	_check("扣掉首座 2400 金", EconomyManager.money == 100000 - 2400, str(EconomyManager.money))
	var key := String((r.get("site", {}) as Dictionary).get("key", ""))
	IndustryManager.settle_day(TimeManager.day_index)
	_check("采铁场日结出铁矿石 0.5", absf(IndustryManager.stored_of(key) - 0.5) < 0.01, str(IndustryManager.stored_of(key)))
	IndustryManager.settle_day(TimeManager.day_index + 1)
	var got: Dictionary = IndustryManager.claim(key)
	_check("两天攒 1 块矿石能领走", bool(got.get("ok", false)) and int(got.get("amount", 0)) == 1, str(got))
	_check("矿石进背包", InventoryManager.count_in("bag", "iron_ore") == 1, str(InventoryManager.count_in("bag", "iron_ore")))


# ---------------------------------------------------------------- 9 地界桩
func _test_land_post() -> void:
	_fresh()
	_check("建筑表里有地界桩", BuildingManager.has_def("land_post"))
	_check("地界桩的交互是打开土地面板",
		String(BuildingManager.defs["land_post"].get("interact", "")) == "open_land")
	var before := _count_posts()
	LandService.buy_parcel("parcel_east_a", "", "")
	_check("买地后立起地界桩", _count_posts() == before + 1, "%d -> %d" % [before, _count_posts()])
	# 老档补桩：存档里没有桩，读档后应补上
	var snap: Dictionary = LandService.serialize()
	BuildingManager.clear_all()
	_check("清空后没有桩", _count_posts() == 0, str(_count_posts()))
	LandService.deserialize(snap)
	LandService.ensure_land_posts()
	_check("读档后补回桩子", _count_posts() >= 2, str(_count_posts()))


func _count_posts() -> int:
	var n := 0
	for inst in BuildingManager.instances:
		if String(inst.definition_id) == "land_post":
			n += 1
	return n


# ---------------------------------------------------------------- 8 存档
func _test_serialize() -> void:
	_fresh()
	var cell := _free_cell_in("parcel_home")
	var b: Dictionary = IndustryManager.buy_site("timber_yard", cell)
	var key := String((b.get("site", {}) as Dictionary).get("key", ""))
	IndustryManager.settle_day(TimeManager.day_index + 1)
	IndustryManager.upgrade_site(key)
	var lv_before := int(IndustryManager.site(key).get("level", 1))
	var store_before := IndustryManager.stored_of(key)

	var snap: Dictionary = IndustryManager.serialize()
	var land_snap: Dictionary = LandService.serialize()
	IndustryManager.reset_new_game()
	LandService.reset_new_game()
	IndustryManager.deserialize(snap)
	LandService.deserialize(land_snap)

	var s := IndustryManager.site(key)
	_check("站点回来了", not s.is_empty())
	_check("等级保留", int(s.get("level", 0)) == lv_before, str(s.get("level")))
	_check("库存保留", absf(float(s.get("stored", 0.0)) - store_before) < 0.01, str(s.get("stored")))

	# 老档兼容：没有新字段的 parcel 存档也要能读，且已拥有的地按旧语义推导成可经营
	var legacy := {"version": 1, "parcels": {"parcel_south_a": {"owned": true, "use": "crop_field"}},
		"estates": {}, "transactions": []}
	LandService.deserialize(legacy)
	_check("老档地块读得进来", bool(LandService.parcel("parcel_south_a").get("owned", false)))
	_check("老档地块自动补成 ready", LandService.development_status("parcel_south_a") == LandService.DEV_READY)
	_check("老档地块可经营", LandService.is_operable("parcel_south_a"))
