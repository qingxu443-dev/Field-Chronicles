extends Node
## v1.35.0 炉边小馆（Hearth & Ladle）自动化验收：
## 购房扣款/重复购买拒绝 → 村镇建筑与室内结构 → 六格 12 份上架/品质保鲜/三档改价 →
## 定价公式与取出（含过期确认、背包满拒绝） → 客流模型（声望/集市/节庆/天气/多样性/重复衰减）→
## 日切自动结算/幂等/过期损耗/未售留架 → 收银台领取/二次领取无效/账本 → 存档往返与脏数据清洗。
## 运行：godot --headless --path <project> res://tests/test_town_shop.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 炉边小馆测试（v1.35.0）========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	TownShopManager.ensure_loaded()
	_test_data_and_assets()
	_test_building_and_interior()
	_test_purchase()
	_test_place_rules()
	_test_pricing_tiers()
	_test_freshness_and_remove()
	_test_traffic_model()
	_test_settlement()
	_test_loss_and_idempotent()
	_test_collect_and_ledger()
	_test_save_roundtrip_and_cleaning()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 炉边小馆通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])
	print(lines[lines.size() - 1])


func _fresh() -> void:
	SaveManager.start_new_game()
	TownShopManager.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	EconomyManager.reset()
	EconomyManager.money = 100000
	# 声望是账号级的，存在用户目录里；测试必须清零，否则别的套件写过的经验值会把客流基准顶高
	PlayerProfileStore.reset_profile()
	ReputationManager.reset_for_new_game()
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	_at_day(0, 9, 0)
	TownShopManager._day_snapshots.clear()
	TownShopManager._snapshot_day(0)


func _at_day(day_index: int, hour: int = 9, minute: int = 0) -> void:
	TimeManager.year = 1
	TimeManager.season = int(day_index / 14) % 4
	TimeManager.day_index = day_index
	TimeManager.day = day_index % 14 + 1
	TimeManager.world_minutes_total = day_index * 1440 + hour * 60 + minute
	TimeManager.total_minutes = hour * 60 + minute


func _give_batch(item_id: String, n: int, quality: String = "common", created: int = -1, keeping: float = 1.0) -> String:
	var c := created
	if c < 0:
		c = int(TimeManager.world_minutes_total)
	InventoryManager.add_batch_to("bag", item_id, n, c, "test_kitchen", quality, false, keeping, {})
	for raw in InventoryManager.batches_in("bag", item_id):
		var s: Dictionary = raw
		if int(s.get("count", 0)) >= n and int(s.get("created", 0)) == c and String(s.get("quality", "")) == quality:
			return String(s.get("batch_id", ""))
	return ""


func _test_data_and_assets() -> void:
	_fresh()
	_check("配置表：价格 28000", TownShopManager.shop_price() == 28000)
	_check("配置表：6 格 × 12 份", TownShopManager.slots_count() == 6 and TownShopManager.stack_limit() == 12)
	_check("配置表：三档定价倍率 0.90/1.00/1.15 与客流 1.20/1.00/0.80",
		absf(float(TownShopManager.tier_def("budget").price_mult) - 0.90) < 0.0001
		and absf(float(TownShopManager.tier_def("market").price_mult) - 1.00) < 0.0001
		and absf(float(TownShopManager.tier_def("premium").price_mult) - 1.15) < 0.0001
		and absf(float(TownShopManager.tier_def("budget").traffic_mult) - 1.20) < 0.0001
		and absf(float(TownShopManager.tier_def("premium").traffic_mult) - 0.80) < 0.0001)
	for path in ["res://art/building_town_shop_for_sale.png", "res://art/building_town_shop_open.png"]:
		_check("贴图存在：%s" % path.get_file(), ResourceLoader.exists(path))
	_check("只收成品食物：food_lettuce_salad 允许", TownShopManager.item_allowed("food_lettuce_salad"))
	_check("只收成品食物：生食材拒绝", not TownShopManager.item_allowed("crop_tomato"))
	_check("只收成品食物：材料拒绝", not TownShopManager.item_allowed("flour"))
	_check("菜品品类：沙拉=小食", TownShopManager.dish_category("food_lettuce_salad") == "小食")
	_check("菜品品类：番茄浓汤=汤羹", TownShopManager.dish_category("food_tomato_soup") == "汤羹")
	_check("菜品品类：苹果汁=饮品", TownShopManager.dish_category("food_apple_juice") == "饮品")
	_check("菜品品类：苹果派=甜点", TownShopManager.dish_category("food_apple_pie") == "甜点")
	_check("菜品品类：奶酪面包=主食", TownShopManager.dish_category("food_cheese_bread") == "主食")


