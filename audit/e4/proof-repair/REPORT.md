# Proof repair (RC-01, LC-01) — implementer report

Proposed fix, not audit closure. Not deployment permission. No deployment or paid order was made.

## Changes

- `src/proof/ResultProof.sol`: keys and `jobId` values are now compared **decoded** (`_decode`):
  `"jobId"` is the `jobId` member; escaped values decode before the UUID and conflict checks;
  `\b \f \n \r \t` and non-ASCII `\u` escapes never form a key/ID byte. Strict RFC 8259 parse,
  whitespace, nesting, conflicting and jobId-looking strings handled by the one parser.
  `MAX_PROOF_BYTES` 16384 → 32768.
- `src/Changeme.sol`: `recoverProof(bytes proof, uint256 at)` (lexical offset + compact `"jobId":"`
  byte scan) replaced by `recoverProof(bytes proof)`, which calls the same
  `ResultProof.verifyAndExtract(proof, lastSuccess.resultHash)` as `add`. Gates unchanged
  (unordered round, caller contributed, one day after latest contribution, caller pays the
  shortfall). The redundant early `ProofTooLarge` precheck in `add` was dropped (the library
  enforces it; the whole transaction still reverts). ABI change: `docs/ABI.json`/`docs/DEPLOY.md`
  are outside this target's scope and still describe `recoverProof(bytes,uint256)` — owner of
  those files must update them.
- Tests: `test/proof/SemanticRecovery.t.sol` (new); RC-01/LC-01 tests in `test/audit-final`,
  `test/audit-lifecycle`, `test/audit-recheck` updated to the new semantics;
  `test/followup/FollowupRC01.t.sol` removed (it tested the removed lexical offset API);
  `test/rules-hostile` oversize-before-first-success now expects `UnexpectedProof`.
- Docs: `docs/PROOF.md`, `docs/DESIGN.md`.

## RC-01 — proposed fixed

Normal order and recovery are one code path. Regression:
`testFuzz_RC01_WhitespaceRecoverySelectsSemanticJobId` (space/tab/LF/CR, parent stays JOB across
an empty retry), `testFuzz_RecoveryAndNormalOrderSelectTheSameParent` (6 shapes: spaced, reordered,
nested arrays/objects, escaped key, escaped value, jobId-looking strings inside values/arrays —
both paths yield JOB and the Intake body names JOB), `test_EscapedKeyConflictIsDetected`,
`test_ConflictingIdsRevert`, `test_JobIdLookingStringsAreIgnored`.

## LC-01 — partially fixed, residual retained

Fixed: authentic large results (spaced or not) up to 32 KiB now order normally or via recovery
(`test_LC01_LargeWhitespaceProofOrders`, `test_LC01_OversizedResultOrders`,
`test_MaxSizeWhitespaceProofOrdersWithinGas`: 32 KiB proof add+order 8,538,319 gas;
`test_Check_MaxProofOrderGas` 7,667,018 gas; both under the 16,777,216 per-tx cap).

Unresolved, reproductions retained:
- `test_LC01_UnavailableRawBytesCannotBeReplacedByKnownJobId`,
  `test_LC01_UnavailableResultNeedsTheHashedBytes`: raw bytes unavailable.
- `test_LC01_ConflictingNestedJobIdStaysLocked`, `test_LC01_MissingJobIdStaysLocked`: no single
  semantic jobId.
- `test_LC01_OverCapResultStaysLocked`: > 32 KiB.

Exact conflict: the spec requires the next order to carry the raw result.json, checked against the
stored resultHash, with jobId found in it. Timeout, retry and skip apply only to a *failed round*,
which needs a request; an unordered round has none. Releasing these contributions would need
either (a) an order without the hash-checked proof (forbidden: arbitrary parent substitution /
breaks the required check), (b) treating the previous success as failed or inventing a callback
(forbidden), (c) a refund/abandon path or privileged escape (not in the spec; forbidden here).
A requester decision is needed to add any of these. Larger caps trade against gas (≈260 gas/byte).

## Checks run

- `sh tools/forge-test.sh` → exit 0, 271 passed, 0 failed, 0 skipped.
- `forge build --sizes` → Changeme runtime 24,484 B, margin 92 B (was 41).
- Callback gas unchanged: cold onResult with Intake complete 187,645 (< 200,000); onResult max
  158,805; onFailure max 63,130.
- `forge fmt --check` on changed files → exit 0 (repo-wide check reports pre-existing diffs in
  files outside this scope, e.g. test/version, test/intake, test/mocks, test/body).
