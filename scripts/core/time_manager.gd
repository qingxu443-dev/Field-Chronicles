extends Node
## TimeManager —— 游戏历法、时间推进与季节循环
## 1 现实秒 ≈ 2.2 游戏分钟（1x），一天 24 小时，一季 14 天，四季循环
## 退出游戏后时间不推进（只有 running 为真时才走时）

signal clock_changed
signal simulation_tick(minutes: int)
signal day_started(day_index: int)
signal season_started(season: int)
signal year_started(year: int)
signal speed_changed(index: int)

const MINUTES_PER_DAY := 1440
const DAYS_PER_SEASON := 14
const SEASON_NAMES := ["春", "夏", "秋", "冬"]
const START_CLOCK := 360  # 06:00
const SIM_STEP := 10      # 每 10 游戏分钟做一次农业模拟
const SECONDS_PER_MINUTE := 0.45
const SPEED_VALUES := [0.0, 1.0, 2.0, 4.0]
const SPEED_NAMES := ["暂停", "1x", "2x", "4x"]

var total_minutes: int = START_CLOCK
var day_index: int = 0        # 累计天数（从 0 开始，存档保留）
var day: int = 1              # 季节内第几天 1..14
var season: int = 0           # 0 春 1 夏 2 秋 3 冬
var year: int = 1
var speed_index: int = 1
var running: bool = false

var _accum: float = 0.0
var _sim_accum: int = 0


func _process(delta: float) -> void:
	if not running:
		return
	var sp: float = SPEED_VALUES[speed_index]
	if sp <= 0.0:
		return
	_accum += delta * sp / SECONDS_PER_MINUTE
	var steps := int(_accum)
	if steps <= 0:
		return
	_accum -= float(steps)
	# 一帧最多推进 8 小时，避免卡顿时时间跳跃过大
	advance_minutes(mini(steps, 480))


## 推进指定游戏分钟（无头测试也直接调用它）
func advance_minutes(count: int) -> void:
	for _i in count:
		total_minutes += 1
		_sim_accum += 1
		if _sim_accum >= SIM_STEP:
			var step := _sim_accum
			_sim_accum = 0
			simulation_tick.emit(step)
		if total_minutes >= MINUTES_PER_DAY:
			total_minutes -= MINUTES_PER_DAY
			_roll_to_next_day()
		clock_changed.emit()


func _roll_to_next_day() -> void:
	day_index += 1
	day += 1
	if day > DAYS_PER_SEASON:
		day = 1
		season += 1
		season_started.emit(season)
		if season > 3:
			season = 0
			year += 1
			year_started.emit(year)
	day_started.emit(day_index)


## 睡觉/回屋：推进到次日早上 6:00
func sleep_until_morning() -> void:
	var remain := MINUTES_PER_DAY - total_minutes + START_CLOCK
	advance_minutes(remain)


func set_speed(index: int) -> void:
	speed_index = clampi(index, 0, SPEED_VALUES.size() - 1)
	speed_changed.emit(speed_index)
	clock_changed.emit()


func cycle_speed() -> void:
	set_speed(speed_index + 1)


func get_speed_name() -> String:
	return SPEED_NAMES[speed_index]


func get_clock_string() -> String:
	var h := int(total_minutes / 60.0)
	var m := total_minutes % 60
	return "%02d:%02d" % [h, m]


func get_season_name() -> String:
	return SEASON_NAMES[clampi(season, 0, 3)]


func get_date_string() -> String:
	return "第 %d 年 · %s季 · 第 %d 天" % [year, get_season_name(), day]


func get_hour_float() -> float:
	return float(total_minutes) / 60.0


func is_night() -> bool:
	return total_minutes >= 19 * 60 or total_minutes < 6 * 60


func serialize() -> Dictionary:
	return {
		"total_minutes": total_minutes,
		"day_index": day_index,
		"day": day,
		"season": season,
		"year": year,
	}


func deserialize(d: Dictionary) -> void:
	total_minutes = int(d.get("total_minutes", START_CLOCK))
	day_index = int(d.get("day_index", 0))
	day = int(d.get("day", 1))
	season = int(d.get("season", 0))
	year = int(d.get("year", 1))
	clock_changed.emit()
