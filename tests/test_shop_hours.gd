extends Node
## NPC 店铺营业统一规则：08:00–18:00；每家每周固定轮休一天且互不相同；周日全开。
## 运行：godot --headless --path <project> res://tests/test_shop_hours.tscn

var passed := 0
var failed := 0
var lines: Array = []
const SHOPS := ["seed_shop", "grain_exchange", "furniture_shop", "bennetts_general_store"]


func _ready() -> void:
	print("======== 沃野纪事 店铺营业时间测试 ========")
	TimeManager.running = false
	MarketManager.ensure_loaded()
	_test_hours()
	_test_rest_days()
	_test_closed_blocks_trade()
	_test_livestock_market()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 店铺营业通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


## 周四（无店轮休）：07:59 关、08:00 开、17:59 开、18:00 关
func _test_hours() -> void:
	lines.append("[1] 统一营业时段")
	TimeManager.day_index = 2  # 周四
	for sid in SHOPS:
		_at(7 * 60 + 59)
		_check("%s 07:59 未开门" % sid, not _open(sid))
		_at(8 * 60)
		_check("%s 08:00 开门" % sid, _open(sid))
		_at(17 * 60 + 59)
		_check("%s 17:59 仍营业" % sid, _open(sid))
		_at(18 * 60)
		_check("%s 18:00 打烊" % sid, not _open(sid))


## 每家店各休一天（周一/二/三/五/六），周日全开
func _test_rest_days() -> void:
	lines.append("[2] 每周轮休")
	var days := {}
	for sid in SHOPS:
		var p: Dictionary = MarketManager.merchant_profile(sid)
		var cd: Array = p.get("closed_weekdays", [])
		_check("%s 配了 1 个轮休日" % sid, cd.size() == 1, str(cd))
		if cd.size() == 1:
			days[int(cd[0])] = sid
	_check("四家店的轮休日互不相同", days.size() == SHOPS.size(), str(days))
	for sid in SHOPS:
		var cd: Array = MarketManager.merchant_profile(sid).get("closed_weekdays", [])
		if cd.size() != 1:
			continue
		var wd := int(cd[0])
		TimeManager.day_index = posmod(wd - 1, 7)  # day_index+1 ≡ wd
		_at(12 * 60)
		_check("%s 轮休日 12:00 关" % sid, not _open(sid))
		_check("%s 轮休提示是「今日休息」" % sid,
			String(MarketManager.shop_status(sid).get("reason", "")) == "今日休息")
	# 周日（day_index 5）全部开门
	TimeManager.day_index = 5
	_at(12 * 60)
	var all_open := true
	for sid in SHOPS:
		all_open = all_open and _open(sid)
	_check("周日四家店全开门", all_open)


func _test_closed_blocks_trade() -> void:
	lines.append("[3] 关门拒绝交易")
	TimeManager.day_index = 6  # 周一，种子店轮休
	_at(12 * 60)
	MarketManager.select_shop("seed_shop")
	var r: Dictionary = MarketManager.buy("seed_corn", 1)
	_check("轮休日买不了", not bool(r.get("ok", true)), str(r))
	_check("提示今日休息", String(r.get("message", "")).contains("休息"), String(r.get("message", "")))
	# 开门日同一件能买
	TimeManager.day_index = 2
	_at(9 * 60)
	MarketManager.select_shop("seed_shop")
	_check("开门日能买", bool(MarketManager.buy("seed_corn", 1).get("ok", false)))


func _test_livestock_market() -> void:
	lines.append("[4] 牲畜市场")
	TimeManager.day_index = 2
	_at(7 * 60 + 59)
	_check("牲畜市场 07:59 未开市", not bool(LivestockTradeService.market_status().get("open", true)))
	_at(8 * 60)
	_check("牲畜市场 08:00 开市", bool(LivestockTradeService.market_status().get("open", false)))
	_at(18 * 60)
	_check("牲畜市场 18:00 收市", not bool(LivestockTradeService.market_status().get("open", true)))
	TimeManager.day_index = 4  # 周六
	_at(12 * 60)
	_check("牲畜市场周六休市", not bool(LivestockTradeService.market_status().get("open", true)))
	var r: Dictionary = LivestockTradeService.quote("chicken", 1)
	_check("休市时报价被拒", not bool(r.get("ok", true)) and String(r.get("reason", "")) == "closed", str(r))


func _open(sid: String) -> bool:
	return bool(MarketManager.shop_status(sid).get("open", false))


func _at(minute_of_day: int) -> void:
	TimeManager.total_minutes = minute_of_day
	TimeManager.world_minutes_total = TimeManager.day_index * 1440 + minute_of_day
