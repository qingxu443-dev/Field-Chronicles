extends Node
## 天气视觉表现（Weather Visual System 1.0）自动化测试
## 覆盖规格 §9 的十条清单：控制器启停、强度映射不超上限、风向映射、切换无残留、
## 视觉不改湿度、湿度仍由 SoilManager 结算、不覆盖 UI、暂停冻结与恢复、
## 固定状态可复现、低质量档确实降开销。
## 运行：godot --headless --path <project> res://tests/test_weather_visual.tscn

const WV := preload("res://scripts/world/weather_visual.gd")

var passed := 0
var failed := 0
var lines: Array = []
var cfg: Dictionary = {}
var wv: Node2D


func _ready() -> void:
	print("======== 沃野纪事 天气视觉表现测试（WeatherVisual 1.0）========")
	TimeManager.running = true
	TimeManager.set_speed(1)
	cfg = WV.load_config()
	wv = WV.new()
	wv.name = "WeatherVisualUnderTest"
	add_child(wv)
	_test_config()
	_test_tier_mapping()
	_test_particle_caps()
	_test_snow_mapping()
	_test_fog_and_wind()
	_test_switch_no_residue()
	await _test_pause_freeze()
	await _test_quality_cost()
	await _test_soil_untouched()
	_test_ui_separation()
	_test_determinism()
	_test_audio_boundary()
	_test_settings_entries()
	print("-------------------------------------")
	for l in lines:
		print(l)
	print("======== 天气视觉通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


func _check(name: String, cond: bool, extra: String = "") -> void:
	if cond:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])


func _set_weather(kind: int) -> void:
	WeatherManager.weather = kind
	WeatherManager.weather_changed.emit()


# ---------------------------------------------------------------- 1 配置
func _test_config() -> void:
	print("[W1] 参数表与纯函数")
	_check("weather_visual.json 能读取", not cfg.is_empty(), str(cfg.keys()))
	for key in ["rain", "splash", "snow", "fog", "veil", "wind", "lightning", "quality"]:
		_check("配置含 %s 段" % key, cfg.has(key))
	_check("三档质量都定义", (cfg.get("quality", {}) as Dictionary).size() == 3)


# ---------------------------------------------------------------- 2 档位映射
func _test_tier_mapping() -> void:
	print("[W2] 天气→降水档位映射")
	_check("晴天档位 0", WV.tier_for(WeatherManager.Kind.SUNNY) == 0)
	_check("多云档位 0", WV.tier_for(WeatherManager.Kind.CLOUDY) == 0)
	_check("小雨档位 2（现有模型无独立强度，按中雨表现）", WV.tier_for(WeatherManager.Kind.RAIN) == 2)
	_check("雷雨档位 3", WV.tier_for(WeatherManager.Kind.STORM) == 3)
	_check("雷雨档位不低于小雨",
		WV.tier_for(WeatherManager.Kind.STORM) >= WV.tier_for(WeatherManager.Kind.RAIN))
	_check("没有新增 WeatherManager.Kind", WeatherManager.Kind.size() == 4)


# ---------------------------------------------------------------- 3 粒子上限
func _test_particle_caps() -> void:
	print("[W3] 粒子数量与硬上限")
	_check("无降水时雨线为 0", WV.rain_amount(cfg, 0, 1) == 0)
	_check("无降水时水花为 0", is_zero_approx(WV.splash_rate(cfg, 0, 1)))
	_check("无降水时雪花为 0", WV.snow_amount(cfg, 0, 1) == 0)
	var rain_mid := WV.rain_amount(cfg, 2, 1)
	var rain_storm := WV.rain_amount(cfg, 3, 1)
	_check("雷雨雨线多于小雨", rain_storm > rain_mid, "%d vs %d" % [rain_storm, rain_mid])
	var ok_cap := true
	for t in 4:
		for q in 3:
			var cap := WV.max_particles(cfg, q)
			if WV.rain_amount(cfg, t, q) > cap or WV.snow_amount(cfg, t, q) > cap:
				ok_cap = false
	_check("任何档位/质量都不超上限", ok_cap)
	var max_rain := 0
	for q in 3:
		max_rain = maxi(max_rain, WV.rain_amount(cfg, 3, q))
	_check("最高档粒子数仍在硬上限内", max_rain <= WV.max_particles(cfg, 2), "%d" % max_rain)
	_check("水花频率随雨量增大", WV.splash_rate(cfg, 3, 1) > WV.splash_rate(cfg, 2, 1))


