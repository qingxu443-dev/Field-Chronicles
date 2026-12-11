#!/usr/bin/env bash
# 沃野纪事 · 资源初始化脚本（macOS / Linux）
# 本仓库不提交 art/*.png（由 tools/gen_assets.gd 程序化生成、结果可复现），首次克隆后运行本脚本。
# 用法： bash tools/bootstrap.sh [--test]
set -euo pipefail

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

echo "[bootstrap] 1/2 生成程序化美术资源 ..."
"$GODOT_BIN" --headless --path "$ROOT" -s tools/gen_assets.gd

echo "[bootstrap] 2/2 导入资源 ..."
"$GODOT_BIN" --headless --path "$ROOT" --import

echo "[bootstrap] 完成，art/ 下共 $(ls -1 art/*.png | wc -l | tr -d ' ') 张图集。"

if [ "${1:-}" = "--test" ]; then
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_runner.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/ui_smoke.tscn
fi

echo "[bootstrap] 现在可以 F5 运行，或： \"$GODOT_BIN\" --path \"$ROOT\""