func _test_building_and_interior() -> void:
	_fresh()
	# 村镇建筑表
	var tw_script = load("res://scripts/world/town_world.gd")
	var found := {}
	for raw in tw_script.BUILDINGS:
		var b: Dictionary = raw
		if String(b.get("id", "")) == "hearth_and_ladle":
			found = b
	_check("村镇建筑表含 hearth_and_ladle", not found.is_empty())
	_check("小馆 5×4 格、门在 [35,35]、交互 town_shop_door", found.get("size", []) == [5, 4] and found.get("door", []) == [35, 35] and String(found.get("interact", "")) == "town_shop_door")
	# 与其他建筑/边界不重叠
	var overlap := false
	var rect := Rect2i(int(found.cell[0]), int(found.cell[1]), 5, 4)
	for raw in tw_script.BUILDINGS:
		var b: Dictionary = raw
		if String(b.get("id", "")) == "hearth_and_ladle":
			continue
		var c: Array = b["cell"]
		var s: Array = b["size"]
		var r2 := Rect2i(int(c[0]), int(c[1]), int(s[0]), int(s[1]))
		if rect.intersects(r2):
			overlap = true
	_check("小馆占地不与现有建筑重叠", not overlap)
	_check("小馆门前炉边巷 [35,36] 是路", bool(tw_script.new().call("is_road", Vector2i(35, 36))))
	_check("炉边巷与工匠街相连 [11,36]", bool(tw_script.new().call("in_hearth_lane", Vector2i(11, 36))) and bool(tw_script.new().call("in_artisan_lane", Vector2i(11, 36))))
	_check("小馆门口 [35,35] 可走", bool(tw_script.new().call("is_walkable", Vector2i(35, 35))))
	# 室内结构与交互
	var layout := InteriorEnvironment.layout_room("town_shop")
	_check("interiors.json 存在 town_shop 房间", not layout.is_empty())
	var lsz: Array = layout.get("size", [])
	var ldoor: Array = layout.get("door", [])
	_check("town_shop 尺寸 20×11、门 [9,10]", lsz.size() == 2 and int(lsz[0]) == 20 and int(lsz[1]) == 11 and ldoor.size() == 2 and int(ldoor[0]) == 9 and int(ldoor[1]) == 10)
	var chk := InteractionRouter.check_room("town_shop")
	_check("town_shop 结构体检通过（门/家具/出口）", bool(chk.get("ok", false)), str(chk.get("problems", [])))
	_check("交互路由 ROOM_IDS 登记 town_shop", InteractionRouter.ROOM_IDS.has("town_shop"))
	_check("交互路由注册 town_shop_display", InteractionRouter.has("town_shop_display"))
	_check("交互路由注册 town_shop_register", InteractionRouter.has("town_shop_register"))
	_check("town_shop 在 SAVE_FIELDS 白名单", InteractionRouter.SAVE_FIELDS.has("town_shop"))
	# 未购买时校验失败
	var v1 := InteractionRouter.validate("town_shop_display", {"room": "town_shop"})
	_check("未买下小馆时陈列台校验失败", not bool(v1.ok))
	TownShopManager.owned = true
	var v2 := InteractionRouter.validate("town_shop_display", {"room": "town_shop"})
	var v3 := InteractionRouter.validate("town_shop_register", {"room": "town_shop"})
	_check("买下后陈列台与收银台校验通过", bool(v2.ok) and bool(v3.ok))
	var wrong_room := InteractionRouter.validate("town_shop_register", {"room": "house"})
	_check("其他房间校验拒绝", not bool(wrong_room.ok))
	# 室内实际构建（图集/道具/可交互点）
	var iw = load("res://scripts/world/interior_world.gd").new()
	add_child(iw)
	var built: bool = iw.build("town_shop")
	_check("InteriorWorld.build('town_shop') 成功", built)
	var acts: Array = []
	for it in iw._interactables:
		acts.append(String((it as Dictionary).get("action_id", "")))
	_check("室内带 town_shop_display 交互点", acts.has("town_shop_display"))
	_check("室内带 town_shop_register 交互点", acts.has("town_shop_register"))
	iw.queue_free()


func _test_purchase() -> void:
	_fresh()
	EconomyManager.money = 1000
	var r0 := TownShopManager.buy_shop()
	_check("金币不足时拒绝购房", not bool(r0.ok) and not TownShopManager.is_owned())
	_check("购房失败不扣钱", int(EconomyManager.money) == 1000)
	EconomyManager.money = 30000
	var r1 := TownShopManager.buy_shop()
	_check("28000 金买下小馆成功", bool(r1.ok) and TownShopManager.is_owned())
	_check("购房后余额 2000 金", int(EconomyManager.money) == 2000)
	var r2 := TownShopManager.buy_shop()
	_check("二次购买被拒绝且不重复扣款", not bool(r2.ok) and String(r2.get("reason", "")) == "already_owned" and int(EconomyManager.money) == 2000)


