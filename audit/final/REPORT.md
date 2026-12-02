# Final independent security and conformance review

**NOT READY FOR DEPLOYMENT.** The review deliverable is complete; the goal is not.
There are eight open finding IDs, including a reproduced recovery-parent bypass,
a reopened proof-availability lock, and an absent website. Passing tests below include
reproductions of defects; they are not a safety certificate. No severity is waived.

| Review identity | Value |
| --- | --- |
| Target | changeme-recovery-e3 / audit-final |
| Reviewed revision | `e6a77cfa394f6e7eeb4152410ada4eaa8949d933` |
| Exact sourceHash | `811385172aa89f875df95590d22c2068ba36100bb17849f71b29957155f42730` |
| Hash method | `changeme-source-v1`, as defined in tools/README.md; 62 tracked source/configuration/compiler/library blobs; all checkout bytes match |
| Reviewer | Separate final-review assistant session; authored none of the implementation, repair, follow-up or earlier audit tests/reports |
| Independence limit | Independence is by task/session separation. This review cannot independently attest human/personnel identity from repository evidence. |
| Build settings | Repository defaults, pinned tools/solc/solc-linux-amd64-v0.8.28, optimizer 200, Cancun; no production configuration changes |

The batch board was read before source inspection. It identified followup as landed at this
revision and handoff as waiting for this audit. This review changes only audit evidence,
the appended ledger, and tests under test/audit-final. It does not implement repairs, submit
paid jobs, or deploy. Original finding reports and their historical dispositions remain intact.

## Findings requiring resolution

| ID | Severity | Final disposition and evidence |
| --- | --- | --- |
| RC-01 | Medium | **Open, repair incomplete.** At src/Changeme.sol:155-164 recovery recognizes only compact byte sequences. A valid proof `{"jobId": "A","parentJobId":"B"}` parses to A on the normal path, but a contributor can recover from B after the quiet-day gate. A, B are valid UUID values in the reproduction. The result hash is correct; only parent selection differs. The wrong parent becomes the original parent and survives an empty retry. `testFuzz_RC01_WhitespaceLetsRecoveryChooseDifferentParent` passes for space, tab, LF and CR. This disproves the follow-up claim that every usable proof yields the normal path's parent. |
| LC-01 | High | **Reopened.** Hash binding restores the unavailable-bytes deadlock. In addition, a valid JSON result over 16 KiB whose only UUID is a spaced `jobId` is refused by normal ordering (size cap) and recovery (compact framing). An unordered round cannot time out, retry or skip, even after a year; its contribution remains locked. Two new final-review tests demonstrate these states. Compact conflicting/missing-key/oversized fixtures still recover, but those partial successes do not close this finding. |
| LC-02 | Low | **Open residual.** Callback storage optimization passes the required 200,000 stipend and even the embedded Intake-runtime 150,000 case. Intake can still lower its stipend and completes only once; an undelivered success cannot be replayed. The low-stipend reproduction and timeout fallback still pass. This dependency is not waived. |
| LC-04 | Low | **Open residual.** Completion-flag checking rejects success arguments naming an uncompleted live request. It still accepts a writer's mismatched arguments once that live request completed without delivery. `test_RC_LC04ResidualAfterUndeliveredLiveCompletion` reproduces this. The externally controlled writer remains a release blocker under the assignment's no-waiver rule. |
| LC-08 | Informational | **Open external compatibility, code conforms.** Explicit retry parents are temporary and use the required named IPFS value before first success. However, the actual checker rejects the hosted-parent variant with `invalid_input`, requiring `ipfs:true`, contrary to the required pre-success body. Prior “accepted as specified” wording is not a release waiver. The service/goal compatibility and eventual contract's authorization must be established. |
| LC-10 | Medium | **Open validation gap.** The existing create-image job.open receipt regression passes. It is not a build-website receipt, proof fetch by the website, or a paid continuation owned by the eventual contract. Those integration requirements remain unverified. |
| CONFORMANCE-001 | Medium | **Open external.** At mainnet block 26,539,793, the exact ENS node resolves to the zero address. Mock publication/save tests pass, but no live contenthash, per-round screenshot, or CID attribution is established. Current contenthash alone does not authenticate publication timing; delayed/missed saves need end-to-end evidence. |
| FINAL-SITE-01 | High | **Open missing deliverable.** No static site implementation or wallet/browser suite is present in the reviewed tree. GETs to changeme.imd.site and made-by-chat.imd.site both returned 404, title “No such site”; fivewords.imd.site returned 200. The frame isolation/origin restriction, user-click navigation, color/style, bar/history/chat, exact approvals/proof attachment and build/retry/skip UI are unverified. SourceHash covers the contract inputs, not a nonexistent website. |

