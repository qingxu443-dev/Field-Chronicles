extends Node2D
## WeatherVisual —— 天气表现层（W1–W4）
##
## 边界（与《Weather Visual System 1.0》一致）：
##   * 只读 WeatherManager / TimeManager / SettingsManager，不写天气、不写土壤、不写存档；
##   * 雨雪粒子数量只是观感，不参与任何补湿或生长计算；
##   * 全部参数来自 data/weather_visual.json，属于待平衡参数；
##   * 只画在世界层（挂 FarmWorld 下），UI 是 CanvasLayer，天然盖在天气之上。
##
## 降水档位：现有天气模型只有 晴/多云/小雨/雷雨 四种，没有"中雨"独立状态，
## 所以这里做最小兼容映射：RAIN → tier 2（中雨观感），STORM → tier 3（暴雨）。
## 将来 WeatherManager 若增加强度字段，只需要改 tier_for() 一处。

signal flash_fired

const CONFIG_PATH := "res://data/weather_visual.json"
const QUALITY_LOW := 0
const QUALITY_MID := 1
const QUALITY_HIGH := 2
## 现有模型没有独立强度档，RAIN 统一按"中雨"表现（改这里即可接入真实强度）
const RAIN_TIER := 2
const STORM_TIER := 3

var cfg: Dictionary = {}
var quality: int = QUALITY_MID
var tier: int = 0
var snowing: bool = false
## 暂停冻结（规格 7 节）。--shot 截图机位是开发工具，画面本来就是静止的，
## 冻结会让整层粒子停在发射线上，所以截图模式下不冻结。
var freeze_on_pause: bool = true
## 仅截图机位使用：闪电保持在峰值，方便静态验收
var debug_flash_hold: bool = false

var rain_near: CPUParticles2D
var rain_far: CPUParticles2D
var splash: CPUParticles2D
var snow_near: CPUParticles2D
var snow_far: CPUParticles2D
var fog_far: Sprite2D
var fog_near: Sprite2D
var veil: Sprite2D
var flash_sprite: Sprite2D
var bolt: Line2D

var _density: float = 0.0      # 平滑后的降水密度 0..1
var _wind: float = 0.0
var _fog: float = 0.0
var _veil: float = 0.0
var _flash_alpha: float = 0.0
var _flash_t: float = -1.0
var _next_flash: float = 0.0
var _time: float = 0.0
var _rng := RandomNumberGenerator.new()
var _tex_rain: Texture2D
var _tex_snow: Texture2D
var _tex_splash: Texture2D
var _tex_fog: Texture2D
var _tex_white: Texture2D


# ---------------------------------------------------------------- 纯函数（可单测）
static func load_config(path: String = CONFIG_PATH) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("无法读取 %s" % path)
		return {}
	var data: Variant = JSON.parse_string(f.get_as_text())
	return data if typeof(data) == TYPE_DICTIONARY else {}


## 天气 → 降水档位：0 无降水 / 1 小 / 2 中 / 3 暴
static func tier_for(weather: int) -> int:
	match int(weather):
		WeatherManager.Kind.RAIN:
			return RAIN_TIER
		WeatherManager.Kind.STORM:
			return STORM_TIER
		_:
			return 0


## 低温时同一场雨按雪表现：纯视觉分类，土壤仍按 rain 结算
static func is_snow(weather: int, temp_c: float, conf: Dictionary) -> bool:
	if int(weather) < WeatherManager.Kind.RAIN:
		return false
	return temp_c <= float(conf.get("snow_below_c", 1.0))


static func _quality_of(conf: Dictionary, q: int) -> Dictionary:
	var table: Dictionary = conf.get("quality", {})
	return table.get(str(clampi(q, QUALITY_LOW, QUALITY_HIGH)), {})


static func _tier_scale(arr: Array, tier_i: int) -> float:
	if arr.is_empty():
		return 0.0
	return float(arr[clampi(tier_i, 0, arr.size() - 1)])


## 雨线数量（近景 + 远景），含质量倍率与硬上限
static func rain_amount(conf: Dictionary, tier_i: int, q: int) -> int:
	if tier_i <= 0:
		return 0
	var r: Dictionary = conf.get("rain", {})
	var base := float(r.get("base_amount", 320)) * _tier_scale(r.get("tier_scale", []), tier_i)
	var mult := float(_quality_of(conf, q).get("rain_mult", 1.0))
	return clampi(int(round(base * mult)), 0, max_particles(conf, q))


