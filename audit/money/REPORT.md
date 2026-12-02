# Independent money-accounting review

## Scope and identity

- Reviewed revision: `4ebe7bd1418618c1dfaf6b66790f82bb8b20a45d`.
- Source fingerprint: `7fe773c8a33a07c13466387e513fc1dc92a5919a7d15b96f2464fda859f7f525`.
- Fingerprint method: SHA-256 over the concatenation, in this order, of each UTF-8 repository-relative path, a NUL byte, its exact file bytes, and a NUL byte: `src/Changeme.sol`, `src/body/OrderBody.sol`, `src/cards/ChangemeCards.sol`, `src/intake/IIntake.sol`, `src/proof/ResultProof.sol`, `src/version/CidCodec.sol`, `src/version/VersionCids.sol`.
- Reviewer: Codex, an independent audit worker, not an author of the implementation reviewed.
- Scope: IMD accounting, ceiling and remainder arithmetic, exact approvals, mutable Intake quotes, token and ERC-721 transfers, reentrancy, and transaction atomicity in the integrated contract.

## Conclusion and findings

No finding identified in scope at any severity. `findings.json` contains an empty findings array. No reproduction was added because review and checks did not establish a current defect.

## Review notes

`add` reads the applicable current action quote and charges `price / 5 + (price % 5 == 0 ? 0 : 1)`. This avoids the overflow in `(price + 4) / 5`. For the fifth message or an early push, `_order` obtains the quote again and charges only the positive difference between it and the round's accumulated contributions. If the quote falls below contributions, it sends only the quoted order price and leaves the excess in the contract; if it rises, the triggering caller funds the difference. A retry charges the full current price from its caller, as specified.

The allowance to Intake is set to exactly the current order price immediately before `requestWithFailure`. The documented Intake v2 behavior pulls the requested amount exactly, so the allowance is consumed to zero. A previous successful pull likewise leaves no residual allowance. If either transfer, approval, Intake request, proof validation, or request-ID validation reverts, EVM transaction atomicity rolls back the initiating add/retry, token movement, allowance changes, card mint, request record and round state together. The local tests cover short allowance/balance, false and reverting transfers, top-up failure, Intake collection failure, proof failure, and duplicate/zero request identifiers.

Token transfers of already-minted cards do not change round contributions or the original wallet's per-round submission bit. Reentrancy defenses cover the payment lifecycle; the hostile-dependency suite exercises token callbacks, Intake callbacks during retry and ERC-721 receiver callbacks. The integrated hostile suite also fuzzes payment conservation and round isolation across changing prices and recovery operations.

## Rule coverage

| Rule | Review and evidence | Result |
| --- | --- | --- |
| Per-message amount is the ceiling fifth, including nonmultiples and large quotes | `Changeme.add`; `testFuzz_ExactCeilDue`, `test_MaxUint256QuoteDoesNotOverflowCeiling` | Pass |
| Add uses a fresh quote; fifth/push collects a fresh-price shortfall | `_price` in `add` and `_order`; `test_FifthMessageCoversPriceIncrease`, `test_EarlyPushUsesPriorDuesAndCoversRemainder` | Pass |
| Quote decrease and rounding remainder do not overdraw or silently overpay Intake | contribution accumulator and `price - contributed` condition; `test_FifthMessageKeepsCeilingDuesAndPaysExactPrice`, `test_PriceDecreaseNeedsNoTopUpAndPreservesSurplus` | Pass; disclosed surplus stays in contract with no withdrawal path |
| Retry charges the full current order price; changing prices retain payment conservation | `_order(..., isRetry=true)`; `testFuzz_PaymentConservationAndRoundIsolation` and recovery coverage | Pass |
| IMD approval to Intake is exact and consumed | `_order` approves `price` then passes `price`; verified Intake interface behavior; zero-allowance assertions in add and hostile tests | Pass under reviewed Intake behavior |
| Wallet-to-contract dues and contract-to-Intake payment failures are safe | `_take`; transfer and false-return cases; `test_InitialTransferRevertOrFalseLeavesAddUnchanged`, `test_FailedIntakeCollectionRollsBackRequestAndBothPayments` | Pass |
| All state and transfers roll back on downstream failure | add/retry ordering is one transaction; failed top-up, proof, Intake and request-ID cases | Pass |
| Token hooks, callbacks and transfer hooks cannot reenter accounting | `nonReentrant` entry points and callback guard; `test_TokenTransferAndApproveCannotReenterLifecycle`, late/duplicate callback tests, receiver hook test | Pass |
| Transfer of cards does not create, erase or move paid-message credit | Card transfer changes ERC-721 ownership only; per-wallet submission mapping remains round-local | Pass by source inspection; card transfer/metadata tests pass |

## Reproducible checks

- `sh tools/forge-test.sh` — PASS, 237 passed, 0 failed, 0 skipped.
- `node tools/check-audit.mjs audit/money/findings.json` — PASS, evidence structure valid (3 checks, 0 findings).

## Assumptions and limits

The reviewed payment argument relies on the fixed mainnet IMD and Intake addresses having the documented behavior represented by `IIntake.sol`: IMD is a conventional 18-decimal ERC-20 without transfer hooks, and Intake pulls exactly the approved `amount` after checking its current quote. Locally, the repository runs Intake integration cases against pinned mainnet runtime as well as mocks. Review does not independently prove deployed bytecode, token behavior, or future Intake governance actions. Quote changes between separate user transactions are handled by rereading prices; a malicious replacement service or nonstandard token is outside the fixed-address assumptions. There is no user-facing recovery/withdrawal path for contribution surplus after a price decrease; it remains in the contract, consistent with the no-owner/no-withdrawal design and recorded tests.
