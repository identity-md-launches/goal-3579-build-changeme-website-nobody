# changeme lifecycle audit

| | |
| --- | --- |
| Reviewed commit | `4ebe7bd1418618c1dfaf6b66790f82bb8b20a45d` |
| sourceHash | `8ec9625c58381b14f1e14e54560bb7c4b3c33000b91ed9f83bdb0d20bf2494bb` (tools/README.md method, 62 entries) |
| `src/Changeme.sol` sha256 | `79548203394e859796fa9cdbc01042d1e39c0026d45772faa8e2377f55180db6` |
| Reviewer | IMD swarm worker for target `audit-lifecycle` (batch `changeme-recovery-e3`), Claude Opus 5.5 |
| Independent | Yes. This run wrote nothing in `src/` or the earlier suites, and changed only `audit/lifecycle/**` and `test/audit-lifecycle/**`. Every commit uses the shared IdentityMD identity, so Git history cannot prove independence. |
| Toolchain | forge 1.9.0, vendored solc 0.8.28, `foundry.toml` defaults, no overrides |
| Machine-readable | [`findings.json`](findings.json) (validated with `node tools/check-audit.mjs audit/lifecycle/findings.json`) |
| Reproductions | [`test/audit-lifecycle/AuditLifecycle.t.sol`](../../test/audit-lifecycle/AuditLifecycle.t.sol) |

**Verdict: not deployable.** One High, one Medium (validation unavailable), three Low and five Informational findings are open. The audit artifact check validates structure only and does not grant permission to deploy.

Scope: request identity, callback authentication and gas, timeout and late-callback races, retry and skip recovery, proof parsing, and override-parent storage. Money accounting and spec conformance belong to `audit-money` and `audit-conformance`. Version CIDs were reviewed only where ordering calls them.

## Findings

| ID | Severity | Title | Reproduction (passes while the defect exists) |
| --- | --- | --- | --- |
| LC-01 | High | No recovery when the last successful result.json cannot serve as a proof. The contract is locked permanently. | `test_LC01_ConflictingNestedJobIdLocksContractForever`, `test_LC01_MissingJobIdLocksContractForever`, `test_LC01_OversizedResultLocksContractForever` |
| LC-10 | Medium | Validation unavailable: the real result.json format and the resultHash definition are not confirmed | none locally; see below |
| LC-02 | Low | A lost success callback cannot be replayed. Delivery depends on the stipend set by Intake's owner. | `test_LC02_SuccessLostBelowStipendMarginAndCannotBeReplayed`, `test_Check_MinimumDeliveringStipend` |
| LC-03 | Low | A free skip, or a paid retry, can front-run a late success and discard a paid build | `test_LC03_FreeSkipDiscardsPaidLateSuccess` |
| LC-04 | Low | Success-callback request identity relies on the Intake writer, because the args are not bound to the completed request | `test_LC04_SuccessArgsNotBoundToCompletedRequest` |
| LC-05 | Info | Stale failure status, reason and failedAt remain on succeeded and retried rounds | `test_LC05_StaleFailureDataOnSucceededAndRetriedRounds` |
| LC-06 | Info | Before the first success, a proof is checked against an always-zero hash | `test_LC06_PreSuccessProofAlwaysRevertsZeroResultHash` |
| LC-07 | Info | `add` on a failed round reverts `NotFailed` | `test_LC07_AddOnFailedRoundRevertsNotFailed` |
| LC-08 | Info | The override parent is unrestricted and, before the first success, publishes to made-by-chat | `test_LC08_ArbitraryOverrideParentBeforeFirstSuccessPublishesMadeByChat` |
| LC-09 | Info | `messageAt` uses zero-based slots, while events and cards use one-based slots | `test_LC09_MessageAtSlotIsZeroBased` |

### LC-01 (High): permanent lock on an unusable proof
`src/Changeme.sol:92`, `:206-212`, `:112-133`; `src/proof/ResultProof.sol:11`, `:95`, `:139`.
After the first success, the only way to order is through the fifth `add` or a push. Either one must carry a result.json that meets all of these conditions:
- it hashes to the stored resultHash;
- it is at most 16 KiB;
- it parses as strict JSON;
- it has exactly one `jobId` value, in UUID form, wherever it appears.

