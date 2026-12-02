# E4 release handoff

**Handoff complete; release blocked.** No contract deployment, paid order, publication or finding
waiver was performed. This report establishes completion of the handoff work only. The original
changeme contract and website goal remains binding, including all severities of open findings,
independent review, immutable source, site acceptance and publication requirements.

## Inputs and source boundary

Read the batch board before implementation via its public API (the browser tool failed to open
it; the direct HTTP GET succeeded). It showed eleven prerequisites landed, handoff working and
gate-review waiting. Final-review landed at `29697233492254a0e276a2961e2521652cc43870`.
The authoritative verdict is `audit/e4/final/findings.json`, with 13 recorded checks, 17 findings,
and reviewed revision `2483a92a88c9489417adc2ecfeb9e9fd15d48e62`.

The recomputed `changeme-source-v1` is
`45455d738dc3859a230c64b8218889f4f61a00acecfd9c53172021b140f4b7b7`.
It covers the tracked source, dependencies, compiler and build settings under `src`, `lib`,
`foundry.toml`, `remappings.txt`, `tools/solc`. Source diff against the reviewed revision is empty.
No source, tests outside release-gate, historical audit, dependency or build configuration changed.
The gate compares both Git blobs and actual checkout bytes/modes, and rejects additional source
files, including ignored ones. This avoids approving HEAD while compiling modified source.

The final review describes session-level independence; personnel identity and human sign-off
remain unverified. This implementation does not upgrade that claim. It retains all historical
findings and leaves the independent verdict untouched.

## Deliverables

- `tools/check-release.mjs`: e4 verdict and receipt evaluation; explicit strict mode; isolated
  evaluation entry point used by regressions. The CLI has no root/runner override, test bypass,
  evidence swap or finding waiver. Unknown flags fail.
- `docs/ABI.json`: regenerated from the compiled Changeme artifact. The only ABI delta removes
  obsolete `uint256 at` from `recoverProof`; its actual signature is `recoverProof(bytes)`.
- `docs/DEPLOY.md`: binding blocked status, exit semantics, exact fee formulas, wallet allowance
  recipient, raw-proof bounds/authentication, recovery eligibility/timing, retry/skip boundaries,
  CID limitations, separate outer and inner domains and truthful initial collection state.
- `test/release-gate/check.mjs`: synthetic mutation tests plus real CLI integration. All synthetic
  files are created in a temporary child of `test/scratch` and removed before invoking the real
  contract suite. Real audit evidence is never mutated.
- This report and adjacent `tests.txt`, `gate-tests.txt`, `release-report.json`,
  `strict-report.json`: reviewable execution evidence. The named result JSON is delivered under
  the assignment's `artifacts/goal/batches/changeme-remediation-e4/items/handoff/` path, untracked.

## Exit semantics and evaluation safeguards

Reporting mode exits 0 after a completed evaluation even if releaseReady is false. Strict mode
exits 1 on a completed blocked evaluation and 0 only on readiness. Both modes exit 2 on an
incomplete/error evaluation. Passing the regression suite means the gate behaves as tested;
it never means deployment is authorized.

The gate requires the independent e4 readiness flags, no open finding, historical ID retention,
consistent optional unresolved/deployment fields, and no unverified requirement. It validates
final report pins and ancestry. Audit evidence and execution inputs are compared to final-review
landing commit `29697233492254a0e276a2961e2521652cc43870`; reviewed tests are also checked for
changes, with only handoff regressions and scratch excluded. A subsequent independent verdict
requires a reviewed gate update; changing an evidence Boolean cannot bless a release.

The full pinned test runner must succeed with nonzero passes and zero failures/skips. Each of
the four required rule tables must exist and contain rows; every cited test must both exist and
appear in actual successful execution. Explicit failed/skipped result columns block; two-column
rule tables use execution results. Runner nonzero exit blocks even with an apparently passing
summary. Artifacts must have valid nonempty bytecode, legal size, no linking requirements, the
expected constructor and deploy script shape, and exact ABI equality.

All thirteen required body variants must occur once in both emission and final recheck evidence.
The gate checks canonical scoped file paths, body/input hashes, exact compact envelope bytes,
response digest, endpoint, emission exit status, HTTP status and response blockers. The
`override-before-success-hosted` receipt is HTTP 200 with a policy rejection. This remains a
blocker, not an expected-success exception. Empty, missing, duplicated, stale, malformed or
rejected evidence cannot pass strict mode. Stored checker acceptance does not prove paid service
authorization or output publication.

`milestones.site` reports artifact existence and pending case IDs. `milestones.publication`
reports first-paid-round verification and associated unresolved IDs separately. A site spec is
not an implementation. No `dist/index.html` was created, and all 18 site cases remain pending.
The final review's public HTTP/ENS observations are historical evidence; this handoff does not
claim to have freshly retested publication or fulfilled any public milestone.

