# Changeme release handoff

**Release blocked. Do not deploy or place paid orders.** The binding goal remains one immutable
Ethereum mainnet ERC-721 `changeme` / `CHANGE`, without an owner, proxy, pause, ERC-20 token,
pool, supply cap or royalties, plus the specified website. No severity is waived. Report
completion, passing regression tests and a site specification are not permission to deploy.

The independent verdict is [e4 final](../audit/e4/final/findings.json), reviewed revision
`2483a92a88c9489417adc2ecfeb9e9fd15d48e62`, sourceHash
`45455d738dc3859a230c64b8218889f4f61a00acecfd9c53172021b140f4b7b7`
(`changeme-source-v1`). Its nine open IDs remain authoritative:
`LC-01`, `LC-02`, `LC-04`, `LC-08`, `LC-10`, `CONFORMANCE-001`, `FINAL-SITE-01`,
`E4P-01`, `E4P-02`. Historical findings are preserved. RC-01 and E4P-03 are resolved in
the final review. This handoff corrects the E4P-02 ABI and guidance, but does not change the
independent finding to resolved. Independent gate review must confirm the correction.
Contract source is unchanged after final review.

## Gate commands and exit codes

```sh
node tools/check-release.mjs
node tools/check-release.mjs --strict
node test/release-gate/check.mjs
```

Reporting mode exits **0** when evaluation finishes, including `releaseReady:false`.
Strict mode exits **0 only if releaseReady is true**, **1** for a completed blocked evaluation,
and **2** for evaluation errors. Reporting mode also exits 2 for evaluation errors. Unknown
arguments fail. Automation that needs readiness must use `--strict` and require exit 0.
Currently reporting exits 0 and strict exits 1. The regression command should exit 0 because
it verifies both blocked and ready behavior using isolated synthetic evidence; its success
never authorizes deployment.

The gate checks the e4 verdict and history, independence evidence, ancestry, source hash,
checkout bytes/modes and untracked source, pinned evidence and execution inputs, complete
passing tests, actual execution of every RULES.md citation, site artifact and acceptance,
all 13 required body receipts, bytecode size/linking, constructor/deploy shape, and ABI equality.
Missing evidence or contradictory status is blocking. HTTP 200 with service blockers is a
rejection, including the hosted-parent pre-success override; it is never an allowed exception.
The original final audit and e4 evidence remain pinned to verdict commit
`29697233492254a0e276a2961e2521652cc43870`. A new review requires an independently reviewed
gate update. No CLI option swaps evidence, skips tests or waives a finding.

Read `milestones.site` and `milestones.publication` separately. All 18 site cases in
[audit/e4/site/acceptance.json](../audit/e4/site/acceptance.json) remain pending;
`dist/index.html` is absent. Public endpoint 404 observations belong to the final review,
not to a fresh publication check in this handoff. Exact ENS publication, round/CID attribution,
screenshots, contract-owned paid continuation and browser proof attachment remain unverified.
The gate also identifies stale hostile-rule test citations; see the handoff report.

## Deployment package (for a future approved release)

| Property | Reviewed value |
| --- | --- |
| Contract | `src/Changeme.sol:Changeme`; constructor `Changeme()` with no arguments |
| Chain | Ethereum mainnet, chain ID 1 |
| IMD | `0xd34a99bc0f67ae1bbd63c660e6d0b0dd03e263b7` |
| Intake | `0xa43e6f75ee006411f79ac1c84120606c2330de82` |
| Build settings | Repository-pinned solc 0.8.28, optimizer 200, Cancun |
| Reviewed size | Runtime 24,528 bytes (48 below 24,576); initcode 25,004 bytes |
| ABI | [ABI.json](ABI.json), regenerated from the compiled artifact |
| Deployment script | `script/Deploy.s.sol:DeployChangeme`, one `new Changeme()` |

No deployment address exists in this handoff. Do not invent one. There are no constructor
settings or administrative initialization steps. A future release must clear every finding
and required milestone with independent evidence, rerun strict mode, and obtain the separate
release decision before broadcasting. No broadcast command is part of this assignment.

## Fees and wallet approvals

Use current `Intake.priceOf(action, IMD)` in base units, not the illustrative 0.1/0.2 labels.
Before first success the ordinary action is `job.open`; after success it is `job.continue`.
Let `P` be the live price, `C` the current round's contributed amount, and
`D = P / 5 + (P % 5 == 0 ? 0 : 1)` using integer arithmetic.

| Action | Total caller payment |
| --- | --- |
| Nonordering add | `D` |
| Push or fifth add | `D + max(P - (C + D), 0)` |
| `recoverProof(bytes)` | `max(P - C, 0)` using the continuation price |
| `retry(parent)` | Full current price for the selected open/continue action |
| `skip()` / `save()` | No IMD payment; transaction gas still applies |