A real result.json can fail these conditions in several ways. It can nest its parent's `jobId`, which gives `JobIdConflict`. It can name the id under another key, which gives `JobIdMissing`. It can exceed 16 KiB, which gives `ProofTooLarge`. Or nobody can retrieve it. In each case every order reverts. No request exists, so `markTimedOut` reverts `TooEarly`, and `retry` (with or without a 36-byte job id) and `skip` revert `NotFailed`. The reproductions advance the clock 365 days and show round 2 unchanged, with four messages and 560 IMD held.

`docs/PROOF.md:37` says the engine can fall back to `retry` with an explicit id. That is false, because `retry` needs a failed round.

Possible repairs:
- Add a full-price explicit-job-id order for a full or stuck round.
- Take the first `jobId` found instead of rejecting conflicts.
- Raise the size limit once LC-10 has real samples.

Repair can turn each test's `vm.expectRevert` into a successful order.

### LC-10 (Medium): validation unavailable
The engine assumes `resultHash == keccak256(raw result.json)` and a single UUID `jobId` within 16 KiB. `docs/PROOF.md` states that the tested shape mirrors worker documents, not Intake's own output. `https://api.imd.fun/openapi.json` (fetched 2026-12-02) has no result schema.

To close this finding:
1. Take a completed `job.open` request from mainnet.
2. Fetch its result.json.
3. Check that `keccak256(bytes) == Completed.resultHash`.
4. Run `ResultProof.extractJobId` on it.

Until this is done, LC-01 should be treated as likely to occur on the first production success.

### LC-02 (Low): callback gas margin and unreplayable success
In the real Intake path, a cold `onResult` with a 128-byte URI needs a stipend of 157,421 gas (`test_Check_MinimumDeliveringStipend`). rules-callbacks measured 179,727 by a different method. The margin under the 200,000 stipend is therefore 20k to 42k gas.

The stipend could drop below that if Intake's owner lowers `callbackGas` or a fork reprices storage. Then:
- Intake records `delivered=false` and `complete` cannot run again (`AlreadyCompleted`).
- The round times out, and a build that succeeded and was paid for counts as failed.
- If this happens on every request, no round can ever succeed.

The contract is immutable, so treat this margin as a deployment gate.

### LC-03 (Low): skip/retry front-running a late success
A stranger with no IMD and no card can call `skip` at `orderedAt + 2 days`. If that lands before the writer's late `complete`, the build is discarded even though Intake reports `delivered=true`. The spec allows this ("counts until a retry or skip"), so the risk must either be accepted explicitly or narrowed, for example by limiting skip to the round's card holders.

### LC-04 (Low): writer-trusted success identity
`MockIntake.sol:113`, a port of the verified Intake, binds failure args to `(requestId, status)` but forwards success args unchanged. If a superseded request is completed with args that name the live request, the round succeeds with that resultHash and URI, and the live completion is then ignored. Changeme cannot detect this. A wrong resultHash would also make LC-01 permanent.

### LC-05 to LC-09 (Informational)
- **LC-05:** `roundFailure` and `roundInfo.failedAt` are not cleared on success or retry. A succeeded round still reports status 2, and a pending retry reports the previous reason.
- **LC-06:** `src/Changeme.sol:209` reads `r.resultHash` before the first success, and that value is always zero. A proof sent then reverts `ZeroResultHash`.
- **LC-07:** `src/Changeme.sol:86` reverts `NotFailed` when the round *has* failed.
- **LC-08:** any payer can continue from any job id. Before the first success the order uses `"ipfs":"made-by-chat"`. As required, the override is never stored (`originalParent` stays empty).
- **LC-09:** `messageAt(round, slot)` is zero-based, while `MessageAdded` and the cards are one-based.

## Rule coverage

