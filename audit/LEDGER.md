# Audit ledger

Every finding across the reviews of `changeme`. Original text stays in each review's `findings.json`. This ledger appends dispositions only. Columns: id, severity, current source location, original review, repair, retest, remaining status.

Recheck revision `acb3989db327245c1bc938953294bde124358f2f`, sourceHash `bb14ea387ba2609af5890024003fd523754ed0f088e9670499cc130511221af0`.

| ID | Severity | Location (at acb3989) | Original review | Repair (acb3989) | Retest (audit/recheck) | Remaining status |
| --- | --- | --- | --- | --- | --- | --- |
| — | — | — | [money](money/findings.json) @4ebe7bd: 0 findings | None needed | Full suite 263/263 pass | No finding. Surplus is disclosed. |
| LC-01 | High | src/Changeme.sol:88-113,133-146 | [lifecycle](lifecycle/findings.json) @4ebe7bd: open | Added `recoverProof` after one quiet day | Pass: `test_LC01_*`, `test_RC_RecoveryGuards` | **Resolved**, introduces RC-01 |
| LC-02 | Low | src/Changeme.sol:177-204,331-341 | lifecycle: open | Packed URI words; stipend 135,253 | Pass at 200k cold with a cut URI | **Open (residual)**: no replay, owner-set callbackGas |
| LC-03 | Low | src/Changeme.sol:148-169,177-183 | lifecycle: open | Kept as specified | Pass: `test_LC03_*`, `test_RC_LateSuccessAfterSkipIgnored` | **Accepted as specified** |
| LC-04 | Low | src/Changeme.sol:184-187 | lifecycle: open | Intake completion check | Fix passes; residual reproduced in `test_RC_LC04ResidualAfterUndeliveredLiveCompletion` | **Open (residual)**: relies on trust in the Intake writer |
| LC-05 | Info | src/Changeme.sol:195-201,284-288 | lifecycle: open | Clear failure fields | Pass | **Resolved** |
| LC-06 | Info | src/Changeme.sol:100 | lifecycle: open | `UnexpectedProof` | Pass | **Resolved** |
| LC-07 | Info | src/Changeme.sol:92 | lifecycle: open | `RoundFailed` | Pass | **Resolved** |
| LC-08 | Info | src/Changeme.sol:148-157 | lifecycle: open | Kept as specified | Pass. Checker blocks the hosted-parent case. | **Accepted as specified** |
| LC-09 | Info | src/Changeme.sol:410-415 | lifecycle: open | One-based slots | Pass | **Resolved** |
| LC-10 | Medium | src/proof/ResultProof.sol:33-42 | lifecycle: open | Mainnet job.open receipt pinned | Pass. No build-website receipt yet. | **Open** |
| CONFORMANCE-001 | Medium | src/version/VersionCids.sol:42-136; ENS | [conformance](conformance/findings.json) @4ebe7bd: open | Regression test only | ENS resolver still 0x0 @26,539,720 | **Open (external)** |
| REPAIR-SIZE | High (deployability) | src/Changeme.sol | Found by [repair](repairs/REPORT.md) | Size reductions | 24,293 B, 283 margin | **Resolved** |
| RC-01 | Medium | src/Changeme.sol:111,133-141,289-291 | New in [recheck](recheck/findings.json) | — | `test_RC01_RecoveryOverridesUsableProofAndIsStored` passes, reproducing the issue | **Open**: needs requester decision |

Deployment stays blocked while any row is Open.
