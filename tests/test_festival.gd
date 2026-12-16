extends Node
## 村镇节庆（秋收节）测试
## 覆盖：只有当天才有摊 / 时段外收摊 / 祭品数量不足 / 成色不足 /
##      交齐开席发回礼 / 已开席不再收 / 跨年重开 / 存档往返。
## 运行：godot --headless --path <project> res://tests/test_festival.tscn

var passed := 0
var failed := 0
var lines: Array = []

const FID := "harvest_festival"


func _ready() -> void:
	print("======== 沃野纪事 村镇节庆测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_data()
	_test_today_gate()
	_test_time_gate()
	_test_short()
	_test_quality_gate()
	_test_full_offering()
	_test_done_and_next_year()
	_test_save_roundtrip()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 村镇节庆通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


## 把日历摆到"秋 14 日 10:00"
func _set_festival_day() -> void:
	TimeManager.year = 1
	TimeManager.season = 2
	TimeManager.day = 14
	TimeManager.total_minutes = 600


func _fresh() -> void:
	FestivalManager.reset_new_game()
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	_set_festival_day()


# ---------------------------------------------------------------- F1 数据
func _test_data() -> void:
	print("[F1] 节庆数据")
	var d := FestivalManager.get_def(FID)
	_check("节庆存在", not d.is_empty())
	_check("名字是秋收节", String(d.get("name", "")) == "秋收节", String(d.get("name", "")))
	_check("排在秋季第 14 天", int(d.get("season", -1)) == 2 and int(d.get("day", -1)) == 14, str(d))
	var offering: Dictionary = d.get("offering", {})
	_check("祭品是南瓜 3 + 面包 2",
		int(offering.get("crop_pumpkin", 0)) == 3 and int(offering.get("food_cheese_bread", 0)) == 2, str(offering))
	_check("面包要求精致以上",
		String((d.get("min_quality", {}) as Dictionary).get("food_cheese_bread", "")) == "fine")


# ---------------------------------------------------------------- F2 只有当天
func _test_today_gate() -> void:
	print("[F2] 只有当天才有摊")
	_fresh()
	_check("秋 14 日：今天是秋收节", FestivalManager.is_today(FID))
	_check("今天有摊", FestivalManager.has_stall_today())
	TimeManager.day = 13
	_check("前一天没有", not FestivalManager.is_today(FID))
	_check("前一天不生成摊位", not FestivalManager.has_stall_today())
	TimeManager.day = 14
	TimeManager.season = 1
	_check("换个季节就没有", not FestivalManager.is_today(FID))


# ---------------------------------------------------------------- F3 时段
func _test_time_gate() -> void:
	print("[F3] 开摊时段")
	_fresh()
	TimeManager.total_minutes = 479
	_check("07:59 还没开", not FestivalManager.is_open(FID))
	TimeManager.total_minutes = 480
	_check("08:00 开摊", FestivalManager.is_open(FID))
	TimeManager.total_minutes = 1139
	_check("18:59 还开着", FestivalManager.is_open(FID))
	TimeManager.total_minutes = 1140
	_check("19:00 收摊", not FestivalManager.is_open(FID))
	_check("收摊后不生成摊位", not FestivalManager.has_stall_today())


# ---------------------------------------------------------------- F4 数量不足
func _test_short() -> void:
	print("[F4] 数量不够")
	_fresh()
	InventoryManager.add_batch_to("bag", "crop_pumpkin", 1, 0, "test", "UNKNOWN")
	var r := FestivalManager.deliver(FID, "crop_pumpkin")
	_check("1 个南瓜交不了 3 个的量", not bool(r.get("ok", true)), str(r))
	_check("拒绝码是 SHORT", String(r.get("code", "")) == "SHORT", String(r.get("code", "")))
	_check("一个都没扣", InventoryManager.get_count("crop_pumpkin") == 1, str(InventoryManager.get_count("crop_pumpkin")))
	_check("进度还是 0", FestivalManager.delivered(FID, "crop_pumpkin") == 0)


# ---------------------------------------------------------------- F5 成色不足
func _test_quality_gate() -> void:
	print("[F5] 成色不够")
	_fresh()
	InventoryManager.add_batch_to("bag", "food_cheese_bread", 2, 0, "test", "common")
	var r := FestivalManager.deliver(FID, "food_cheese_bread")
	_check("普通面包交不了", not bool(r.get("ok", true)), str(r))
	_check("提示点名要精致", String(r.get("message", "")).contains("精致"), String(r.get("message", "")))
	_check("面包没被扣走", InventoryManager.get_count("food_cheese_bread") == 2)
	# 换成一精致一普通：还差一份
	InventoryManager.add_batch_to("bag", "food_cheese_bread", 1, 0, "test", "fine")
	var r2 := FestivalManager.deliver(FID, "food_cheese_bread")
	_check("只有一份达标也交不了", not bool(r2.get("ok", true)), str(r2))
	_check("低档面包仍留着", InventoryManager.quality_count_at_least("bag", "food_cheese_bread", "common") == 3,
		str(InventoryManager.quality_count_at_least("bag", "food_cheese_bread", "common")))


# ---------------------------------------------------------------- F6 交齐开席
func _test_full_offering() -> void:
	print("[F6] 交齐开席")
	_fresh()
	InventoryManager.add_batch_to("bag", "crop_pumpkin", 3, 0, "test", "UNKNOWN")
	InventoryManager.add_batch_to("bag", "food_cheese_bread", 2, 0, "test", "fine")
	var money0 := EconomyManager.money
	var r1 := FestivalManager.deliver(FID, "crop_pumpkin")
	_check("南瓜交成功", bool(r1.get("ok", false)), str(r1))
	_check("还没开席", not FestivalManager.rewarded(FID))
	_check("南瓜扣完", InventoryManager.get_count("crop_pumpkin") == 0)
	var r2 := FestivalManager.deliver(FID, "food_cheese_bread")
	_check("面包交成功", bool(r2.get("ok", false)), str(r2))
	_check("两份都齐 → 已开席", FestivalManager.rewarded(FID))
	_check("钱到账 300", EconomyManager.money == money0 + 300, str(EconomyManager.money - money0))
	_check("回礼给到背包（蜂蜜 3）", InventoryManager.get_count("honey") >= 3, str(InventoryManager.get_count("honey")))
	_check("完成消息提到回礼", String(r2.get("message", "")).contains("回礼"), String(r2.get("message", "")))


# ---------------------------------------------------------------- F7 已开席 / 跨年
func _test_done_and_next_year() -> void:
	print("[F7] 已开席与明年")
	_fresh()
	InventoryManager.add_batch_to("bag", "crop_pumpkin", 3, 0, "test", "UNKNOWN")
	InventoryManager.add_batch_to("bag", "food_cheese_bread", 2, 0, "test", "fine")
	FestivalManager.deliver(FID, "crop_pumpkin")
	FestivalManager.deliver(FID, "food_cheese_bread")
	_check("已开席", FestivalManager.rewarded(FID))
	InventoryManager.add_batch_to("bag", "crop_pumpkin", 3, 0, "test", "UNKNOWN")
	var r := FestivalManager.deliver(FID, "crop_pumpkin")
	_check("今年不能再交", not bool(r.get("ok", true)), str(r))
	_check("拒绝码是 FESTIVAL_DONE", String(r.get("code", "")) == "FESTIVAL_DONE", String(r.get("code", "")))
	# 明年：同一份日历但年份 +1，重置
	TimeManager.year = 2
	_check("明年不算已开席", not FestivalManager.rewarded(FID))
	var r2 := FestivalManager.deliver(FID, "crop_pumpkin")
	_check("明年可以重新交", bool(r2.get("ok", false)), str(r2))


# ---------------------------------------------------------------- F8 存档
func _test_save_roundtrip() -> void:
	print("[F8] 存档往返")
	_fresh()
	InventoryManager.add_batch_to("bag", "crop_pumpkin", 3, 0, "test", "UNKNOWN")
	FestivalManager.deliver(FID, "crop_pumpkin")
	var blob := FestivalManager.serialize()
	FestivalManager.reset_new_game()
	_check("清空后进度归零", FestivalManager.delivered(FID, "crop_pumpkin") == 0)
	FestivalManager.deserialize(blob)
	_check("读档后进度回来", FestivalManager.delivered(FID, "crop_pumpkin") == 3,
		str(FestivalManager.delivered(FID, "crop_pumpkin")))
	_check("读档后年份对得上", not FestivalManager.rewarded(FID))
	_check("祭品行读得出来", FestivalManager.offering_lines(FID).size() == 2,
		str(FestivalManager.offering_lines(FID).size()))
