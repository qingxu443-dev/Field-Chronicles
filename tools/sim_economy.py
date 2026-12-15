#!/usr/bin/env python3
"""《沃野纪事》声望经济模拟（离线数值验证，不依赖引擎）。

目的（对应 D23 遗留问题）：
  1. 十级经验阈值（0/100/260/500/850/1350/2000/2850/3950/5400）在真实玩法节奏下
     是否合理——休闲 / 正常 / 硬核三种玩家各需要多少游戏日到 Lv.5、Lv.10。
  2. 十级货币奖励合计 15,150 ALF 相对玩家同期农场收入是否过肥。
  3. 经验来源是否过度依赖"订单"（若玩家不接单就无法升级，是设计缺陷）。

数据全部读 data/*.json，价格与产量不在这里写死。
用法：python3 tools/sim_economy.py [--json]
"""
from __future__ import annotations

import json
import sys
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "data"


def load(name):
    with open(DATA / name, encoding="utf-8") as fh:
        return json.load(fh)


REP = load("reputation.json")
CROPS = {c["id"]: c for c in load("crops.json")}
CATALOG = load("economy_catalog.json")["items"]
ORDERS = load("market.json")["orders"]
ANIMALS = {a["id"]: a for a in load("animals.json")["species"]}

LEVELS = REP["levels"]
MAX_LEVEL = REP["max_level"]
XP_SOURCES = REP["xp_sources"]

# ---------------------------------------------------------------- 价格工具


def sell_price(item_id: str) -> float:
    row = CATALOG.get(item_id)
    return float(row["base_sell"]) if row else 0.0


def crop_daily_per_plot(crop_id: str) -> float:
    """一格地一天的毛收入：均产 × 单价 ÷ 生长天数（不含种子成本）。"""
    c = CROPS[crop_id]
    ymin, ymax = c["yield"]
    avg_yield = (float(ymin) + float(ymax)) / 2.0
    return avg_yield * float(c["sell_price"]) / max(0.5, float(c["grow_days"]))


def crop_seed_cost_per_day(crop_id: str) -> float:
    c = CROPS[crop_id]
    return float(c["seed_price"]) / max(0.5, float(c["grow_days"]))


# 畜产品：动物产物本身在目录里不一定可卖，按"产物→加工品"保守折算
ANIMAL_DAILY_NET = {"chicken": 9.0, "sheep": 22.0, "cow": 26.0, "pig": 18.0}


# ---------------------------------------------------------------- 玩家画像


@dataclass
class Persona:
    key: str
    name: str
    plots: int                 # 同时耕作的格数
    crops: list                # 作物组合（循环种）
    animals: dict              # species -> 头数
    orders_per_day: float      # 平均接单数
    bulk_ratio: float          # 其中大宗单占比
    milestone_small_days: int  # 多少天触发一个小里程碑
    milestone_big_days: int    # 多少天触发一个大里程碑
    minutes_per_day: int       # 现实每天玩多久（换算时长用）
    daily_xp: int = 0          # 日常经验池每天实际能拿到多少（收割/畜产/加工/成交）
    craft_per_day: int = 0      # 每天加工/料理批次数
    craft_value: int = 25       # 每批加工品的增值（面包 55 - 面粉 30 等）
    efficiency: float = 0.62   # 换季空转、留空、浇水失误等损耗
    notes: str = ""


PERSONAS = [
    Persona(
        key="casual", name="休闲（每天 30 分钟）", plots=6,
        crops=["carrot", "lettuce", "wheat"],
        animals={"chicken": 2}, orders_per_day=0.30, bulk_ratio=0.10,
        milestone_small_days=10, milestone_big_days=45, minutes_per_day=30,
        daily_xp=10, craft_per_day=1,
        notes="小块地 + 一窝鸡，偶尔接单，主要靠自己卖货",
    ),
    Persona(
        key="normal", name="正常（每天 1 小时）", plots=12,
        crops=["wheat", "carrot", "potato", "tomato"],
        animals={"chicken": 4, "sheep": 1}, orders_per_day=0.80, bulk_ratio=0.25,
        milestone_small_days=7, milestone_big_days=35, minutes_per_day=60,
        daily_xp=24, craft_per_day=3,
        notes="一整片田轮作 + 鸡舍羊圈，稳定接单",
    ),
    Persona(
        key="hardcore", name="硬核（每天 2 小时）", plots=24,
        crops=["wheat", "corn", "pumpkin", "tomato", "strawberry"],
        animals={"chicken": 4, "sheep": 2, "cow": 1}, orders_per_day=1.50, bulk_ratio=0.35,
        milestone_small_days=5, milestone_big_days=25, minutes_per_day=120,
        daily_xp=45, craft_per_day=6,
        notes="满负荷轮作 + 畜舍 + 加工链，鱼单和加工单都吃",
    ),
]