static func splash_rate(conf: Dictionary, tier_i: int, q: int) -> float:
	if tier_i <= 0:
		return 0.0
	var s: Dictionary = conf.get("splash", {})
	var base := float(s.get("base_rate", 120.0)) * _tier_scale(s.get("tier_scale", []), tier_i)
	return maxf(base * float(_quality_of(conf, q).get("splash_mult", 1.0)), 0.0)


static func snow_amount(conf: Dictionary, tier_i: int, q: int) -> int:
	if tier_i <= 0:
		return 0
	var s: Dictionary = conf.get("snow", {})
	var base := float(s.get("base_amount", 170)) * _tier_scale(s.get("tier_scale", []), tier_i)
	var mult := float(_quality_of(conf, q).get("snow_mult", 1.0))
	return clampi(int(round(base * mult)), 0, max_particles(conf, q))


static func max_particles(conf: Dictionary, q: int) -> int:
	return int(_quality_of(conf, q).get("max_particles", 620))


static func fog_alpha(conf: Dictionary, weather: int, q: int) -> float:
	var levels: Array = (conf.get("fog", {}) as Dictionary).get("levels", [])
	if levels.is_empty():
		return 0.0
	var a := float(levels[clampi(int(weather), 0, levels.size() - 1)])
	return clampf(a * float(_quality_of(conf, q).get("fog_mult", 1.0)), 0.0, 0.6)


static func veil_alpha(conf: Dictionary, weather: int, q: int) -> float:
	var levels: Array = (conf.get("veil", {}) as Dictionary).get("levels", [])
	if levels.is_empty():
		return 0.0
	var a := float(levels[clampi(int(weather), 0, levels.size() - 1)])
	return clampf(a * float(_quality_of(conf, q).get("veil_mult", 1.0)), 0.0, 0.4)


static func wind_strength(conf: Dictionary, weather: int) -> float:
	var levels: Array = (conf.get("wind", {}) as Dictionary).get("levels", [])
	if levels.is_empty():
		return 0.0
	return clampf(float(levels[clampi(int(weather), 0, levels.size() - 1)]), 0.0, 1.0)


# ---------------------------------------------------------------- 生命周期
func _ready() -> void:
	cfg = load_config()
	if cfg.is_empty():
		cfg = _default_config()
	_rng.randomize()
	if OS.get_cmdline_user_args().has("--shot") or OS.get_cmdline_args().has("--shot"):
		freeze_on_pause = false
	quality = clampi(int(SettingsManager.get_value("visual.weather_quality")), QUALITY_LOW, QUALITY_HIGH)
	_build_textures()
	_build_layers()
	WeatherManager.weather_changed.connect(_on_weather_changed)
	SettingsManager.setting_changed.connect(_on_setting_changed)
	apply_now(true)


func _default_config() -> Dictionary:
	## 配置文件缺失时的兜底：保持可运行、参数保守
	return {
		"snow_below_c": 1.0,
		"quality": {
			"0": {"rain_mult": 0.45, "snow_mult": 0.45, "splash_mult": 0.4, "fog_mult": 0.5, "veil_mult": 0.5, "max_particles": 260},
			"1": {"rain_mult": 1.0, "snow_mult": 1.0, "splash_mult": 1.0, "fog_mult": 1.0, "veil_mult": 1.0, "max_particles": 620},
			"2": {"rain_mult": 1.35, "snow_mult": 1.3, "splash_mult": 1.3, "fog_mult": 1.15, "veil_mult": 1.2, "max_particles": 900},
		},
		"rain": {"base_amount": 320, "tier_scale": [0.0, 0.45, 0.75, 1.0], "speed": [480, 860], "angle_deg": 14, "spread": 6, "lifetime": 1.1},
		"splash": {"base_rate": 120, "tier_scale": [0.0, 0.4, 0.75, 1.0], "lifetime": 0.42, "velocity": [12, 42]},
		"snow": {"base_amount": 170, "tier_scale": [0.0, 0.5, 0.85, 1.15], "speed": [45, 120], "angle_deg": 8, "drift": 18.0, "lifetime": 5.5},
		"fog": {"levels": [0.0, 0.16, 0.22, 0.30], "drift_speed": 7.0, "far_alpha": 0.55},
		"veil": {"levels": [0.0, 0.05, 0.09, 0.14], "color": [0.62, 0.70, 0.82]},
		"wind": {"levels": [0.05, 0.15, 0.45, 0.85], "sway_px": 1.0, "dir": 1.0},
		"lightning": {"interval_min": 4.0, "interval_max": 11.0, "peak": 0.5, "hold": 0.09, "afterglow": 0.26,
			"thunder_sfx": "sfx.weather.thunder", "thunder_delay": 0.35},
	}


