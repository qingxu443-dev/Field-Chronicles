#!/usr/bin/env python3
"""沃野纪事 作物经济平衡表（v1.11.0 / KX-8）

口径（可复算，全部来自 data/crops.json）：
  单株单轮期望产量 = (yield[0] + yield[1]) / 2
  首轮纯利   = 期望产量 * sell_price - seed_price
  多轮作物：整季轮数 = max_harvests_per_season，除首轮外每轮耗时 regrow_days
  整季天数   = grow_days + (轮数 - 1) * regrow_days
  整季纯利   = 期望产量 * sell_price * 轮数 - seed_price
  每日每格净收益 = 整季纯利 / 整季天数          ← 这是横向比较的唯一口径
不计算浇水/施肥/品质/熟练度加成，也不计体力（体力对所有作物同价）。

用法：python3 tools/balance_report.py   → 打印表格并写 docs/development/作物平衡表-v1.11.0.md
"""
import json
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NEW_IDS = {
    "onion", "cabbage", "bell_pepper", "cucumber", "zucchini", "pea", "green_bean",
    "beetroot", "garlic", "parsnip", "celery", "basil", "rosemary", "thyme", "mint",
    "parsley", "dill",
}


def load():
    with open(os.path.join(ROOT, "data/crops.json"), encoding="utf-8") as f:
        return json.load(f)


def calc(c):
    lo, hi = c["yield"][0], c["yield"][1]
    per = (lo + hi) / 2.0
    rounds = int(c.get("max_harvests_per_season", 1) or 1)
    grow = float(c.get("grow_days", 1) or 1)
    regrow = float(c.get("regrow_days", 0) or 0)
    price = float(c["sell_price"])
    seed = float(c["seed_price"])
    days = grow + max(0, rounds - 1) * regrow
    days = max(days, 0.5)
    gross = per * price * rounds
    net = gross - seed
    return {
        "id": c["id"], "name": c["name"], "family": c.get("family", ""),
        "season": c.get("season", []), "grow": grow, "regrow": regrow, "rounds": rounds,
        "days": days, "per": per, "net": net, "per_day": net / days,
        "new": c["id"] in NEW_IDS,
    }


def main():
    rows = [calc(c) for c in load()]
    rows.sort(key=lambda r: -r["per_day"])
    old = [r for r in rows if not r["new"]]
    new = [r for r in rows if r["new"]]
    old_best = old[0]
    new_best = max(new, key=lambda r: r["per_day"])

    lines = []
    lines.append("# 沃野纪事 作物经济平衡表（v1.11.0 / KX-8）\n")
    lines.append("口径：每日每格净收益 = 整季纯利 / 整季天数；产量取区间中值；不含品质/熟练度/施肥加成。\n")
    lines.append("## 全表（按每日净收益降序）\n")
    lines.append("| 排名 | 作物 | 新/老 | 季 | 生长天 | 轮数 | 整季天数 | 单轮产量 | 单株整季纯利 | 每日净收益 |")
    lines.append("|---|---|---|---|---|---|---|---|---|---|")
    for i, r in enumerate(rows, 1):
        lines.append("| %d | %s | %s | %s | %.1f | %d | %.1f | %.1f | %.1f | %.2f |" % (
            i, r["name"], "新" if r["new"] else "老", "/".join(str(s + 1) for s in r["season"]),
            r["grow"], r["rounds"], r["days"], r["per"], r["net"], r["per_day"]))
    lines.append("")
    lines.append("## 结论\n")
    lines.append("- 老作物最高：**%s**，每日净收益 %.2f" % (old_best["name"], old_best["per_day"]))
    lines.append("- 新作物最高：**%s**，每日净收益 %.2f" % (new_best["name"], new_best["per_day"]))
    ratio = new_best["per_day"] / old_best["per_day"] if old_best["per_day"] > 0 else 0
    lines.append("- 新/老峰值比：**%.2f×**（设计红线 1.6×，超过就是新作物碾掉老作物）" % ratio)
    bottom_new = min(new, key=lambda r: r["per_day"])
    lines.append("- 新作物最低：%s，%.2f（不低于 0 即不会亏本）" % (bottom_new["name"], bottom_new["per_day"]))
    losers = [r for r in rows if r["net"] <= 0]
    lines.append("- 亏本作物：%s" % ("无" if not losers else "、".join(r["name"] for r in losers)))
    lines.append("- 新作物均值 %.2f，老作物均值 %.2f" % (
        sum(r["per_day"] for r in new) / max(1, len(new)),
        sum(r["per_day"] for r in old) / max(1, len(old))))
    text = "\n".join(lines) + "\n"

    out_dir = os.path.join(ROOT, "docs/development")
    os.makedirs(out_dir, exist_ok=True)
    out = os.path.join(out_dir, "作物平衡表-v1.11.0.md")
    with open(out, "w", encoding="utf-8") as f:
        f.write(text)
    print(text)
    print("[write] %s" % out)

    # 机器阻断：峰值比超过 1.6 或出现亏本作物就退出码 1，别让失衡数据静默进包
    bad = []
    if ratio > 1.6:
        bad.append("新作物峰值 %.2f 超过老作物 %.2f 的 1.6 倍上限" % (new_best["per_day"], old_best["per_day"]))
    if losers:
        bad.append("亏本作物：" + "、".join(r["name"] for r in losers))
    if bad:
        print("[FAIL] " + "；".join(bad))
        raise SystemExit(1)
    print("[PASS] 平衡检查通过（峰值比 %.2f×）" % ratio)


if __name__ == "__main__":
    main()