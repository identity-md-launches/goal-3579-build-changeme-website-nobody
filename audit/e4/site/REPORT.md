# FINAL-SITE-01 outer-site integration review

The workflow request and interface specification are ready. **FINAL-SITE-01 remains open, high severity**. The reviewed commit has no outer shell or browser acceptance suite. All 18 cases in [acceptance.json](acceptance.json) are pending. The work here produced documentation and checked source and fixture evidence. It did not deploy a contract, publish a site or place a paid order.

## Reviewed evidence

The batch board and checkout both reported `723bb76e9ddd66fb2a1097d40e949068c8e8d596`, with publication repair landed. The source fingerprint uses the `changeme-source-v1` framing from [check-release.mjs](../../../tools/check-release.mjs), hashing sorted tracked paths from `src`, `lib`, `foundry.toml`, `remappings.txt` and `tools/solc` with Git mode and binary SHA-256 of each blob. The 62-entry digest is `45455d738dc3859a230c64b8218889f4f61a00acecfd9c53172021b140f4b7b7`.

The [shell workflow request](../../../docs/FRONTEND.md) uses the compiled contract as the ABI authority and references the fixed Intake and IMD ABI. Comparing signatures found exactly one API discrepancy: `docs/ABI.json` advertises `recoverProof(bytes,uint256)`; the current source compiles `recoverProof(bytes)`. An exported-ABI client would submit the wrong selector. Regeneration is part of the board's separate release handoff scope. The workflow must bind the refreshed ABI to verified deployment metadata, with live writes unavailable until that input exists.

The public fivewords HTML and the linked stylesheet returned successfully. The reference uses a light gray canvas, white surfaces, black square outlines, system monospace, compact controls and underlined links. The request carries forward these traits, substitutes the requested `#BFE3FF` for yellow and specifies the shell layout and real initial state. Visual matching is pending. [Reference page](https://fivewords.imd.site/) · [Reference stylesheet](https://fivewords.imd.site/assets/index-DeGZKAE3.css)

A public completed website fixture establishes the raw-byte requirement. The 754-byte IPFS result hashes to `0xf8f7052c673c8f73842a601ac4f97252c2b1f9e2afe0b11e1b7779aae1f664e4`, matching its stored Intake log. The 814-byte jobs API response hashes to `0x5c70678adaaadd0381a4d7b62b7ced014834d31c1c0c4c95354b4ade242b7299`. The handoff calls for binary fetch and hash checking before approval, scoped log fallback for clipped URI and exact byte attachment. A fixture match supplies no evidence of browser CORS, live payment authorization or deployed proof attachment. [Prior website evidence](../website-evidence/REPORT.md)

## Release dependencies

| ID | Disposition at handoff |
| --- | --- |
| FINAL-SITE-01 | Open. The static shell, wallet and frame tests, both exact publication names and paired integration evidence are pending. |
| LC-01 | Open residual. Shared hash-bound parser repair does not rescue unavailable, oversized or unusable proof. An unordered round has no retry/skip escape. |
| LC-02 | Open residual. Intake stipend control and no callback replay can leave the round timed out despite a service completion. |
| LC-04 | Open residual. Intake success arguments are unbound to the selected completion. UI correlation can expose disagreement but cannot repair the callback protocol. |
| LC-08 | Open. Exact pre-success override with a hosted parent returns `invalid_input` in the preserved checker evidence. Parent availability and same-payer/head compatibility are unverified for the real contract. |
| LC-10 | Open. Real website result bytes are demonstrated. Paid continuation by Changeme and deployed browser proof attachment remain unverified. |
| CONFORMANCE-001 | Open. Current code prevents later misattribution when an order overtakes an unsaved success by closing later snapshots. Correct and complete mainnet round-to-CID attribution remains unverified. |
| RC-01 | Repaired in the reviewed source using the shared authenticated parser; independent disposition remains with the review targets. The old ABI export still needs regeneration. |

See the [ledger](../../LEDGER.md), [proof repair](../proof-repair/REPORT.md), [callback repair](../callback-repair/REPORT.md) and [publication repair](../publication-repair/REPORT.md). Outer CSP restricts frame destinations. Child document subresources and same-host historical path integrity require publication controls and browser evidence. Static hosting that cannot enforce the required policies leaves acceptance pending or failing. A successful report check only validates report structure. The original goal requires independent review, a reentrancy guard, a test for each rule, and closure of all findings before deployment.

## Local checks

| Command or inspection | Outcome |
| --- | --- |
| `curl -fsSL` on the batch board and `git rev-parse HEAD` | Exit 0. Identified the same commit and landed predecessor targets. |
| `curl -fsSL` on the fivewords HTML and linked CSS | Exit 0. Visual reference inspected from source. |
| `git archive HEAD \| tar -x -C test/scratch/site-handoff` and, in that clean export, `forge inspect --offline --use tools/solc/solc-linux-amd64-v0.8.28 src/Changeme.sol:Changeme abi --json` | Exit 0. A Node set comparison against `docs/ABI.json` identified only the recovery signature change. |
| `sh tools/forge-test.sh` in the clean export | Exit 0. 272 passed, 0 failed, 0 skipped. Contract regression coverage only. |
| `cast keccak -- < fixture` for the raw result and jobs API fixture, plus `wc -c` | Exit 0. Sizes and hashes above. |
| `node tools/check-audit.mjs audit/e4/site/findings.json` | Exit 0. Structural audit schema check. |
| Local Node assertions on matrix and result, plus `git status --short --untracked-files=all` | Verified 18 unique pending rows, cross-reference to FINAL-SITE-01, result limits, and allowed paths. |