func _build_textures() -> void:
	# 雨线：2×14 的细竖线，上淡下实（拉长一点，远看才像"雨"而不是噪点）
	var r := Image.create(2, 14, false, Image.FORMAT_RGBA8)
	r.fill(Color(0, 0, 0, 0))
	for y in 14:
		var a := 0.12 + 0.62 * (float(y) / 13.0)
		r.set_pixel(0, y, Color(0.88, 0.94, 1.0, a))
		r.set_pixel(1, y, Color(0.76, 0.85, 0.98, a * 0.7))
	_tex_rain = ImageTexture.create_from_image(r)

	# 雪花：5×5 十字（像素风，不做圆形模糊）
	var s := Image.create(5, 5, false, Image.FORMAT_RGBA8)
	s.fill(Color(0, 0, 0, 0))
	var w := Color(0.97, 0.98, 1.0, 0.95)
	for i in 5:
		s.set_pixel(i, 2, w)
		s.set_pixel(2, i, w)
	s.set_pixel(1, 1, Color(0.9, 0.94, 1.0, 0.6))
	s.set_pixel(3, 3, Color(0.9, 0.94, 1.0, 0.6))
	_tex_snow = ImageTexture.create_from_image(s)

	# 水花：9×5 的小弧
	var sp := Image.create(9, 5, false, Image.FORMAT_RGBA8)
	sp.fill(Color(0, 0, 0, 0))
	var cw := Color(0.86, 0.93, 1.0, 0.8)
	for i in 9:
		var dx := float(i) - 4.0
		var yy := 4 - int(round(2.0 * (1.0 - (dx * dx) / 16.0)))
		if yy >= 0 and yy < 5:
			sp.set_pixel(i, yy, cw)
	sp.set_pixel(1, 1, Color(0.9, 0.95, 1.0, 0.55))
	sp.set_pixel(7, 1, Color(0.9, 0.95, 1.0, 0.55))
	_tex_splash = ImageTexture.create_from_image(sp)

	# 雾：8×8 随机灰度双线性放大到 64×64，只要低频形状，不要高频噪点
	var small := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	var gen := RandomNumberGenerator.new()
	gen.seed = 20261213
	for y in 8:
		for x in 8:
			var v := gen.randf()
			small.set_pixel(x, y, Color(1, 1, 1, v))
	var big := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	big.fill(Color(1, 1, 1, 0))
	for y in 64:
		for x in 64:
			var fx := float(x) / 64.0 * 8.0
			var fy := float(y) / 64.0 * 8.0
			var x0 := clampi(int(fx), 0, 7)
			var y0 := clampi(int(fy), 0, 7)
			var x1 := mini(x0 + 1, 7)
			var y1 := mini(y0 + 1, 7)
			var tx := fx - float(x0)
			var ty := fy - float(y0)
			var a00: float = small.get_pixel(x0, y0).a
			var a10: float = small.get_pixel(x1, y0).a
			var a01: float = small.get_pixel(x0, y1).a
			var a11: float = small.get_pixel(x1, y1).a
			var a := lerpf(lerpf(a00, a10, tx), lerpf(a01, a11, tx), ty)
			a = clampf((a - 0.2) / 0.45, 0.0, 1.0)
			# 边缘渐隐，避免出现方块边界
			var edge := minf(minf(float(x), float(63 - x)), minf(float(y), float(63 - y))) / 10.0
			big.set_pixel(x, y, Color(1, 1, 1, clampf(a, 0.0, 1.0) * clampf(edge, 0.0, 1.0)))
	_tex_fog = ImageTexture.create_from_image(big)

	var one := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	one.set_pixel(0, 0, Color(1, 1, 1, 1))
	_tex_white = ImageTexture.create_from_image(one)


