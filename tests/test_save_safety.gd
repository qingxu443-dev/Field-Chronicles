extends Node
## S0 存档安全加固测试：槽位校验 / 备份校验 / 事务替换与回滚 / 安全恢复 / decode 无副作用 / 校验与预览
## 运行：godot --headless --path <project> res://tests/test_save_safety.tscn

var passed := 0
var failed := 0
var lines: Array = []

const SLOT := 2


func _ready() -> void:
	print("======== 沃野纪事 存档安全加固测试（S0）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_cleanup()
	_test_slot_guard()
	_test_backup_failure_keeps_old()
	_test_final_verify_rollback()
	_test_temp_write_failure()
	_test_restore_backup_safe()
	_test_decode_no_side_effect()
	_test_decode_versions()
	_test_validate_bounds()
	_test_apply_rejects_before_touching()
	_test_slot_info_pure()
	_cleanup()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 存档安全通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


# ---------------------------------------------------------------- 工具
func _fresh() -> void:
	TimeManager.total_minutes = 6 * 60
	TimeManager.world_minutes_total = 6 * 60
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	InventoryManager.deserialize_containers({})
	EconomyManager.reset()


func _cleanup() -> void:
	# 空槽位断言依赖 3 号槽干净；测试自己产生的残留要一并清掉
	for p in [SaveManager.slot_path(SLOT), SaveManager.backup_path(SLOT),
			SaveManager.slot_path(3), SaveManager.backup_path(3),
			SaveManager.slot_path(SLOT) + ".tmp", SaveManager.slot_path(SLOT) + ".rollback"]:
		if p != "" and FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	SaveManager.fail_next_write = false
	SaveManager.fail_next_backup = false
	SaveManager.fail_next_verify = false


func _read_raw(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	var t := f.get_as_text()
	f.close()
	return t


func _write_raw(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.flush()
	f.close()


## 造一份“金额已知”的当前版本存档
func _make_slot(money: int) -> void:
	_fresh()
	EconomyManager.money = money
	var r := SaveManager.save_game(SLOT, true)
	assert(bool(r.get("ok", false)))


# ---------------------------------------------------------------- A1 槽位校验
func _test_slot_guard() -> void:
	print("[S1] 槽位参数统一校验")
	_cleanup()
	for bad in [-1, 4, 999]:
		var r := SaveManager.save_game(bad, true)
		_check("槽位 %d 保存被拒绝" % bad, not bool(r.get("ok", true)) and String(r.get("code", "")) == SaveManager.CODE_INVALID_SLOT,
			str(r))
		var l := SaveManager.load_game(bad)
		_check("槽位 %d 读档被拒绝" % bad, not bool(l.get("ok", true)) and String(l.get("code", "")) == SaveManager.CODE_INVALID_SLOT,
			str(l))
		_check("槽位 %d has_save 为假" % bad, not SaveManager.has_save(bad))
		_check("槽位 %d 不拼接路径" % bad, SaveManager.slot_path(bad) == "" and SaveManager.backup_path(bad) == "")
		_check("槽位 %d 摘要带 INVALID_SLOT" % bad, String(SaveManager.slot_info(bad).get("code", "")) == SaveManager.CODE_INVALID_SLOT)
	_check("非法槽位没有造出任何文件", not FileAccess.file_exists(SaveManager.slot_path(-1)) and not FileAccess.file_exists("user://saves/slot_999.json"))
	var ok := SaveManager.save_game(SLOT, true)
	_check("合法槽位照常保存", bool(ok.get("ok", false)), str(ok))


# ---------------------------------------------------------------- A2 备份失败
func _test_backup_failure_keeps_old() -> void:
	print("[S2] 备份失败时绝不替换正式档")
	_make_slot(111)
	var before := _read_raw(SaveManager.slot_path(SLOT))
	var before_bak := _read_raw(SaveManager.backup_path(SLOT))
	EconomyManager.money = 222
	SaveManager.fail_next_backup = true
	var r := SaveManager.save_game(SLOT, true)
	_check("备份失败返回失败", not bool(r.get("ok", true)), str(r))
	_check("错误码是备份创建失败", String(r.get("code", "")) == SaveManager.CODE_BACKUP_CREATE_FAILED, String(r.get("code", "")))
	_check("备份失败原档字节未变", _read_raw(SaveManager.slot_path(SLOT)) == before)
	_check("备份失败旧 .bak 未被破坏", _read_raw(SaveManager.backup_path(SLOT)) == before_bak)
	_check("备份失败不留临时文件", not FileAccess.file_exists(SaveManager.slot_path(SLOT) + ".tmp"))
	_check("故障注入只生效一次", SaveManager.fail_next_backup == false)


# ---------------------------------------------------------------- A3 事务回滚
func _test_final_verify_rollback() -> void:
	print("[S3] 最终校验失败时回滚到旧档")
	_cleanup()
	_make_slot(333)
	var before := _read_raw(SaveManager.slot_path(SLOT))
	EconomyManager.money = 444
	SaveManager.fail_next_verify = true
	var r := SaveManager.save_game(SLOT, true)
	_check("最终校验失败返回失败", not bool(r.get("ok", true)), str(r))
	_check("错误码是最终校验失败", String(r.get("code", "")) == SaveManager.CODE_FINAL_VERIFY_FAILED, String(r.get("code", "")))
	_check("回滚后正式档是旧内容", _read_raw(SaveManager.slot_path(SLOT)) == before)
	var disk: Variant = JSON.parse_string(_read_raw(SaveManager.slot_path(SLOT)))
	_check("回滚后金额仍是 333", int((disk as Dictionary).get("economy", {}).get("money", 0)) == 333)
	_check("回滚后不留临时文件", not FileAccess.file_exists(SaveManager.slot_path(SLOT) + ".tmp"))
	_check("回滚后不留 rollback 文件", not FileAccess.file_exists(SaveManager.slot_path(SLOT) + ".rollback"))
	_check(".bak 仍存在", FileAccess.file_exists(SaveManager.backup_path(SLOT)))
	# 回滚后还能正常保存
	EconomyManager.money = 555
	var again := SaveManager.save_game(SLOT, true)
	_check("回滚后再次保存成功", bool(again.get("ok", false)), str(again))


# ---------------------------------------------------------------- A3' 临时写入失败
func _test_temp_write_failure() -> void:
	print("[S4] 临时写入失败不碰原档（磁盘满/权限的同一路径）")
	var before := _read_raw(SaveManager.slot_path(SLOT))
	EconomyManager.money = 666
	SaveManager.fail_next_write = true
	var r := SaveManager.save_game(SLOT, true)
	_check("写入失败返回失败", not bool(r.get("ok", true)))
	_check("错误码是临时写入失败", String(r.get("code", "")) == SaveManager.CODE_TEMP_WRITE_FAILED, String(r.get("code", "")))
	_check("原档字节未变", _read_raw(SaveManager.slot_path(SLOT)) == before)
	_check("不留临时文件", not FileAccess.file_exists(SaveManager.slot_path(SLOT) + ".tmp"))


# ---------------------------------------------------------------- A4 安全恢复
func _test_restore_backup_safe() -> void:
	print("[S5] 安全恢复备份")
	_cleanup()
	_make_slot(700)
	EconomyManager.money = 800
	SaveManager.save_game(SLOT, true)
	# 此时 .bak = 700 那一版，正式档 = 800
	var bak := _read_raw(SaveManager.backup_path(SLOT))
	var parsed_bak: Variant = JSON.parse_string(bak)
	var bak_money := -1
	if typeof(parsed_bak) == TYPE_DICTIONARY:
		bak_money = int((parsed_bak as Dictionary).get("economy", {}).get("money", -1))
	_check("覆盖保存后 .bak 是上一版", bak_money == 700, str(bak_money))
	var res := SaveManager.restore_backup_result(SLOT)
	_check("恢复成功", bool(res.get("ok", false)), str(res))
	var restored: Variant = JSON.parse_string(_read_raw(SaveManager.slot_path(SLOT)))
	var restored_money := -1
	if typeof(restored) == TYPE_DICTIONARY:
		restored_money = int((restored as Dictionary).get("economy", {}).get("money", -1))
	_check("恢复后正式档内容来自备份", restored_money == 700, str(restored_money))
	_check("恢复后 .bak 仍保留（不被自己覆盖）", FileAccess.file_exists(SaveManager.backup_path(SLOT)))
	# 坏备份不覆盖正式档
	var good := _read_raw(SaveManager.slot_path(SLOT))
	_write_raw(SaveManager.backup_path(SLOT), "{ broken")
	var bad := SaveManager.restore_backup_result(SLOT)
	_check("坏备份被拒绝", not bool(bad.get("ok", true)), str(bad))
	_check("坏备份错误码正确", String(bad.get("code", "")) == SaveManager.CODE_BACKUP_CORRUPT, String(bad.get("code", "")))
	_check("坏备份不覆盖正式档", _read_raw(SaveManager.slot_path(SLOT)) == good)
	# 没有备份
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveManager.backup_path(SLOT)))
	var none := SaveManager.restore_backup_result(SLOT)
	_check("没有备份时返回 BACKUP_MISSING", String(none.get("code", "")) == SaveManager.CODE_BACKUP_MISSING, String(none.get("code", "")))
	# 非法槽位
	_check("非法槽位不能恢复", not SaveManager.restore_backup(-1))


# ---------------------------------------------------------------- B2 decode 无副作用
func _test_decode_no_side_effect() -> void:
	print("[S6] decode 零副作用")
	_cleanup()
	_fresh()
	EconomyManager.money = 1234
	TimeManager.day = 7
	TimeManager.season = 2
	TimeManager.world_minutes_total = 3 * 1440 + 480
	InventoryManager.add_item("crop_corn", 2)
	SaveManager.save_game(SLOT, true)
	var snapshot_bytes := _read_raw(SaveManager.slot_path(SLOT))
	var bak_bytes := _read_raw(SaveManager.backup_path(SLOT))
	# 打乱运行态
	EconomyManager.money = 1
	TimeManager.day = 1
	TimeManager.world_minutes_total = 0
	InventoryManager.deserialize({"bag": {}, "warehouse": {}})
	var t_before: int = TimeManager.world_minutes_total
	var money_before: int = EconomyManager.money
	var inv_before: int = InventoryManager.get_count("crop_corn")
	var read := SaveManager.read_slot_bytes(SLOT)
	_check("读字节成功", bool(read.get("ok", false)), str(read))
	var dec := SaveManager.decode_save_text(String(read.get("details", {}).get("text", "")))
	_check("decode 成功", bool(dec.get("ok", false)), str(dec))
	_check("decode 不改时间", int(TimeManager.world_minutes_total) == t_before)
	_check("decode 不改资金", int(EconomyManager.money) == money_before)
	_check("decode 不改背包", int(InventoryManager.get_count("crop_corn")) == inv_before)
	_check("decode 不改槽位字节", _read_raw(SaveManager.slot_path(SLOT)) == snapshot_bytes)
	_check("decode 不改 .bak 字节", _read_raw(SaveManager.backup_path(SLOT)) == bak_bytes)
	var data: Dictionary = dec.get("details", {}).get("data", {})
	_check("decode 结果带存档内容", int((data.get("economy", {}) as Dictionary).get("money", 0)) == 1234,
		str((data.get("economy", {}) as Dictionary).get("money", -1)))
	var dec2 := SaveManager.decode_save_text(String(read.get("details", {}).get("text", "")))
	_check("连续 decode 结果一致", JSON.stringify(dec2.get("details", {}).get("data", {})) == JSON.stringify(data))


# ---------------------------------------------------------------- B1 版本闸门
func _test_decode_versions() -> void:
	print("[S7] decode 版本闸门")
	_fresh()
	var v1 := {"version": 1, "calendar": {"day_index": 3, "total_minutes": 420}, "economy": {"money": 99},
		"inventory": {}, "soil": {}, "buildings": {}}
	var d1 := SaveManager.decode_save_text(JSON.stringify(v1))
	_check("v1 存档能 decode", bool(d1.get("ok", false)), str(d1))
	var m1: Dictionary = d1.get("details", {}).get("data", {})
	_check("v1 迁移到当前版本", int(m1.get("version", 0)) == SaveManager.SAVE_VERSION)
	_check("v1 迁移补上累计分钟", int((m1.get("calendar", {}) as Dictionary).get("world_minutes_total", -1)) == 3 * 1440 + 420)
	_check("decode v1 不改入参", int(v1.get("version", 0)) == 1 and not (v1["calendar"] as Dictionary).has("world_minutes_total"))
	var no_ver := {"calendar": {}, "economy": {}, "inventory": {}, "soil": {}, "buildings": {}}
	var dn := SaveManager.decode_save_text(JSON.stringify(no_ver))
	_check("没有版本号的旧档按 v1 处理", bool(dn.get("ok", false)), str(dn))
	var too_new := v1.duplicate(true)
	too_new["version"] = 99
	var dt := SaveManager.decode_save_text(JSON.stringify(too_new))
	_check("过新版本被拒绝", not bool(dt.get("ok", true)) and String(dt.get("code", "")) == SaveManager.CODE_SCHEMA_TOO_NEW, str(dt))
	var missing := {"version": 3, "calendar": {}, "inventory": {}, "soil": {}, "buildings": {}}
	var dm := SaveManager.decode_save_text(JSON.stringify(missing))
	_check("缺关键字段被拒绝", String(dm.get("code", "")) == SaveManager.CODE_REQUIRED_FIELD_MISSING, str(dm))
	var dc := SaveManager.decode_save_text("{ not json")
	_check("损坏 JSON 被拒绝", String(dc.get("code", "")) == SaveManager.CODE_JSON_INVALID, str(dc))


# ---------------------------------------------------------------- B2 validate
func _test_validate_bounds() -> void:
	print("[S8] validate 类型与越界")
	var base := {"version": 3, "calendar": {}, "economy": {}, "inventory": {}, "soil": {}, "buildings": {}}
	_check("合法空块通过", bool(SaveManager.validate_save_data(base).get("ok", false)))
	var bad_cal := base.duplicate(true)
	bad_cal["calendar"] = []
	_check("calendar 类型错误被拒绝", String(SaveManager.validate_save_data(bad_cal).get("code", "")) == SaveManager.CODE_DATA_INVALID)
	var bad_money := base.duplicate(true)
	bad_money["economy"] = {"money": -5}
	_check("负资金被拒绝", String(SaveManager.validate_save_data(bad_money).get("code", "")) == SaveManager.CODE_DATA_INVALID)
	var bad_min := base.duplicate(true)
	bad_min["calendar"] = {"world_minutes_total": -1}
	_check("负累计分钟被拒绝", String(SaveManager.validate_save_data(bad_min).get("code", "")) == SaveManager.CODE_DATA_INVALID)
	var bad_containers := base.duplicate(true)
	bad_containers["containers"] = "nope"
	_check("容器块类型错误被拒绝", String(SaveManager.validate_save_data(bad_containers).get("code", "")) == SaveManager.CODE_DATA_INVALID)
	var preview := SaveManager.build_save_preview({"calendar": {"year": 2, "season": 1, "day": 9}, "economy": {"money": 42}, "saved_at": "x"})
	_check("预览字段正确", int(preview.get("money", 0)) == 42 and String(preview.get("date", "")).contains("夏季"),
		String(preview.get("date", "")))


# ---------------------------------------------------------------- B3 apply 前置校验
func _test_apply_rejects_before_touching() -> void:
	print("[S9] apply 无效数据在改动第一个系统前拒绝")
	_fresh()
	EconomyManager.money = 777
	TimeManager.day = 5
	var invalid := {"version": 3, "calendar": {"day": 99}, "economy": {"money": -1},
		"inventory": {}, "soil": {}, "buildings": {}}
	var r := SaveManager.apply_save_data(invalid)
	_check("apply 拒绝无效数据", not bool(r.get("ok", true)), str(r))
	_check("资金未被改动", EconomyManager.money == 777)
	_check("日期未被改动", TimeManager.day == 5)
	var valid := {"version": 3, "calendar": {"day": 9, "season": 1}, "economy": {"money": 321},
		"inventory": {"bag": {}, "warehouse": {}}, "soil": {}, "buildings": {}}
	var ok := SaveManager.apply_save_data(valid)
	_check("apply 接受有效数据", bool(ok.get("ok", false)), str(ok))
	_check("apply 后资金生效", EconomyManager.money == 321)
	_check("apply 后日期生效", TimeManager.day == 9)


# ---------------------------------------------------------------- B4 slot_info 纯净
func _test_slot_info_pure() -> void:
	print("[S10] slot_info 不改变世界与磁盘")
	_cleanup()
	_make_slot(900)
	var before := _read_raw(SaveManager.slot_path(SLOT))
	var money_before: int = EconomyManager.money
	var day_before: int = TimeManager.day
	var info := SaveManager.slot_info(SLOT)
	_check("摘要存在", bool(info.get("exists", false)))
	_check("摘要带金额", int(info.get("money", 0)) == 900)
	_check("摘要带日期文案", String(info.get("date", "")).contains("第"))
	_check("摘要不改磁盘", _read_raw(SaveManager.slot_path(SLOT)) == before)
	_check("摘要不改资金", EconomyManager.money == money_before)
	_check("摘要不改日期", TimeManager.day == day_before)
	_check("空槽位摘要 exists=false", not bool(SaveManager.slot_info(3).get("exists", true)))
