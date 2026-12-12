extends Node
## S 存档迁移测试：.fcsave 封装、校验、预览、目标槽写入、覆盖备份、损坏拒绝、不 apply 世界
## 运行：godot --headless --path <project> res://tests/test_save_transfer.tscn

var passed := 0
var failed := 0
var lines: Array = []

const SLOT_A := 1
const SLOT_B := 2


func _ready() -> void:
	print("======== 沃野纪事 存档迁移测试（S）========")
	TimeManager.running = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.start_new_game()
	SaveManager.delete_slot(SLOT_A)
	SaveManager.delete_slot(SLOT_B)
	_test_export()
	_test_archive_guard()
	_test_inspect()
	_test_import_flow()
	_test_file_io()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 存档迁移通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _test_export() -> void:
	lines.append("[S1] 导出封装")
	EconomyManager.money = 777
	var r := SaveManager.save_game(SLOT_A, true)
	_check("准备槽位存档", bool(r.get("ok", false)), str(r))
	var e := SaveTransferService.export_slot_bytes(SLOT_A)
	_check("导出成功", bool(e.get("ok", false)), str(e.get("message", "")))
	if not bool(e.get("ok", false)):
		return
	_check("导出非空", (e["bytes"] as PackedByteArray).size() > 100)
	var m: Dictionary = e["manifest"]
	_check("format_id 正确", String(m.get("format_id", "")) == "field_chronicles_save")
	_check("game_id 正确", String(m.get("game_id", "")) == "field_chronicles")
	_check("payload 路径为 save.json", String(m.get("payload_path", "")) == "save.json")
	_check("载荷大小一致", int(m.get("payload_size_bytes", 0)) > 0)
	_check("含 SHA-256", String(m.get("payload_sha256", "")).length() == 64)
	_check("清单含预览", (m.get("preview", {}) as Dictionary).has("money"))
	var un := SaveArchive.unpack(e["bytes"])
	_check("解包成功", bool(un.get("ok", false)))
	_check("清单预览金币 = 777", int((un["manifest"]["preview"] as Dictionary).get("money", 0)) == 777)


func _test_archive_guard() -> void:
	lines.append("[S1] 损坏防护")
	var e := SaveTransferService.export_slot_bytes(SLOT_A)
	var b: PackedByteArray = (e["bytes"] as PackedByteArray).duplicate()
	_check("空文件被拒", not bool(SaveArchive.unpack(PackedByteArray()).get("ok", false)))
	var bad_magic := b.duplicate()
	bad_magic[0] = 88
	_check("错误 magic 被拒", String(SaveArchive.unpack(bad_magic).get("code", "")) == "MAGIC_INVALID")
	var bad_sum := b.duplicate()
	bad_sum[bad_sum.size() - 3] = bad_sum[bad_sum.size() - 3] ^ 0xFF
	_check("篡改载荷被 SHA-256 拦住", String(SaveArchive.unpack(bad_sum).get("code", "")) == "CHECKSUM_MISMATCH")
	var trunc := b.slice(0, b.size() - 20)
	_check("截断文件被拒", not bool(SaveArchive.unpack(trunc).get("ok", false)))


func _test_inspect() -> void:
	lines.append("[S3] 只读预览")
	var e := SaveTransferService.export_slot_bytes(SLOT_A)
	var ins := SaveTransferService.inspect_bytes(e["bytes"])
	_check("预览成功", bool(ins.get("ok", false)), str(ins.get("message", "")))
	if bool(ins.get("ok", false)):
		_check("预览含日期", String(ins["preview"].get("date", "")).contains("第"))
		_check("预览不改当前世界", EconomyManager.money == 777)
		_check("预览不写目标槽", not bool(SaveManager.slot_info(SLOT_B).get("exists", false)))


func _test_import_flow() -> void:
	lines.append("[S2/S4] 导入与覆盖")
	var e := SaveTransferService.export_slot_bytes(SLOT_A)
	# 先放一个不同内容的存档在 SLOT_B，用于验证覆盖需确认
	EconomyManager.money = 5
	SaveManager.save_game(SLOT_B, true)
	var before := SaveManager.slot_info(SLOT_B)
	var no_confirm := SaveTransferService.import_bytes(e["bytes"], SLOT_B, {"require_confirm": true})
	_check("覆盖已有存档需确认", String(no_confirm.get("code", "")) == "NEEDS_CONFIRM")
	_check("未确认不写盘", int(SaveManager.slot_info(SLOT_B).get("money", 0)) == int(before.get("money", -1)))
	var world_money := EconomyManager.money
	var ok := SaveTransferService.import_bytes(e["bytes"], SLOT_B, {"require_confirm": true, "confirm_overwrite": true})
	_check("确认后导入成功", bool(ok.get("ok", false)), str(ok.get("message", "")))
	_check("导入不改运行世界", EconomyManager.money == world_money)
	_check("目标槽金币已更新", int(SaveManager.slot_info(SLOT_B).get("money", 0)) == 777)
	_check("覆盖前生成了备份", FileAccess.file_exists(SaveManager.backup_path(SLOT_B)))
	var bad := SaveTransferService.import_bytes(PackedByteArray([1, 2, 3]), SLOT_B, {"require_confirm": true, "confirm_overwrite": true})
	_check("坏文件被拒", not bool(bad.get("ok", false)))
	_check("坏导入不破坏原槽", int(SaveManager.slot_info(SLOT_B).get("money", 0)) == 777)
	var slot0 := SaveTransferService.import_bytes(e["bytes"], 0, {"require_confirm": true})
	if bool(SaveManager.slot_info(0).get("exists", false)):
		_check("槽位 0 导入需额外确认", String(slot0.get("code", "")) == "NEEDS_CONFIRM")
	else:
		_check("空槽 0 可直接导入", bool(slot0.get("ok", false)))
	var invalid := SaveTransferService.import_bytes(e["bytes"], 9, {})
	_check("非法目标槽被拒", String(invalid.get("code", "")) == "TARGET_INVALID")


func _test_file_io() -> void:
	lines.append("[S2] 文件导出/导入")
	var path := ProjectSettings.globalize_path("user://test_export.fcsave")
	DirAccess.remove_absolute(path)
	var w := SaveTransferService.export_slot_to_file(SLOT_A, path, false)
	_check("导出文件成功", bool(w.get("ok", false)), str(w.get("message", "")))
	_check("导出文件存在且非空", FileAccess.file_exists(path) and FileAccess.get_file_as_bytes(path).size() > 100)
	var again := SaveTransferService.export_slot_to_file(SLOT_A, path, false)
	_check("默认不覆盖已有文件", not bool(again.get("ok", false)))
	var ins := SaveTransferService.inspect_file(path)
	_check("文件预览成功", bool(ins.get("ok", false)))
	var missing := SaveTransferService.inspect_file("user://definitely_missing.fcsave")
	_check("缺失文件报 FILE_MISSING", String(missing.get("code", "")) == "FILE_MISSING")
	DirAccess.remove_absolute(path)