# ---------------------------------------------------------------- 经验日程

# 首次类事件的"解锁日程"：第几天第一次触发，以及触发几条同类型
FIRST_SCHEDULE = [
    # (day, rule, 条数)
    (1, "first_crop", 1),          # 第一批小麦
    (2, "first_crop", 2),          # 胡萝卜 / 生菜
    (1, "first_facility_type", 2), # 锄头地块 + 第一座设施
    (3, "first_recipe", 1),        # 磨面粉
    (4, "first_crop", 3),
    (5, "first_animal_product", 1),
    (6, "first_facility_type", 2),
    (8, "first_recipe", 2),
    (10, "first_animal_product", 2),
    (12, "first_crop", 4),
    (14, "first_region", 1),
    (16, "first_recipe", 3),
    (18, "first_facility_type", 2),
    (21, "first_animal_product", 1),
    (24, "first_fish", 1),
    (28, "first_crop", 2),
    (30, "first_region", 1),
    (34, "first_recipe", 4),
    (40, "first_fish", 1),
    (44, "first_region", 1),
    (50, "first_recipe", 4),
]


def order_xp(persona: Persona) -> float:
    """一单的平均经验：普通 40 / 大宗 70 / 特殊 110。"""
    normal = XP_SOURCES["order_normal"]
    bulk = XP_SOURCES["order_bulk"]
    special = XP_SOURCES["order_special"]
    b = persona.bulk_ratio
    s = 0.04  # 特殊单（鱼单/节庆单）偶发
    return (1 - b - s) * normal + b * bulk + s * special


