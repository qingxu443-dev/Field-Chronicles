# Weather Visual System 1.0｜天气视觉表现与环境联动

规格来源：Notion《Weather Visual System 1.0｜天气视觉表现与环境联动》
（父页：1.0-A｜地图视觉重制与自然环境生成，page id `43593483-bfdf-81a0-a62a-f83393d6fcf9`）

---

## 一、边界（本层只做表现）

- 天气状态、降雨补湿、作物生长、存档结构**一行都没改**。视觉层只读 `WeatherManager` / `TimeManager` / `SettingsManager`。
- 雨滴数量、雾浓度、风的摆动幅度都不参与任何水量或产量计算。
- 图层挂在世界层（`FarmWorld` 的子节点 `WeatherVisual`），UI 是独立的 `CanvasLayer`，天然盖在天气之上，不需要额外屏蔽。
- 全部参数集中在 `data/weather_visual.json`，没有任何数值写死在脚本里。

## 二、已实现内容

| 能力 | 实现要点 |
| --- | --- |
| 雨 | 近/远两层 `CPUParticles2D`，统一风向（含风偏），近清远淡，数量随档位与质量档缩放；开启时预铺满整屏，不会「从天上排队掉下来」 |
| 水花 | 地面发射器，频率随雨量增大，只在中雨/暴雨且非雪时出现 |
| 雪 | 同一场低温降水按雪表现：两层雪花、大小分层、风偏、旋转；土层仍按「降雨」补湿（见「已知取舍」） |
| 雾 | 两层 64×64 低频噪声（程序生成），慢速正弦横移，只做远景压灰，不盖住 UI |
| 雨幕/压暗 | 全屏 1×1 半透明色片，按天气档位给透明度，雷暴最重 |
| 雷暴 | 折线闪电主干（`Line2D`，每次随机生成）+ 全屏余光；主闪 0.09s、余光 0.26s，峰值 0.20（避免整屏发白）；间隔随机；停止后不残留 |
| 雷声 | `sfx.weather.thunder`，素材为 OpenGameArt《100 CC0 SFX》里的 `sfx100v2_thunder_01.ogg`（CC0 1.0），延迟 0.35s 播放 |
| 风 | 由天气给 0..1 风力，驱动 `decor` 层与每株作物贴图的 ≤1px 水平摆动，0.12s 节流；碰撞与逻辑坐标不动 |
| 环境光 | `ambient_light_color()` 增加可选天气参数：阴天 -0.06、雨天 -0.08、雷暴 -0.14（原两参调用保持兼容） |
| 质量档 | 设置项 `visual.weather_quality`（低/中/高，int 0..2），粒子数按倍率缩放并被 `max_particles` 硬上限截断 |
| 暂停 | 时间暂停（`TimeManager.speed_index == 0`）时 `speed_scale = 0` 冻结，恢复后回到 1，不补发爆发 |
| 音频叠加 | 雷暴在雨声之外叠一层风（`weather_overlay.wind`），素材缺失自动跳过 |
| HUD | 低温降水时天气名显示「雪 / 雷雪」，只影响显示文本，不改枚举 |

涉及文件：

- 新增：`scripts/world/weather_visual.gd`、`data/weather_visual.json`、`tests/test_weather_visual.gd`、`tests/test_weather_visual.tscn`
- 修改：`scripts/world/farm_world.gd`、`scripts/core/weather_manager.gd`、`scripts/core/settings_manager.gd`、`scripts/core/audio_manager.gd`、`data/audio_scene_profiles.json`、`scripts/ui/ui_panels.gd`、`scripts/ui/ui_manager.gd`、`scripts/main.gd`、`.github/workflows/ci.yml`

## 三、天气 → 视觉映射（最小兼容映射）

现有 `WeatherManager.Kind` 只有 晴/多云/小雨/雷雨 四种，没有强度和雾雪：