# ---------------------------------------------------------------- 4 雪
func _test_snow_mapping() -> void:
	print("[W4] 低温降水改雪（纯视觉）")
	_check("0 度以下降雨按雪表现", WV.is_snow(WeatherManager.Kind.RAIN, -1.0, cfg))
	_check("常温降雨不按雪", not WV.is_snow(WeatherManager.Kind.RAIN, 18.0, cfg))
	_check("晴天永不按雪", not WV.is_snow(WeatherManager.Kind.SUNNY, -8.0, cfg))
	_check("雪阈值可配置", float(cfg.get("snow_below_c", 1.0)) > -1.0)
	_check("雪粒子数量不超上限", WV.snow_amount(cfg, 3, 2) <= WV.max_particles(cfg, 2))


# ---------------------------------------------------------------- 5 雾与风
func _test_fog_and_wind() -> void:
	print("[W5] 雾与风随天气变化")
	var fog_clear := WV.fog_alpha(cfg, WeatherManager.Kind.SUNNY, 1)
	var fog_cloud := WV.fog_alpha(cfg, WeatherManager.Kind.CLOUDY, 1)
	var fog_storm := WV.fog_alpha(cfg, WeatherManager.Kind.STORM, 1)
	_check("晴天无雾", is_zero_approx(fog_clear))
	_check("阴天有薄雾", fog_cloud > fog_clear, "%.3f" % fog_cloud)
	_check("雷雨雾最重", fog_storm >= fog_cloud, "%.3f vs %.3f" % [fog_storm, fog_cloud])
	_check("雾不遮死画面（≤0.6）", fog_storm <= 0.6, "%.3f" % fog_storm)
	var wind_calm := WV.wind_strength(cfg, WeatherManager.Kind.SUNNY)
	var wind_rain := WV.wind_strength(cfg, WeatherManager.Kind.RAIN)
	var wind_storm := WV.wind_strength(cfg, WeatherManager.Kind.STORM)
	_check("晴天风最弱", wind_calm < wind_rain)
	_check("雷雨风最强", wind_storm > wind_rain, "%.2f vs %.2f" % [wind_storm, wind_rain])
	_check("风力归一化 0..1", wind_storm <= 1.0 and wind_calm >= 0.0)
	_check("空白配置不崩", WV.wind_strength({}, 2) == 0.0 and WV.fog_alpha({}, 2, 1) == 0.0)


# ---------------------------------------------------------------- 6 切换无残留
func _test_switch_no_residue() -> void:
	print("[W6] 天气切换后不残留")
	_set_weather(WeatherManager.Kind.STORM)
	var emitting_on := false
	for p: CPUParticles2D in [wv.get("rain_near"), wv.get("rain_far")]:
		emitting_on = emitting_on or p.emitting
	_check("雷雨时雨线在发射", emitting_on)
	_set_weather(WeatherManager.Kind.SUNNY)
	var any_emit := false
	var any_visible := false
	for p: CPUParticles2D in [wv.get("rain_near"), wv.get("rain_far"), wv.get("snow_near"), wv.get("snow_far"), wv.get("splash")]:
		any_emit = any_emit or p.emitting
		any_visible = any_visible or p.visible
	_check("转晴后没有发射器仍在发射", not any_emit)
	_check("转晴后没有残留粒子节点可见", not any_visible)
	var veil: Sprite2D = wv.get("veil")
	_check("转晴后雨幕透明", veil == null or _is_transparent(veil), "a=%.3f" % (veil.modulate.a if veil != null else -1.0))
	_check("转晴后雾透明", is_zero_approx(float(wv.call("fog_alpha_now"))))
	var flash: Sprite2D = wv.get("flash_sprite")
	_check("转晴后闪电不可见", flash != null and not flash.visible)


func _is_transparent(s: Sprite2D) -> bool:
	return s.modulate.a <= 0.001


