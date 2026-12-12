extends Node
## SET 设置中心测试：注册表、持久化、隔离、总线联动
## 运行：godot --headless --path <project> res://tests/test_settings.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 沃野纪事 设置中心测试（SET）========")
	TimeManager.running = false
	_test_registry()
	_test_persistence()
	_test_isolation()
	_test_audio_bus()
	_test_unsupported()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 设置中心通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _test_registry() -> void:
	lines.append("[SET-1] 注册表")
	var ids := {}
	for e in SettingsManager.registry():
		var id := String(e.get("id", ""))
		ids[id] = true
		_check("ID 非空且稳定格式：%s" % id, id.contains(".") and not id.contains(" "))
		_check("有分类与说明：%s" % id, String(e.get("cat", "")) != "" and String(e.get("desc", "")) != "")
		if String(e.get("type", "")) == "float":
			var d := float(e.get("default", 0.0))
			_check("浮点默认值在范围内：%s" % id, d >= float(e.get("min", 0.0)) and d <= float(e.get("max", 1.0)))
	_check("注册表 ID 无重复", ids.size() == SettingsManager.registry().size())
	_check("设置文件不在存档目录", not SettingsManager.is_inside_save_slot())
	_check("默认路径为 user://settings.cfg", SettingsManager.config_path == "user://settings.cfg")


func _test_persistence() -> void:
	lines.append("[SET-1] 持久化")
	SettingsManager.config_path = "user://test_settings.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SettingsManager.config_path))
	SettingsManager.load_settings()
	_check("首次启动使用默认值", is_equal_approx(SettingsManager.get_float("audio.music"), 0.7))
	var r := SettingsManager.set_value("audio.music", 0.35, false)
	_check("设置可写入内存", bool(r.get("ok", false)))
	_check("设置值已变更", is_equal_approx(SettingsManager.get_float("audio.music"), 0.35))
	var sr := SettingsManager.save_settings()
	_check("设置保存成功", bool(sr.get("ok", false)), String(sr.get("message", "")))
	SettingsManager.values = {}
	SettingsManager.load_settings()
	_check("重启后读回设置", is_equal_approx(SettingsManager.get_float("audio.music"), 0.35))
	var oob := SettingsManager.set_value("audio.sfx", 9.0, false)
	_check("越界值被夹到上限", bool(oob.get("ok", false)) and is_equal_approx(SettingsManager.get_float("audio.sfx"), 1.0))
	var bad := SettingsManager.set_value("no.such.setting", 1.0, false)
	_check("未知设置被拒绝", not bool(bad.get("ok", false)))
	var rr := SettingsManager.reset_defaults()
	_check("恢复默认成功", bool(rr.get("ok", false)))
	_check("恢复后为默认值", is_equal_approx(SettingsManager.get_float("audio.music"), 0.7))


func _test_isolation() -> void:
	lines.append("[SET-2] 与存档隔离")
	SettingsManager.set_value("audio.sfx", 0.42, false)
	SettingsManager.save_settings()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SaveManager.SAVE_DIR))
	SaveManager.start_new_game()
	var s := SaveManager.save_game(3, true)
	_check("写入存档成功", bool(s.get("ok", false)))
	SettingsManager.values = {}
	SettingsManager.load_settings()
	_check("写存档不改设置", is_equal_approx(SettingsManager.get_float("audio.sfx"), 0.42))
	var dump: Dictionary = SaveManager._collect()
	_check("存档内没有设置块", not dump.has("settings"))
	var del: Dictionary = SaveManager.delete_slot(3)
	_check("删除存档成功", bool(del.get("ok", true)))
	SettingsManager.values = {}
	SettingsManager.load_settings()
	_check("删存档不删设置", is_equal_approx(SettingsManager.get_float("audio.sfx"), 0.42))


func _test_audio_bus() -> void:
	lines.append("[SET-3] 音频总线联动")
	SettingsManager.set_value("audio.music", 0.5, true)
	_check("Music 总线跟随设置", is_equal_approx(AudioManager.bus_linear("Music"), 0.5))
	SettingsManager.set_value("audio.music", 0.0, true)
	_check("音量 0 时总线静音", AudioServer.is_bus_mute(AudioServer.get_bus_index("Music")))
	SettingsManager.set_value("audio.music", 0.5, true)
	SettingsManager.set_value("audio.mute", true, true)
	_check("静音开关作用于 Master", AudioServer.is_bus_mute(AudioServer.get_bus_index("Master")))
	SettingsManager.set_value("audio.mute", false, true)
	_check("取消静音恢复输出", not AudioServer.is_bus_mute(AudioServer.get_bus_index("Master")))


func _test_unsupported() -> void:
	lines.append("[SET-2] 平台项")
	var full := SettingsManager.def_of("display.fullscreen")
	_check("全屏项仅桌面", String(full.get("platform", "")) == "desktop")
	var supported := SettingsManager.is_supported(full)
	if OS.get_name() == "Android":
		_check("Android 不显示全屏为可用", not supported)
	else:
		_check("桌面显示全屏为可用", supported)
