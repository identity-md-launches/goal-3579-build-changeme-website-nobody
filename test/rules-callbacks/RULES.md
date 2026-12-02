# Callback and build-lock rules

Tests: `test/rules-callbacks/ChangemeCallbacks.t.sol`. They run against the deployed `Changeme` through its public entry points, with the repository's `MockIntake` (a port of the verified Intake v2 `complete` path with its 200,000-gas stipend) and `MockIMD` at the fixed integration addresses. Callbacks are delivered either through `MockIntake.complete` (the real path) or directly with `vm.prank(Intake)` to reach duplicate and stale cases that the real Intake's `completed` flag would block.

| Rule | Test | Result |
| --- | --- | --- |
| Only Intake may call `onResult`/`onFailure` (another user, the writer, the game itself and the pay-to address are refused) | `test_OnlyIntakeMayCallBack` | Pass. `NotIntake`, state unchanged; the real Intake path then succeeds. |
| Unknown request ids (zero, a near miss, never ordered) | `test_UnknownRequestIdsRevert` | Pass. `UnknownRequestId` for both callbacks. |
| A nonzero result hash is success: stores hash and URI, emits `BuildResult`, advances the round | `test_NonzeroResultSucceedsAndStores` | Pass. |
| A zero result hash is a failure: `BuildFailed(status 2)`, round stays, adds stay locked, retry works | `test_ZeroResultHashIsFailure` | Pass. |
| Failure storage and events for status 1 (refused) and 2 (failed): status, reason, failure time | `test_FailureCallbackStoresStatusReasonAndEmits` | Pass. Intake reports `delivered = true`. Stored by `roundFailure(round)`. |
| A duplicate callback for an answered request is ignored (result, zero hash, failure) | `test_DuplicateResultIsIgnored` | Pass. No events, state unchanged. Needed the repair below. |
| A stale duplicate cannot roll back `lastSuccessfulRound` or disturb a later pending round | `test_StaleDuplicateCannotRollBackLastSuccess` | Pass after the repair below. |
| A result after a failure for the same request is ignored | `test_ResultAfterFailureForSameRequestIsIgnored` | Pass after the repair below. |
| A request superseded by a retry is ignored; the new request counts | `test_SupersededRequestIgnoredAfterRetry` | Pass. |
| `add` is locked while a build runs, with or without push, even past a day until the timeout is marked | `test_AddLockedWhileBuildRuns` | Pass. `BuildRunning`. |
| No callback at one day: `markTimedOut` fails at 1 day minus 1 second, succeeds at exactly 1 day, skip waits a further day | `test_NoCallbackAtOneDayFails` | Pass. |
| A late result before retry or skip counts (round succeeds) | `test_LateResultBeforeRetryOrSkipCounts` | Pass. |
| A late failure before retry or skip counts (status and reason stored) but keeps the timeout's skip clock | `test_LateFailureBeforeRetryCountsButKeepsSkipClock` | Pass after the repair below. |
| A late callback after a retry is ignored | `test_LateCallbackAfterRetryIsIgnored` | Pass. |
| A late callback after a skip is ignored | `test_LateCallbackAfterSkipIsIgnored` | Pass. |
| Gas: `onResult` with cold storage, URI of 0, 1, 127, 128, 129, 4,096 and 200,000 bytes | `test_GasResultUriLengthsThroughStipendCold` | Pass. Each completes when given only 190,000 gas (10,000 under the stipend). Measured worst case 179,727 at 129 bytes. Stored URI is exactly the first `min(len,128)` bytes. |
| Gas: zero-hash `onResult` and `onFailure` (error bytes up to 100,000) with cold storage | `test_GasZeroHashResultAndFailureThroughStipendCold` | Pass under 190,000. `onFailure` measured 62,659 at 129 bytes. |
| Gas through the real Intake path (exact 200,000 stipend, 100,000-byte URI and error bytes) | `test_GasThroughIntakeCompleteDelivers` | Pass. `Completed.delivered = true` for success, zero hash and failure. |
| Callbacks neither parse proofs nor resolve ENS (no call to the ENS registry, IMD or `resolveVersionCid`) | `test_CallbacksNeitherParseProofsNorResolveEns`, `test_FailureCallbackNeitherParsesProofsNorResolvesEns` | Pass. |
| Fuzz: any hash and URI up to 3,000 bytes is clipped and completes under 190,000 gas | `testFuzz_ResultUriClippedWithinStipend` | Pass. |

Measurement note: forge under-reports `gas()` differences around very large calldata. The bound for huge inputs is therefore proved by success under the 190,000 cap, not by the measured number. Measured numbers are asserted and logged only up to 129 bytes. A check run with the cap lowered to 175,000 made the 128/129-byte success case fail, which shows the cap is binding.

## Source repairs (src/Changeme.sol)

1. **Duplicate and stale callbacks.** Before the repair, the callbacks checked only `r.requestId == requestId`, so the same request could be answered again. A repeated success for round 1 after round 2 had succeeded rewrote the cursor and moved `lastSuccessfulRound` back to 1, so the next order would use the wrong proof hash. A failure after a success marked a succeeded round as failed, and a result after a failure flipped it back. Now each round has an `answered` flag. `_order` clears it, the first callback for the current request sets it, and later callbacks return without effect. A timeout does not set the flag, so a late callback still counts until a retry (new request id) or skip (request id cleared).
2. **Failure storage.** `onFailure`, a zero-hash `onResult` and `markTimedOut` now go through `_fail`. It stores the status and reason, readable through `roundFailure(round)` together with `answered`. It keeps the earlier `failedAt` when the round has already failed, so a late failure after a timeout does not push back the one-day skip.

No unresolved callback or build-lock rule or finding remains. Out of scope here and left to rules-recovery: `retry` and `skip` still need `markTimedOut` to be called first after a silent day (permissionless).
