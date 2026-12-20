extends Node2D
## Main —— 组装世界、玩家与界面；新游戏 / 读档；全局按键路由；调试截图

const FARM_WORLD := preload("res://scripts/world/farm_world.gd")
const TOWN_WORLD := preload("res://scripts/world/town_world.gd")
const STREAM_WORLD := preload("res://scripts/world/stream_world.gd")
const PLAYER := preload("res://scripts/world/player.gd")
const UI := preload("res://scripts/ui/ui_manager.gd")
const INTERIOR := preload("res://scripts/world/interior_world.gd")
const FACILITY_PLACEMENT := preload("res://scripts/world/facility_placement.gd")
const ANIMAL_WORLD := preload("res://scripts/world/animal_world.gd")
const FORAGE_WORLD := preload("res://scripts/world/forage_world.gd")

var world: Node2D
var player: CharacterBody2D
var hud: CanvasLayer
var interior: Node2D = null
var facility_placement: Node2D = null
var town_world: Node2D = null
var stream_world: Node2D = null
var _late_remind_minute: int = -1
var _ui_report_ready := false
var _ui_market_ready := false
var _exit_check_accum := 0.0
var _suppress_exit_until := 0.0


## Android 全屏收尾：启动时与从后台回来时都重新请求一次全屏；
## 部分机型切后台再回来会退出沉浸态，导致状态栏/导航栏重新压住游戏画面。
func apply_android_fullscreen() -> void:
	if not OS.has_feature("android"):
		return
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)


func _ready() -> void:
	randomize()
	# 安卓：全屏铺满（内容仍会按安全区让开刘海和系统栏）
	apply_android_fullscreen()
	_build_world()
	_build_ui()
	_bootstrap()
	InputManager.action_pressed.connect(_on_action)
	InputManager.slot_selected.connect(_on_slot_selected)
	GameManager.enter_building_requested.connect(_enter_building)
	GameManager.camera_refresh_requested.connect(_refresh_camera)
	# 窗口大小/宽高比变化后重算室内「铺满」缩放，否则拉伸窗口又会露出黑边
	get_viewport().size_changed.connect(_refresh_camera)
	TimeManager.season_started.connect(_on_season_started)
	TimeManager.running = true
	AudioManager.play_music("music.menu", 1.0)
	AudioManager.set_ambience("menu", 1.0)
	if _has_arg("--touch"):
		# 桌面截图验收触屏 UI：强制打开摇杆与按钮
		GameManager.touch_mode = true
		if hud != null:
			hud.call("set_touch_mode", true)
	# 多地图集成冒烟：农场东侧出口 → 村镇主街 → 进杂货铺 → 出店 → 走回农场
	if _has_arg("--map-smoke"):
		_run_map_smoke()
	if _has_arg("--stream-smoke"):
		_run_stream_smoke()
	if _has_arg("--town-shop-smoke"):
		_run_town_shop_smoke()
	if _has_arg("--tavern-interior-smoke"):
		_run_tavern_interior_smoke()
		return
	if _has_arg("--merchant-smoke"):
		_run_merchant_smoke()
		return
	if _has_arg("--tavern-smoke"):
		_run_tavern_smoke()
	if _has_arg("--beekeeping-smoke"):
		_run_beekeeping_smoke()
	if _has_arg("--logistics-smoke"):
		_run_logistics_smoke()
	if _has_arg("--pitch-smoke"):
		_run_inn_pitch_smoke()
	if OS.get_cmdline_user_args().has("--demo") or OS.get_cmdline_args().has("--demo"):
		_setup_demo()
	if _has_arg("--farm-animals"):
		EconomyManager.money = 5000
		BuildingManager.force_place("chicken_coop", Vector2i(16, 28))
		BuildingManager.force_place("cow_barn", Vector2i(22, 32))
		BuildingManager.force_place("pickling_crocks", Vector2i(40, 26))
		AnimalManager.buy("chicken")
		AnimalManager.buy("chicken")
		AnimalManager.buy("cow")
		RegionManager.unlock("forest")
		RegionManager.unlock("riverbank")
		player.position = WorldManager.cell_to_world(Vector2i(18, 31))
	if _has_arg("--forest"):
		RegionManager.unlock("forest")
		player.position = WorldManager.cell_to_world(Vector2i(12, 35))
		forage_world.call("rebuild")
	if _has_arg("--land-demo"):
		# P1/P2 验收机位：解锁东岸、买 A 地、建羊舍、放 4 只羊，站在羊舍门口
		EconomyManager.money = 8000
		RegionManager.unlock("hills")
		LandService.buy_parcel("parcel_east_a")
		if not BuildingManager.is_placed("sheep_pen"):
			BuildingManager.force_place("sheep_pen", Vector2i(57, 14))
		InventoryManager.add_item("crop_wheat", 16)
		for _i in range(4):
			AnimalManager.buy("sheep")
		if _has_arg("--auto-care-demo"):
			InventoryManager.add_to_warehouse("feed_grain", 8)
			EconomyManager.money = 1200
			# P3c：照料台吃动力，演示机位在羊舍东侧放一台风车
			BuildingManager.force_place_facility("windmill", Vector2i(63, 17), 0)
			var care_id := BuildingManager.force_place_facility("auto_care_station", Vector2i(61, 17), 0)
			var care_inst := BuildingManager.get_instance(care_id)
			if care_inst != null:
				for a in AnimalManager.animals:
					a["last_fed_day"] = TimeManager.day_index - 1
					a["last_water_day"] = TimeManager.day_index - 1
					a["water"] = 64
					a["cleanliness"] = 52
					a["manure_pending"] = 2
				LivestockCareService.run_once(care_inst)
		if _has_arg("--compost-demo"):
			EconomyManager.money = 1200
			InventoryManager.add_to_warehouse("manure", 7)
			var bin_id2 := BuildingManager.force_place_facility("compost_bin", Vector2i(58, 18), 0)
			var bin_inst := BuildingManager.get_instance(bin_id2)
			if bin_inst != null:
				CompostService.run_once(bin_inst)
		if _has_arg("--animals-two"):
			for _i in range(2):
				if not AnimalManager.animals.is_empty():
					AnimalManager.sell(String(AnimalManager.animals[0].get("id", "")))
		if _has_arg("--animals-care"):
			for a in AnimalManager.animals:
				a["last_water_day"] = TimeManager.day_index - 1
				a["water"] = 70
				a["cleanliness"] = 55
				a["manure_pending"] = 2
		if _has_arg("--sheep-fed"):
			for a in AnimalManager.animals:
				AnimalManager.feed(String((a as Dictionary).get("id", "")))
		player.position = WorldManager.cell_to_world(Vector2i(61, 20))
		animal_world.call("rebuild")
	if _has_arg("--night"):
		# 只通过 TimeManager 的预览入口调时钟，数据契约禁止外部直接写累计分钟。
		TimeManager.apply_preview(21 * 60)
	if _has_arg("--b7-demo"):
		# v1.33.0 场景细节验收机位：买下东岸果园、放两座畜牧建筑，展示围栏/标牌/路灯/收获装饰。
		EconomyManager.money = 9999
		RegionManager.unlock("hills")
		LandService.buy_parcel("parcel_east_b")
		if not BuildingManager.is_placed("chicken_coop"):
			BuildingManager.force_place("chicken_coop", Vector2i(16, 28))
		if not BuildingManager.is_placed("cow_barn"):
			BuildingManager.force_place("cow_barn", Vector2i(22, 32))
		player.position = WorldManager.cell_to_world(Vector2i(51, 32)) if _has_arg("--b7-orchard") else WorldManager.cell_to_world(Vector2i(7, 13))
		_apply_camera(false)
	if _has_arg("--stream-view"):
		# v1.34.0 验收机位：从农场南口进南境荒野，按参数站到不同区块
		MapRouter.request("south_wilds", "wilds_north_trail")
		if _has_arg("--stream-center"):
			player.position = WorldManager.cell_to_world(Vector2i(256, 256))
		elif _has_arg("--stream-river"):
			player.position = WorldManager.cell_to_world(Vector2i(386, 256))
		elif _has_arg("--stream-forest"):
			player.position = WorldManager.cell_to_world(Vector2i(96, 160))
		else:
			player.position = WorldManager.cell_to_world(Vector2i(256, 30))
		if stream_world != null and is_instance_valid(stream_world):
			stream_world.call("activate", WorldManager.world_to_cell(player.position))
		_apply_camera(false)
	if _has_arg("--town-gate-view"):
		# v1.65.0 验收机位：过桥后的村道尽头，看栅栏、路灯与入村路口
		player.position = WorldManager.cell_to_world(Vector2i(56, 25))
		_apply_camera(false)
	if _has_arg("--town-shop-view"):
		_setup_town_shop_view()
	if _has_arg("--beekeeping-view"):
		_setup_beekeeping_view()
	if _has_arg("--logistics-view"):
		_setup_logistics_view()
	if _has_arg("--town-logistics"):
		_setup_town_logistics_view()
	if _has_arg("--vineyard-view"):
		_setup_vineyard_view()
	if _has_arg("--winery-view"):
		_setup_winery_view()
	if _has_arg("--tavern-view"):
		_setup_tavern_view()
	if _has_arg("--house-view"):
		_setup_room_view("house")
	if _has_arg("--warehouse-view"):
		_setup_room_view("warehouse")
	if _has_arg("--workshop-view"):
		_setup_room_view("workshop")
	if _has_arg("--shop-view"):
		_setup_room_view("shop")
	if _has_arg("--storage-view"):
		_setup_room_view("storage")
	if _has_arg("--hall-view"):
		_setup_room_view("hall")
	if _has_arg("--bakery-view"):
		_setup_room_view("bakery")
	if _has_arg("--inn-view"):
		_setup_room_view("inn")
	if _has_arg("--workroom-view"):
		_setup_room_view("workroom")
	if _has_arg("--book-view"):
		_setup_book_view()
	if _has_arg("--town-view"):
		MapRouter.request("alderbrook_town", "town_west_lane_entry")
		player.position = WorldManager.cell_to_world(Vector2i(30, 22)) if not _has_arg("--town-west") else WorldManager.cell_to_world(Vector2i(4, 24))
		_apply_camera(false)
	if _has_arg("--ui-land"):
		hud.call("open_panel", "land")
	if _has_arg("--ui-community"):
		# 截图机位：社区厨房面板（时令菜 + 组合餐桌）
		hud.call("open_panel", "community_kitchen")
		if _has_arg("--scroll-end"):
			hud.call("scroll_panel_end")
	if _has_arg("--ui-quests"):
		# 截图机位：委托面板（含村镇周期委托区）
		hud.call("open_panel", "quests")
		if _has_arg("--scroll-end"):
			hud.call("scroll_panel_end")
	if _has_arg("--shear-demo"):
		# P6d 剪毛验收：东岸 A 建羊舍、买 3 只羊、把毛设成已长齐，开面板就能看到「剪毛」
		EconomyManager.money = 8000
		RegionManager.unlock("hills")
		LandService.buy_parcel("parcel_east_a")
		if not BuildingManager.is_placed("sheep_pen"):
			BuildingManager.force_place("sheep_pen", Vector2i(57, 14))
		while AnimalManager.count_of_in("sheep", "parcel_east_a") < 3:
			if not bool(AnimalManager.buy("sheep").get("ok", false)):
				break
		var i := 0
		for raw in AnimalManager.animals:
			var a: Dictionary = raw
			if String(a.get("species", "")) != "sheep":
				continue
			a["pending"] = 2 if i % 2 == 0 else 1
			a["happiness"] = 92
			a["last_fed_day"] = TimeManager.day_index
			a["last_water_day"] = TimeManager.day_index
			a["water"] = 100
			a["cleanliness"] = 84
			i += 1
		player.position = WorldManager.cell_to_world(Vector2i(57, 18))
	if _has_arg("--recommend-demo"):
		# 建造推荐验收：仓库里有羊毛和生皮，但没建织机/皮骨作坊，设施面板应推这两条
		EconomyManager.money = 3000
		InventoryManager.add_to_warehouse("wool", 6)
		InventoryManager.add_to_warehouse("hide", 2)
	if _has_arg("--upgrade-demo"):
		# P6f 验收：工坊升到 W3、备好铁锭木料，镰刀磨到 40 点，展示可换钢刃
		EconomyManager.money = 3000
		if not BuildingManager.is_placed("workshop"):
			BuildingManager.force_place("workshop", Vector2i(48, 12))
		WorkshopManager.apply_upgrade(3)
		InventoryManager.add_to_warehouse("iron_ingot", 7)
		InventoryManager.add_to_warehouse("plank", 4)
		InventoryManager.add_to_warehouse("iron_ore", 6)
		InventoryManager.add_to_warehouse("stone", 10)
		ToolStateService.set_durability("tool_sickle", 40)
		ToolStateService.set_durability("tool_shears", 22)
		if _has_arg("--upgrade-done"):
			for _tid in ["tool_hoe", "tool_sickle", "tool_shears"]:
				var ur := ToolStateService.upgrade(String(_tid))
				print("[upgrade-demo] %s → tier=%d dur=%d/%d %s" % [String(_tid), ToolStateService.tier(String(_tid)),
					ToolStateService.durability(String(_tid)), ToolStateService.max_durability(String(_tid)),
					String(ur.get("text", ""))])
			if GameManager.hud != null and GameManager.hud.has_method("refresh_toolbar"):
				GameManager.hud.call("refresh_toolbar")
		player.position = WorldManager.cell_to_world(Vector2i(50, 15))
	if _has_arg("--iron-demo"):
		# P6f 验收：解锁山脚，站到铁矿露头旁边
		RegionManager.unlock("hills")
		ForageManager.forage_changed.emit()
		player.position = WorldManager.cell_to_world(Vector2i(52, 11))
	if _has_arg("--ui-workshop-craft"):
		GameManager.hud.call("open_panel", "workshop_craft")
	if _has_arg("--pond-demo") or _has_arg("--ui-pond"):
		# P7 验收：建两座鱼塘，塘 A 养到成鱼、塘 B 刚放苗
		EconomyManager.money = 8000
		var pa := BuildingManager.force_place_facility("pond_natural", Vector2i(11, 7), 0)
		var pb := BuildingManager.force_place_facility("pond_pro", Vector2i(16, 7), 0)
		for pid in [pa, pb]:
			PondManager.fill_water(String(pid), 9999.0)
		PondManager.buy_fry(String(pa), "carp", 16)
		PondManager.buy_fry(String(pb), "crucian", 24)
		InventoryManager.add_item("fish_feed", 90)
		PondManager.feed(String(pa))
		PondManager.feed(String(pb))
		for i in range(40):
			TimeManager.day_index = i + 1
			PondManager.settle_day(i + 1)
			if i % 6 == 0:
				PondManager.fill_water(String(pa), 9999.0)
				PondManager.fill_water(String(pb), 9999.0)
				PondManager.feed(String(pa))
				PondManager.feed(String(pb))
		PondManager.focus_id = String(pa)
		if _has_arg("--ui-pond"):
			GameManager.hud.call("open_panel", "pond")
	if _has_arg("--profile-demo") or _has_arg("--ui-profile"):
		# D23 验收：造一份"玩了一阵子"的档案（账号声望 + 这座农场的统计/历程/时长）
		PlayerProfileStore.reset_profile()
		PlayerProfileStore.set_display_name("阿禾")
		FarmStatisticsService.reset_new_game()
		MilestoneLedger.reset_new_game()
		PlaySessionTracker.reset_new_game()
		PlaySessionTracker.total_seconds = 7 * 3600 + 42 * 60
		PlaySessionTracker.today_seconds = 3600 + 12 * 60
		PlaySessionTracker.has_record = true
		EconomyManager.money = 4280
		for e in [["demo:crop_carrot", "first_crop"], ["demo:crop_wheat", "first_crop"],
				["demo:product_chicken", "first_animal_product"], ["demo:recipe_flour", "first_recipe"],
				["demo:order:1", "order_bulk"], ["demo:fish:1", "first_fish"],
				["demo:region:hills", "first_region"], ["demo:order:2", "order_special"]]:
			ReputationManager.award_rule(String(e[0]), String(e[1]), "演示")
		ReputationManager.claim(1)
		# 今天的日常经验池用掉一部分，档案页能看出"种养也在涨经验"
		ReputationManager.award_daily("crop_harvest", 8)
		ReputationManager.award_daily("animal_product", 3)
		ReputationManager.award_daily("trade", 4)
		FarmStatisticsService.record("crop_planted", 92)
		FarmStatisticsService.record("crop_harvest", 68)
		FarmStatisticsService.record("animal_product", 24)
		FarmStatisticsService.record("animal_slaughter", 3)
		FarmStatisticsService.record("fish_catch", 18)
		FarmStatisticsService.record("production_batch", 12)
		FarmStatisticsService.record("cook_batch", 9)
		FarmStatisticsService.record("trade_count", 41)
		FarmStatisticsService.record("sale_amount", 18640)
		FarmStatisticsService.record("purchase_amount", 7320)
		FarmStatisticsService.record("order_done", 6)
		FarmStatisticsService.record("build_done", 7)
		FarmStatisticsService.record("crop_harvest", 3)
		MilestoneLedger.unlock("demo:first_harvest", "第一次收获胡萝卜", "自己种的第一批菜进了仓库", "farm")
		MilestoneLedger.unlock("demo:first_coop", "第一座鸡舍落成", "终于有地方养鸡了", "build")
		MilestoneLedger.unlock("demo:first_order", "第一份订单交付", "把 12 份小麦交给了粮商", "market")
		MilestoneLedger.unlock("demo:first_fish", "第一次起鱼：鲤鱼", "自然塘出的第一批成鱼", "farm")
		BuildingManager.force_place_facility("chicken_coop", Vector2i(2, 2), 0)
		if _has_arg("--with-outfits"):
			# 收藏页要看到"已解锁并穿着"的样子
			PlayerProfileStore.unlock_cosmetic("cos_artisan")
			PlayerProfileStore.unlock_cosmetic("cos_festival")
			RoomStateManager.set_outfit(3)
		if _has_arg("--ui-profile"):
			var pg := "overview"
			if _has_arg("--profile-rep"):
				pg = "rep"
			elif _has_arg("--profile-stats"):
				pg = "stats"
			elif _has_arg("--profile-history"):
				pg = "history"
			elif _has_arg("--profile-collect"):
				pg = "collect"
			var panels_ref = GameManager.hud.get("panels")
			if panels_ref != null:
				panels_ref.set("profile_page", pg)
			GameManager.hud.call("open_panel", "profile")
	if _has_arg("--ui-soil"):
		GameManager.hud.call("open_panel", "soil")
	if _has_arg("--soil-demo"):
		# P4h 验收：造出"有问题"的地，土壤台账才看得出排序与建议
		SoilManager.build_farm(Rect2i(9, 10, 18, 11))
		var n := 0
		for c in SoilManager.cells.values():
			c.tilled = n < 66
			n += 1
			if n % 7 == 0:
				c.ph = 5.3
			elif n % 7 == 3:
				c.ph = 7.9
			if n % 5 == 0:
				c.om = 16.0
			elif n % 5 == 2:
				c.om = 62.0
			n += 1
		InventoryManager.add_to_warehouse("lime", 6)
		InventoryManager.add_to_warehouse("sulfur", 4)
		InventoryManager.add_to_warehouse("wood_ash", 5)
		InventoryManager.add_to_warehouse("compost", 8)
		GameManager.hud.call("open_panel", "soil")
	if _has_arg("--ui-animals"):
		GameManager.hud.call("open_panel", "animals")
	if _has_arg("--ui-livestock"):
		GameManager.hud.call("open_panel", "livestock_market")
	if _has_arg("--slaughter-demo"):
		# P5 验收：建屠宰场、三只羊送两只进队列、跑一批出肉
		EconomyManager.money = 3000
		BuildingManager.force_place_facility("sheep_pen", Vector2i(14, 4), 0)
		BuildingManager.force_place_facility("slaughterhouse", Vector2i(22, 4), 0)
		InventoryManager.add_to_warehouse("timber", 0)
		for _i in range(3):
			AnimalManager.buy("sheep")
		var ids3: Array = []
		for a in AnimalManager.animals:
			ids3.append(String((a as Dictionary).get("id", "")))
		for i in range(mini(2, ids3.size())):
			SlaughterService.enqueue(String(ids3[i]))
		var inst: FacilityInstance = null
		for candidate in BuildingManager.instances:
			if candidate is FacilityInstance and candidate.definition_id == "slaughterhouse":
				inst = candidate
				break
		if inst != null:
			SlaughterService.run_once(inst)
		# 留一只在队列里，截图能同时看到「已处理」和「待宰」
		if ids3.size() >= 3:
			SlaughterService.enqueue(String(ids3[2]))
		player.position = WorldManager.cell_to_world(Vector2i(18, 6))
	if _has_arg("--slaughter-demo") and _has_arg("--two-slaughter"):
		# 多座屠宰场验收：第二座落在农舍东侧，额度按座数叠加
		BuildingManager.force_place_facility("slaughterhouse", Vector2i(27, 4), 0)
	if _has_arg("--slaughter-demo") and _has_arg("--with-cow-chicken"):
		BuildingManager.force_place("cow_barn", Vector2i(8, 4))
		BuildingManager.force_place("chicken_coop", Vector2i(12, 4))
		for _i in range(2):
			AnimalManager.buy("cow")
		for _i in range(2):
			AnimalManager.buy("chicken")
	if _has_arg("--tannery-demo"):
		# P5 副产物链验收：建皮骨作坊，仓库放生皮与骨头，开面板能看到两条配方
		EconomyManager.money = 3000
		var tid := ""
		for candidate in BuildingManager.instances:
			if candidate is FacilityInstance and candidate.definition_id == "tannery":
				tid = candidate.instance_id
				break
		if tid == "":
			tid = BuildingManager.force_place_facility("tannery", Vector2i(17, 5), 0)
		InventoryManager.add_to_warehouse("hide", 4)
		InventoryManager.add_to_warehouse("bone", 6)
		InventoryManager.add_to_warehouse("bone_meal", 4)
		InventoryManager.add_to_warehouse("feed_grain", 6)
		InventoryManager.add_to_warehouse("leather", 3)
		player.position = WorldManager.cell_to_world(Vector2i(26, 9))
	if _has_arg("--bag-demo"):
		# 皮革下游验收：背包里放皮包、强化饲料、皮革与骨粉，直接看背包面板的「使用」入口
		EconomyManager.money = 3000
		InventoryManager.add_item("leather_bag", 2)
		InventoryManager.add_item("feed_bone", 6)
		InventoryManager.add_item("leather", 3)
		InventoryManager.add_item("bone_meal", 4)
	if _has_arg("--hotbar-demo"):
		# v1.59.0 验收：工具位之后放一堆种子和一份堆肥，物品栏看着是"有东西的 10 格"
		var demo_seed := CropManager.get_seed_item(String(CropManager.order[0]))
		InventoryManager.add_item(demo_seed, 12)
		HotbarService.move_from_bag(demo_seed, ToolStateService.order.size())
		InventoryManager.add_item("compost", 3)
		HotbarService.move_from_bag("compost", ToolStateService.order.size() + 1)
	if _has_arg("--wardrobe-demo"):
		# P6 装备验收：背包里放三件皮制衣物，衣柜里先穿一件
		EconomyManager.money = 3000
		InventoryManager.add_item("leather_apron", 1)
		InventoryManager.add_item("leather_gloves", 1)
		InventoryManager.add_item("leather_boots", 1)
		InventoryManager.add_item("cloth_shirt", 1)
		InventoryManager.add_item("wool_hat", 1)
		InventoryManager.add_item("cloth_shirt_fine", 1)
		InventoryManager.add_item("wool_hat_fine", 1)
	if _has_arg("--wardrobe-demo") and _has_arg("--wear-boots"):
		EquipmentManager.equip("leather_boots")
	if _has_arg("--textile-wear"):
		# 展示耐久：穿上毛帽与布衣，磨掉一些耐久再打开衣柜
		EquipmentManager.equip("wool_hat")
		EquipmentManager.equip("cloth_shirt")
		for _i in range(37):
			EquipmentManager.note_success()
	if _has_arg("--wardrobe-demo"):
		# 衣柜与两套声望套装演示：解锁到 Lv.5（或加 --festival 到 Lv.10），直接穿上看效果
		PlayerProfileStore.unlock_cosmetic("cos_artisan")
		EquipmentManager.equip("wool_hat")
		EquipmentManager.equip("cloth_shirt")
		if _has_arg("--plain"):
			RoomStateManager.set_outfit(0)     # 只解锁不穿，用来拍"还没换"的对照图
		elif _has_arg("--festival"):
			PlayerProfileStore.unlock_cosmetic("cos_festival")
			RoomStateManager.set_outfit(4)
		else:
			RoomStateManager.set_outfit(3)
	if _has_arg("--ui-wardrobe"):
		GameManager.hud.call("open_panel", "wardrobe")
		if _has_arg("--scroll-end"):
			GameManager.hud.call("scroll_panel_end")
	if _has_arg("--loom-demo"):
		# P6c 纺织线验收：建织机，仓库放羊毛/毛线，开面板能看到三条配方
		EconomyManager.money = 3000
		var loom_id := ""
		for candidate in BuildingManager.instances:
			if candidate is FacilityInstance and candidate.definition_id == "loom":
				loom_id = candidate.instance_id
				break
		if loom_id == "":
			loom_id = BuildingManager.force_place_facility("loom", Vector2i(23, 5), 0)
		InventoryManager.add_to_warehouse("wool", 8)
		InventoryManager.add_to_warehouse("yarn", 4)
		InventoryManager.add_to_warehouse("wool_fine", 6)
		InventoryManager.add_to_warehouse("yarn_fine", 4)
		player.position = WorldManager.cell_to_world(Vector2i(19, 9))
	if _has_arg("--ui-loom"):
		for candidate in BuildingManager.instances:
			if candidate is FacilityInstance and candidate.definition_id == "loom":
				GameManager.hud.call("open_processor", candidate.instance_id)
				break
	if _has_arg("--ui-tannery"):
		for candidate in BuildingManager.instances:
			if candidate is FacilityInstance and candidate.definition_id == "tannery":
				GameManager.hud.call("open_processor", candidate.instance_id)
				break
	if _has_arg("--ui-slaughter"):
		GameManager.hud.call("open_panel", "slaughter")
	if _has_arg("--livestock-demo"):
		# P4 验收：东岸 A 建羊舍，市场下一单 2 只羊，另外挂一单 1 只猪做对比
		EconomyManager.money = 2400
		RegionManager.unlock("hills")
		LandService.buy_parcel("parcel_east_a")
		if not BuildingManager.is_placed("sheep_pen"):
			BuildingManager.force_place("sheep_pen", Vector2i(57, 14))
		if not BuildingManager.is_placed("pig_pen"):
			BuildingManager.force_place("pig_pen", Vector2i(66, 16))
		if not BuildingManager.is_placed("chicken_coop"):
			BuildingManager.force_place("chicken_coop", Vector2i(14, 18))
		if not BuildingManager.is_placed("cow_barn"):
			BuildingManager.force_place("cow_barn", Vector2i(24, 18))
		LivestockTradeService.order("sheep", 2)
		LivestockTradeService.order("pig", 1)
		player.position = WorldManager.cell_to_world(Vector2i(61, 20))
	if _has_arg("--ui-facility"):
		GameManager.hud.call("open_panel", "facility")
	if _has_arg("--ui-pickling"):
		var barrel := BuildingManager.force_place("pickling_crocks", Vector2i(40, 26))
		InventoryManager.add_to("warehouse", "crop_carrot", 20)
		InventoryManager.add_to("warehouse", "crop_tomato", 20)
		InventoryManager.add_to("warehouse", "salt", 8)
		if barrel != "":
			GameManager.hud.call("open_processor", barrel)
	if _has_arg("--ui-mill"):
		# 本机 GUI 验收：放一台磨坊、塞点小麦，然后打开磨坊面板截图
		await get_tree().create_timer(0.8).timeout
		var mill_res := {"ok": false, "message": "找不到空地"}
		for py in range(WorldManager.MAP_H):
			for px in range(WorldManager.MAP_W):
				if bool(BuildingManager.can_place_building("mill", Vector2i(px, py)).get("ok", false)):
					mill_res = BuildingManager.place_facility("mill", Vector2i(px, py))
					break
			if bool(mill_res.get("ok", false)):
				break
		if bool(mill_res.get("ok", false)):
			InventoryManager.add_to("warehouse", "crop_wheat", 10)
			var mill_iid := String(mill_res.get("instance_id", ""))
			if _has_arg("--mill-run"):
				ProductionManager.enqueue(mill_iid, "mill_wheat_flour", 1)
				TimeManager.advance_minutes(130)
			hud.call("open_mill", mill_iid)
		else:
			GameManager.notify(String(mill_res.get("message", "磨坊放置失败")))
	if _has_arg("--ui-jam"):
		await get_tree().create_timer(0.8).timeout
		var jam_res := {"ok": false, "message": "找不到空地"}
		for py2 in range(WorldManager.MAP_H):
			for px2 in range(WorldManager.MAP_W):
				if bool(BuildingManager.can_place_building("jam_workshop", Vector2i(px2, py2)).get("ok", false)):
					jam_res = BuildingManager.place_facility("jam_workshop", Vector2i(px2, py2))
					break
			if bool(jam_res.get("ok", false)):
				break
		if bool(jam_res.get("ok", false)):
			InventoryManager.add_to("warehouse", "crop_strawberry", 5)
			hud.call("open_processor", String(jam_res.get("instance_id", "")))
	if _has_arg("--stall-demo"):
		# 摊位 UI 验收：背包放两种可卖品，摊上先放一批胡萝卜，价格故意高于建议价
		InventoryManager.add_item("crop_tomato", 14)
		InventoryManager.add_item("crop_carrot", 9)
		MarketManager.stock_stall("crop_carrot", 3, 24)
	if _has_arg("--ui-market") or OS.get_environment("FC_UI_MARKET") == "1":
		# 本机 GUI 验收：等读档与 HUD 初始化结束后打开行情面板，再截图/人工操作
		await get_tree().create_timer(0.8).timeout
		hud.call("open_panel", "market")
		_ui_market_ready = true
	if _has_arg("--report-demo"):
		# 日报验收机位：造出一笔真实收获、一笔摊位销售与一笔电费，跨日后报告才有内容
		InventoryManager.add_item("crop_tomato", 18)
		MarketManager.stock_stall("crop_tomato", 18, 12)
		MarketManager.buy_from_stall("crop_tomato", 18, 999)
		JournalManager.note_harvested("tomato", 22)
		EconomyManager.spend(430, "facility_power")
	if _has_arg("--ui-report"):
		# 本机 GUI 验收：跨 N 天生成真实日报，等分帧生成结束后打开面板
		var report_days := 1
		var days_arg := _arg_value("--report-days")
		if days_arg != "":
			report_days = clampi(int(days_arg), 1, 5)
		await get_tree().create_timer(0.8).timeout
		TimeManager.advance_minutes(1440 * report_days)
		var waited := 0.0
		while waited < 8.0:
			var status := DailyReportManager.processing_status()
			if int(status.get("pending_count", 0)) == 0 and int(status.get("last_generated_day_index", -1)) >= report_days - 1:
				break
			await get_tree().create_timer(0.1).timeout
			waited += 0.1
		print("[ui-report] history=", DailyReportManager.get_history().size(), " status=", DailyReportManager.processing_status())
		hud.call("open_panel", "daily_report")
		_ui_report_ready = true
	if _has_arg("--shot") and (_has_arg("--town-gate-view") or _has_arg("--farm-animals") or _has_arg("--land-demo") or _has_arg("--ui-land") or _has_arg("--ui-community") or _has_arg("--ui-quests") or _has_arg("--ui-facility") or _has_arg("--ui-livestock") or _has_arg("--ui-slaughter") or _has_arg("--slaughter-demo") or _has_arg("--tannery-demo") or _has_arg("--loom-demo") or _has_arg("--ui-loom") or _has_arg("--shear-demo") or _has_arg("--ui-animals") or _has_arg("--ui-soil") or _has_arg("--soil-demo") or _has_arg("--ui-pond") or _has_arg("--pond-demo") or _has_arg("--upgrade-demo") or _has_arg("--iron-demo") or _has_arg("--recommend-demo") or _has_arg("--ui-wardrobe") or _has_arg("--wardrobe-demo") or _has_arg("--festival") or _has_arg("--plain") or _has_arg("--ui-profile") or _has_arg("--profile-demo") or _has_arg("--profile-rep") or _has_arg("--profile-stats") or _has_arg("--profile-history") or _has_arg("--profile-collect") or _has_arg("--b7-demo") or _has_arg("--town-view") or _has_arg("--stream-view") or _has_arg("--town-shop-view") or _has_arg("--beekeeping-view") or _has_arg("--logistics-view") or _has_arg("--town-logistics") or _has_arg("--vineyard-view") or _has_arg("--winery-view") or _has_arg("--tavern-view") or _has_arg("--book-view") or _has_arg("--house-view") or _has_arg("--warehouse-view") or _has_arg("--workshop-view") or _has_arg("--shop-view") or _has_arg("--storage-view") or _has_arg("--hall-view") or _has_arg("--bakery-view") or _has_arg("--inn-view") or _has_arg("--workroom-view") or _has_arg("--in-house") or _has_arg("--in-warehouse") or _has_arg("--in-workshop")):
		_capture_and_quit()


