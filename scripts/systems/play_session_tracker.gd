extends Node
## 真实游玩时长统计（PlaySessionTracker，FarmSave 级）。
##
## 规则来源：《个人档案与农场经营记录界面规格》§5。
##   - 游戏天数与真实时长必须分开：天数只认 TimeManager.day_index，时长按本计时器累计。
##   - 只统计真的在玩的时间：暂停菜单、标题/加载、Android 切后台都不计。
##   - 按会话增量累计 + 定期检查点写盘；老档没这个字段就显示"暂无记录"，不猜。
##   - 存档时由 SaveManager 读取 serialize()，不需要计时器自己频繁写盘。

signal checkpoint

const VERSION := 1
const CHECKPOINT_SECONDS := 90.0

var total_seconds: float = 0.0
var today_seconds: float = 0.0
var today_day: int = -1
var session_seconds: float = 0.0
var has_record: bool = false

var _acc: float = 0.0
var _active: bool = true
var _app_focused: bool = true

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not TimeManager.day_started.is_connected(_on_day_started):
		TimeManager.day_started.connect(_on_day_started)
	if not GameManager.paused_changed.is_connected(_on_paused_changed):
		GameManager.paused_changed.connect(_on_paused_changed)

func reset_new_game() -> void:
	total_seconds = 0.0
	today_seconds = 0.0
	session_seconds = 0.0
	today_day = int(TimeManager.day_index)
	has_record = true
	_acc = 0.0

func _on_day_started(_d: int) -> void:
	_roll_day()

func _roll_day() -> void:
	var d := int(TimeManager.day_index)
	if d == today_day:
		return
	today_day = d
	today_seconds = 0.0

func _on_paused_changed(is_paused: bool) -> void:
	_active = not is_paused

## 真正"在玩"的判定：有玩家实例、游戏没暂停、应用在前台、不是标题/加载。
func set_playing(v: bool) -> void:
	_active = v

func is_counting() -> bool:
	return _active and _app_focused and not GameManager.paused and GameManager.player != null

func _process(delta: float) -> void:
	if not is_counting():
		return
	_roll_day()
	var step := minf(delta, 1.0)
	total_seconds += step
	today_seconds += step
	session_seconds += step
	has_record = true
	_acc += step
	if _acc >= CHECKPOINT_SECONDS:
		_acc = 0.0
		checkpoint.emit()

func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			_app_focused = false
		NOTIFICATION_APPLICATION_RESUMED, NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_WM_WINDOW_FOCUS_IN:
			_app_focused = true

# ---------------------------------------------------------------- 展示

static func format_duration(sec: float) -> String:
	var s := int(maxf(0.0, sec))
	if s < 60:
		return "%d 秒" % s
	var m := s / 60
	if m < 60:
		return "%d 分 %d 秒" % [m, s % 60]
	var h := m / 60
	if h < 24:
		return "%d 小时 %d 分" % [h, m % 60]
	return "%d 天 %d 小时" % [h / 24, h % 24]

func total_text() -> String:
	return format_duration(total_seconds) if has_record else "暂无记录"

func today_text() -> String:
	return format_duration(today_seconds) if has_record else "暂无记录"

func session_text() -> String:
	return format_duration(session_seconds)

# ---------------------------------------------------------------- 存档

func serialize() -> Dictionary:
	return {
		"version": VERSION,
		"total_seconds": total_seconds,
		"today_seconds": today_seconds,
		"today_day": today_day,
		"has_record": has_record
	}

func deserialize(d: Dictionary) -> void:
	if d.is_empty():
		total_seconds = 0.0
		today_seconds = 0.0
		today_day = int(TimeManager.day_index)
		has_record = false
		session_seconds = 0.0
		return
	total_seconds = float(d.get("total_seconds", 0.0))
	today_seconds = float(d.get("today_seconds", 0.0))
	today_day = int(d.get("today_day", int(TimeManager.day_index)))
	has_record = bool(d.get("has_record", total_seconds > 0.0))
	session_seconds = 0.0