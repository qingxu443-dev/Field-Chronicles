extends Node
## AudioManager —— 统一音频入口（规格 08 / A1）
## 总线：Master → Music / Ambience / SFX / UI。只接受 manifest 里登记过的 ID；
## 资源缺失只警告一次并跳过，不让核心玩法崩溃。音量来自 SettingsManager，不写农场存档。

signal played(id: String)
signal warning_issued(text: String)

const MANIFEST_PATH := "res://data/audio_manifest.json"
const PROFILE_PATH := "res://data/audio_scene_profiles.json"
const MAX_SFX := 12
const MAX_UI := 6

var entries: Dictionary = {}
var profiles: Dictionary = {}
var current_music: String = ""
var current_profile: String = ""

var _music_players: Array = []
var _music_active := 0
var _ambience_players: Dictionary = {}   # layer_id -> {player, id}
var _sfx_pool: Array = []
var _ui_pool: Array = []
var _cache: Dictionary = {}
var _warned: Dictionary = {}
var _last_play_msec: Dictionary = {}
var _play_counts: Dictionary = {}
var _paused := false


func _ready() -> void:
	_ensure_buses()
	load_manifest()
	load_profiles()
	_make_pools()
	if SettingsManager != null:
		apply_settings()
	TimeManager.day_started.connect(_on_day_started)
	TimeManager.season_started.connect(_on_season_started)
	WeatherManager.weather_changed.connect(_on_weather_changed)


func _ensure_buses() -> void:
	for bus_name in ["Music", "Ambience", "SFX", "UI"]:
		if AudioServer.get_bus_index(bus_name) >= 0:
			continue
		var idx := AudioServer.bus_count
		AudioServer.add_bus(idx)
		AudioServer.set_bus_name(idx, bus_name)
		AudioServer.set_bus_send(idx, "Master")


func load_manifest() -> Dictionary:
	entries = {}
	var f := FileAccess.open(MANIFEST_PATH, FileAccess.READ)
	if f == null:
		push_warning("[audio] 读不到 %s" % MANIFEST_PATH)
		return entries
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("[audio] manifest 不是字典")
		return entries
	for e in (data as Dictionary).get("entries", []):
		if typeof(e) == TYPE_DICTIONARY:
			var id := String((e as Dictionary).get("id", ""))
			if id != "":
				entries[id] = (e as Dictionary).duplicate(true)
	return entries


func load_profiles() -> Dictionary:
	profiles = {}
	var f := FileAccess.open(PROFILE_PATH, FileAccess.READ)
	if f == null:
		push_warning("[audio] 读不到 %s" % PROFILE_PATH)
		return profiles
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) == TYPE_DICTIONARY:
		profiles = (data as Dictionary).duplicate(true)
	return profiles


func _make_pools() -> void:
	_music_players = [_new_player("MusicA", "Music"), _new_player("MusicB", "Music")]
	for i in MAX_SFX:
		var p := _new_player("SFX%d" % i, "SFX")
		_sfx_pool.append(p)
	for i in MAX_UI:
		var p := _new_player("UI%d" % i, "UI")
		_ui_pool.append(p)


func _new_player(node_name: String, bus: String) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.name = node_name
	p.bus = bus
	add_child(p)
	return p


# ---------------------------------------------------------------- 音量
func apply_settings() -> void:
	if SettingsManager == null:
		return
	set_bus_volume("Master", SettingsManager.get_float("audio.master"))
	set_bus_volume("Music", SettingsManager.get_float("audio.music"))
	set_bus_volume("Ambience", SettingsManager.get_float("audio.ambience"))
	set_bus_volume("SFX", SettingsManager.get_float("audio.sfx"))
	set_bus_volume("UI", SettingsManager.get_float("audio.ui"))
	var mute := SettingsManager.get_bool("audio.mute")
	AudioServer.set_bus_mute(AudioServer.get_bus_index("Master"), mute)


func set_bus_volume(bus: String, linear: float) -> bool:
	var idx := AudioServer.get_bus_index(bus)
	if idx < 0:
		return false
	var v := clampf(linear, 0.0, 1.0)
	AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(v, 0.0001)))
	AudioServer.set_bus_mute(idx, v <= 0.0001)
	return true


func bus_linear(bus: String) -> float:
	var idx := AudioServer.get_bus_index(bus)
	if idx < 0:
		return 0.0
	return db_to_linear(AudioServer.get_bus_volume_db(idx))


# ---------------------------------------------------------------- 播放
func has_entry(id: String) -> bool:
	return entries.has(id)