func _make_particles(tex: Texture2D, amount: int, z: int) -> CPUParticles2D:
	var p := CPUParticles2D.new()
	p.texture = tex
	p.amount = maxi(amount, 1)
	p.emitting = false
	p.local_coords = false       # 粒子留在世界里，不跟着摄像机飘
	p.fixed_fps = 0
	p.z_index = z
	add_child(p)
	return p


func _make_fog(z: int, alpha_scale: float) -> Sprite2D:
	var s := Sprite2D.new()
	s.texture = _tex_fog
	s.centered = true
	s.modulate = Color(1, 1, 1, 0.0)
	s.z_index = z
	set_meta("alpha_scale", alpha_scale)
	add_child(s)
	return s


func _build_layers() -> void:
	var wind_conf: Dictionary = cfg.get("wind", {})
	var rain: Dictionary = cfg.get("rain", {})
	var snow: Dictionary = cfg.get("snow", {})
	var light: Dictionary = cfg.get("lightning", {})

	var veil_col: Array = (cfg.get("veil", {}) as Dictionary).get("color", [0.62, 0.70, 0.82])
	veil = Sprite2D.new()
	veil.texture = _tex_white
	veil.centered = true
	veil.z_index = 20
	veil.modulate = Color(float(veil_col[0]), float(veil_col[1]), float(veil_col[2]), 0.0)
	add_child(veil)

	fog_far = _make_fog(30, 0.55)
	fog_near = _make_fog(31, 1.0)

	rain_far = _make_particles(_tex_rain, 1, 40)
	rain_near = _make_particles(_tex_rain, 1, 50)
	for p: CPUParticles2D in [rain_far, rain_near]:
		p.lifetime = float(rain.get("lifetime", 1.1))
		p.preprocess = p.lifetime
		p.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
		p.spread = float(rain.get("spread", 6.0))
		p.gravity = Vector2.ZERO
		p.angle_min = -float(rain.get("angle_deg", 14.0))
		p.angle_max = -float(rain.get("angle_deg", 14.0))
		p.scale_amount_min = 1.0
		p.scale_amount_max = 1.0

	splash = _make_particles(_tex_splash, 1, 41)
	var sp: Dictionary = cfg.get("splash", {})
	splash.lifetime = float(sp.get("lifetime", 0.42))
	splash.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	splash.direction = Vector2(0, -1)
	splash.spread = 55.0
	splash.gravity = Vector2(0, 120)
	splash.initial_velocity_min = float((sp.get("velocity", [12, 42]) as Array)[0])
	splash.initial_velocity_max = float((sp.get("velocity", [12, 42]) as Array)[1])
	splash.scale_amount_min = 0.7
	splash.scale_amount_max = 1.15
	splash.lifetime_randomness = 0.35

	snow_far = _make_particles(_tex_snow, 1, 40)
	snow_near = _make_particles(_tex_snow, 1, 50)
	for p: CPUParticles2D in [snow_far, snow_near]:
		p.lifetime = float(snow.get("lifetime", 5.5))
		p.preprocess = p.lifetime
		p.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
		p.gravity = Vector2(0, 6)
		p.angle_min = 0.0
		p.angle_max = 360.0
		p.lifetime_randomness = 0.4

	flash_sprite = Sprite2D.new()
	flash_sprite.texture = _tex_white
	flash_sprite.centered = true
	flash_sprite.z_index = 90
	flash_sprite.modulate = Color(1, 1, 1, 0.0)
	flash_sprite.visible = false
	add_child(flash_sprite)

	# 闪电主干：折线，而不是整屏白。静态截图里也能一眼看出"打闪"
	bolt = Line2D.new()
	bolt.width = 5.0
	bolt.default_color = Color(1, 1, 1, 0.0)
	bolt.joint_mode = Line2D.LINE_JOINT_SHARP
	bolt.begin_cap_mode = Line2D.LINE_CAP_ROUND
	bolt.end_cap_mode = Line2D.LINE_CAP_ROUND
	bolt.z_index = 91
	bolt.visible = false
	add_child(bolt)

	_wind = float(wind_conf.get("dir", 1.0))
	_next_flash = _rng.randf_range(float(light.get("interval_min", 4.0)), float(light.get("interval_max", 11.0)))
	# 截图机位：--lightning 让第一道闪电尽快出现并保持亮度，便于在静态截图里验收
	if OS.get_cmdline_user_args().has("--lightning") or OS.get_cmdline_args().has("--lightning"):
		_next_flash = 0.3
		debug_flash_hold = true


