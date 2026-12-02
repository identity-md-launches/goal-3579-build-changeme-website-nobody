# Changeme repair report

| Item | Value |
| --- | --- |
| Batch target | `changeme-recovery-e3 / repair` |
| Starting revision | `0b949e920e4839854aaea23feb22b981c772af81` |
| Starting sourceHash | `8ec9625c58381b14f1e14e54560bb7c4b3c33000b91ed9f83bdb0d20bf2494bb` |
| Repaired sourceHash | `bb14ea387ba2609af5890024003fd523754ed0f088e9670499cc130511221af0` |

Both fingerprints use the `changeme-source-v1` path, mode and byte hashing procedure in
`tools/README.md`. The repaired hash uses the final checkout bytes for the same source entries.

All changes and compatibility decisions are pending independent retest. Deployment remains
blocked by the open findings and live checks below. This target made no deployment or paid
request. The original audits remain in [money](../money/REPORT.md),
[lifecycle](../lifecycle/REPORT.md), and [conformance](../conformance/REPORT.md).

## Findings and regressions

The LC test names below are in [AuditLifecycle.t.sol](../../test/audit-lifecycle/AuditLifecycle.t.sol)
unless another suite is named.

| ID | Change and regression | Status |
| --- | --- | --- |
| Money audit | Zero findings. The full suite reran exact payments, approvals, price changes, rollback and hostile-service accounting. LC-01 regressions additionally verify the recovery top-up, payee balance, and clean round balance. | No initial finding |
| LC-01 | Normal ordering still verifies the full raw proof. `recoverProof(jobId)` lets a paid contributor order the collected messages after one day from the latest contribution, using them toward the current price. The supplied ID is the original parent for that first order, so an empty retry repeats its exact body and a retry override remains temporary. The former conflicting-ID, missing-ID and oversized-proof cases still check both rejection paths and now complete recovery. Unavailable proof and a valid proof arriving during the recovery window are tested too. | Fix pending independent retest |
| LC-02 | The URI length shares the round state word and the URI uses up to four additional words. `requestRound` is the single source for known IDs. `test_LC02_DeliversAtReducedStipendAndRetainsTimeoutFallback` passes with 150,000 and verifies loss and timeout at 100,000. `test_LC02_VerifiedIntakeDeliversColdResultAt150k` exercises the embedded mainnet Intake runtime. | Gas improvement pending independent retest. Intake controls the stipend and offers no replay. |
| LC-03 | Kept the specified rule that a late callback counts until retry or skip. `test_LC03_EligibleSkipBeforeLateSuccessIsFinal` preserves the first-transaction-wins scenario, including Intake's delivery flag and payment. `test_LateResultBeforeRetryOrSkipCounts` and `test_LateCallbackAfterRetryIsIgnored` in the callback suite cover the other orderings. [Design](../../docs/DESIGN.md) records the race. | Disposition pending independent review. An eligible retry or skip can still settle first. |
| LC-04 | `onResult` checks the Intake completion flag for the supplied active request. `test_LC04_PrematureSuccessCannotSettleLiveRequest` verifies that the superseded dispatch cannot settle an uncompleted active request and that the genuine completion subsequently works. | Fix pending independent retest. The ABI exposes only a completion flag. The writer still supplies the success hash and URI, and can supply arguments naming a request already marked completed. |
| LC-05 | Clear failure timestamp and status on late success, and reset failure and URI fields when a retry orders. `test_LC05_SuccessAndRetryClearFailureData` checks both transitions. `test_GasThroughIntakeCompleteDelivers` also checks that a zero-hash URI disappears on retry. | Fix pending independent retest |
| LC-06 | `add` rejects a proof with `UnexpectedProof` before any successful build. `test_LC06_ProofBeforeFirstSuccessIsUnexpected` asserts it independently of the parser's zero-hash guard. | Fix pending independent retest |
| LC-07 | `add` reports `RoundFailed` on a recorded failure. `test_LC07_AddOnFailedRoundReportsFailure` and `test_ZeroResultHashIsFailure` assert the error. | Fix pending independent retest |
| LC-08 | Kept the specified explicit retry behavior. `test_LC08_ArbitraryOverrideParentBeforeFirstSuccessPublishesMadeByChat` verifies the named IPFS body and absence of an override in original-parent storage. The body suite keeps both checked parent cases. | Disposition pending independent review. A compatible and authorized parent is a service requirement. |
| LC-09 | `messageAt` uses one-based slots and reports `InvalidSlot` for zero or an unfilled slot. `test_LC09_MessageSlotsMatchCardsAndEvents` and the add suite cover the slot boundaries and alignment with card data. | Fix pending independent retest |
| LC-10 | Fetched a successful mainnet `job.open` result, matched its raw Keccak-256 and pinned it in [test_MainnetJobOpenResultMatchesIntakeReceipt](../../test/proof/ResultProof.t.sol). See the live receipt below. | Partial validation pending independent retest. An Intake `build-website` receipt and a paid continuation by the actual requester remain open. |
| CONFORMANCE-001 | [Conformance regression](../../test/audit-conformance/ConformanceAudit.t.sol) orders and completes a build, checks fallback metadata with absent registry or contenthash, then checks that publishing a supported CID allows `save()` and changes the card metadata. Live ENS still returns an empty resolver. | External finding open |
| Runtime size | The starting deployment bytecode exceeded EIP-170. Reduced the deployed size by using canonical fixed-length CID prefixes, bounding parser arithmetic, sharing the body encoding, and copying SVG and escape text into preallocated memory. `test_RuntimeFitsMainnetCodeSizeLimit` guards the cap in the required test command. | Fix pending independent retest |