func _stream_of(entry: Dictionary) -> AudioStream:
	var path := String(entry.get("path", ""))
	if path == "" or not ResourceLoader.exists(path):
		if not _warned.has(path):
			_warned[path] = true
			var msg := "音频缺失：%s（%s）" % [path, String(entry.get("id", ""))]
			push_warning("[audio] %s" % msg)
			warning_issued.emit(msg)
		return null
	if _cache.has(path):
		return _cache[path]
	var s: Resource = load(path)
	if s == null:
		return null
	# 背景音乐与环境层要循环播放：导出的 ogg/mp3 默认 loop=false，
	# 放完一遍就静音了（这就是「背景音乐只放一轮」的原因）
	var kind := String(entry.get("type", ""))
	if kind == "music" or kind == "ambience":
		s = _loop_stream(s)
	_cache[path] = s
	return s


## 复制一份流并打开循环，避免改动全局缓存的资源
func _loop_stream(src: Resource) -> Resource:
	if src is AudioStreamOggVorbis or src is AudioStreamMP3:
		var dup: AudioStream = (src as AudioStream).duplicate()
		dup.set("loop", true)
		return dup
	if src is AudioStreamWAV:
		var wav: AudioStreamWAV = (src as AudioStreamWAV).duplicate()
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_end = wav.data.size() / (2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1)
		return wav
	return src


func _can_play(entry: Dictionary) -> bool:
	var id := String(entry.get("id", ""))
	var cd := float(entry.get("cooldown_seconds", 0.0))
	var now := Time.get_ticks_msec()
	if cd > 0.0 and _last_play_msec.has(id) and now - int(_last_play_msec[id]) < int(cd * 1000.0):
		return false
	var cap := int(entry.get("max_instances", 4))
	if int(_play_counts.get(id, 0)) >= cap:
		return false
	return true


func _mark_play(entry: Dictionary) -> void:
	var id := String(entry.get("id", ""))
	_last_play_msec[id] = Time.get_ticks_msec()
	_play_counts[id] = int(_play_counts.get(id, 0)) + 1
	get_tree().create_timer(0.5).timeout.connect(func() -> void:
		_play_counts[id] = maxi(0, int(_play_counts.get(id, 1)) - 1))
	played.emit(id)


func play_sfx(id: String, opts: Dictionary = {}) -> bool:
	if not entries.has(id):
		_warn_unknown(id)
		return false
	var entry: Dictionary = entries[id]
	var st := _stream_of(entry)
	if st == null:
		return false
	if not _can_play(entry):
		return false
	var p := _free_player(_sfx_pool)
	if p == null:
		return false
	p.stream = st
	p.volume_db = float(entry.get("base_volume_db", 0.0)) + float(opts.get("volume_db", 0.0))
	var lo := float(entry.get("pitch_min", 1.0))
	var hi := float(entry.get("pitch_max", 1.0))
	p.pitch_scale = randf_range(lo, hi) if hi > lo else 1.0
	p.play()
	_mark_play(entry)
	return true


func play_ui(id: String) -> bool:
	if not entries.has(id):
		_warn_unknown(id)
		return false
	var entry: Dictionary = entries[id]
	var st := _stream_of(entry)
	if st == null:
		return false
	if not _can_play(entry):
		return false
	var p := _free_player(_ui_pool)
	if p == null:
		return false
	p.stream = st
	p.volume_db = float(entry.get("base_volume_db", 0.0))
	p.pitch_scale = 1.0
	p.play()
	_mark_play(entry)
	return true


func _free_player(pool: Array) -> AudioStreamPlayer:
	for p in pool:
		if not (p as AudioStreamPlayer).playing:
			return p
	return null


func _warn_unknown(id: String) -> void:
	if _warned.has(id):
		return
	_warned[id] = true
	var msg := "未登记的音频 ID：%s" % id
	push_warning("[audio] %s" % msg)
	warning_issued.emit(msg)


func play_music(track_id: String, fade_seconds: float = 1.5) -> bool:
	if track_id == current_music and (_music_players[_music_active] as AudioStreamPlayer).playing:
		return true
	if not entries.has(track_id):
		_warn_unknown(track_id)
		return false
	var entry: Dictionary = entries[track_id]
	var st := _stream_of(entry)
	if st == null:
		return false
	var old: AudioStreamPlayer = _music_players[_music_active]
	var next_idx := 1 - _music_active
	var nxt: AudioStreamPlayer = _music_players[next_idx]
	nxt.stream = st
	nxt.volume_db = float(entry.get("base_volume_db", -8.0))
	nxt.play()
	current_music = track_id
	_music_active = next_idx
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(nxt, "volume_db", float(entry.get("base_volume_db", -8.0)), maxf(0.05, fade_seconds))
	tw.tween_property(old, "volume_db", -60.0, maxf(0.05, fade_seconds))
	tw.chain().tween_callback(func() -> void: old.stop())
	played.emit(track_id)
	return true


