extends Node
## 追偿终态（WAIVED / CLOSED_UNCOLLECTIBLE）测试
## 语义：终态只关账，不印钱也不烧钱；信用分不在本轮改动（规格未定）。
## 运行：godot --headless --path <project> res://tests/test_claim_terminal.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 追偿终态测试 ========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_fresh()
	_test_waive()
	_fresh()
	_test_write_off()
	_fresh()
	_test_guards()
	_fresh()
	_test_save()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 追偿终态通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _fresh() -> void:
	TimeManager.day_index = 10
	TimeManager.day = 11
	TimeManager.season = 0
	TimeManager.year = 1
	TimeManager.total_minutes = 8 * 60
	TimeManager.world_minutes_total = 8 * 60
	EconomyManager.reset()
	EconomyManager.money = 2000
	MarketManager.reset()


func _make_claim(tid: String, amount: int, paid: int, day: int = 0) -> String:
	MarketManager._create_claim(tid, day, "wheat", 5, amount, paid, 3)
	return "claim_%s_%d" % [tid, day]


# ---------------------------------------------------------------- T1 放弃
func _test_waive() -> void:
	print("[T1] 放弃（WAIVED）")
	var cid := _make_claim("ct_waive", 200, 50)
	var money0 := int(EconomyManager.money)
	var cl: Dictionary = MarketManager.claims[cid]
	var out := MarketManager.claim_outstanding(cl)
	_check("未结 150", out == 150, str(out))
	var r := MarketManager.waive_claim(cid, "玩家放弃")
	_check("放弃成功", bool(r.get("ok", false)), String(r.get("message", "")))
	var closed := int(r.get("closed", 0))
	_check("关账金额 = 未结（含逾期利息）", closed >= 150, str(closed))
	_check("状态变 WAIVED", String(r.get("status", "")) == "WAIVED")
	_check("状态名是中文", MarketManager.claim_status_name("WAIVED") == "已放弃")
	var after: Dictionary = MarketManager.claims[cid]
	_check("写入 closed_day", int(after.get("closed_day", -1)) == 10)
	_check("写入理由", String(after.get("close_reason", "")) == "玩家放弃")
	_check("写入核销金额与关账金额一致", int(after.get("written_off_alf", 0)) == closed)
	_check("关账总额累计一致", MarketManager.closed_claims_total() == closed, str(MarketManager.closed_claims_total()))
	_check("坏账总额没被算成坏账", MarketManager.bad_debt() == 0, str(MarketManager.bad_debt()))
	_check("玩家钱没动", int(EconomyManager.money) == money0, "%d→%d" % [money0, int(EconomyManager.money)])
	_check("未结列表里不再出现", MarketManager.claims_view(true).is_empty(), str(MarketManager.claims_view(true).size()))
	_check("全量列表里还在", MarketManager.claims_view(false).size() == 1)


# ---------------------------------------------------------------- T2 核销
func _test_write_off() -> void:
	print("[T2] 坏账核销（CLOSED_UNCOLLECTIBLE）")
	var cid := _make_claim("ct_wo", 400, 0)
	var money0 := int(EconomyManager.money)
	var r := MarketManager.write_off_claim(cid, "收不回")
	_check("核销成功", bool(r.get("ok", false)), String(r.get("message", "")))
	var closed := int(r.get("closed", 0))
	_check("核销金额 = 未结（含逾期利息）", closed >= 400, str(closed))
	_check("坏账总额 = 核销金额", MarketManager.bad_debt() == closed, str(MarketManager.bad_debt()))
	_check("关账总额 = 核销金额", MarketManager.closed_claims_total() == closed, str(MarketManager.closed_claims_total()))
	_check("玩家钱没动", int(EconomyManager.money) == money0)
	_check("状态名是中文", MarketManager.claim_status_name("CLOSED_UNCOLLECTIBLE") == "已核销（收不回）")
	var r2 := MarketManager.write_off_claim(cid, "再来一次")
	_check("不能重复核销", not bool(r2.get("ok", true)), String(r2.get("message", "")))
	_check("坏账没有重复累计", MarketManager.bad_debt() == closed, str(MarketManager.bad_debt()))


# ---------------------------------------------------------------- T3 守卫
func _test_guards() -> void:
	print("[T3] 其它终态与守卫")
	# 已结清不能再关
	var settled_id := _make_claim("ct_settled", 100, 100)
	_check("已结清的单子关不掉", not bool(MarketManager.waive_claim(settled_id).get("ok", true)))
	# 争议中不能直接关
	var disp_id := _make_claim("ct_disp", 300, 0, 10)
	_check("先争议", bool(MarketManager.dispute_claim(disp_id, "核对数量").get("ok", false)))
	_check("争议中不能放弃", not bool(MarketManager.waive_claim(disp_id).get("ok", true)))
	_check("争议中不能核销", not bool(MarketManager.write_off_claim(disp_id).get("ok", true)))
	# 关掉之后不能再清偿
	var paid_id := _make_claim("ct_paid", 250, 0)
	MarketManager.waive_claim(paid_id, "放弃")
	var pr := MarketManager.pay_claim(paid_id)
	_check("已放弃的不能再清偿", not bool(pr.get("ok", true)), String(pr.get("message", "")))
	# 不存在的 id
	_check("不存在的单据返回失败", not bool(MarketManager.waive_claim("claim_ghost_0").get("ok", true)))
	# 超额支付后未结为 0 时关闭应被拒（钱已够）
	var over_id := _make_claim("ct_over", 120, 0)
	MarketManager.claims[over_id]["paid"] = 120
	var orr := MarketManager.waive_claim(over_id, "多余关闭")
	_check("没有未结金额时关账被拒", not bool(orr.get("ok", true)), String(orr.get("message", "")))
	_check("这种单据被标结清", String(MarketManager.claims[over_id].get("status", "")) == "SETTLED")


# ---------------------------------------------------------------- T4 存档
func _test_save() -> void:
	print("[T4] 存档")
	var a := _make_claim("ct_save_a", 300, 0)
	var b := _make_claim("ct_save_b", 200, 0, 1)
	MarketManager.waive_claim(a, "存档测试")
	MarketManager.write_off_claim(b, "存档测试")
	var block := MarketManager.serialize()
	_check("序列化带关账总额", (block as Dictionary).has("claim_closed_total"))
	_check("序列化带坏账总额", (block as Dictionary).has("bad_debt_total"))
	var closed0 := MarketManager.closed_claims_total()
	var bad0 := MarketManager.bad_debt()
	MarketManager.reset()
	_check("重置后归零", MarketManager.closed_claims_total() == 0 and MarketManager.bad_debt() == 0)
	MarketManager.deserialize(block)
	_check("读档恢复关账总额", MarketManager.closed_claims_total() == closed0, "%d vs %d" % [MarketManager.closed_claims_total(), closed0])
	_check("读档恢复坏账总额", MarketManager.bad_debt() == bad0, "%d vs %d" % [MarketManager.bad_debt(), bad0])
	_check("读档恢复 WAIVED 状态", String(MarketManager.claims[a].get("status", "")) == "WAIVED")
	_check("读档恢复核销状态", String(MarketManager.claims[b].get("status", "")) == "CLOSED_UNCOLLECTIBLE")
