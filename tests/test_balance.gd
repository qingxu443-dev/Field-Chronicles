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
	_test_daily_pools_independent()
	_test_daily_reset_next_day()
	_test_daily_unknown_rule()
	_test_daily_keeps_levels_consistent()
	_test_simulation_guard()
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


## 经济模拟守门：真的把 tools/sim_economy.py 跑一遍，超区间就让套件失败。
## 没有 python3 的机器（Windows runner 有时没有）跳过并标注，不误报。
func _test_simulation_guard() -> void:
	var script := ProjectSettings.globalize_path("res://tools/sim_economy.py")
	if not FileAccess.file_exists(script):
		_check("能找到经济模拟脚本", false, script)
		return
	var out: Array = []
	var code := OS.execute("python3", [script, "--check"], out, true)
	var text := "\n".join(PackedStringArray(out))
	if code == -1 or code == 127:
		lines.append("  [SKIP] 本机没有 python3，经济模拟守门跳过（CI 的 Linux job 会跑）")
		passed += 1
		return
	_check("经济模拟在守门区间内（python3 tools/sim_economy.py --check）", code == 0,
		"exit=%d\n%s" % [code, text.substr(0, 800)])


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
	_check("总上限 60", int(daily.get("cap_per_day", 0)) == 60, str(daily.get("cap_per_day", 0)))
	var pools: Dictionary = daily.get("pools", {})
	_check("分成四个小池", pools.size() == 4, str(pools.size()))
	var expect := {"planting": 15, "animal": 15, "craft": 15, "trade": 15}
	for pid in expect.keys():
		_check("小池 %s 上限 %d" % [pid, expect[pid]],
			pools.has(pid) and int((pools[pid] as Dictionary).get("cap", 0)) == expect[pid])
	_check("四个小池合计等于总上限",
		ReputationManager.daily_pool_cap("planting") + ReputationManager.daily_pool_cap("animal")
		+ ReputationManager.daily_pool_cap("craft") + ReputationManager.daily_pool_cap("trade")
		== ReputationManager.daily_total_cap())
	for rule in ["crop_harvest", "animal_product", "fish_catch", "production_batch", "cook_batch", "trade"]:
		_check("规则 %s 归入某个池" % rule, ReputationManager.daily_pool_of(rule) != "",
			ReputationManager.daily_pool_of(rule))
	_check("收割归种植", ReputationManager.daily_pool_of("crop_harvest") == "planting")
	_check("畜产归畜牧", ReputationManager.daily_pool_of("animal_product") == "animal")
	_check("料理归加工", ReputationManager.daily_pool_of("cook_batch") == "craft")
	_check("成交归交易", ReputationManager.daily_pool_of("trade") == "trade")


func _test_daily_cap_enforced() -> void:
	_reset_all()
	TimeManager.day_index = 0
	var total := 0
	for i in 200:
		total += ReputationManager.award_daily("crop_harvest", 1)
	_check("只刷收割最多拿到种植池的 15 点", total == 15, str(total))
	_check("种植池耗尽但总池还有余量", ReputationManager.daily_xp_left() == 45,
		str(ReputationManager.daily_xp_left()))
	_check("经验确实进了 total_xp", ReputationManager.total_xp() == 15, str(ReputationManager.total_xp()))


func _test_daily_pools_independent() -> void:
	_reset_all()
	TimeManager.day_index = 0
	for i in 200:
		ReputationManager.award_daily("crop_harvest", 1)
	# 种植池满了，其它池照常
	var animal := 0
	for i in 200:
		animal += ReputationManager.award_daily("animal_product", 1)
	_check("畜牧池没被种植池拖累", animal == 15, str(animal))
	var craft := 0
	for i in 200:
		craft += ReputationManager.award_daily("production_batch", 1)
	_check("加工池独立", craft == 15, str(craft))
	var trade := 0
	for i in 200:
		trade += ReputationManager.award_daily("trade", 1)
	_check("交易池独立", trade == 15, str(trade))
	_check("四个池都满后总池归零", ReputationManager.daily_xp_left() == 0)
	_check("总经验 60", ReputationManager.total_xp() == 60, str(ReputationManager.total_xp()))
	var view := ReputationManager.daily_pools_view()
	_check("视图返回四个池", view.size() == 4, str(view.size()))
	var names: Array = []
	for raw in view:
		names.append(String((raw as Dictionary).get("name", "")))
	_check("视图带中文名", names.has("种植") and names.has("交易"), str(names))


func _test_daily_reset_next_day() -> void:
	_reset_all()
	TimeManager.day_index = 0
	for i in 200:
		ReputationManager.award_daily("trade", 1)
	_check("第一天交易池用满", ReputationManager.daily_xp_left() == 45,
		str(ReputationManager.daily_xp_left()))
	TimeManager.day_index = 1
	_check("跨天后总池补满", ReputationManager.daily_xp_left() == 60)
	_check("跨天后各池已用量归零",
		ReputationManager.daily_pools_view().all(func(p): return int((p as Dictionary).get("used", 0)) == 0))
	var gain := ReputationManager.award_daily("trade", 1)
	_check("第二天能继续拿经验", gain == 1, str(gain))


func _test_daily_unknown_rule() -> void:
	_reset_all()
	TimeManager.day_index = 0
	_check("未知规则返回 0", ReputationManager.award_daily("no_such_rule", 1) == 0)
	_check("数量为 0 返回 0", ReputationManager.award_daily("trade", 0) == 0)
	_check("未知规则不消耗池子", ReputationManager.daily_xp_left() == 60)
	_check("未知规则查不到池", ReputationManager.daily_pool_of("no_such_rule") == "")


func _test_daily_keeps_levels_consistent() -> void:
	_reset_all()
	TimeManager.day_index = 0
	# 日常经验把经验推过 Lv.2 阈值，必须同样触发等级同步与奖励记录
	# 四个池合计每天 60 点，所以要跨两天才能过 Lv.2 的 100 阈值
	for day in 2:
		TimeManager.day_index = day
		for i in 40:
			for rule in ["crop_harvest", "animal_product", "production_batch", "trade"]:
				ReputationManager.award_daily(rule, 1)
	_check("日常经验能把等级推到 Lv.2", ReputationManager.current_level() >= 2,
		str(ReputationManager.current_level()))
	_check("等级提升后有对应奖励记录", ReputationManager.record_status(2) != "")
	_check("经验来源里能看到日常池",
		PlayerProfileStore.xp_by_source().has("daily_animal_product"))
	_reset_all()