| 天气 | 档位 | 雨 | 雪 | 雾 | 雨幕 | 风 |
| --- | --- | --- | --- | --- | --- | --- |
| 晴 SUNNY | 0 | — | — | 0 | 0 | 0.05 |
| 多云 CLOUDY | 0 | — | — | 0.38 | 0 | 0.15 |
| 小雨 RAIN | 2（按中雨表现） | 520×0.75 | 温度 ≤1℃ 时改雪 | 0.42 | 0.09 | 0.45 |
| 雷雨 STORM | 3 | 520×1.0 | 同上 | 0.48 | 0.20 | 0.85 |

`tier_for()` 是唯一映射点：将来 `WeatherManager` 增加强度字段，只改这里和 `tier_scale`。

## 四、可调参数（全部待平衡）

`data/weather_visual.json`，仅影响观感与开销：

- `snow_below_c: 1.0` —— 降雪温度阈值，**待平衡**：目前没有任何季节气候模拟，只按当前温度判断。
- `quality.{0,1,2}` —— 粒子倍率与硬上限 260 / 620 / 900。
- `rain.base_amount: 520`、`splash.base_rate: 160`、`snow.base_amount: 420` —— 粒子密度基数，凭观感调的，不是性能实测最优值。
- `fog.levels: [0, 0.38, 0.42, 0.48]`、`veil.levels: [0, 0.05, 0.09, 0.20]` —— 雾与压暗强度。
- `wind.levels: [0.05, 0.15, 0.45, 0.85]`、`sway_px: 1.0` —— 风与像素摆幅。
- `lightning.*` —— 间隔 4–11s、峰值 0.20、主闪 0.09s、余光 0.26s、雷声延迟 0.35s。
  峰值曾设 0.5，静态截图整屏发白（用户反馈），已降到 0.20，并加了「闪光峰值不超过 0.35」的回归断言。

## 五、已知取舍与未完成

1. **雨只有一档**：`RAIN` 统一按「中雨」密度表现，模型没有「小雨/暴雨」强度区分；新增强度属于天气模拟改动，需另行确认。
2. **雪是视觉分类**：温度 ≤1℃ 时把雨画成雪，`WeatherManager.weather` 仍是 `RAIN`，土壤仍按降雨补湿。温度阈值和「雪是否应该减少补湿」都没有规则依据，**标注为待平衡**，不能当成最终设计。
3. **雷声已补**：`audio/sfx_thunder_cc0.ogg`（51,493 字节，CC0 1.0，OpenGameArt「100 CC0 SFX」，作者 rubberduck），已登记进 `audio/THIRD_PARTY_AUDIO.md` 与 `data/audio_manifest.json`。只取了包内单个 ogg，没有整包入库。
4. **雾只有两层大色块**：规格要 3–4 层，先做两层保证低端机开销；`fog.drift_speed` 目前只用于相位，横移靠正弦，不是匀速漂移。
5. **风只区分「装饰层」与「作物」**：树冠/灌木/草丛的差异化幅度没有单独做（`decor` 是单个 TileMapLayer）。
6. **Android 完全未验收**：本机没有 SDK 与真机，所有结论仅来自 Windows。粒子选 `CPUParticles2D` 就是为了 Android 兼容，但没有实机帧率数据。
7. 截图机位有两个仅开发用的开关：`--shot` 下不冻结粒子（否则静止画面里粒子全堆在发射线上），`--lightning` 让闪光保持在峰值以便拍静帧。二者只在命令行参数存在时生效，正常运行不受影响。

## 六、自动化测试

`godot --headless --path . res://tests/test_weather_visual.tscn` → **71 通过 / 0 失败**

覆盖规格 §9 十条：

