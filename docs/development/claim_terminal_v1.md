# 追偿终态 v1（D24）

对应规格：《市场与贸易系统规格》合同信用与追偿补丁里「claim 终态」条目。

## 做了什么

| 层 | 改动 | 文件 |
| --- | --- | --- |
| 服务 | 新增 `waive_claim()`（玩家主动放弃）、`write_off_claim()`（坏账核销），共用 `_close_claim()`：只接受 GRACE/OPEN，SETTLED/DISPUTED/已关闭一律拒绝 | `scripts/systems/market_manager.gd` |
| 服务 | 关闭时写 `closed_day`、`close_reason`、`written_off_alf`，累计 `claim_closed_total`，核销另计 `bad_debt_total` | 同上 |
| 服务 | `pay_claim()` 对 WAIVED / CLOSED_UNCOLLECTIBLE 直接拒付；`accrue_claim_interest()` 跳过终态，不会把已关的单子重新计息或改回 OPEN | 同上 |
| 服务 | `claims_view(open_only)` 的未结列表排除三个终态；新增 `claim_status_name()`、`bad_debt()`、`closed_claims_total()` | 同上 |
| 存档 | `serialize`/`deserialize` 增 `claim_closed_total`、`bad_debt_total`（同一 market 块内，向后兼容老档默认 0） | 同上 |
| UI | 追偿列表在 GRACE/OPEN 行加「放弃」「核销」两个按钮，带 tooltip 说明后果 | `scripts/ui/ui_panels.gd` |
| 测试 | `test_claim_terminal` 36 项，登记 `bootstrap.ps1/.sh` | `tests/test_claim_terminal.*` |

## 口径（重要）

- **不动账**：关闭一条追偿不产生也不销毁任何 ALF，`EconomyManager.money` 前后一致；差额只是应收账款的账面条目。
- **不动信用分**：规格没有定义「放弃/核销」对信用分的后果，所以这两条路径**不写任何 credit_score 增量**，也不写 `settled_credit_applied`。写着「规格未定」而不是编一个数字。
- **不自动核销**：没有定时器按天数把旧账自动转坏账，避免偷偷改经济规则；只有玩家在面板上显式操作。
- 关闭金额取「关闭那一刻的未结余额（含已计利息）」，不是最初本金。

## 验收

- `test_claim_terminal` 36 / 0：放弃、核销、重复关闭、已结清、争议中、已关闭后清偿、无未结金额、存档往返。
- 回归：market 125、market_patch 43、runner 156、save_safety 80、migration 35、ui_smoke 93、economy_simulation 12、batches 65、cellar 40、greenhouse 37，全 0 失败。

## 已知缺口

1. 没有「部分放弃」：只能整单关闭，未支持只放弃一部分未结金额。
2. 没有坏账进入市场报表的展示位（报表只被 `bad_debt()` 暴露给代码/测试）。
3. 玩家侧没有申诉入口，只有商户侧争议流程。
4. Android 未验收；`ci.yml` 未登记 `test_claim_terminal`（PAT 缺 `workflow` scope）。
