extends Node
## TimeManager —— 游戏历法、时间推进与季节循环
## 1 现实秒 ≈ 2.2 游戏分钟（1x），一天 24 小时，一季 14 天，四季循环
## 退出游戏后时间不推进（只有 running 为真时才走时）

signal clock_changed              # 仅表示「UI 需要刷新时钟」，不代表时间推进
signal minute_advanced(total_minutes_total: int)  # 真实推进了 1 个游戏分钟（累计值随附）
signal simulation_tick(minutes: int)
signal day_started(day_index: int)
## 同步日结算监听器全部完成后发出；日报在此冻结昨日快照。
signal day_settled(day_index: int)
signal season_started(season: int)
signal year_started(year: int)
signal speed_changed(index: int)

const MINUTES_PER_DAY := 1440
const DAYS_PER_SEASON := 14
const SEASON_NAMES := ["春", "夏", "秋", "冬"]
const START_CLOCK := 360  # 06:00
const SIM_STEP := 10      # 每 10 游戏分钟做一次农业模拟
const SECONDS_PER_MINUTE := 0.45
## 2026-12-13 决策：速度只保留 暂停 / 1x / 2x，4x 删除
const SPEED_VALUES := [0.0, 1.0, 2.0]
const SPEED_NAMES := ["暂停", "1x", "2x"]

var total_minutes: int = START_CLOCK
## 累计世界分钟：只由 advance_minutes/sleep 真实推进，切换倍速、刷新 HUD、读档都不会改它。
## 读档时按存档值恢复（允许回退到较早的存档），但不会因此触发 minute_advanced。
var world_minutes_total: int = START_CLOCK
var day_index: int = 0        # 累计天数（从 0 开始，存档保留）
var day: int = 1              # 季节内第几天 1..14
var season: int = 0           # 0 春 1 夏 2 秋 3 冬
var year: int = 1
var speed_index: int = 1
var running: bool = false

## 单帧最多推进的游戏分钟数：卡顿时不让时间一次跳过好几天，
## 超出的部分留在 _accum 里由后续帧消化，不能丢（旧实现把整块 steps 都减掉，超出 480 的部分凭空消失）
const MAX_MINUTES_PER_FRAME := 480

var _accum: float = 0.0
var _sim_accum: int = 0
## 平台挂起（Android 切后台/锁屏）：挂起期间不累计，恢复时不补算后台时长
var suspended := false


func _process(delta: float) -> void:
	if not running or suspended:
		return
	# 暂停菜单、背包/仓库/图鉴等阻塞式 UI 打开期间，世界时间必须冻结。
	# 面板本身已经 set_paused(true)，这里只负责"时间不走"，关掉后按原倍速继续。
	if GameManager != null and (GameManager.paused or GameManager.is_ui_blocking()):
		_accum = 0.0
		return
	var sp: float = SPEED_VALUES[speed_index]
	if sp <= 0.0:
		return
	_accum += delta * sp / SECONDS_PER_MINUTE
	var steps := int(_accum)
	if steps <= 0:
		return
	var advance := mini(steps, MAX_MINUTES_PER_FRAME)
	_accum -= float(advance)
	advance_minutes(advance)


## 切后台/恢复前台：清掉累积的零头，后台时长一律不补算
func set_suspended(value: bool) -> void:
	suspended = value
	_accum = 0.0


## 推进指定游戏分钟（无头测试也直接调用它）
## 这是**唯一**的真实时间推进入口：每推进 1 分钟发一次 minute_advanced，并让 world_minutes_total 单调 +1。
func advance_minutes(count: int) -> void:
	if count <= 0:
		return
	for _i in count:
		total_minutes += 1
		world_minutes_total += 1
		_sim_accum += 1
		minute_advanced.emit(world_minutes_total)
		if _sim_accum >= SIM_STEP:
			var step := _sim_accum
			_sim_accum = 0
			simulation_tick.emit(step)
		if total_minutes >= MINUTES_PER_DAY:
			total_minutes -= MINUTES_PER_DAY
			_roll_to_next_day()
	# clock_changed 只表示 HUD 需要刷新；一次批量推进只刷新最终状态，
	# 避免睡觉/调试快进时用上万次 UI 重绘拖慢主线程。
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
	# 所有 day_started 同步监听器（市场、合同、家庭、生产等）返回后再发出统一结算屏障。
	day_settled.emit(day_index)