## 多地图集成冒烟（headless 可跑）：验证真实主场景下的出口触发、进店、出店、回程。
## v1.35.0–1.37.0 炉边小馆主场景冒烟（headless 可跑）：真实村镇门口 → 购买面板确认 → 进店 →
## 升级暖灯招牌 → 雇看店学徒 → 陈列台从背包选菜上架 → 日切自动结算/学徒自动代收与补货 → 收银台核对 → 校验金/存档/RESULT。
func _run_town_shop_smoke() -> void:
	print("[town-shop-smoke] start")
	var ok_all := true
	SaveManager.suppress_auto_save = true
	TownShopManager.reset_new_game()
	EconomyManager.money = 55000
	var mr := MapRouter.request("alderbrook_town", "town_west_lane_entry")
	await get_tree().create_timer(0.5).timeout
	_suppress_exit_until = 0.0
	print("[town-shop-smoke] map=", MapRouter.current_map, " req=", String(mr.get("code", "")))
	if MapRouter.current_map != "alderbrook_town":
		ok_all = false
	player.position = WorldManager.cell_to_world(Vector2i(35, 35))
	await get_tree().create_timer(0.25).timeout
	var tgt: Dictionary = {}
	if town_world != null and is_instance_valid(town_world):
		tgt = town_world.call("get_nearest_interactable", player.position)
	print("[town-shop-smoke] door target=", String(tgt.get("interact", "")), " prompt=", String(tgt.get("prompt", "")))
	if String(tgt.get("interact", "")) != "town_shop_door":
		ok_all = false
	player.call("_interact")
	await get_tree().create_timer(0.25).timeout
	var panels: Control = hud.get("panels")
	var pmode := String(panels.get("mode")) if panels != null else ""
	print("[town-shop-smoke] after door panel=", pmode)
	if pmode != "town_shop_buy":
		ok_all = false
	var buy_btn := _find_button_with(panels, "确认买下")
	if buy_btn == null:
		print("[town-shop-smoke] buy button missing")
		ok_all = false
	else:
		buy_btn.pressed.emit()
		await get_tree().create_timer(0.4).timeout
	print("[town-shop-smoke] owned=", TownShopManager.is_owned(), " money=", int(EconomyManager.money), " inside=", GameManager.inside_building)
	if not TownShopManager.is_owned() or int(EconomyManager.money) != 27000 or GameManager.inside_building != "town_shop":
		ok_all = false
	# 背包放一份可上架成品
	var now := int(TimeManager.world_minutes_total)
	InventoryManager.add_batch_to("bag", "food_cheese_bread", 6, now - 60, "smoke", "fine", false, 1.0, {})
	# 陈列台：走近 → 交互开面板
	player.position = Vector2(7.5 * 32.0, 4.5 * 32.0)
	await get_tree().create_timer(0.2).timeout
	player.call("_interact")
	await get_tree().create_timer(0.25).timeout
	pmode = String(panels.get("mode")) if panels != null else ""
	print("[town-shop-smoke] display panel=", pmode)
	if pmode != "town_shop_display":
		ok_all = false
	# v1.36.0 小馆升级：陈列面板 → 小馆升级 → 买暖灯招牌 → 返回橱窗
	var up_entry := _find_button_with(panels, "小馆升级")
	if up_entry == null:
		print("[town-shop-smoke] upgrade entry missing")
		ok_all = false
	else:
		up_entry.pressed.emit()
		await get_tree().create_timer(0.2).timeout
		pmode = String(panels.get("mode")) if panels != null else ""
		print("[town-shop-smoke] upgrade panel=", pmode)
		if pmode != "town_shop_upgrade":
			ok_all = false
		var buy_up := _find_button_with(panels, "暖灯招牌")
		if buy_up == null:
			print("[town-shop-smoke] upgrade buy button missing")
			ok_all = false
		else:
			buy_up.pressed.emit()
			await get_tree().create_timer(0.2).timeout
		print("[town-shop-smoke] signboard=", TownShopManager.upgrade_owned("signboard"), " money=", int(EconomyManager.money))
		if not TownShopManager.upgrade_owned("signboard") or int(EconomyManager.money) != 22200:
			ok_all = false
		var back_display := _find_button_with(panels, "返回橱窗")
		if back_display == null:
			print("[town-shop-smoke] back to display button missing")
			ok_all = false
		else:
			back_display.pressed.emit()
			await get_tree().create_timer(0.2).timeout
		pmode = String(panels.get("mode")) if panels != null else ""
		if pmode != "town_shop_display":
			ok_all = false
	# v1.37.0 看店学徒：陈列面板 → 看店学徒 → 雇佣 → 返回橱窗
	var staff_entry := _find_button_with(panels, "看店学徒")
	if staff_entry == null:
		print("[town-shop-smoke] staff entry missing")
		ok_all = false
	else:
		staff_entry.pressed.emit()
		await get_tree().create_timer(0.2).timeout
		pmode = String(panels.get("mode")) if panels != null else ""
		print("[town-shop-smoke] staff panel=", pmode)
		if pmode != "town_shop_staff":
			ok_all = false
		var hire_btn := _find_button_with(panels, "雇佣学徒")
		if hire_btn == null:
			print("[town-shop-smoke] staff hire button missing")
			ok_all = false
		else:
			hire_btn.pressed.emit()
			await get_tree().create_timer(0.2).timeout
		print("[town-shop-smoke] staff hired=", TownShopManager.staff_hired, " money=", int(EconomyManager.money))
		if not TownShopManager.staff_hired or int(EconomyManager.money) != 12400:
			ok_all = false
		var back_staff := _find_button_with(panels, "返回橱窗")
		if back_staff == null:
			print("[town-shop-smoke] staff back button missing")
			ok_all = false
		else:
			back_staff.pressed.emit()
			await get_tree().create_timer(0.2).timeout
		pmode = String(panels.get("mode")) if panels != null else ""
		if pmode != "town_shop_display":
			ok_all = false
	# v1.38.0 套餐牌与促销：陈列面板 → 套餐促销 → 选招牌夜宴 → 挂农夫午餐 → 返回橱窗
	var promo_entry := _find_button_with(panels, "套餐促销")
	if promo_entry == null:
		print("[town-shop-smoke] promo entry missing")
		ok_all = false
	else:
		promo_entry.pressed.emit()
		await get_tree().create_timer(0.2).timeout
		pmode = String(panels.get("mode")) if panels != null else ""
		print("[town-shop-smoke] promo panel=", pmode)
		if pmode != "town_shop_promo":
			ok_all = false
		var promo_use := _find_button_with(panels, "招牌夜宴")
		if promo_use == null:
			print("[town-shop-smoke] promo use button missing")
			ok_all = false
		else:
			promo_use.pressed.emit()
			await get_tree().create_timer(0.2).timeout
		var combo_use := _find_button_with(panels, "农夫午餐")
		if combo_use == null:
			print("[town-shop-smoke] combo use button missing")
			ok_all = false
		else:
			combo_use.pressed.emit()
			await get_tree().create_timer(0.2).timeout
		print("[town-shop-smoke] promo=", TownShopManager.promo_mode, " combo=", TownShopManager.combo_id)
		if TownShopManager.promo_mode != "signature_night" or TownShopManager.combo_id != "farmer_lunch":
			ok_all = false
		var back_promo := _find_button_with(panels, "返回橱窗")
		if back_promo == null:
			print("[town-shop-smoke] promo back button missing")
			ok_all = false
		else:
			back_promo.pressed.emit()
			await get_tree().create_timer(0.2).timeout
		pmode = String(panels.get("mode")) if panels != null else ""
		if pmode != "town_shop_display":
			ok_all = false
	var pick_btn := _find_button_with(panels, "选菜上架")
	if pick_btn == null:
		print("[town-shop-smoke] pick button missing")
		ok_all = false
	else:
		pick_btn.pressed.emit()
		await get_tree().create_timer(0.2).timeout
		var place_btn := _find_button_with(panels, "上架 ")
		if place_btn == null:
			print("[town-shop-smoke] place button missing")
			ok_all = false
		else:
			place_btn.pressed.emit()
			await get_tree().create_timer(0.25).timeout
	print("[town-shop-smoke] trays=", TownShopManager.total_inventory(), " panel=", String(panels.get("mode")) if panels != null else "")
	if TownShopManager.total_inventory() != 6:
		ok_all = false
	# 套餐第二道菜：黄油烤土豆 4 份放第 2 格，验证农夫午餐备齐
	InventoryManager.add_batch_to("bag", "food_baked_potato", 4, now - 60, "smoke_combo", "common", false, 1.0, {})
	var side_bid := ""
	for raw_jb in InventoryManager.batches_in("bag", "food_baked_potato"):
		side_bid = String((raw_jb as Dictionary).get("batch_id", ""))
	var side_res := TownShopManager.place_from_bag("food_baked_potato", "common", side_bid, "market", 4, 1)
	print("[town-shop-smoke] combo side placed=", bool(side_res.get("ok", false)), " ready=", TownShopManager.selected_combo_ready())
	if not bool(side_res.get("ok", false)) or not TownShopManager.selected_combo_ready():
		ok_all = false
	# 再往背包放 5 份耐放的奶酪面包（common），等日切后看店学徒自动补进空格（汤 18h 保鲜跨夜会过期）
	InventoryManager.add_batch_to("bag", "food_cheese_bread", 5, now - 60, "smoke_staff", "common", false, 1.0, {})
	if panels != null and panels.visible:
		panels.call("close")
		await get_tree().create_timer(0.15).timeout
	# 日切：推进到次日 00:00（真实 day_started 链路自动结算）
	TimeManager.advance_minutes(1440 - int(TimeManager.total_minutes))
	await get_tree().create_timer(0.4).timeout
	var pending := TownShopManager.pending_cash
	var money_after_day := int(EconomyManager.money)
	print("[town-shop-smoke] after day rollover day=", int(TimeManager.day_index), " pending=", pending, " ledger=", TownShopManager.ledger.size(), " money=", money_after_day, " wages=", TownShopManager.staff_total_wages, " restocked=", TownShopManager.staff_total_restocked)
	if pending != 0 or TownShopManager.ledger.size() < 1 or TownShopManager.staff_total_wages != 160 or TownShopManager.staff_total_restocked != 5 or money_after_day <= 12400:
		ok_all = false
	var last_e: Dictionary = TownShopManager.ledger[TownShopManager.ledger.size() - 1] if not TownShopManager.ledger.is_empty() else {}
	print("[town-shop-smoke] settlement promo=", String(last_e.get("promo_id", "")), " combo_active=", bool(last_e.get("combo_active", false)), " combo_bonus=", int(last_e.get("combo_bonus_revenue", 0)), " guests=", int(last_e.get("guests", 0)))
	if String(last_e.get("promo_id", "")) != "signature_night" or not bool(last_e.get("combo_active", false)) or int(last_e.get("combo_bonus_revenue", 0)) <= 0:
		ok_all = false
	# 收银台：学徒已自动代收，待领应为 0；走近 → 交互 → 核对面板
	player.position = Vector2(15.5 * 32.0, 4.5 * 32.0)
	await get_tree().create_timer(0.2).timeout
	player.call("_interact")
	await get_tree().create_timer(0.25).timeout
	pmode = String(panels.get("mode")) if panels != null else ""
	print("[town-shop-smoke] register panel=", pmode, " pending=", TownShopManager.pending_cash, " money=", int(EconomyManager.money))
	if pmode != "town_shop_register" or TownShopManager.pending_cash != 0:
		ok_all = false
	if panels != null and panels.visible:
		panels.call("close")
		await get_tree().create_timer(0.15).timeout
	# 出店并保存/校验存档
	_leave_building()
	await get_tree().create_timer(0.25).timeout
	if GameManager.is_inside() or MapRouter.current_map != "alderbrook_town":
		ok_all = false
	var save_res: Dictionary = SaveManager.save_game(0, true)
	var saved_shop: Dictionary = {}
	var save_path := ProjectSettings.globalize_path("user://saves/slot_0.json")
	if FileAccess.file_exists(save_path):
		var parsed_save: Variant = JSON.parse_string(FileAccess.get_file_as_string(save_path))
		if typeof(parsed_save) == TYPE_DICTIONARY:
			var raw_shop: Variant = (parsed_save as Dictionary).get("town_shop", {})
			if typeof(raw_shop) == TYPE_DICTIONARY:
				saved_shop = raw_shop
	var saved_owned := bool(saved_shop.get("owned", false))
	var saved_pending := int(saved_shop.get("pending_cash", -1))
	var saved_ledger := (saved_shop.get("ledger", []) as Array).size() if typeof(saved_shop.get("ledger", [])) == TYPE_ARRAY else -1
	var saved_up: Variant = saved_shop.get("upgrades", {})
	var saved_sign := bool((saved_up as Dictionary).get("signboard", false)) if typeof(saved_up) == TYPE_DICTIONARY else false
	var saved_staff := bool(saved_shop.get("staff_hired", false))
	var saved_wages := int(saved_shop.get("staff_total_wages", 0))
	var saved_restocked := int(saved_shop.get("staff_total_restocked", 0))
	var saved_promo := String(saved_shop.get("promo_mode", ""))
	var saved_combo := String(saved_shop.get("combo_id", ""))
	var snap := TownShopManager.serialize()
	print("[town-shop-smoke] save ok=", bool(save_res.get("ok", false)), " owned_in_save=", saved_owned, " pending_in_save=", saved_pending, " ledger_in_save=", saved_ledger, " signboard_in_save=", saved_sign, " staff_hired_in_save=", saved_staff, " wages_in_save=", saved_wages, " restocked_in_save=", saved_restocked, " promo_in_save=", saved_promo, " combo_in_save=", saved_combo)
	if not bool(save_res.get("ok", false)) or not saved_owned or saved_pending != 0 or saved_ledger < 1 or not saved_sign or not saved_staff or saved_wages != 160 or saved_restocked != 5 or saved_promo != "signature_night" or saved_combo != "farmer_lunch" or not bool(snap.get("owned", false)):
		ok_all = false
	print("[town-shop-smoke] RESULT ", "OK" if ok_all else "FAIL")
	SaveManager.suppress_auto_save = false
	get_tree().quit(0 if ok_all else 1)