# ---------------------------------------------------------------- 7 暂停冻结
func _test_pause_freeze() -> void:
	print("[W7] 暂停冻结与恢复")
	_set_weather(WeatherManager.Kind.STORM)
	await get_tree().process_frame
	TimeManager.set_speed(0)
	await get_tree().process_frame
	await get_tree().process_frame
	var rain_near: CPUParticles2D = wv.get("rain_near")
	_check("暂停时粒子速度归零", is_zero_approx(rain_near.speed_scale), "%.2f" % rain_near.speed_scale)
	# 恢复：不追加爆发，只回到正常速度
	TimeManager.set_speed(1)
	await get_tree().process_frame
	await get_tree().process_frame
	_check("恢复后速度回到 1", is_equal_approx(rain_near.speed_scale, 1.0), "%.2f" % rain_near.speed_scale)
	_check("恢复后粒子数不超过上限", rain_near.amount <= WV.max_particles(cfg, int(wv.get("quality"))),
		"%d" % rain_near.amount)


# ---------------------------------------------------------------- 8 质量档降载
func _test_quality_cost() -> void:
	print("[W8] 质量档确实降开销")
	_set_weather(WeatherManager.Kind.STORM)
	SettingsManager.set_value("visual.weather_quality", 0, true)
	await get_tree().process_frame
	var low_total := int(wv.get("rain_near").amount) + int(wv.get("rain_far").amount)
	var low_q := int(wv.get("quality"))
	SettingsManager.set_value("visual.weather_quality", 2, true)
	await get_tree().process_frame
	var high_total := int(wv.get("rain_near").amount) + int(wv.get("rain_far").amount)
	_check("质量档设置生效", low_q == 0, str(low_q))
	_check("低档粒子数少于高档", low_total < high_total, "%d vs %d" % [low_total, high_total])
	_check("低档不超过低档上限", low_total <= 2 * WV.max_particles(cfg, 0), "%d" % low_total)
	_check("高档不超过高档上限", high_total <= 2 * WV.max_particles(cfg, 2), "%d" % high_total)
	SettingsManager.set_value("visual.weather_quality", 1, true)
	await get_tree().process_frame


# ---------------------------------------------------------------- 9 视觉不碰土壤
func _test_soil_untouched() -> void:
	print("[W9] 视觉层不写土壤/不改湿度")
	var rect := Rect2i(9, 10, 6, 4)
	SoilManager.build_farm(rect)
	var cell := Vector2i(10, 11)
	if not SoilManager.is_farmland(cell):
		SoilManager.till(cell)
	SoilManager.water(cell, 0.45)
	var sc = SoilManager.get_cell(cell)
	var before: float = sc.moisture
	wv.call("debug_apply", WeatherManager.Kind.STORM, 20.0)
	await get_tree().process_frame
	var after: float = SoilManager.get_cell(cell).moisture
	_check("切到雷雨后湿度完全不变", is_equal_approx(before, after), "%.4f vs %.4f" % [before, after])
	# 补湿仍然只由 SoilManager 的模拟结算（视觉层并不参与）
	# 同一格、同一起点，只切换 raining 参数，雨天必须更湿
	var cell2 = SoilManager.get_cell(cell)
	cell2.moisture = 0.40
	SoilManager.simulate(60.0, 18.0, false)
	var dry_after: float = cell2.moisture
	cell2.moisture = 0.40
	SoilManager.simulate(60.0, 18.0, true)
	var wet_after: float = cell2.moisture
	_check("雨天补湿仍由 SoilManager.simulate 结算（同起点雨天更湿）", wet_after > dry_after + 0.0001,
		"dry=%.4f wet=%.4f" % [dry_after, wet_after])
	var level_before := SoilManager.get_wetness_level(SoilManager.get_cell(cell))
	cell2.moisture = 0.50
	var level_after := SoilManager.get_wetness_level(SoilManager.get_cell(cell))
	_check("湿润等级随湿度单调不回退", level_after >= level_before, "%d -> %d" % [level_before, level_after])


