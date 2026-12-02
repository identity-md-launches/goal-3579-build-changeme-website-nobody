# LC-10 website result and continuation evidence

**Disposition: the real build-website proof format is validated; LC-10 remains open for an executed paid continuation by the Changeme contract.** No paid order was placed and no contract was deployed.

## Mainnet build-website proof

The public completed build is [Adam the goat, job `83037b2a-00ec-4f10-9019-d80d9ac76f6d`](https://explorer.imd.fun/jobs/83037b2a-00ec-4f10-9019-d80d9ac76f6d). The explorer identifies the task as a one-page website, shows the `build-website` node built and reviewed, and links its hosted site. This is a website build, not a create-image sample.

The matching mainnet Intake `Requested` record is transaction [`0x678aae24e3b4287226a15663f0583b110c33f4b7a4325f23a9bc190b1275dec5`](https://etherscan.io/tx/0x678aae24e3b4287226a15663f0583b110c33f4b7a4325f23a9bc190b1275dec5), block 26,217,312. Its decoded body is `{"objective":"Build a one-page website: Adam the goat","skill":"build-website","host":true}`, action `job.open@job-1`, payer `0xae7e3107d621d4574cdd74950fc090cea6d2655c`, and amount 0.5 IMD. `GET /intake/1/<request-tx>` associates this request with the same job ID.

The matching `Completed` log is transaction [`0x47162d832dc38bf5a374039b8e23338c9b5f5bfd61f70a52249778ceeebdc722`](https://etherscan.io/tx/0x47162d832dc38bf5a374039b8e23338c9b5f5bfd61f70a52249778ceeebdc722), block 26,217,478. Its request ID is `0xffe6e2fcb42d088bdfe48941e8c54aea407337ffed5403790985246e99608c5e`, status is 0, `delivered=true`, and resultHash is `0xf8f7052c673c8f73842a601ac4f97252c2b1f9e2afe0b11e1b7779aae1f664e4`. The completion URI is `ipfs://bafybeidl3kw6benbdlcuivwgkfxblvqq2qk25xxocfet7elunazcsclypa/result.json`.

The saved raw fixture [`fixtures/83037b2a-result.json`](fixtures/83037b2a-result.json) was retrieved from that completion URI through `https://imd-ipfs.xyz/ipfs/…/result.json`. It is 754 bytes of valid UTF-8 JSON, compact (no inter-token whitespace), parses as one JSON object, and has exactly one `jobId` string, `83037b2a-00ec-4f10-9019-d80d9ac76f6d` (36-byte UUID). `cast keccak --` over those exact bytes equals the onchain resultHash. The size is below the contract's 16,384-byte proof limit; the result is suitable for the specified hash-and-find-jobId interface.

Retrieval paths are not interchangeable. The completion's IPFS URI returned the matching raw bytes. The live API `GET /jobs/83037b2a-00ec-4f10-9019-d80d9ac76f6d/result` returned a different 814-byte document (`fixtures/job-result-api.json`): its Keccak is `0x5c70678adaaadd0381a4d7b62b7ced014834d31c1c0c4c95354b4ade242b7299`, not the completion hash. Therefore this API representation cannot be attached as the proof for this completion. Fetch and hash the exact `result.json` URI bytes (or another retrieval that returns byte-identical content) before attaching.

All preserved fixture SHA-256 values:

| File | SHA-256 |
| --- | --- |
| `fixtures/83037b2a-result.json` | `8cf9f2d2cb0037b7d3cdbe27f91a10c5cc71b143f3db491068e140efcd27f5b2` |
| `fixtures/requested-log.json` | `f6c006b9fdd292e6f77df575e9e7da0ec17a009b1f056052865d5aa2739a5473` |
| `fixtures/completed-log.json` | `5e9e4402a9a03db0cfe3f3eba7b2ad8a7765d2dbf4f858842a4d7be374a484a3` |
| `fixtures/intake-request.json` | `91856448262a5db36e624e03b58f8638f48943170de951e7fa064a72bc9eb2c5` |
| `fixtures/job-metadata.json` | `dbec83c1a99cb64b0b644e2bb2f4e0bc3c1b44fd3ce60f45eca399b46707eba9` |
| `fixtures/job-result-api.json` | `781739a4f9cb941f2f7457f7c418e8edf2f9f3c637ac697cdfa557768df87437` |
| `fixtures/continuation-check.input.json` | `1b37f2f06d422fab66478b0e85198e058a63c6cf52a082e426918f8a261ae12a` |
| `fixtures/continuation-check.response.json` | `c2aaa936b2eaab81e362a68b19a43ff4b5321450366d0020989fc59d0fc22de5` |

## Continuation requester and authorization

The public [IMD API documentation](https://imd.fun/docs/api/#continuing-a-project) says a `job.continue` is only payable by the wallet that paid for the project (`paidBy`); other payers receive `payer_not_owner`. It also requires `parentJobId` to be the project's newest job (`project.head`), completed or blocked, while nothing else runs. The documented payer is the address that called the Intake, including when that caller is a contract. Thus, for this goal, the contract must open the first project through Intake and must itself call Intake for continuations. An EOA-created public sample cannot stand in for that authorization.

I submitted the preserved candidate body to the public `/requests/check` endpoint using the sample job as parent. It returned HTTP 200, `blockers: []`, and `owner: 0xae7e3107d621d4574cdd74950fc090cea6d2655c`. That is only static body/project validation: the checker accepted an input and reported the sample's owner; it did not authenticate or execute payment from the eventual Changeme address. No Changeme contract is deployed and no Changeme-owned project or paid continuation exists. The required contract-specific authorization and paid execution remain unresolved. The check also did not establish parent-head behavior after a blocked continuation or prove that the future project's head will remain usable.

## Reproduction and outcomes

Commands run from the repository root (all successful unless noted):

| Command | Outcome |
| --- | --- |
| `curl -fsSL https://api.imd.fun/jobs/83037b2a-00ec-4f10-9019-d80d9ac76f6d` | HTTP 200; completed public job metadata; `template: skill:build-website`. |
| `curl -fsSL https://api.imd.fun/intake/1/0x678aae24e3b4287226a15663f0583b110c33f4b7a4325f23a9bc190b1275dec5` | HTTP 200; Intake request, job ID and completion metadata correlate. Preserved as `fixtures/intake-request.json`. |
| `cast logs --rpc-url https://ethereum.public.blockpi.network/v1/rpc/public --from-block 26217312 --to-block 26217312 --address 0xa43e6f75ee006411f79ac1c84120606c2330de82 'Requested(bytes32,address,bytes32,bytes,address,bytes4,address,uint256)' --json` | Exit 0; decoded body selects `build-website`, payer, action, amount and request ID recorded above. |
| `cast logs --rpc-url https://ethereum.public.blockpi.network/v1/rpc/public --from-block 26217478 --to-block 26217478 --address 0xa43e6f75ee006411f79ac1c84120606c2330de82 'Completed(bytes32,uint8,bytes32,string,bool)' --json` | Exit 0; exact request ID, resultHash, URI, status 0 and delivered flag recorded above. |
| `curl -fsSL 'https://imd-ipfs.xyz/ipfs/bafybeidl3kw6benbdlcuivwgkfxblvqq2qk25xxocfet7elunazcsclypa/result.json' -o audit/e4/website-evidence/fixtures/83037b2a-result.json` | HTTP 200; 754 raw bytes. |
| `cast keccak -- < audit/e4/website-evidence/fixtures/83037b2a-result.json` | Exit 0; exact match `0xf8f7052c673c8f73842a601ac4f97252c2b1f9e2afe0b11e1b7779aae1f664e4`. |
| `node` JSON/UTF-8/UUID scan of the raw fixture | Exit 0; valid UTF-8 and JSON, one matching 36-byte `jobId`, 754 bytes. |
| `curl -fsSL https://api.imd.fun/jobs/83037b2a-00ec-4f10-9019-d80d9ac76f6d/result` then `cast keccak` | HTTP 200; hash `0x5c70678adaaadd0381a4d7b62b7ced014834d31c1c0c4c95354b4ade242b7299` mismatches the completion. Do not use as proof. |
| `curl -H 'Content-Type: application/json' --data-binary @audit/e4/website-evidence/fixtures/continuation-check.input.json https://api.imd.fun/requests/check` | HTTP 200, no blockers; reports sample owner EOA. Validation only; no order/payment. |
| `cast logs` against `https://ethereum-rpc.publicnode.com` at the historical block | Failed: provider returned HTTP 403 requiring an archive-request token. The same read-only log queries succeeded using BlockPI's public RPC. |

Source provenance for the reviewed contract tree: commit `183f60ba8cee511c5163ad058d1a141c2dfce78a`, `changeme-source-v1` SHA-256 `811385172aa89f875df95590d22c2068ba36100bb17849f71b29957155f42730` (62 source entries). This investigation changes no contract source.

## Finding and remaining evidence

**LC-10 — Medium, open.** A real, mainnet-completed `build-website` result now validates raw encoding, size, jobId location, exact Keccak binding and the canonical IPFS retrieval path. The API's alternate result route demonstrably returns different bytes. Public service documentation specifies same-payer continuation and project-head authorization, and the checker accepts the candidate body. Still missing is a paid `job.continue` executed by the actual Changeme contract from a project opened by that address, plus proof that the deployed website fetches and attaches those same bytes. The contract does not yet exist, so this final evidence cannot be produced in this investigation. This report is not deployment authorization.
