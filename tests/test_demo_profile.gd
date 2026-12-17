extends Node
## v1.27.0 演示存档可移植满声望：demo_profile 快照写入演示档、读档同步到本机账号档案、
## 幂等不叠加、普通存档不污染、套装解锁后可穿、演示档文件实际带快照
## 运行：godot --headless --path <project> res://tests/test_demo_profile.tscn

const SLOT := 3

var passed := 0
var failed := 0
var lines: Array = []
var _backup := PackedByteArray()
var _had_slot := false


func _ready() -> void:
	print("======== 沃野纪事 演示档账号快照测试（v1.27.0）========")
	TimeManager.running = false
	SaveManager.suppress_auto_save = true
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	_backup = FileAccess.get_file_as_bytes(SaveManager.slot_path(SLOT))
	_had_slot = FileAccess.file_exists(SaveManager.slot_path(SLOT))
	_test_apply_snapshot()
	_test_idempotent()
	_test_plain_save_not_polluted()
	_test_wardrobe_after_snapshot()
	_test_demo_file_payload()
	_test_load_demo_to_slot()
	# 清理现场：恢复槽位与账号档案
	if _had_slot:
		var bf := FileAccess.open(SaveManager.slot_path(SLOT), FileAccess.WRITE)
		if bf != null:
			bf.store_buffer(_backup)
			bf.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveManager.slot_path(SLOT)))
	PlayerProfileStore.reset_profile()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 演示档快照通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _test_apply_snapshot() -> void:
	print("[D1] 快照合入账号档案")
	PlayerProfileStore.reset_profile()
	RoomStateManager.outfit_index = 0
	_check("初始 1 级", ReputationManager.current_level() == 1, str(ReputationManager.current_level()))
	_check("初始无工匠套装", not PlayerProfileStore.has_cosmetic("cos_artisan"))
	_check("初始无庆典套装", not PlayerProfileStore.has_cosmetic("cos_festival"))
	var res := SaveManager.apply_demo_profile({"schema": 1, "xp": 6000, "cosmetics": ["cos_artisan", "cos_festival"]})
	_check("快照应用成功", bool(res.get("ok", false)), str(res))
	_check("补了 6000 经验", int(res.get("xp_added", 0)) == 6000, str(res))
	_check("总经验 6000", ReputationManager.total_xp() >= 6000, str(ReputationManager.total_xp()))
	_check("声望到 10 级", ReputationManager.current_level() == 10, str(ReputationManager.current_level()))
	_check("账号存盘等级同步到 10", PlayerProfileStore.stored_level() == 10, str(PlayerProfileStore.stored_level()))
	_check("解锁 cos_artisan", PlayerProfileStore.has_cosmetic("cos_artisan"))
	_check("解锁 cos_festival", PlayerProfileStore.has_cosmetic("cos_festival"))
	_check("房间状态判定工匠套已解锁", RoomStateManager.outfit_unlocked(3))
	_check("房间状态判定庆典套已解锁", RoomStateManager.outfit_unlocked(4))


func _test_idempotent() -> void:
	print("[D2] 重复读档幂等")
	var xp0 := ReputationManager.total_xp()
	var res := SaveManager.apply_demo_profile({"schema": 1, "xp": 6000, "cosmetics": ["cos_artisan", "cos_festival"]})
	_check("第二次不补经验", int(res.get("xp_added", 0)) == 0, str(res))
	_check("总经验不叠加", ReputationManager.total_xp() == xp0, "%d -> %d" % [xp0, ReputationManager.total_xp()])
	_check("第二次 applied=false", not bool(res.get("applied", true)))
	var high := SaveManager.apply_demo_profile({"schema": 1, "xp": 100, "cosmetics": []})
	_check("更低快照不扣经验", int(high.get("xp_added", 0)) == 0 and ReputationManager.total_xp() == xp0)
	_check("空快照安全返回", bool(SaveManager.apply_demo_profile({}).get("ok", false)))


func _test_plain_save_not_polluted() -> void:
	print("[D3] 普通存档不改变账号档案")
	PlayerProfileStore.reset_profile()
	SaveManager.start_new_game()
	var saved := SaveManager.save_game(SLOT, true)
	_check("新档可写入槽位 %d" % SLOT, bool(saved.get("ok", false)), str(saved))
	var loaded := SaveManager.load_game(SLOT)
	_check("新档可读取", bool(loaded.get("ok", false)), str(loaded))
	_check("读普通档后仍 0 经验", ReputationManager.total_xp() == 0, str(ReputationManager.total_xp()))
	_check("读普通档后仍 1 级", ReputationManager.current_level() == 1)
	_check("普通档不写 demo_profile", not bool(SaveManager.apply_demo_profile({}).get("applied", false)))


