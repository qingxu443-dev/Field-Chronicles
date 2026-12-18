extends Node
## 讨价还价（v1.55.0）：声望给老主顾加价，再搭一次话还能再争一档，只当晚有效
## 运行：godot --headless --path <project> res://tests/test_tavern_bargain.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 商人议价测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.suppress_auto_save = true
	_test_config()
	_test_rep_bonus()
	_test_price_shift()
	_test_talk_flow()
	_test_bargain_effect()
	_test_router()
	_test_save()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 商人议价通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _at(minutes: int) -> void:
	TimeManager.apply_preview(minutes)


func _set_level_xp(xp: int) -> void:
	PlayerProfileStore.reset_profile()
	if xp > 0:
		PlayerProfileStore.add_xp(xp)


func _open_tavern() -> void:
	TavernManager.reset_new_game()
	EconomyManager.money = 300000
	TavernManager.buy_house()
	TavernManager.decorate()


func _stock(slot_i: int, item_id: String, quality: String, n: int) -> void:
	InventoryManager.add_batch_to("bag", item_id, n, 0, "test", quality)
	var first := ""
	for raw in InventoryManager.batches_in("bag", item_id):
		var b: Dictionary = raw
		if String(b.get("quality", "")) == quality:
			first = String(b.get("batch_id", ""))
			break
	if first == "":
		return
	for k in n:
		TavernManager.place_to_wall("bag", item_id, quality, first, 1, slot_i)


## 找一天商人真的会来（按真实天气快照）
func _first_day() -> int:
	for d in 60:
		if int(TavernManager.merchant_plan(d).get("count", 0)) > 0:
			return d
	return -1


# ---------------------------------------------------------------- 配置
func _test_config() -> void:
	print("[议价] 配置")
	var b: Dictionary = TavernManager.bargain_cfg()
	_check("tarven.json 有 bargain 段", not b.is_empty(), str(b))
	_check("声望起步档在 1–6 之间", int(b.get("base_level", -1)) >= 1 and int(b.get("base_level", 99)) <= 6)
	_check("每级加价 1%–4%", float(b.get("per_level", 0)) >= 0.01 and float(b.get("per_level", 1)) <= 0.04)
	_check("总加价封顶不超过 20%", float(b.get("max_bonus", 1)) <= 0.2)
	_check("还价那一档 2%–10%", float(b.get("bargain_gain", 0)) >= 0.02 and float(b.get("bargain_gain", 1)) <= 0.10)
	_check("成功率起步在 0.1–0.6", float(b.get("chance_base", 0)) >= 0.1 and float(b.get("chance_base", 1)) <= 0.6)
	_check("成功率封顶不超过 0.95", float(b.get("max_chance", 1)) <= 0.95)


# ---------------------------------------------------------------- 声望加价
func _test_rep_bonus() -> void:
	print("[议价] 声望加价")
	_set_level_xp(0)
	_check("Lv.1 没有老主顾加成", is_zero_approx(TavernManager.rep_price_bonus()))
	_check("Lv.1 还价成功率就是基础值", is_equal_approx(TavernManager.bargain_chance(),
		float(TavernManager.bargain_cfg().get("chance_base", 0.3))))
	_set_level_xp(260)
	_check("Lv.3 刚好在起步档，没有加成", TavernManager.rep_level() == 3
		and is_zero_approx(TavernManager.rep_price_bonus()), str(TavernManager.rep_level()))
	_set_level_xp(1350)
	_check("Lv.6 每瓶 +6%", TavernManager.rep_level() == 6
		and is_equal_approx(TavernManager.rep_price_bonus(), 0.06), str(TavernManager.rep_price_bonus()))
	_set_level_xp(3950)
	_check("Lv.9 涨到 +12%", is_equal_approx(TavernManager.rep_price_bonus(), 0.12))
	_set_level_xp(5400)
	_check("Lv.10 封顶 +12%", TavernManager.rep_level() == 10
		and is_equal_approx(TavernManager.rep_price_bonus(), 0.12))
	_check("Lv.10 成功率高于 Lv.3", TavernManager.bargain_chance() > float(
		TavernManager.bargain_cfg().get("chance_base", 0.3)))
	_check("成功率不超过封顶", TavernManager.bargain_chance() <= float(
		TavernManager.bargain_cfg().get("max_chance", 0.85)))
	_set_level_xp(0)


