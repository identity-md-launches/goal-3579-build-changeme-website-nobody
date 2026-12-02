# E4 publication and continuation compatibility evidence

The report is complete. **LC-08 and CONFORMANCE-001 remain open. Deployment is not authorized.** The original immutable mainnet contract, exact names, named IPFS before first success, and prohibition on deployment with an open finding remain binding. No contract, service policy, site name, or goal requirement was changed.

Reviewed commit: `183f60ba8cee511c5163ad058d1a141c2dfce78a`. Source SHA-256: `811385172aa89f875df95590d22c2068ba36100bb17849f71b29957155f42730`, using `changeme-source-v1`. The [source manifest](evidence/source.json) covers 62 tracked source/dependency/compiler/configuration inputs and found no checkout byte mismatches. Configuration was read for attribution, never edited. [Source copies](evidence/reviewed-source/src/) retain the reviewed contract bytes if later workers repair production code. This worker wrote evidence and local probes, independently of the production implementation; this is a bounded compatibility review, not a fresh full security audit.

## What was checked

The [batch board](evidence/board-start.json) was read before repository investigation; the [refreshed board](evidence/board.json) is also retained. Publication repair belongs to `publication-fix`; proof, callback, site and release work remain with their named targets. Only this audit directory and the required result output are delivered. The original goal is retained in the [public goal response](evidence/goal.json).

During this review, website/Intake evidence, proof repair and the callback report landed; the board advanced to `e9dae185bbdccadcfb158ec754c64d9ce4e4677a`. Their [reports and relevant source](evidence/landed/) were read at that pinned commit. A [byte comparison](evidence/landed-comparison.json) confirms that the complete body encoder and version reader, plus engine `retry`, `save`, `onResult` and `_order`, are unchanged from the reviewed snapshot. The newer proof repair is not represented as unreviewed old behavior: it changes proof selection separately, and its disposition stays with that target. The 71 local regressions below were run on this worker's pinned starting tree, not falsely attributed to a full build of the newly landed tree.

Three local probes passed. They use the actual `Changeme` engine with local MockIntake/MockIMD, decode `Requested` events, assert the payer is Changeme and verify action, callback, asset, amount and failure selector. They capture 12 representative emitted request variants, including empty retries after intervening overrides and an open after skipping round 1. These are actual emitted bytes in a local EVM, **not mainnet orders**. The [probe template](EmissionProbe.sol.txt), [trace](evidence/emission-probe.txt), [body manifest](evidence/emitted-bodies.json), and [exact compact bodies](evidence/bodies/) are retained.

The continuation probe embeds the exact 815-byte [public result](evidence/hosted-result.json) from the evidenced hosted parent. Its callback and stored-hash association are mocked. It does not claim that Changeme received an authenticated Intake result from that public project. The proof remediation target owns production proof compatibility.

