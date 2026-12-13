extends Node
## WeatherManager —— 天气与温度。天气按天刷新，温度随季节与时刻变化

signal weather_changed

enum Kind { SUNNY, CLOUDY, RAIN, STORM }

const NAMES := ["晴", "多云", "小雨", "雷雨"]
const GLYPHS := ["☀", "☁", "☂", "⚡"]
const SEASON_BASE_TEMP := [17.0, 28.0, 16.0, 1.5]
const WEATHER_TEMP_MOD := [2.5, 0.0, -3.0, -4.5]

var weather: int = Kind.SUNNY
var base_temp: float = 17.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	TimeManager.day_started.connect(_on_day_started)
	roll_for_today()


func _on_day_started(_day_index: int) -> void:
	roll_for_today()


func roll_for_today() -> void:
	var s := TimeManager.season
	var weights: Array = [
		[0.5, 0.28, 0.16, 0.06],  # 春
		[0.52, 0.22, 0.18, 0.08], # 夏
		[0.46, 0.28, 0.2, 0.06],  # 秋
		[0.4, 0.32, 0.1, 0.18],   # 冬 雪雨
	][clampi(s, 0, 3)]
	var roll := _rng.randf()
	var acc := 0.0
	weather = 0
	for i in weights.size():
		acc += float(weights[i])
		if roll <= acc:
			weather = i
			break
	base_temp = float(SEASON_BASE_TEMP[s]) + _rng.randf_range(-2.0, 2.0) + float(WEATHER_TEMP_MOD[weather])
	weather_changed.emit()


## 当天当前时刻温度（℃）
func get_temperature() -> float:
	var h := TimeManager.get_hour_float()
	var curve := -cos((h - 5.0) / 24.0 * TAU)  # 5 点最低，17 点最高
	return base_temp + curve * 4.5


func is_raining() -> bool:
	return weather == Kind.RAIN or weather == Kind.STORM


func get_weather_name() -> String:
	return NAMES[clampi(weather, 0, 3)]


func get_glyph() -> String:
	return GLYPHS[clampi(weather, 0, 3)]


func get_summary() -> String:
	return "%s %d°C" % [get_weather_name(), int(round(get_temperature()))]


## 表现层用的显示名：低温降雨在画面上已经按雪表现，HUD 也跟着说"雪"，
## 但返回值只用于显示，不改变 weather 枚举本身（模型层仍只有四种天气）。
func get_display_name() -> String:
	if not is_raining():
		return get_weather_name()
	var cfg: Dictionary = {}
	var f := FileAccess.open("res://data/weather_visual.json", FileAccess.READ)
	if f != null:
		var parsed: Variant = JSON.parse_string(f.get_as_text())
		if typeof(parsed) == TYPE_DICTIONARY:
			cfg = parsed
	var threshold := float(cfg.get("snow_below_c", 1.0))
	if get_temperature() <= threshold:
		return "雪" if weather == Kind.RAIN else "雷雪"
	return get_weather_name()


func get_display_summary() -> String:
	return "%s %d°C" % [get_display_name(), int(round(get_temperature()))]


func serialize() -> Dictionary:
	return {"weather": weather, "base_temp": base_temp}


func deserialize(d: Dictionary) -> void:
	weather = int(d.get("weather", 0))
	base_temp = float(d.get("base_temp", 17.0))
	weather_changed.emit()