## 睡觉/回屋：推进到次日早上 6:00
func sleep_until_morning() -> void:
	# 旧公式 (1440 - now) + 360 在 0:00–6:00 之间睡觉会多跳一整天：
	# 凌晨 5 点睡下去本该睡到当天 6 点，旧算法却推到"次日 6 点"。
	# 规则：早于 6 点 → 睡到同一个早上；其余时刻 → 睡到次日 6 点。
	var remain := START_CLOCK - total_minutes if total_minutes < START_CLOCK else (MINUTES_PER_DAY - total_minutes) + START_CLOCK
	advance_minutes(remain)


## 新游戏/测试复位：唯一允许把日历直接写回初始值的公开入口。
## 只重置状态，不触发 minute_advanced；调用方负责刷新界面与天气。
func reset_to_new_game() -> void:
	total_minutes = START_CLOCK
	world_minutes_total = START_CLOCK
	day_index = 0
	day = 1
	season = 0
	year = 1
	_accum = 0.0
	_sim_accum = 0
	clock_changed.emit()


## 截图/调试取景：只改显示用的时刻或季节，不触发时间事件。
## 会同步 world_minutes_total，避免调试后“经过时间”与日历脱节。
func apply_preview(minute_of_day: int = -1, season_index: int = -1) -> void:
	if minute_of_day >= 0:
		total_minutes = clampi(minute_of_day, 0, MINUTES_PER_DAY - 1)
	if season_index >= 0:
		season = clampi(season_index, 0, 3)
	world_minutes_total = _derive_world_minutes()
	_accum = 0.0
	_sim_accum = world_minutes_total % SIM_STEP
	clock_changed.emit()


func set_speed(index: int) -> void:
	speed_index = clampi(index, 0, SPEED_VALUES.size() - 1)
	speed_changed.emit(speed_index)
	clock_changed.emit()


func cycle_speed() -> void:
	# 循环：暂停 → 1x → 2x → 暂停（4x 已按 2026-12-13 决策移除）
	set_speed((speed_index + 1) % SPEED_VALUES.size())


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


## 只刷新 UI 时钟，不推进时间（切倍速、读档、手动刷新 HUD 用这个）
func refresh_clock() -> void:
	clock_changed.emit()


## 统一累计世界分钟 API：所有「经过了多少时间」的计算都用它
func get_world_minutes_total() -> int:
	return world_minutes_total


## 由日历推导累计分钟（老存档没有 world_minutes_total 时用）
func _derive_world_minutes() -> int:
	return day_index * MINUTES_PER_DAY + total_minutes


func serialize() -> Dictionary:
	return {
		"total_minutes": total_minutes,
		"world_minutes_total": world_minutes_total,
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
	# 老存档没有累计字段时按日历推导，保证「经过的时间」不吃亏也不凭空增加
	world_minutes_total = int(d.get("world_minutes_total", -1))
	if world_minutes_total < 0:
		world_minutes_total = _derive_world_minutes()
	# 读档恢复 10 分钟步进的余量，保证“存档前 7 分钟、读档后 3 分钟”仍会触发一次 tick；
	# 不把 _sim_accum 写进存档，避免旧档缺字段时被迫升版本。
	_accum = 0.0
	_sim_accum = world_minutes_total % SIM_STEP
	# 读档只刷新显示，不发 minute_advanced，避免制作/保鲜时间被读档扣掉
	clock_changed.emit()