func _test_place_rules() -> void:
	_fresh()
	TownShopManager.owned = true
	var created := int(TimeManager.world_minutes_total)
	var b1 := _give_batch("food_lettuce_salad", 15, "fine", created)
	var p0 := TownShopManager.place_from_bag("food_lettuce_salad", "fine", b1, "market", -1, 0)
	_check("空杯上架：单格封顶 12 份（15 份只上 12，剩 3 在背包）", bool(p0.ok) and int(p0.get("placed", 0)) == 12 and TownShopManager.tray_qty(TownShopManager.trays[0]) == 12 and InventoryManager.get_count("food_lettuce_salad") == 3)
	var same_item := TownShopManager.place_from_bag("food_lettuce_salad", "fine", b1, "budget", 3, 1)
	_check("同菜品同品质可放第二格（且第一格满后落到新格）", bool(same_item.ok) and int(same_item.slot) == 1 and TownShopManager.tray_qty(TownShopManager.trays[1]) == 3)
	var bad_type := TownShopManager.place_from_bag("crop_tomato", "", "", "market", 1, 2)
	_check("生食材上架被拒", not bool(bad_type.ok) and String(bad_type.get("reason", "")) == "not_food")
	var b2 := _give_batch("food_lettuce_salad", 1, "prime", created)
	var mismatch := TownShopManager.place_from_bag("food_lettuce_salad", "prime", b2, "market", 1, 0)
	_check("已占格不能混放不同品质", not bool(mismatch.ok) and String(mismatch.get("reason", "")) == "slot_mismatch")
	var no_slot := TownShopManager.place_from_bag("food_lettuce_salad", "prime", b2, "market", 1, 9)
	_check("非法格号上架被拒", not bool(no_slot.ok) and String(no_slot.get("reason", "")) == "bad_slot" if no_slot.has("reason") else not bool(no_slot.ok))
	# 填满剩余 4 格后再上架应无空格
	for i in range(2, 6):
		var bi := _give_batch("food_tomato_soup", i + 1, "common", created)
		TownShopManager.place_from_bag("food_tomato_soup", "common", bi, "market", -1, i)
	var extra := _give_batch("food_apple_pie", 2, "common", created)
	var full := TownShopManager.place_from_bag("food_apple_pie", "common", extra, "market", -1, -1)
	_check("六格全满后继续上架被拒（no_space）", not bool(full.ok) and String(full.get("reason", "")) == "no_space")
	var total_cap := 0
	for t in TownShopManager.trays:
		total_cap += TownShopManager.tray_qty(t as Dictionary)
	_check("橱窗容量上限 72 份且不超单格 12", total_cap <= 72 and TownShopManager.tray_qty(TownShopManager.trays[0]) == 12)


func _test_pricing_tiers() -> void:
	_fresh()
	TownShopManager.owned = true
	var created := int(TimeManager.world_minutes_total)
	var b := _give_batch("food_cheese_bread", 4, "perfect", created)
	TownShopManager.place_from_bag("food_cheese_bread", "perfect", b, "market", 4, 0)
	# 62 × 1.50 = 93；实惠 ×0.90 = 83.7 → 84；精品 ×1.15 = 106.95 → 107
	_check("市价单价 = 原价62 × 完美1.50 = 93", TownShopManager.unit_price("food_cheese_bread", "perfect", "market") == 93)
	_check("实惠单价 = 93 × 0.90 四舍五入 84", TownShopManager.unit_price("food_cheese_bread", "perfect", "budget") == 84)
	_check("精品单价 = 93 × 1.15 四舍五入 107", TownShopManager.unit_price("food_cheese_bread", "perfect", "premium") == 107)
	var ct := TownShopManager.change_tier(0, "premium")
	_check("改档成功并更新展示单价", bool(ct.ok) and TownShopManager.tray_view(0).tier == "premium" and int(TownShopManager.tray_view(0).unit_price) == 107)
	var ce := TownShopManager.change_tier(3, "budget")
	_check("空格改档被拒", not bool(ce.ok))
	var cb := TownShopManager.change_tier(0, "not_a_tier")
	_check("未知档位回退到市价", bool(cb.ok) and String(TownShopManager.trays[0].tier) == "market")
	_check("普通品质不凭空溢价", TownShopManager.unit_price("food_lettuce_salad", "common", "market") == 16)