# ---------------------------------------------------------------- 状态
func apply_now(immediate: bool = false) -> void:
	var w := int(WeatherManager.weather)
	tier = tier_for(w)
	snowing = is_snow(w, WeatherManager.get_temperature(), cfg)
	var target := 1.0 if tier > 0 else 0.0
	if immediate:
		_density = target
	else:
		_density = target
	_wind = wind_strength(cfg, w)
	_fog = fog_alpha(cfg, w, quality)
	_veil = veil_alpha(cfg, w, quality)
	_push_amounts()


func _push_amounts() -> void:
	# 粒子数是按 1280×720 标定的。手机 2800×1260 视野面积差 3.8 倍，
	# 数量不变就等于把同一场雨摊薄到 1/4，看起来"根本没有下雨"。
	var view := _view_size()
	var area_scale := clampf(sqrt((view.x * view.y) / (1280.0 * 720.0)), 1.0, 2.6)
	var rain_total := int(round(float(rain_amount(cfg, tier, quality)) * _density * area_scale)) if not snowing else 0
	var snow_total := int(round(float(snow_amount(cfg, tier, quality)) * _density * area_scale)) if snowing else 0
	var cap := max_particles(cfg, quality)
	if rain_total + snow_total > cap:
		var over := rain_total + snow_total - cap
		if rain_total >= snow_total:
			rain_total = maxi(rain_total - over, 0)
		else:
			snow_total = maxi(snow_total - over, 0)
	_set_rain(rain_total)
	_set_snow(snow_total)
	if splash != null:
		splash.amount = maxi(int(round(splash_rate(cfg, tier, quality) * _density * area_scale)), 1)
		var splash_on := rain_total > 0 and not snowing and not _is_paused()
		splash.emitting = splash_on
		splash.visible = rain_total > 0 and not snowing
	_fog = clampf(_fog, 0.0, 1.0)
	if veil != null:
		veil.modulate.a = _veil if tier > 0 else 0.0


func _set_rain(total: int) -> void:
	for p: CPUParticles2D in [rain_near, rain_far]:
		if p == null:
			continue
		var emit_on := total > 0
		p.amount = maxi(total, 1)
		p.emitting = emit_on and not _is_paused()
		p.visible = emit_on
		# 打开时预铺满整屏，否则玩家会先看到"从天上排队掉下来"
		if emit_on and p.emitting:
			p.restart(true)


func _set_snow(total: int) -> void:
	for p: CPUParticles2D in [snow_near, snow_far]:
		if p == null:
			continue
		var emit_on := total > 0
		p.amount = maxi(total, 1)
		p.emitting = emit_on and not _is_paused()
		p.visible = emit_on
		if emit_on and p.emitting:
			p.restart(true)


func _is_paused() -> bool:
	if not freeze_on_pause:
		return false
	return (not TimeManager.running) or int(TimeManager.speed_index) == 0


func quality_setting() -> int:
	return clampi(int(SettingsManager.get_value("visual.weather_quality")), QUALITY_LOW, QUALITY_HIGH)


func flash_enabled() -> bool:
	return bool(SettingsManager.get_value("accessibility.weather_flash"))


## 供 FarmWorld 取用：0..1 的风力
func wind_strength_now() -> float:
	return _wind if tier > 0 || int(WeatherManager.weather) == WeatherManager.Kind.CLOUDY else 0.0


func fog_alpha_now() -> float:
	return _fog


func flash_alpha() -> float:
	return _flash_alpha


# ---------------------------------------------------------------- 每帧
func _process(delta: float) -> void:
	_time += delta
	if _is_paused():
		for p: CPUParticles2D in [rain_near, rain_far, snow_near, snow_far, splash]:
			if p != null:
				p.speed_scale = 0.0
		return
	for p: CPUParticles2D in [rain_near, rain_far, snow_near, snow_far, splash]:
		if p != null:
			p.speed_scale = 1.0

	var view := _view_size()
	var center := _camera_center(view)
	_layout(view, center)
	_update_lightning(delta)
	_update_flash(delta)


