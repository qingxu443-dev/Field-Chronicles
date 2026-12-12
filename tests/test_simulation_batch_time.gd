extends Node
## A2 回归测试：批量模拟必须复用 TimeManager 的唯一真实时间推进入口。
## 运行：godot --headless --path <project> res://tests/test_simulation_batch_time.tscn

var passed := 0
var failed := 0
var lines: Array = []


func _ready() -> void:
	print("======== 批量模拟时间统一测试（A2）========")
	TimeManager.running = false
	TimeManager.total_minutes = 6 * 60
	TimeManager.world_minutes_total = 6 * 60
	TimeManager._sim_accum = 7
	TimeManager.day_index = 0
	TimeManager.day = 1
	TimeManager.season = 0
	TimeManager.year = 1

	var minute_hits := [0]
	var tick_hits := [0]
	var day_hits := [0]
	var weather_hits := [0]
	var scheduler_hits := [0]
	var on_minute := func(_world_total: int) -> void:
		minute_hits[0] += 1
	var on_tick := func(_minutes: int) -> void:
		tick_hits[0] += 1
	var on_day := func(_day_index: int) -> void:
		day_hits[0] += 1
	var on_weather := func() -> void:
		weather_hits[0] += 1
	var on_scheduler_tick := func() -> void:
		scheduler_hits[0] += 1

	TimeManager.minute_advanced.connect(on_minute)
	TimeManager.simulation_tick.connect(on_tick)
	TimeManager.day_started.connect(on_day)
	WeatherManager.weather_changed.connect(on_weather)
	SimulationScheduler.tick_done.connect(on_scheduler_tick)

	var start_world := TimeManager.get_world_minutes_total()
	var start_total := TimeManager.total_minutes
	var start_day_index := TimeManager.day_index
	var start_weather_hits: int = weather_hits[0]
	SimulationScheduler.simulate_days(1)

	_check("批量模拟推进完整 1440 世界分钟",
		TimeManager.get_world_minutes_total() == start_world + TimeManager.MINUTES_PER_DAY)
	_check("批量模拟逐分钟发出 1440 次事件", minute_hits[0] == TimeManager.MINUTES_PER_DAY, str(minute_hits[0]))
	_check("跨过既有 7 分钟余量仍产生 144 个 10 分钟 tick", tick_hits[0] == 144, str(tick_hits[0]))
	_check("调度器恰好结算 144 次", scheduler_hits[0] == 144, str(scheduler_hits[0]))
	_check("日历时刻推进一天后回到原时刻", TimeManager.total_minutes == start_total)
	_check("日期只推进一天", TimeManager.day_index == start_day_index + 1 and TimeManager.day == 2)
	_check("day_started 只触发一次", day_hits[0] == 1, str(day_hits[0]))
	_check("每日天气只刷新一次", weather_hits[0] - start_weather_hits == 1, str(weather_hits[0] - start_weather_hits))
	_check("最后一次模拟仍为 10 分钟", SimulationScheduler.last_tick_minutes == 10,
		str(SimulationScheduler.last_tick_minutes))

	var world_after := TimeManager.get_world_minutes_total()
	var minutes_after: int = minute_hits[0]
	var ticks_after: int = tick_hits[0]
	var days_after: int = day_hits[0]
	SimulationScheduler.simulate_days(0)
	SimulationScheduler.simulate_days(-2)
	_check("非正天数不推进世界时间", TimeManager.get_world_minutes_total() == world_after)
	_check("非正天数不发出任何时间事件",
		minute_hits[0] == minutes_after and tick_hits[0] == ticks_after and day_hits[0] == days_after)

	TimeManager.minute_advanced.disconnect(on_minute)
	TimeManager.simulation_tick.disconnect(on_tick)
	TimeManager.day_started.disconnect(on_day)
	WeatherManager.weather_changed.disconnect(on_weather)
	SimulationScheduler.tick_done.disconnect(on_scheduler_tick)

	_test_save_and_reset()

	print("-------------------------------------")
	for line in lines:
		print(line)
	print("======== 通过 %d / 失败 %d ========" % [passed, failed])
	get_tree().quit(0 if failed == 0 else 1)


## 读档不能把 10 分钟 tick 的余量清零；新游戏/调试预览也必须走 TimeManager 的公开入口。
func _test_save_and_reset() -> void:
	TimeManager.running = false
	TimeManager.reset_to_new_game()
	TimeManager.advance_minutes(17)
	var tick_hits := [0]
	var on_tick := func(_minutes: int) -> void:
		tick_hits[0] += 1
	TimeManager.simulation_tick.connect(on_tick)

	var saved := TimeManager.serialize()
	TimeManager.deserialize(saved)
	_check("读档保持累计世界分钟", TimeManager.get_world_minutes_total() == 6 * 60 + 17,
		str(TimeManager.get_world_minutes_total()))
	_check("读档恢复 10 分钟 tick 余量", TimeManager._sim_accum == 7, str(TimeManager._sim_accum))
	TimeManager.advance_minutes(3)
	_check("读档后 3 分钟补齐一次 tick", tick_hits[0] == 1, str(tick_hits[0]))
	_check("补齐后世界分钟为 380", TimeManager.get_world_minutes_total() == 380,
		str(TimeManager.get_world_minutes_total()))

	TimeManager.simulation_tick.disconnect(on_tick)
	TimeManager.reset_to_new_game()
	_check("复位回到第 1 天 06:00",
		TimeManager.total_minutes == 6 * 60 and TimeManager.world_minutes_total == 6 * 60
		and TimeManager.day_index == 0 and TimeManager.day == 1
		and TimeManager.season == 0 and TimeManager.year == 1)
	_check("复位清空 tick 余量", TimeManager._sim_accum == 0, str(TimeManager._sim_accum))

	TimeManager.apply_preview(12 * 60, 2)
	_check("预览同步时刻/季节/世界分钟",
		TimeManager.total_minutes == 12 * 60 and TimeManager.season == 2
		and TimeManager.get_world_minutes_total() == 12 * 60)
	_check("预览不留下 tick 余量", TimeManager._sim_accum == 0, str(TimeManager._sim_accum))


func _check(name: String, condition: bool, extra: String = "") -> void:
	if condition:
		passed += 1
		lines.append("  [PASS] %s" % name)
	else:
		failed += 1
		lines.append("  [FAIL] %s %s" % [name, extra])
