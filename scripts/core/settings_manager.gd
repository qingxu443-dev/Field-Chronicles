extends Node
## SettingsManager —— 设备级游戏设置（与农场存档彻底分离）
## 规格：SET-1 设置数据层 + SET-2 设置中心。设置只写 user://settings.cfg，
## 不进入任何存档槽位；损坏时回退默认值并记录诊断，不影响农场存档。

signal setting_changed(id: String, value: Variant)
signal settings_applied()
signal settings_saved(ok: bool, message: String)

const SCHEMA_VERSION := 1
const DEFAULT_PATH := "user://settings.cfg"
const SECTION := "settings"

## 每项设置：稳定 ID / 分类 / 名称 / 说明 / 类型 / 默认 / 范围或选项 / 平台
const REGISTRY := [
	{"id": "audio.master", "cat": "音频", "name": "总音量", "desc": "控制所有游戏音频的总输出",
		"type": "float", "default": 0.9, "min": 0.0, "max": 1.0, "step": 0.05, "platform": "all"},
	{"id": "audio.music", "cat": "音频", "name": "背景音乐", "desc": "只控制 BGM 总线",
		"type": "float", "default": 0.7, "min": 0.0, "max": 1.0, "step": 0.05, "platform": "all"},
	{"id": "audio.ambience", "cat": "音频", "name": "环境音", "desc": "风、雨、鸟鸣与室内底噪",
		"type": "float", "default": 0.8, "min": 0.0, "max": 1.0, "step": 0.05, "platform": "all"},
	{"id": "audio.sfx", "cat": "音频", "name": "游戏音效", "desc": "工具、交互与世界音效",
		"type": "float", "default": 0.9, "min": 0.0, "max": 1.0, "step": 0.05, "platform": "all"},
	{"id": "audio.ui", "cat": "音频", "name": "界面音效", "desc": "面板、按钮与提示音",
		"type": "float", "default": 0.8, "min": 0.0, "max": 1.0, "step": 0.05, "platform": "all"},
	{"id": "audio.mute", "cat": "音频", "name": "静音", "desc": "一键静音，取消后恢复各分组音量",
		"type": "bool", "default": false, "platform": "all"},
	{"id": "display.ui_scale", "cat": "画面", "name": "界面缩放", "desc": "整体放大或缩小 UI，不裁掉按钮",
		"type": "float", "default": 1.0, "min": 0.85, "max": 1.3, "step": 0.05, "platform": "all"},
	{"id": "display.fullscreen", "cat": "画面", "name": "全屏", "desc": "切换窗口/全屏（桌面平台）",
		"type": "bool", "default": false, "platform": "desktop"},
	{"id": "display.reduced_motion", "cat": "画面", "name": "减少动态效果", "desc": "关闭非必要动画与闪烁",
		"type": "bool", "default": false, "platform": "all"},
	{"id": "visual.weather_quality", "cat": "画面", "name": "天气粒子质量", "desc": "雨雪、雾与水花的粒子数量；低档更省电，高档更密",
		"type": "int", "default": 1, "min": 0, "max": 2, "step": 1, "platform": "all",
		"options": ["低", "中", "高"]},
	{"id": "controls.touch_mode", "cat": "操作", "name": "触屏操作", "desc": "显示屏幕方向键与操作按钮",
		"type": "bool", "default": false, "platform": "all"},
	{"id": "gameplay.confirm_destructive", "cat": "游戏体验", "name": "危险操作二次确认", "desc": "删除、覆盖存档等操作需要再次确认",
		"type": "bool", "default": true, "platform": "all"},
	{"id": "accessibility.large_text", "cat": "辅助功能", "name": "大字号", "desc": "主要界面文字整体放大",
		"type": "bool", "default": false, "platform": "all"},
	{"id": "accessibility.high_contrast", "cat": "辅助功能", "name": "高对比度", "desc": "提高文字与背景对比",
		"type": "bool", "default": false, "platform": "all"},
	{"id": "accessibility.weather_flash", "cat": "辅助功能", "name": "雷暴闪光", "desc": "关闭后雷暴只打雷不闪屏，降低光敏刺激",
		"type": "bool", "default": true, "platform": "all"},
]