func _test_freshness_and_remove() -> void:
	_fresh()
	TownShopManager.owned = true
	# 正常取出整格回背包并保留品质/批次
	var created := int(TimeManager.world_minutes_total)
	var b := _give_batch("food_tomato_soup", 5, "fine", created)
	TownShopManager.place_from_bag("food_tomato_soup", "fine", b, "market", 5, 0)
	_check("上架后背包扣 5 份", InventoryManager.get_count("food_tomato_soup") == 0)
	var rm := TownShopManager.remove_tray(0)
	_check("正常取出整格成功并回到背包", bool(rm.ok) and int(rm.get("returned", 0)) == 5 and InventoryManager.get_count("food_tomato_soup") == 5 and TownShopManager.tray_qty(TownShopManager.trays[0]) == 0)
	var back_slices := InventoryManager.batches_in("bag", "food_tomato_soup")
	_check("取回保留精致品质批次", back_slices.size() == 1 and String((back_slices[0] as Dictionary).quality) == "fine")
	# 过期菜：上架后推进时间至变质，取出先要求确认，确认后丢弃不入背包
	TownShopManager.place_from_bag("food_tomato_soup", "fine", _find_bag_bid("food_tomato_soup"), "market", 2, 0)
	TimeManager.world_minutes_total = created + int(InventoryManager.batch_shelf_minutes("food_tomato_soup", {"keeping": 1.0, "quality": "fine"})) + 10
	var r_exp := TownShopManager.remove_tray(0)
	_check("取变质菜先返回 expired_confirm 不动库存", not bool(r_exp.ok) and String(r_exp.get("reason", "")) == "expired_confirm" and TownShopManager.tray_qty(TownShopManager.trays[0]) == 2)
	var r_disc := TownShopManager.remove_tray(0, true)
	_check("确认取出后过期菜丢弃且不塞回背包", bool(r_disc.ok) and int(r_disc.get("discarded", 0)) == 2 and int(r_disc.get("returned", 0)) == 0 and InventoryManager.get_count("food_tomato_soup") == 3 and TownShopManager.tray_qty(TownShopManager.trays[0]) == 0)
	# 背包已满：取出整次拒绝且橱窗不动
	_fresh()
	TownShopManager.owned = true
	created = int(TimeManager.world_minutes_total)
	var bb := _give_batch("food_cheese_bread", 3, "common", created)
	TownShopManager.place_from_bag("food_cheese_bread", "common", bb, "market", 3, 0)
	var bag = InventoryManager.get_container("bag")
	# 用不同食物塞满所有背包格
	var fillers := ["crop_tomato", "crop_carrot", "crop_potato", "crop_wheat", "crop_corn", "crop_pumpkin", "seed_wheat", "seed_carrot", "seed_lettuce", "honey", "flour", "egg"]
	var guard := 0
	while bag.used_slot_units() < int(bag.slots) and guard < 200:
		var f := String(fillers[guard % fillers.size()])
		InventoryManager.add_item(f, 1)
		guard += 1
		if guard > 40:
			break
	# 若还有空格，用更多种类填
	var n := 0
	while bag.used_slot_units() < int(bag.slots) and n < 80:
		InventoryManager.add_item("crop_strawberry" if n % 2 == 0 else "crop_beet", 1)
		n += 1
	if bag.used_slot_units() < int(bag.slots):
		# 直接删掉全部其他格并在唯一格塞到上限确保无法容纳 new stack
		InventoryManager.deserialize({"bag": {}, "warehouse": {}})
		InventoryManager.deserialize_containers({})
		InventoryManager.add_item("crop_tomato", 999)
		# 上架批次在旧背包里已丢；重新走一遍：先清空小馆托盘再塞背包剩一格场景
		TownShopManager.trays[0] = TownShopManager._new_tray()
		var bb2 := _give_batch("food_cheese_bread", 3, "common", created)
		TownShopManager.place_from_bag("food_cheese_bread", "common", bb2, "market", 3, 0)
		bag = InventoryManager.get_container("bag")
		bag.slots = bag.used_slot_units()
	var full_rm := TownShopManager.remove_tray(0)
	_check("背包满时取出整次拒绝（bag_full）", not bool(full_rm.ok) and String(full_rm.get("reason", "")) == "bag_full", str(full_rm))
	_check("取出失败橱窗库存原样不动", TownShopManager.tray_qty(TownShopManager.trays[0]) == 3 and InventoryManager.get_count("food_cheese_bread") == 0)


func _find_bag_bid(item_id: String) -> String:
	for raw in InventoryManager.batches_in("bag", item_id):
		return String((raw as Dictionary).get("batch_id", ""))
	return ""


func _stock_for_traffic() -> void:
	TownShopManager.trays[0] = TownShopManager._new_tray("market")
	var created := int(TimeManager.world_minutes_total)
	_give_batch("food_lettuce_salad", 12, "common", created)
	TownShopManager.place_from_bag("food_lettuce_salad", "common", _find_bag_bid("food_lettuce_salad"), "market", 12, 0)