func _view_size() -> Vector2:
	## 注意：get_visible_rect() 给的是**像素**（手机上 2800×1260），而粒子铺的是世界坐标。
	## canvas_items 拉伸下画布被整体放大 2.2 倍，直接把像素当世界单位会把雨铺到屏幕外去，
	## 于是"小雨"在手机上一根雨丝都看不见。这里按画布变换换回世界单位。
	var vp := get_viewport()
	if vp == null:
		return Vector2(1280, 720)
	var rect := vp.get_visible_rect().size
	var cs := vp.get_canvas_transform().get_scale()   # 拉伸 + 相机 zoom 都在里面
	return Vector2(rect.x / maxf(cs.x, 0.001), rect.y / maxf(cs.y, 0.001))


func _camera_center(view: Vector2) -> Vector2:
	var cam := get_viewport().get_camera_2d()
	if cam != null:
		return cam.get_screen_center_position()
	if get_parent() is Node2D and GameManager.player != null:
		return (get_parent() as Node2D).to_local(GameManager.player.global_position)
	return global_position


func _layout(view: Vector2, center: Vector2) -> void:
	var rain_conf: Dictionary = cfg.get("rain", {})
	var snow_conf: Dictionary = cfg.get("snow", {})
	var wind_x := _wind * float((cfg.get("wind", {}) as Dictionary).get("dir", 1.0))

	if rain_near != null:
		rain_near.position = center + Vector2(0, -view.y * 0.55)
		rain_near.emission_rect_extents = Vector2(view.x * 0.62, 8)
		rain_near.direction = Vector2(0.10 + wind_x * 0.35, 1.0).normalized()
		var spd: Array = rain_conf.get("speed", [480, 860])
		rain_near.initial_velocity_min = float(spd[0]) * 1.15
		rain_near.initial_velocity_max = float(spd[1]) * 1.15
		rain_near.scale_amount_min = 1.1
		rain_near.scale_amount_max = 1.1
	if rain_far != null:
		rain_far.position = center + Vector2(0, -view.y * 0.55)
		rain_far.emission_rect_extents = Vector2(view.x * 0.7, 8)
		rain_far.direction = Vector2(0.08 + wind_x * 0.3, 1.0).normalized()
		var spd2: Array = rain_conf.get("speed", [480, 860])
		rain_far.initial_velocity_min = float(spd2[0]) * 0.8
		rain_far.initial_velocity_max = float(spd2[1]) * 0.8
		rain_far.scale_amount_min = 0.75
		rain_far.scale_amount_max = 0.75
		rain_far.modulate = Color(1, 1, 1, 0.55)
	if snow_near != null:
		snow_near.position = center + Vector2(0, -view.y * 0.55)
		snow_near.emission_rect_extents = Vector2(view.x * 0.6, 10)
		snow_near.direction = Vector2(wind_x * 0.5, 1.0).normalized()
		var sspd: Array = snow_conf.get("speed", [45, 120])
		snow_near.initial_velocity_min = float(sspd[1]) * 0.9
		snow_near.initial_velocity_max = float(sspd[1]) * 1.2
		snow_near.scale_amount_min = 1.4
		snow_near.scale_amount_max = 1.9
	if snow_far != null:
		snow_far.position = center + Vector2(0, -view.y * 0.55)
		snow_far.emission_rect_extents = Vector2(view.x * 0.68, 10)
		snow_far.direction = Vector2(wind_x * 0.4, 1.0).normalized()
		var sspd2: Array = snow_conf.get("speed", [45, 120])
		snow_far.initial_velocity_min = float(sspd2[0]) * 0.55
		snow_far.initial_velocity_max = float(sspd2[0]) * 0.85
		snow_far.scale_amount_min = 0.9
		snow_far.scale_amount_max = 1.2
		snow_far.modulate = Color(1, 1, 1, 0.5)
	if splash != null:
		splash.position = center
		splash.emission_rect_extents = Vector2(maxf(view.x * 0.5 - 24.0, 16.0), maxf(view.y * 0.32, 24.0))
	if veil != null:
		veil.position = center
		veil.scale = view
	if fog_far != null:
		fog_far.position = center + Vector2(sin(_time * 0.021) * view.x * 0.18, 0)
		fog_far.scale = Vector2(view.x * 1.6, view.y * 1.6) / 64.0
		fog_far.modulate.a = _fog * float(fog_far.get_meta("alpha_scale", 0.55))
	if fog_near != null:
		fog_near.position = center + Vector2(sin(_time * 0.013 + 1.7) * view.x * 0.22, -view.y * 0.06)
		fog_near.scale = Vector2(view.x * 2.1, view.y * 2.1) / 64.0
		fog_near.modulate.a = _fog * float(fog_near.get_meta("alpha_scale", 1.0)) * 0.8
	if flash_sprite != null:
		flash_sprite.position = center
		flash_sprite.scale = view * 1.2