var config_path: String = DEFAULT_PATH
var values: Dictionary = {}
var last_error: String = ""


func _ready() -> void:
	load_settings()
	apply_all()


func registry() -> Array:
	return REGISTRY


func categories() -> Array:
	var out: Array = []
	for e in REGISTRY:
		var c := String((e as Dictionary).get("cat", ""))
		if out.any(func(x: Dictionary) -> bool: return String(x.get("id", "")) == c):
			continue
		out.append({"id": c, "label": c})
	return out


func entries_of(cat: String) -> Array:
	var out: Array = []
	for e in REGISTRY:
		var d: Dictionary = (e as Dictionary).duplicate(true)
		if String(d.get("cat", "")) != cat:
			continue
		d["label"] = String(d.get("name", d.get("id", "")))
		d["note"] = String(d.get("desc", ""))
		d["support"] = "supported" if is_supported(d) else "unsupported"
		out.append(d)
	return out


func def_of(id: String) -> Dictionary:
	for e in REGISTRY:
		if String((e as Dictionary).get("id", "")) == id:
			return (e as Dictionary).duplicate(true)
	return {}


func is_supported(e: Dictionary) -> bool:
	var p := String(e.get("platform", "all"))
	if p == "all":
		return true
	var platform := "android" if OS.get_name() == "Android" else "desktop"
	return p == platform


func default_of(id: String) -> Variant:
	var d := def_of(id)
	return d.get("default", null)


func get_value(id: String) -> Variant:
	if values.has(id):
		return values[id]
	return default_of(id)


func get_float(id: String) -> float:
	return float(get_value(id))


func get_bool(id: String) -> bool:
	return bool(get_value(id))


## 用户修改入口：校验 → 写内存 → 应用到子系统 → 发信号（不立即写盘，由 UI 节流/退出保存）
func set_value(id: String, value: Variant, apply_now: bool = true) -> Dictionary:
	var d := def_of(id)
	if d.is_empty():
		return {"ok": false, "code": "UNKNOWN_SETTING", "message": "没有这项设置：%s" % id}
	var v: Variant = _coerce(d, value)
	if v == null:
		return {"ok": false, "code": "VALUE_INVALID", "message": "设置值超出范围"}
	values[id] = v
	if apply_now:
		_apply_one(id)
	setting_changed.emit(id, v)
	return {"ok": true, "code": "OK", "message": "", "value": v}


func _coerce(d: Dictionary, value: Variant) -> Variant:
	var t := String(d.get("type", "bool"))
	match t:
		"bool":
			return bool(value)
		"float":
			var f := float(value)
			if is_nan(f) or is_inf(f):
				return null
			f = clampf(f, float(d.get("min", 0.0)), float(d.get("max", 1.0)))
			return f
		"int":
			return clampi(int(value), int(d.get("min", 0)), int(d.get("max", 100)))
	return null


func load_settings() -> Dictionary:
	values = {}
	for e in REGISTRY:
		values[String(e.get("id", ""))] = e.get("default", null)
	var f := FileAccess.open(config_path, FileAccess.READ)
	if f == null:
		last_error = ""
		return {"ok": true, "code": "DEFAULTS", "message": "首次启动，使用默认设置"}
	var text := f.get_as_text()
	var cfg := ConfigFile.new()
	var err := cfg.parse(text)
	if err != OK:
		last_error = "配置文件解析失败（%d），已回退默认值" % err
		_apply_all_values_only()
		return {"ok": false, "code": "CONFIG_CORRUPT", "message": last_error}
	var ver := int(cfg.get_value(SECTION, "schema_version", 0))
	for e in REGISTRY:
		var id := String(e.get("id", ""))
		if not cfg.has_section_key(SECTION, id):
			continue
		var v: Variant = _coerce(e, cfg.get_value(SECTION, id))
		if v != null:
			values[id] = v
	last_error = ""
	return {"ok": true, "code": "OK", "message": "已读取设置（v%d）" % ver}