func _test_traffic_model() -> void:
	_fresh()
	TownShopManager.owned = true
	_at_day(0, 9, 0)
	_stock_for_traffic()
	var sunny := {"weather": 0, "fair": false, "festival_id": "", "festival_name": ""}
	var t0 := TownShopManager.preview_traffic(sunny)
	_check("晴天平日基础客流 = 6 + floor(声望/2)", int(t0.guests) == 6 + int(floor(float(ReputationManager.current_level()) / 2.0)), str(t0))
	var fair := TownShopManager.preview_traffic({"weather": 0, "fair": true, "festival_id": "", "festival_name": ""})
	_check("集市日 +2 客流", int(fair.guests) == int(t0.guests) + 2)
	var rain := TownShopManager.preview_traffic({"weather": 2, "fair": false, "festival_id": "", "festival_name": ""})
	_check("小雨 -1 客流", int(rain.guests) == int(t0.guests) - 1)
	var storm := TownShopManager.preview_traffic({"weather": 3, "fair": false, "festival_id": "", "festival_name": ""})
	_check("暴雨 -2 客流", int(storm.guests) == int(t0.guests) - 2)
	var fest := TownShopManager.preview_traffic({"weather": 0, "fair": false, "festival_id": "harvest_festival", "festival_name": "秋收节"})
	_check("节庆日 +4 客流", int(fest.guests) == int(t0.guests) + 4)
	# 最低 3 人：假设低到负数时被底线托住
	var floored := TownShopManager.preview_traffic({"weather": 3, "fair": false, "festival_id": "", "festival_name": "", "base_floor_test": true})
	_check("恶劣天气仍有最低客流且不低于 3", int(floored.guests) >= 3)
	# 三档客流倍率：实惠格单格 12 份 => 6*1.2 = 7.2 取整 7；精品 => 6*0.8=4.8→5
	TownShopManager.change_tier(0, "budget")
	var tb := TownShopManager.preview_traffic(sunny)
	_check("实惠档客流 ×1.20（单格全实惠）", int(tb.guests) == int(round(int(t0.guests) * 1.20)), "%s vs %s" % [str(tb.guests), str(t0.guests)])
	TownShopManager.change_tier(0, "premium")
	var tp := TownShopManager.preview_traffic(sunny)
	_check("精品档客流 ×0.80（单格全精品）", int(tp.guests) == int(round(int(t0.guests) * 0.80)), "%s" % str(tp.guests))
	# 混合档位加权平均：2 格各 6 份，1 实惠 1.2、1 精品 0.8 => 1.0
	TownShopManager.trays[0] = TownShopManager._new_tray("budget")
	var created := int(TimeManager.world_minutes_total)
	_give_batch("food_lettuce_salad", 6, "common", created)
	TownShopManager.place_from_bag("food_lettuce_salad", "common", _find_bag_bid("food_lettuce_salad"), "budget", 6, 0)
	TownShopManager.trays[1] = TownShopManager._new_tray("premium")
	_give_batch("food_tomato_soup", 6, "common", created)
	TownShopManager.place_from_bag("food_tomato_soup", "common", _find_bag_bid("food_tomato_soup"), "premium", 6, 1)
	var mix := TownShopManager.preview_traffic(sunny)
	# 6 人基础 *1.0 加权 * (1 + 0.08 两类) = 6.48 -> 6；若只按单档会偏差
	_check("混合档位客流按份数加权平均", absf(float(mix.tier_mult) - 1.0) < 0.0001 and int(mix.diversity_count) == 2 and absf(float(mix.diversity_bonus) - 0.08) < 0.0001, str(mix))
	# 多样性：4 类 = +24%，封顶 32%
	TownShopManager.trays[2] = TownShopManager._new_tray("market")
	_give_batch("food_apple_juice", 6, "common", created)
	TownShopManager.place_from_bag("food_apple_juice", "common", _find_bag_bid("food_apple_juice"), "market", 6, 2)
	TownShopManager.trays[3] = TownShopManager._new_tray("market")
	_give_batch("food_apple_pie", 6, "common", created)
	TownShopManager.place_from_bag("food_apple_pie", "common", _find_bag_bid("food_apple_pie"), "market", 6, 3)
	var mix4 := TownShopManager.preview_traffic(sunny)
	_check("四品类多样性 +24%（三类以上）", int(mix4.diversity_count) == 4 and absf(float(mix4.diversity_bonus) - 0.24) < 0.0001, str(mix4))
	# 同菜品重复衰减：同 item 第二格权重 ×0.75，会拿到更少客人；构造更直观比较
	TownShopManager.trays[1] = TownShopManager._new_tray("market")
	TownShopManager.trays[2] = TownShopManager._new_tray()
	TownShopManager.trays[3] = TownShopManager._new_tray()
	# 第0格沙拉 12 份， 第1格同菜品同品质 12 份 => 两格权重 1 : 0.75；共 6 人 -> floor(3.42)=3 和 floor(2.57)=2，余 1 给第一格 => 4:2
	_give_batch("food_lettuce_salad", 12, "common", created)
	TownShopManager.place_from_bag("food_lettuce_salad", "common", _find_bag_bid("food_lettuce_salad"), "market", 12, 1)
	# 直接调用结算验证分配（两个同菜格，其余空）
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	_give_batch("food_lettuce_salad", 12, "common", created)
	TownShopManager.trays[1] = TownShopManager._new_tray("market")
	TownShopManager.place_from_bag("food_lettuce_salad", "common", _find_bag_bid("food_lettuce_salad"), "market", 12, 1)
	TownShopManager.trays[0] = TownShopManager._new_tray("budget")
	_give_batch("food_lettuce_salad", 12, "common", created)
	TownShopManager.place_from_bag("food_lettuce_salad", "common", _find_bag_bid("food_lettuce_salad"), "budget", 12, 0)
	TownShopManager._day_snapshots[0] = {"day": 0, "weather": 0, "weather_name": "晴", "fair": false, "festival_id": "", "festival_name": "", "events": [], "date_text": "第1年 春季 第1天"}
	TimeManager.world_minutes_total = created + 60
	var st := TownShopManager.settle_day(0)
	var l0: Dictionary = st.lines[0]
	var l1: Dictionary = st.lines[1]
	# 第一格 budget 客流 6×1.2=7.2→7；权重 1.0 : 0.75 => 精确 4.0 与 3.0；应卖出 4:3
	_check("同菜品第二格起吸引力 ×0.75（7 客人分得 4:3，向第一格倾斜）", int(st.guests) == 7 and int(l0.sold) == 4 and int(l1.sold) == 3 and int(st.sold) == 7, str(st))


