extends Node
## SimulationScheduler —— 集中式模拟调度
## 时间推进每 10 游戏分钟触发一次：先结算设施批处理，再算土壤湿度，最后统一算所有作物生长。
## 每台设施/作物没有独立的 _process，也不各自订阅分钟事件，避免规模扩大后卡顿。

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
	# P4：设施先结算，后续水网可以在同一 tick 内先灌溉、再让作物读取新湿度。
	# 这里只调用唯一的设施批处理入口；没有任何设施独立 _process/Timer。
	if is_instance_valid(FacilitySimulationService) \
			and FacilitySimulationService.has_method("simulate_tick"):
		FacilitySimulationService.simulate_tick(minutes, TimeManager.get_world_minutes_total())
	SoilManager.simulate(float(minutes), temp, raining)
	CropManager.grow_pass(float(minutes), temp)
	tick_done.emit()


## 批量模拟兼容入口：必须经过唯一真实时间推进入口，保持分钟/日历/每日事件语义一致。
## 这也会触发正常的 minute_advanced、simulation_tick 与 day_started 订阅者。
func simulate_days(days: int) -> void:
	if days <= 0:
		return
	TimeManager.advance_minutes(days * TimeManager.MINUTES_PER_DAY)