| Rule (goal text) | Result | Evidence |
| --- | --- | --- |
| onResult/onFailure: Intake only | Holds | `src/Changeme.sol:142,169`; `test_OnlyIntakeMayCallBack` |
| Known requestId only | Holds: zero, unknown and duplicate ids are refused, and ids are unique for the contract's lifetime | `:144,171,241-242`; `test_UnknownRequestIdsRevert`, `test_IntakeCannotReuseHistoricalRequestId`, `test_IntakeCannotReturnClearedRequestSentinel` |
| Request identity bound to the completed Intake request | **Open: LC-04** (writer trust) | `test_LC04_*` |
| Store, emit | Holds | `test_NonzeroResultSucceedsAndStores`, `test_FailureCallbackStoresStatusReasonAndEmits` |
| Under 200,000 gas | Holds today, with a 20k to 42k margin. **Open: LC-02** | `test_GasResultUriLengthsThroughStipendCold`, `test_Check_MinimumDeliveringStipend` |
| uri cut at 128 bytes | Holds | `:283-287`; `testFuzz_ResultUriClippedWithinStipend` |
| Zero resultHash is failure | Holds | `:152-154`; `test_ZeroResultHashIsFailure` |
| No callback in 1 day: failed | Holds (inclusive boundary; views report it before `markTimedOut`) | `:195-204`; `test_NoCallbackAtOneDayFails` |
| Late callback counts until retry or skip | Holds. The race is **open as LC-03** | `test_LateResultBeforeRetryOrSkipCounts`, `test_LateCallbackAfterRetryIsIgnored`, `test_LateCallbackAfterSkipIsIgnored`, `test_LC03_*` |
| Duplicate/stale callbacks cannot roll back | Holds (`answered` flag) | `test_StaleDuplicateCannotRollBackLastSuccess` |
| Callbacks cannot run inside a lifecycle call | Holds | `:143,170`; `test_IntakeCannotCompleteOldRequestInsideTimeoutRetry` |
| retry(parent): full price from caller | Holds | `:216`; `test_EmptyRetryRepeatsOpenBodyAtFullCurrentPrice` |
| Empty parent repeats the order | Holds | `:119,250`; same test, and `test_RetryAfterSuccessRejectsInvalidLengthsAndKeepsProofDerivedDefault` |
| 36-byte job id orders job.continue, never stored, made-by-chat before first success | Holds. **Info: LC-08** | `test_OverrideBeforeSuccessUsesNamedIpfsAndDoesNotReplaceOpenDefault`, `test_LC08_*` |
| skip after 1 day | Holds (`failedAt + 1 day`; a silent order can be skipped at `orderedAt + 2 days`) | `test_CallbackFailureSkipBoundaryAndSameWalletCanOrderNextRound`, `test_SilentSkipAtTwoDaysWithoutTimeoutTransaction` |
| Next order carries raw result.json; keccak matches stored resultHash | Holds for exact bytes | `test_ProofChecksExactBytesAndUsesNestedJobIdThenRotatesHash` |
| Find jobId anywhere in it | Partly: nested ids are found, but a second, different `jobId` reverts. **Open: LC-01, LC-10** | `test_LC01_*` |
| Recovery always possible (retry/skip) | **Fails after the first success when the proof is unusable: LC-01** | `test_LC01_*` |
| Version CID while ordering never blocks | Holds (60,000-gas capped self-staticcall) | `test_FailingEnsReadsLeaveOrderLiveAndSaveAvailable` |
| Reentrancy guard | Holds on add/retry/skip/save/markTimedOut; callbacks check the guard | `test_TokenTransferAndApproveCannotReenterLifecycle` |

Proof parser review (`ResultProof.sol`): it is a strict RFC 8259 single-pass parser with no out-of-bounds reads. The 7-byte key length is checked before `_isJobIdKey` reads. Depth is capped at 64 using a 256-bit kind mask, and trailing bytes are rejected. Escaped `jobId` values are rejected, and escaped key spellings are ignored. A full order with a 16,384-byte proof costs 5,138,337 gas (`test_Check_MaxProofOrderGas`). The parser itself has no defect. Its strictness is the trigger for LC-01.

## Checks run

| Command | Outcome |
| --- | --- |
| `sh tools/forge-test.sh` (before adding tests) | 237 passed, 0 failed |
| `sh tools/forge-test.sh --match-path 'test/audit-lifecycle/*.t.sol'` | 14 passed, 0 failed |
| `sh tools/forge-test.sh` (with audit tests) | 251 passed, 0 failed |
| `forge test --offline --use tools/solc/solc-linux-amd64-v0.8.28 --match-path 'test/audit-lifecycle/*.t.sol' --match-test Check -vv` | min stipend 157,421; harness-inclusive cold onResult 184,887; 16 KiB proof order 5,138,337 |
| `node tools/check-audit.mjs audit/lifecycle/findings.json` | exit 0 |

No production source was changed. All findings remain open until a repair lands and an independent recheck converts the reproductions into regression assertions.