func _test_settlement() -> void:
	_fresh()
	TownShopManager.owned = true
	_at_day(0, 21, 0)
	var created := int(TimeManager.world_minutes_total)
	var b1 := _give_batch("food_cheese_bread", 10, "common", created)
	TownShopManager.place_from_bag("food_cheese_bread", "common", b1, "market", 10, 0)
	var b2 := _give_batch("food_tomato_soup", 4, "good", created)
	TownShopManager.place_from_bag("food_tomato_soup", "good", b2, "market", 4, 1)
	# 模拟日切清晨：刚结束营业日 0，世界时间到次日 00:00（1440）
	_at_day(1, 0, 0)
	TownShopManager._day_snapshots[0] = {"day": 0, "weather": 0, "weather_name": "晴", "fair": false, "festival_id": "", "festival_name": "", "events": [], "date_text": "第1年 春季 第1天"}
	TownShopManager._day_snapshots[1] = {"day": 1, "weather": 0, "weather_name": "晴", "fair": false, "festival_id": "", "festival_name": "", "events": [], "date_text": "第1年 春季 第2天"}
	var lvl := int(ReputationManager.current_level())
	var base := int(6 + int(floor(float(lvl) / 2.0)))
	# 2 类菜品：主食 + 汤羹 -> 多样性 +8%；全 market -> tier 1.0；客流 = round(base * 1.08)
	var exp_guests := maxi(1, int(round(float(base) * 1.08)))
	var st := TownShopManager.settle_day(0)
	_check("日切结算成功并归属营业日 0", bool(st.get("ok", false)) and int(st.get("day", -1)) == 0)
	_check("客流按基础 + 两类多样性 8% 计算", int(st.get("guests", 0)) == exp_guests, "%s vs %s" % [str(st.get("guests", 0)), str(exp_guests)])
	_check("每位客人买 1 份，共售出 min(客流, 库存) 份", int(st.get("sold", 0)) == mini(exp_guests, 14) and int(st.get("guests", 0)) == exp_guests)
	var exp_rev := 0
	for raw in st.get("lines", []):
		var l: Dictionary = raw
		exp_rev += int(l.unit_price) * int(l.sold)
	_check("收入 = 各菜售出份数 × 该格档位单价", int(st.get("revenue", 0)) == exp_rev and exp_rev > 0)
	_check("营业额先记入收银台待领，不直接进钱袋", TownShopManager.pending_cash == exp_rev and int(EconomyManager.money) == 100000)
	# 未卖完留架继续保鲜
	var left_total := TownShopManager.total_inventory()
	_check("未卖完的菜留在橱窗继续保鲜", left_total == 14 - int(st.get("sold", 0)) and left_total > 0)
	_check("累计销量与累计营业额入账", TownShopManager.total_sold == int(st.get("sold", 0)) and TownShopManager.total_revenue == exp_rev)