Every captured variant was POSTed to the free [request checker](https://api.imd.fun/requests/check), as `{action: <unversioned action>, input: <verbatim emitted object>}`. Five existing body fixtures and the existing recovery fixture were also rechecked. The [18-result index](evidence/request-checks.json) links exact request/response bytes; each `.meta.json` records URL, method, request hash, response hash, HTTP status, headers and UTC capture times. There were **16 zero-blocker responses and two rejected responses**, all HTTP 200. This confirms the observed matrix only: arbitrary future message objectives and paid authorization are not certified.

## LC-08: body compatibility and continuation ownership

### Fresh checker matrix

All rows below have one allowed message, `blue background.`, and the engine's complete original objective. `H` is hosted head `4c4b6b52-15da-498c-8548-54561a2a340f`; `U` is unhosted head `6c283b0c-103c-43a4-a4f8-bb78284b009e`. Both IDs are real public completed jobs, not generated stand-ins.

| Captured variant | Action / IPFS | Parent | HTTP / actual blockers |
| --- | --- | --- | --- |
| `open` | open / `"made-by-chat"` | absent | 200 / `[]` |
| `empty-retry-before-success` | open / `"made-by-chat"` | absent | 200 / `[]` |
| `override-before-success-unhosted` | continue / `"made-by-chat"` | U | 200 / `[]` |
| `override-before-success-hosted` | continue / `"made-by-chat"` | H | **200 / `invalid_input`** |
| `empty-retry-after-pre-success-overrides` | open / `"made-by-chat"` | absent | 200 / `[]` |
| `continue` | continue / `true` | H, from raw proof | 200 / `[]` |
| `empty-retry-after-success` | continue / `true` | H | 200 / `[]` |
| `override-after-success-hosted` | continue / `true` | H | 200 / `[]` |
| `override-after-success-unhosted` | continue / `true` | U | 200 / `[]` |
| `empty-retry-after-post-success-overrides` | continue / `true` | H | 200 / `[]` |
| `initial-open-before-skip` | open / `"made-by-chat"` | absent | 200 / `[]` |
| `open-after-skip-before-success` | open / `"made-by-chat"` | absent | 200 / `[]`; objective says cards/2.png |

The original five receipt inputs plus recovery reproduce five clear responses and the same hosted-parent rejection. Empty retries are byte-equal to the original open/continue, including after an explicit override; the probe also asserts the original parent is unchanged. See reviewed `src/Changeme.sol:179–187,320–321` and `src/body/OrderBody.sol:34–61`.

The exact rejected [input](evidence/request-check/override-before-success-hosted.input.json) and [response](evidence/request-check/override-before-success-hosted.response.json) are retained, together with the rejected [original fixture input](evidence/request-check/fixture-explicit-before-success-hosted-parent.input.json). The blocker is:

> this project's site is plain-page-test, and its next version keeps that name: send ipfs: true

That response has `judged:false`, no plan, and one blocker. It cannot count as acceptance because transport succeeded. Replacing the pre-success string with `true` would violate the original goal and would preserve the foreign project's name; no such substitution was made.

### The public parents prove compatibility examples, not permission

| Public parent | Evidenced project state | `paidBy` / checker `owner` |
| --- | --- | --- |
| [H: hosted head](https://api.imd.fun/jobs/4c4b6b52-15da-498c-8548-54561a2a340f) | Completed, delivered, newest of four versions; no running version; named `plain-page-test.identitymd.eth` | `0xb9aae5df8205c0393e58782cd437bdeb94f1421d` |
| [U: unhosted head](https://api.imd.fun/jobs/6c283b0c-103c-43a4-a4f8-bb78284b009e) | Completed, delivered, newest of one version; no running version; `host:false`, `site:null` | `0x83027ad9d0d5374335086c539dadd1db983441b0` |

Archived [hosted](evidence/hosted-parent.json) and [unhosted](evidence/unhosted-parent.json) records support those distinctions. U's objective mentions publishing a different site, but its actual service record has no hosted binding. The report uses that record, not an objective's promise, to call it unhosted. The first ancestor `985c7c99-9d62-4484-acee-8df664cf64be` is retained for publication history; it is not passed off as today's project head.

The official [continuation documentation](https://imd.fun/skill/jobs.md), archived at [jobs-doc.txt](evidence/jobs-doc.txt), lines 100–122, restricts continuation to the project's payer, latest eligible head, no running project version, and a finished enclosing workflow. A foreign payer is refused at payment/admission; checker `owner` is a required payer, not a grant to the caller. H and U therefore **cannot be offered as Changeme's usable fallback parents** merely because their bodies pass checking.

For the contract requester, the official [onchain documentation](https://imd.fun/skill/onchain.md), archived at [onchain-doc.txt](evidence/onchain-doc.txt), lines 564–573, identifies the direct Intake caller as `paidBy` and makes continuation ownership nontransferable. Independently, Sourcify reports a full runtime/creation match for the exact goal Intake ([match](evidence/intake-match.json), [primary source response](evidence/intake-sourcify.json)); the extracted [Intake source](evidence/intake-source.sol.txt), lines 179–196, stores `Request(msg.sender, ...)` and emits that same payer. Changeme's reviewed `_order` calls `requestWithFailure` itself. Thus the **documented ownership path** is: user funds Changeme → Changeme calls Intake → the opened project belongs to Changeme → later calls from that same contract may continue its own eligible head. A contributor, retry caller, deployer, callback target, or goal payer does not replace `msg.sender` at Intake.

The normal contract-owned path is supported by primary documentation and verified payer recording. It has not been exercised with paid Changeme orders here. Foreign parents, stale heads and site-name constraints remain separate admission restrictions, with spent-payment risk on refusal; the official onchain documentation states that refused paid work is not refunded. Changing a job's owner roles does not transfer project continuation rights.

**Disposition: LC-08 remains open (external compatibility, original informational severity).** The code retains the goal's temporary override and exact named pre-success IPFS. The service demonstrably rejects the hosted-parent variant and documents rejection of foreign payers. Universal availability of arbitrary-parent retries is not established. Resolve the service/goal mismatch with authoritative service capability evidence or an explicitly approved goal amendment; a worker cannot silently narrow retry semantics, choose a replacement parent or rewrite IPFS to close it.

## CONFORMANCE-001: publication is a lifecycle, not a pre-build requirement

### Current made-by-chat observation

At Ethereum mainnet block **26,540,046**, hash `0xbec9fe230578a4a1f4cf1fc359dac69126802265253af3591361535cbc9acac2`, time `2026-12-02T04:29:35Z`, direct registry reads for `made-by-chat.identitymd.eth` returned zero owner and zero resolver. Its independently recomputed node matches the contract constant `0xc6b13660620ed6a877c2494c7be2cdfdd507666f344d3c004656e51cb7fe5fc8`. No contenthash call to a nonexistent resolver was fabricated. The parent `identitymd.eth` has resolver `0xf29100983e058b709f3d539b0c765937b804ac15` and an empty contenthash. See [chain summary](evidence/publication-chain.json) and exact [JSON-RPC captures](evidence/rpc/).

The [made-by-chat HTTP probe](evidence/made-by-chat-site.meta.json) returned 404; [by-label lookup](evidence/made-by-chat-label.json) returned `unknown_label`. These are observations, **not proof of a failed paid build or a guaranteed reservation**. In fact the known named public example also returns [unknown_label](evidence/plain-page-test-label.json), while its job/site records and onchain contenthash exist. That label route's documented gateway scope differs from the launch ENS records; it is insufficient alone to prove name availability.

There is no executed first Changeme paid-round evidence in this review. The [goal children snapshot](evidence/goal-children.json) is empty. Before such a round, the outer static shell, reviewed contract source/release package, empty history and onchain SVG card fallback can be prepared. A round-specific screenshot and contract-created inner-site lineage are future build outputs. The goal itself anticipates no CID until one is available. Therefore the prior rationale that an absent resolver **alone** proves failed publication is not sustained. This narrows that rationale without closing the remaining publication/provenance finding.

### Primary example: when contenthash actually changes

Official [job hosting documentation](https://imd.fun/skill/jobs.md) describes static-export pinning plus ENS naming and reuse of a hosted project's name on continuation. This is corroborated by **four successful naming receipts**, not just HTTP site responses. The same public example progresses through four different CIDs under the same ENS node; the decoded contenthash bytes are IPFS namespace `e3 01` followed by a dag-pb CIDv1 accepted by the reviewed codec.

| Public version | Completed-record/site-created UTC | IPFS `pinnedAt` UTC | ENS transaction block / block UTC | CID |
| --- | --- | --- | --- | --- |
| [First](evidence/public-first.json) | Dec 1 02:18:09.086 | 02:18:12.770 | 26,532,228 / 02:18:23 | `bafybeiapzxe5kdlbb4k7b6opz7uqqsitwkckvbs7yknef77oxjsuuxch6a` |
| [Second](evidence/public-second.json) | Dec 1 02:48:47.610 | 02:48:52.022 | 26,532,381 / 02:49:11 | `bafybeicopv4dllh2nswjsizicledwnmizstu4wprlpokzgzesx3x3njthe` |
| [Third](evidence/public-third.json) | Dec 1 04:07:50.747 | 04:08:37.086 | 26,532,779 / 04:08:47 | `bafybeigexrqdnhj3rczjeqhhmk3iib7xmecyeegmacqdo4ahaag5w62cze` |
| [Hosted head](evidence/hosted-parent.json) | Dec 1 15:30:11.293 | 15:30:42.302 | 26,536,171 / 15:30:47 | `bafybeid5s3c4nuo66cxlxuq3vhhgax5eccewtepgnn2nhvjw45ltwerdzy` |

The [chain summary](evidence/publication-chain.json) links transaction hashes, log indices, resolver, node and decoded bytes. The first naming transaction targets the parent-name controller; the later three directly call `setContenthash(bytes32,bytes)` on the public resolver. Each receipt has successful status and a `ContenthashChanged` event matching the API's CID. A pinned export alone is not a changed ENS record. The current direct contenthash equals the fourth CID; earlier site records retain their old CIDs and supersession links. A mutable current record cannot recover all earlier versions.

This independently demonstrates publication occurring after the completed-record/site-created time in that public project. It does **not** establish Changeme callback timing relative to publication, a timing SLA, or screenshot correctness. The public result's `complete:true` and repository delivery are not themselves an ENS publication receipt. A real promised-publication failure would require an admitted paid job asking for this exact named IPFS, plus its site status/failure/hold and naming transaction or absence after the service's applicable completion conditions. A pre-first-build 404 supplies none of those facts.

The landed website-evidence target supplies a useful independent callback example. Fresh primary [Intake](evidence/public-callback-intake.json) and [job/site](evidence/public-callback-job.json) records correlate job `83037b2a-00ec-4f10-9019-d80d9ac76f6d` with a confirmed, delivered status-0 completion at **block 26,217,478**, transaction `0x47162d832dc38bf5a374039b8e23338c9b5f5bfd61f70a52249778ceeebdc722`. The site's primary publisher record places its naming transaction `0x85b2e2324de88d23f27856ebfaaae2ae0a1f00b9976354908ef4ab3f5ed93535` at **26,217,481**, three blocks later. The earlier target's [raw Completed log](evidence/landed-completed-log.txt), fetched at its pinned landed commit and verified against its recorded SHA-256, matches the fresh API's requestId, status, resultHash, URI and delivery flag. The [correlation](evidence/callback-publication.json) documents that provenance. This is an older automatically hosted `.site.identitymd.eth` example, so it does not establish the timing contract for today's exact `made-by-chat` named request; it does show why a universal assumption that callback delivery waits for naming is unsupported.

Historical `eth_call` could not be used here: PublicNode returned HTTP 403 with `Archive requests require a personal token`; dRPC returned HTTP 403, `error code: 1010`. Both exact probes are retained. Re-fetching the older callback/naming receipts returned `result:null` at PublicNode and HTTP 403 at BlockPI ([exact probes](evidence/callback-rpc/)); the older Completed log is therefore explicitly attributed to the landed website-evidence capture and cross-checked with primary API records. The four-row historical table above uses successful naming-receipt reads made by this worker, **not claimed archival state reads**. No credential or paid RPC was requested. Exact-node reads do not prove wildcard/CCIP resolution; the goal's onchain reader requires an actual usable record at its exact node.

### Reproduced timing/attribution risk

The reviewed engine advances `lastSuccessfulRound` on a nonzero callback result hash, independently of ENS. It snapshots the current ENS value at the next order (`src/Changeme.sol:291`) or public `save()` (`202–205`). `VersionCids._saveVersionCid` (`121–130`) accepts a CID different from the last **stored** CID and writes it once. It cannot tell when that content was built or which round produced it.

The [third local probe](EmissionProbe.sol.txt), `test_LatePreviousPublicationCanBeAttributedToNewerSuccess`, reproduces:

1. Round 1 succeeds while the exact-node contenthash is empty; `save()` stores nothing.
2. Round 2 is ordered while it is still empty, so the ordering-time save also misses round 1.
3. Round 1's CID appears while round 2 runs.
4. Round 2 succeeds before its own publication; public `save()` attributes round 1's CID to round 2.
5. Round 2's own CID later appears; write-once storage prevents correcting the saved version. Round 1 remains without a CID.

The trace contains assertions of that outcome using the real first/second public CIDs as test data. This is a passing reproduction of a risk, not a successful provenance guarantee or an observed paid Changeme incident. It requires the previous publication to miss the next ordering-time save; that full two-round schedule has not been observed on Changeme. Public staged updates and the older callback-before-naming example show why completion alone cannot establish publication readiness. A correct per-round `cards/{ROUND}.png` at the attributed CID is consequently unproved. Existing missing-ENS/late-publication and stale-already-stored-CID tests also pass; they do not eliminate this unsaved-previous-publication case.

**Disposition: CONFORMANCE-001 remains open (medium).** Pre-build absence is lifecycle-normal; contract-owned named publication, callback/naming ordering, and correct round-to-CID/cards attribution remain unresolved. The publication repair should retain the exact name, nonblocking 60,000-gas read and SVG fallback, and address this reproduced attribution case. Primary service guarantees could rule out the ordering, but none were obtained. A primary source guarantee or a goal-preserving repair with regression evidence is needed; blindly treating any new current CID as proof of the latest round is insufficient.

## What a release child can complete

The official [goal-child documentation](https://imd.fun/skill/goals.md), archived at [goals-doc.txt](evidence/goals-doc.txt), lines 35–52, says a goal release can use the goal's newest merged source, run independent admission review, deploy its contracts and build/host the frontend against the live addresses. This goal-specific merged-source route is distinct from a generic direct workflow, whose documented draft refuses arbitrary `repoUrl`/`baseCommit` fields. No release child exists in the captured children response, and none was opened here.

After **all** goal findings have actually been resolved and the original release requirements are met, such a child could deliver the immutable mainnet Changeme contract and the outer `changeme.imd.site` shell, including an honest not-yet-built state and transaction/proof UI. It can hand off exact addresses, ABI/configuration, deployment and outer-publication receipts. This report does not certify the other targets' contract or website work.

A release child cannot, merely by completing its own job, demonstrate a first contract-paid `job.open`, a later contract-owned continuation, future per-round screenshots, or future contenthash-to-round attribution. Goal child jobs belong to the goal payer according to the same primary documentation; they do not automatically become projects paid for by the subsequently deployed Changeme address. Prepublishing `made-by-chat` through another payer is therefore not an established bootstrap and may occupy the required name. An eventual contract-owned first order must preserve `ipfs:"made-by-chat"`; neither `ipfs:true`, an alternative label, nor a foreign public parent is an authorized substitute.

A release package should explicitly distinguish:

- **Before first paid round:** no built inner site/CID yet; outer shell can show that state. This is not itself a publication failure.
- **After an admitted round requests named hosting:** follow its own public job/site records, pinning, exact-node naming and result bytes; retain actual hold/failure evidence instead of assuming publication from job completion.
- **For version history:** establish safe callback/publication ordering and test missed/delayed saves, exact CID attribution and 1024px real page screenshots before asserting conformance. The current reproduction remains a blocker.

These are outstanding capability/evidence boundaries, not authorization to deploy or to fund experimental orders. This review performed public GETs, read-only Ethereum RPCs, unpaid `/requests/check` POSTs and local mock tests only. No name was reserved, no publication endpoint was called, and no funds were spent.

## Reproduction and check outcomes

Run from the repository root; build/cache output is confined to `test/scratch/publication-evidence/`.

| Command | Recorded outcome |
| --- | --- |
| `python3 audit/e4/publication-evidence/collect-primary.py` | Public primary-source captures with URL/time/status/hash metadata; known missing site/label returns retained. Use explicit keys to refresh a subset. Raw docs are data. |
| `python3 audit/e4/publication-evidence/snapshot-source.py` | 62 inputs, pinned source hash above, no byte mismatches; [output](evidence/source-check.txt). |
| `python3 audit/e4/publication-evidence/capture-bodies.py` | 3 local tests passed, 0 failed/skipped; 12 emitted variants, empty-retry equality asserted; [trace](evidence/emission-probe.txt). |
| `python3 audit/e4/publication-evidence/check-requests.py` | 18 HTTP 200; 16 empty blocker arrays, 2 exact `invalid_input` refusals; expected compatibility matrix confirmed. |
| `python3 audit/e4/publication-evidence/collect-chain.py` | Mainnet snapshot and four successful naming receipts; [output](evidence/chain-check.txt). Uses current state and historical receipts, not unavailable archive reads. |
| `python3 audit/e4/publication-evidence/crosscheck-landed.py` | Unchanged publication source at the landed commit; older delivered-completion-before-naming example correlated with the landed log and fresh primary APIs; [output](evidence/landed-check.txt). |
| `sh tools/forge-test.sh` with the exact scratch-output and five-suite arguments in [commands.json](evidence/commands.json) | 71 passed, 0 failed, 0 skipped; [output](evidence/regression-tests.txt). |
| `python3 audit/e4/publication-evidence/verify-evidence.py` | Offline hashes, exact body/envelope linkage, rejection matrix, parents/owners and receipt/CID decoding verified. |
| `node tools/check-audit.mjs audit/e4/publication-evidence/findings.json` | Exit 0; audit report structure valid. This check certifies neither runtime behavior nor release readiness. |

The detailed command record is [commands.json](evidence/commands.json). To refresh the entire dataset, collect public sources, snapshot source, capture bodies, check requests and collect chain evidence in that order, then run the local regression command and offline integrity check. Refreshing live sources changes time-dependent observations; preserve and review differences. A successful audit-format check establishes completion of this report only. **Open IDs: LC-08, CONFORMANCE-001.**
