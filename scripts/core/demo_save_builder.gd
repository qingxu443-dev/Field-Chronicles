extends RefCounted
## 演示存档构建器：满资金 / 全区域解锁 / 全地块 / 四类畜舍满员 / 两座鱼塘满鱼 / 十级声望。
##
## 为什么放在代码里而不是发一个 .fcsave 文件：
## 声望存在账号级 user://profile.json，**不随槽位存档走**（见 player_profile_store.gd 的分工说明）。
## 光发存档文件，玩家导入后声望仍是 1 级；必须同时写 profile 才是"满声望"。
##
## 全部走游戏自己的 API 搭建（买地、买畜、买鱼苗都用真实入口），
## 所以序列化出来的状态一定合法，不会出现缺字段的半残档。

const SLOT_DEFAULT := 1
const MONEY := 999999
const TARGET_XP := 6000        # 十级「乡野传奇」需 5400，给到 6000 留余量
const FISH_PER_POND := 60

var log_lines: Array = []

func _log(t: String) -> void:
	log_lines.append(t)
	print("[demo-save] ", t)


## 构建并写入槽位；返回 {ok, message, log, slot}
func build(slot: int = SLOT_DEFAULT) -> Dictionary:
	log_lines.clear()
	TimeManager.running = false

	SaveManager.start_new_game()
	TimeManager.day_index = 12
	TimeManager.season = 1

	# 0. 先铺开局默认建筑（农舍 / 仓库 / 商店）
	# spawn_all 只在"实例与落位都为空"时才铺默认建筑；一旦我们先 force_place 了畜舍，
	# 这段就会被跳过，玩家于是进不去屋、卖不了东西。所以必须抢在前面手动铺一次。
	BuildingManager.call("_default_placements")
	var defaults := 0
	for inst in BuildingManager.instances:
		if inst is FacilityInstance and String(inst.instance_id).begins_with("bldg_"):
			defaults += 1
	_log("默认建筑 %d 栋（农舍 / 仓库 / 商店）" % defaults)

	# 0b. 工坊、温室、地窖：演示档直接预置为"已完工"。
	#     温室与地窖的逻辑本来就有，但规划桌要"先完成 工坊 / 东厢扩建"才解锁；
	#     演示档不让玩家先干等两天工期，直接给到能立刻验收的状态。
	var workshop_id := BuildingManager.force_place("workshop", Vector2i(35, 18))
	_log("工坊落位 %s" % (workshop_id if workshop_id != "" else "失败"))
	InteriorEnvironment.apply_expansion(1)
	for pid in ["house_east_wing", "workshop_build", "workshop_upgrade_w1", "workshop_upgrade_w2", "workshop_upgrade_w3",
			"farm_greenhouse", "house_cellar"]:
		ConstructionManager.completed[String(pid)] = {"day": TimeManager.day_index, "at": 0, "order": "demo_seeded"}
	WorkshopManager.apply_upgrade(3)
	# 温室范围与 data/construction_projects.json 里 farm_greenhouse 的 rect 保持一致
	SoilManager.build_greenhouse(Rect2i(9, 10, 6, 4), 12.0)
	ConstructionManager.reconcile()
	_log("规划工程已完工：工坊 W%d / 东厢 Lv%d / 温室 %s / 地窖已解锁" % [
		WorkshopManager.level, InteriorEnvironment.house_level, str(SoilManager.greenhouse_rect)])

	# 1. 资金
	EconomyManager.money = MONEY
	_log("资金 %d" % EconomyManager.money)

	# 2. 区域解锁（地块挂在区域下，区域没解锁就买不了）
	var unlocked := 0
	for rid in ["forest", "riverbank", "hills"]:
		var ur: Dictionary = RegionManager.unlock(String(rid), "demo")
		if bool(ur.get("ok", false)):
			unlocked += 1
	_log("解锁区域 %d 个" % unlocked)

	# 3. 全部地块
	var bought := 0
	for pid in LandService.parcels.keys():
		if bool((LandService.parcels[pid] as Dictionary).get("owned", false)):
			continue
		if bool(LandService.buy_parcel(String(pid)).get("ok", false)):
			bought += 1
	_log("买下地块 %d 块" % bought)

	# 4. 畜舍：鸡牛在老农场（承载 12 正好），羊猪放东岸牧场（承载 36）
	var spots := {
		"chicken_coop": Vector2i(11, 26),
		"cow_barn": Vector2i(15, 26),
		"sheep_pen": Vector2i(56, 12),
		"pig_pen": Vector2i(61, 12),
	}
	var placed := 0
	for bid in spots.keys():
		if BuildingManager.force_place(String(bid), spots[bid]) != "":
			placed += 1
	_log("畜舍 %d 栋" % placed)


	# 5. 牲畜买到各圈舍上限
	EconomyManager.money = MONEY
	var total_animals := 0
	for sp in ["chicken", "cow", "sheep", "pig"]:
		var n := 0
		for _i in range(16):
			if not bool(AnimalManager.buy(String(sp)).get("ok", false)):
				break
			n += 1
			EconomyManager.money = MONEY
		total_animals += n
		_log("%s ×%d" % [sp, n])
	_log("牲畜合计 %d 只（在册 %d）" % [total_animals, AnimalManager.animals.size()])
	# 旧版生成器在这里只有 12 只（猪只入栏 2 只），面板上显示 12/64。
	# 逐物种对照畜舍容量，不满编就直接报出来，不要再默默少一只。
	for sp in ["chicken", "cow", "sheep", "pig"]:
		var need := int((AnimalManager.get_def(String(sp)) as Dictionary).get("housing_capacity", 0))
		var have := AnimalManager.count_of(String(sp))
		if need > 0 and have < need:
			_log("⚠ %s 只入栏 %d/%d" % [sp, have, need])

	# 6. 鱼塘：自然塘 + 精养塘，蓄满水后按容量投苗
	var pond_species := ["carp", "crucian"]
	var pond_defs := ["pond_natural", "pond_pro"]
	var pond_spots := [Vector2i(14, 34), Vector2i(20, 34)]
	var ponds_built := 0
	var fish_total := 0
	for i in range(2):
		var iid: String = BuildingManager.force_place(String(pond_defs[i]), pond_spots[i])
		if iid == "":
			_log("鱼塘放置失败 %s" % pond_defs[i])
			continue
		ponds_built += 1
		var sp: String = pond_species[i % pond_species.size()]
		PondManager.fill_water(iid, 99999.0)
		PondManager.assign_species(iid, sp)
		var n_fish: int = mini(FISH_PER_POND, PondManager.capacity(iid))
		var r2: Dictionary = PondManager.buy_fry(iid, sp, n_fish)
		if bool(r2.get("ok", false)):
			fish_total += PondManager.fish_count(iid)
		else:
			_log("放苗失败 %s：%s" % [sp, String(r2.get("msg", ""))])
		EconomyManager.money = MONEY
	_log("鱼塘 %d 座，鱼 %d 尾" % [ponds_built, fish_total])

	# 6b. 清掉所有建筑占地（含默认建筑与鱼塘）上的树石：
	# force_place 绕过了地形校验，不清的话玩家站在屋门口按 E 会先捡到压在地基上的树，
	# 弹出"树太大了，去扩建面板里请人清理工地"，根本点不开畜栏。
	var cleared := _clear_objects_under_buildings()
	_log("清掉占地树石 %d 格" % cleared)

	# 6c. 产业设施：清障之后才建，否则 check_placement 会因为树石拒绝。
	# 演示档预置两座，玩家一进游戏就能摸到"日结算 → 现场领取"这条链。
	var industry_spots := {"timber_yard": Vector2i(12, 40), "quarry": Vector2i(57, 45)}
	var built_sites := 0
	for def_id in industry_spots.keys():
		var spot: Vector2i = industry_spots[def_id]
		var br: Dictionary = IndustryManager.buy_site(String(def_id), spot)
		if bool(br.get("ok", false)):
			built_sites += 1
		else:
			_log("产业设施 %s 没建成：%s" % [def_id, String(br.get("detail", br.get("reason", "")))])
	# 采铁场（v1.26 开放）：在已购地块里找一块合法 4×4 空地落下去，
	# 玩家一进游戏就能验「日结出矿石 → 背包领取 → 工坊金属区炼铁锭」。
	EconomyManager.money = MONEY
	var iron_spot := _find_industry_spot("iron_mine")
	if iron_spot.x >= 0:
		var ir: Dictionary = IndustryManager.buy_site("iron_mine", iron_spot)
		if bool(ir.get("ok", false)):
			built_sites += 1
			_log("采铁场落在 (%d,%d)" % [iron_spot.x, iron_spot.y])
		else:
			_log("采铁场没建成：%s" % String(ir.get("detail", ir.get("reason", ""))))
	else:
		_log("⚠ 采铁场没找到合法 4×4 空地")
	_log("产业设施 %d 座" % built_sites)
	# 先垫三天的货，免得演示档里场地全是空的、看不出产量
	for i in 3:
		IndustryManager.settle_day(TimeManager.day_index + i)

	# 7. 声望：一次给足十级经验（写进账号级 profile）
	var xp_before: int = ReputationManager.total_xp()
	var need: int = maxi(0, TARGET_XP - xp_before)
	if need > 0:
		ReputationManager.award("demo_seed_xp_%d" % int(Time.get_unix_time_from_system()), "demo", need, "演示存档初始声望")
	_log("声望 %d → %d 经验，%d 级「%s」" % [xp_before, ReputationManager.total_xp(),
		ReputationManager.current_level(), ReputationManager.title_of(ReputationManager.current_level())])

	# 7b. 厨房：演示档预置"已扩建"状态，让玩家一进游戏就能验双工位
	# 12 000 金 + 260 件材料在正常档里要攒很久，演示档没理由让玩家先干等工期。
	KitchenManager.apply_kitchen_extension(1)
	_log("厨房已扩建：料理台 %d 工位 / 炉灶 %d 工位" % [KitchenManager.slots_of("counter"), KitchenManager.slots_of("stove")])

	# 8. 仓库补货，开局不用先攒钱买种子；同时压一批厨房原料与燃料进去，
	#    进游戏就能开锅，不用先去田里收一轮
	var stock := {
		"seed_wheat": 40, "seed_corn": 30, "seed_potato": 30, "seed_carrot": 30,
		"seed_tomato": 20, "seed_strawberry": 20, "seed_pumpkin": 15, "seed_lettuce": 30,
		"feed_grain": 300, "feed_mix": 200, "fish_feed": 300, "compost": 80,
		"timber": 200, "stone": 120, "plank": 100, "iron_ingot": 40,
		"firewood": 80,
		"crop_tomato": 20, "crop_carrot": 20, "crop_potato": 20,
		"crop_lettuce": 20, "crop_corn": 20, "crop_strawberry": 20,
		"crop_wheat": 20, "crop_pumpkin": 12,
		"butter": 20, "cream": 20, "honey": 20, "sugar": 20,
		# 果树苗与果子：演示档里东岸果园应该是"能马上栽、能马上采"的状态，
		# 不然玩家花钱买下果园还得先跑一趟种子店，等于白送一块空地看着。
		"sapling_apple": 6, "sapling_pear": 4, "sapling_cherry": 3, "sapling_plum": 3,
		"sapling_raspberry": 6, "sapling_blackcurrant": 4, "sapling_blueberry": 4,
		"fruit_apple": 12, "fruit_pear": 10, "fruit_cherry": 10, "fruit_plum": 8,
		"fruit_raspberry": 12, "fruit_blackcurrant": 10, "fruit_blueberry": 10,
		# 第二波 17 种作物：种子和成品都给一点，玩家能立刻试新菜
		"seed_onion": 10, "seed_cabbage": 10, "seed_bell_pepper": 8, "seed_cucumber": 10,
		"seed_zucchini": 8, "seed_pea": 12, "seed_green_bean": 10, "seed_beetroot": 10,
		"seed_garlic": 8, "seed_parsnip": 8, "seed_celery": 10, "seed_basil": 8,
		"seed_rosemary": 6, "seed_thyme": 6, "seed_mint": 8, "seed_parsley": 8, "seed_dill": 8,
		"crop_onion": 8, "crop_cabbage": 8, "crop_bell_pepper": 6, "crop_cucumber": 8,
		"crop_zucchini": 6, "crop_pea": 8, "crop_green_bean": 8, "crop_beetroot": 6,
		"crop_garlic": 6, "crop_parsnip": 6, "crop_celery": 8, "crop_basil": 6,
		"crop_rosemary": 4, "crop_thyme": 4, "crop_mint": 6, "crop_parsley": 6, "crop_dill": 6,
		"black_pepper": 20, "olive_oil": 20, "vinegar": 20, "flour": 30, "cornmeal": 30,
		"bread": 10, "salt": 30, "bone": 10, "pork": 12, "beef": 8, "mutton": 8, "chicken_meat": 8,
		# 几道做好的菜：进游戏就能吃到"全家共餐"，也能直接看到取货口长什么样
		"food_apple_pie": 3, "food_apple_juice": 3, "food_mint_tea": 3,
	}
	# 仓库只有 60 格，第二波作物加进来后一次要放 90 多类，必然装不下。
	# 按"仓库 → 储藏箱 → 冰箱 → 整理柜"的顺序找地方，一格都不浪费；
	# 全满才放弃并记一笔，免得演示档看起来有货、实际点开是空的。
	var stock_ok := 0
	var unplaced: Array = []
	for item in stock.keys():
		var iid := String(item)
		var n := int(stock[item])
		if InventoryManager.get_def(iid).is_empty():
			continue
		var stored := false
		for cid in ["warehouse", "house_storage", "fridge", "house_cabinet"]:
			if InventoryManager.add_to(cid, iid, n) >= n:
				stored = true
				break
		if stored:
			stock_ok += 1
		else:
			unplaced.append(iid)
	_log("仓库补货 %d 类%s" % [stock_ok, "" if unplaced.is_empty() else "（放不下 %d 类：%s）" % [unplaced.size(), ",".join(unplaced)]])

	# 8a. 家具直接背着走：仓库是按物品类型计格的，110 类货已经塞满，
	#     家具再挤进去只会被"放不下"吞掉，演示档就变成"有装修按钮但手里没东西"。
	#     背包 24 格里放 10 件常用的，进屋点暂停菜单 → 屋内家具布局 → 装修 就能立刻用上。
	var bag_furniture := {
		"furniture_sofa": 1, "furniture_table": 1, "furniture_stool": 2,
		"furniture_lamp": 1, "furniture_rug_red": 1, "furniture_plant": 2,
		"furniture_bookshelf": 1, "furniture_painting": 1, "furniture_bed_blue": 1,
		"furniture_piano": 1,
	}
	var bag_ok := 0
	for item in bag_furniture.keys():
		if InventoryManager.add_to("bag", String(item), int(bag_furniture[item])) > 0:
			bag_ok += 1
	_log("家具随身 %d 件（背包）" % bag_ok)

	# 8b. 果园：东岸 B 预置一排已经结果的果树/灌木。
	# 演示档已经买下全部地块，但果园空着的话玩家进去只能看到一块空田，
	# 不知道这系统长什么样——这里直接写成"长好了"的状态。
	var orchard_plot: Dictionary = LandService.parcel("parcel_east_b")
	var orchard_rect: Rect2i = orchard_plot.get("rect", Rect2i())
	var kinds := ["apple", "pear", "cherry", "plum", "raspberry", "blackcurrant", "blueberry"]
	var seeded := 0
	if orchard_rect.size.x > 0:
		for i in kinds.size():
			var pid := String(kinds[i])
			var pd: Dictionary = OrchardManager.plant_def(pid)
			if pd.is_empty():
				continue
			var cell := Vector2i(orchard_rect.position.x + 1 + i * 3, orchard_rect.position.y + 2)
			var grown := int(pd.get("grow_days", 10)) + 1
			OrchardManager.plants["%d,%d" % [cell.x, cell.y]] = {
				"id": pid,
				"day": TimeManager.day_index - grown,
				"last": TimeManager.day_index - grown,
				"harvests": 0,
			}
			seeded += 1
	_log("果园预置 %d 株已结果" % seeded)

	EconomyManager.money = MONEY

	# 9. 写档
	var r3: Dictionary = SaveManager.save_game(slot, true)
	if not bool(r3.get("ok", false)):
		_log("存档失败：%s" % String(r3.get("message", "")))
		return {"ok": false, "message": String(r3.get("message", "存档失败")), "log": log_lines.duplicate(), "slot": slot}
	# 9b. 把"满声望 + 两套套装"快照写进演示档本身：账号级 profile 不随存档走，
	#     只靠本机 profile 的话，别人导入 .fcsave 还是 1 级、衣柜里两套照样锁着。
	#     读档时 SaveManager.apply_demo_profile 会把这个快照合进本机档案（只补不扣）。
	_embed_demo_profile(slot)
	_log("已写入槽位 %d（含满声望/套装快照）" % slot)
	return {"ok": true, "message": "演示存档已写入槽位 %d" % slot, "log": log_lines.duplicate(), "slot": slot}

