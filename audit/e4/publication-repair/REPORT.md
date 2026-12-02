# E4 publication repair

The engine now keeps cards on SVG when a successor order overtakes an unsaved successful round and the mutable ENS record can no longer identify which round published. **CONFORMANCE-001 and LC-08 remain open.** No deployment, name reservation or paid order was made.

## Version attribution

The [publication evidence](../publication-evidence/REPORT.md) reproduced a previous round's delayed publication being stored as the newer round's CID. The preceding success had no ENS record at the next order, its CID appeared while the newer build ran, and a save after the newer callback wrote it permanently under the wrong round. Public IMD examples show ENS publication can follow recorded completion. The precedent is evidence of asynchronous publication, with the two-round Changeme schedule reproduced locally.

[Changeme](../../../src/Changeme.sol) tries its existing snapshot of the last successful round before calling Intake. If that successful round still has no CID, the engine closes automatic saves for that lineage. A reverted successor order rolls back this decision. While the snapshot window is open, both ordering and public save use the existing 60,000-gas read, failure isolation and write-once storage. Cards for saved rounds keep their IPFS paths. Cards without a stored CID keep their onchain SVG. Callbacks do no ENS work.

The regression covers publication during the successor build, after the successor callback, a second ENS update, both cards retaining their original SVG metadata, and the next order still going through. A separate regression covers a reverted order followed by a successful save of the prior round. Existing tests cover delayed publication before the next order, ordering-time and public-save success, skipped rounds, malformed and gas-burning ENS calls, immutable history, and card paths.

**Remaining attribution and availability gate.** A transient read failure or missing CID as a successor orders can permanently close saves, including for otherwise valid later publications. Once there is a gap, an unlabelled ENS change cannot identify its producing round. The guard prevents the demonstrated misattribution while leaving this history availability limitation. Correct and complete attribution needs an authenticated round-to-CID binding or a service guarantee making the publication and ordering lifecycle unambiguous. The guard does not establish that failed, timed-out, superseded or independently changed publications cannot interfere with an otherwise uninterrupted history. The exact-node made-by-chat resolver was absent in the archived mainnet observation at block 26,540,046. That pre-first-build state leaves both exact-name publication and real per-round screenshots unverified. No new ENS observation is claimed. [Pinned observation and public examples](../publication-evidence/REPORT.md)

## Order bodies and checker receipts

The evidence supports keeping the existing encoder. Twelve emitted bodies are byte-identical to their prior evidence, preserving the exact objective and required action/IPFS variants. A thirteenth receipt covers the actual delayed proof-recovery entry point and is byte-identical to the ordinary continuation for the same message, round and parent. The probe checks the actual Intake event's payer, request ID, callback, asset and amount and the registered failure selector. The proof uses archived public raw result bytes with a mocked callback hash association. Explicit overrides are attempt-local. Empty retries reproduce the original body byte-for-byte, even after intervening overrides.

All 13 unpaid checks returned HTTP 200 on 2026-12-02 UTC. Twelve had empty blocker arrays. The hosted-parent pre-success override returned `invalid_input` because `plain-page-test` retains its existing site name and requires `ipfs: true`. The engine still sends `ipfs:"made-by-chat"` for that variant. The checker identifies foreign payers for the examples and grants no paid continuation rights. LC-08 remains open for hosted-parent incompatibility and actual eligible parent availability. [Exact bodies and hashes](evidence/emitted-bodies.json) · [Checker receipts](evidence/request-checks.json)

## Checks

| Command | Outcome |
| --- | --- |
| `sh tools/forge-test.sh` | Exit 0. 272 passed, 0 failed, 0 skipped. |
| `python3 audit/e4/publication-repair/capture-bodies.py` | Exit 0. Three probes passed and captured 13 engine-emitted bodies. An initial probe incorrectly expected recovery's incremental top-up as the Intake request amount. The corrected probe asserts the full request price, including prior contributions. |
| `python3 audit/e4/publication-repair/check-requests.py` | Exit 0. 12 clear responses and one expected blocker. |
| `python3 audit/e4/publication-repair/verify-receipts.py` | Exit 0. All body, envelope and response SHA-256 links verified offline, with byte comparisons against the earlier evidence. |
| `forge test --offline --use tools/solc/solc-linux-amd64-v0.8.28 --match-test 'test_Check_.*(Gas\|Stipend)\|test_MaxSizeWhitespaceProofOrdersWithinGas\|test_RuntimeFitsMainnetCodeSizeLimit\|test_Read_ResolverBurnsAllGas\|test_Read_LowGasFailsHarmlessly' -vv` | Exit 0. Seven size and gas tests passed. Deployed runtime artifact is 24,528 bytes against the 24,576-byte limit. A 128-byte cold result took 187,645 gas including Intake completion, with a measured minimum delivery stipend of 135,253 gas. The two maximum-size proof orders measured 7,689,400 and 8,560,701 gas. |
| `git diff --check` | Exit 0. |

## Other release gates

- **LC-01:** Missing, unusable, or over-limit authenticated result bytes can still lock continuation. **RC-01** has a proposed fix from the proof target and remains subject to independent review. [Proof repair](../proof-repair/REPORT.md)
- **LC-02 and LC-04:** Intake controls its stipend and lacks replay for lost delivery. Its success arguments remain unbound to the selected completion. [Callback repair](../callback-repair/REPORT.md)
- **LC-10:** A real website proof format is evidenced. Actual contract-owned paid continuation and the deployed website's exact proof attachment remain unverified. [Website evidence](../website-evidence/REPORT.md)
- **FINAL-SITE-01 and release:** Site handoff, the exact-name static outer site and its transaction UI, independent review, and final release verification remain with the later batch targets. Real round-specific screenshots require a published round. The goal prohibits deployment with an open finding. [Audit ledger](../../LEDGER.md)