func _test_loss_and_idempotent() -> void:
	_fresh()
	TownShopManager.owned = true
	_at_day(0, 6, 0)
	var created := int(TimeManager.world_minutes_total)
	var b := _give_batch("food_lettuce_salad", 5, "common", created)  # 12h 保质
	TownShopManager.place_from_bag("food_lettuce_salad", "common", b, "market", 5, 0)
	# 次日 00:00：age=18h > 12h => 全部过期
	_at_day(1, 0, 0)
	TownShopManager._day_snapshots[0] = {"day": 0, "weather": 0, "weather_name": "晴", "fair": false, "festival_id": "", "festival_name": "", "events": [], "date_text": "第1年 春季 第1天"}
	var st := TownShopManager.settle_day(0)
	_check("过期菜结算时自动下架记损耗", int(st.get("loss", st.get("lost", 0))) == 5 or int(st.get("lost", 0)) == 5)
	_check("过期损耗不产生收入", int(st.get("sold", 0)) == 0 and int(st.get("revenue", 0)) == 0 and TownShopManager.pending_cash == 0)
	_check("过期损耗按标价记约值 5×16=80", int(st.get("lost_value", 0)) == 80)
	_check("过期批次已从橱窗清空", TownShopManager.total_inventory() == 0)
	# 同一天再次结算被幂等拒绝
	var st2 := TownShopManager.settle_day(0)
	_check("同一营业日只结算一次（幂等）", bool(st2.get("skipped", false)) and String(st2.get("reason", "")) == "already_settled")
	var ledger_n := TownShopManager.ledger.size()
	_check("幂等重复不追加账本", ledger_n == 1 and int(TownShopManager.ledger[0].lost) == 5)
	# 无上架的日子不结算不产生空账本
	var st3 := TownShopManager.settle_day(1)
	_check("无上架日不结算、不产生空账本", bool(st3.get("empty", false)) and TownShopManager.ledger.size() == ledger_n and TownShopManager.pending_cash == 0)
	# 触发 day_started 信号的自动监听链
	TownShopManager.last_settled_day = -1
	TownShopManager.ledger.clear()
	TownShopManager.trays[0] = TownShopManager._new_tray("market")
	_at_day(0, 20, 0)
	var cnow := int(TimeManager.world_minutes_total)
	var bb := _give_batch("food_cheese_bread", 6, "common", cnow)
	TownShopManager.place_from_bag("food_cheese_bread", "common", bb, "market", 6, 0)
	TownShopManager._day_snapshots[0] = {"day": 0, "weather": 0, "weather_name": "晴", "fair": false, "festival_id": "", "festival_name": "", "events": [], "date_text": "第1年 春季 第1天"}
	TownShopManager._snapshot_day(0)
	# 直接调用监听入口模拟 TimeManager 日切（避免随机天气干扰快照）
	_at_day(1, 0, 0)
	TownShopManager._on_day_started(1)
	_check("TimeManager.day_started 监听自动结算昨日并写账本", TownShopManager.last_settled_day == 0 and TownShopManager.ledger.size() == 1 and TownShopManager.pending_cash > 0)
	# 坏数据不产生负金额
	TownShopManager.deserialize({"owned": true, "pending_cash": -999, "trays": [{"item_id": "crop_tomato", "quality": "prime", "tier": "bogus", "batches": [{"qty": 999, "created": -5, "keeping": 999}]}], "last_settled_day": -1})
	_check("反序列化拒绝非成品菜并清洗负金额/越界数量", TownShopManager.pending_cash == 0 and TownShopManager.tray_qty(TownShopManager.trays[0]) == 0 and TownShopManager.trays.size() == 6)


func _test_collect_and_ledger() -> void:
	_fresh()
	TownShopManager.owned = true
	EconomyManager.money = 500
	# 空收银台领取失败
	var c0 := TownShopManager.collect_cash()
	_check("无待领货款时领取失败且不产生收入", not bool(c0.ok) and int(EconomyManager.money) == 500)
	TownShopManager.pending_cash = 345
	var c1 := TownShopManager.collect_cash()
	_check("全部领取：金币一次到账 345", bool(c1.ok) and int(c1.get("amount", 0)) == 345 and int(EconomyManager.money) == 845)
	_check("领取后待领清零", TownShopManager.pending_cash == 0)
	var c2 := TownShopManager.collect_cash()
	_check("二次领取无效、金币不再增加", not bool(c2.ok) and int(EconomyManager.money) == 845)
	# 账本只保留最近 7 条展示、累计统计正确
	for i in 10:
		TownShopManager.ledger.append({"day": i, "date_text": "D%d" % i, "lines": [], "guests": 1, "sold": 1, "revenue": 10, "lost": 0, "lost_value": 0})
	TownShopManager._trim_ledger()
	var rec := TownShopManager.ledger_recent()
	_check("账本展示最近 7 个营业日且顺序正确", rec.size() == 7 and int((rec[0] as Dictionary).day) == 3 and int((rec[6] as Dictionary).day) == 9)
	_check("TownShopManager 提供 shop_changed/settled/cash_collected 信号",
		TownShopManager.has_signal("shop_changed") and TownShopManager.has_signal("settled") and TownShopManager.has_signal("cash_collected"))