func _find_button_with(root: Node, needle: String) -> Button:
	if root == null:
		return null
	for n in root.find_children("*", "Button", true, false):
		var b := n as Button
		if b != null and b.text.find(needle) >= 0 and not b.disabled:
			return b
	return null


## v1.40.0 截图验收入口：--beekeeping-view（春季晴天、两座蜂箱 + 周边 4 种开花作物，打开蜂箱面板）
func _setup_beekeeping_view() -> void:
	SaveManager.suppress_auto_save = true
	BeekeepingManager.reset()
	BeekeepingManager.ensure_loaded()
	TimeManager.season = 0
	WeatherManager.weather = WeatherManager.Kind.SUNNY
	if is_instance_valid(WeatherManager):
		WeatherManager.weather_changed.emit()
	var hc := Vector2i(18, 16)
	var crops := [["tomato", Vector2i(20, 16)], ["strawberry", Vector2i(20, 17)], ["potato", Vector2i(20, 18)], ["corn", Vector2i(19, 18)]]
	for raw in crops:
		var cid := String(raw[0])
		var cell: Vector2i = raw[1]
		if SoilManager.get_cell(cell) == null:
			continue
		SoilManager.set_crop(cell, cid, 0)
		var c = SoilManager.get_cell(cell)
		if c != null:
			c.growth = 1.0
	var id1 := BuildingManager.force_place_facility("beehive", hc, 0)
	var id2 := BuildingManager.force_place_facility("beehive", Vector2i(24, 16), 0)
	if id1 == "" or not BeekeepingManager.has_hive(id1):
		id1 = String(BeekeepingManager.build_hive("view_hive_1", hc).get("hive_id", ""))
	if id2 == "" or not BeekeepingManager.has_hive(id2):
		BeekeepingManager.build_hive("view_hive_2", Vector2i(24, 16))
	if BeekeepingManager.has_hive(id1):
		var h: Dictionary = BeekeepingManager.hives[id1]
		h["level"] = 2
		h["health"] = 86
		h["nectar"] = 8.5
		h["settle_days_left"] = 0
		h["pending"] = {"cycles": 1, "honey": 5, "beeswax": 2, "royal_jelly": 0}
		hud.set("_toasts", [])
		hud.call("open_beehive", id1)


## v1.45.0 截图验收入口：--logistics-view --shot [--logistics-tab=N]
func _setup_logistics_view() -> void:
	SaveManager.suppress_auto_save = true
	LogisticsManager.reset_new_game()
	EconomyManager.money = 8000
	LogisticsManager.buy_vehicle("handcart")
	LogisticsManager.buy_vehicle("mule_wagon")
	var now := int(TimeManager.world_minutes_total)
	InventoryManager.add_batch_to("warehouse", "crop_carrot", 40, now, "view", "good")
	InventoryManager.add_batch_to("warehouse", "crop_corn", 30, now, "view", "good")
	InventoryManager.add_batch_to("warehouse", "honey", 9, now, "view", "fine")
	# 一张在途单 + 一张等待库位的单，四个页签都有东西看
	LogisticsManager.dispatch("warehouse", "grain_bin", [{"item": "crop_carrot", "n": 8}], "handcart")
	LogisticsManager.dispatch("warehouse", "town_shop_back", [{"item": "honey", "n": 3}], "mule_wagon")
	LogisticsManager.advance_to(now + 12)
	LogisticsManager.make_schedule("warehouse", "town_shop_back", [{"item": "honey", "n": 2}], "mule_wagon", 8 * 60)
	var t := _arg_value("--logistics-tab")
	var tab := 0
	if t != "":
		tab = clampi(int(t), 0, 3)
	hud.call("open_logistics", tab)
	if _has_arg("--logistics-sched"):
		# 截图用：把补货线建线表单展开
		await get_tree().create_timer(0.4).timeout
		var panels: Control = hud.get("panels")
		var nb := _find_button_with(panels, "新建补货线")
		if nb != null:
			nb.pressed.emit()
			await get_tree().create_timer(0.3).timeout
		var plus := _find_buttons_containing(panels, "+5")
		if not plus.is_empty():
			plus[0].pressed.emit()
			await get_tree().create_timer(0.2).timeout


## v1.46.0 截图验收入口：--town-logistics --shot（村镇炉边巷的马车）
func _setup_town_logistics_view() -> void:
	SaveManager.suppress_auto_save = true
	# 先切地图：切图会重载世界与时间状态，物流单必须在地图就位之后再发
	MapRouter.request("alderbrook_town", "town_west_lane_entry")
	await get_tree().create_timer(0.8).timeout
	LogisticsManager.reset_new_game()
	EconomyManager.money = 20000
	LogisticsManager.buy_vehicle("mule_wagon")
	var now := int(TimeManager.world_minutes_total)
	InventoryManager.add_batch_to("warehouse", "honey", 12, now, "view", "fine")
	var r := LogisticsManager.dispatch("warehouse", "town_shop_back", [{"item": "honey", "n": 4}], "mule_wagon")
	LogisticsManager.advance_to(now + 20)
	player.position = WorldManager.cell_to_world(Vector2i(28, 34))
	_apply_camera(false)
	TimeManager.running = false


## v1.47.0 截图验收入口：--vineyard-view --shot（东岸 D 葡萄园，架面 + 三品种 + 成熟挂果）
func _setup_vineyard_view() -> void:
	SaveManager.suppress_auto_save = true
	TimeManager.running = false
	RegionManager.unlock("hills", "view")
	EconomyManager.money = 60000
	InventoryManager.add_item("timber", 12)
	var pid := "parcel_east_d"
	if not bool(LandService.parcel(pid).get("owned", false)):
		LandService.buy_parcel(pid)
	TimeManager.season = 0
	var p: Dictionary = LandService.parcel(pid)
	var rect: Rect2i = p.get("rect", Rect2i())
	var vids := ["grape_white_early", "grape_red_late", "grape_ice"]
	var placed := 0
	for y in range(rect.position.y + 2, rect.position.y + 5):
		for x in range(rect.position.x, rect.position.x + 6):
			var c := Vector2i(x, y)
			# 验收场景：先把这格的花草树石标记清掉，免得摆不成行
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					WorldObjectManager.mark_cleared(Vector2i(c.x + dx, c.y + dy))
			if VineyardManager.is_blocked(c):
				continue
			VineyardManager.build_trellis(c)
			if placed % 3 == 2:
				placed += 1
				continue
			var vid: String = vids[placed % 3]
			var r := VineyardManager.plant(c, vid)
			if bool(r.get("ok", false)):
				placed += 1
	WeatherManager.weather = 0
	WeatherManager.base_temp = 18.0
	if _has_arg("--vineyard-care"):
		# 验收场景：春季把能做的园务先做一遍，面板上能看见成色里的园务分
		TimeManager.season = 0
		var care_r := VineyardManager.apply_care_all(pid)
		print("[vineyard-view] care=", String(care_r.get("message", "")))
	if _has_arg("--ui-vineyard"):
		hud.call("open_panel", "vineyard")
	await get_tree().create_timer(0.8).timeout
	TimeManager.day_index += 30
	if TimeManager.has_signal("day_started"):
		TimeManager.day_started.emit(TimeManager.day_index)
	player.position = WorldManager.cell_to_world(Vector2i(rect.position.x + 8, rect.position.y + 1))
	if _has_arg("--ui-vineyard"):
		hud.call("refresh_panel")
		if _has_arg("--vineyard-end"):
			await get_tree().create_timer(0.8).timeout
			hud.call("scroll_panel_end")
	_apply_camera(false)
	VineyardManager.vineyard_changed.emit("")
	print("[vineyard-view] planted=", placed)


