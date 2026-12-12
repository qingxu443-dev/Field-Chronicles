extends Node
## A 音频系统测试：manifest 完整性、总线、未知 ID、冷却、BGM 幂等、环境音分层、静音
## 运行：godot --headless --path <project> res://tests/test_audio.tscn

var passed := 0
var failed := 0
var lines: Array = []
var warned: Array = []


func _ready() -> void:
	print("======== 沃野纪事 音频系统测试（A）========")
	TimeManager.running = false
	AudioManager.warning_issued.connect(func(t: String): warned.append(t))
	_test_manifest()
	_test_buses()
	_test_unknown()
	_test_ui_and_cooldown()
	_test_music()
	_test_ambience()
	_test_volume()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 音频系统通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _test_manifest() -> void:
	lines.append("[A1] Manifest")
	_check("manifest 可加载", AudioManager.is_manifest_ready())
	var required := ["id", "path", "type", "bus", "source_pack", "license_status", "loop", "base_volume_db", "max_instances", "cooldown_seconds"]
	for id in AudioManager.entries.keys():
		var e: Dictionary = AudioManager.entries[id]
		for k in required:
			_check("%s 字段 %s" % [id, k], e.has(k))
		_check("%s 资源存在" % id, ResourceLoader.exists(String(e["path"])), String(e["path"]))
		_check("%s 授权已核验" % id, String(e["license_status"]) == "verified")
		_check("%s 使用正式资源包" % id, String(e.get("source_pack", "")).find("generated") < 0, String(e.get("source_pack", "")))
		_check("%s 有授权证据文件" % id, FileAccess.file_exists(String(e.get("license_evidence", ""))), String(e.get("license_evidence", "")))
		_check("%s 总线合法" % id, ["Music", "Ambience", "SFX", "UI"].has(String(e["bus"])))
	var m: Dictionary = AudioManager.entries["music.farm"]
	_check("BGM 为循环素材", bool(m["loop"]))
	var paths := {}
	for id in AudioManager.entries.keys():
		var p := String((AudioManager.entries[id] as Dictionary)["path"])
		_check("路径不重复：%s" % id, not paths.has(p), p)
		paths[p] = true
	_check("BGM 共 5 首", _ids_starting_with("music.").size() == 5, str(_ids_starting_with("music.")))


func _test_buses() -> void:
	lines.append("[A1] 总线")
	for b in ["Master", "Music", "Ambience", "SFX", "UI"]:
		var idx := AudioServer.get_bus_index(b)
		_check("总线存在：%s" % b, idx >= 0)
		if b != "Master":
			_check("%s 送往 Master" % b, AudioServer.get_bus_send(idx) == "Master")


func _test_unknown() -> void:
	lines.append("[A1] 未知 ID")
	var n := warned.size()
	var r1 := AudioManager.play_sfx("sfx.nope")
	var r2 := AudioManager.play_sfx("sfx.nope")
	_check("未知 SFX 返回 false", not r1 and not r2)
	_check("未知 ID 只警告一次", warned.size() == n + 1, str(warned.size() - n))
	_check("未知 UI 返回 false", not AudioManager.play_ui("ui.nope"))


func _test_ui_and_cooldown() -> void:
	lines.append("[A2] UI 音效与冷却")
	var fired: Array = []
	var cb := func(id: String): fired.append(id)
	AudioManager.played.connect(cb)
	_check("UI 点击可播放", AudioManager.play_ui("ui.click"))
	var second := AudioManager.play_ui("ui.click")
	_check("冷却期内不重复播放", not second)
	_check("播放信号带 ID", fired.has("ui.click"), str(fired))
	AudioManager.played.disconnect(cb)
	_check("打开/关闭/确认/错误音均已登记",
		AudioManager.has_entry("ui.open") and AudioManager.has_entry("ui.close")
		and AudioManager.has_entry("ui.confirm") and AudioManager.has_entry("ui.error"))


func _test_music() -> void:
	lines.append("[A3] BGM")
	_check("播放农场 BGM", AudioManager.play_music("music.farm", 0.2))
	_check("当前曲目为 farm", AudioManager.current_music == "music.farm")
	var fired: Array = []
	var cb := func(id: String): fired.append(id)
	AudioManager.played.connect(cb)
	_check("同曲目重复请求成功", AudioManager.play_music("music.farm", 0.2))
	_check("同曲目不重启", not fired.has("music.farm"), str(fired))
	AudioManager.played.disconnect(cb)
	_check("切到室内 BGM", AudioManager.play_music("music.interior", 0.2))
	_check("切曲后 current_music 更新", AudioManager.current_music == "music.interior")
	AudioManager.stop_music(0.05)


func _test_ambience() -> void:
	lines.append("[A4] 环境音")
	_check("设置农场白天音景", AudioManager.set_ambience("farm_day", 0.1))
	var layers1 := AudioManager.ambience_layers()
	var day_layer := String((AudioManager.profiles["farm_day"]["ambience_layers"] as Array)[0])
	_check("白天音景含昼间底噪", layers1.has(day_layer), str(layers1))
	_check("昼间底噪为正式素材", String((AudioManager.entries[day_layer] as Dictionary).get("source_pack", "")).find("Cozy") >= 0)
	_check("雨天叠加雨声层", (layers1.has("amb.rain")) == (int(WeatherManager.weather) >= WeatherManager.Kind.RAIN), str(layers1))
	var again := AudioManager.set_ambience("farm_day", 0.1)
	_check("同 profile 幂等", again and AudioManager.ambience_layers() == layers1)
	_check("切到夜晚音景", AudioManager.set_ambience("farm_night", 0.1))
	var night_layer := String((AudioManager.profiles["farm_night"]["ambience_layers"] as Array)[0])
	_check("夜晚层为夜间底噪", AudioManager.ambience_layers().has(night_layer), str(AudioManager.ambience_layers()))
	_check("冬季音景有独立 BGM", AudioManager.profiles.has("farm_winter") and String(AudioManager.profiles["farm_winter"]["music_track_id"]) == "music.winter")
	_check("室内音景为正式室内底噪", String((AudioManager.profiles["interior"]["ambience_layers"] as Array)[0]) == "amb.cafe")
	_check("未知音景被拒绝", not AudioManager.set_ambience("nope", 0.1))
	_check("音景 profile 有 BGM 映射", AudioManager.profiles.has("farm_day") and String(AudioManager.profiles["farm_day"]["music_track_id"]) == "music.farm")


func _ids_starting_with(prefix: String) -> Array:
	var out: Array = []
	for id in AudioManager.entries.keys():
		if String(id).begins_with(prefix):
			out.append(id)
	return out


func _test_volume() -> void:
	lines.append("[A5] 音量")
	SettingsManager.set_value("audio.ambience", 0.0, true)
	_check("环境音 0 静音 Ambience 总线", AudioServer.is_bus_mute(AudioServer.get_bus_index("Ambience")))
	SettingsManager.set_value("audio.ambience", 0.6, true)
	_check("环境音恢复 0.6", is_equal_approx(AudioManager.bus_linear("Ambience"), 0.6))
	AudioManager.play_music("music.farm", 0.05)
	var base_db := float((AudioManager.entries["music.farm"] as Dictionary).get("base_volume_db", -9.0))
	AudioManager.set_paused(true)
	_check("暂停时 BGM 降到约 35%", absf(AudioManager.music_volume_db() - (base_db * 0.35)) < 0.6, str(AudioManager.music_volume_db()))
	AudioManager.set_paused(false)
	_check("恢复后 BGM 回到基准", absf(AudioManager.music_volume_db() - base_db) < 0.6, str(AudioManager.music_volume_db()))
