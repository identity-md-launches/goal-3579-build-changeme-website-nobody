# e4 protocol review: proof, callback, body and CID

**Result: not deployable.** Nine findings remain open: LC-01, LC-02, LC-04, LC-08, LC-10, CONFORMANCE-001, FINAL-SITE-01, E4P-01 and E4P-02. One finding, RC-01, is closed by this review's retest. This report completes a review. It does not authorize a deployment.

## Scope and pin

| Item | Value |
|---|---|
| Reviewed commit | `10dba94ca842e283284bfc1685a60e59b873b7f8` (trunk of batch changeme-remediation-e4) |
| `changeme-source-v1` | `45455d738dc3859a230c64b8218889f4f61a00acecfd9c53172021b140f4b7b7` |
| Toolchain | forge 1.8.3 (cae51ad); vendored solc 0.8.28 at `tools/solc/solc-linux-amd64-v0.8.28`; `foundry.toml` defaults; 256 fuzz runs; `env -i HOME PATH`; `forge clean` before the full run |
| Files reviewed | `src/Changeme.sol`, `src/proof/ResultProof.sol`, `src/body/OrderBody.sol`, `src/version/VersionCids.sol`, `src/intake/IIntake.sol`, plus every e4 evidence and repair report and `audit/final/findings.json` |

The source hash equals the one `audit/e4/site` recorded for 723bb76, so `src/` has not changed since that commit. It differs from `811385172aa8…`, the hash recorded by audit/final and by the e4 website, intake and publication evidence. Those reviews describe the source before proof-fix and publication-fix. That is why every status below was re-derived from the current source.

## Independence and limits

- **Independence.** This session wrote no implementation, repair, evidence or earlier audit artifact. It changed only `audit/e4/protocol/**` and `test/audit-e4-protocol/**`. Every status comes from reading the source and from this review's own tests. No status was copied from a repair report.
- **Limits of that independence.** It rests only on task and session separation. Other e4 workers may be instances of the same AI system, and no human reviewer's identity is attested.
- **What was not done:**
  - no browser, wallet or site testing
  - no paid order and no deployment
  - `/requests/check` was not re-sent; LC-08 relies on the e4 publication evidence for the service's answer
  - all chain contact was read-only `cast call` against a public RPC (`evidence/chain-reads.txt`)

## Commands and outcomes

| Command | Outcome |
|---|---|
| `sh tools/forge-test.sh` (clean build) | 284 passed, 0 failed, 0 skipped: 272 existing tests plus 12 new ones |
| Rule suites `rules-add`, `rules-callbacks`, `rules-hostile`, `rules-recovery` | 15, 21, 16 and 9 passed |
| `version` (ENS/CID), `proof`, `body`, `intake` | 44, 31, 16 and 78 passed |
| `audit-final`, `audit-lifecycle`, `audit-recheck` | 4, 9 and 6 passed |
| `test/audit-e4-protocol` | 12 passed. A passing reproduction demonstrates the behaviour it names. |
| Real-Intake callback gas | Intake `complete` plus a cold `onResult` with a 300-byte URI uses 203,609 gas in total. The callback is delivered and the URI is cut to 128 bytes. The smallest stipend that still delivers is 135,179. |
| `forge build --sizes src/Changeme.sol` | Runtime 24,528 B (48 B margin); initcode 25,004 B |
| Mainnet reads at block 26,540,270 | `made-by-chat.identitymd.eth` has resolver 0x0 and owner 0x0. Intake `callbackGas` is 200000. The Intake runtime keccak `0xdf76…bdaf` equals the embedded test copy. |
| `node tools/check-audit.mjs audit/e4/protocol/findings.json` | Passes. This checks structure only. |

The raw outputs are in `evidence/`.

## Retests

### RC-01: resolved

`recoverProof(bytes)` at `src/Changeme.sol:137-143` now calls the same `ResultProof.verifyAndExtract(proof, _rounds[lastSuccessfulRound()].resultHash)` as `add` (`:109`). Recovery therefore cannot pick a parent that a normal order would not pick.

The parser compares decoded keys and decoded values (`ResultProof.sol:88-97,119`). The fuzz test `testFuzz_E4_RC01_RecoveryAndNormalOrderAgree` (256 runs) covers:
- runs of space, tab, LF and CR around `:`
- the escaped key `"jobId"`
- a compact decoy `parentJobId`
- a `"jobId"` string value

In every case both paths order the true jobId and never the decoy. The repair report's "proposed fixed" is confirmed and the finding is closed.

### LC-01: open, High (partially repaired)

**Repaired.** Authentic results up to 32 KiB now order normally and through recovery, with any whitespace.

**Still broken.** After a success, ordering needs the exact raw `result.json` (`Changeme.sol:108-109,142`). The round never gets a `requestId`, so timeout, retry and skip never apply. The following inputs therefore lock the round forever:
- unavailable bytes
- a result larger than 32,768 bytes
- a missing `jobId`
- conflicting `jobId` values

`test_E4_LC01_UnavailableProofHoldsContributionsIndefinitely` shows this. After 3,650 days every path reverts, and the four contributions (4 × ceil(price/5)) are still held by the contract. `test_E4_LC01_AuthenticOverCapResultLocks` covers a result of 32,769 bytes.

**Needs a requester decision.** Fixing this means adding a liveness or refund path. The repair report correctly refused to invent one.

### LC-02: open, Low

This was retested on the verified mainnet Intake bytecode, which earlier reviews had only covered with a mock.
- At the specified 200,000 stipend the callback fits, with about 65k gas of headroom.
- Intake's owner can lower `callbackGas`, and nothing stops it going below the minimum.
- At 100,000 a paid success is recorded as undelivered. A second `complete` reverts with `AlreadyCompleted`. The round times out, and retrying costs a full new price (`test_E4_LC02_RealIntakeLowStipendLosesPaidSuccess`).