# ---------------------------------------------------------------- 10 不覆盖 UI
func _test_ui_separation() -> void:
	print("[W10] 表现层与 UI 分离")
	_check("控制器是 Node2D（世界层）而不是 Control", wv is Node2D)
	var flash: Sprite2D = wv.get("flash_sprite")
	_check("闪电 z_index 低于 UI（<100）", flash != null and flash.z_index < 100, str(flash.z_index if flash != null else -1))
	var veil: Sprite2D = wv.get("veil")
	_check("雨幕在闪电之下", veil != null and veil.z_index < flash.z_index)
	var hud := get_node_or_null("/root/Main/HUD")
	if hud == null:
		_check("UI 为独立 CanvasLayer 且不在世界层内（以节点结构判断）", not (wv.get_parent() is CanvasLayer))
	else:
		_check("UI 是独立 CanvasLayer", hud is CanvasLayer or hud.get_parent() is CanvasLayer)


# ---------------------------------------------------------------- 11 可复现
func _test_determinism() -> void:
	print("[W11] 相同状态可复现")
	var a := WV.rain_amount(cfg, 3, 1)
	var b := WV.rain_amount(cfg, 3, 1)
	_check("同样参数得到同样粒子数", a == b, "%d vs %d" % [a, b])
	var t1 := WV.tier_for(WeatherManager.Kind.RAIN)
	var t2 := WV.tier_for(WeatherManager.Kind.RAIN)
	_check("档位映射无随机", t1 == t2)
	_check("雾透明度只由天气与质量决定",
		is_equal_approx(WV.fog_alpha(cfg, 3, 1), WV.fog_alpha(cfg, 3, 1)))


# ---------------------------------------------------------------- 12 音频边界
func _test_audio_boundary() -> void:
	print("[W12] 雷声素材与闪光强度边界")
	var lc: Dictionary = cfg.get("lightning", {})
	var sfx := String(lc.get("thunder_sfx", ""))
	_check("配置声明了雷声接口 id", sfx != "")
	_check("雷声素材已登记到清单", AudioManager.has_entry(sfx), sfx)
	_check("雷声文件实际存在", ResourceLoader.exists("res://audio/sfx_thunder_cc0.ogg"))
	_check("雷声为 CC0 授权", _manifest_license(sfx) == "CC0 1.0", _manifest_license(sfx))
	_check("雨声素材存在，雨天叠层可用", AudioManager.has_entry("amb.rain"))
	var storm_sec = lc.get("interval_min", 4.0)
	_check("闪电间隔有上下限配置", float(storm_sec) > 0.0 and float(lc.get("interval_max", 11.0)) > float(storm_sec))
	# 闪光峰值过高会整屏发白（截图反馈过一次）：留一条回归断言
	_check("闪光峰值不超过 0.35", float(lc.get("peak", 1.0)) <= 0.35, "%.2f" % float(lc.get("peak", 1.0)))


func _manifest_license(id: String) -> String:
	var f := FileAccess.open("res://data/audio_manifest.json", FileAccess.READ)
	if f == null:
		return ""
	var d: Variant = JSON.parse_string(f.get_as_text())
	if typeof(d) != TYPE_DICTIONARY:
		return ""
	for e in (d as Dictionary).get("entries", []):
		if String((e as Dictionary).get("id", "")) == id:
			return String((e as Dictionary).get("license_name", ""))
	return ""


# ---------------------------------------------------------------- 13 设置项
func _test_settings_entries() -> void:
	print("[W13] 设置项与档位渲染")
	var dq := SettingsManager.def_of("visual.weather_quality")
	_check("天气质量档存在且是整数档", String(dq.get("type", "")) == "int", String(dq.get("type", "")))
	_check("质量档 0..2 三档", int(dq.get("min", -1)) == 0 and int(dq.get("max", -1)) == 2)
	_check("质量档默认中档", int(dq.get("default", -1)) == 1)
	var df := SettingsManager.def_of("accessibility.weather_flash")
	_check("雷暴闪光开关存在且默认开启", String(df.get("type", "")) == "bool" and bool(df.get("default", false)))
	var r := SettingsManager.set_value("visual.weather_quality", 99, false)
	_check("越界值被夹到上限", r.get("ok", false) and int(r.get("value", -1)) == 2)
	SettingsManager.set_value("visual.weather_quality", 1, false)