## 把每栋建筑占地矩形（外扩 1 格）内的树石标记为已清理。
## 返回清了几个格子，方便日志核对。
func _clear_objects_under_buildings() -> int:
	var n := 0
	for inst in BuildingManager.instances:
		if not (inst is FacilityInstance):
			continue
		var def: Dictionary = BuildingManager.defs.get(inst.definition_id, {})
		var size: Array = def.get("size", [1, 1])
		var w := maxi(1, int(size[0]))
		var h := maxi(1, int(size[1]))
		for dy in range(-1, h + 1):
			for dx in range(-1, w + 1):
				var cell: Vector2i = inst.cell + Vector2i(dx, dy)
				if not WorldObjectManager.is_cleared(cell):
					WorldObjectManager.mark_cleared(cell)
					n += 1
	return n


## 找一块已购且可经营的产业用地：先按 check_placement 的规则判断，
## 候选格里的树石当场请人清掉（演示档就是"工地刚清完"的状态）。
func _find_industry_spot(def_id: String) -> Vector2i:
	# 优先放在东岸 C（采石场那一带），其次南坡两块；老农场整块是田，不拿来盖矿场
	var order: Array = ["parcel_east_c", "parcel_south_b", "parcel_south_a"]
	for raw_pid in LandService.parcels.keys():
		var other_pid := String(raw_pid)
		if other_pid != "parcel_home" and not order.has(other_pid):
			order.append(other_pid)
	for pid in order:
		var pr: Dictionary = LandService.parcels.get(pid, {})
		if pr.is_empty() or not bool(pr.get("owned", false)):
			continue
		var r: Rect2i = pr.get("rect", Rect2i())
		var cy := r.position.y
		while cy + 4 <= r.end.y:
			var cx := r.position.x
			while cx + 4 <= r.end.x:
				var c := Vector2i(cx, cy)
				var rect := Rect2i(c, Vector2i(4, 4))
				for yy in range(c.y, c.y + 4):
					for xx in range(c.x, c.x + 4):
						var cell := Vector2i(xx, yy)
						if not WorldObjectManager.is_cleared(cell):
							WorldObjectManager.mark_cleared(cell)
				if bool(IndustryManager.check_placement(def_id, c).get("ok", false)):
					return c
				cx += 4
			cy += 4
	return Vector2i(-1, -1)

## 把账号级演示快照嵌进已写好的槽位存档 JSON（只改这一块，不动其它字段）
func _embed_demo_profile(slot: int) -> bool:
	var path: String = SaveManager.slot_path(slot)
	var txt := FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY:
		_log("⚠ 演示档快照写入失败：槽位 JSON 读不回来")
		return false
	var data: Dictionary = parsed
	var cos: Array = []
	for raw in (ReputationManager.config.get("cosmetics", []) as Array):
		var cid := String((raw as Dictionary).get("id", ""))
		if cid != "":
			cos.append(cid)
	data["demo_profile"] = {"schema": 1, "xp": TARGET_XP, "cosmetics": cos}
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_log("⚠ 演示档快照写入失败：槽位打不开")
		return false
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
	return true

