extends Node
## M1 经济与货币测试
## 覆盖：统一「金」格式化、整数金、信用/借记、负余额、tx 幂等、经济目录定价、
##       旧版榆叶/榆冠按比例折算为金、资金流水与存档往返。
## 运行：godot --headless --path <project> res://tests/test_economy_currency.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 经济与货币测试（M1）========")
	TimeManager.running = false
	_test_format()
	_test_credit_debit()
	_test_tx_idempotent()
	_test_catalog()
	_test_migration()
	_test_serialize_roundtrip()
	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 经济货币通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _test_format() -> void:
	print("[E1] 统一金单位格式化")
	_check("0 金", EconomyManager.format_money(0) == "0 金", EconomyManager.format_money(0))
	_check("99 金", EconomyManager.format_money(99) == "99 金", EconomyManager.format_money(99))
	_check("100 金（旧 1 榆冠）", EconomyManager.format_money(100) == "100 金", EconomyManager.format_money(100))
	_check("101 金", EconomyManager.format_money(101) == "101 金", EconomyManager.format_money(101))
	_check("12345 金", EconomyManager.format_money(12345) == "12345 金", EconomyManager.format_money(12345))
	_check("负额保留符号", EconomyManager.format_money(-101) == "-101 金", EconomyManager.format_money(-101))


func _test_credit_debit() -> void:
	print("[E2] 资金信用/借记与负余额")
	EconomyManager.reset()
	_check("初始 600 金", EconomyManager.money == 600, str(EconomyManager.money))
	_check("可负担 600", EconomyManager.can_afford(600))
	_check("不可负担 601", not EconomyManager.can_afford(601))
	var d := EconomyManager.debit(100, "test")
	_check("借记成功", bool(d.get("ok", false)), str(d))
	_check("借记后 500", EconomyManager.money == 500, str(EconomyManager.money))
	var too_much := EconomyManager.debit(501, "test")
	_check("超额借记失败", not bool(too_much.get("ok", true)), str(too_much))
	_check("失败不产生负余额", EconomyManager.money == 500, str(EconomyManager.money))
	var c := EconomyManager.credit(250, "test")
	_check("贷记成功", bool(c.get("ok", false)), str(c))
	_check("贷记后 750", EconomyManager.money == 750, str(EconomyManager.money))
	_check("流水记录两笔成功变动", EconomyManager.ledger.size() >= 2, str(EconomyManager.ledger.size()))
	_check("流水金额为整数金（兼容键 delta_alf）", typeof(EconomyManager.ledger[-1].get("delta_alf")) == TYPE_INT)


func _test_tx_idempotent() -> void:
	print("[E3] 资金请求幂等")
	EconomyManager.reset()
	var a := EconomyManager.debit(50, "buy", "tx-e-1")
	var b := EconomyManager.debit(50, "buy", "tx-e-1")
	_check("首次请求成功", bool(a.get("ok", false)))
	_check("重复请求标记 repeat", bool(b.get("repeat", false)))
	_check("重复扣款不生效", EconomyManager.money == 550, str(EconomyManager.money))
	var c := EconomyManager.credit(30, "sell", "tx-e-2")
	var d := EconomyManager.credit(30, "sell", "tx-e-2")
	_check("重复入账不生效", EconomyManager.money == 580, str(EconomyManager.money))
	_check("重复入账标记 repeat", bool(d.get("repeat", false)))


func _test_catalog() -> void:
	print("[E4] 统一经济目录与能力门禁")
	_check("目录已加载", EconomyManager.is_registered("seed_wheat"))
	var seed_q := EconomyManager.quote("seed_wheat", 1, "buy")
	_check("种子基准价来自目录 8", int(seed_q.get("base", 0)) == 8, str(seed_q.get("base", 0)))
	var crop_q := EconomyManager.quote("crop_wheat", 1, "sell")
	_check("作物基准价来自目录 14", int(crop_q.get("base", 0)) == 14, str(crop_q.get("base", 0)))
	_check("种子可买不可卖", EconomyManager.is_tradeable("seed_wheat", "buy")
		and not EconomyManager.is_tradeable("seed_wheat", "sell"))
	_check("作物可卖不可买", EconomyManager.is_tradeable("crop_wheat", "sell")
		and not EconomyManager.is_tradeable("crop_wheat", "buy"))
	_check("金不是可交易商品", not EconomyManager.is_tradeable("coin", "buy"))


func _test_migration() -> void:
	print("[E5] 旧档按比例迁移到金")
	var old := {
		"version": 12,
		"calendar": {"total_minutes": 360, "world_minutes_total": 360, "day_index": 0, "day": 1, "season": 0, "year": 1},
		"economy": {"money": 600},
		"inventory": {"bag": {}, "warehouse": {}},
		"soil": {},
		"buildings": {"schema_version": 2, "instances": [], "placements": []},
	}
	var migrated := SaveManager.migrate(old)
	var eco: Dictionary = migrated.get("economy", {})
	_check("迁移到当前版本", int(migrated.get("version", 0)) == SaveManager.SAVE_VERSION, str(migrated.get("version", 0)))
	_check("旧 600 榆叶 = 600 金（数值不缩放）", int(eco.get("money", 0)) == 600, str(eco.get("money", 0)))
	_check("货币标记为 GOLD", String(eco.get("currency", "")) == "GOLD")
	_check("1 榆叶 = 1 金", int(eco.get("legacy_alf_to_gold", 0)) == 1)
	_check("1 榆冠 = 100 金", int(eco.get("legacy_acr_to_gold", 0)) == 100)
	_check("旧 ALF/ACR 元数据已清理", not eco.has("alf_per_acr") and not eco.has("legacy_coin_to_alf"))
	_check("补齐空流水", eco.get("ledger", null) is Array)
	_check("迁移幂等", int((SaveManager.migrate(migrated) as Dictionary).get("version", 0)) == SaveManager.SAVE_VERSION)
	_check("补齐 households 块", migrated.get("households", null) is Dictionary)


func _test_serialize_roundtrip() -> void:
	print("[E6] 资金流水与幂等缓存跨存档")
	EconomyManager.reset()
	EconomyManager.debit(40, "test_save", "tx-save-e")
	EconomyManager.credit(10, "test_save", "tx-save-e2")
	var before := EconomyManager.money
	var saved := EconomyManager.serialize()
	EconomyManager.reset()
	EconomyManager.deserialize(saved)
	_check("余额恢复", EconomyManager.money == before, "%d / %d" % [EconomyManager.money, before])
	_check("流水恢复", EconomyManager.ledger.size() >= 2, str(EconomyManager.ledger.size()))
	var replay := EconomyManager.debit(40, "test_save", "tx-save-e")
	_check("读档后幂等仍生效", bool(replay.get("repeat", false)))
	_check("读档后重复扣款不生效", EconomyManager.money == before, str(EconomyManager.money))
