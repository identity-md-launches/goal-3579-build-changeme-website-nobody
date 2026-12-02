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

## Final independent review — superseding dispositions

Reviewed revision `e6a77cfa394f6e7eeb4152410ada4eaa8949d933`; sourceHash
`811385172aa89f875df95590d22c2068ba36100bb17849f71b29957155f42730`.
The table above is the historical recheck record, not the latest release disposition.
Original reports/findings are preserved without edits. The final review and its new
reproductions are [REPORT](final/REPORT.md), [findings](final/findings.json), and
[AuditFinal.t.sol](../test/audit-final/AuditFinal.t.sol).

| ID | Final disposition | Independently rerun evidence / remaining work |
| --- | --- | --- |
| Money review | No original finding | Exact-integrated-source full suite: 275 passes, including payment conservation, prices, approvals and rollback. |
| LC-01 | **OPEN, High; reopened** | Compact recovery fixtures pass, but hash-bound recovery restores the unavailable-bytes lock. New oversized/spaced-jobId test cannot order/recover/retry/skip after a year. Resolve liveness without losing proof binding. |
| LC-02 | **OPEN, Low residual** | Cold callback/embedded runtime tests pass at required stipend; low-stipend loss remains unreplayable. Gas optimization is confirmed, not a waiver of external delivery control. |
| LC-03 | **RESOLVED by explicit rule conformance** | Goal explicitly limits late callbacks to before retry/skip. Both event orderings retested. This is not accepted-risk closure and adds no access restriction. |
| LC-04 | **OPEN, Low residual** | Uncompleted-live-request check passes; already-completed/undelivered live-request misbinding still reproduced by audit-recheck test. |
| LC-05 | **RESOLVED** | Success/retry failure-field and retry URI cleanup regressions pass. |
| LC-06 | **RESOLVED** | Pre-success proof reports UnexpectedProof; regression passes. |
| LC-07 | **RESOLVED** | Failed add reports RoundFailed; regression passes. |
| LC-08 | **OPEN, Informational external compatibility** | Temporary override and pre-success named IPFS conform in code, but live hosted-parent body is rejected with invalid_input. Earlier accepted-as-specified wording is not a release waiver. |
| LC-09 | **RESOLVED** | One-based slots, invalid boundaries and card/event/message alignment pass. |
| LC-10 | **OPEN, Medium** | Existing create-image job.open receipt passes; real build-website proof retrieval and contract-owned paid continuation remain unverified. |
| CONFORMANCE-001 | **OPEN, Medium external** | Exact ENS resolver is still zero at mainnet block 26,539,793. No live CID/cards/publication-timing evidence. Mock ENS/bounds/save tests pass. |
| REPAIR-SIZE | **RESOLVED for this sourceHash** | Runtime 24,535 bytes, 41-byte EIP-170 margin; initcode 25,011. New repairs require a new size check. |
| RC-01 | **OPEN, Medium; follow-up incomplete** | Authentic usable proof with whitespace after jobId's colon lets recovery pick parentJobId instead. Fuzz reproduction passes for space/tab/LF/CR; selected parent persists on empty retry. Compact positive/negative control passes. |
| FINAL-SITE-01 | **OPEN, High; new** | No frontend implementation/browser suite in reviewed tree. changeme.imd.site and made-by-chat.imd.site return 404. All site/wallet/frame UX requirements remain unverified. |

**Readiness: BLOCKED.** Eight open IDs: LC-01, LC-02, LC-04, LC-08, LC-10,
CONFORMANCE-001, RC-01, FINAL-SITE-01. All severities and unverified requirements
block readiness. No accepted-risk waivers. Completing the audit target or passing
the report schema checker does not authorize deployment. Keep the original goal binding.

## E4 final review — superseding dispositions

Revision `2483a92a88c9489417adc2ecfeb9e9fd15d48e62`, sourceHash
`45455d738dc3859a230c64b8218889f4f61a00acecfd9c53172021b140f4b7b7`.
[Report](e4/final/REPORT.md) and [machine-readable findings](e4/final/findings.json).

| ID | E4 disposition | Retest and remaining evidence |
| --- | --- | --- |
| LC-01 | **Open** | Shared bounded parser works. Unavailable or unsupported exact proof can still strand existing contributions. |
| LC-02 | **Open** | Cold embedded-runtime delivery at 200,000 passes. One-shot delivery and mutable stipend remain. |
| LC-03 | Resolved | Late replies before supersession count as specified. Boundary tests pass. |
| LC-04 | **Open** | Existing residual regression passes. Intake success association remains unbound. |
| LC-05 | Resolved | Failure-field cleanup regressions pass. |
| LC-06 | Resolved | Unexpected pre-success proof rejected. |
| LC-07 | Resolved | Failed-round add guard passes. |
| LC-08 | **Open** | Fresh unpaid checker blocks the exact hosted-parent pre-success body. |
| LC-09 | Resolved | Card, event and message slots align. |
| LC-10 | **Open** | Real raw build-website fixture matches its receipt and parses locally. Contract-owned paid continuation and browser proof attachment remain unverified. |
| CONFORMANCE-001 | **Open** | Cold local ENS read passes. Exact mainnet name still has zero owner/resolver at block 26,540,574. Publication evidence outstanding. |
| REPAIR-SIZE | Resolved at this source hash | Rebuilt artifact is 24,528 B runtime, 25,004 B initcode. |
| RC-01 | Resolved | Shared hash-bound semantic parser confirmed with normal and delayed-path agreement. |
| FINAL-SITE-01 | **Open** | Both public hosts returned 404, and browser/wallet cases remain pending. |
| E4P-01 | **Open** | Misattribution prevention permanently disables future CID capture after an overtaken unsaved success. |
| E4P-02 | **Open** | Compiled proof recovery signature differs from exported ABI and deployment instructions. |
| E4P-03 | Resolved | Replacement embedded-Intake regression coverage exists and was rerun. |

Release readiness remains blocked. Predeployment and first-paid-round evidence remain outstanding.
