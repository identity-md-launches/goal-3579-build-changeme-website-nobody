# e4 repairs — mapping of review findings to fixes or dependencies

Target `repair`, batch `changeme-remediation-e4`. Inputs: `audit/e4/protocol/findings.json` and
`audit/e4/money/findings.json`. Both are preserved unchanged, along with their evidence and
reproduction tests. This report is a repair record. It is **not** an independent review: it closes
no finding, and it grants no permission to deploy. The original goal still applies: never deploy
with an open finding.

## Checked revision

- Commit `9599752fa5c066136bad0e5cce4912782ea3c616` (trunk at the start of this target).
- The changeme-source-v1 recipe (tools/README.md) at HEAD gives
  `45455d738dc3859a230c64b8218889f4f61a00acecfd9c53172021b140f4b7b7`. This is the `sourceHash`
  both reviews recorded for `10dba94`. `git diff --stat 10dba94 HEAD -- src lib foundry.toml
  remappings.txt tools/solc` is empty, so the source the reviews examined is the current source.
- `sh tools/forge-test.sh`: exit 0, `287 passed, 0 failed, 0 skipped`. This includes the retained
  reproductions in `test/audit-e4-protocol` (`test_E4_LC01_*`, `test_E4_LC02_*` with the 200k
  cold callback on real Intake bytecode, `test_E4_LC04_*`, `test_E4_LC08_*`, `test_E4P01_*`) and
  the ENS 60,000-gas read suites in `test/version`.
- `forge build --offline --use tools/solc/solc-linux-amd64-v0.8.28 --sizes --skip test`: Changeme
  runtime 24,528 B (48 B under EIP-170), initcode 25,004 B (24,148 B under EIP-3860).
- `forge fmt --check src`: exit 0.
- ABI: unchanged by this target. The compiled entry point is `recoverProof(bytes)`.

## Disposition per finding

| ID | Review status | Repair disposition |
|----|---------------|--------------------|
| LC-01 (High) | open, both reviews | **Unresolved, needs a requester decision.** The only remaining contract-side exits would be (a) ordering without an authenticated proof or (b) a timed refund/release of stranded contributions. (a) is the parent-substitution bypass the brief forbids. (b) adds a refund rule the goal does not state. Both are design changes the requester must authorise. Separately, the site must guarantee that the exact raw `result.json` is available (FINAL-SITE-01 / LC-10). Reproductions `test_E4_LC01_*` and `test_LC01_*` are kept passing as open-defect demonstrations. |
| LC-02 (Low) | open | **Unresolved, external.** Depends on Intake (owner-settable `callbackGas` with no floor; one-shot delivery). The fixed Intake address cannot be changed. Live stipend is 200,000, and the cold `onResult` fits (minimum 135,179). Needs either an Intake-side guarantee or a requester waiver. |
| LC-04 (Low) | open | **Unresolved, external.** The Intake success path does not bind its arguments to the completing id. Changeme already accepts only the Intake sender with the current request id. No contract-side binding is possible without trusting data the callback does not carry. Needs an Intake-side fix or a requester waiver. |
| LC-08 (Info) | open | **Unresolved, conflict between the goal and the service.** The goal text specifies ipfs `"made-by-chat"` for a pre-success override, and `/requests/check` rejects that for hosted parents. Switching to `ipfs:true` would substitute the IPFS policy, which the brief forbids. Requester decision needed. |
| LC-10 (Medium) | open | **Unresolved, delivery evidence.** This needs a deployed contract, a paid contract-owned continuation and live site proof retrieval. All of these are out of reach here (no deploy, no paid orders). |
| CONFORMANCE-001 (Medium) | open | **Unresolved, external.** At block 26540270 `made-by-chat.identitymd.eth` has no owner or resolver. ENS publication is up to the service. |
| E4P-01 (Medium) | open (protocol review) | **Unresolved, needs a requester decision or a service binding.** The latch `_versionHistoryAmbiguous` (src/Changeme.sol:50,173-177,262-266) is there to prevent the misattribution that publication-fix demonstrated. Once an order overtakes an unsaved success, an unlabelled ENS contenthash change cannot be attributed to a round. A "resume" rule would either bring back that misattribution or rely on a publication-timing guarantee the service has not given. The sound fix needs an authenticated round-to-CID binding from the service, for example a CID in the result, which would change the IPFS/ENS policy the goal fixes. Only 48 B of runtime margin also remains. No change was made, and `test_E4P01_*` stays as the open reproduction. |
| E4P-02 (Low) | open, owned by `handoff` | **Owned by another target.** `docs/ABI.json` (and the stale `recoverProof(proof, at)` text in `docs/DEPLOY.md:98`) belong to the `handoff` target on the board. The source interface did not change here, so `docs/FRONTEND.md` stays accurate (it already documents `recoverProof(bytes)`). |
| E4P-03 (Info) | resolved by protocol review | No action; the restored reproductions are `test_E4_LC02_*`. |
| FINAL-SITE-01 (High) | open | **Unresolved, delivery.** No deployed static site or wallet flow exists to verify. |
| LC-03, LC-05, LC-06, LC-07, LC-09, REPAIR-SIZE, RC-01 | resolved / retested by review | No action. Retested by the full suite above. |

## Result

This target found no code defect that can be repaired while staying within the goal and the brief's
constraints. No source, test or interface change was made, so no body evidence or frontend doc
needed a refresh. Still unresolved: LC-01, LC-02, LC-04, LC-08, LC-10, CONFORMANCE-001, E4P-01,
E4P-02 (handoff) and FINAL-SITE-01. Deployment remains blocked.