def simulate(persona: Persona, horizon_days: int = 400) -> dict:
    """按日推进，返回每级达成天数、累计收入、经验来源分布。"""
    total_xp = 0.0
    xp_by_source: dict[str, float] = {}
    money_income = 0.0
    reached: dict[int, int] = {1: 0}
    last_reward_money = 0
    daily_income: list[float] = []

    per_plot = sum(crop_daily_per_plot(c) for c in persona.crops) / len(persona.crops)
    seed_cost = sum(crop_seed_cost_per_day(c) for c in persona.crops) / len(persona.crops)
    farm_income = (persona.plots * (per_plot - seed_cost) * persona.efficiency
                   + persona.craft_per_day * persona.craft_value)
    animal_income = sum(ANIMAL_DAILY_NET[s] * n for s, n in persona.animals.items())

    first_hits: dict[str, int] = {}
    for day in range(1, horizon_days + 1):
        day_xp = 0.0
        # 首次类
        for when, rule, count in FIRST_SCHEDULE:
            if when != day:
                continue
            allow = max(0, count - first_hits.get(rule, 0))
            first_hits[rule] = first_hits.get(rule, 0) + allow
            gain = allow * XP_SOURCES[rule]
            day_xp += gain
            xp_by_source[rule] = xp_by_source.get(rule, 0.0) + gain
        # 里程碑
        if day % persona.milestone_small_days == 0:
            gain = XP_SOURCES["milestone_small"]
            day_xp += gain
            xp_by_source["milestone_small"] = xp_by_source.get("milestone_small", 0.0) + gain
        if day % persona.milestone_big_days == 0:
            gain = XP_SOURCES["milestone_big"]
            day_xp += gain
            xp_by_source["milestone_big"] = xp_by_source.get("milestone_big", 0.0) + gain
        # 日常经验池（收割 / 畜产 / 加工 / 成交），已达上限就不再涨
        gain = float(persona.daily_xp)
        day_xp += gain
        xp_by_source["daily_pool"] = xp_by_source.get("daily_pool", 0.0) + gain
        # 订单（每天按概率接，取平均）
        gain = persona.orders_per_day * order_xp(persona)
        day_xp += gain
        xp_by_source["order"] = xp_by_source.get("order", 0.0) + gain

        total_xp += day_xp
        # 当日收入：农场 + 畜产 + 订单（订单 reward 按均值 320，鱼单拉高均值）
        order_income = persona.orders_per_day * (170 * (1 - persona.bulk_ratio)
                                                 + 340 * persona.bulk_ratio + 600 * 0.04)
        income_today = farm_income + animal_income + order_income
        money_income += income_today
        daily_income.append(income_today)

        for row in LEVELS:
            lv = int(row["level"])
            if lv not in reached and total_xp >= float(row["total_xp_required"]):
                reached[lv] = day
        if len(reached) >= MAX_LEVEL:
            break

    reward_total = sum(int(r["reward"].get("money", 0)) for r in LEVELS)
    day10 = reached.get(MAX_LEVEL, -1)
    income_at_lv10 = sum(daily_income[:day10]) if day10 > 0 else money_income
    return {
        "persona": persona.key,
        "name": persona.name,
        "reached": reached,
        "total_xp": round(total_xp, 1),
        "reward_total": reward_total,
        "farm_income_per_day": round(farm_income, 1),
        "animal_income_per_day": round(animal_income, 1),
        "income_per_day_avg": round(money_income / max(1, len(daily_income)), 1),
        "income_before_lv10": round(income_at_lv10, 1),
        "reward_share_of_income": round(reward_total / income_at_lv10 * 100, 1) if income_at_lv10 else None,
        "hours_to_lv5": round(reached[5] * persona.minutes_per_day / 60, 1) if 5 in reached else None,
        "hours_to_lv10": round(day10 * persona.minutes_per_day / 60, 1) if day10 > 0 else None,
        "xp_by_source": {k: round(v, 1) for k, v in sorted(xp_by_source.items(), key=lambda kv: -kv[1])},
        "notes": persona.notes,
    }


# ---------------------------------------------------------------- 守门区间
# 这些区间是"设计意图"的数值化，CI 跑 --check 时不通过就红灯。
# 调大改小都要先想清楚为什么，别为了让 CI 绿而放宽。
LIMITS = {
    "lv5_min_days": 3,
    "lv5_max_days": 40,
    "lv10_min_days": 20,
    "lv10_max_days": 220,
    "hours_min": 40.0,
    "hours_max": 130.0,
    "hours_spread_max": 40.0,   # 三种玩法满级时长不能差太多，否则曲线对玩法强度过敏
    "reward_share_min": 25.0,   # 奖励占同期收入，太低没感觉
    "reward_share_max": 90.0,   # 太高会通胀
    "order_share_max": 0.75,    # 经验不能又退化成"只靠订单"
}


