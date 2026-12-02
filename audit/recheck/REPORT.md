# Changeme independent recheck

| Item | Value |
| --- | --- |
| Batch target | `changeme-recovery-e3 / audit-recheck` |
| Reviewed revision | `acb3989db327245c1bc938953294bde124358f2f` |
| sourceHash (`changeme-source-v1`) | `bb14ea387ba2609af5890024003fd523754ed0f088e9670499cc130511221af0`, the same as the repair's repaired hash |
| Toolchain | forge 1.8.3, vendored solc 0.8.28, repository `foundry.toml`, no overrides |
| Reviewer | IMD swarm worker for this target. It is not the implementation author or the repair author. |
| Machine-readable record | [findings.json](findings.json) · cross-review [ledger](../LEDGER.md) |

**Verdict: not deployable.** Three Medium findings are open (RC-01, LC-10, CONFORMANCE-001), plus two Low residuals (LC-02, LC-04). The goal says never to deploy with an open finding. The structure check `node tools/check-audit.mjs` validates format only and does not certify deployment readiness.

## Scope and method

- Diff review of `0b949e9..acb3989 -- src`: `Changeme.sol` (recoverProof, the cursor packing, the Intake completion check, failure-field resets, one-based `messageAt`, packed URI words), and the `ResultProof` refactor to unchecked arithmetic with mcopy and no escape flag. Also `OrderBody` suffix sharing, the `ChangemeCards._escape` preallocation and SVG line mcopy, the `VersionCids` self-call moved to try/catch, and the `CidCodec` prefixes.
- I retested every original finding (money 0, lifecycle LC-01..LC-10, conformance CONFORMANCE-001) and the repair's size fix. I reran the full rule suite, the gas measurements and body validation at `/requests/check`, and re-queried live ENS and Intake state.
- Added [test/audit-recheck/AuditRecheck.t.sol](../../test/audit-recheck/AuditRecheck.t.sol) (6 tests).

## Retest results

| ID | Severity | Recheck disposition | Evidence |
| --- | --- | --- | --- |
| Money (none) | — | No initial finding. The surplus left when a quote falls is disclosed and still has no withdrawal path, which fits the no-owner design. | Full suite |
| LC-01 | High | **Resolved.** Recovery works for conflicting, missing, oversized and unavailable proofs, and the normal proof path still works. The fix introduces **RC-01**. | `test_LC01_*`, `test_RC_RecoveryGuards` |
| LC-02 | Low | **Residual, open.** The minimum stipend is now 135,253, down from 157,421. A 300-byte URI is delivered cold at 200k and cut to 128 bytes. There is still no replay, and callbackGas is owner-settable at Intake. | `test_Check_MinimumDeliveringStipend`, `test_RC_ColdResultDeliversAt200kAndCutsUri` |
| LC-03 | Low | **Accepted as specified.** Retested. A late success after a skip is ignored. | `test_LC03_*`, `test_RC_LateSuccessAfterSkipIgnored` |
| LC-04 | Low | **Partially resolved, residual open.** A superseded completion naming an uncompleted live request is refused. Once the live request is completed but undelivered, it is accepted with the writer's hash. | `test_RC_LC04FixRefusesUncompletedLive`, `test_RC_LC04ResidualAfterUndeliveredLiveCompletion` |
| LC-05 | Info | **Resolved** | `test_LC05_SuccessAndRetryClearFailureData` |
| LC-06 | Info | **Resolved** (`UnexpectedProof`) | `test_LC06_*` |
| LC-07 | Info | **Resolved** (`RoundFailed`) | `test_LC07_*` |
| LC-08 | Info | **Accepted as specified.** The checker still blocks a hosted-parent override before the first success. | `test_LC08_*`, checker response below |
| LC-09 | Info | **Resolved** (one-based, `InvalidSlot`) | `test_LC09_*` |
| LC-10 | Medium | **Open.** The job.open result keccak is validated against mainnet. No real `build-website` result or paid continuation has been checked. | `test_MainnetJobOpenResultMatchesIntakeReceipt` |
| CONFORMANCE-001 | Medium | **Open (external).** The ENS resolver for `made-by-chat.identitymd.eth` is still zero at block 26,539,720. | `cast call` below |
| REPAIR-SIZE | High (deployability) | **Resolved.** Runtime is 24,293 B, a 283 B margin. | `--sizes`, `test_RuntimeFitsMainnetCodeSizeLimit` |