The proof recovery entry point is a policy choice for LC-01. The contract cannot infer from a
hash whether the proof is retrievable, so after the grace period a contributor can choose
the first order's parent even if usable proof bytes exist. The contribution and time gate
bound that permission. The encoder still uses the original objective, message order, site and
card instructions, and the post-success publication flag. Recovery uses the same service
authorization as a continuation. A timeout applies only after a request exists.

## Checks

Local tests used Forge 1.9.0, pinned solc 0.8.28, Cancun and 200 optimizer runs, with the
repository configuration.

| Command | Outcome |
| --- | --- |
| `sh tools/forge-test.sh` (starting tree) | Exit 0. 252 passed, 0 failed, 0 skipped. |
| `sh tools/forge-test.sh` (repair) | Exit 0. 257 passed, 0 failed, 0 skipped. |
| `forge build --offline --use tools/solc/solc-linux-amd64-v0.8.28 --sizes src/Changeme.sol` | Exit 0. Runtime 24,293 bytes, 283 below EIP-170. Initcode 24,769 bytes, 24,383 below its limit. Forge emitted lint warnings for casts, timestamps, unused tuple fields, loop variable initialization and events after external calls. |
| Pinned `solc --standard-json` with the starting Git source blobs and the same optimizer, EVM and remappings | Exit 0. Starting runtime 25,602 bytes, 1,026 over EIP-170. Starting initcode 26,078 bytes. |
| `forge test --offline --use tools/solc/solc-linux-amd64-v0.8.28 --match-path test/audit-lifecycle/AuditLifecycle.t.sol --match-test Check -vv` | Exit 0. Three passes. First delivering MockIntake stipend within 100-gas search precision was 135,253 for a cold 128-byte URI. Harness-inclusive `Intake.complete` measurement was 187,645 gas. Ordering with a 16,384-byte proof took 4,151,933 gas. |
| `forge fmt --check $(git diff --name-only -- '*.sol')` and `git diff --check` | Both exit 0. |
| `node tools/check-audit.mjs audit/money/findings.json`, `node tools/check-audit.mjs audit/lifecycle/findings.json`, `node tools/check-audit.mjs audit/conformance/findings.json` | All exit 0. Validator reports 0, 10 and 1 findings respectively in the historical files. |
| `curl -sS -H 'Content-Type: application/json' --data-binary @<input> https://api.imd.fun/requests/check` | HTTP 200 on all six inputs. See detailed outcomes below. |
| `cast call --block 26539605 --rpc-url https://ethereum-rpc.publicnode.com 0x00000000000C2E074eC69A0dFb2997BA6C7d2e1e 'resolver(bytes32)(address)' 0xc6b13660620ed6a877c2494c7be2cdfdd507666f344d3c004656e51cb7fe5fc8` | Exit 0. Zero resolver for `made-by-chat.identitymd.eth`. |
| `cast call --block 26539605 --rpc-url https://ethereum-rpc.publicnode.com 0xa43e6f75ee006411f79ac1c84120606c2330de82 'callbackGas()(uint64)'` | Exit 0. 200,000 gas at the checked block. |