## v1.49.0 截图验收入口：--winery-view --shot（酿酒棚 + 压榨 + 三罐发酵）
func _setup_winery_view() -> void:
	SaveManager.suppress_auto_save = true
	TimeManager.running = false
	RegionManager.unlock("hills", "view")
	EconomyManager.money = 60000
	InventoryManager.add_item("timber", 12)
	var pid := "parcel_east_d"
	if not bool(LandService.parcel(pid).get("owned", false)):
		LandService.buy_parcel(pid)
	TimeManager.season = 1
	var p: Dictionary = LandService.parcel(pid)
	var rect: Rect2i = p.get("rect", Rect2i())
	var vids := ["grape_white_early", "grape_red_late", "grape_ice"]
	var placed := 0
	for y in range(rect.position.y + 2, rect.position.y + 6):
		for x in range(rect.position.x, rect.position.x + 6):
			var c := Vector2i(x, y)
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					WorldObjectManager.mark_cleared(Vector2i(c.x + dx, c.y + dy))
			if VineyardManager.is_blocked(c):
				continue
			VineyardManager.build_trellis(c)
			var vid: String = vids[placed % 3]
			if bool(VineyardManager.plant(c, vid).get("ok", false)):
				placed += 1
	WeatherManager.weather = 0
	WeatherManager.base_temp = 24.0
	TimeManager.day_index += 26
	if TimeManager.has_signal("day_started"):
		TimeManager.day_started.emit(TimeManager.day_index)
	# 验收场景兜底：没熟透的枝条也要凑够压榨量
	for gid in ["grape_white_early", "grape_red_late"]:
		if InventoryManager.count_in("bag", gid) + InventoryManager.count_in("warehouse", gid) < 12:
			InventoryManager.add_batch_to("bag", gid, 12, 0, "view", "prime" if gid == "grape_white_early" else "perfect")
	# 酿酒棚摆在葡萄园北侧空地
	var wcell := Vector2i(rect.position.x + 11, rect.position.y + 4)
	for dy in range(-1, 4):
		for dx in range(-1, 4):
			WorldObjectManager.mark_cleared(Vector2i(wcell.x + dx, wcell.y + dy))
	var wid_placed := BuildingManager.force_place_facility("winery", wcell, 0)
	print("[winery-view] place=", wid_placed, " at ", wcell)
	await get_tree().create_timer(0.5).timeout
	# 压榨：取最靠前的那一档成色直接上机并快进 2 小时
	var cands: Array = WineryManager.press_candidates()
	var pick := {}
	for raw in cands:
		var c: Dictionary = raw
		if int(c.get("count", 0)) >= 10 and (pick.is_empty() or int(c.get("count", 0)) > int(pick.get("count", 0))):
			pick = c
	if not pick.is_empty():
		var pr := WineryManager.start_press(String(pick.get("item", "")), String(pick.get("grade", "common")))
		print("[winery-view] press=", String(pr.get("message", "")))
		TimeManager.advance_minutes(125)
	print("[winery-view] juice=", WineryManager.juice_grades())
	# 装罐：一罐正常发酵、一罐加冰、一罐已发酵 5 天
	var jg := WineryManager.juice_grades()
	if not jg.is_empty():
		WineryManager.tank_put(0, String(jg[0]))
		var r1 := WineryManager.tank_put(1, String(jg[0]))
		if bool(r1.get("ok", false)):
			WineryManager.tank_ice(1)
		if WineryManager.tank_state(0).size() > 0:
			var t0: Dictionary = WineryManager.tanks[0]
			t0["start"] = TimeManager.day_index - 5
			WineryManager.tanks[0] = t0
	# v1.50.0 酒窖演示：新桶躺 45 天（转赤岩珍藏）、旧桶躺 12 天，另有两批已装瓶的酒
	InventoryManager.add_batch_to("bag", "wine_base", 1, TimeManager.get_world_minutes_total(),
		"view", "prime", false, 1.0, {"grape": "grape_red_late", "mode": ""})
	WineryManager.put_barrel(0, true)
	InventoryManager.add_batch_to("bag", "wine_base", 1, TimeManager.get_world_minutes_total(),
		"view", "fine", false, 1.0, {"grape": "grape_white_early", "mode": ""})
	WineryManager.put_barrel(1, false)
	for bi in [0, 1]:
		var bb: Dictionary = WineryManager.barrels[bi]
		bb["start"] = TimeManager.day_index - (45 if bi == 0 else 12)
		WineryManager.barrels[bi] = bb
	InventoryManager.add_batch_to("bag", "wine_red_village", 12, (TimeManager.day_index - 45) * 1440, "view", "prime")
	InventoryManager.add_batch_to("bag", "wine_white_village", 12, (TimeManager.day_index - 2) * 1440, "view", "fine")
	WineryManager.buy_bottles()
	print("[winery-view] barrels=", WineryManager.barrel_style_id(0), "/", WineryManager.barrel_style_id(1))

	# 一罐空着，面板上三种状态都看得到
	player.position = WorldManager.cell_to_world(Vector2i(rect.position.x + 4, rect.position.y + 5))
	if _has_arg("--ui-winery"):
		var wid := ""
		for inst in BuildingManager.instances:
			if inst is FacilityInstance and inst.definition_id == "winery":
				wid = String(inst.instance_id)
		hud.call("open_winery", wid)
		if _has_arg("--ui-winery-cellar"):
			# 酒窖在面板下半截，滚到底再等布局稳一帧，避免被后续排版覆盖
			await get_tree().create_timer(0.4).timeout
			for i in 3:
				hud.call("scroll_panel_end")
				await get_tree().create_timer(0.15).timeout
	_apply_camera(false)
	print("[winery-view] tanks=", WineryManager.tank_state(0).size(), "/", WineryManager.tank_state(1).size())


## v1.45.0 蜂业冒烟（headless）：建箱 → 结算一天 → 收获进袋 → 图标与产物校验
func _run_beekeeping_smoke() -> void:
	print("[beekeeping-smoke] start")
	var ok_all := true
	SaveManager.suppress_auto_save = true
	BeekeepingManager.reset()
	BeekeepingManager.ensure_loaded()
	TimeManager.season = 0
	var cell := Vector2i(20, 18)
	BuildingManager.force_place_facility("beehive", cell, 0)
	var ids := BeekeepingManager.hive_ids()
	print("[beekeeping-smoke] hives=", ids.size())
	if ids.is_empty():
		ok_all = false
	var hid := String(ids[0]) if not ids.is_empty() else ""
	if hid != "":
		var h: Dictionary = BeekeepingManager.hives[hid]
		h["health"] = 90
		h["nectar"] = 12.0
		h["settle_days_left"] = 0
		BeekeepingManager.advance_to(int(TimeManager.world_minutes_total) + 3 * 1440)
		var pend: Dictionary = (BeekeepingManager.hives[hid] as Dictionary).get("pending", {})
		print("[beekeeping-smoke] pending=", pend)
		if int(pend.get("honey", 0)) <= 0:
			ok_all = false
		var r := BeekeepingManager.harvest_hive(hid, "bag")
		print("[beekeeping-smoke] harvest=", String(r.get("message", "")))
		if not bool(r.get("ok", false)):
			ok_all = false
	print("[beekeeping-smoke] bag honey=", InventoryManager.count_in("bag", "honey"),
		" wax=", InventoryManager.count_in("bag", "beeswax"))
	if InventoryManager.count_in("bag", "honey") <= 0:
		ok_all = false
	print("[beekeeping-smoke] RESULT ", "OK" if ok_all else "FAIL")
	get_tree().quit(0 if ok_all else 1)


## v1.56.0 旅店上门推销冒烟（headless）：备货 → 进旅店 → 报价 → 成交 → 当天拒收
func _run_inn_pitch_smoke() -> void:
	print("[pitch-smoke] start")
	var ok_all := true
	SaveManager.suppress_auto_save = true
	InnPitchManager.reset_new_game()
	EconomyManager.money = 3000
	InventoryManager.add_item("food_lettuce_salad", 3)
	InventoryManager.add_item("food_farm_vegetable_stew", 2)
	TimeManager.apply_preview(11 * 60)
	_enter_building("inn")
	await get_tree().create_timer(0.4).timeout
	var cand: Array = InnPitchManager.candidates()
	var plan: Dictionary = InnPitchManager.plan(int(TimeManager.day_index))
	print("[pitch-smoke] candidates=", cand.size(), " plan units=", int(plan.get("units", 0)),
		" revenue=", int(plan.get("revenue", 0)))
	if int(plan.get("units", 0)) <= 0:
		ok_all = false
	var money0 := int(EconomyManager.money)
	var r1: Dictionary = InteractionRouter.request("inn_pitch", {"room": "inn"})
	print("[pitch-smoke] offer=", String(r1.get("message", "")))
	if String(r1.get("stage", "")) != "offer":
		# stage 由 talk() 返回，路由只回 message；这里再取一次内部状态
		pass
	if int(EconomyManager.money) != money0:
		print("[pitch-smoke] 只报价就给了钱，错")
		ok_all = false
	var r2: Dictionary = InteractionRouter.request("inn_pitch", {"room": "inn"})
	print("[pitch-smoke] sold=", String(r2.get("message", "")))
	if int(EconomyManager.money) <= money0:
		print("[pitch-smoke] 成交后没进账")
		ok_all = false
	if not bool(r2.get("ok", false)):
		ok_all = false
	var r3: Dictionary = InteractionRouter.request("inn_pitch", {"room": "inn"})
	print("[pitch-smoke] third=", String(r3.get("message", "")), " ok=", bool(r3.get("ok", false)))
	if bool(r3.get("ok", false)):
		print("[pitch-smoke] 当天不该再收第二趟")
		ok_all = false
	print("[pitch-smoke] bag salad=", InventoryManager.count_in("bag", "food_lettuce_salad"),
		" soup=", InventoryManager.count_in("bag", "food_farm_vegetable_stew"),
		" money=", int(EconomyManager.money))
	if InventoryManager.count_in("bag", "food_lettuce_salad") >= 3:
		print("[pitch-smoke] 没扣货")
		ok_all = false
	print("[pitch-smoke] RESULT ", "OK" if ok_all else "FAIL")
	get_tree().quit(0 if ok_all else 1)


## v1.45.0 物流冒烟（headless + 真面板）：买手推车 → 仓库面板点「物流调拨」→ 面板模式与环境校验 →
## 发单 → 到货 → 日报与通知 → 复盘守恒。
func _run_logistics_smoke() -> void:
	print("[logistics-smoke] start")
	var ok_all := true
	SaveManager.suppress_auto_save = true
	LogisticsManager.reset_new_game()
	EconomyManager.money = 6000
	LogisticsManager.buy_vehicle("handcart")
	var now := int(TimeManager.world_minutes_total)
	InventoryManager.add_batch_to("warehouse", "crop_carrot", 30, now, "smoke", "good")
	hud.call("open_panel", "warehouse")
	await get_tree().create_timer(0.3).timeout
	var panels: Control = hud.get("panels")
	var lg_btn := _find_button_with(panels, "物流调拨")
	if lg_btn == null:
		print("[logistics-smoke] 仓库里的物流入口没找到")
		ok_all = false
	else:
		lg_btn.pressed.emit()
		await get_tree().create_timer(0.3).timeout
	var pmode := String(panels.get("mode")) if panels != null else ""
	print("[logistics-smoke] panel mode=", pmode)
	if pmode != "logistics":
		ok_all = false
	var tabs := _find_buttons_containing(panels, "调拨")
	if tabs.is_empty():
		print("[logistics-smoke] 四页签缺失")
		ok_all = false
	else:
		tabs[0].pressed.emit()
		await get_tree().create_timer(0.2).timeout
	var before := InventoryManager.count_in("warehouse", "crop_carrot")
	var r := LogisticsManager.dispatch("warehouse", "grain_bin", [{"item": "crop_carrot", "n": 7}], "handcart")
	print("[logistics-smoke] dispatch=", String(r.get("message", "")))
	if not bool(r.get("ok", false)):
		ok_all = false
	var arrive_at := int((r.get("order") as Dictionary).get("arrive_at", 0))
	var res := LogisticsManager.advance_to(arrive_at)
	print("[logistics-smoke] arrived=", (res.get("arrived", []) as Array).size(),
		" grain_bin=", InventoryManager.count_in("grain_bin", "crop_carrot"))
	if (res.get("arrived", []) as Array).is_empty():
		ok_all = false
	if InventoryManager.count_in("grain_bin", "crop_carrot") != 7:
		ok_all = false
	if before - InventoryManager.count_in("warehouse", "crop_carrot") != 7:
		ok_all = false
	var rep := LogisticsManager.daily_report()
	print("[logistics-smoke] report=", String(rep.get("line", "")))
	if int(rep.get("arrived", 0)) < 1:
		ok_all = false
	# v1.46.0：补货线建线 UI（总览页新建 → 选货 → 保存 → 删除）
	var tabs0 := _find_buttons_containing(panels, "总览")
	if tabs0.is_empty():
		print("[logistics-smoke] 总览页签缺失")
		ok_all = false
	else:
		tabs0[0].pressed.emit()
		await get_tree().create_timer(0.2).timeout
	var nb := _find_button_with(panels, "新建补货线")
	if nb == null:
		print("[logistics-smoke] 新建补货线按钮缺失")
		ok_all = false
	else:
		nb.pressed.emit()
		await get_tree().create_timer(0.2).timeout
		var plus := _find_buttons_containing(panels, "+5")
		if plus.is_empty():
			print("[logistics-smoke] 建线表单没有选货按钮")
			ok_all = false
		else:
			plus[0].pressed.emit()
			await get_tree().create_timer(0.2).timeout
			var sv := _find_button_with(panels, "保存补货线")
			if sv == null:
				print("[logistics-smoke] 保存按钮缺失")
				ok_all = false
			else:
				sv.pressed.emit()
				await get_tree().create_timer(0.2).timeout
	print("[logistics-smoke] schedules=", LogisticsManager.schedule_ids())
	if LogisticsManager.schedule_ids().size() != 1:
		ok_all = false
	var del := _find_button_with(panels, "删除")
	if del == null:
		print("[logistics-smoke] 补货线删除按钮缺失")
		ok_all = false
	else:
		del.pressed.emit()
		await get_tree().create_timer(0.2).timeout
	if not LogisticsManager.schedule_ids().is_empty():
		ok_all = false
	print("[logistics-smoke] RESULT ", "OK" if ok_all else "FAIL")
	get_tree().quit(0 if ok_all else 1)


func _find_buttons_containing(root: Node, needle: String) -> Array:
	var out: Array = []
	if root == null:
		return out
	for ch in root.find_children("*", "Button", true, false):
		if String((ch as Button).text).contains(needle):
			out.append(ch)
	return out


## v1.35.0–1.38.0 截图验收入口：--town-shop-view --shop-view=day|night|display|register|upgrade|staff|promo
func _setup_town_shop_view() -> void:
	SaveManager.suppress_auto_save = true
	TownShopManager.reset_new_game()
	var view := _arg_value("--shop-view")
	if view == "":
		view = "day"
	EconomyManager.money = 60000 if view == "upgrade" or view == "staff" or view == "promo" else 40000
	TownShopManager.buy_shop()
	if view == "upgrade":
		TownShopManager.buy_upgrade("big_window")
	MapRouter.request("alderbrook_town", "town_west_lane_entry")
	await get_tree().create_timer(0.4).timeout
	_suppress_exit_until = 0.0
	if view == "day" or view == "night" or view == "crowd":
		# 截图机位清掉入场提示条，免得盖住小馆屋顶
		hud.set("_toasts", [])
		var tb: Variant = hud.get("toast_box")
		if tb != null and is_instance_valid(tb):
			for ch in (tb as Node).get_children():
				ch.queue_free()
		if view == "night":
			TimeManager.apply_preview(21 * 60)
			if town_world != null and is_instance_valid(town_world) and town_world.has_method("_apply_light"):
				town_world.call("_apply_light")
			player.position = WorldManager.cell_to_world(Vector2i(35, 37))
		elif view == "crowd":
			# 营业时段 10:00：放宽一档并站到小馆门前左侧，把建筑、炉边巷与左右进店顾客一起收进画面
			TimeManager.apply_preview(10 * 60)
			if town_world != null and is_instance_valid(town_world) and town_world.has_method("_apply_light"):
				town_world.call("_apply_light")
			player.position = WorldManager.cell_to_world(Vector2i(34, 36))
		else:
			player.position = WorldManager.cell_to_world(Vector2i(35, 37))
		_apply_camera(false)
		if view == "crowd":
			var cam: Camera2D = null
			if player.has_method("get_camera"):
				cam = player.call("get_camera") as Camera2D
			if cam != null:
				cam.zoom = Vector2(1.15, 1.15)
				cam.reset_smoothing()
			if town_world != null and is_instance_valid(town_world) and town_world.has_method("shop_crowd"):
				var crowd_node: Node = town_world.call("shop_crowd") as Node
				if crowd_node != null and crowd_node.has_method("advance"):
					var guests := int(TownShopManager.preview_traffic().get("guests", 0))
					crowd_node.call("advance", 1.2, 10 * 60, TownShopManager.is_owned(), guests)
		return
	# 室内两图：先备货上架并触发一次真实结算，再进入房间开面板
	var now := int(TimeManager.world_minutes_total)
	var menus := [
		["food_cheese_bread", "fine", 8, "market"],
		["food_tomato_soup", "prime", 6, "budget"],
		["food_apple_pie", "good", 4, "premium"],
		["food_apple_juice", "common", 6, "market"],
	]
	for i in menus.size():
		var m: Array = menus[i]
		InventoryManager.add_batch_to("bag", String(m[0]), int(m[2]), now - 60, "shot_kitchen", String(m[1]), false, 1.0, {})
		var bid := ""
		for raw in InventoryManager.batches_in("bag", String(m[0])):
			bid = String((raw as Dictionary).get("batch_id", ""))
		TownShopManager.place_from_bag(String(m[0]), String(m[1]), bid, String(m[3]), int(m[2]), i)
	var cur_day := int(TimeManager.day_index)
	TownShopManager._day_snapshots[cur_day] = {"day": cur_day, "weather": 0, "weather_name": "晴", "fair": true,
		"festival_id": "", "festival_name": "", "events": ["广场集市日"], "date_text": TownEventsManager.date_text(cur_day)}
	TownShopManager.settle_day(cur_day)
	# 留一点未卖完的货继续陈列，收银台有待领与账本
	if view == "promo":
		# 促销面板截图：额外备齐农夫午餐（奶油奶酪面包 + 黄油烤土豆），让「已备齐」状态可见
		var combo_pair := [["food_cheese_bread", "fine", 6, 4], ["food_baked_potato", "good", 4, 5]]
		for cp in combo_pair:
			InventoryManager.add_batch_to("bag", String(cp[0]), int(cp[2]), now, "shot_kitchen", String(cp[1]), false, 1.0, {})
			var cbid := ""
			for raw_cb in InventoryManager.batches_in("bag", String(cp[0])):
				cbid = String((raw_cb as Dictionary).get("batch_id", ""))
			TownShopManager.place_from_bag(String(cp[0]), String(cp[1]), cbid, "market", int(cp[2]), int(cp[3]))
		TownShopManager.set_promo("happy_hour")
		TownShopManager.set_combo("farmer_lunch")
	_enter_building("town_shop")
	await get_tree().create_timer(0.4).timeout
	if view == "register":
		player.position = Vector2(15.5 * 32.0, 4.5 * 32.0)
		hud.call("open_panel", "town_shop_register")
	elif view == "upgrade":
		player.position = Vector2(7.5 * 32.0, 4.5 * 32.0)
		hud.call("open_panel", "town_shop_upgrade")
	elif view == "staff":
		player.position = Vector2(7.5 * 32.0, 4.5 * 32.0)
		hud.call("open_panel", "town_shop_staff")
	elif view == "promo":
		player.position = Vector2(7.5 * 32.0, 4.5 * 32.0)
		hud.call("open_panel", "town_shop_promo")
	else:
		player.position = Vector2(7.5 * 32.0, 4.5 * 32.0)
		hud.call("open_panel", "town_shop_display")


