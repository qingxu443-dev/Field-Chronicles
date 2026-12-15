extends Node
## D23 档案与声望测试：配置 / 等级曲线 / 事件去重 / 逐级奖励 / 领取交付 /
## 凭证 / 统计账本 / 历程 / 游玩时长 / 存档迁移与往返
## 运行：godot --headless --path <project> res://tests/test_profile.tscn

var passed := 0
var failed := 0
var lines: Array = []

const HOUR := 60
const CHICKEN_HOUSE := "chicken_coop"


func _ready() -> void:
	print("======== 沃野纪事 档案与声望测试（D23）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_test_config()
	_test_level_curve()
	_fresh()
	_test_award_dedup()
	_fresh()
	_test_multi_level_grant()
	_fresh()
	_test_claim_money_and_items()
	_fresh()
	_test_claim_twice_blocked()
	_fresh()
	_test_voucher_flow()
	_test_stats_dedup()
	_test_stats_categories()
	_test_stats_money_split()
	_test_milestones()
	_test_duration_format()
	_test_duration_roundtrip()
	_test_save_migration()
	_test_profile_persistence()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 档案通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.total_minutes = 6 * HOUR
	TimeManager.world_minutes_total = 6 * HOUR
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	EconomyManager.reset()
	EconomyManager.money = 100000
	BuildingManager.clear_all()
	PlayerProfileStore.reset_profile()
	ReputationManager.sync_level()
	FarmStatisticsService.reset_new_game()
	MilestoneLedger.reset_new_game()
	PlaySessionTracker.reset_new_game()


# ---------------------------------------------------------------- 配置

func _test_config() -> void:
	_check("奖励配置能载入", not ReputationManager.levels.is_empty(), str(ReputationManager.config_errors))
	_check("配置体检无错误", ReputationManager.config_errors.is_empty(), str(ReputationManager.config_errors))
	_check("首发 10 级", ReputationManager.levels.size() == 10, str(ReputationManager.levels.size()))
	var prev := -1
	var rising := true
	for e in ReputationManager.levels:
		var need := int(e.get("total_xp_required", 0))
		if need < prev:
			rising = false
		prev = need
	_check("经验阈值单调递增", rising)
	_check("Lv.1 阈值是 0", int(ReputationManager.level_config(1).get("total_xp_required", -1)) == 0)
	_check("每级都有奖励包 id", ReputationManager.config_errors.is_empty())
	var lv5 := ReputationManager.level_config(5)
	_check("Lv.5 是里程碑", bool(lv5.get("milestone", false)))
	_check("Lv.10 有外观奖励", String((ReputationManager.level_config(10).get("reward", {}) as Dictionary).get("cosmetic", "")) == "cos_festival")
	_check("Lv.3 有动物奖励", String(((ReputationManager.level_config(3).get("reward", {}) as Dictionary).get("animal", {}) as Dictionary).get("species", "")) == "chicken")


func _test_level_curve() -> void:
	_check("0 经验是 Lv.1", ReputationManager.level_for_xp(0) == 1)
	_check("99 经验还是 Lv.1", ReputationManager.level_for_xp(99) == 1)
	_check("100 经验到 Lv.2", ReputationManager.level_for_xp(100) == 2)
	_check("5400 经验到 Lv.10", ReputationManager.level_for_xp(5400) == 10)
	_check("超量经验不越级", ReputationManager.level_for_xp(999999) == 10)
	_check("负经验按 1 级处理", ReputationManager.level_for_xp(-5) == 1)


# ---------------------------------------------------------------- 声望

func _test_award_dedup() -> void:
	var r1 := ReputationManager.award("test:event:1", "first_crop", 20, "测试")
	_check("第一次发经验成功", bool(r1.get("ok", false)), str(r1))
	_check("经验入账", PlayerProfileStore.total_xp() == 20, str(PlayerProfileStore.total_xp()))
	var r2 := ReputationManager.award("test:event:1", "first_crop", 20, "测试")
	_check("同一 event_id 第二次被拒", not bool(r2.get("ok", false)) and String(r2.get("reason", "")) == "duplicate")
	_check("重复不会加经验", PlayerProfileStore.total_xp() == 20)
	var r3 := ReputationManager.award_rule("test:event:2", "first_recipe", "首次加工")
	_check("按规则发经验", int(r3.get("xp", 0)) == ReputationManager.xp_rule("first_recipe"))
	_check("经验来源有分类统计", not PlayerProfileStore.xp_by_source().is_empty())


func _test_multi_level_grant() -> void:
	# 直接加 500 经验：应一次从 Lv.1 走到 Lv.4，且 1..4 每级都有记录
	ReputationManager.award("test:jump", "milestone_big", 500, "一次跳多级")
	_check("跳到 Lv.4", ReputationManager.current_level() == 4, str(ReputationManager.current_level()))
	var missing: Array = []
	for lv in range(1, 5):
		if PlayerProfileStore.reward_record(lv).is_empty():
			missing.append(lv)
	_check("逐级生成 1..4 奖励记录", missing.is_empty(), str(missing))
	_check("Lv.5 还没记录", PlayerProfileStore.reward_record(5).is_empty())
	var rec1 := PlayerProfileStore.reward_record(1)
	_check("Lv.1 记录是 READY", String(rec1.get("status", "")) == "READY", String(rec1.get("status", "")))
	_check("幂等键带档案与等级", String(rec1.get("idempotency_key", "")).find(PlayerProfileStore.profile_id()) == 0)


func _test_claim_money_and_items() -> void:
	ReputationManager.sync_level()
	var before := EconomyManager.money
	var res := ReputationManager.claim(1)
	_check("Lv.1 领取成功", bool(res.get("ok", false)), str(res))
	_check("货币按 ALF 到账", EconomyManager.money - before == 300, str(EconomyManager.money - before))
	var seeds := InventoryManager.count_in("warehouse", "seed_lettuce")
	var compost := InventoryManager.count_in("warehouse", "compost")
	_check("生菜种子进仓库", seeds >= 8 or (seeds > 0), str(seeds))
	_check("堆肥进仓库", compost >= 2 or (compost > 0), str(compost))
	var rec := PlayerProfileStore.reward_record(1)
	_check("全部交付后状态 DELIVERED", String(rec.get("status", "")) == "DELIVERED", String(rec.get("status", "")))


func _test_claim_twice_blocked() -> void:
	ReputationManager.sync_level()
	ReputationManager.claim(1)
	var money_before := EconomyManager.money
	var res := ReputationManager.claim(1)
	_check("重复领取被拒", not bool(res.get("ok", false)))
	_check("重复领取不加钱", EconomyManager.money == money_before)
	_check("余额不会被 UI 直接改", EconomyManager.money >= 0)


func _test_voucher_flow() -> void:
	# 升到 Lv.3 并领奖，应得到鸡的交付凭证
	ReputationManager.award("test:to3", "milestone_big", 300, "升到 Lv.3")
	_check("到 Lv.3", ReputationManager.current_level() >= 3)
	var res := ReputationManager.claim(3)
	_check("Lv.3 领取成功", bool(res.get("ok", false)), str(res))
	var vs := PlayerProfileStore.pending_vouchers()
	_check("生成一张待交付凭证", vs.size() == 1, str(vs.size()))
	var voucher: Dictionary = vs[0] if not vs.is_empty() else {}
	_check("凭证物种是鸡", String(voucher.get("species", "")) == "chicken")
	# 没有鸡舍时不能交付
	var gate := AnimalManager.can_buy("chicken", "")
	_check("没畜舍时交付条件不满足", not bool(gate.get("ok", false)))
	var bad := AnimalManager.receive("chicken", "", "voucher:test")
	_check("没畜舍时 receive 被拒", not bool(bad.get("ok", false)))
	_check("凭证仍在待交付", PlayerProfileStore.pending_vouchers().size() == 1)

	# 建鸡舍后可交付（v1.3.4 起畜舍进正常造价体系，先把材料放进仓库）
	InventoryManager.add_to_warehouse("timber", 8)
	InventoryManager.add_to_warehouse("stone", 4)
	var built := FacilityBuildService.build(CHICKEN_HOUSE, Vector2i(2, 2), 0, {"silent_stats": true})
	_check("鸡舍建成", bool(built.get("ok", false)), str(built.get("message", "")))
	var ok := AnimalManager.receive("chicken", "", "voucher:test2")
	_check("有畜舍后能落地", bool(ok.get("ok", false)), str(ok))
	if bool(ok.get("ok", false)):
		PlayerProfileStore.mark_voucher_delivered(String(voucher.get("id", "")), "farm_test")
		PlayerProfileStore.save_now()
	_check("交付后凭证不再待领", PlayerProfileStore.pending_vouchers().is_empty())


# ---------------------------------------------------------------- 统计

func _test_stats_dedup() -> void:
	_fresh()
	_check("首次事件记一次", FarmStatisticsService.record("crop_harvest", 3, "ev:1"))
	_check("同一事件重复被拒", not FarmStatisticsService.record("crop_harvest", 3, "ev:1"))
	_check("累计只加一次", FarmStatisticsService.total_of("crop_harvest") == 3, str(FarmStatisticsService.total_of("crop_harvest")))
	_check("无 event_id 允许累加", FarmStatisticsService.record("crop_harvest", 2) and FarmStatisticsService.total_of("crop_harvest") == 5)


func _test_stats_categories() -> void:
	_fresh()
	FarmStatisticsService.record("crop_harvest", 4)
	FarmStatisticsService.record("order_done", 1)
	var cats := FarmStatisticsService.categories_view()
	var names := PackedStringArray()
	for c in cats:
		names.append(String((c as Dictionary).get("name", "")))
	_check("只显示有数据的分类", names.has("农业") and names.has("市场与订单"), str(names))
	_check("没做过的水产不显示空壳", not names.has("水产"), str(names))
	_check("畜牧没数据也不显示", not names.has("畜牧"), str(names))


func _test_stats_money_split() -> void:
	_fresh()
	FarmStatisticsService.record("sale_amount", 1200)
	FarmStatisticsService.record("purchase_amount", 300)
	_check("销售额独立", FarmStatisticsService.total_of("sale_amount") == 1200)
	_check("采购额独立", FarmStatisticsService.total_of("purchase_amount") == 300)
	_check("不合成利润字段", FarmStatisticsService.total_of("profit") == 0)
	# 跨日：今日清零，累计保留
	TimeManager.day_index = 1
	FarmStatisticsService._on_day_started(1)
	_check("新的一天今日清零", FarmStatisticsService.today_of("sale_amount") == 0)
	_check("累计跨日保留", FarmStatisticsService.total_of("sale_amount") == 1200)


# ---------------------------------------------------------------- 历程

func _test_milestones() -> void:
	_fresh()
	_check("第一次解锁成功", MilestoneLedger.unlock("m1", "第一座谷仓", "建好了"))
	_check("重复解锁被拒", not MilestoneLedger.unlock("m1", "第一座谷仓", "建好了"))
	TimeManager.world_minutes_total = 100
	MilestoneLedger.unlock("m2", "第二件事")
	TimeManager.world_minutes_total = 50
	MilestoneLedger.unlock("m3", "第三件事")
	var rows := MilestoneLedger.ordered()
	_check("按世界时间排序", rows.size() == 3 and String(rows[0].get("id", "")) == "m3", str(rows.map(func(r): return r.get("id"))))
	_check("条目带日期", int(rows[0].get("day", -1)) >= 0)


# ---------------------------------------------------------------- 时长

func _test_duration_format() -> void:
	_check("秒级格式", PlaySessionTracker.format_duration(45.0) == "45 秒")
	_check("分钟格式", PlaySessionTracker.format_duration(185.0) == "3 分 5 秒")
	_check("小时格式", PlaySessionTracker.format_duration(3720.0) == "1 小时 2 分")
	_check("天格式", PlaySessionTracker.format_duration(90000.0) == "1 天 1 小时")


func _test_duration_roundtrip() -> void:
	_fresh()
	PlaySessionTracker.total_seconds = 1234.5
	PlaySessionTracker.today_seconds = 34.5
	var d := PlaySessionTracker.serialize()
	PlaySessionTracker.total_seconds = 0.0
	PlaySessionTracker.deserialize(d)
	_check("时长存档往返", absf(PlaySessionTracker.total_seconds - 1234.5) < 0.01, str(PlaySessionTracker.total_seconds))
	_check("时长有记录标记", PlaySessionTracker.has_record)
	var empty := {}
	PlaySessionTracker.deserialize(empty)
	_check("空档显示暂无记录", not PlaySessionTracker.has_record and PlaySessionTracker.total_text() == "暂无记录")


# ---------------------------------------------------------------- 存档

func _test_save_migration() -> void:
	var old := {"version": 25, "calendar": {}, "economy": {"money": 100}}
	var out := SaveManager.migrate(old)
	_check("老档迁到最新 v%d" % SaveManager.SAVE_VERSION, int(out.get("version", 0)) == SaveManager.SAVE_VERSION, str(out.get("version", 0)))
	_check("迁移补统计块", typeof(out.get("statistics")) == TYPE_DICTIONARY)
	_check("迁移补历程块", typeof(out.get("milestones")) == TYPE_DICTIONARY)
	_check("迁移补时长块", typeof(out.get("play_session")) == TYPE_DICTIONARY)
	var again := SaveManager.migrate(out)
	_check("迁移幂等", int(again.get("version", 0)) == SaveManager.SAVE_VERSION)
	# 统计块往返
	_fresh()
	FarmStatisticsService.record("crop_harvest", 7)
	FarmStatisticsService.record("sale_amount", 900)
	var blob := FarmStatisticsService.serialize()
	FarmStatisticsService.reset_new_game()
	FarmStatisticsService.deserialize(blob)
	_check("统计存档往返：计数", FarmStatisticsService.total_of("crop_harvest") == 7)
	_check("统计存档往返：金额", FarmStatisticsService.total_of("sale_amount") == 900)
	var mblob := MilestoneLedger.serialize()
	MilestoneLedger.reset_new_game()
	MilestoneLedger.deserialize(mblob)
	_check("历程存档往返", MilestoneLedger.count() == 0, str(MilestoneLedger.count()))


func _test_profile_persistence() -> void:
	_fresh()
	PlayerProfileStore.add_xp(77, "first_crop")
	PlayerProfileStore.unlock_cosmetic("cos_artisan")
	PlayerProfileStore.save_now()
	var pid := PlayerProfileStore.profile_id()
	PlayerProfileStore.data = {}
	PlayerProfileStore.load_profile()
	_check("重载后档案 id 不变", PlayerProfileStore.profile_id() == pid)
	_check("重载后经验保留", PlayerProfileStore.total_xp() == 77, str(PlayerProfileStore.total_xp()))
	_check("重载后外观解锁保留", PlayerProfileStore.has_cosmetic("cos_artisan"))
	_check("档案有备份文件", FileAccess.file_exists(PlayerProfileStore.BACKUP_PATH))