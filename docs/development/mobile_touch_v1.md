# 手机触屏适配 v1（0.6.9）

日期：2026-12-13
分支：`feat/market-order-partial`
基线：`43f7bc9`（横屏修正）

## 1. 这一版修了什么

| 问题 | 原因 | 处理 |
| --- | --- | --- |
| 滑动摇杆会“使用工具”，拿浇水壶浇空地 | 安卓触摸默认会模拟鼠标左键，`InputManager` 把这次按下当成 `use_tool` | 摇杆区域内的触摸判定为“摇杆专用”，`InputManager._touch_blocked()` 拦掉这次模拟点击；摇杆自身也 `set_input_as_handled()` |
| 进屋提示“室内素材版本不一致” | 图集指纹校验比对源 PNG 的 md5；导出包里 PNG 已被转成 `.ctex`，md5 必然不同 | 只在编辑器里跑 md5 校验；运行时改看“清单里最大矩形是否超出图集尺寸”，且只提醒一次 |
| 二级面板不居中、右侧有黑边 | 面板容器写死 `size = 1280×720`，20:9 宽屏上只占中间一块 | 面板铺满视口，遮罩 full rect，frame 按视口 94% 居中并随尺寸变化重排 |
| 整体不是全屏、四周黑边 | 未开边到边；HUD 也没让开系统栏 | 导出预设开 `screen/edge_to_edge`；启动时 `WINDOW_MODE_FULLSCREEN`；HUD 根节点按 `DisplayServer.get_display_safe_area()` 收进安全区 |

## 2. 触屏控件（重写 `scripts/ui/touch_controls.gd`）

- **左侧摇杆**：半透明底盘 + 米黄描边 + 可拖动旋钮；触摸被摇杆吃掉，不会透到世界。
- **右下动作组**：
  - `用`（大）：按下立刻用一次，**按住会按 0.24 秒节奏连续使用**，刨地/收割不用一直戳；
  - `交互`：按住持续（抽水泵、读书架），松开停止；
  - `背包`、`设施`：直接对应 Tab / B；
- **放置模式**：额外露出 `旋转`、`取消`（手机没有 R 和 Esc），退出放置自动收起。
- **热键栏**：`◀ ▶` 走 `hotbar_prev/next`（手机没滚轮）。
- **互斥**：任何面板打开时整组触屏键收起，不会压住弹窗；面板关闭自动恢复。
- **美术**：按钮不再自己画圆块，直接吃 HUD 主题里的 `Button` 九宫格（羊皮纸底 + 深褐描边 + 米黄字），和背包、商店、设施面板同一套。

## 3. 界面结构

- `UIRoot` 铺满视口，再按安全区（刘海/挖孔/手势条）内缩；所有 HUD、触屏键、面板都在它下面，天然避让。
- 面板：遮罩铺满、内容框居中，宽度 `clamp(视口 94%, ≥936, ≤1180)`，高度同理；旋转屏幕或分屏后自动重排。
- 桌面端不受影响：触屏键仍按 `is_touchscreen_available()` 决定显隐，`--touch` 调试参数可在桌面强制打开做截图验收。

## 4. 验证

- 桌面 1600×720（模拟 20:9）截图：面板居中、遮罩铺满、触屏键在面板打开时隐藏。
  - `docs/development/screenshots/mobile_touch_hud.png`
  - `docs/development/screenshots/mobile_panel_centered.png`
- 回归（0 失败）：ui_smoke 93、interaction 78、facility_placement 51、seed_drill 52、harvester 37、art_assets 64。
- APK：0.6.9（versionCode 69），`screenOrientation=userLandscape`，`edge_to_edge=true`，签名校验通过。

## 5. 没做 / 待确认

- 真机未跑：黑边是否彻底消失取决于系统对刘海屏的裁切策略，需要装机确认；如果上下/左右还有黑条，下一版改用自定义 Android 清单（gradle 构建）显式声明 `windowLayoutInDisplayCutoutMode=shortEdges`。
- 面板内部仍是鼠标时代的排版密度（行高、按钮尺寸没为新分辨率重排），只在宽屏上做过“不溢出”验证。
- 摇杆没有做“死区/吸附八方向”，纯模拟量。
- 长按物品看详情、双指缩放地图等手机常见操作还没有。