## Findings and remaining work

| ID | Disposition at handoff |
| --- | --- |
| LC-01 | Open: unavailable/unsupported authenticated proof can strand unordered paid messages. Recovery uses the same parser; it is no bypass. |
| LC-02 | Open: fixed Intake delivery can be lost without replay; full-price retry buys another attempt. |
| LC-04 | Open: upstream success-payload association remains unbound. |
| LC-08 | Open: named-IPFS pre-success hosted-parent continuation is rejected by the service. |
| LC-10 | Open: genuine contract-owned paid continuation and deployed browser byte-exact proof attachment remain unverified. |
| CONFORMANCE-001 | Open: exact-name ENS/CID publication, attribution and screenshot availability remain unverified. |
| FINAL-SITE-01 | Open: no delivered static shell; 18 browser/wallet/publication acceptance cases pending. |
| E4P-01 | Open: permanent ambiguity latch can prevent later CID capture and leave cards on SVG. |
| E4P-02 | Correction implemented in ABI/docs; still open in independent verdict, pending gate-review confirmation. |

RC-01 and E4P-03 remain resolved in the e4 verdict. Earlier findings and reports are preserved.
Do not reinterpret resolved parser divergence as resolution of LC-01 availability.

An additional gate observation, **HANDOFF-RULES-01**, is unresolved: the out-of-scope hostile
coverage table cites `test_FailingEnsReadsLeaveOrderLiveAndSaveAvailable` at
`test/rules-hostile/RULES.md:7` and `:10`, and
`test_SaveDoesNotBackfillAnOlderSuccessfulRound` at `:10`. Neither function exists or executes.
The current file has `test_FailingEnsReadsLeaveOrderLive` at
`test/rules-hostile/ChangemeHostile.t.sol:368`; substituting a name without rechecking the rule's
changed CID semantics would be misleading. The owner of contract rule evidence must reconcile
these citations against the reviewed behavior, then obtain review. The gate deliberately blocks
these stale citations even though all 288 executable tests pass. This handoff does not change
that table or silently drop those rules. The observation is additional to, and does not rewrite,
the nine independent open IDs.

## Verification

| Command / inspection | Outcome |
| --- | --- |
| `sh tools/forge-test.sh` | Exit 0; 288 passed, 0 failed, 0 skipped. Full output: `tests.txt`. |
| `node test/release-gate/check.mjs` | Exit 0; 48 checks passed. Includes real reporting exit 0 and strict exit 1. Output: `gate-tests.txt`. |
| `node tools/check-release.mjs` | Exit 0; releaseReady false; matching e4 sourceHash; ABI identical. `release-report.json`. |
| `node tools/check-release.mjs --strict` | Exit 1 as required; releaseReady false; same blockers. `strict-report.json`. |
| `node tools/check-audit.mjs audit/e4/final/findings.json` | Exit 0; 13 checks, 17 findings; structure validation only. |
| Node comparison of `docs/ABI.json` with `out/Changeme.sol/Changeme.json` | Identical; exactly one recoverProof with one bytes input; runtime 24,528 B, initcode 25,004 B. |
| `git diff 2483a92a88c9489417adc2ecfeb9e9fd15d48e62 -- src lib foundry.toml remappings.txt tools/solc` | Exit 0, empty output; reviewed source unchanged. |
| `git diff --check` | Exit 0. |

Regressions independently exercise a fully ready synthetic case; informational open finding;
contradictory/missing verdict fields; missing historical finding; unverified requirements;
source hash, checkout bytes, staged/untracked/ignored source and review ancestry; changed audit
or contract-test evidence; missing/malformed/rejected review; failed/skipped/zero/unparseable
suite and nonzero runner; absent/unexecuted rule tests; missing/empty tables and failed/skipped
rows; absent dist and pending site acceptance; missing/duplicate body variants; unexpected body
paths; stale input/response hashes; HTTP failure; known hosted-parent rejection; absent blockers;
ABI mismatch; runtime limit; malformed bytecode; reporting-mode false verdict and real CLI modes.

During test development, the first real-suite integration still had synthetic Solidity under
scratch; that correctly failed compilation. The harness now removes synthetic files before
real integration, and the final run passes. An initial ABI extraction ran before the asynchronous
build completed; regeneration after successful completion and exact equality checks passed.
These were handoff test orchestration issues, not source changes or audit waivers.

## Limits and next review

No live site, wallet/browser run, paid service lifecycle, deployment, or new independent finding
closure is claimed. The body checks consumed exact archived unpaid evidence and did not create
new requests. Tests for known limitations can pass while the release remains blocked.
Gate-review should independently inspect the strict path, fixture isolation, ABI/guidance delta,
source pin and remaining rule-evidence issue. Clearing the handoff report is not permission to
broadcast; every blocking finding and required milestone must be resolved without weakening the
original goal, and any source repair requires renewed independent review.