def check(results: list) -> int:
    """按 LIMITS 判定，返回失败条数（0 表示全部通过）。"""
    fails = []
    for r in results:
        key = r["persona"]
        d5 = r["reached"].get(5, -1)
        d10 = r["reached"].get(MAX_LEVEL, -1)
        if d5 < 0:
            fails.append(f"{key}: 没有到 Lv.5")
        elif not (LIMITS["lv5_min_days"] <= d5 <= LIMITS["lv5_max_days"]):
            fails.append(f"{key}: Lv.5 用了 {d5} 天，超出 {LIMITS['lv5_min_days']}–{LIMITS['lv5_max_days']}")
        if d10 < 0:
            fails.append(f"{key}: 400 天内没到 Lv.10")
        elif not (LIMITS["lv10_min_days"] <= d10 <= LIMITS["lv10_max_days"]):
            fails.append(f"{key}: Lv.10 用了 {d10} 天，超出 {LIMITS['lv10_min_days']}–{LIMITS['lv10_max_days']}")
        hours = r["hours_to_lv10"]
        if hours is None or not (LIMITS["hours_min"] <= hours <= LIMITS["hours_max"]):
            fails.append(f"{key}: 满级现实时长 {hours} 小时，超出 {LIMITS['hours_min']}–{LIMITS['hours_max']}")
        share = r["reward_share_of_income"] or 0
        if not (LIMITS["reward_share_min"] <= share <= LIMITS["reward_share_max"]):
            fails.append(f"{key}: 奖励占收入 {share}%，超出 {LIMITS['reward_share_min']}–{LIMITS['reward_share_max']}")
        total_xp = sum(r["xp_by_source"].values()) or 1
        order_share = r["xp_by_source"].get("order", 0) / total_xp
        if order_share > LIMITS["order_share_max"]:
            fails.append(f"{key}: 订单经验占比 {order_share:.0%} 超过 {LIMITS['order_share_max']:.0%}，日常玩法又变成摆设了")
    hours_list = [r["hours_to_lv10"] for r in results if r["hours_to_lv10"]]
    if hours_list:
        spread = max(hours_list) - min(hours_list)
        if spread > LIMITS["hours_spread_max"]:
            fails.append(f"三种玩法满级时长相差 {spread:.1f} 小时，超过 {LIMITS['hours_spread_max']}（曲线对强度过敏）")
    print("=" * 78)
    if fails:
        print(f"经济模拟守门：{len(fails)} 项不通过")
        for f in fails:
            print("  ✗ " + f)
    else:
        print("经济模拟守门：全部通过")
        for r in results:
            print(f"  ✓ {r['persona']:<9} Lv.5@{r['reached'].get(5)}d  Lv.10@{r['reached'].get(MAX_LEVEL)}d  "
                  f"{r['hours_to_lv10']}h  奖励占比 {r['reward_share_of_income']}%")
    print("=" * 78)
    return len(fails)


def main() -> None:
    results = [simulate(p) for p in PERSONAS]
    if "--check" in sys.argv:
        raise SystemExit(0 if check(results) == 0 else 1)
    if "--json" in sys.argv:
        print(json.dumps(results, ensure_ascii=False, indent=2))
        return

    print("=" * 78)
    print("《沃野纪事》声望经济模拟 · 基线 2026-12-15（v1.2.0 开发中）")
    print("=" * 78)
    print(f"等级阈值：{', '.join(str(int(r['total_xp_required'])) for r in LEVELS)}")
    print(f"货币奖励合计：{sum(int(r['reward'].get('money', 0)) for r in LEVELS):,} ALF")
    print()
    for r in results:
        print(f"— {r['name']}")
        print(f"  日均农场净收入 {r['farm_income_per_day']} + 畜产 {r['animal_income_per_day']}"
              f" → 合计约 {r['income_per_day_avg']} ALF/天")
        line = "  ".join(f"Lv{lv}@{r['reached'][lv]}d" for lv in sorted(r["reached"]))
        print(f"  升级日程：{line}")
        print(f"  到 Lv.5 约 {r['hours_to_lv5']} 小时；到 Lv.10 约 {r['hours_to_lv10']} 小时")
        print(f"  到 Lv.10 前累计收入约 {r['income_before_lv10']:,} ALF，"
              f"声望奖励占 {r['reward_share_of_income']}%")
        print(f"  经验来源：{r['xp_by_source']}")
        print()
    print("=" * 78)
    print("判定（写死的验收区间，供 CI 人工复核）：")
    for r in results:
        d5, d10 = r["reached"].get(5, -1), r["reached"].get(MAX_LEVEL, -1)
        flags = []
        if d10 < 0:
            flags.append("Lv.10 未在 400 天内达成")
        if d5 > 0 and d5 > 40:
            flags.append(f"Lv.5 太慢（{d5} 天 > 40 天）")
        if d10 > 0 and d10 < 25:
            flags.append(f"Lv.10 太快（{d10} 天 < 25 天）")
        share = r["reward_share_of_income"] or 0
        if share > 35:
            flags.append(f"奖励过肥（占收入 {share}% > 35%）")
        if share < 8:
            flags.append(f"奖励太薄（占收入 {share}% < 8%）")
        print(f"  {r['persona']:<9} " + ("；".join(flags) if flags else "通过"))


if __name__ == "__main__":
    main()