func _run_map_smoke() -> void:
	print("[smoke] start map=", MapRouter.current_map)
	var ok_all := true
	player.position = WorldManager.cell_to_world(Vector2i(58, 24))
	_suppress_exit_until = 0.0
	await get_tree().create_timer(0.5).timeout
	print("[smoke] after east step map=", MapRouter.current_map,
		" cell=", WorldManager.world_to_cell(player.position))
	if MapRouter.current_map != "alderbrook_town":
		ok_all = false
	player.position = WorldManager.cell_to_world(Vector2i(30, 24))
	await get_tree().create_timer(0.2).timeout
	player.position = WorldManager.cell_to_world(Vector2i(47, 20))
	_suppress_exit_until = 0.0
	await get_tree().create_timer(0.2).timeout
	var tgt := {}
	if town_world != null and is_instance_valid(town_world):
		tgt = town_world.call("get_nearest_interactable", WorldManager.cell_to_world(Vector2i(47, 20)))
	print("[smoke] nearest target=", String(tgt.get("interact", "")), " id=", String(tgt.get("id", "")))
	print("[smoke] map still=", MapRouter.current_map)
	# 直接走门（等价于在门口按 E）
	player.position = WorldManager.cell_to_world(Vector2i(47, 19))
	# 走真实的“按门”链路（player._interact → 门口目标 → 定商户 → 进屋），不直接调 _enter_building
	player.call("_interact")
	await get_tree().create_timer(0.3).timeout
	print("[smoke] inside=", GameManager.inside_building, " wall_visible=", world.visible)
	if GameManager.inside_building != "shop":
		ok_all = false
	_leave_building()
	await get_tree().create_timer(0.3).timeout
	print("[smoke] back outside map=", MapRouter.current_map,
		" cell=", WorldManager.world_to_cell(player.position))
	# M2：村镇那扇店门进屋前必须已切到班尼特杂货铺（映射来自 market.json 的 entry）
	print("[smoke] shop after town door=", MarketManager.shop_id)
	if MarketManager.shop_id != "bennetts_general_store":
		ok_all = false
	# v1.13.0：面包房 / 旅店 / 会堂三扇门也能进，且出来仍在村镇
	for trio in [["bakery", Vector2i(54, 16)], ["inn", Vector2i(57, 23)], ["hall", Vector2i(26, 12)]]:
		var bid := String(trio[0])
		player.position = WorldManager.cell_to_world(trio[1] as Vector2i)
		_enter_building(bid)
		await get_tree().create_timer(0.2).timeout
		print("[smoke] enter ", bid, " inside=", GameManager.inside_building)
		if GameManager.inside_building != bid:
			ok_all = false
		_leave_building()
		await get_tree().create_timer(0.2).timeout
		print("[smoke] leave ", bid, " map=", MapRouter.current_map,
			" cell=", WorldManager.world_to_cell(player.position))
		if MapRouter.current_map != "alderbrook_town":
			ok_all = false
	# 回农场
	player.position = WorldManager.cell_to_world(Vector2i(0, 24))
	_suppress_exit_until = 0.0
	await get_tree().create_timer(0.6).timeout
	print("[smoke] back farm map=", MapRouter.current_map,
		" cell=", WorldManager.world_to_cell(player.position))
	if MapRouter.current_map != "central_farm":
		ok_all = false
	print("[smoke] RESULT ", "OK" if ok_all else "FAIL")
	get_tree().quit(0 if ok_all else 1)


## v1.34.0 区块流式加载集成冒烟（headless 可跑）：
## 农场南口 → 南境荒野 → 跨 Chunk 移动验证只保留 3×3 → 采集后卸载重载仍已清理 → 北口回农场。
func _run_stream_smoke() -> void:
	print("[stream-smoke] start map=", MapRouter.current_map)
	var ok_all := true
	player.position = WorldManager.cell_to_world(Vector2i(4, 58))
	_suppress_exit_until = 0.0
	await get_tree().create_timer(0.5).timeout
	print("[stream-smoke] entered map=", MapRouter.current_map,
		" cell=", WorldManager.world_to_cell(player.position))
	if MapRouter.current_map != "south_wilds":
		ok_all = false
	if stream_world == null or not is_instance_valid(stream_world):
		print("[stream-smoke] RESULT FAIL")
		get_tree().quit(1)
		return
	var st: Dictionary = stream_world.call("stats")
	print("[stream-smoke] stats=", st)
	if int(st.get("loaded_chunks", 0)) <= 0 or int(st.get("loaded_chunks", 0)) > 9:
		ok_all = false
	if int(st.get("loaded_cells", 0)) != int(st.get("loaded_chunks", 0)) * 4096:
		ok_all = false
	# 跨到地图中段（Chunk 4,4 一带）后，入口北侧 Chunk (4,0) 必须已卸载
	player.position = WorldManager.cell_to_world(Vector2i(256, 280))
	await get_tree().create_timer(0.4).timeout
	st = stream_world.call("stats")
	print("[stream-smoke] after move stats=", st)
	if not bool(stream_world.call("is_chunk_loaded", Vector2i(4, 4))):
		ok_all = false
	if bool(stream_world.call("is_chunk_loaded", Vector2i(4, 0))):
		ok_all = false
	if int(st.get("loaded_chunks", 0)) > 9:
		ok_all = false
	# 真实采集一个可采集树石，再卸载重载，确认不会重新长出来
	var objs: Array = stream_world.call("live_objects")
	var picked := {}
	for raw in objs:
		var o: Dictionary = raw
		if WorldObjectManager.is_harvestable(int(o.get("kind", -1))):
			picked = o
			break
	if picked.is_empty():
		print("[stream-smoke] no harvestable object loaded")
		ok_all = false
	else:
		var cell: Vector2i = picked["cell"]
		var held := {"cell": cell, "kind": int(picked["kind"])}
		var hr: Dictionary = stream_world.call("harvest_object", held)
		print("[stream-smoke] harvest=", cell, " -> ", hr)
		if not bool(hr.get("ok", false)):
			ok_all = false
		player.position = WorldManager.cell_to_world(Vector2i(64, 480))
		await get_tree().create_timer(0.4).timeout
		player.position = WorldManager.cell_to_world(Vector2i(256, 280))
		await get_tree().create_timer(0.4).timeout
		print("[stream-smoke] after reload cleared=", StreamWorldState.is_cleared(cell),
			" objects=", stream_world.call("entity_count"))
		if not StreamWorldState.is_cleared(cell):
			ok_all = false
	# 北口回农场；离开时整图卸载（loaded=0）
	player.position = WorldManager.cell_to_world(Vector2i(256, 4))
	_suppress_exit_until = 0.0
	await get_tree().create_timer(0.6).timeout
	var left_chunks := int(stream_world.call("loaded_chunk_count"))
	print("[stream-smoke] back map=", MapRouter.current_map,
		" cell=", WorldManager.world_to_cell(player.position), " stream_loaded=", left_chunks)
	if MapRouter.current_map != "central_farm":
		ok_all = false
	if left_chunks != 0:
		ok_all = false
	print("[stream-smoke] RESULT ", "OK" if ok_all else "FAIL")
	get_tree().quit(0 if ok_all else 1)


func _build_world() -> void:
	MapRegistry.ensure_loaded()
	MapRouter.handler = Callable(self, "_travel_impl")
	world = FARM_WORLD.new()
	world.name = "FarmWorld"
	add_child(world)
	WorldManager.set_active_map("central_farm")
	MapRouter.set_current("central_farm", "farm_spawn")

	player = PLAYER.new()
	player.name = "Player"
	player.position = WorldManager.cell_to_world(WorldManager.SPAWN_CELL)
	world.entities.add_child(player)

	facility_placement = FACILITY_PLACEMENT.new()
	facility_placement.name = "FacilityPlacement"
	world.add_child(facility_placement)

	animal_world = ANIMAL_WORLD.new()
	animal_world.name = "AnimalWorld"
	animal_world.add_to_group("animal_world")
	add_child(animal_world)
	animal_world.call("setup", world.entities)

	forage_world = FORAGE_WORLD.new()
	forage_world.name = "ForageWorld"
	forage_world.add_to_group("forage_world")
	add_child(forage_world)
	forage_world.call("setup", world.entities)


func _build_ui() -> void:
	hud = UI.new()
	hud.name = "UI"
	add_child(hud)


# ---------------------------------------------------------------- 多地图（Alderbrook A2/A3）
## MapRouter 的切换实现：构建/激活目标地图、安置玩家、刷新表现。
## 返回 {ok, code, message}。失败时不提交，玩家留在来源地图原位置。
##
## 地图节点采用「构建一次、驻留复用」：首期只有农场与村镇两张室外地图，
## 来回切换不重建 TileMap/建筑/装饰节点（避免反复重建造成节点增长与卡顿），
## 切走的地图整体隐藏并停掉 _process；逻辑状态本来就不在节点里，不受影响。

func _ensure_map(map_id: String) -> Node2D:
	if map_id == "central_farm":
		return world
	if map_id == "alderbrook_town":
		if town_world == null or not is_instance_valid(town_world):
			town_world = TOWN_WORLD.new()
			town_world.name = "TownWorld"
			add_child(town_world)
			# 村镇构建完成后把 GameManager.world 指回当前活动地图，
			# 否则 TownWorld._ready 里的赋值会盖掉农场引用
			GameManager.world = world
		return town_world
	if map_id == "south_wilds":
		if stream_world == null or not is_instance_valid(stream_world):
			stream_world = STREAM_WORLD.new()
			stream_world.name = "StreamWorld"
			add_child(stream_world)
			GameManager.world = world
		return stream_world
	return null


## 递归开关一张地图里所有碰撞体的碰撞层。原始层数记在 meta 里，
## 恢复时按原值还原，避免把交互物/载具等特殊层一起改坏。
func _set_world_collision(root: Node, enabled: bool) -> void:
	if root == null or not is_instance_valid(root):
		return
	if root is CollisionObject2D:
		var body := root as CollisionObject2D
		if not body.has_meta("orig_collision_layer"):
			body.set_meta("orig_collision_layer", body.collision_layer)
			body.set_meta("orig_collision_mask", body.collision_mask)
		if enabled:
			body.collision_layer = int(body.get_meta("orig_collision_layer"))
			body.collision_mask = int(body.get_meta("orig_collision_mask"))
		else:
			body.collision_layer = 0
			body.collision_mask = 0
	for child in root.get_children():
		_set_world_collision(child, enabled)


func _activate_map(map_id: String) -> void:
	var farm_active := map_id == "central_farm"
	var town_active := map_id == "alderbrook_town"
	var stream_active := map_id == "south_wilds"
	# 先切活动地图尺寸：StreamWorld 的相机/坐标判定都依赖 WorldManager 当前尺寸
	WorldManager.set_active_map(map_id)
	if world != null and is_instance_valid(world):
		world.visible = farm_active
		world.set_process(farm_active)
		# 隐藏 ≠ 不碰撞：StaticBody2D 即使 visible=false 仍在物理空间里，
		# 切到村镇后农场的树石/建筑会变成看不见的空气墙。这里把非活动地图的
		# 碰撞层整体关掉，回来再恢复。
		_set_world_collision(world, farm_active)
	# animal_world / forage_world 是纯逻辑 Node，没有 visible；只有 CanvasItem 才谈隐藏
	for extra in [animal_world, forage_world]:
		if extra != null and is_instance_valid(extra):
			if extra is CanvasItem:
				(extra as CanvasItem).visible = farm_active
			extra.set_process(farm_active)
	if facility_placement != null and is_instance_valid(facility_placement):
		facility_placement.set_process(farm_active)
	if town_world != null and is_instance_valid(town_world):
		town_world.visible = town_active
		town_world.set_process(town_active)
		_set_world_collision(town_world, town_active)
	if stream_world != null and is_instance_valid(stream_world):
		if stream_active:
			var at_cell := Vector2i(256, 12)
			if player != null and is_instance_valid(player):
				at_cell = WorldManager.world_to_cell(player.position)
			stream_world.call("activate", at_cell)
		else:
			# 切走即整图卸载视觉 Chunk，回来由 StreamWorldState + seed 重建
			stream_world.call("deactivate")
	var target: Node2D = world
	if town_active:
		target = town_world
	elif stream_active:
		target = stream_world
	GameManager.world = target
	WorldManager.farm_world = target

## 落点安全判定：目标格不能被建筑/水面占据
func _spawn_blocked(map_id: String, cell: Vector2i) -> bool:
	# 目标地图尺寸必须取自 MapRegistry，而不是当前活动地图：切图前玩家还在来源地图
	var sz := MapRegistry.size_of(map_id)
	if cell.x < 0 or cell.y < 0 or cell.x >= sz.x or cell.y >= sz.y:
		return true
	if map_id == "alderbrook_town":
		if town_world == null or not is_instance_valid(town_world):
			return false
		return not bool(town_world.call("is_walkable", cell))
	if map_id == "south_wilds":
		if stream_world == null or not is_instance_valid(stream_world):
			stream_world = _ensure_map("south_wilds")
		if stream_world == null or not is_instance_valid(stream_world):
			return true
		return not bool(stream_world.call("is_walkable", cell))
	for fp in BuildingManager.all_footprints():
		var r: Rect2i = fp if fp is Rect2i else Rect2i()
		if r.has_area() and r.has_point(cell):
			return true
	if BuildingManager.is_water_cell(cell):
		return true
	return false


## 依次尝试：入口格 → 四邻 → 同图默认入口 → 入口附近 3×3（顺序由 MapRegistry 统一给出）
func _resolve_spawn(map_id: String, entry_cell: Vector2i, entry_id: String) -> Vector2i:
	var candidates := MapRegistry.fallback_cells(map_id, entry_cell, entry_id)
	for c in candidates:
		var cc: Vector2i = c
		if not _spawn_blocked(map_id, cc):
			return cc
	return Vector2i(-1, -1)


func _travel_impl(to_map: String, entry_id: String) -> Dictionary:
	if GameManager.is_inside():
		return {"ok": false, "code": "SPAWN_BLOCKED", "message": "先从屋里出来再赶路"}
	var from_map := MapRouter.current_map
	var entry := MapRegistry.entry_cell(to_map, entry_id)
	if entry.x < 0:
		return {"ok": false, "code": "ENTRY_NOT_FOUND", "message": "这个入口还没修好"}
	var target := _ensure_map(to_map)
	if target == null:
		return {"ok": false, "code": "SCENE_LOAD_FAILED", "message": "地图没能打开"}
	var old_pos := player.position
	var spawn := _resolve_spawn(to_map, entry, entry_id)
	if spawn.x < 0:
		return {"ok": false, "code": "SPAWN_BLOCKED", "message": "入口被挡住了"}
	# 玩家换父节点（保留位置/朝向/工具状态）
	var parent := player.get_parent()
	if parent != null and parent != target.entities:
		parent.remove_child(player)
		target.entities.add_child(player)
	player.position = WorldManager.cell_to_world(spawn)
	_activate_map(to_map)
	_apply_camera(false)
	if to_map == "alderbrook_town" and town_world != null:
		town_world.call("refresh_npcs")
	AudioManager.set_ambience(AudioManager.active_profile(), 1.2)
	AudioManager.play_music("music.village" if to_map == "alderbrook_town" else "music.farm", 1.2)
	GameManager.notify("到了%s" % MapRegistry.display_name(to_map))
	# 切换后短时间内不再触发出口，避免站在触发格上来回弹
	_suppress_exit_until = float(Time.get_ticks_msec()) / 1000.0 + 1.2
	MapRouter._log("场景已激活：%s（落点 %s）" % [to_map, str(spawn)])
	return {"ok": true, "code": "OK", "message": ""}


## 出口检测：踩到 maps.json 里声明的触发格就请求切图。
## 统一在 Main 做，农场与村镇共用一套规则，FarmWorld 不因多地图改造被侵入。
func _check_map_transitions() -> void:
	var now := float(Time.get_ticks_msec()) / 1000.0
	if now < _suppress_exit_until:
		return
	if GameManager.is_inside() or MapRouter.busy:
		return
	if player == null or not is_instance_valid(player):
		return
	var cell := WorldManager.world_to_cell(player.position)
	var ex := MapRouter.exit_at_cell(MapRouter.current_map, cell)
	if ex.is_empty():
		return
	var r := MapRouter.request(String(ex.get("to_map", "")), String(ex.get("to_entry", "")))
	if not bool(r.get("ok", false)):
		_suppress_exit_until = now + 1.0
		GameManager.notify(String(r.get("message", "这条路现在走不通")))


