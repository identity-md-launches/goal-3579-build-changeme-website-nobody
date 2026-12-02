# Callback repair assessment: LC-02 and LC-04

## Disposition

No contract or interface change is made for LC-02 or LC-04. The Changeme callback safeguards that the fixed Intake can support are already present and pass the regression suite. Both findings remain open dependencies on a revised Intake protocol; neither is proposed as repaired or waived. This report is an assessment only and does not authorize deployment.

### LC-02 — committed callback delivery can be lost

**Disposition: unresolved, intrinsic to fixed Intake; propose retaining as a release blocker.** Intake commits `completed` before its one callback attempt. If that attempt reverts or exhausts its owner-configured stipend, Intake records `delivered = false` and permanently rejects another completion for that request. It exposes no durable outcome tuple or authenticated replay operation. Changeme cannot recover the request's result from a callback that never arrived. A one-day timeout, paid retry, and skip provide liveness for the round but do not recover completed work or its value.

The callback consumer already stays within the mandated bounded work: it stores at most four URI words plus length, clips before storage and event emission to 128 bytes, does not parse proofs or resolve ENS, and uses the reentrancy guard on lifecycle entry points. Regression evidence includes:

- `test/intake/IntakeBehaviour.t.sol`: `test_callbackRevert_isRecordedNotDelivered`, `test_callbackOutOfGas_costsOnlyStipend`, `test_onResult_deliveredOnceWithStipend`, and `test_writerShortOnGas_reverts` (both mock and etched verified Intake suites).
- `test/rules-callbacks/ChangemeCallbacks.t.sol`: `test_GasThroughIntakeCompleteDelivers`, `test_GasResultUriLengthsThroughStipendCold`, `test_GasZeroHashResultAndFailureThroughStipendCold`, and timeout/late-result tests.
- `test/audit-recheck/AuditRecheck.t.sol`: `test_RC_ColdResultDeliversAt200kAndCutsUri`.
- `audit/e4/intake-evidence/REPORT.md`: verified runtime retest delivered the measured 128-byte cold result at 150,000 gas; the mock retest lost a callback at 100,000, after which a second completion reverted `AlreadyCompleted`. These are observations, not a universal safe minimum. Intake's owner can lower the stipend after an order, including below Changeme's measured needs.

**Repair proposal:** require Intake to guarantee a stipend floor for the life of each request and persist an authenticated outcome that can be consumed or redelivered after callback failure. Changing only Changeme's callback or adding another paid request cannot supply the lost outcome. Keep timeout, paid retry and skip semantics unless a replacement protocol specifies compatible recovery.

### LC-04 — success payload is not bound to selected completion

**Disposition: unresolved, intrinsic to fixed Intake; propose retaining as an integrity release blocker.** The success callback receives `(requestId, resultHash, uri)`, but the writer supplies those arguments independently of `complete`'s outer ID/hash/URI. Intake marks and emits the outer request while dispatching the writer's raw success arguments. `requests(id)` exposes only payer, callback target, selector and completion bit. Therefore the Changeme completion-bit check proves that the supplied live ID is completed, but cannot prove that the callback came from completion of that same ID or that its hash and URI match the outer record.

The preserved concrete reproduction is `test_RC_LC04ResidualAfterUndeliveredLiveCompletion` in `test/audit-recheck/AuditRecheck.t.sol`: complete the live attempt with a deliberately insufficient callback stipend, then complete a superseded request while supplying the live ID and a different hash in success args. The live completion bit is true and Changeme accepts the misbound payload. The companion `test_RC_LC04FixRefusesUncompletedLive` confirms the existing check does refuse the case while the live ID is still uncompleted. `test/rules-callbacks/ChangemeCallbacks.t.sol` covers duplicate and stale callbacks, including callbacks after retry or skip.

**Repair proposal:** require the Intake service to bind the success callback fields to its outer completion fields, or publish an immutable per-request outcome commitment that Changeme can verify. A second read of the completion bit, payer/target checks, callback sender authentication, duplicate suppression, or checking a later proof against the callback hash cannot establish this missing association. The trusted Intake writer would still attest to the underlying work.

## Verification

From the repository root:

| Command | Outcome |
|---|---|
| `sh tools/forge-test.sh` | Exit 0; 271 passed, 0 failed, 0 skipped. Includes deployment-size conformance and callback/proof gas assertions. |
| `sh tools/forge-test.sh --match-path 'test/{audit-recheck,rules-callbacks,intake}/*.t.sol'` | Exit 0; 105 passed, 0 failed, 0 skipped. |

No paid order, deployment, configuration change, or Intake interface change was made.
