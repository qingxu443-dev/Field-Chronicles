extends Node
## 数值基线测试（D22）：把"经经济模拟复核过"的声望曲线、奖励总额、日常经验池
## 钉成断言，防止后续改动无意推翻平衡结论。
## 运行：godot --headless --path <project> res://tests/test_balance.tscn

var passed := 0
var failed := 0
var lines: Array = []

const EXPECT_THRESHOLDS := [0, 100, 260, 500, 850, 1350, 2000, 2850, 3950, 5400]
const EXPECT_MONEY_TOTAL := 15150


func _ready() -> void:
	print("======== 沃野纪事 数值基线测试（声望/经济）========")
	TimeManager.running = false
	_test_thresholds()
	_test_reward_total()
	_test_daily_pool_config()
	_test_daily_cap_enforced()
	_test_daily_reset_next_day()
	_test_daily_unknown_rule()
	_test_daily_keeps_levels_consistent()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 基线通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _reset_all() -> void:
	PlayerProfileStore.reset_profile()
	TimeManager.day_index = 0


func _test_thresholds() -> void:
	var got: Array = []
	for row in ReputationManager.levels:
		got.append(int((row as Dictionary).get("total_xp_required", -1)))
	_check("十级阈值与模拟结论一致", got == EXPECT_THRESHOLDS, str(got))
	var prev := -1
	var rising := true
	for v in got:
		if int(v) <= prev:
			rising = false
		prev = int(v)
	_check("阈值严格递增", rising)


func _test_reward_total() -> void:
	var total := 0
	for row in ReputationManager.levels:
		var rw: Dictionary = (row as Dictionary).get("reward", {})
		total += int(rw.get("money", 0))
	_check("十级货币奖励合计 15,150 ALF", total == EXPECT_MONEY_TOTAL, str(total))
	_check("每级都有奖励包 id", ReputationManager.levels.all(
		func(e): return String((e as Dictionary).get("reward_bundle_id", "")) != ""))
	_check("配置体检无错误", ReputationManager.config_errors.is_empty(),
		str(ReputationManager.config_errors))


func _test_daily_pool_config() -> void:
	var daily: Dictionary = ReputationManager.config.get("daily_xp", {})
	_check("配置里有日常经验池", not daily.is_empty())
	_check("每日上限 60", int(daily.get("cap_per_day", 0)) == 60, str(daily.get("cap_per_day", 0)))
	var rules: Dictionary = daily.get("rules", {})
	for key in ["crop_harvest", "animal_product", "fish_catch", "production_batch", "cook_batch", "trade"]:
		_check("日常池覆盖 %s" % key, rules.has(key) and int(rules[key]) > 0)


func _test_daily_cap_enforced() -> void:
	_reset_all()
	TimeManager.day_index = 0
	var total := 0
	for i in 200:
		total += ReputationManager.award_daily("crop_harvest", 1)
	_check("连刷 200 次收割只拿到 60 点", total == 60, str(total))
	_check("日常池耗尽后剩余为 0", ReputationManager.daily_xp_left() == 0)
	var xp := ReputationManager.total_xp()
	_check("经验确实进了 total_xp", xp == 60, str(xp))


func _test_daily_reset_next_day() -> void:
	_reset_all()
	TimeManager.day_index = 0
	for i in 200:
		ReputationManager.award_daily("trade", 1)
	_check("第一天用满", ReputationManager.daily_xp_left() == 0)
	TimeManager.day_index = 1
	_check("跨天后池子补满", ReputationManager.daily_xp_left() == 60)
	var gain := ReputationManager.award_daily("trade", 1)
	_check("第二天能继续拿经验", gain == 1, str(gain))


func _test_daily_unknown_rule() -> void:
	_reset_all()
	TimeManager.day_index = 0
	_check("未知规则返回 0", ReputationManager.award_daily("no_such_rule", 1) == 0)
	_check("数量为 0 返回 0", ReputationManager.award_daily("trade", 0) == 0)
	_check("未知规则不消耗池子", ReputationManager.daily_xp_left() == 60)


func _test_daily_keeps_levels_consistent() -> void:
	_reset_all()
	TimeManager.day_index = 0
	# 日常经验把经验推过 Lv.2 阈值，必须同样触发等级同步与奖励记录
	# 每天只有 60 点池子，所以要跨两天才能过 Lv.2 阈值
	var guard := 0
	while ReputationManager.total_xp() < 100 and guard < 90:
		TimeManager.day_index = guard / 30
		ReputationManager.award_daily("animal_product", 1)
		guard += 1
	_check("日常经验能把等级推到 Lv.2", ReputationManager.current_level() >= 2,
		str(ReputationManager.current_level()))
	_check("等级提升后有对应奖励记录", ReputationManager.record_status(2) != "")
	_check("经验来源里能看到日常池",
		PlayerProfileStore.xp_by_source().has("daily_animal_product"))
	_reset_all()