For RC-01, preserve the normal parser's selected `jobId` for every normally usable proof;
do not infer member identity from a whitespace-sensitive substring. For LC-01, resolve
oversized/spaced proofs without losing hash binding, and provide an explicit conforming
liveness design for unavailable raw results. Arbitrary unbound parents would recreate
the original RC-01. Any production change needs a new sourceHash review, complete checks,
and bytecode-size verification: the present runtime has only 41 bytes of EIP-170 margin.

## Independent retest of prior changes

Every existing test was rerun against the exact integrated source, including all repair
and follow-up regressions. The four newly authored tests challenge the repair's stated
guarantees independently of its authors' fixtures. See findings.json for individual
reproduction commands and evidence.

| Change / original finding | Independent result |
| --- | --- |
| Callback duplicate/stale-answer protection and request-ID validation | Callback and hostile suites pass; duplicate callbacks cannot roll back the success cursor; zero/reused IDs revert atomically. |
| Timeout recording, one-day retry and two-day silent skip; reentrancy during replacement | Recovery, callback and hostile suites pass, including exact boundaries, both callback orders and hostile service hooks. |
| LC-01 recovery and RC-01 follow-up hash binding | Existing 8 follow-up tests and recovery fixtures pass; new tests prove the two unresolved defects above. Closure rejected. |
| LC-02 packed URI and gas reduction | Cold, clipped success measurements pass; low-stipend delivery loss remains open. |
| LC-03 eligible skip/retry wins over later success | **Resolved by explicit goal conformance**, not accepted risk: the goal says “a late one counts until a retry or skip.” Tests exercise both transaction orderings and preserve this rule. No narrower access restriction is invented. |
| LC-04 Intake completion check | Premature cross-request success rejected; already-completed residual remains open. |
| LC-05 failure-field cleanup | **Resolved.** Success clears failedAt/status; retry clears status/reason/URI. Lifecycle and callback regressions pass. |
| LC-06 pre-success proof error | **Resolved.** `UnexpectedProof` regression passes. |
| LC-07 failed-round error | **Resolved.** `RoundFailed` regression passes. |
| LC-08 override not retained | Correct code behavior confirmed, but checker compatibility remains open as above. |
| LC-09 one-based slots | **Resolved.** Slot zero/unfilled slot reject; event/card/message alignment tests pass. |
| REPAIR-SIZE and parser/CID/SVG size refactors | **Resolved for this sourceHash.** Runtime 24,535 bytes, initcode 25,011; proof (19), CID/version (44) and cards (18) tests pass. No deployment-size waiver used. |
| Prior money audit (zero findings) | Payment, price changes, rounding, top-up, exact approval, retry payment, rollback and hostile conservation tests pass. Rounding/price-drop surplus remains in the immutable contract as documented; no refund or withdrawal rule was added. |

## Complete rule coverage and its limits

| Goal rule group | Evidence / result |
| --- | --- |
| Fixed IMD/Intake; current action quote; ERC-721 changeme/CHANGE; no owner, proxy, pause, ERC-20, pool or royalties | Intake ABI/runtime/interface, cards, hostile tests and direct source review pass. No administrative entry point or delegatecall found in the reviewed application. External Intake/ENS control is not equivalent to an owner in Changeme, and is not silently treated as safe. |
| 1–80-byte alphabet, one wallet/round, pending lock, fifth/push top-up, unlimited ongoing minting | rules-add 15, engine 3, cards 18, hostile 15 tests pass; all 256 byte values and 130 cards/26 rounds exercised. No user-configurable supply cap. |
| Open/continue action, IPFS forms, raw hash/jobId, retry full price and temporary parent | body 16, proof 19, recovery 9 and audit tests pass for their asserted behavior. RC-01, LC-01, LC-08 and LC-10 prevent full conformance. |
| Exact compact objective, bracketed messages, round screenshot path | Byte-exact fixtures and max-size/escaping/body tests pass; six live checker envelopes retested. The hosted-parent rejection is reported rather than counted as success. Checker acceptance does not prove job execution or requester authorization. |
| Intake-only known callbacks, zero hash failure, URI clipping, gas cap, timeout/late-result semantics | callbacks 21 plus lifecycle 17/recheck 6 and embedded Intake runtime tests pass. No proof parsing or ENS resolution in callbacks. LC-02/LC-04 residuals remain. |
| ENS 60,000 read budget; nonblocking order/save; last-success selection and historical cards | version/CID 44 plus hostile and conformance suites pass: malformed/oversized returndata, gas-burning resolver, absent registry, low gas, write-once history and metadata fallback. This is the ENS read budget, not a claim that the entire save including storage costs 60,000. Live publication remains blocked. |
| Static frontend, frame/browser isolation, history, wallet and build-state UX; screenshot fidelity | **Unverified/missing** under FINAL-SITE-01, CONFORMANCE-001 and LC-10. No browser or wallet end-to-end result is claimed. |

