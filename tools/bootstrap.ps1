# 沃野纪事 · 资源初始化脚本（Windows / PowerShell 7+）
# 本仓库不提交 art/*.png，也不提交 assets/ 下的素材原件（授权禁止再分发）。
#   - assets/packs 就位时：调 tools/pack_assets.gd，把正式像素素材合成为 art/ 图集
#   - 没有素材时：回退到 tools/gen_assets.gd 生成程序化占位美术
# 用法：  pwsh -File tools/bootstrap.ps1            # 打包/生成资源 + 导入
#         pwsh -File tools/bootstrap.ps1 -Test     # 再跑一遍自动化测试
#         pwsh -File tools/bootstrap.ps1 -Test -SkipArt  # 跳过需要授权素材包的美术一致性测试

param(
    [switch]$Test,
    [switch]$SkipArt,
    [string]$Godot = $env:GODOT
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Set-Location $root

function Find-Godot {
    if ($Godot -and (Test-Path $Godot)) { return $Godot }
    $cands = @(
        "$env:USERPROFILE\.workbuddy\binaries\godot-4.7.2\Godot_v4.7.2-stable_win64_console.exe",
        "C:\Program Files\Godot\Godot_v4.7.2-stable_win64_console.exe",
        "C:\Godot\Godot_v4.7.2-stable_win64_console.exe"
    )
    foreach ($c in $cands) { if (Test-Path $c) { return $c } }
    $onPath = Get-Command godot -ErrorAction SilentlyContinue
    if ($onPath) { return $onPath.Source }
    throw "未找到 Godot。请安装 Godot 4.7.x 并用 -Godot <路径> 指定，或设置环境变量 GODOT。"
}

$exe = Find-Godot
Write-Host "[bootstrap] Godot: $exe"
& $exe --version

if (-not (Test-Path "$root\art")) { New-Item -ItemType Directory -Path "$root\art" | Out-Null }

# 首次编辑器扫描会建立 .godot/global_script_class_cache.cfg；干净克隆中必须先于 -s 工具脚本执行。
Write-Host "[bootstrap] 0/2 首次项目扫描（建立全局脚本类缓存）..."
$preflight = Start-Process -FilePath $exe -ArgumentList @("--headless", "--editor", "--path", $root, "--quit") -PassThru -NoNewWindow -RedirectStandardOutput "$root\bootstrap-preflight.log" -RedirectStandardError "$root\bootstrap-preflight.err"
if (-not $preflight.WaitForExit(180000)) { $preflight.Kill(); throw "首次项目扫描超时 180s" }
Get-Content "$root\bootstrap-preflight.log" -ErrorAction SilentlyContinue
Get-Content "$root\bootstrap-preflight.err" -ErrorAction SilentlyContinue
if ($preflight.ExitCode -ne 0) { throw "首次项目扫描失败，退出码 $($preflight.ExitCode)" }
Remove-Item "$root\bootstrap-preflight.log","$root\bootstrap-preflight.err" -ErrorAction SilentlyContinue
# 首次扫描可能在建立全局类缓存时报告尚未解析的 class_name；后续生成与导入阶段执行严格检查。

$generatorLog = "$root\bootstrap-generator.log"
$generatorErr = "$root\bootstrap-generator.err"
$requiredPackNames = @("core", "seasons", "orchard", "forest", "house")
$readyPackNames = @()
foreach ($packName in $requiredPackNames) {
    $packPath = Join-Path $root ("assets\packs\" + $packName + "\native")
    if ((Test-Path $packPath) -and (Get-ChildItem -Path $packPath -Filter "*.png" -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1)) {
        $readyPackNames += $packName
    }
}
$hasCompletePacks = ($readyPackNames.Count -eq $requiredPackNames.Count)

if ($hasCompletePacks) {
    Write-Host "[bootstrap] 1/2 打包正式素材（assets/packs 已就位）..."
    $gen = Start-Process -FilePath $exe -ArgumentList @("--headless", "--path", $root, "-s", "tools/pack_assets.gd") -PassThru -NoNewWindow -RedirectStandardOutput $generatorLog -RedirectStandardError $generatorErr
} else {
    Write-Host ("[bootstrap] 1/2 生成程序化占位资源（素材包不完整；已就绪 " + ($readyPackNames -join ",") + "）...")
    $gen = Start-Process -FilePath $exe -ArgumentList @("--headless", "--path", $root, "-s", "tools/gen_assets.gd") -PassThru -NoNewWindow -RedirectStandardOutput $generatorLog -RedirectStandardError $generatorErr
}
if (-not $gen.WaitForExit(180000)) { $gen.Kill(); throw "美术资源生成超时 180s" }
Get-Content $generatorLog -ErrorAction SilentlyContinue
Get-Content $generatorErr -ErrorAction SilentlyContinue
if ($gen.ExitCode -ne 0) { throw "资源生成失败（exit $($gen.ExitCode)）" }
$generatorErrors = Select-String -Path $generatorLog,$generatorErr -Pattern "SCRIPT ERROR|Parse Error|Failed to load" -ErrorAction SilentlyContinue
if ($generatorErrors) { throw "美术生成日志包含脚本/解析/加载错误" }
Remove-Item $generatorLog,$generatorErr -ErrorAction SilentlyContinue

Write-Host "[bootstrap] 2/2 导入资源 ..."
$importLog = "$root\bootstrap-import.log"
$importErr = "$root\bootstrap-import.err"
$imp = Start-Process -FilePath $exe -ArgumentList @("--headless", "--path", $root, "--import") -PassThru -NoNewWindow -RedirectStandardOutput $importLog -RedirectStandardError $importErr
if (-not $imp.WaitForExit(180000)) { $imp.Kill(); throw "资源导入超时 180s" }
Get-Content $importLog -ErrorAction SilentlyContinue
Get-Content $importErr -ErrorAction SilentlyContinue
if ($imp.ExitCode -ne 0) { throw "资源导入失败（exit $($imp.ExitCode)）" }
$importErrors = Select-String -Path $importLog,$importErr -Pattern "SCRIPT ERROR|Parse Error|Failed to load" -ErrorAction SilentlyContinue
if ($importErrors) { throw "资源导入日志包含脚本/解析/加载错误" }
Remove-Item $importLog,$importErr -ErrorAction SilentlyContinue

$count = (Get-ChildItem "$root\art" -Filter *.png | Measure-Object).Count
Write-Host "[bootstrap] 完成，art/ 下共 $count 张图集。"

if ($Test) {
    Write-Host "[bootstrap] 运行系统测试 ..."
    & $exe --headless --path $root res://tests/test_runner.tscn
    Write-Host "[bootstrap] 运行存档迁移测试 ..."
    & $exe --headless --path $root res://tests/test_migration.tscn
    Write-Host "[bootstrap] 运行库存容器测试 ..."
    & $exe --headless --path $root res://tests/test_containers.tscn
    Write-Host "[bootstrap] 运行批次与保鲜测试 ..."
    & $exe --headless --path $root res://tests/test_batches.tscn
    Write-Host "[bootstrap] 运行交互路由测试 ..."
    & $exe --headless --path $root res://tests/test_interaction.tscn
    Write-Host "[bootstrap] 运行室内生活状态测试 ..."
    & $exe --headless --path $root res://tests/test_room_state.tscn
    Write-Host "[bootstrap] 运行存档安全加固测试 ..."
    & $exe --headless --path $root res://tests/test_save_safety.tscn
    Write-Host "[bootstrap] 运行 NPC 基础生活测试 ..."
    & $exe --headless --path $root res://tests/test_npc.tscn
    Write-Host "[bootstrap] 运行研究/图鉴/日记测试 ..."
    & $exe --headless --path $root res://tests/test_journal.tscn
    & $exe --headless --path $root res://tests/test_pet.tscn
    & $exe --headless --path $root res://tests/test_market.tscn
    & $exe --headless --path $root res://tests/test_environment.tscn
    Write-Host "[bootstrap] 运行设置中心测试 ..."
    & $exe --headless --path $root res://tests/test_settings.tscn
    Write-Host "[bootstrap] 运行音频系统测试 ..."
    & $exe --headless --path $root res://tests/test_audio.tscn
    Write-Host "[bootstrap] 运行存档迁移测试 ..."
    & $exe --headless --path $root res://tests/test_save_transfer.tscn
    Write-Host "[bootstrap] 运行室内场景集成冒烟 ..."
    & $exe --headless --path $root res://tests/test_d6_integration.tscn
    Write-Host "[bootstrap] 运行 UI 冒烟测试 ..."
    & $exe --headless --path $root res://tests/ui_smoke.tscn
    if ($SkipArt) {
        Write-Host "[bootstrap] 跳过 test_art_assets（-SkipArt；该套件需要本地授权素材包）"
    } else {
        Write-Host "[bootstrap] 运行美术素材一致性测试 ..."
        & $exe --headless --path $root res://tests/test_art_assets.tscn
    }
    Write-Host "[bootstrap] 运行施工订单测试 ..."
    & $exe --headless --path $root res://tests/test_construction.tscn
    Write-Host "[bootstrap] 运行 NPC 身份与家庭关系测试 ..."
    & $exe --headless --path $root res://tests/test_npc_identity.tscn
    Write-Host "[bootstrap] 运行工具耐久与水壶测试 ..."
    & $exe --headless --path $root res://tests/test_tools.tscn
    Write-Host "[bootstrap] 运行批量时间统一测试 ..."
    & $exe --headless --path $root res://tests/test_simulation_batch_time.tscn
    Write-Host "[bootstrap] 运行设施注册表测试 ..."
    & $exe --headless --path $root res://tests/test_facility_registry.tscn
    Write-Host "[bootstrap] 运行设施实例放置测试 ..."
    & $exe --headless --path $root res://tests/test_facility_placement.tscn
    Write-Host "[bootstrap] 运行设施端口与网络测试 ..."
    & $exe --headless --path $root res://tests/test_facility_network.tscn
    Write-Host "[bootstrap] 运行设施建设事务测试 ..."
    & $exe --headless --path $root res://tests/test_facility_transaction.tscn
}

Write-Host "[bootstrap] 现在可以用编辑器打开 project.godot 按 F5，或执行："
Write-Host "            & `"$exe`" --path `"$root`""
