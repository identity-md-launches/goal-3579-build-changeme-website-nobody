# E5 wallet/proof/lifecycle review

- Commit: 1568f61d26112582778464b050cd4754a43d856b
- Source SHA-256 (src/Changeme.sol): 559cb818…9bd8. dist digest (concatenated sorted files): 5813eec2…95be9.
- Reviewer separation: this reviewer did not write dist/wallet, dist/core or web-checks.

## Outcomes
| Case | Outcome |
|---|---|
| Ordinary add due = ceil(price/5) | pass (model probe, wallet receipt check) |
| Fifth add pulls only the missing amount | pass |
| Push pulls everything missing | pass |
| Exact allowance (approve(Changeme,due); exact allowance reused) | pass (static) |
| Proof hash = keccak256 of the original bytes | pass (static) |
| Retry: empty parent repeats the order; a 36-byte UUID parent orders continue; others rejected | pass |
| Callback timeout / skip boundary at +86400 s, matching the contract | pass |
| Wallet rejection, quote-change UI, browser trace of E4 fixture, /requests/check receipts | **pending**: no browser evidence |
| Host, service-payer, genuine paid order | **pending**: no deployment, by rule |

All 10 web-checks node suites exit 0. Findings: see findings.json (E5-WALLET-01 and -02, both pending evidence, with no defect observed).
