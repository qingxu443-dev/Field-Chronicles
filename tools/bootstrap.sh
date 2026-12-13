#!/usr/bin/env bash
# 沃野纪事 · 资源初始化脚本（macOS / Linux）
# 本仓库不提交 art/*.png，也不提交 assets/ 下的素材原件（授权禁止再分发）。
#   - assets/packs 就位时：调 tools/pack_assets.gd，把正式像素素材合成为 art/ 图集
#   - 没有素材时：回退到 tools/gen_assets.gd 生成程序化占位美术
# 用法： bash tools/bootstrap.sh [--test] [--skip-art]
#   --skip-art 只跳过 test_art_assets（该套件需要本地授权素材包，CI 无包时使用）
set -euo pipefail

RUN_TESTS=0
SKIP_ART=0
for arg in "$@"; do
  case "$arg" in
    --test) RUN_TESTS=1 ;;
    --skip-art) SKIP_ART=1 ;;
    *) echo "未知参数：$arg（支持 --test / --skip-art）" >&2; exit 2 ;;
  esac
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

GODOT_BIN="${GODOT:-}"
if [ -z "$GODOT_BIN" ]; then
  if command -v godot >/dev/null 2>&1; then
    GODOT_BIN="$(command -v godot)"
  elif [ -x "/Applications/Godot.app/Contents/MacOS/Godot" ]; then
    GODOT_BIN="/Applications/Godot.app/Contents/MacOS/Godot"
  else
    echo "未找到 Godot，请安装后用 GODOT=/path/to/godot 指定" >&2
    exit 1
  fi
fi

echo "[bootstrap] Godot: $GODOT_BIN"
mkdir -p art

# First editor scan builds Godot's global class cache (.godot/global_script_class_cache.cfg).
# GDScript tools invoked with -s may load autoloads before that cache exists on a clean clone.
echo "[bootstrap] 0/2 首次项目扫描（建立全局脚本类缓存）..."
PREFLIGHT_LOG="$(mktemp)"
if ! "$GODOT_BIN" --headless --editor --path "$ROOT" --quit >"$PREFLIGHT_LOG" 2>&1; then
  cat "$PREFLIGHT_LOG"
  rm -f "$PREFLIGHT_LOG"
  echo "[bootstrap] 首次项目扫描失败" >&2
  exit 1
fi
cat "$PREFLIGHT_LOG"
# The first scan may report unresolved global classes while it is building the class cache.
# The generator and the subsequent import are the strict validation points.
rm -f "$PREFLIGHT_LOG"

GENERATOR_LOG="$(mktemp)"
REQUIRED_PACKS=(core seasons orchard forest house)
READY_PACKS=()
for pack in "${REQUIRED_PACKS[@]}"; do
  pack_dir="assets/packs/$pack/native"
  if [ -d "$pack_dir" ] && find "$pack_dir" -type f -iname '*.png' -print -quit | grep -q .; then
    READY_PACKS+=("$pack")
  fi
done

if [ "${#READY_PACKS[@]}" -eq "${#REQUIRED_PACKS[@]}" ]; then
  echo "[bootstrap] 1/2 打包正式素材（assets/packs 已就位）..."
  if ! "$GODOT_BIN" --headless --path "$ROOT" -s tools/pack_assets.gd >"$GENERATOR_LOG" 2>&1; then
    cat "$GENERATOR_LOG"
    rm -f "$GENERATOR_LOG"
    echo "[bootstrap] 正式素材生成失败" >&2
    exit 1
  fi
else
  echo "[bootstrap] 1/2 生成程序化占位资源（素材包不完整；已就绪：${READY_PACKS[*]:-无}）..."
  if ! "$GODOT_BIN" --headless --path "$ROOT" -s tools/gen_assets.gd >"$GENERATOR_LOG" 2>&1; then
    cat "$GENERATOR_LOG"
    rm -f "$GENERATOR_LOG"
    echo "[bootstrap] 程序化占位美术生成失败" >&2
    exit 1
  fi
fi
cat "$GENERATOR_LOG"
if grep -qE 'SCRIPT ERROR|Parse Error|Failed to load' "$GENERATOR_LOG"; then
  rm -f "$GENERATOR_LOG"
  echo "[bootstrap] 美术生成日志包含脚本/解析/加载错误" >&2
  exit 1
fi
rm -f "$GENERATOR_LOG"

echo "[bootstrap] 2/2 导入资源 ..."
IMPORT_LOG="$(mktemp)"
if ! "$GODOT_BIN" --headless --path "$ROOT" --import >"$IMPORT_LOG" 2>&1; then
  cat "$IMPORT_LOG"
  rm -f "$IMPORT_LOG"
  echo "[bootstrap] 资源导入失败" >&2
  exit 1
fi
cat "$IMPORT_LOG"
if grep -qE 'SCRIPT ERROR|Parse Error|Failed to load' "$IMPORT_LOG"; then
  rm -f "$IMPORT_LOG"
  echo "[bootstrap] 资源导入日志包含脚本/解析/加载错误" >&2
  exit 1
fi
rm -f "$IMPORT_LOG"

echo "[bootstrap] 完成，art/ 下共 $(ls -1 art/*.png | wc -l | tr -d ' ') 张图集。"

if [ "$RUN_TESTS" = 1 ]; then
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_runner.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_migration.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_containers.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_batches.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_interaction.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_room_state.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_save_safety.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_npc.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_journal.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_pet.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_economy_currency.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_market.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_market_multi_shop.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_household.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_contract.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_production_chain.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_economy_simulation.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_environment.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_settings.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_audio.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_save_transfer.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_d6_integration.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/ui_smoke.tscn
  if [ "$SKIP_ART" = 1 ]; then
    echo "[bootstrap] 跳过 test_art_assets（--skip-art；该套件需要本地授权素材包）"
  else
    "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_art_assets.tscn
  fi
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_construction.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_npc_identity.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_tools.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_simulation_batch_time.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_facility_registry.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_facility_placement.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_facility_network.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_facility_transaction.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_scheduler_facility.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/bench_facility_scale.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_water_network.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_water_save.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_water_valve.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_facility_interaction.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/bench_water_scale.tscn
fi

echo "[bootstrap] 现在可以 F5 运行，或： \"$GODOT_BIN\" --path \"$ROOT\""
