# Deploying `changeme`

**Current status: NOT READY.** `node tools/check-release.mjs` reports `releaseReady: false` with
eight open independent-review findings (`LC-01`, `LC-02`, `LC-04`, `LC-08`, `LC-10`,
`CONFORMANCE-001`, `RC-01`, `FINAL-SITE-01`) and no outer site in the repository. This page
describes the deployment package and the gate that must pass before anyone runs it with
`--broadcast`. It does not deploy anything, and no target in this batch does either.

## What this is

A gated **release handoff**: a deploy script, the frozen ABI, and a readiness checker. Running
`script/Deploy.s.sol` against mainnet is a decision for whoever holds the deploying key, made only
after `tools/check-release.mjs` reports `releaseReady: true`.

| | |
|---|---|
| Contract | `src/Changeme.sol` : `Changeme` |
| Constructor | none (`Changeme()`, no arguments) — confirmed by `docs/ABI.json`'s `constructor` entry and `forge build`'s empty `deployedBytecode.linkReferences` |
| Chain | Ethereum mainnet (chain id `1`) |
| Owner / admin | none — immutable, no pause, no proxy, no ERC-20, no pool |
| Fixed addresses (baked in, not constructor args) | IMD `0xD34a99Bc0f67aE1bbd63C660e6d0b0dd03E263B7`; Intake `0xa43e6F75ee006411F79Ac1C84120606C2330DE82` (see `docs/INTAKE.md`) |
| Compiler | solc `0.8.28`, optimizer runs `200`, EVM `cancun` — pinned at `tools/solc/solc-linux-amd64-v0.8.28` (`foundry.toml`) |
| Deployable size | runtime 24,535 B (41 B under the EIP-170 limit of 24,576 B), initcode 25,011 B |
| Mint price | `price / 5` IMD per message (`ceil`), where `price = Intake.priceOf(action, IMD)` |
| Royalties | none |
| Max supply | none (no cap) |

## Deploying (when the gate is green)

```sh
forge build --offline --use tools/solc/solc-linux-amd64-v0.8.28
node tools/check-release.mjs   # must print "releaseReady": true
forge script script/Deploy.s.sol:DeployChangeme \
    --rpc-url "$MAINNET_RPC_URL" --broadcast --private-key "$DEPLOYER_KEY"
```

`DeployChangeme.run()` deploys exactly one contract — `new Changeme()` — and returns its address.
There is nothing to initialize afterward: no owner to set, no addresses to wire up, no pause to
lift. The contract starts accepting `add` calls for round 1 the instant it is deployed.

## Views and events (full surface — see `docs/ABI.json` for exact types)

### Views
- `currentRound()`, `lastSuccessfulRound()` — the active round and the last round with a
  delivered, nonzero `resultHash`.
- `roundInfo(round)` — message count, contributed IMD, `requestId`, `resultHash`, `orderedAt`,
  effective `failedAt` (accounts for an unrecorded timeout), `pending`, `failed`, `succeeded`, and
  the stored (≤128-byte) `uri`.
- `roundFailure(round)` — `status`, `reason`, `answered` for the round's current attempt.
- `messageAt(round, slot)` — one-based `(author, message)`.
- `roundRequestId(round)`, `knownRequest(requestId)`, `originalParent(round)`.
- `proofRecoveryAt()` — 0 if unavailable, else the timestamp `recoverProof` opens at for the
  current round.
- `roundCid(round)` / `versionCid(round)` / `versionCidBytes(round)` — the ENS-resolved IPFS CID
  stored for a built round, if any.
- `resolveVersionCid()` — live ENS contenthash read of `made-by-chat.identitymd.eth`, capped at
  60,000 gas, used only to refresh the cached CID for the last built round.
- ERC-721 standard views (`ownerOf`, `tokenURI`, `balanceOf`, …), plus `totalSupply()` and
  `cardOf(tokenId)` → `(round, slot, message)`.
- `cardSvg(round, message)` — the onchain SVG used before a round has a CID.