func _apply_all_values_only() -> void:
	for id in values.keys():
		_apply_one(String(id))


## 写盘：临时文件 + 读回校验 + 替换；失败不谎报成功
func save_settings() -> Dictionary:
	var dir := config_path.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var tmp := config_path + ".tmp"
	var cfg := ConfigFile.new()
	cfg.set_value(SECTION, "schema_version", SCHEMA_VERSION)
	for e in REGISTRY:
		var id := String(e.get("id", ""))
		cfg.set_value(SECTION, id, values.get(id, e.get("default", null)))
	var err := cfg.save(tmp)
	if err != OK:
		last_error = "设置写入失败（%d）" % err
		settings_saved.emit(false, last_error)
		return {"ok": false, "code": "WRITE_FAILED", "message": last_error}
	var back := ConfigFile.new()
	if back.load(tmp) != OK or not back.has_section(SECTION):
		DirAccess.remove_absolute(tmp)
		last_error = "设置读回校验失败"
		settings_saved.emit(false, last_error)
		return {"ok": false, "code": "VERIFY_FAILED", "message": last_error}
	if FileAccess.file_exists(config_path):
		DirAccess.remove_absolute(config_path)
	var err2 := DirAccess.rename_absolute(tmp, config_path)
	if err2 != OK:
		DirAccess.remove_absolute(tmp)
		last_error = "设置替换失败（%d）" % err2
		settings_saved.emit(false, last_error)
		return {"ok": false, "code": "REPLACE_FAILED", "message": last_error}
	last_error = ""
	settings_saved.emit(true, "设置已保存")
	return {"ok": true, "code": "OK", "message": "设置已保存"}


func reset_defaults() -> Dictionary:
	for e in REGISTRY:
		values[String(e.get("id", ""))] = e.get("default", null)
	_apply_all_values_only()
	apply_all()
	var r := save_settings()
	settings_applied.emit()
	return r


## 把全部设置推给各子系统（音频 / 窗口 / UI / 输入）
func apply_all() -> void:
	_apply_all_values_only()
	var is_headless := DisplayServer.get_name() == "headless"
	if not is_headless:
		var want_full := get_bool("display.fullscreen")
		var mode := DisplayServer.window_get_mode()
		var is_full := mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
		if want_full != is_full:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if want_full else DisplayServer.WINDOW_MODE_WINDOWED)
	settings_applied.emit()


func _apply_one(id: String) -> void:
	match id:
		"audio.master", "audio.music", "audio.ambience", "audio.sfx", "audio.ui", "audio.mute":
			if Engine.has_singleton("AudioManager") or get_node_or_null("/root/AudioManager") != null:
				AudioManager.apply_settings()
		"controls.touch_mode":
			GameManager.touch_mode = get_bool(id)
			if GameManager.hud != null and GameManager.hud.has_method("set_touch_mode"):
				GameManager.hud.call("set_touch_mode", GameManager.touch_mode)
		"display.fullscreen":
			if DisplayServer.get_name() != "headless":
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if get_bool(id) else DisplayServer.WINDOW_MODE_WINDOWED)
		"display.ui_scale":
			var w := get_window()
			if w != null and DisplayServer.get_name() != "headless":
				w.content_scale_factor = clampf(get_float(id), 0.85, 1.3)
		"display.reduced_motion", "accessibility.large_text", "accessibility.high_contrast":
			if GameManager.hud != null and GameManager.hud.has_method("apply_visual_prefs"):
				GameManager.hud.call("apply_visual_prefs")
		_:
			pass


## 设置是否与农场存档隔离（供测试断言）
func is_inside_save_slot() -> bool:
	return config_path.begins_with("user://saves")


func settings_snapshot() -> Dictionary:
	return values.duplicate(true)