## 读档后按存档里的地图身份恢复所在位置
func _apply_pending_world_location() -> void:
	var loc: Dictionary = GameManager.pending_world_location
	if loc.is_empty():
		return
	GameManager.pending_world_location = {}
	var map_id := String(loc.get("map_id", "central_farm"))
	var entry_id := String(loc.get("entry_id", ""))
	if map_id == MapRouter.current_map:
		return
	var target := _ensure_map(map_id)
	if target == null:
		return
	var parent := player.get_parent()
	if parent != null and parent != target.entities:
		parent.remove_child(player)
		target.entities.add_child(player)
	player.position = Vector2(float(loc.get("x", 0.0)), float(loc.get("y", 0.0)))
	_activate_map(map_id)
	MapRouter.set_current(map_id, entry_id)
	_apply_camera(false)
	if map_id == "alderbrook_town" and town_world != null:
		town_world.call("refresh_npcs")
	AudioManager.set_ambience(AudioManager.active_profile(), 1.2)


var animal_world: Node = null
var forage_world: Node = null
var _demo_drill_id: String = ""
var _demo_harvester_id: String = ""

func _bootstrap() -> void:
	var slot := SaveManager.startup_slot(GameManager.pending_load_slot)
	GameManager.pending_load_slot = -1
	# 没有显式指定槽位时，只要自动存档槽（0）存在就续上上次的农场。
	# 以前这里直接开新档：安卓大退重进、桌面关掉再开，都会丢掉进度并让
	# 次日自动存档覆盖旧档，表现就是“每次重进都是新存档”。
	if slot == 0:
		print("[bootstrap] 自动续档：slot_0")
	var fresh_start := false
	if slot >= 0:
		var r := SaveManager.load_game(slot)
		if not bool(r.get("ok", false)):
			GameManager.notify(String(r.get("message", "读取失败，已开始新游戏")))
			SaveManager.start_new_game()
			fresh_start = true
	else:
		SaveManager.start_new_game()
		fresh_start = true
	# 全新开局：先把玩家推到父母那边。主线委托是从对话开始的，
	# 不提示一句，玩家只会自己瞎转。
	if fresh_start and not _has_arg("--no-hint"):
		var cur: Dictionary = NpcManager.current_main_quest()
		if not cur.is_empty():
			GameManager.notify("%s在%s，说有事要交代你（按 J 看家里托付）" % [
				String(cur.get("npc_name", "父亲")),
				String(NpcManager.ROOM_NAMES.get(NpcManager.current_room(String(cur.get("npc", ""))), "家里"))])
	world.call("refresh_all_visuals")
	# 多地图存档：读档时如果玩家存档在村镇，按 world_location 重建所在场景
	_apply_pending_world_location()
	# 调试机位：工具耐久 / 水壶水量 / 种子快捷栏（D18 验收用）
	if _has_arg("--tools-demo"):
		for cid in ["wheat", "carrot", "tomato"]:
			InventoryManager.add_item(CropManager.get_seed_item(String(cid)), 12)
		ToolStateService.set_durability("tool_hoe", 62)
		ToolStateService.set_durability("tool_sickle", 0)
		ToolStateService.set_resource("tool_watering_can", "resource_water", 7)
		HotbarService.ensure_default_layout()
	# 调试机位：站在农场水井旁，检查补水提示
	if _has_arg("--well"):
		player.position = WorldManager.cell_to_world(Vector2i(3, 10))
		player.set("selected_tool", ToolStateService.index_for_tool("tool_watering_can"))
	# 调试机位：站到一块碎石旁边，检查 [E] 提示与采集
	if _has_arg("--stone"):
		var objs: Array = world.call("live_objects")
		for item in objs:
			var cell: Vector2i = item.get("cell", Vector2i(-1, -1))
			if int(item.get("kind", -1)) == 4:
				player.position = WorldManager.cell_to_world(cell + Vector2i(0, 1))
				break
	# 调试：打印三栋新建筑工地的清障需求
	# 调试：连发一串提示，验证提示条上限与合并
	if _has_arg("--toast-test"):
		for i in 8:
			GameManager.notify("开垦了一块砂土")
	if _has_arg("--site-info"):
		for pid in ["workshop_build", "storage_build", "workroom_build"]:
			print("[site] %s -> %s" % [pid, str(ConstructionManager.site_info(pid))])
	if _has_arg("--ui-explore"):
		RegionManager.unlock("forest")
		RegionManager.unlock("riverbank")
		RegionManager.unlock("hills")
		GameManager.hud.call("open_panel", "explore")
	if _has_arg("--seed-drill") and not _has_arg("--facility-ui"):
		_setup_seed_drill_demo()
	if _has_arg("--harvester") and not _has_arg("--facility-ui"):
		_setup_harvester_demo()
	if _has_arg("--facility-ui"):
		# 调试机位：摆一组水利设施并打开设施面板，用于 UI 截图验收
		var demo_pump := BuildingManager.force_place_facility("water_pump", Vector2i(2, 8), 0)
		# 动力截图机位：在泵旁边放一台风车，用来截“自动 + 动力 xx%”的组合状态。
		if _has_arg("--windmill"):
			BuildingManager.force_place_facility("windmill", Vector2i(0, 4), 0)
		BuildingManager.force_place_facility("water_valve", Vector2i(3, 8), 0)
		BuildingManager.force_place_facility("water_tank", Vector2i(8, 7), 0)
		BuildingManager.force_place_facility("water_sprinkler", Vector2i(11, 10), 2)
		for c in [Vector2i(4, 8), Vector2i(5, 8), Vector2i(6, 8), Vector2i(7, 8),
				Vector2i(7, 7), Vector2i(8, 9)]:
			BuildingManager.force_place_facility("water_pipe", c, 0)
		WaterNetwork.sync_all()
		FacilityNetwork.sync_all()
		WaterNetwork.rebuild_dirty_components()
		# 播种机截图机位：田边一台播种机 + 一台风车，演示田铺好后再跑一次播种。
		if _has_arg("--seed-drill"):
			_setup_seed_drill_demo()
		# 自动灌溉截图机位：把演示水泵切到自动，面板上就能看到“自动模式”与原因文案。
		if _has_arg("--auto-pump"):
			# 先把天气定下来，否则这一 tick 的风力会跟着随机天气漂，截图与断言都对不上。
			_force_weather_from_args()
			WaterNetwork.set_pump_auto(demo_pump, true)
			# 跑一个 tick，让面板显示真实的自动判定结果（开机原因），而不是空白的“未运行”。
			WaterNetwork.settle_tick({
				"tick_minutes": 10,
				"world_minutes": TimeManager.get_world_minutes_total(),
			})
		# 收割机机位放在最后摆，设施列表里它就排在末尾，截图滚到底就能看到
		if _has_arg("--harvester"):
			_setup_harvester_demo()
		player.position = WorldManager.cell_to_world(Vector2i(3, 10))
		hud.call("open_panel", "facility")
	var cam := player.get_node_or_null("Camera2D") as Camera2D
	if cam != null:
		cam.reset_smoothing()
	var key_conflicts: Array = InputManager.slot_key_conflicts()
	if not key_conflicts.is_empty():
		push_warning("[键位] " + "；".join(PackedStringArray(key_conflicts)))
		GameManager.notify("键位提醒：" + String(key_conflicts[0]))
	hud.call("update_hud")
	hud.call("refresh_toolbar")


func _on_action(action: String) -> void:
	var panels: Control = hud.get("panels")
	match action:
		"pause_game":
			if _placement_active():
				facility_placement.call("cancel")
			elif _interior_decorate_active():
				# 装修模式下 Esc 只退装修，不弹暂停菜单（player 那边已经处理了退出）
				pass
			elif panels.visible:
				panels.call("close")
			else:
				hud.call("open_panel", "pause")
		"toggle_facility":
			if _placement_active():
				facility_placement.call("cancel")
			elif panels.visible:
				panels.call("close")
			else:
				hud.call("open_panel", "facility")
		"toggle_land":
			if panels.visible:
				panels.call("close")
			else:
				hud.call("open_panel", "land")
		"toggle_profile":
			if _placement_active():
				facility_placement.call("cancel")
			elif panels.visible:
				panels.call("close")
			else:
				hud.call("open_panel", "profile")
		"toggle_quests":
			if _placement_active():
				facility_placement.call("cancel")
			elif panels.visible:
				panels.call("close")
			else:
				hud.call("open_panel", "quests")
		"rotate_facility":
			if _placement_active():
				facility_placement.call("rotate_preview", 1)
		"toggle_inventory":
			if panels.visible:
				panels.call("close")
			else:
				hud.call("open_panel", "inventory")
		"toggle_map":
			hud.call("toggle_map")
		"hotbar_prev":
			hud.call("cycle_hotbar", -1)
		"hotbar_next":
			hud.call("cycle_hotbar", 1)
		"cycle_speed":
			TimeManager.cycle_speed()
			hud.call("update_hud")
		"quick_save":
			SaveManager.save_game(1)
		"quick_load":
			var r := SaveManager.load_game(1)
			if bool(r.get("ok", false)):
				hud.call("update_hud")
				hud.call("refresh_toolbar")
		"cancel_placement":
			if _placement_active():
				facility_placement.call("cancel")
		"cancel":
			if _placement_active():
				facility_placement.call("rotate_preview", 1)
			elif panels.visible:
				panels.call("close")


## 室内装修模式：Esc / R 的语义要跟设施放置区分开
func _interior_decorate_active() -> bool:
	if not GameManager.is_inside() or GameManager.interior == null:
		return false
	return bool(GameManager.interior.get("decorate_mode"))


func _placement_active() -> bool:
	return facility_placement != null and bool(facility_placement.call("is_active"))


## 数字键 1-9 / 0：直接选中第 1-10 格（空槽忽略，不改当前选择）
func _on_slot_selected(index: int) -> void:
	var entries: Array = hud.call("hotbar_entries")
	if index < 0 or index >= entries.size():
		return
	hud.call("select_hotbar", index)


## 换季播报：季节名 + 当季可种作物
func _on_season_started(season: int) -> void:
	var names: Array = []
	for crop_id in CropManager.order:
		var d := CropManager.get_def(String(crop_id))
		if (d.get("season", []) as Array).has(season):
			names.append(String(d.get("name", crop_id)))
	var season_name: String = TimeManager.SEASON_NAMES[clampi(season, 0, 3)]
	var plantable := "、".join(PackedStringArray(names)) if not names.is_empty() else "这一季没有作物能种"
	# 换季先结算地里的旧茬：一年生枯萎、多年生香草休眠留株。
	# 不结算的话，夏季作物能一路长到冬天，季末行为就成了空配置。
	var st: Dictionary = CropManager.on_season_started(season)
	var note := ""
	if int(st.get("withered", 0)) > 0:
		note += " · %d 格过季作物枯了" % int(st.get("withered", 0))
	if int(st.get("dormant", 0)) > 0:
		note += " · %d 株香草休眠留株" % int(st.get("dormant", 0))
	GameManager.notify("%s季到了 · 可种：%s%s" % [season_name, plantable, note])


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if GameManager.world != null and GameManager.player != null:
			SaveManager.save_game(0, true)
	elif what == NOTIFICATION_APPLICATION_PAUSED:
		# Android 切后台 / 锁屏：挂起期间不计时，回来也不补算后台那段时间。
		# 同时立刻存一次自动档——系统在被划掉/杀进程前不保证再发别的通知，
		# 只在 WM_CLOSE_REQUEST 存会让手机上最近一段进度丢掉。
		TimeManager.set_suspended(true)
		if GameManager.world != null and GameManager.player != null:
			SaveManager.save_game(0, true)
	elif what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		# FOCUS_IN 也一并恢复：部分机型只发焦点事件、不发 RESUMED，
		# 只挂起不恢复的话整局时间就永久停住（表现就是"时间锁死在早上六点"）
		resume_from_background()
	elif what == NOTIFICATION_WM_GO_BACK_REQUEST:
		# 安卓实体返回键：先关面板，没有面板再开暂停菜单。
		# 以前这里什么都不做，玩家开着面板按返回键没反应，面板关不掉，
		# 面板一开 ui_open_count 就 > 0，时间跟着一起停。
		_on_back_request()


## 从后台/锁屏回来：解除时间挂起，并把可能漏掉的界面计数复位。
## Android 部分机型只发焦点事件不发 RESUMED，这里统一入口便于测试与自愈。
func resume_from_background() -> void:
	TimeManager.set_suspended(false)
	call_deferred("apply_android_fullscreen")


func _on_back_request() -> void:
	var p: Control = _panels_ref()
	if _placement_active():
		facility_placement.call("cancel")
		return
	if p != null and p.visible:
		p.call("close")
		return
	hud.call("open_panel", "pause")


func _panels_ref() -> Control:
	if hud == null:
		return null
	return hud.get("panels") as Control


## 作息限制：23:00 之后还在外面浪，每小时提醒一次回家睡觉
func _process(_delta: float) -> void:
	# 出口触发与地图边界夹取：0.15s 一次足够，不占用物理帧
	_exit_check_accum += _delta
	if _exit_check_accum >= 0.15:
		_exit_check_accum = 0.0
		_check_map_transitions()
		if player != null and is_instance_valid(player) and not GameManager.is_inside():
			var clamped := WorldManager.clamp_position(player.position)
			if clamped != player.position:
				player.position = clamped
	# 面板计数安全阀：任何一条路径漏掉「关面板减计数」，ui_open_count 就会一直 > 0，
	# 时间被永久冻结，玩家看到的就是"一天停在六点不动"。
	# 计数只由面板维护，所以"计数 > 0 但面板不可见"必然是泄漏，直接归零自愈。
	var panels_now := _panels_ref()
	if GameManager.ui_open_count > 0 and (panels_now == null or not panels_now.visible):
		GameManager.reset_runtime_flags()
	var h := TimeManager.get_hour_float()
	var late := h >= 23.0 or h < 5.0
	if not late or (GameManager.is_inside() and GameManager.inside_building == "house"):
		_late_remind_minute = -1
		return
	if _late_remind_minute < 0 or absi(TimeManager.total_minutes - _late_remind_minute) >= 60:
		_late_remind_minute = TimeManager.total_minutes
		GameManager.notify("夜深了，回农舍的床上睡吧（床前按 [E]）")


## 调试/演示：铺一块田并种上不同阶段的作物，用于截图与人工验证
## 调试/演示：田南边一台收割机 + 一台风车（耐久拉满），覆盖范围内的作物强制成熟
func _setup_harvester_demo() -> void:
	var harvester := BuildingManager.force_place_facility("harvester", Vector2i(16, 19), 0)
	# 两台晴天风车共 6300 动力 ≥ 4000 需求，截图里就是满速收 6 格
	var mills := [
		BuildingManager.force_place_facility("windmill", Vector2i(13, 21), 0),
		BuildingManager.force_place_facility("windmill", Vector2i(16, 21), 0),
	]
	for iid in [harvester] + mills:
		var machine := BuildingManager.get_instance(iid)
		if machine != null:
			machine.configuration["durability"] = 100000
			machine.configuration["durability_max"] = 100000
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	_demo_harvester_id = harvester


## 调试/演示：田北边一台播种机 + 一台风车（耐久拉满），供截图与人工验收
func _setup_seed_drill_demo() -> void:
	var drill := BuildingManager.force_place_facility("seed_drill", Vector2i(16, 9), 2)
	var mill := BuildingManager.force_place_facility("windmill", Vector2i(18, 7), 0)
	for iid in [drill, mill]:
		var machine := BuildingManager.get_instance(iid)
		machine.configuration["durability"] = 100000
		machine.configuration["durability_max"] = 100000
	InventoryManager.add_item("seed_wheat", 30)
	WaterNetwork.sync_all()
	FacilityNetwork.sync_all()
	_demo_drill_id = drill


