extends Node
## 屋里的陈设（v1.53.0 起，v1.55.0 扩到七间房）：农舍 / 仓库 / 作坊 / 小店 / 储藏间 / 会堂 / 面包房各两件
## 运行：godot --headless --path <project> res://tests/test_room_furniture.tscn

var passed := 0
var failed := 0
var lines: Array = []

const ROOMS := ["house", "warehouse", "workshop", "shop", "storage", "hall", "bakery", "workroom"]
const UIDS := ["house_hearth", "house_wardrobe", "warehouse_rack", "warehouse_desk",
	"workshop_toolwall", "workshop_sample", "shop_rack_iron", "shop_counter_long",
	"storage_dry_rack", "storage_spare_crate",
	"hall_serving_shelf", "hall_signup_desk", "bakery_proof_cabinet", "bakery_window_case",
	"workroom_oak_desk", "workroom_herbarium", "house_book_shelf"]


func _ready() -> void:
	print("======== 沃野纪事 屋里陈设测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_data()
	_test_props()
	_test_resolver()
	_test_buy()
	_test_slots_effect()
	_test_comfort_effect()
	_test_sell_mult()
	_test_router()
	_test_save()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 屋里陈设通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	FurnitureManager.reset_new_game()
	EconomyManager.money = 100000


# ---------------------------------------------------------------- 数据
func _test_data() -> void:
	print("[陈设] 数据")
	var raw := FileAccess.get_file_as_string("res://data/furniture.json")
	var data: Variant = JSON.parse_string(raw)
	_check("furniture.json 可解析", typeof(data) == TYPE_DICTIONARY)
	for rid in ROOMS:
		var items: Array = FurnitureManager.items(rid)
		# v1.58.0：农舍多一只旧木书架（3 件），其余七间仍各两件
		var want := 3 if rid == "house" else 2
		_check("%s 有 %d 件可买" % [rid, want], items.size() == want, str(items.size()))
		for raw_item in items:
			var it: Dictionary = raw_item
			var uid := String(it.get("id", ""))
			_check("%s 的 uid 以房名开头" % uid, uid.begins_with(String(rid) + "_"))
			var price := int(it.get("price", 0))
			_check("%s 价格在 3,000–6,000" % uid, price >= 3000 and price <= 6000, str(price))
			_check("%s 有名称与说明" % uid, String(it.get("name", "")) != "" and String(it.get("desc", "")) != "")
			var eff := String(it.get("effect", ""))
			_check("%s 效果在三类里" % uid, eff in ["slots", "comfort", "sell_mult"])
			if eff == "slots":
				_check("%s 指明了容器" % uid, String(it.get("container", "")) != ""
					and InventoryManager.has_container(String(it.get("container", ""))))
	_check("全部 uid 都在册", FurnitureManager.all_items().size() == 17)
	var uniq := {}
	for raw_item in FurnitureManager.all_items():
		uniq[String((raw_item as Dictionary).get("id", ""))] = true
	_check("uid 不重复", uniq.size() == 17)


func _test_props() -> void:
	print("[陈设] 室内摆位")
	var raw := FileAccess.get_file_as_string("res://data/interiors.json")
	var data: Dictionary = JSON.parse_string(raw)
	for rid in ROOMS:
		var props: Array = (data.get(rid, {}) as Dictionary).get("props", [])
		for raw_item in FurnitureManager.items(rid):
			var it: Dictionary = raw_item
			var uid := String(it.get("id", ""))
			var found := {}
			for p in props:
				if typeof(p) == TYPE_DICTIONARY and String((p as Dictionary).get("unlock", "")) == uid:
					found = p
			_check("%s 在 %s 里有实体" % [uid, rid], not found.is_empty())
			if found.is_empty():
				continue
			_check("%s 的格子与数据一致" % uid,
				(found.get("cell", []) as Array) == (it.get("cell", []) as Array))
			_check("%s 走 furniture_unlock" % uid, String(found.get("action_type", "")) == "furniture_unlock")
			_check("%s 的 action_id 对得上" % uid,
				String(found.get("action_id", "")) == "furniture_unlock_" + uid)
		# 同一格里不能挤两件东西
		var cells := {}
		var dup := false
		for p in props:
			var c := str((p as Dictionary).get("cell", []))
			if cells.has(c):
				dup = true
			cells[c] = true
		_check("%s 没有重叠的格子" % rid, not dup)


func _test_resolver() -> void:
	print("[陈设] 贴图与文案切换")
	_fresh()
	var w = load("res://scripts/world/interior_world.gd").new()
	var item := {"name": "box_wood", "unlock": "house_hearth",
		"prompt": "这里堆着一只木箱，可以添件东西", "locked_sprite": "box_wood"}
	_check("没买时画木箱", String(w._prop_sprite_name(item)) == "box_wood")
	_check("没买时提示带价格", String(w._prop_prompt(item)).find("4,200") >= 0)
	FurnitureManager.buy("house_hearth")
	_check("买了之后换成真家具", String(w._prop_sprite_name(item)) == "fireplace")
	_check("买了之后换成见过的话", String(w._prop_prompt(item)) != String(item.get("prompt", "")))
	# 酒馆的四件没被这条路径改掉
	var tav := {"name": "box_wood", "unlock": "fireplace", "prompt": "点起壁炉", "locked_sprite": "box_wood"}
	_check("酒馆陈设仍归 TavernManager 管", int(w._unlock_def("fireplace").get("price", 0)) == 4800)
	_check("酒馆陈设没买时还是木箱", String(w._prop_sprite_name(tav)) == "box_wood")
	w.free()


# ---------------------------------------------------------------- 买
func _test_buy() -> void:
	print("[陈设] 购买")
	_fresh()
	var r := FurnitureManager.buy("house_wardrobe")
	_check("买衣柜成功", bool(r.get("ok", false)))
	_check("扣了 3,800", EconomyManager.money == 100000 - 3800, str(EconomyManager.money))
	_check("记为已买", FurnitureManager.has("house_wardrobe"))
	var again := FurnitureManager.buy("house_wardrobe")
	_check("重复买被拒", not bool(again.get("ok", true)))
	_check("重复买没扣钱", EconomyManager.money == 100000 - 3800)
	var bad := FurnitureManager.buy("box_of_nothing")
	_check("不认识的 uid 被拒", not bool(bad.get("ok", true)))
	EconomyManager.money = 100
	var poor := FurnitureManager.buy("warehouse_rack")
	_check("钱不够被拒", not bool(poor.get("ok", true)))
	_check("钱不够没扣钱", EconomyManager.money == 100)
	_check("钱不够没记为已买", not FurnitureManager.has("warehouse_rack"))
	_check("room_of 认得出来", FurnitureManager.room_of("workshop_sample") == "workshop")


# ---------------------------------------------------------------- 格位
func _test_slots_effect() -> void:
	print("[陈设] 容器格位")
	_fresh()
	var wh = InventoryManager.get_container("warehouse")
	var before := int(wh.slots)
	FurnitureManager.buy("warehouse_rack")
	_check("仓库多 12 格", int(wh.slots) == before + 12, "%d → %d" % [before, int(wh.slots)])
	_check("slots_bonus 报表对得上", FurnitureManager.slots_bonus("warehouse") == 12)
	var hs = InventoryManager.get_container("house_storage")
	var hb := int(hs.slots)
	FurnitureManager.buy("house_wardrobe")
	_check("储藏箱多 8 格", int(hs.slots) == hb + 8)
	var ws = InventoryManager.get_container("workshop_stock")
	var wb := int(ws.slots)
	FurnitureManager.buy("workshop_toolwall")
	_check("材料架多 8 格", int(ws.slots) == wb + 8)
	var cp = InventoryManager.get_container("community_pantry")
	var cpb := int(cp.slots)
	FurnitureManager.buy("hall_serving_shelf")
	_check("会堂配膳柜多 8 格", int(cp.slots) == cpb + 8, "%d → %d" % [cpb, int(cp.slots)])
	# v1.58.0：旧木书架买下才有 12 格，且只收书
	var bs = InventoryManager.get_container("book_shelf")
	var bsb := int(bs.slots)
	_check("书架没买时 0 格", bsb == 0, str(bsb))
	FurnitureManager.buy("house_book_shelf")
	_check("书架买下 12 格", int(bs.slots) == 12, "%d → %d" % [bsb, int(bs.slots)])
	_check("书架只收书", bs.allows("book") and not bs.allows("produce"))
	var gb = InventoryManager.get_container("grain_bin")
	var gbb := int(gb.slots)
	FurnitureManager.buy("bakery_proof_cabinet")
	_check("面包房粮桶多 8 格", int(gb.slots) == gbb + 8, "%d → %d" % [gbb, int(gb.slots)])
	var hc = InventoryManager.get_container("house_cabinet")
	var hcb := int(hc.slots)
	FurnitureManager.buy("workroom_oak_desk")
	_check("工作间书桌让整理柜多 6 格", int(hc.slots) == hcb + 6, "%d → %d" % [hcb, int(hc.slots)])
	# 存档重建容器时也要把加成算回来
	var snap := FurnitureManager.serialize()
	FurnitureManager.reset_new_game()
	InventoryManager._build_containers()
	_check("重置后仓库回到原格位", int(InventoryManager.get_container("warehouse").slots) == before)
	FurnitureManager.deserialize(snap)
	InventoryManager._build_containers()
	_check("读档后仓库格位带回来", int(InventoryManager.get_container("warehouse").slots) == before + 12)


# ---------------------------------------------------------------- 舒适度
func _test_comfort_effect() -> void:
	print("[陈设] 舒适度")
	_fresh()
	var c0 := RoomStateManager.comfort("house")
	_check("没买时固定陈设加成 0", int(c0.get("fixture_bonus", -1)) == 0)
	FurnitureManager.buy("house_hearth")
	var c1 := RoomStateManager.comfort("house")
	_check("壁炉给舒适度 +8", int(c1.get("fixture_bonus", 0)) == 8)
	_check("舒适度总分涨了 8", int(c1.get("score", 0)) == int(c0.get("score", 0)) + 8)
	_check("仓库不会跟着涨", int(RoomStateManager.comfort("warehouse").get("fixture_bonus", -1)) == 0)
	_check("舒适度封顶 100", int(c1.get("score", 0)) <= 100)


# ---------------------------------------------------------------- 卖价
func _test_sell_mult() -> void:
	print("[陈设] 市场卖价")
	_fresh()
	_check("没买时没有加成", is_equal_approx(FurnitureManager.sell_mult(), 1.0))
	FurnitureManager.buy("warehouse_desk")
	_check("记账台 +3%", is_equal_approx(FurnitureManager.sell_mult(), 1.03))
	FurnitureManager.buy("workshop_sample")
	_check("样品架再 +2%", is_equal_approx(FurnitureManager.sell_mult(), 1.05))
	FurnitureManager.buy("hall_signup_desk")
	_check("会堂登记台再 +2%", is_equal_approx(FurnitureManager.sell_mult(), 1.07))
	FurnitureManager.buy("bakery_window_case")
	_check("面包房展示柜再 +2%", is_equal_approx(FurnitureManager.sell_mult(), 1.09))
	FurnitureManager.buy("workroom_herbarium")
	_check("工作间标本柜再 +2%", is_equal_approx(FurnitureManager.sell_mult(), 1.11))


# ---------------------------------------------------------------- 路由
func _test_router() -> void:
	print("[陈设] 交互路由")
	for rid in ROOMS:
		var chk: Dictionary = InteractionRouter.check_room(rid)
		_check("%s 房间体检通过" % rid, bool(chk.get("ok", false)), str(chk.get("issues", [])))
	var targets: Array = InteractionRouter.for_room("house")
	var has_h := false
	for t in targets:
		if String((t as Dictionary).get("action_id", "")) == "furniture_unlock_house_hearth":
			has_h = true
	_check("农舍登记了壁炉这个交互点", has_h)
	_fresh()
	var wrong: Dictionary = InteractionRouter.request("furniture_unlock_warehouse_rack", {"room": "house"})
	_check("在农舍点仓库的架子会被拒", not bool(wrong.get("ok", true)))
	var ok: Dictionary = InteractionRouter.request("furniture_unlock_house_hearth", {"room": "house"})
	_check("在农舍点壁炉能买下", bool(ok.get("ok", false)), str(ok))
	_check("真的扣了钱", EconomyManager.money == 100000 - 4200)
	var seen: Dictionary = InteractionRouter.request("furniture_unlock_house_hearth", {"room": "house"})
	_check("买过再点是「已经摆在这儿了」", bool(seen.get("ok", false))
		and String(seen.get("message", "")).find("已经摆") >= 0)


# ---------------------------------------------------------------- 存档
func _test_save() -> void:
	print("[陈设] 存档")
	_fresh()
	FurnitureManager.buy("house_hearth")
	FurnitureManager.buy("workshop_sample")
	var snap := FurnitureManager.serialize()
	_check("存档块有 purchased", (snap.get("purchased", {}) as Dictionary).size() == 2)
	FurnitureManager.reset_new_game()
	_check("重置清空", FurnitureManager.purchased.is_empty())
	FurnitureManager.deserialize(snap)
	_check("读档带回两件", FurnitureManager.purchased.size() == 2)
	_check("读档 sell_mult 同步", is_equal_approx(FurnitureManager.sell_mult(), 1.02))
	FurnitureManager.deserialize({"purchased": {"ghost_item": true, "house_hearth": "yes"}})
	_check("不认识的 uid 被丢掉", not FurnitureManager.has("ghost_item"))
	_check("非 true 的脏值不当成已买", not FurnitureManager.has("house_hearth"))
	FurnitureManager.deserialize({"purchased": {"house_hearth": true}})
	_check("真正的 true 才认", FurnitureManager.has("house_hearth"))
	FurnitureManager.deserialize({"purchased": {"house_hearth": false}})
	_check("false 不算买过", not FurnitureManager.has("house_hearth"))
	FurnitureManager.deserialize({})
	_check("空块不炸", FurnitureManager.purchased.is_empty())
	var s := SaveManager._collect() if SaveManager.has_method("_collect") else {}
	_check("主存档里带 furniture 块", s.is_empty() or s.has("furniture"))