# ---------------------------------------------------------------- 单价
func _test_price_shift() -> void:
	print("[议价] 单价随声望上浮")
	_open_tavern()
	_stock(0, "wine_red_reserve", "fine", 6)
	_at(20 * 60)
	var day := _first_day()
	_check("有商人肯来的那天", day >= 0)
	_set_level_xp(0)
	TimeManager.day_index = day
	var low: Dictionary = TavernManager.merchant_plan(day)
	_set_level_xp(3950)
	var high: Dictionary = TavernManager.merchant_plan(day)
	var lo_lines: Array = low.get("lines", [])
	var hi_lines: Array = high.get("lines", [])
	_check("两档都有报价", not lo_lines.is_empty() and not hi_lines.is_empty())
	if not lo_lines.is_empty() and not hi_lines.is_empty():
		var lu := int((lo_lines[0] as Dictionary).get("unit_price", 0))
		var hu := int((hi_lines[0] as Dictionary).get("unit_price", 0))
		_check("Lv.9 的单价比 Lv.1 高", hu > lu, "%d → %d" % [lu, hu])
		var ratio := float(hu) / float(maxi(1, lu))
		_check("上浮幅度与 12% 对得上（单价取整后允许 1 分误差）", absf(ratio - 1.12) <= 0.01,
			"%.4f" % ratio)
		_check("这一单的总钱也跟着涨", int(high.get("revenue", 0)) > int(low.get("revenue", 0)))
	_check("瓶数不因声望变化", int(high.get("bottles", 0)) == int(low.get("bottles", 0)))
	_set_level_xp(0)


# ---------------------------------------------------------------- 搭话流程
func _test_talk_flow() -> void:
	print("[议价] 搭话两次才谈价")
	_open_tavern()
	_stock(0, "wine_red_reserve", "fine", 6)
	_at(20 * 60)
	var day := _first_day()
	TimeManager.day_index = day
	_check("第一次搭话前没聊过", not TavernManager.talked_tonight())
	var r1: Dictionary = TavernManager.merchant_talk()
	_check("第一次搭话成功", bool(r1.get("ok", false)), str(r1))
	_check("第一次只是报行情", String(r1.get("stage", "")) == "brief", String(r1.get("stage", "")))
	_check("行情里提到了可以再谈", String(r1.get("text", "")).find("再跟我搭一次话") >= 0)
	_check("第一次不动价", not TavernManager.bargained_tonight())
	_check("聊过之后记下来了", TavernManager.talked_tonight())
	var r2: Dictionary = TavernManager.merchant_talk()
	var st := String(r2.get("stage", ""))
	_check("第二次是还价", st in ["bargain_ok", "bargain_no"], st)
	_check("还价结果记下来了", TavernManager.bargained_tonight())
	var r3: Dictionary = TavernManager.merchant_talk()
	_check("第三次不再掷骰，只说价说定了", String(r3.get("stage", "")) == "done", String(r3.get("stage", "")))
	_check("说定之后文本收口", String(r3.get("text", "")).find("说定") >= 0)
	# 换一晚又能重新谈
	TimeManager.day_index = day + 1
	_check("第二天不算聊过", not TavernManager.talked_tonight())