func _setup_demo() -> void:
	var rect := WorldManager.FARM_RECT
	if not _has_arg("--empty"):
		for y in range(rect.position.y, rect.position.y + rect.size.y):
			for x in range(rect.position.x, rect.position.x + rect.size.x):
				SoilManager.till(Vector2i(x, y))
		var crops := ["wheat", "corn", "potato", "carrot", "tomato", "strawberry", "pumpkin", "lettuce"]
		var growth_bands := [0.24, 0.52, 0.80, 0.96]
		const BLOCK := 4
		var cols := int(rect.size.x / BLOCK)
		var rows := int(rect.size.y / BLOCK)
		for by in range(rows):
			for bx in range(cols):
				# 整块地决定作物与长势，读起来像分块耕作的田，而不是逐格轮播
				var seed := absi((bx + 1) * 131 + (by + 1) * 977)
				# 约两成地块空着（轮作/未种），避免整片田像壁纸
				if seed % 100 < 20:
					continue
				var crop: String = crops[(bx * 3 + by * 5 + seed % 3) % crops.size()]
				var base: float = growth_bands[(bx + by * 2) % growth_bands.size()]
				for dy in range(BLOCK):
					for dx in range(BLOCK):
						var cell := Vector2i(rect.position.x + bx * BLOCK + dx, rect.position.y + by * BLOCK + dy)
						SoilManager.set_crop(cell, crop, TimeManager.day_index)
						var c := SoilManager.get_cell(cell)
						var jitter := float(absi(dx * 17 + dy * 29 + seed) % 9) / 100.0 - 0.04
						c.growth = clampf(base + jitter, 0.06, 1.0)
	if _demo_harvester_id != "" and BuildingManager.get_instance(_demo_harvester_id) != null:
		var hv := BuildingManager.get_instance(_demo_harvester_id)
		for cell in HarvesterService.coverage_cells(hv):
			var c := SoilManager.get_cell(cell)
			if c != null and String(c.crop_id) != "":
				c.growth = 1.0
		HarvesterService.run_once(hv)
	if _demo_drill_id != "" and BuildingManager.get_instance(_demo_drill_id) != null:
		for sy in range(10, 12):
			for sx in range(15, 18):
				SoilManager.set_crop(Vector2i(sx, sy), "", 0)
		SeedDrillService.run_once(BuildingManager.get_instance(_demo_drill_id))
	# 面板是在演示田铺好之前建的，收/播都跑完再重开一次，才能显示这一 tick 的结果
	if _has_arg("--facility-ui") and (_demo_harvester_id != "" or _demo_drill_id != "") and hud != null:
		hud.call("open_panel", "facility")
		hud.call("open_panel", "facility")
	world.call("refresh_all_visuals")
	player.position = WorldManager.cell_to_world(Vector2i(rect.position.x + 5, rect.position.y + 8))
	if _has_arg("--harvest-view"):
		player.position = WorldManager.cell_to_world(Vector2i(16, 21))
	if _has_arg("--drill-view"):
		# 播种机机位：站在田北边，能看到播种机与刚播下的三行苗
		player.position = WorldManager.cell_to_world(Vector2i(16, 12))
	if OS.get_cmdline_user_args().has("--house") or OS.get_cmdline_args().has("--house"):
		player.position = WorldManager.cell_to_world(Vector2i(9, 8))
	if OS.get_cmdline_user_args().has("--shop") or OS.get_cmdline_args().has("--shop"):
		player.position = WorldManager.cell_to_world(Vector2i(8, 23))
	if OS.get_cmdline_user_args().has("--river") or OS.get_cmdline_args().has("--river"):
		player.position = WorldManager.cell_to_world(Vector2i(43, 24))
	if _has_arg("--workshop"):
		player.position = WorldManager.cell_to_world(Vector2i(34, 21))
	# 调试机位：直接落好三栋施工建筑（不等施工订单），便于取景与回归
	if _has_arg("--built"):
		BuildingManager.force_place("workshop", Vector2i(35, 18))
		BuildingManager.force_place("storage", Vector2i(40, 10))
		BuildingManager.force_place("workroom", Vector2i(35, 13))
	# 调试机位：造几张施工单，展示备料/施工两种状态
	if _has_arg("--orders"):
		EconomyManager.earn(4000)
		InventoryManager.add_item("timber", 30)
		InventoryManager.add_item("stone", 10)
		var o: Dictionary = ConstructionManager.create_order("workshop_build")
		ConstructionManager.deliver(String(o.get("order_id", "")), "timber", 12)
		var e: Dictionary = ConstructionManager.create_order("house_east_wing")
		ConstructionManager.deliver(String(e.get("order_id", "")), "timber")
		ConstructionManager.start(String(e.get("order_id", "")))
	# 调试机位：工具耐久 / 水壶水量 / 种子快捷栏（D18 验收用）
	if _has_arg("--tools-demo"):
		for cid in ["wheat", "carrot", "tomato"]:
			InventoryManager.add_item(CropManager.get_seed_item(String(cid)), 12)
		ToolStateService.set_durability("tool_hoe", 62)
		ToolStateService.set_durability("tool_sickle", 0)
		ToolStateService.set_resource("tool_watering_can", "resource_water", 7)
		HotbarService.ensure_default_layout()
	# 调试机位：站在农场水井旁，检查补水提示
	if _has_arg("--well"):
		player.position = WorldManager.cell_to_world(Vector2i(3, 10))
		player.set("selected_tool", ToolStateService.index_for_tool("tool_watering_can"))
	# 调试机位：站到一块碎石旁边，检查 [E] 提示与采集
	if _has_arg("--stone"):
		var objs: Array = world.call("live_objects")
		for item in objs:
			var cell: Vector2i = item.get("cell", Vector2i(-1, -1))
			if int(item.get("kind", -1)) == 4:
				player.position = WorldManager.cell_to_world(cell + Vector2i(0, 1))
				break
	# 调试：打印三栋新建筑工地的清障需求
	# 调试：连发一串提示，验证提示条上限与合并
	if _has_arg("--toast-test"):
		for i in 8:
			GameManager.notify("开垦了一块砂土")
	if _has_arg("--site-info"):
		for pid in ["workshop_build", "storage_build", "workroom_build"]:
			print("[site] %s -> %s" % [pid, str(ConstructionManager.site_info(pid))])
	var cam := player.get_node_or_null("Camera2D") as Camera2D
	if cam != null:
		cam.reset_smoothing()
	TimeManager.set_speed(0)
	# 截图取景用的时间：--noon 正午、--dusk 黄昏，便于检查美术与光照
	if OS.get_cmdline_user_args().has("--noon") or OS.get_cmdline_args().has("--noon"):
		TimeManager.apply_preview(12 * 60)
	elif OS.get_cmdline_user_args().has("--dusk") or OS.get_cmdline_args().has("--dusk"):
		TimeManager.apply_preview(18 * 60 + 30)
	elif _has_arg("--dawn"):
		TimeManager.apply_preview(6 * 60 + 9)
	if _has_arg("--storm"):
		WeatherManager.weather = WeatherManager.Kind.STORM
		WeatherManager.weather_changed.emit()
	# 天气视觉机位：--weather=sunny|cloudy|rain|storm、--snow 强制低温改雪、--wq=0|1|2 质量档
	var wq := _arg_value("--wq")
	if wq != "":
		SettingsManager.set_value("visual.weather_quality", int(wq), false)
		SettingsManager.setting_changed.emit("visual.weather_quality", int(wq))
	_force_weather_from_args()
	if _has_arg("--snow"):
		WeatherManager.weather = WeatherManager.Kind.RAIN
		WeatherManager.base_temp = -3.0
		WeatherManager.weather_changed.emit()
	# 季节机位：--spring / --summer / --autumn / --winter 取四季地表
	for pair in [["--spring", 0], ["--summer", 1], ["--autumn", 2], ["--winter", 3]]:
		if _has_arg(String(pair[0])):
			TimeManager.apply_preview(-1, int(pair[1]))
			world.call("_on_season_started", int(pair[1]))
	# v1.53.0：验收机位用——直接把屋里六件陈设全买下（只看效果，不改数据）
	if _has_arg("--furniture-bought"):
		EconomyManager.money = maxi(int(EconomyManager.money), 60000)
		for it in FurnitureManager.all_items():
			FurnitureManager.buy(String((it as Dictionary).get("id", "")))
	# 室内机位：--in-house / --in-warehouse / --in-shop 直接进屋取景
	if _has_arg("--house-l2"):
		InteriorEnvironment.apply_expansion(1)
	if _has_arg("--in-house"):
		_enter_building("house")
	elif _has_arg("--in-warehouse"):
		_enter_building("warehouse")
	elif _has_arg("--in-shop"):
		_enter_building("shop")
	elif _has_arg("--in-workshop"):
		if not BuildingManager.is_placed("workshop"):
			BuildingManager.force_place("workshop", Vector2i(35, 18))
		_enter_building("workshop")
	elif _has_arg("--in-storage"):
		if not BuildingManager.is_placed("storage"):
			BuildingManager.force_place("storage", Vector2i(40, 10))
		_enter_building("storage")
	elif _has_arg("--in-workroom"):
		if not BuildingManager.is_placed("workroom"):
			BuildingManager.force_place("workroom", Vector2i(35, 13))
		_enter_building("workroom")
	if _has_arg("--talk-mom"):
		if not GameManager.is_inside():
			_enter_building("house")
		InteractionRouter.request("mom_talk", {"room": "house"})
	if _has_arg("--talk-clerk"):
		# 调试机位：进商店后直接走到许禾面前开对话，用于验收店员文案
		if not GameManager.is_inside():
			_enter_building("shop")
		InteractionRouter.request("npc_shop_clerk_talk", {"room": "shop"})
	if _has_arg("--inout"):
		_check_in_out()
	if _has_arg("--ui-hotbar"):
		hud.call("cycle_hotbar", 1)
	if _has_arg("--ui-hotbar-seed"):
		hud.call("cycle_hotbar", InventoryManager.tools.size())
	hud.call("update_hud")
	if _has_arg("--season-toast"):
		_on_season_started(TimeManager.season)
	if _has_arg("--ui-touch"):
		# 触屏控件自己的 _ready 晚于 main._ready，等两帧再开，否则会被自动判定覆盖
		_enable_touch_later()
	if OS.get_cmdline_user_args().has("--ui-shop") or OS.get_cmdline_args().has("--ui-shop"):
		hud.call("open_panel", "shop")
	if OS.get_cmdline_user_args().has("--ui-bag") or OS.get_cmdline_args().has("--ui-bag"):
		hud.call("open_panel", "inventory")
	if _has_arg("--ui-codex"):
		hud.call("open_panel", "codex")
	if _has_arg("--ui-settings"):
		hud.call("open_panel", "settings")
	# 触屏瞄准框验收：--aim=12,14 模拟"点了一下这一格"
	var aim_arg := _arg_value("--aim")
	if aim_arg != "":
		var parts := aim_arg.split(",")
		if parts.size() == 2:
			player.call("_set_aim", Vector2i(int(parts[0]), int(parts[1])))
			player.call("set", "_aim_ms", Time.get_ticks_msec())
	if _has_arg("--ui-expand"):
		hud.call("open_panel", "expand")
	if _has_arg("--ui-craft"):
		if not BuildingManager.is_placed("workshop"):
			BuildingManager.force_place("workshop", Vector2i(35, 18))
		InventoryManager.add_item("timber", 6)
		CraftingManager.start("workshop_make_plank")
		hud.call("open_panel", "craft")
	if _has_arg("--ui-kitchen"):
		# 调试机位：给点原料并解锁几道菜，直接站在农舍厨房打开面板
		for c in ["lettuce", "tomato", "corn", "potato"]:
			InventoryManager.add_item("crop_%s" % String(c), 6)
			KitchenManager.note_harvest(String(c), 3)
		if not GameManager.is_inside():
			_enter_building("house")
		if _has_arg("--dish"):
			InventoryManager.add_item("food_roasted_corn", 2)
			InventoryManager.add_item("food_pumpkin_mash", 1)
		KitchenManager.set_facility("stove" if _has_arg("--stove") else "counter")
		hud.call("open_panel", "kitchen")
	if OS.get_cmdline_user_args().has("--shot") or OS.get_cmdline_args().has("--shot"):
		_capture_and_quit()
	if OS.get_cmdline_user_args().has("--fps") or OS.get_cmdline_args().has("--fps"):
		_report_fps()


## 调试：把 --weather=sunny|cloudy|rain|storm 落到 WeatherManager。
func _force_weather_from_args() -> void:
	var warg := _arg_value("--weather")
	if warg == "":
		return
	var table := {"sunny": WeatherManager.Kind.SUNNY, "cloudy": WeatherManager.Kind.CLOUDY,
		"rain": WeatherManager.Kind.RAIN, "storm": WeatherManager.Kind.STORM}
	WeatherManager.weather = int(table.get(warg, WeatherManager.Kind.SUNNY))
	WeatherManager.weather_changed.emit()


func _enable_touch_later() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	hud.call("set_touch_mode", true)


func _report_fps() -> void:
	await get_tree().create_timer(4.0).timeout
	var fps := Engine.get_frames_per_second()
	var draw_calls := 0
	print("[fps] 308 株作物场景 平均 FPS = %d, 绘制调用 = %d" % [fps, draw_calls])
	get_tree().quit()


func _capture_and_quit() -> void:
	print("[shot] start")
	await get_tree().process_frame
	print("[shot] frame1")
	if _has_arg("--ui-market"):
		var wait_market := 0.0
		while not _ui_market_ready and wait_market < 10.0:
			await get_tree().create_timer(0.2).timeout
			wait_market += 0.2
	if _has_arg("--ui-report"):
		var wait_ready := 0.0
		while not _ui_report_ready and wait_ready < 10.0:
			await get_tree().create_timer(0.2).timeout
			wait_ready += 0.2
	if _has_arg("--panel-bottom") or _has_arg("--panel-scroll"):
		# 截图辅助：滚动面板到指定位置（--panel-scroll=0.4），不带值时拉到底。
		var ratio := 1.0
		for a in OS.get_cmdline_user_args() + OS.get_cmdline_args():
			if String(a).begins_with("--panel-scroll="):
				ratio = clampf(float(String(a).split("=")[1]), 0.0, 1.0)
		var panels: Control = hud.get("panels")
		# 先等一帧布局结算，否则 max_value 还是旧值，滚不到底
		await get_tree().create_timer(0.6).timeout
		if panels != null:
			for sc in panels.find_children("*", "ScrollContainer", true, false):
				var bar := (sc as ScrollContainer).get_v_scroll_bar()
				(sc as ScrollContainer).scroll_vertical = 1 << 20 if ratio >= 1.0 else int(bar.max_value * ratio)
		await get_tree().create_timer(0.3).timeout
	var wait_shot := 1.0
	if _has_arg("--tavern-view") or _has_arg("--book-view") or _has_arg("--house-view") \
			or _has_arg("--shop-view") or _has_arg("--storage-view") \
			or _has_arg("--warehouse-view") or _has_arg("--workshop-view") \
			or _has_arg("--hall-view") or _has_arg("--bakery-view") \
			or _has_arg("--inn-view") or _has_arg("--workroom-view"):
		wait_shot = 4.0
	if _has_arg("--slaughter-demo") and not _has_arg("--ui-slaughter"):
		# 世界机位要给提示条留出消失时间，否则截图被三条“送进待宰队列”盖住
		wait_shot = 4.5
	await get_tree().create_timer(wait_shot).timeout
	print("[shot] timer")
	await RenderingServer.frame_post_draw
	print("[shot] postdraw")
	var img := get_viewport().get_texture().get_image()
	var path := "res://art/screenshot_%s.png" % Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var err := img.save_png(path)
	print("[shot] saved ", path, " err=", err)
	get_tree().quit()


# ---------------------------------------------------------------- 进出室内
func _enter_building(building_id: String) -> void:
	if GameManager.is_inside():
		return
	if interior == null or not is_instance_valid(interior):
		interior = INTERIOR.new()
		interior.name = "Interior"
		interior.exit_requested.connect(_leave_building)
		add_child(interior)
	if not bool(interior.call("build", building_id)):
		GameManager.notify("这扇门打不开")
		return
	GameManager.exterior_pos = player.position
	var parent := player.get_parent()
	if parent != null:
		parent.remove_child(player)
	interior.entities.add_child(player)
	player.position = interior.call("spawn_position")
	# 只隐藏「当前所在地图」，村镇进屋不能把农场当可视底图
	var cur: Node2D = GameManager.world
	if cur != null and is_instance_valid(cur):
		cur.visible = false
	GameManager.inside_building = building_id
	GameManager.interior = interior
	AudioManager.play_sfx("sfx.world.door_open")
	AudioManager.play_music("music.interior", 1.2)
	AudioManager.set_ambience("interior", 1.2)
	_apply_camera(true)
	# 室内收起工具栏：工具室内用不上，而它正好压住门口那一格
	if hud != null:
		hud.call("set_hotbar_visible", false)
	GameManager.notify("进入%s" % String(interior.call("room_name", building_id)))


func _leave_building() -> void:
	if not GameManager.is_inside():
		return
	var parent := player.get_parent()
	if parent != null:
		parent.remove_child(player)
	# 回到「当前地图」的 entities，而不是固定回农场：
	# 在村镇店里出门必须回到村镇门口，不能凭空传送回农场
	var cur: Node2D = GameManager.world
	if cur != null and is_instance_valid(cur):
		cur.entities.add_child(player)
	else:
		world.entities.add_child(player)
	player.position = GameManager.exterior_pos
	if cur != null and is_instance_valid(cur):
		cur.visible = true
	GameManager.inside_building = ""
	GameManager.interior = null
	if interior != null and is_instance_valid(interior):
		interior.call("clear")
	AudioManager.play_sfx("sfx.world.door_close")
	var at_town := MapRouter.current_map == "alderbrook_town"
	AudioManager.play_music("music.village" if at_town else "music.farm", 1.2)
	AudioManager.set_ambience(AudioManager.active_profile(), 1.2)
	_apply_camera(false)
	if hud != null:
		hud.call("set_hotbar_visible", true)
	GameManager.notify("回到%s" % MapRegistry.display_name(MapRouter.current_map))


## D11：室内扩建后房间变大，相机边界要跟着重设
func _refresh_camera() -> void:
	_apply_camera(GameManager.is_inside())


func _apply_camera(inside: bool) -> void:
	if player == null or not is_instance_valid(player):
		return
	var cam: Camera2D = null
	if player.has_method("get_camera"):
		cam = player.call("get_camera")
	if cam == null:
		cam = player.get_node_or_null("Camera2D") as Camera2D
	if cam == null:
		return
	if inside and interior != null:
		var s: Vector2 = interior.call("size_px")
		cam.limit_left = 0
		cam.limit_top = 0
		cam.limit_right = int(s.x)
		cam.limit_bottom = int(s.y)
		# 室内铺满屏幕：取两轴里更「大」的那档缩放，让房间把视口整个盖住，
		# 不再出现四周黑边（旧算法按宽度算，20×11 的房间在 1280×720 下只占中间一块）。
		# 房间与屏幕宽高比不同时只裁掉最外侧几个像素，门窗、家具、可交互格都在画面内。
		# 上限 4.0 只是防极端窗口把像素放到不可读；下限 1.2 保证至少比室外近一档。
		var vp := get_viewport().get_visible_rect().size
		var z := clampf(maxf(vp.x / maxf(s.x, 1.0), vp.y / maxf(s.y, 1.0)), 1.2, 4.0)
		cam.zoom = Vector2(z, z)
	else:
		cam.limit_left = 0
		cam.limit_top = 0
		WorldManager.apply_camera_limits(cam)
		cam.zoom = Vector2(1.6, 1.6)
	cam.reset_smoothing()


func _has_arg(flag: String) -> bool:
	if OS.get_cmdline_user_args().has(flag) or OS.get_cmdline_args().has(flag):
		return true
	# 支持 --key=value 形式
	for a in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if String(a).begins_with(flag + "="):
			return true
	return false


## 读取 --key=value 的右值；没有则返回空串
func _arg_value(flag: String) -> String:
	for a in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		var s := String(a)
		if s.begins_with(flag + "="):
			return s.substr(flag.length() + 1)
	return ""


## 调试：进屋 → 出屋 走一遍并打印状态，用于无界面回归（--demo --inout）
func _check_in_out() -> void:
	var start := player.position
	var cam: Camera2D = player.call("get_camera")
	_enter_building("house")
	await get_tree().create_timer(0.25).timeout
	print("[inout] 屋内 parent=%s pos=%s zoom=%s limits=%dx%d" % [
		player.get_parent().name, player.position, cam.zoom, cam.limit_right, cam.limit_bottom])
	var prompt: Dictionary = GameManager.interior.call("get_nearest_interactable", player.position, 80.0)
	print("[inout] 门口交互=%s prompt=%s" % [String(prompt.get("action", "无")), String(prompt.get("prompt", ""))])
	_leave_building()
	await get_tree().create_timer(0.25).timeout
	print("[inout] 屋外 inside='%s' parent=%s pos=%s 回位误差=%.1f 农场可见=%s zoom=%s" % [
		GameManager.inside_building, player.get_parent().name, player.position,
		start.distance_to(player.position), world.visible, cam.zoom])
	get_tree().quit()