## Commands and outcomes

All exits below are 0 except the explicitly listed historical-diff attempt. Test evidence
is in evidence/; timing and absolute checkout prefixes are omitted from saved diagnostics.
Compiler lint warnings did not fail the build and are retained where relevant.

| Command | Outcome |
| --- | --- |
| `python3 audit/final/verify-source.py` | Exact revision/hash above; 62 blobs, zero checkout byte mismatches. |
| `sh tools/forge-test.sh` before final tests | 271 passed, 0 failed, 0 skipped. |
| `sh tools/forge-test.sh --match-path 'test/audit-final/*.t.sol'` | 4 passed, including the fuzzed parent bypass and two lock reproductions. |
| `sh tools/forge-test.sh` after final tests | **275 passed, 0 failed, 0 skipped**, all 18 suites. |
| `sh tools/forge-test.sh --match-path 'test/rules-callbacks/*.t.sol'` | 21 passed. |
| `sh tools/forge-test.sh --match-path 'test/version/*.t.sol'` | 44 passed. |
| `sh tools/forge-test.sh --match-path 'test/body/*.t.sol'` | 16 passed. |
| `forge test --offline --use tools/solc/solc-linux-amd64-v0.8.28 --match-path test/audit-lifecycle/AuditLifecycle.t.sol --match-test Check -vv` | 3 passed; minimum delivering stipend search 135,156; cold 128-byte result including Intake complete 187,623; 16 KiB proof order 4,151,911 gas. |
| `forge build --offline --use tools/solc/solc-linux-amd64-v0.8.28 --sizes src/Changeme.sol` | Runtime 24,535 / 24,576; initcode 25,011 / 49,152. |
| `python3 audit/final/check-bodies.py` | Six HTTP 200 responses; five zero-blocker responses; hosted-parent case has one invalid_input blocker. Script asserts this matrix, not readiness. |
| `cast block-number --rpc-url https://ethereum-rpc.publicnode.com` | Selected snapshot block 26,539,793. |
| `cast call --block 26539793 --rpc-url https://ethereum-rpc.publicnode.com 0x00000000000C2E074eC69A0dFb2997BA6C7d2e1e 'resolver(bytes32)(address)' 0xc6b13660620ed6a877c2494c7be2cdfdd507666f344d3c004656e51cb7fe5fc8` | Zero resolver. |
| `cast call --block 26539793 --rpc-url https://ethereum-rpc.publicnode.com 0xa43e6f75ee006411f79ac1c84120606c2330de82 'callbackGas()(uint64)'` | 200,000. |
| `python3 audit/final/check-sites.py` | 404 / 404 / 200; evidence/site-probes.json records response sizes/digests/titles. No browser conformance inferred. |
| `forge fmt --check test/audit-final/AuditFinal.t.sol` | Pass. |
| `git diff --check` | Pass. |
| `node tools/check-audit.mjs audit/final/findings.json` | Pass; structure validation only, accepts open findings. |
| `git diff 4ebe7bd1418618c1dfaf6b66790f82bb8b20a45d HEAD -- src/Changeme.sol src/proof/ResultProof.sol src/version/VersionCids.sol src/version/CidCodec.sol src/cards/ChangemeCards.sol src/body/OrderBody.sol` | Exit 128: historical objects unavailable to that comparison. Final files, hash, historical audit records and all current regressions were reviewed directly instead; no claim of a complete historical diff. |

## Release gate

The authoritative current dispositions are findings.json and the final-review appendix
in audit/LEDGER.md. Resolve **all eight open IDs**, implement and verify the missing site,
and rerun independent review on the resulting source revision. No accepted-risk waiver,
local passing suite, or schema-check success authorizes deployment with these findings.
The original goal—including the site, immutable contract, proof binding and every paid
message/build rule—remains binding.
