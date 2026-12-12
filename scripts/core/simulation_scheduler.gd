extends Node
## SimulationScheduler —— 集中式模拟调度
## 时间推进每 10 游戏分钟触发一次：先算土壤湿度，再统一算所有作物生长
## 每株作物没有独立的 _process，避免规模扩大后卡顿

signal tick_done

var last_tick_minutes: int = 0


func _ready() -> void:
	TimeManager.simulation_tick.connect(_on_tick)


func _on_tick(minutes: int) -> void:
	simulate(minutes)


func simulate(minutes: int) -> void:
	last_tick_minutes = minutes
	var temp := WeatherManager.get_temperature()
	var raining := WeatherManager.is_raining()
	SoilManager.simulate(float(minutes), temp, raining)
	CropManager.grow_pass(float(minutes), temp)
	tick_done.emit()


## 批量模拟兼容入口：必须经过唯一真实时间推进入口，保持分钟/日历/每日事件语义一致。
## 这也会触发正常的 minute_advanced、simulation_tick 与 day_started 订阅者。
func simulate_days(days: int) -> void:
	if days <= 0:
		return
	TimeManager.advance_minutes(days * TimeManager.MINUTES_PER_DAY)