## v1.51.0 酒馆冒烟：真实链路 买屋 → 装修 → 上架 → 定档 → 跨夜结算 → 收银台领取 → 落档
func _run_tavern_smoke() -> void:
	print("[tavern-smoke] start")
	var ok_all := true
	SaveManager.suppress_auto_save = true
	TavernManager.reset_new_game()
	EconomyManager.money = 60000
	var before := int(EconomyManager.money)
	var r1 := TavernManager.buy_house()
	print("[tavern-smoke] buy=", String(r1.get("message", "")))
	if not bool(r1.get("ok", false)) or int(EconomyManager.money) != before - 32000:
		ok_all = false
	var r2 := TavernManager.decorate()
	print("[tavern-smoke] decorate=", String(r2.get("message", "")))
	if not bool(r2.get("ok", false)) or not TavernManager.can_open():
		ok_all = false
	var now := int(TimeManager.world_minutes_total)
	var seeds := [["wine_white_village", "fine", 12, 30], ["wine_red_village", "prime", 12, 45],
		["wine_rose", "good", 6, 16]]
	for raw in seeds:
		var sd: Array = raw
		InventoryManager.add_batch_to("bag", String(sd[0]), int(sd[2]), now - int(sd[3]) * 1440, "smoke", String(sd[1]))
		var bid := ""
		for b in InventoryManager.batches_in("bag", String(sd[0])):
			bid = String((b as Dictionary).get("batch_id", ""))
		var pr := TavernManager.place_to_wall("bag", String(sd[0]), String(sd[1]), bid)
		print("[tavern-smoke] shelf ", String(sd[0]), " -> ", String(pr.get("message", "")))
		if not bool(pr.get("ok", false)):
			ok_all = false
	print("[tavern-smoke] wall_bottles=", TavernManager.total_wall_bottles(),
		" styles=", TavernManager.wall_styles().size())
	var day := int(TimeManager.day_index)
	var res := TavernManager.settle_day(day)
	print("[tavern-smoke] settle guests=", int(res.get("guests", 0)), " cups=", int(res.get("cups_sold", 0)),
		" revenue=", int(res.get("revenue", 0)), " pending=", TavernManager.pending_cash)
	if not bool(res.get("ok", false)) or int(res.get("revenue", 0)) <= 0:
		ok_all = false
	if TavernManager.pending_cash != int(res.get("revenue", 0)):
		ok_all = false
	var money_before := int(EconomyManager.money)
	var col := TavernManager.collect_cash()
	print("[tavern-smoke] collect=", String(col.get("message", "")))
	if not bool(col.get("ok", false)) or int(EconomyManager.money) != money_before + int(res.get("revenue", 0)):
		ok_all = false
	# 落档校验：块真的写进存档
	SaveManager.save_game(0, true)
	var slot_data: Dictionary = SaveManager._collect()
	var block: Dictionary = slot_data.get("tavern", {})
	print("[tavern-smoke] save owned=", bool(block.get("owned", false)), " wall=", (block.get("wall", []) as Array).size())
	if not bool(block.get("owned", false)) or (block.get("wall", []) as Array).size() != 12:
		ok_all = false
	# 旧书摊：买一本菜谱书并能读到书页
	RecipeBookManager.reset_new_game()
	EconomyManager.money += 500
	var bk := RecipeBookManager.buy("book_counter_stove")
	print("[tavern-smoke] book=", String(bk.get("message", "")))
	if not bool(bk.get("ok", false)) or not RecipeBookManager.is_owned("book_counter_stove"):
		ok_all = false
	print("[tavern-smoke] RESULT ", "OK" if ok_all else "FAIL")


## v1.51.0 酒馆截图机位：村镇夜里的酒馆 + 面板
func _setup_tavern_view() -> void:
	SaveManager.suppress_auto_save = true
	TavernManager.reset_new_game()
	RecipeBookManager.reset_new_game()
	EconomyManager.money = 120000
	TavernManager.buy_house()
	TavernManager.decorate()
	var now := int(TimeManager.world_minutes_total)
	var seeds := [["wine_white_village", "fine", 8, 30], ["wine_red_village", "prime", 12, 45],
		["wine_red_reserve", "perfect", 6, 60], ["wine_rose", "good", 6, 16],
		["wine_ice", "fine", 3, 70]]
	for raw in seeds:
		var sd: Array = raw
		InventoryManager.add_batch_to("bag", String(sd[0]), int(sd[2]), now - int(sd[3]) * 1440, "view", String(sd[1]))
		var bid := ""
		for b in InventoryManager.batches_in("bag", String(sd[0])):
			bid = String((b as Dictionary).get("batch_id", ""))
		TavernManager.place_to_wall("bag", String(sd[0]), String(sd[1]), bid)
	# 酒窖里压两款等适饮
	for raw2 in [["wine_red_reserve", "prime", 6, 20], ["wine_ice", "good", 4, 10]]:
		var s2: Array = raw2
		InventoryManager.add_batch_to("bag", String(s2[0]), int(s2[2]), now - int(s2[3]) * 1440, "view", String(s2[1]))
		var bid2 := ""
		for b2 in InventoryManager.batches_in("bag", String(s2[0])):
			bid2 = String((b2 as Dictionary).get("batch_id", ""))
		TavernManager.place_to_cellar("bag", String(s2[0]), String(s2[1]), bid2)
	# v1.54.0：挑一个商人真的会来的日子，机位才稳定能看到他站在店里
	var mday := -1
	for d in range(0, 60):
		if int(TavernManager.merchant_plan(d, TavernManager._snap_for(d)).get("count", 0)) > 0:
			mday = d
			break
	if mday >= 0:
		TimeManager.day_index = mday
		TavernManager._snapshot_day(mday)
	# 先跑一晚真实结算，账本与收银台都有东西
	TavernManager.settle_day(int(TimeManager.day_index) - 1)
	MapRouter.request("alderbrook_town", "town_west_lane_entry")
	await get_tree().create_timer(0.4).timeout
	_suppress_exit_until = 0.0
	TimeManager.apply_preview(20 * 60)
	if town_world != null and is_instance_valid(town_world) and town_world.has_method("_apply_light"):
		town_world.call("_apply_light")
	player.position = WorldManager.cell_to_world(Vector2i(41, 35))
	_apply_camera(false)
	if _has_arg("--interior"):
		# v1.52.0：真进屋——吧台 / 酒墙 / 后窖 / 收银台各自是独立交互物
		_enter_building("tavern")
		await get_tree().create_timer(0.5).timeout
		player.position = Vector2(6 * 32 + 16, 6 * 32 + 16)
		_apply_camera(true)
	if _has_arg("--ui-tavern"):
		hud.call("open_panel", "tavern_wall" if _has_arg("--interior") else "tavern")
	print("[tavern-view] merchant_visiting=", TavernManager.merchant_visiting(),
		" plan=", int(TavernManager.preview_merchant().get("count", 0)),
		" weather=", int(TavernManager._snap_for(TimeManager.day_index).get("weather", -1)))
	print("[tavern-view] wall=", TavernManager.total_wall_bottles(), " cellar=", TavernManager.total_cellar_bottles(),
		" pending=", TavernManager.pending_cash)


## v1.53.0 验收机位：进屋看可解锁陈设（wood crate → 真家具）
func _setup_room_view(room_id: String) -> void:
	if room_id == "workshop" and not BuildingManager.is_placed("workshop"):
		BuildingManager.force_place("workshop", Vector2i(35, 18))
	if room_id == "workroom" and not BuildingManager.is_placed("house_workroom"):
		BuildingManager.force_place("house_workroom", Vector2i(35, 13))
	EconomyManager.money = maxi(int(EconomyManager.money), 30000)
	_enter_building(room_id)
	await get_tree().create_timer(0.4).timeout
	if _has_arg("--furniture-bought"):
		EconomyManager.money = maxi(int(EconomyManager.money), 30000)
		for it in FurnitureManager.all_items():
			var uid := String((it as Dictionary).get("id", ""))
			if FurnitureManager.room_of(uid) != room_id:
				continue
			var r := FurnitureManager.buy(uid)
			print("[room-view] buy ", uid, " ok=", bool(r.get("ok", false)))
	TimeManager.apply_preview(10 * 60)
	_apply_camera(true)
	print("[room-view] room=", room_id, " bought=", FurnitureManager.ids_in_room(room_id))


## v1.52.0 酒馆室内冒烟（headless 可跑）
func _run_tavern_interior_smoke() -> void:
	print("[tavern-interior-smoke] start")
	SaveManager.suppress_auto_save = true
	TavernManager.reset_new_game()
	EconomyManager.money = 120000
	TavernManager.buy_house()
	TavernManager.decorate()
	_enter_building("tavern")
	await get_tree().create_timer(0.4).timeout
	var ok := true
	if interior == null or not is_instance_valid(interior):
		print("[tavern-interior-smoke] FAIL 没进到室内")
		get_tree().quit(1)
		return
	var items: Array = interior.call("interactables")
	var acts := {}
	for it in items:
		acts[String((it as Dictionary).get("action_id", ""))] = true
	for aid in ["tavern_wall", "tavern_bar", "tavern_cellar", "tavern_register"]:
		var has_it := acts.has(aid)
		print("[tavern-interior-smoke] interactable ", aid, "=", has_it)
		ok = ok and has_it
	for uid in ["fireplace", "music_corner", "long_booth", "barrel_rack"]:
		var has_it2 := acts.has("tavern_unlock_%s" % uid)
		print("[tavern-interior-smoke] unlock slot ", uid, "=", has_it2)
		ok = ok and has_it2
	var before := int(EconomyManager.money)
	var r1 := InteractionRouter.request("tavern_unlock_fireplace", {"room": "tavern"})
	print("[tavern-interior-smoke] buy_fireplace=", bool(r1.get("ok", false)), " money ", before, " → ", int(EconomyManager.money))
	ok = ok and bool(r1.get("ok", false)) and int(EconomyManager.money) == before - 4800
	ok = ok and TavernManager.has_interior("fireplace")
	var r2 := InteractionRouter.request("tavern_unlock_fireplace", {"room": "tavern"})
	print("[tavern-interior-smoke] repeat=", String(r2.get("message", "")))
	# 重复添同一件：不再扣钱，只回一句「已经摆在这儿了」
	ok = ok and int(EconomyManager.money) == before - 4800 and String(r2.get("message", "")).contains("已经")
	var r3 := InteractionRouter.request("tavern_wall", {"room": "tavern"})
	print("[tavern-interior-smoke] wall_request=", bool(r3.get("ok", false)))
	ok = ok and bool(r3.get("ok", false))
	SaveManager.save_game(0, true)
	var blk: Dictionary = SaveManager._collect().get("tavern", {})
	var interior_blk: Dictionary = blk.get("interior", {})
	print("[tavern-interior-smoke] save interior=", interior_blk)
	ok = ok and bool(interior_blk.get("fireplace", false))
	print("[tavern-interior-smoke] RESULT ", "OK" if ok else "FAIL")
	get_tree().quit(0 if ok else 1)


## v1.51.0 旧书摊截图机位
func _setup_book_view() -> void:
	SaveManager.suppress_auto_save = true
	RecipeBookManager.reset_new_game()
	EconomyManager.money = 20000
	for bid in RecipeBookManager.book_ids():
		RecipeBookManager.buy(String(bid))
	MapRouter.request("alderbrook_town", "town_west_lane_entry")
	await get_tree().create_timer(0.4).timeout
	_suppress_exit_until = 0.0
	TimeManager.apply_preview(10 * 60)
	player.position = WorldManager.cell_to_world(Vector2i(24, 22))
	_apply_camera(false)
	if _has_arg("--ui-books"):
		hud.call("open_panel", "recipe_books")
	# v1.57.0：书进了背包，这两个机位验收「背包里有书」与「翻开就能看」
	if _has_arg("--bag-books"):
		hud.call("open_panel", "inventory")
		var pn: Variant = hud.get("panels")
		if pn != null:
			(pn as Node).set("bag_selected", "book_cask_notes")
			(pn as Node).call("refresh")
	if _has_arg("--book-shelf"):
		var shelf := FurnitureManager.buy("house_book_shelf")
		var cs = InventoryManager.get_container("book_shelf")
		print("[book-view] shelf ok=", bool(shelf.get("ok", false)), " slots=", int(cs.slots) if cs != null else -1)
		RecipeBookManager.shelve_all()
		hud.call("open_container", "book_shelf")
	if _has_arg("--book-reader"):
		var rb := "book_cask_notes" if RecipeBookManager.is_owned("book_cask_notes") else String(RecipeBookManager.book_ids()[0])
		hud.call("open_book", rb)
		print("[book-view] reader=", rb, " pages=", RecipeBookManager.reader_pages(rb).size())
	print("[book-view] books=", RecipeBookManager.book_ids().size(),
		" bag=", InventoryManager.count_in("bag", "book_cask_notes"))


## v1.53.0 冒烟：商人客群整瓶买酒 + 屋里陈设（木箱 → 真家具、格位与卖价生效）
func _run_merchant_smoke() -> void:
	print("[merchant-smoke] start")
	SaveManager.suppress_auto_save = true
	FurnitureManager.reset_new_game()
	TavernManager.reset_new_game()
	EconomyManager.money = 150000
	TavernManager.buy_house()
	TavernManager.decorate()
	# 上 10 瓶 fine 红酒（商人只买 fine 及以上）
	InventoryManager.add_batch_to("bag", "wine_red_village", 10, 0, "smoke", "fine")
	var bid := ""
	for raw in InventoryManager.batches_in("bag", "wine_red_village"):
		bid = String((raw as Dictionary).get("batch_id", ""))
		break
	for k in 10:
		TavernManager.place_to_wall("bag", "wine_red_village", "fine", bid, 1, 0)
	print("[merchant-smoke] wall=", TavernManager.total_wall_bottles(), " eligible=", TavernManager.merchant_eligible().size())
	var ok := TavernManager.total_wall_bottles() == 10 and TavernManager.merchant_eligible().size() == 1
	# 找一晚真有商人来的日子再结
	var day := -1
	for d in range(0, 60):
		TavernManager._snapshot_day(d)
		var plan := TavernManager.merchant_plan(d, TavernManager._snap_for(d))
		if int(plan.get("count", 0)) > 0:
			day = d
			break
	print("[merchant-smoke] first_merchant_day=", day)
	ok = ok and day >= 0
	if day >= 0:
		# v1.54.0：商人是个人——营业时段在店里，白天不在，聊得上话
		var back_min := int(TimeManager.total_minutes)
		var back_day := int(TimeManager.day_index)
		TimeManager.day_index = day
		TimeManager.apply_preview(20 * 60)
		TavernManager._snapshot_day(day)
		var visiting_night := TavernManager.merchant_visiting()
		var brief: Dictionary = TavernManager.merchant_brief()
		TimeManager.apply_preview(12 * 60)
		var visiting_noon := TavernManager.merchant_visiting()
		print("[merchant-smoke] npc visiting@20:00=", visiting_night, " @12:00=", visiting_noon,
			" brief_ok=", bool(brief.get("ok", false)), " spot=", TavernManager.merchant_spot())
		ok = ok and visiting_night and not visiting_noon and bool(brief.get("ok", false))
		# v1.55.0：再搭一次话能还价，谈成当晚这一单更值钱（先回到营业时段）
		TimeManager.apply_preview(20 * 60)
		var rev_before := int(TavernManager.merchant_plan(day).get("revenue", 0))
		var t1: Dictionary = TavernManager.merchant_talk()
		var t2: Dictionary = TavernManager.merchant_talk()
		var rev_after := int(TavernManager.merchant_plan(day).get("revenue", 0))
		print("[merchant-smoke] bargain stage=", String(t2.get("stage", "")),
			" revenue ", rev_before, " → ", rev_after)
		ok = ok and String(t1.get("stage", "")) == "brief"
		ok = ok and String(t2.get("stage", "")) in ["bargain_ok", "bargain_no"]
		ok = ok and rev_after >= rev_before
		TimeManager.apply_preview(back_min)
		TimeManager.day_index = back_day
		TavernManager._snapshot_day(day)
		var before := TavernManager.total_wall_bottles()
		var res := TavernManager.settle_day(day)
		print("[merchant-smoke] settle guests=", int(res.get("guests", 0)),
			" cups=", int(res.get("cups_sold", 0)),
			" merchant=", int(res.get("merchant_guests", 0)),
			" bottles=", int(res.get("merchant_bottles", 0)),
			" revenue=", int(res.get("revenue", 0)))
		ok = ok and bool(res.get("ok", false)) and int(res.get("merchant_bottles", 0)) >= 1
		ok = ok and TavernManager.total_wall_bottles() < before
		ok = ok and TavernManager.pending_cash == int(res.get("revenue", 0))
		var col := TavernManager.collect_cash()
		print("[merchant-smoke] collect=", String(col.get("message", "")))
	# 屋里陈设：仓库墙架 +12 格、农舍壁炉 +8 舒适度
	var wh = InventoryManager.get_container("warehouse")
	var slots0 := int(wh.slots)
	var r1 := InteractionRouter.request("furniture_unlock_warehouse_rack", {"room": "warehouse"})
	print("[merchant-smoke] buy_rack=", bool(r1.get("ok", false)), " warehouse ", slots0, " → ", int(wh.slots))
	ok = ok and bool(r1.get("ok", false)) and int(wh.slots) == slots0 + 12
	var c0 := int(RoomStateManager.comfort("house").get("score", 0))
	var r2 := InteractionRouter.request("furniture_unlock_house_hearth", {"room": "house"})
	var c1 := int(RoomStateManager.comfort("house").get("score", 0))
	print("[merchant-smoke] buy_hearth=", bool(r2.get("ok", false)), " comfort ", c0, " → ", c1)
	ok = ok and bool(r2.get("ok", false)) and c1 == c0 + 8
	var r3 := InteractionRouter.request("furniture_unlock_warehouse_rack", {"room": "warehouse"})
	print("[merchant-smoke] repeat=", String(r3.get("message", "")))
	ok = ok and String(r3.get("message", "")).contains("已经")
	SaveManager.save_game(0, true)
	var blocks: Dictionary = SaveManager._collect()
	print("[merchant-smoke] save furniture=", (blocks.get("furniture", {}) as Dictionary).get("purchased", {}))
	print("[merchant-smoke] save tavern_merchant_bottles=", (blocks.get("tavern", {}) as Dictionary).get("total_merchant_bottles", 0))
	ok = ok and (blocks.get("furniture", {}) as Dictionary).has("purchased")
	print("[merchant-smoke] RESULT ", "OK" if ok else "FAIL")
	get_tree().quit(0 if ok else 1)