func _update_lightning(delta: float) -> void:
	if tier < STORM_TIER or not flash_enabled() or bool(SettingsManager.get_value("display.reduced_motion")):
		return
	_next_flash -= delta
	if _next_flash > 0.0:
		return
	var lc: Dictionary = cfg.get("lightning", {})
	_next_flash = _rng.randf_range(float(lc.get("interval_min", 4.0)), float(lc.get("interval_max", 11.0)))
	_flash_t = 0.0
	_spawn_bolt()
	flash_fired.emit()
	# 雷声与闪光分离：延迟后播放；没有素材条目时静默跳过（不谎报有音频）
	var sfx := String(lc.get("thunder_sfx", ""))
	if sfx != "" and AudioManager.has_entry(sfx):
		var delay := float(lc.get("thunder_delay", 0.35))
		var t := get_tree().create_timer(delay)
		t.timeout.connect(func() -> void:
			if tier >= STORM_TIER:
				AudioManager.play_sfx(sfx))


func _spawn_bolt() -> void:
	if bolt == null:
		return
	var view := _view_size()
	var center := _camera_center(view)
	bolt.clear_points()
	var x := center.x + _rng.randf_range(-view.x * 0.25, view.x * 0.25)
	var y := center.y - view.y * 0.55
	bolt.add_point(Vector2(x, y))
	for i in 7:
		x += _rng.randf_range(-view.x * 0.045, view.x * 0.045)
		y += view.y * 0.5 / 7.0
		bolt.add_point(Vector2(x, y))


func _update_flash(delta: float) -> void:
	if flash_sprite == null:
		return
	if _flash_t < 0.0:
		flash_sprite.visible = false
		if bolt != null:
			bolt.visible = false
			bolt.default_color.a = 0.0
		_flash_alpha = 0.0
		return
	var lc: Dictionary = cfg.get("lightning", {})
	var hold := float(lc.get("hold", 0.09))
	var glow := float(lc.get("afterglow", 0.26))
	var peak := maxf(float(lc.get("peak", 0.3)), 0.001)
	_flash_t += delta
	if debug_flash_hold:
		# 截图机位：停在「余光」亮度而不是峰值，否则整屏发白、看不出场景
		_flash_alpha = peak * 0.55
		flash_sprite.visible = true
		flash_sprite.modulate.a = _flash_alpha
		_apply_bolt_alpha(_flash_alpha / peak)
		return
	if _flash_t <= hold:
		_flash_alpha = peak
	elif _flash_t <= hold + glow:
		_flash_alpha = peak * 0.45 * (1.0 - (_flash_t - hold) / maxf(glow, 0.001))
	else:
		_flash_t = -1.0
		_flash_alpha = 0.0
	flash_sprite.visible = _flash_alpha > 0.001
	flash_sprite.modulate.a = _flash_alpha
	_apply_bolt_alpha(_flash_alpha / peak)


## 闪电主干保持满亮度一小段，随后随余光一起淡出
func _apply_bolt_alpha(k: float) -> void:
	if bolt == null:
		return
	bolt.visible = k > 0.02
	bolt.default_color.a = clampf(k * 1.6, 0.0, 1.0)


# ---------------------------------------------------------------- 事件
func _on_weather_changed() -> void:
	apply_now(false)


func _on_setting_changed(id: String, _value: Variant) -> void:
	if id == "visual.weather_quality":
		quality = quality_setting()
		apply_now(true)
	elif id == "accessibility.weather_flash":
		apply_now(false)


## 调试/测试用：强制一组视觉状态（不触碰 WeatherManager）
func debug_apply(weather: int, temp_c: float) -> void:
	tier = tier_for(weather)
	snowing = is_snow(weather, temp_c, cfg)
	_density = 1.0 if tier > 0 else 0.0
	_wind = wind_strength(cfg, weather)
	_fog = fog_alpha(cfg, weather, quality)
	_veil = veil_alpha(cfg, weather, quality)
	_push_amounts()
	var view := _view_size()
	_layout(view, _camera_center(view))
