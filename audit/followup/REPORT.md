# Changeme follow-up repair

| Item | Value |
| --- | --- |
| Batch target | `changeme-recovery-e3 / followup` |
| Starting revision | `b96cdc5cf7a1516d3a93eb0c299713408421b2c0` (recheck reviewed `acb3989`, sourceHash `bb14ea38…21af0`) |
| Repaired sourceHash | `811385172aa89f875df95590d22c2068ba36100bb17849f71b29957155f42730` (`changeme-source-v1` procedure from `tools/README.md`, applied to the working-tree bytes of the same tracked entries) |
| Toolchain | forge 1.8.3, vendored solc 0.8.28, repository `foundry.toml`, no overrides |

This is a repair, not a review. It changes no audit verdict and claims no closure. The original
findings stay in [recheck](../recheck/findings.json) and the [ledger](../LEDGER.md). The next
independent review decides whether each item is closed. This target deployed nothing and sent no
paid request.

## Scope

The [recheck](../recheck/REPORT.md) and [ledger](../LEDGER.md) leave five rows open: RC-01,
LC-10 and CONFORMANCE-001 (Medium), plus the LC-02 and LC-04 residuals (Low). RC-01 is the only
one with a code defect in this repository. The others depend on external state or on trust in
Intake, which an immutable client cannot change. They are listed under [Unresolved](#unresolved).

## ID to fix and regression tests

| ID | Fix | Regression tests | Status after this target |
| --- | --- | --- | --- |
| RC-01 (Medium) | `src/Changeme.sol` `recoverProof(bytes proof, uint256 at)` replaces `recoverProof(bytes parent)`. After the unchanged gates (round unordered, caller contributed, one quiet day), `proof` must hash to the last success's `resultHash`. `at` must point to a 36-byte string value framed as `":"<id>"` with `at >= 9`. If the proof has any compact `"jobId":"` member, the value must be one of them. Any failure reverts `InvalidProof`. `OrderBody` still rejects a non-UUID value. The parent therefore always comes from the hashed result.json, which is the goal's rule ("find jobId anywhere in it"). A usable proof yields only the same parent as a normal order. No caller can name a foreign job. | `test/followup/FollowupRC01.t.sol` (8 tests): `test_FU_RC01_UsableProofOnlyYieldsItsJobId`, `test_FU_RC01_RecoveryMatchesNormalOrderBody`, `test_FU_RC01_ConflictingProofRecoversOnlyFromItsJobIds`, `test_FU_RC01_MissingJobIdKeyUsesAHashedMemberValue`, `test_FU_RC01_FramingAndBounds`, `test_FU_RC01_NonUuidValueIsRejectedByTheEncoder`, `test_FU_RC01_GatesStillApply`, `test_FU_RC01_OversizedProofScanIsBounded`. The recheck reproduction `test_RC01_RecoveryOverridesUsableProofAndIsStored` became `test_RC01_RecoveryParentIsBoundToTheHashedProof`. It runs the same scenario, asserts the foreign id is refused, and checks that the proof's jobId is ordered and repeated by an empty retry. | Repaired, pending independent retest |
| LC-01 (High, resolved by repair) | Recovery now needs the hashed bytes. Conflicting, missing-key, oversized and malformed results stay recoverable. | `test_LC01_ConflictingNestedJobIdCanRecover`, `test_LC01_MissingJobIdCanRecover` and `test_LC01_OversizedResultCanRecover` now pass the proof and offset. They also assert an empty proof and an off-by-one offset are refused. `test_LC01_NormalProofOrderRemainsAvailableAfterRecoveryOpens` keeps its assertion. `test_LC01_UnavailableResultCanRecover` became `test_LC01_UnavailableResultNeedsTheHashedBytes`. It asserts that an empty or forged proof is refused and that the real bytes recover. | **Trade-off for review:** a result whose raw bytes nobody can supply locks the round again, as before LC-01's repair. The same applies to a result whose only jobId is written with whitespace (`"jobId": "…"`). The bytes are Intake's published result at the stored URI. The pinned mainnet receipt is compact and has a top-level `"jobId":"`. |
| LC-02, LC-03, LC-04, LC-05..LC-09, REPAIR-SIZE | No change | Every existing test kept and passing. The size guard `test_RuntimeFitsMainnetCodeSizeLimit` passes with a 41 B margin. | Unchanged |
| LC-10, CONFORMANCE-001 | No change possible in code | Existing tests pass | Unchanged, open (external) |

### Design notes for the reviewer

- With a conflicting proof (two different `jobId` members), the caller picks one of the two
  values. Both come from Intake's own result, but only one is the job's own id. With no compact
  `jobId` member, any framed UUID member value of the hashed proof is accepted, for example the
  `job_id` spelling.
- The `"jobId":"` scan runs only when the chosen value is not a jobId member. Copying, hashing and
  scanning cost about 100 gas per proof byte. A refused 40,000-byte proof used 4,063,386 gas.
- The recovery body is byte-identical to the earlier one for the same parent. The LC-01 body
  keccak assertion (`0x2a6ccc6f…fd9f`) still passes, so `audit/repairs/recovery.input.json`
  needs no new receipt. No other body changed.

## Checks

| Command | Outcome |
| --- | --- |
| `sh tools/forge-test.sh` (starting tree, per recheck) | exit 0, 263 passed |
| `sh tools/forge-test.sh` (final) | exit 0, **271 passed, 0 failed, 0 skipped** (263 plus 8 follow-up tests) |
| `sh tools/forge-test.sh --match-path 'test/followup/*.t.sol'` | exit 0, 8 passed |
| `forge build --offline --use tools/solc/solc-linux-amd64-v0.8.28 --sizes src/Changeme.sol` | Runtime 24,535 B, a 41 B margin to EIP-170. Initcode 25,011 B. The first versions of the fix were 374 B and 51 B over the limit. The checks were moved into one assembly block to fit. |
| `forge test … --match-path test/audit-lifecycle/AuditLifecycle.t.sol --match-test Check -vv` | Stipend 135,156. Cold onResult including complete 187,623 (under 200k). Order with a 16 KiB proof 4,151,911. |
| `forge test … --match-path test/followup/FollowupRC01.t.sol --match-test Oversized -vv` | Refused 40 KB recovery: 4,063,386 gas |
| `forge fmt --check` on the four changed Solidity files and `git diff --check` | exit 0 |
| `curl -sS -H 'Content-Type: application/json' --data-binary @audit/repairs/recovery.input.json https://api.imd.fun/requests/check` | HTTP 200, `blockers: []`, action `job.continue` |

## Unresolved

All of these keep deployment blocked until an independent review decides them.

- **RC-01**: repaired here, not yet independently retested. The unavailable-bytes trade-off above
  needs review or requester acceptance.
- **LC-10** (Medium, open): no real `build-website` result or paid continuation has been checked.
  This needs a live Intake job.
- **CONFORMANCE-001** (Medium, open, external): the ENS resolver for `made-by-chat.identitymd.eth`
  is still unset, according to the recheck at block 26,539,720. This needs the name owner to
  publish a contenthash.
- **LC-02** (Low, residual): Intake delivers once, and its owner sets `callbackGas`. An immutable
  client cannot add replay.
- **LC-04** (Low, residual): success arguments are only as trustworthy as the Intake writer.
- Release checks from the [repair report](../repairs/REPORT.md#remaining-release-checks):
  end-to-end site and wallet flow, ENS publication, and a real build-website proof fetch.