### Events
- `MessageAdded(round, slot, author, message, paid)`
- `BuildOrdered(round, requestId, amount, parent)`
- `BuildResult(round, requestId, resultHash, uri)`
- `BuildFailed(round, requestId, status, reason, failedAt)`
- `BuildSkipped(round)`
- `Saved(round, versionStored)`
- `CardMinted(tokenId, to, round, slot, message)`
- `VersionSaved(round, cid)`
- Standard ERC-721 `Transfer`/`Approval`/`ApprovalForAll`.

## Fees

Every `add` pulls `ceil(price / 5)` IMD from the caller via `IMD.transferFrom`, where `price` is
the freshly quoted `Intake.priceOf(action, IMD)` for `job.open` (before any success) or
`job.continue` (after). The fifth message in a round, or any message with `push = true`, also
orders the build: the engine approves Intake for the full current price and pulls whatever is
still missing (current price minus the round's accumulated dues) from that caller. A price
increase between the first and fifth message is covered entirely by the final caller; a decrease
leaves the surplus IMD in the contract — there is no refund path. `retry` always charges the
caller the full current price again, independent of the round's earlier contributions. No fee
goes anywhere but Intake: the contract holds no balance-sweeping function and has no owner to
claim one.

## Proof acquisition (how a continuation names its parent)

After a successful build, the next order must carry the raw `result.json` of that build as
`proof` (`add(message, push, proof)`'s third argument). The contract checks
`keccak256(proof) == resultHash` of the last successful round and then extracts the job id via
`ResultProof.extractJobId` — a strict single-pass parser that requires every `jobId` member
(at any depth) to be a 36-byte UUID-shaped string, all occurrences equal, and rejects the proof
on `MalformedJson`, `JobIdMissing`, `JobIdConflict`, or wrong shape (see `docs/PROOF.md`). The
caller is responsible for obtaining the full `result.json` off-chain (e.g. from the build agent's
output) and submitting it in the same transaction that orders the next round; the parser never
runs outside that transaction and the contract itself fetches nothing. One day after that proof
becomes available and nobody has used it, any wallet that contributed a message to the still-open
round may instead call `recoverProof(proof, at)`, pointing `at` at a 36-byte `"jobId":"<uuid>"`
member inside the same raw bytes; this sets the round's original parent exactly as a normal proof
order would.

## Timeout, retry, skip

- A build is **pending** from `BuildOrdered` until a callback or the 1-day `TIMEOUT` elapses.
- No `add` can run while a round is pending or failed.
- Silence for `TIMEOUT` after `orderedAt` makes the round **failed**; anyone may record this with
  `markTimedOut()`, and `retry`/`skip` record it inline if needed.
- A failure callback before the timeout boundary starts the skip clock at callback time instead.
- `retry(parent)`: only once `failed` is true. Charges the caller the full current price again.
  An empty `parent` repeats the round's original order (its stored `originalParent`); a nonempty
  `parent` must be exactly 36 bytes and orders `job.continue` from that id instead — it is never
  stored as the round's original parent, so a later empty retry still repeats the original.
- `skip()`: only once `failed` is true **and** at least `TIMEOUT` has passed since `failedAt`.
  Clears the failure, invalidates the old `requestId` (so a late callback cannot revive it), and
  advances to the next round without a build for the skipped one.
- A callback that arrives after the timeout boundary is still honored if it arrives before the
  round is retried or skipped; `retry`/`skip` each invalidate the active `requestId`, so a callback
  racing against either in the same block can lose even though Intake delivered it.

## Outer site vs. inner site — and the honest empty state

**Outer site** (`changeme.imd.site` and its sibling `made-by-chat.imd.site`): the static shell this
goal's website target builds and that this handoff does not ship. It must:
- Load the latest **inner site** full-page in a frame, matching the `fivewords.imd.site` look with
  `#BFE3FF` in place of its yellow.
- Restrict the framed page to scripts only, no pop-ups, and leave the tab only on a user click; the
  frame may load only `made-by-chat.imd.site` or `imd-ipfs.xyz`.
- Show a bottom bar: `changeme`, `page by strangers`, `‹ version N of N ›`, and a chat button.
- Open a right-hand chat panel over the site on click: message bubbles with senders, a text input,
  an `add · 0.1 IMD` button, a `build now · 0.2 IMD` button, and wallet connection — approving
  **exactly** the IMD due for the action about to be sent, and attaching the raw proof bytes to a
  push/fifth message automatically when one is required.
- During a pending build: lock input and show the round's state (`roundInfo`/`roundFailure`); on
  failure, show a `retry` action with a job-id field and a `skip` action that enables once a day
  has passed.

**Inner site** (`made-by-chat.imd.site`, published per round via IPFS and the stored
`VersionCids` CID): the one-page site the build agent produces and replaces each round, per the
job's own objective (never wallet connect/signing UI, never a copy of the changeme bar or chat).

**Honest empty state, before any inner build exists:** round 1 has not yet succeeded — there is no
CID, no inner site, and `changeme.imd.site`/`made-by-chat.imd.site` currently 404 (`FINAL-SITE-01`,
open). The outer site must not fabricate an inner page in this state: it should show the same
locked/empty-state UI it shows during any pending build (no frame content, a plain "no site yet —
first build in progress" message), the message/chat input to collect the first round's messages,
and nothing that resembles a finished site until `BuildResult` fires for round 1 and
`roundInfo(1).succeeded` is true.

## Reading this gate's exit code

`node tools/check-release.mjs` **always exits `0`** once it finishes evaluating readiness —
whether the verdict is ready or not — and prints a JSON report with `releaseReady`,
`reviewedRevision`, `sourceHash`, and a `blockers` array naming every unresolved reason, however
many there are. It exits nonzero (`2`) only when it could not finish the evaluation at all: a
required file is missing, `forge`/`git` could not run, or output it needed could not be parsed.
This separates "I checked and it is not ready yet" (a true, complete report, exit `0`) from
"I could not check" (exit nonzero) — collapsing them onto one exit code would force the script to
report `releaseReady: true` just to exit `0`, which is the one thing a release gate must never do.
Treat `releaseReady` in the JSON, not the process exit code, as the actual go/no-go signal before
running `forge script ... --broadcast`.

## What the gate checks

1. The final independent review (`audit/final/findings.json`) passes `tools/check-audit.mjs`'s
   structure check, declares `independent: true`, documents how independence was kept, and is at
   or behind `HEAD`.
2. Every finding's `status` is `resolved` and its `unresolved`/`deploymentReady` fields agree;
   every listed `unverifiedRequirement` blocks readiness.
3. The reviewed `sourceHash` (`changeme-source-v1` over `src/`, `lib/`, `foundry.toml`,
   `remappings.txt`, `tools/solc` at the reviewed commit) is recomputed at `HEAD` and must match —
   this is what ties the review to the exact release source, not just to a past commit.
4. `sh tools/forge-test.sh` reports a nonzero, all-passing, zero-skipped test run.
5. Every `test/*/RULES.md` rule-coverage row cites test functions that still exist, and an outer
   site actually exists at `dist/index.html` (it currently does not: `FINAL-SITE-01`).
6. `audit/final/evidence/body-checks.json`'s stored `/requests/check` evidence still matches the
   current bytes of the body files it claims to describe, got HTTP 200, and shows the expected
   blocker matrix (empty, except the known `hosted-parent` incompatibility).
7. The compiled contract's runtime/initcode size, empty library link references, no-argument
   constructor, single `new Changeme()` in `script/Deploy.s.sol`, and `docs/ABI.json` matching the
   build output exactly.

## After launch

There is nothing to set after launch: no owner, no admin function, no address this contract lets
anyone change. The only thing that changes after deployment is content — rounds, cards, and the
site CID — all driven by paid messages and Intake callbacks, not by any deployer-held key.