**On the merits.** The goal requires the callback to stay under 200,000 gas, and the contract meets that. Delivery itself is guaranteed only by Intake's operator. That is a service assumption, not a fix. The finding stays open.

### LC-04: open, Low

`test_E4_LC04_RealIntakeResidual` reproduces this on the real bytecode:
1. The live attempt is completed but the callback is not delivered.
2. The writer then completes the superseded attempt, using success arguments that name the live id.
3. Changeme stores the writer's `resultHash`.

The same substitution on the failure path is rejected by Intake with `FailureArgsMismatch`.

**On the merits.** The goal makes Intake the only caller, and the writer can already set any hash at the live request's first completion. So the extra power is limited to re-asserting a result after an undelivered completion, which keeps the severity at Low. It is still unresolved: there is no binding inside the contract and no waiver from the requester.

### LC-08: open, Informational (severity kept)

**What the contract does.** Before the first success, `retry(<36-byte id>)` sends job.continue with `"ipfs":"made-by-chat"` and charges the retrier the full continuation price. The override is not stored, and a later empty retry goes back to job.open (`test_E4_LC08_PreSuccessOverrideBody`). This follows the goal text.

**Why it stays open.** The e4 publication evidence shows `/requests/check` rejecting this body for a hosted parent (`invalid_input`: "send ipfs: true"). A retrier can therefore pay for a request the service refuses. The goal text and the service conflict, and only the requester can resolve that.

### LC-10: open, Medium (format verified)

**Verified.** `test_E4_LC10_RealBuildWebsiteResultOrdersContinuation` embeds the 754-byte raw fixture `audit/e4/website-evidence/fixtures/83037b2a-result.json`.
- Its keccak equals the mainnet `Completed` resultHash `0xf8f7052c…64e4` in `fixtures/completed-log.json`.
- It yields the top-level `jobId`. The `projectId` field, which has the same value, is ignored.
- It orders job.continue with `"ipfs":true,"parentJobId":"83037b2a-…"`.

**Still unverified:**
- a project opened by Changeme
- a continuation paid for by the contract
- what a continuation result looks like, including whether it carries a nested parent `jobId`, which would trigger LC-01
- the site fetching and attaching the exact raw bytes

### CONFORMANCE-001: open, Medium

At block 26,540,270 `made-by-chat.identitymd.eth` has no owner and no resolver. That no first build exists yet is unfinished delivery, not a resolution. The read side is sound:
- It is bounded by a 60,000-gas self-call (`VersionCids.sol:98-106`).
- It never blocks ordering; the ENS/CID suite passed 44 of 44.

The publication timing is unproven, and that timing decides E4P-01.

### Carried findings

| ID | Status | Basis |
|---|---|---|
| LC-03 | Resolved | Explicit goal rule; the `test_Late*` tests pass |
| LC-05, LC-06, LC-07, LC-09 | Resolved | Source re-inspected; the suites pass |
| REPAIR-SIZE | Resolved | Retested at 24,528 B. The 48 B margin is a risk for any future repair. |
| FINAL-SITE-01 | Open, High | Not retested; outside protocol scope; carried as is |

## New findings

### E4P-01: one early order permanently disables version CIDs and card images (Medium, open)

**Where.** `Changeme.sol:262-266` sets `_versionHistoryAmbiguous` whenever an order finds that the last success has no stored CID. `save()` (`:173-177`) and every later order then skip `_saveVersionCid` for good.

**What triggers it.** Any of these, at the moment of an order:
- the ENS contenthash has not yet been updated for the last success, because of publication lag after `onResult` or a missed publication
- a build left the contenthash unchanged
- any paying user pushed an order immediately after a success

**Effect.** Every future round loses its version CID and its `ipfs://{CID}/cards/{ROUND}.png` image, so the goal's version feature is lost for the life of an immutable contract. With CONFORMANCE-001 (the name is not published yet), this is likely to happen as early as round 2.

**Tests.**
- `test_E4P01_PublicationLagPermanentlyDisablesVersions`: one early order, then five successes with fresh CIDs, leaves `lastVersionRound` at 0 and the token URI unchanged.
- `test_E4P01_UnchangedContenthashLatches`: the same latch after round 1 was stored.
- `test_E4P01_Control_TimelyPublicationStoresVersions`: the control, where the same flow with timely ENS stores rounds 1 and 2.

**History.** publication-repair added the latch to stop misattribution and noted this limitation in its report, but no finding tracked it.

### E4P-02: exported ABI declares `recoverProof(bytes,uint256)` (Low, open)

`docs/ABI.json:462-476` declares an extra `at` input, which the source (`Changeme.sol:137`) does not have. A frontend built from this ABI calls a selector that does not exist, so proof recovery fails. Regenerating the ABI belongs to the handoff target.

### E4P-03: cited LC-02 tests are missing from the tree (Informational, resolved here)

audit/final and intake-evidence cite `test_LC02_*` tests, but no such test exists at 10dba94. This review adds `test_E4_LC02_*`, which run against the real Intake runtime.

## Open items for the next targets

- **Repair target:** LC-01 (liveness and refund path), E4P-01 (round attribution without the permanent latch), and the requester decision on LC-08.
- **Handoff target:** E4P-02.
- **Intake-side guarantee or requester decision:** LC-02 and LC-04.
- **Real publication and a Changeme-owned build:** CONFORMANCE-001 and LC-10.
- **Delivered site:** FINAL-SITE-01.
