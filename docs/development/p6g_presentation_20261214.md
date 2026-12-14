# P6g 表现层收口 · 2026-12-14

## 一、前置：feat 分支并入 dev

- `dev` 原在 `58ce7a1`，`feat/market-order-partial` 在 `be595b4`，且 dev 是 feat 的祖先。
- 因此采用快进合并（`git merge --ff-only`），无冲突、无改写历史：`58ce7a1..be595b4`，一次带入 208 个提交。
- 合并后 P6g 直接在 `dev` 上开发，后续主线以 dev 为准。

## 二、P6 现状核对（先审计，再动手）

| 表现层分项 | 审计结论 |
| --- | --- |
| 音频资源 | 56 个 ogg，`data/audio_manifest.json` 56 条事件，5 条总线 + 音量持久化（SettingsManager） |
| 场景音频 | `audio_scene_profiles.json` v3：菜单 / 农场白天 / 夜晚 / 冬季 / 室内，含雨、风 overlay 与淡入淡出 |
| 天气视觉 | `weather_visual.gd`：雨、雪（低温自动转雪）、雾、风、雷击音，三档画质降级 |
| 季节地形 | 春/夏/秋/冬四套 terrain 图集，`farm_world.gd` 按季切换 |
| UI 主题 | `ui_manager._build_theme()` 统一 TOKENS、九宫格面板/按钮、大字号与高对比度开关 |
| 美术 | 83 个图集/单体文件，`art_manifest.json` 77 条含 SHA-256 |

结论：P6 的"系统"已齐，缺的是**动态细节与边界场景**，所以本轮不新建系统，只补质感与缺陷。

## 三、本轮改动

### 1. 动物不再钉在原地（`scripts/world/animal_world.gd`）

- 每只动物记录 `home_x` 与 `roam_target_x`，在窝边 ±10~22px 内走走停停；
- 走到目标停 1.5–3.5 秒再换方向，行走速度 9 px/s，走路时身体上下幅度加大；
- 按移动方向翻转 `flip_h`，站着保留上次朝向；
- 原有呼吸浮动（1.2px）保留，叠加不冲突。

### 2. 面板出场过渡（`scripts/ui/ui_panels.gd`）

- `open()` 首次打开时 `modulate.a 0→1`（0.12s）+ `scale 0.975→1`（0.16s，QUAD/EASE_OUT）；
- `pivot_offset` 设在面板中心，缩放围绕中心而不是左上角；
- 关闭仍即时，不引入"关不掉"的延迟感。

### 3. 手机端面板溢出修复（同文件）

旧实现把 `frame.custom_minimum_size` 写死 936×560，在 960×540 上会把面板顶出屏幕下沿。改为：

- 宽 `min(936, 视口宽×0.94)`、高 `min(596, 视口高×0.90)`；
- `custom_minimum_size` 归零，交给 size 与内部滚动容器；
- 1600×720 仍为 936×596（与旧截图一致），960×540 收缩为 902×486 并居中。

### 4. 畜栏购买区适配窄屏

- 4 个购买按钮由 `HBoxContainer` 改为 `HFlowContainer`，每枚 `158×42`，窄屏自动换行；
- 禁用按钮的 `modulate` 从 0.70 提到 0.82，`font_disabled_color` 由 `ink_soft` 改为 `#5b4a36`，灰字可读；
- 手机没有 hover，保留 tooltip 的同时加一行常驻说明：灰按钮是畜舍没建（鸡舍在扩建面板，牛棚要先买东岸地）。

### 5. 音效事件防漏（新增 `tests/test_audio_events`）

- 扫描 `scripts/**/*.gd` 中所有 `play_ui / play_sfx / play_music` 的字符串 ID，逐一比对 `audio_manifest.json`；
- 实测抓到一个真实缺陷：`production_manager.gd` 调的 `ui.craft_done` 从未注册（运行时静默无声），已改为 `ui.quest_complete`；
- 同时断言 11 个关键事件（开门/确认/失败/播种/收获/浇水/鸡/牛/农场音乐/春季环境）必须在清单里，防止后续误删；
- 该套件已接入 `tools/bootstrap.sh`。

## 四、验证

- `test_audio_events`：15 / 0
- `test_animal_scene`：9 / 0（新增"动物会走位""不离开窝边""朝向可翻转"三条）
- `ui_smoke`：115 / 0
- 全量回归：62 套全部 0 失败（含新增音频事件套件）
- 全量 headless（`bootstrap.sh --test --skip-art`）：见下方提交说明与 CI
- 版本：`0.8.8` / Android code 88 / Windows 0.8.8.0，`check_version.py` 通过

## 五、仍然未做（如实记录）

- Windows GUI 与 Android 真机没有实际走查，所有结论来自 headless + xvfb 截图；
- 512×512 世界与 64×64 区块流式加载仍属远期，不在 P6 本轮范围；
- 素材全量许可证审计尚未逐文件复核（现有 56 条音频、77 条美术条目均带 license 字段，但未做交叉抽检）。