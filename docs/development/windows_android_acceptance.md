# Windows / Android 验收记录

日期：2026-12-13（Asia/Shanghai）
分支：`feat/market-order-partial`
Godot：4.7.2

## 结论先行

- **Windows 本地 GUI 实机：未执行，不能记为通过。**
- **Windows CI headless：已通过。** run 49075293995（提交 `d64857a`），Windows boot 无脚本错误，16 个核心套件全部 0 失败，ARTGEN config 18/0、pipeline 46/0。
- **Android：未开始，缺 SDK 与设备，保留待验收清单。**

## Windows 本地工具通道记录

尝试环境：`LAPTOP-52D4UC5K`（Windows，`client:582478:2301694454531180`）。

2026-12-13 第二轮再次尝试，先切换到 Windows 环境再执行 PowerShell / Read / omni_device_use，仍返回同一错误；连 `Read` 技能文件和 `Glob` 目录都无法执行。实际执行的调用与返回：

```text
PowerShell> Get-Date; Get-Location
返回：agent_id is present on a tool call whose send is already running on the legacy track.

PowerShell> Get-Location
返回：agent_id is present on a tool call whose send is already running on the legacy track.

Read> C:\Users\26676\...\.skills\computer-operator\SKILL.md
返回：Read failed with code agent_id_on_legacy_route.

omni_device_use> await gcu.listApps()
返回：agent_id is present on a tool call whose send is already running on the legacy track.
```

结果：**没有任何命令或 GUI 操作实际执行**。因此没有 Windows 本地启动日志，也没有本机截图；不能把 Linux headless 或 Windows CI 结果伪称为 Windows 本地实机通过。Windows headless CI 只证明 Windows 内核与 Godot 二进制上的自动化套件，不证明显卡窗口、输入设备或人工点测。

## Windows 本地验收命令（工具通道恢复后执行）

```powershell
cd <Field-Chronicles 仓库目录>
& "C:\path\to\Godot_v4.7.2-stable_win64.exe" --version
& "C:\path\to\Godot_v4.7.2-stable_win64.exe" --headless --path . --quit-after 240 *> windows-boot.log
Get-Content windows-boot.log
& "C:\path\to\Godot_v4.7.2-stable_win64.exe" --headless --path . res://tests/test_household.tscn
& "C:\path\to\Godot_v4.7.2-stable_win64.exe" --headless --path . res://tests/test_contract.tscn
& "C:\path\to\Godot_v4.7.2-stable_win64.exe" --headless --path . res://tests/test_production_chain.tscn
& "C:\path\to\Godot_v4.7.2-stable_win64.exe" --headless --path . res://tests/test_economy_simulation.tscn
```

本地 GUI 冒烟需要人工确认：
1. 主场景启动无脚本错误；
2. 水网面板能打开，泵/阀门状态可读；
3. 存档写入后读档，水网与市场库存恢复；
4. 市场买入、卖出、订单交付、合同接受、摊位上架可操作；
5. 1280×720 与窗口缩放无布局溢出。

## Windows CI headless

`.github/workflows/ci.yml` 新增 `windows-headless`：

- `runs-on: windows-2022`
- 下载 `Godot_v4.7.2-stable_win64.exe`
- 启动冒烟：`--headless --path . --quit-after 240`
- 核心套件：`test_household`、`test_contract`、`test_production_chain`、`test_economy_simulation`、`test_market`、`test_market_multi_shop`、`ui_smoke`
- 日志作为 `windows-logs` artifact 上传

这次实际运行结果（run 49075293995，提交 `d64857a`）：

- Windows boot smoke：通过。
- `test_household`：24 / 0。
- `test_contract`：28 / 0。
- `test_market_patch`：43 / 0。
- `test_market_batch`：52 / 0。
- `test_production_chain`：15 / 0。
- `test_economy_simulation`：12 / 0。
- `test_market_multi_shop`：32 / 0。
- `test_market_service`：25 / 0。
- `test_contract_dispute`：31 / 0。
- `test_workshop_station`：30 / 0。
- `test_facility_durability`：28 / 0。
- `test_water_network`：68 / 0。
- `test_water_save`：28 / 0。
- `test_water_valve`：44 / 0。
- `test_water_diagnostics`：47 / 0。
- `test_facility_interaction`：25 / 0。

这项证明的是 **Windows 操作系统上的 headless 运行**，不证明本机显卡、窗口、输入设备或 Android。

## Android 待验收清单

- [ ] 安装 Android SDK / build-tools / JDK，配置 Godot Android export preset。
- [ ] 导出 debug APK，安装到真实 Android 设备。
- [ ] 启动、存档权限、返回键、触摸摇杆与按钮。
- [ ] 市场面板单列布局：商户切换、合同、摊位、报表不横向溢出。
- [ ] 水网面板在小屏可滚动，泵/阀门操作命中区域足够。
- [ ] 后台切换/杀进程后读档，水网、市场、家庭、合同状态一致。
- [ ] 记录设备型号、Android 版本、APK 版本与截图。