func _test_wardrobe_after_snapshot() -> void:
	print("[D4] 快照后两套套装可穿")
	PlayerProfileStore.reset_profile()
	SaveManager.apply_demo_profile({"schema": 1, "xp": 6000, "cosmetics": ["cos_artisan", "cos_festival"]})
	var r3 := RoomStateManager.set_outfit_ex(3)
	_check("工匠套可穿", bool(r3.get("ok", false)), str(r3))
	_check("工匠套贴图正确", RoomStateManager.outfit_sprite() == "res://art/player_artisan.png",
		RoomStateManager.outfit_sprite())
	var r4 := RoomStateManager.set_outfit_ex(4)
	_check("庆典套可穿", bool(r4.get("ok", false)), str(r4))
	_check("庆典套贴图正确", RoomStateManager.outfit_sprite() == "res://art/player_festival.png",
		RoomStateManager.outfit_sprite())
	RoomStateManager.outfit_index = 0


func _test_demo_file_payload() -> void:
	print("[D5] 演示档文件内含 demo_profile")
	var path := "res://field_chronicles_demo.fcsave"
	_check("演示档文件存在", FileAccess.file_exists(path))
	if not FileAccess.file_exists(path):
		return
	var bytes := FileAccess.get_file_as_bytes(path)
	var un := SaveArchive.unpack(bytes)
	_check("演示档封装校验通过", bool(un.get("ok", false)), String(un.get("message", "")))
	if not bool(un.get("ok", false)):
		return
	var m: Dictionary = un.get("manifest", {})
	_check("演示档版本为当前版本", String(m.get("game_version", "")) == String(ProjectSettings.get_setting("application/config/version", "")),
		"%s vs %s" % [String(m.get("game_version", "")), String(ProjectSettings.get_setting("application/config/version", ""))])
	var parsed: Variant = JSON.parse_string(String(un.get("payload_text", "")))
	_check("演示档载荷可解析", parsed is Dictionary)
	if not (parsed is Dictionary):
		return
	var prof: Variant = (parsed as Dictionary).get("demo_profile", null)
	_check("载荷带 demo_profile", prof is Dictionary)
	if prof is Dictionary:
		_check("快照 xp=6000", int((prof as Dictionary).get("xp", 0)) == 6000, str(prof))
		var cos: Array = (prof as Dictionary).get("cosmetics", [])
		_check("快照含两套外观", cos.has("cos_artisan") and cos.has("cos_festival"), str(cos))


func _test_load_demo_to_slot() -> void:
	print("[D6] 导入演示档（新设备空档案）读档即满声望")
	var path := "res://field_chronicles_demo.fcsave"
	if not FileAccess.file_exists(path):
		return
	var un := SaveArchive.unpack(FileAccess.get_file_as_bytes(path))
	if not bool(un.get("ok", false)):
		return
	var payload_text := String(un.get("payload_text", ""))
	var sf := FileAccess.open(SaveManager.slot_path(SLOT), FileAccess.WRITE)
	sf.store_string(payload_text)
	sf.close()
	PlayerProfileStore.reset_profile()
	RoomStateManager.outfit_index = 0
	_check("导入前 1 级且无套装",
		ReputationManager.current_level() == 1 and not PlayerProfileStore.has_cosmetic("cos_festival"))
	var loaded := SaveManager.load_game(SLOT)
	_check("演示档读取成功", bool(loaded.get("ok", false)), str(loaded))
	_check("读演示档后 10 级", ReputationManager.current_level() == 10, str(ReputationManager.current_level()))
	_check("读演示档后两套解锁",
		PlayerProfileStore.has_cosmetic("cos_artisan") and PlayerProfileStore.has_cosmetic("cos_festival"))
	_check("读演示档后衣柜判定解锁", RoomStateManager.outfit_unlocked(3) and RoomStateManager.outfit_unlocked(4))
	_check("读演示档后仍是 6000 经验起", ReputationManager.total_xp() >= 6000)
