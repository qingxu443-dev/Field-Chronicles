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


## 供无头测试与“睡觉”使用：直接推进若干整天（每 10 分钟一次 tick）
func simulate_days(days: int) -> void:
	var ticks := int(days * 1440 / 10)
	for i in ticks:
		TimeManager.total_minutes += 10
		simulate(10)
		if TimeManager.total_minutes >= 1440:
			TimeManager.total_minutes -= 1440
			TimeManager.day_index += 1
			TimeManager.day += 1
			if TimeManager.day > TimeManager.DAYS_PER_SEASON:
				TimeManager.day = 1
				TimeManager.season = (TimeManager.season + 1) % 4
			WeatherManager.roll_for_today()