The five previous body inputs are under `test/body/receipts/`. Open, continue, explicit
retry after success, and explicit retry before success with the unhosted parent each had
zero blockers. The explicit retry before success with the hosted parent had one
`invalid_input` blocker requiring `ipfs: true` to retain that project's site name. The new
four-message [recovery input](recovery.input.json) had zero blockers in the
[checker response](recovery.response.json). The lifecycle regression pins the exact
Keccak-256 of the onchain body for that case and confirms that empty retry emits the same
body. Existing body fixture tests still pass byte for byte.

## Mainnet proof evidence

Used `cast logs --rpc-url https://ethereum-rpc.publicnode.com --from-block 26530000 --to-block 26539605 --address 0xa43e6f75ee006411f79ac1c84120606c2330de82 <event> --json` for the
Intake `Requested(bytes32,address,bytes32,bytes,address,bytes4,address,uint256)` and
`Completed(bytes32,uint8,bytes32,string,bool)` events. Both commands exited 0.
The matching `job.open@job-1` request was
`0x2503bcfdbdc961da40094501b1a4609bb9ebec53f2f13667eee507bb37706a84`.
It was ordered at block 26,532,409 and completed at block 26,532,427 with status 0 and
`delivered=true`. Its body used `create-image`. [Requested transaction](https://etherscan.io/tx/0x8c4ae411dffda0041f92f94b2432a6760cecbb1df0f4b4cb6b8948ca09079b5e) ·
[Completed transaction](https://etherscan.io/tx/0x3e2f407444900f0c11d2e48ebd19569770f2ccf62fb47901e03cdbcee93df558)

The gateway GET returned HTTP 200 with 815 raw bytes. `cast keccak` of the hex-encoded
bytes returned the event's `0x78de85a1c4445a4bb0e4de5e02f3ce583953697013be6d1a84ef623532715376`.
`ResultProof.verifyAndExtract` returns the top-level ID
`8128468f-61fd-4fab-9d13-4ab2f2c6e7e8` in the pinned regression.
[Published result.json](https://imd-ipfs.xyz/ipfs/bafybeicfbpfifmpbub4b4gwzbkkfgnzd6nd6pohhotmdtajufprb6x6o6u/result.json)

## Remaining release checks

- Independent retest of the repaired sourceHash and review of the recovery-parent choice,
  the settlement race and reliance on Intake's writer and gas stipend. Lower or future
  incompatible stipends can still lose a callback that Intake will only attempt once.
- Verify a real Intake `build-website` result and the site's ability to fetch the exact
  proof bytes. Verify paid continuation authorization for the contract's own project head,
  including compatible retry and recovery parents.
- Verify initial publication to `made-by-chat`, a usable onchain ENS resolver/contenthash at
  the exact node, correct per-round CID and screenshot attribution, and the static site's
  end-to-end rendering and wallet flow. Checker responses alone leave these release checks open.
