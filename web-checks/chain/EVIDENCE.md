# chain-reads evidence (batch changeme-prerelease-e5)

Read-only chain adapter `dist/chain/index.mjs` for SITE-API v1 ("Read" section). Built on
merged trunk `69d1701` (site-core landed). Original goal binding unchanged. No deployment,
paid order, publication, wallet request or write RPC method: every test asserts the fake
transport saw only `eth_chainId`, `eth_getBlockByNumber`, `eth_getCode`, `eth_call`, `eth_getLogs`.

## Exports

| Export | Purpose |
| --- | --- |
| `openReader({manifest,request,signal,...})` | core `verifyDeployment` (chain 1, manifest, inception block/hash, exact runtime at inception and head, ABI/source pins, IMD/INTAKE/TIMEOUT) and only then `createReader`; otherwise `{deployment: read-only, reader: null}` |
| `createReader({request,deployment,confirmations=2n,logPageBlocks=5000n})` | revalidates the VerifiedDeployment object; `readSnapshot`, `readHistory`, `readAccount`, `findCompletion`, plus `readAll` (snapshot+history+funds at one block), `readCard`, `destroy` |
| `deriveRound(snapshot,{account})` | phase, request/timeout/failure/skip times, canRetry/canSkip/canAdd, recovery eligibility, add/push/retry/recoverProof quotes with exact dues and bytes32 action ids |
| `createSync({reader,onUpdate,onError})` | generation-guarded refresh, no timer; account change discards older responses; failures keep the last state marked `stale` |
| `toNotice(error)` | bounded `{code,message}`; RPC text is never echoed |
| `INTAKE_ACTION_OPEN/CONTINUE` | contract bytes32 action ids (see CHAIN-01) |

## Read rules implemented

- Pin `latest - confirmations` (never below inception, else `not-confirmed`), verify chain 1 and the
  exact runtime keccak/length at that pinned block, read everything with that explicit number tag,
  then recheck chain id and block hash (`reorg` on change). `notBefore` refuses a lagging RPC that
  would roll the page back while the shown block is still canonical (`stale-block`).
- Snapshot: currentRound, lastSuccessfulRound, lastVersionRound, proofRecoveryAt, roundInfo (URI as
  raw bytes), roundFailure, originalParent, messageAt 1..count (original authors, validated text,
  unique), MessageAdded/CardMinted reconciliation for paid/tokenId, both Intake `priceOf` quotes
  (revert = 0 unavailable; transport error rejects), last-success binding from its own round with
  `requestRound` linkage and nonzero hash.
- History: paged `eth_getLogs` (halving refused pages) on the verified address from inception;
  removed logs / header-hash mismatch reject as `reorg`; dedupe by blockHash:txHash:logIndex;
  each BuildResult must equal accepted state; each VersionSaved must equal `versionCid(round)` and
  attach to a known success; lastSuccessfulRound and lastVersionRound must be explained by logs.
  Incremental refresh from `previous` only when its head and all entry blocks are still canonical;
  otherwise full replay.
- findCompletion: only Intake `Completed` logs for the exact requestId, status 0, delivered, same
  resultHash, full URI valid UTF-8 whose first 128 bytes equal the accepted stored URI bytes.
- A URI clipped inside a UTF-8 sequence is exposed as `uri: null` and matched by raw bytes.

## Checks run

| Command | Outcome |
| --- | --- |
| `node --test web-checks/chain/*.test.mjs` | exit 0, 14 pass, 0 fail |
| `node --test web-checks/core/*.test.mjs` | exit 0, 29 pass (core unchanged) |

Fixture `web-checks/chain/fixture.mjs` is a deterministic block-tagged fake mainnet mirroring
`src/Changeme.sol` view/timeout rules; code is the freshly compiled reviewed runtime. States
covered: missing/invalid deployment, wrong chain, runtime mismatch, empty, pending, silent timeout,
explicit failure, skip after one day, retry, late success after timeout, saved CID + card image,
proof-recovery eligibility, reorg replay, mid-read reorg, lagging RPC, confirmations, log paging,
unexplained success, account switch, destroy, zero/reverting price, malformed clipped URI.

## Findings / unresolved

- **CHAIN-01 (open, owner site-core/shell-repair):** `dist/core/constants.mjs` `ACTION_OPEN` is 33
  bytes and `ACTION_CONTINUE` 34 bytes, not the contract's right-padded bytes32
  (`src/intake/IIntake.sol:118,120`); `quoteAction().action` inherits them and ABI-encoding
  `priceOf` with them throws. This adapter uses its own verified ids; the wallet must not use
  core's. A test pins the defect so a core fix is noticed.
- Inherited unresolved IDs: LC-01, LC-02, LC-04, LC-08, LC-10, CONFORMANCE-001, FINAL-SITE-01,
  E4P-01, E4P-02. Not closed here. Browser and mainnet behaviour are unverified; RPC is trusted.