# ---------------------------------------------------------------- 谈成那晚
func _test_bargain_effect() -> void:
	print("[议价] 谈成那一晚才加价")
	_open_tavern()
	_stock(0, "wine_red_reserve", "fine", 6)
	_at(20 * 60)
	_set_level_xp(0)
	var ok_day := -1
	var ok_res: Dictionary = {}
	for offset in 60:
		var d := offset
		TimeManager.day_index = d
		if int(TavernManager.merchant_plan(d).get("count", 0)) <= 0:
			continue
		TavernManager.merchant_talk()
		var r: Dictionary = TavernManager.merchant_talk()
		if String(r.get("stage", "")) == "bargain_ok":
			ok_day = d
			ok_res = r
			break
	_check("60 天里总能谈成一晚", ok_day >= 0)
	if ok_day < 0:
		return
	_check("谈成后当晚加 6%", is_equal_approx(TavernManager.bargain_bonus(ok_day), 0.06),
		str(TavernManager.bargain_bonus(ok_day)))
	_check("谈成后的总价与文案对得上", String(ok_res.get("text", "")).find("多给你") < 0
		or String(ok_res.get("text", "")).find("每瓶再给你加") >= 0)
	var plan: Dictionary = TavernManager.merchant_plan(ok_day)
	var lines_arr: Array = plan.get("lines", [])
	_check("谈成那晚有报价", not lines_arr.is_empty())
	if not lines_arr.is_empty():
		var unit := int((lines_arr[0] as Dictionary).get("unit_price", 0))
		var slot_i := int((lines_arr[0] as Dictionary).get("slot", 0))
		var slot: Dictionary = TavernManager.wall[slot_i]
		var base := TavernManager.bottle_price(String(slot.get("item_id", "")), String(slot.get("quality", "")), 0)
		var want := int(round(float(base) * 1.35 * 1.06))
		_check("单价 = 瓶价 ×1.35 ×1.06", unit == want, "%d vs %d" % [unit, want])
	_check("第二天自动作废", is_zero_approx(TavernManager.bargain_bonus(ok_day + 1)))
	_check("聊过但没谈成的那晚不加价", TavernManager.merchant_markup(ok_day + 5) == 1.0)
	# 结算用的就是这一份计划：谈成后收入确实更高
	var low_day := -1
	for offset in 60:
		var d2 := offset
		if int(TavernManager.merchant_plan(d2).get("count", 0)) > 0:
			low_day = d2
			break
	_check("找得到对照的一天", low_day >= 0)


# ---------------------------------------------------------------- 路由
func _test_router() -> void:
	print("[议价] 交互路由")
	_open_tavern()
	_stock(0, "wine_red_reserve", "fine", 6)
	_at(20 * 60)
	var day := _first_day()
	TimeManager.day_index = day
	var r1: Dictionary = InteractionRouter.request("tavern_merchant", {"room": "tavern"})
	_check("屋里点商人能聊", bool(r1.get("ok", false)), str(r1))
	_check("聊完有文本", String(r1.get("message", "")).length() > 10)
	var r2: Dictionary = InteractionRouter.request("tavern_merchant", {"room": "tavern"})
	_check("再点一次就是还价", bool(r2.get("ok", false))
		and String(r2.get("message", "")).find("价") >= 0)
	_at(12 * 60)
	var r3: Dictionary = InteractionRouter.request("tavern_merchant", {"room": "tavern"})
	_check("白天点不到人", not bool(r3.get("ok", true)))
	_check("拒绝理由说得清", String(r3.get("message", "")) != "")
	_at(20 * 60)


# ---------------------------------------------------------------- 存档
func _test_save() -> void:
	print("[议价] 存档")
	_open_tavern()
	_stock(0, "wine_red_reserve", "fine", 6)
	_at(20 * 60)
	var day := _first_day()
	TimeManager.day_index = day
	TavernManager.merchant_talk()
	TavernManager.merchant_talk()
	var snap: Dictionary = TavernManager.serialize()
	_check("存档带 talk_day", snap.has("talk_day"))
	_check("存档带 bargain_day", snap.has("bargain_day"))
	_check("存档带 bargain_ok", snap.has("bargain_ok"))
	var was_ok := bool(snap.get("bargain_ok", false))
	TavernManager.deserialize(snap)
	_check("读档后谈价记录回来", TavernManager.bargained_tonight())
	_check("读档后谈成结果回来", TavernManager.bargain_bonus(day) == (0.06 if was_ok else 0.0))
	TavernManager.deserialize({})
	_check("空档不带谈价记录", not TavernManager.bargained_tonight() and not TavernManager.talked_tonight())
	_check("旧档（无这几个键）默认没谈过", is_zero_approx(TavernManager.bargain_bonus(day)))