1. 控制器启停：雷雨有发射器，转晴后无发射、无可见粒子节点、雨幕与雾归零、闪电隐藏。
2. 强度映射不超上限：所有档位 × 三档质量都在 `max_particles` 内；雷雨 > 小雨。
3. 风向/风力映射：晴天最弱、雷雨最强、归一化 0..1；空配置不崩。
4. 切换无残留（同上第 1 条）。
5. 视觉不改湿度：`debug_apply(STORM)` 前后同一格 `moisture` 完全相等。
6. 湿度仍由 `SoilManager.simulate` 结算：同一起点、只切换 `raining`，雨天更湿。
7. 不覆盖 UI：控制器是 `Node2D`，闪电 `z_index < 100`，UI 是独立 `CanvasLayer`。
8. 暂停冻结与恢复：暂停时 `speed_scale = 0`，恢复为 1，粒子数不超上限。
9. 固定状态可复现：同参数同粒子数、档位无随机。
10. 低档确实降开销：低档粒子总数 < 高档。

另有音频与闪光边界（雷声已登记、CC0 授权、文件存在；闪光峰值 ≤0.35）、设置项（int 档位 0..2、越界夹取）等 15 项。

回归（Windows headless）：

| 套件 | 结果 |
| --- | --- |
| test_runner | 156 / 0 |
| ui_smoke | 93 / 0 |
| test_environment | 81 / 0 |
| test_water_network | 68 / 0 |
| test_market_patch | 43 / 0 |
| test_construction | 83 / 0 |
| test_interaction | 78 / 0 |
| test_tools | 81 / 0 |
| test_art_assets | 60 / 0 |
| test_d6_integration | 19 / 0 |
| test_audio | 920 / 0 |
| test_settings | 59 / 0 |
| test_weather_visual | 68 / 0 |

## 七、Windows 实机验收

截图见 `docs/development/screenshots/`：

- `weather_sunny.png`（晴，正午）
- `weather_cloudy_fog.png`（多云薄雾）
- `weather_rain_mid.png`（小雨/中雨，含地面水花）
- `weather_snow.png`（-2℃ 低温降水按雪表现，HUD 显示「雪」）
- `weather_storm_quality_low.png`（雷暴 + 低质量档，粒子明显更疏）
- `weather_storm_flash.png`（`--lightning` 停在余光亮度，可见折线闪电，不再整屏发白）

复现命令（Windows，Godot 4.7.2）：

```
Godot_v4.7.2-stable_win64.exe --path <项目> --demo --noon --weather=storm --shot
Godot_v4.7.2-stable_win64.exe --path <项目> --demo --noon --snow --shot
Godot_v4.7.2-stable_win64.exe --path <项目> --demo --noon --weather=storm --wq=0 --shot
```

参数：`--weather=sunny|cloudy|rain|storm`、`--snow`、`--wq=0|1|2`、`--lightning`。

## 八、素材与许可

本层的雨线、雪花、水花、雾噪声、闪光色片、闪电折线全部在运行时程序化生成，不引入外部素材。

唯一新增的外部素材是雷声：`audio/sfx_thunder_cc0.ogg`（51,493 字节），来源 OpenGameArt
《100 CC0 SFX》<https://opengameart.org/content/100-cc0-sfx-2>，作者 rubberduck，
许可 **CC0 1.0**，从公开下载的 `sfx_100_v2.zip` 中单独取出，已登记作者、来源、许可、
字节数与 SHA-256 到 `audio/THIRD_PARTY_AUDIO.md` 与 `data/audio_manifest.json`。
该文件是公开页面下载所得，不涉及个人购买凭证。

## 九、完成度判定

- 已实现：雨/雪/雾/雨幕/雷暴闪光（折线闪电 + 余光）/雷声/风/环境光/质量档/暂停冻结/音频叠加/HUD 雪天显示。
- 自动化测试通过：`test_weather_visual` 71/0，全量回归 0 失败。
- Windows 实机通过：六张截图来自真实运行，无脚本报错。
- Android 待验收：**未构建 APK、未真机运行**，帧率与内存表现未知。
- 仍未完成：雨强分档、雾层数 3–4 层、树冠/灌木差异化风摆、雪对补湿的影响规则。

按规格 §11「Android 未跑则整体未完成」的口径，本系统当前状态是**Windows 端完成、Android 待验收**，不应标注为整体完成。
