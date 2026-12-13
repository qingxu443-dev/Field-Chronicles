# ARTGEN 水利设施美术接口规格（P1.7）

状态：接口调查与首版生成器已完成；五张概念预览已通过 ARTGEN Linux headless CI。视觉质量审查、旋转方向核验和游戏内验收仍未完成；本文件不代表素材已接入游戏。

## 1. 运行时约束来源

权威设施定义：`data/buildings.json`。设施注册与实例运行时分别由：

- `scripts/facilities/facility_registry.gd`
- `scripts/facilities/facility_instance.gd`
- `scripts/facilities/facility_port.gd`
- `scripts/world/facility_placement.gd`

当前水利设施放置预览使用 `Sprite2D`，从设施定义的 `sprite` 路径加载纹理；精灵居中显示。放置控制器另行绘制占地框，朝向标记只在定义启用 `show_orientation` 时显示。设施端口的世界位置由实例占地、朝向和定义中的 `local_anchor/facing` 计算，不由贴图推导。

## 2. 当前设施清单

| definition id | 名称 | 占地 | 旋转 | 当前 sprite |
|---|---|---:|---|---|
| water_pump | 手动水泵 | 1×1 | free | water_pump_placeholder.png |
| water_tank | 水箱 | 2×2 | free | water_tank_placeholder.png |
| water_sprinkler | 方向洒水器 | 1×1 | free | water_sprinkler_placeholder.png |
| water_pipe | 水管 | 1×1 | free | water_pipe_placeholder.png |
| water_valve | 水阀 | 1×1 | none | water_pipe_placeholder.png |

世界基础格为 32 px。由占地推导的基础显示尺寸：1×1 设施为 32×32 px，水箱为 64×64 px。精灵居中；水箱必须完整表达 2×2 占地，不能仅画成 32×32 小图后依赖不明缩放。

## 3. 端口与朝向语义

- 水泵：单个 water_out，位于本地格 [0,0]，facing=1（东）。
- 水箱：四个双向端口，分布在占地边缘；定义中的 local_anchor 为 [0,0]、[1,0]、[0,1] 等。
- 喷灌器：单个 water_in，位于 [0,0]，facing=2（南）；覆盖模式 front_3x2，旋转应改变设施朝向和水流覆盖方向。
- 水管：同一格有 north/east/south/west 四个双向端口。
- 水阀：同样具有四向端口，但定义 rotation_policy=none，当前不应要求玩家旋转阀门精灵。

贴图需要提供清晰的视觉朝向提示，但不得改变逻辑端口数据。端口仍由设施定义计算。

## 4. 第一轮生成范围

首轮仅生成隔离预览，不替换 `art/water_placeholders/`：

1. 手动水泵：32×32，能看出泵体、手柄/摇杆、出水方向。
2. 水箱：64×64，俯视像素风，清楚表现箱体边界与水面/盖板。
3. 方向洒水器：32×32，中心主体与喷射方向可辨认；方向由运行时旋转。
4. 水管：32×32，首轮生成单格管道概念。若运行时尚无连接形态贴图切换，不能擅自声称支持直管、弯管、三通、四通的动态连接显示。
5. 水阀：32×32，与水管视觉家族一致，但阀门手柄/旋钮明显可辨；由于逻辑不允许旋转，贴图本身固定。

统一要求：透明 RGBA、32 px 基础像素网格、nearest-neighbor 友好、统一描边/光源方向/色彩层级；不带文字、UI、背景方块或洋红占位标记。

## 5. 首版生成器实现状态\n\n已新增 `water_facility` 生成器（v1.0.0）及 `water_facility_preview.json` Recipe，生成结果写入 `res://artgen_preview/water_facilities/`：\n\n| 输出文件 | 尺寸 | 对应设施 |\n|---|---:|---|\n| `water_pump_preview.png` | 32×32 | 手动水泵 |\n| `water_tank_preview.png` | 64×64 | 水箱（2×2） |\n| `water_sprinkler_preview.png` | 32×32 | 方向洒水器 |\n| `water_pipe_preview.png` | 32×32 | 水管 |\n| `water_valve_preview.png` | 32×32 | 水阀 |\n\n当前 manifest 记录生成器、Recipe、Profile、seed、尺寸、MD5 和设施 ID。图像仍为程序化概念图；生成器没有实现管道邻接形态、设施动画或端口像素定位。\n\n## 6. 当前明确的缺口与禁止假设

- 目前未发现水利设施专用的多状态动画/贴图状态切换契约。
- 水管连接拓扑虽由端口网络计算，但不能仅凭网络存在就推断渲染器会按邻接状态切换贴图。
- 不应把端口锚点绘制成必须精确对齐的贴图像素坐标；逻辑锚点与精灵图像是两套数据。
- 不应自动改写 `data/buildings.json` 的 sprite 路径。生成素材需先人工审查，再另开生产接入任务。
- 现有占位素材明确标记为 P5/P6 原型占位，正式替换属于独立验收步骤。

## 7. 验收门槛

自动化：
- 所有输出位于 `res://artgen_preview/`。
- PNG 尺寸与设施占地对应。
- 透明背景、可读性、MD5、固定 seed 确定性。
- 每个 recipe 的 manifest 记录 definition id、footprint、像素尺寸和生成参数。
- 生成过程不修改 `data/buildings.json`、`art/water_placeholders/` 或任何正式资源。

人工：
- 32×32 原始像素尺寸检查。
- 游戏常规摄像机缩放下检查轮廓。
- 水箱在 2×2 格内不越界、不显得过小。
- 旋转水泵/喷灌器后，视觉朝向与逻辑方向一致。
- 水阀固定朝向不误导玩家。
- 最终需 Windows GUI 与 Android 真机验收；headless CI 不等于视觉验收。