Approve **Changeme**, not Intake, for exactly the total action payment. Simulate, re-read state,
and refresh the quote before submitting; changes to price, round or account can invalidate it.
Zero quotes revert. An explicit retry parent selects continuation even before the first success.
Changeme approves Intake for the order price. Prior-round funds never reduce a new round's dues.
Rounding or falling prices can leave surplus permanently in the contract: there is no refund,
withdrawal or owner sweep. A failed order transaction rolls back its payment and mint, but
previous messages remain paid. A retry pays anew; it does not reclaim the previous order.

## Proof and delayed recovery

For a post-success ordering add, pass the **exact raw result.json bytes** whose Keccak-256
matches the last successful round's `resultHash`. Do not parse and reserialize, normalize
whitespace, or substitute the jobs API response. The archived jobs API bytes differ from the
canonical raw website result. Validate the hash before approval and attach the original bytes.
Use the matching Intake completion record when a clipped URI cannot locate the result.
The contract fetches nothing. First-build and nonordering adds use empty proof (`0x`).

Both normal ordering and `recoverProof(bytes)` call `ResultProof.verifyAndExtract`.
The semantic JSON parser decodes escaped keys/values and searches nested `jobId` members;
all must identify the same valid 36-byte UUID-shaped ID. Proofs are bounded at 32 KiB, with
parser depth bounds. Unavailable, oversized, malformed, conflicting or missing-jobId results
can still strand an unordered round (LC-01). Parser repairs do not solve availability.
See [PROOF.md](PROOF.md).

Call **`recoverProof(proof)`**, with one bytes argument, only as a contributor to the current
unordered round at or after `proofRecoveryAt()`. The timer is one day after the latest
contribution, not after proof availability; another contribution resets it. Recovery authenticates
the same raw proof and orders the collected messages, charging only the shortfall. It neither
mints another card nor bypasses proof authentication. The former offset argument is removed.
Without usable proof, unordered contributions do not gain the ordered-round retry/skip escape.

## Build, callback, retry and skip states

Use `currentRound`, `lastSuccessfulRound`, `roundInfo`, `roundFailure`, `messageAt`,
`roundRequestId`, `knownRequest`, `originalParent` and `proofRecoveryAt`; exact types and all
ERC-721/card/version views and events are in the ABI. Original message senders come from
message data, not the current NFT owner. `BuildOrdered`, `BuildResult`, `BuildFailed`,
`BuildSkipped`, `MessageAdded`, `Saved` and `VersionSaved` support reconciliation with chain state.

A real outstanding order locks add. At `orderedAt + 86400` without a callback it is effectively
failed; `markTimedOut`, retry or skip may record this. A delivered failure or zero result hash
fails the round. Skip opens at `failedAt + 86400`: silent orders therefore need two days from
ordering, while explicit failure starts its own one-day clock. Retry opens on failure and charges
the full price. Empty parent repeats the original order. A valid 36-byte override uses
`job.continue` for that attempt only; it does not replace `originalParent`.
Before first success IPFS remains `"made-by-chat"`, even for override continuation; afterward it
is `true`. The hosted-parent pre-success service rejection remains LC-08.

Late callbacks count until retry or skip supersedes the attempt. Intake completion alone is not
Changeme success if delivery failed (LC-02); the success payload binding limitation remains
LC-04. URI storage is capped at 128 bytes. ENS resolution during ordering/save is bounded at
60,000 gas and does not block ordering. The ambiguity latch can permanently prevent later CID
capture (E4P-01); success is not proof that a CID or screenshot exists. Cards use onchain SVG
until their round has a saved CID, then `ipfs://{CID}/cards/{ROUND}.png`.

## Outer and inner publications

**Outer: `changeme.imd.site`.** Static shell with the reference look, #BFE3FF, full-page frame,
bottom bar and version arrows, right chat overlay and wallet controls. It alone connects the
wallet, calculates exact dues, approves and attaches proofs. The frame may load only
`made-by-chat.imd.site` or `imd-ipfs.xyz`, support scripts, prevent pop-ups, and leave the tab
only through deliberate user navigation. Browser confinement remains pending acceptance.

**Inner: `made-by-chat.imd.site`.** The generated page, with versions published via IPFS and
ENS `made-by-chat.identitymd.eth`. It must not add wallet connection, signing, password/key
forms or copies of the shell bar/chat. This domain is not a sibling outer shell.

Initially, round 1 collects messages: **no version yet, no build in progress**. With a verified
deployment, valid quote and connected wallet, input is available. Without a verified deployment,
writes remain unavailable. Show a build-in-progress state only after an actual order; keep
existing versions browsable during later builds. Distinguish success awaiting CID publication
from pending execution. Never fabricate a first page, saved version or screenshot.
See [FRONTEND.md](FRONTEND.md) for the implementation and acceptance requirements; that
specification alone does not resolve FINAL-SITE-01 or create `dist/index.html`.