## New finding

**RC-01 (Medium, open): `recoverProof` overrides a usable proof and stores the chosen parent.**
`src/Changeme.sol:111,133-141,289-291`. After one quiet day, any contributor of the current round can order the round from an arbitrary 36-byte job id, even when the last success's result.json is valid. A single wallet paying the full continuation price over two calls is enough. That id becomes `originalParent`, so an empty retry repeats it. The goal binds orders after a success to the jobId in the proof. The checker reports that a continuation keeps the parent project's site name. Together, the build and every later proof can leave the made-by-chat lineage. `test_RC01_RecoveryOverridesUsableProofAndIsStored` reproduces this. The requester must accept this trade-off for LC-01 or narrow it, for example by allowing recovery only after a proof verification fails, or by requiring all of the round's contributors to agree.

## Regression inspection notes (no finding)

- `ResultProof`: unchecked offsets are bounded by the 16 KiB cap. Removing the escape flag is behaviour-equivalent: an escaped value fails `_isUuid` on the backslash, and an escaped key is longer than 7 raw bytes. Using `idStart == 0` as the "not found" sentinel is safe, because a value is never at offset 0.
- `ChangemeCards._escape`: the buffer is `6n+31` bytes, so the 32-byte word write of the last replacement stays inside the allocation.
- `VersionCids._readVersionCid`: the try/catch self-call decodes this contract's own bounded return. Out-of-gas is caught. `_order` still never blocks on ENS (60,000-gas cap).
- `onResult` reads `INTAKE.requests(id)` from a warm address (the caller). The cold-path total stays under 200k.
- Recovery timing: each non-ordering add pushes `proofRecoveryAt` back a day. This is bounded by 4 adds from distinct paying wallets.
- Forge lint warns about events emitted after external calls. The only external calls involved are a staticcall to Intake and the guarded service calls, and all state-changing entry points use `nonReentrant` or the callback guard check.

## Checks

| Command | Outcome |
| --- | --- |
| sourceHash procedure (`tools/README.md`) on HEAD | `bb14ea38…21af0` |
| `sh tools/forge-test.sh` (before the recheck tests) | exit 0, 257 passed, 0 failed, 0 skipped |
| `sh tools/forge-test.sh --match-path 'test/audit-recheck/*.t.sol'` | exit 0, 6 passed |
| `sh tools/forge-test.sh` (final) | exit 0, 263 passed, 0 failed, 0 skipped |
| `forge test … --match-path test/audit-lifecycle/AuditLifecycle.t.sol --match-test Check -vv` | exit 0. Stipend 135,253. Cold callback including complete 187,645. 16 KiB proof order 4,151,933 gas |
| `forge build … --sizes src/Changeme.sol` | runtime 24,293 B, initcode 24,769 B |
| `sh tools/forge-test.sh --match-path 'test/body/*.t.sol'` | exit 0, 16 passed |
| `curl … /requests/check` on `audit/repairs/recovery.input.json` and 5 `test/body/receipts/*.input.json` | HTTP 200 for all. 0 blockers, except hosted-parent: 1 `invalid_input` ("send ipfs: true") |
| `cast call` ENS `resolver(0xc6b1…5fc8)` and Intake `callbackGas()` | `0x0` and 200000 at block 26,539,720 |
| `node tools/check-audit.mjs audit/recheck/findings.json` | exit 0 (structure only) |

## Unresolved

RC-01, LC-10 and CONFORMANCE-001 (Medium), and the LC-02 and LC-04 residuals (Low). The remaining release checks in [the repair report](../repairs/REPORT.md#remaining-release-checks) are also still pending: a real build-website result, paid continuation authorization, ENS publication and the end-to-end site.