func _test_save_roundtrip_and_cleaning() -> void:
	_fresh()
	TownShopManager.owned = true
	_at_day(0, 21, 0)
	var created := int(TimeManager.world_minutes_total)
	var b := _give_batch("food_cheese_bread", 8, "prime", created)
	TownShopManager.place_from_bag("food_cheese_bread", "prime", _find_bag_bid("food_cheese_bread"), "premium", 8, 2)
	TownShopManager.pending_cash = 4321
	TownShopManager.ledger = [{"day": 0, "date_text": "第1年 春季 第1天", "weather": 0, "weather_name": "晴", "fair": false, "festival_id": "", "festival_name": "", "guests": 7, "sold": 7, "revenue": 4321, "lost": 1, "lost_value": 16, "lines": [{"slot": 2, "item_id": "food_cheese_bread", "name": "奶油奶酪面包", "quality": "prime", "quality_name": "卓越", "tier": "premium", "tier_name": "精品", "category": "主食", "unit_price": 106, "shelved": 8, "available": 8, "sold": 7, "subtotal": 742, "remaining": 1, "lost": 1, "lost_value": 107}], "base": 6.0, "adjusted": 6.0, "tier_mult": 1.0, "diversity_count": 1, "diversity_bonus": 0.0}]
	TownShopManager.last_settled_day = 0
	TownShopManager.total_sold = 7
	TownShopManager.total_revenue = 742
	var snap := TownShopManager.serialize()
	var res := SaveManager.validate_save_data({
		"version": SaveManager.SAVE_VERSION, "calendar": TimeManager.serialize(), "economy": EconomyManager.serialize(),
		"inventory": InventoryManager.serialize(), "soil": SoilManager.serialize(), "buildings": BuildingManager.serialize(),
		"town_shop": snap,
	})
	_check("存档校验接受 town_shop 数据块", bool(res.get("ok", false)))
	ResourceLoader.exists("res://data/interiors.json")
	TownShopManager.reset_new_game()
	_check("重置后小馆回到未购买、空橱窗", not TownShopManager.owned and TownShopManager.total_inventory() == 0 and TownShopManager.pending_cash == 0 and TownShopManager.ledger.is_empty() and TownShopManager.last_settled_day == -1)
	TownShopManager.deserialize(snap)
	_check("反序列化还原 owned/待领/累计/结算日", TownShopManager.owned and TownShopManager.pending_cash == 4321 and TownShopManager.last_settled_day == 0 and TownShopManager.total_sold == 7 and TownShopManager.total_revenue == 742)
	var tv := TownShopManager.tray_view(2)
	_check("反序列化还原橱窗格：菜品/品质/档位/8 份", not bool(tv.empty) and tv.item_id == "food_cheese_bread" and tv.quality == "prime" and tv.tier == "premium" and int(tv.qty) == 8)
	_check("反序列化还原账本明细与损耗", TownShopManager.ledger.size() == 1 and int(TownShopManager.ledger[0].revenue) == 4321 and int((TownShopManager.ledger[0].lines[0] as Dictionary).sold) == 7)
	# 旧档缺块按未购买
	TownShopManager.deserialize({})
	_check("旧档缺 town_shop 块时按未购买、6 空格清洗", not TownShopManager.owned and TownShopManager.trays.size() == 6 and TownShopManager.pending_cash == 0 and TownShopManager.ledger.is_empty())
	# 越界批量：trays 多余格被裁剪、单格超 12 截断
	var dirty := {"owned": true, "trays": [
		{"item_id": "food_cheese_bread", "quality": "prime", "tier": "premium", "batches": [{"qty": 99, "created": 500, "keeping": 1.0}]},
		{"item_id": "food_tomato_soup", "quality": "common", "tier": "market", "batches": [{"qty": 3, "created": 500, "keeping": 1.0}]},
		{"item_id": "food_lettuce_salad", "quality": "common", "tier": "market", "batches": []},
		{}, {}, {}, {"item_id": "food_cheese_bread", "quality": "common", "tier": "market", "batches": [{"qty": 5, "created": 10, "keeping": 1.0}]}
	], "pending_cash": 999999999, "ledger": "bad"}
	TownShopManager.deserialize(dirty)
	_check("异常存档：固定 6 格、多余格丢弃、单格截断上限 12", TownShopManager.trays.size() == 6 and TownShopManager.tray_qty(TownShopManager.trays[0]) == 12)
	_check("异常存档：账本类型错误回落空数组", TownShopManager.ledger.is_empty())
	# 游戏真实新局重置
	SaveManager.start_new_game()
	_check("SaveManager.start_new_game 重置小馆状态", not TownShopManager.is_owned() and TownShopManager.total_inventory() == 0 and TownShopManager.pending_cash == 0)
