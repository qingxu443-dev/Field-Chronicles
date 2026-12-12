#!/usr/bin/env python3
"""校验 project.godot / README / 导出预设的版本号一致。

P0 基线要求：版本号只有一个来源（project.godot 的 config/version），
README、Windows 导出预设、Android 导出预设必须与它一致。
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VERSION_RE = re.compile(r"^\d+\.\d+\.\d+$")


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def ini_option(text: str, section: str, key: str) -> str | None:
    in_section = False
    for raw in text.splitlines():
        line = raw.strip()
        if line.startswith("["):
            in_section = line == f"[{section}]"
            continue
        if in_section and "=" in line:
            k, v = line.split("=", 1)
            if k.strip() == key:
                return v.strip().strip('"')
    return None


def main() -> int:
    errors: list[str] = []

    project_text = read(ROOT / "project.godot")
    m = re.search(r'^config/version="([^"]+)"', project_text, re.MULTILINE)
    if not m:
        errors.append("project.godot 缺少 config/version")
        version = ""
    else:
        version = m.group(1)
        if not VERSION_RE.fullmatch(version):
            errors.append(f"project.godot 版本格式不是 x.y.z：{version!r}")

    readme_text = read(ROOT / "README.md")
    m = re.search(r"初步可玩版本\s*v(\d+\.\d+\.\d+)", readme_text)
    readme_version = m.group(1) if m else ""
    if not readme_version:
        errors.append("README.md 找不到“初步可玩版本 vX.Y.Z”")
    elif readme_version != version:
        errors.append(f"README 版本 {readme_version} != project.godot {version}")

    presets = read(ROOT / "export_presets.cfg")

    win_file = ini_option(presets, "preset.0.options", "application/file_version") or ""
    win_product = ini_option(presets, "preset.0.options", "application/product_version") or ""
    expected_win = f"{version}.0" if version else ""
    for label, value in (
        ("Windows application/file_version", win_file),
        ("Windows application/product_version", win_product),
    ):
        if not value:
            errors.append(f"{label} 为空")
        elif value != expected_win:
            errors.append(f"{label} {value} != {expected_win}")

    android_name = ini_option(presets, "preset.1.options", "version/name") or ""
    android_code = ini_option(presets, "preset.1.options", "version/code") or ""
    if android_name != version:
        errors.append(f"Android version/name {android_name!r} != {version!r}")
    if not android_code.isdigit() or int(android_code) < 1:
        errors.append(f"Android version/code 不是正整数：{android_code!r}")

    print(f"project.godot: {version}")
    print(f"README:        {readme_version}")
    print(f"Windows:       {win_file} / {win_product}")
    print(f"Android:       {android_name} (code {android_code})")

    if errors:
        print("\n版本一致性检查失败：", file=sys.stderr)
        for e in errors:
            print(f"  - {e}", file=sys.stderr)
        return 1

    print("\n版本一致性检查通过。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