func stop_music(fade_seconds: float = 1.0) -> void:
	var p: AudioStreamPlayer = _music_players[_music_active]
	if not p.playing:
		current_music = ""
		return
	var tw := create_tween()
	tw.tween_property(p, "volume_db", -60.0, maxf(0.05, fade_seconds))
	tw.tween_callback(func() -> void:
		p.stop()
		current_music = "")


func set_ambience(profile_id: String, fade_seconds: float = 2.0) -> bool:
	var prof: Dictionary = profiles.get(profile_id, {})
	if prof.is_empty():
		_warn_unknown(profile_id)
		return false
	if profile_id == current_profile:
		return true
	var layers: Array = (prof.get("ambience_layers", []) as Array).duplicate()
	var overlays: Array = []
	var weather := int(WeatherManager.weather)
	var wov: Dictionary = prof.get("weather_overlay", {})
	if weather >= WeatherManager.Kind.RAIN:
		overlays.append(String(wov.get("rain", "")))
	# 雷暴额外叠一层风（雨声之外多一层环境压力），素材缺失时自动跳过
	if weather >= WeatherManager.Kind.STORM:
		overlays.append(String(wov.get("wind", "")))
	for ov in overlays:
		var oid := String(ov)
		if oid != "" and not layers.has(oid):
			layers.append(oid)
	var wanted: Array = []
	for l in layers:
		var e: Dictionary = entries.get(String(l), {})
		if not e.is_empty():
			wanted.append(String(l))
	# 停掉不在新 profile 里的层
	for layer_id in _ambience_players.keys():
		if wanted.has(String(layer_id)):
			continue
		var old: Dictionary = _ambience_players[layer_id]
		var p: AudioStreamPlayer = old["player"]
		var old_lid := String(layer_id)
		var tw := create_tween()
		tw.tween_property(p, "volume_db", -60.0, maxf(0.05, fade_seconds))
		tw.tween_callback(func() -> void:
			p.stop()
			_ambience_players.erase(old_lid))
	# 启动新层
	for lid in wanted:
		if _ambience_players.has(lid):
			continue
		var entry: Dictionary = entries[lid]
		var st := _stream_of(entry)
		if st == null:
			continue
		var p := _new_player("Amb_%s" % lid, "Ambience")
		p.stream = st
		p.volume_db = -60.0
		p.play()
		_ambience_players[lid] = {"player": p, "id": lid}
		var target := float(entry.get("base_volume_db", -12.0))
		var tw := create_tween()
		tw.tween_property(p, "volume_db", target, maxf(0.05, fade_seconds))
	current_profile = profile_id
	played.emit("profile:%s" % profile_id)
	return true


func set_paused(is_paused: bool) -> void:
	_paused = is_paused
	for p in _music_players:
		var base := float((entries.get(current_music, {}) as Dictionary).get("base_volume_db", -8.0))
		(p as AudioStreamPlayer).volume_db = base * 0.35 if is_paused else base
	if is_paused:
		stop_all_transient_sfx()


func music_volume_db() -> float:
	return (_music_players[_music_active] as AudioStreamPlayer).volume_db


func stop_all_transient_sfx() -> void:
	for p in _sfx_pool + _ui_pool:
		(p as AudioStreamPlayer).stop()


func ambience_layers() -> Array:
	return _ambience_players.keys()


func is_manifest_ready() -> bool:
	return not entries.is_empty()


# ---------------------------------------------------------------- 场景联动（不逐帧）
func farm_profile() -> String:
	var hour := int(float(TimeManager.total_minutes) / 60.0) % 24
	var night := hour >= 20 or hour < 6
	if not night and int(TimeManager.season) == 3:
		return "farm_winter"
	return "farm_night" if night else "farm_day"


## 村镇的白昼/夜晚环境音（Alderbrook 首期只有室外，没有独立室内 profile）
func village_profile() -> String:
	var hour := int(float(TimeManager.total_minutes) / 60.0) % 24
	var night := hour >= 20 or hour < 6
	return "village_night" if night else "village_day"


## 当前所在地图对应的场景音；切图、跨日、换季、天气变化都走这一个入口，
## 避免「在村镇过夜却还放着农场白天环境音」这种错位。
func active_profile() -> String:
	if MapRouter.current_map == "alderbrook_town":
		return village_profile()
	return farm_profile()


func _on_day_started(_day_index: int) -> void:
	if GameManager.is_inside():
		return
	set_ambience(active_profile())


func _on_season_started(_season: int) -> void:
	if GameManager.is_inside():
		return
	set_ambience(active_profile())


func _on_weather_changed() -> void:
	if GameManager.is_inside():
		return
	var p := current_profile if current_profile != "" else active_profile()
	current_profile = ""  # 允许同 profile 重新计算天气叠加层
	set_ambience(p)
