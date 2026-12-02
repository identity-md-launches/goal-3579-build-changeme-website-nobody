# Run the Changeme shell

Serve `dist/` over HTTPS with `index.html` as the directory entry point. Serve
modules as JavaScript and CSS as `text/css`. When mounting under a prefix, use the
trailing slash, for example `/site/`. Module, style, read RPC and proof paths
resolve relative to the shell. The deployment manifest has the fixed origin-root
path `/deployment.json` defined by the shared API.

A static host with only the files in `dist/` displays the read-only shell and chat
without a configured deployment. To enable verified reads after a separately
authorized release, serve the real manifest and the following same-origin
endpoints. Both endpoints are hosting dependencies.

| Endpoint | Required behavior |
| --- | --- |
| `POST ./rpc` | Read-only Ethereum mainnet archive JSON-RPC. Support `eth_chainId`, `eth_getBlockByNumber`, `eth_getCode`, `eth_call` and `eth_getLogs` at explicit block tags. Return standard JSON-RPC 2.0 responses with the matching ID. Keep signing and transaction submission on the selected wallet provider. |
| `GET ./ipfs/{CID}/result.json` | Serve the unchanged response bytes from the fixed HTTPS gateway path `https://imd-ipfs.xyz/ipfs/{CID}/result.json`. Validate the canonical CID, reject upstream redirects, enforce a decoded 32 KiB limit, and set `X-Changeme-Proof-Source` to the exact canonical upstream URL after successful retrieval. Restrict the relay to this path shape and fixed upstream. |

The HTML constrains browser fetches to the shell origin. The proof relay keeps
that CSP intact. The browser checks the same-origin response URL and upstream
attestation and then independently verifies the exact bytes against the accepted
on-chain hash. A missing relay or different bytes disables proof-dependent actions.
See the manifest fields and runtime checks in [SITE-API.md](SITE-API.md).

The shell reads current canonical state on startup, every 12 seconds while visible,
on focus, on account changes and after wallet actions. Chat includes a manual
refresh. Read errors leave the last view marked stale and disable writes until
another coherent read succeeds. Wallet review uses the selected provider's
verified mainnet head. The wallet may require an exact approval followed by a
separate signature for the action. Chain state can change before inclusion.

Version controls follow the newest accepted success until an explicit selection.
Versions are ordinal over successful rounds. An accepted round without a saved
CID displays an unavailable historical page. The in-frame page is sandboxed and
the shell supplies a separate same-tab link to the validated initial destination.
Verify production response CSP and Permissions-Policy, including response-level
`frame-ancestors 'none'`, and the gateway and generated-document delivery controls
in the [frame handoff](../dist/frame/HANDOFF.md).

## Repeatable checks

From the repository root, run the dependency-free offline tests.

```sh
node --test web-checks/integration/*.test.mjs
```

The offline check imports the released entry point, exercises static file routing
and runs the production read and proof transports against an in-process fixture.
It checks pending, timeout, late acceptance, stale reads and proof integrity.
The fixture uses the compiled reviewed runtime and sits outside `dist/`.

Run the real-browser check with an installed Playwright Core ESM entry, a
Chromium executable and OpenSSL.

```sh
node web-checks/integration/browser.mjs /path/to/playwright-core/index.mjs /path/to/chromium
```

The browser runner generates a temporary localhost TLS certificate in
`test/scratch/`, loads the normal index from a prefixed static route, and uses an
isolated wallet fixture with deterministic contract state and receipts. Expected
gateway frame requests receive local fixture HTML via browser routing. Browser
context requests to other external destinations are aborted. The runner prints
layout bounds and scenario outcomes as JSON.

## Recorded local evidence

The required integration glob passed 3 tests. The full web-check glob
`node --test web-checks/*/*.test.mjs` passed 80 tests. Playwright Core 1.58.2
and Chromium 143.0.7499.0 passed the local HTTPS run. The browser exercised
the no-deployment and empty verified states, explicit connection, cancel and
draft preservation, attributed messages, one per wallet, exact ordinary and
fifth-message approvals, push, the pending lock, a late accepted result, proof
hash rejection and byte-exact attachment, saved-version navigation, retry with
an explicit job ID, zero-IMD timed skip, and stale-read recovery. The provider
recorded 11 fixture transactions. The saved frame reported an opaque origin
and no injected wallet. The browser reported zero uncaught page errors and
zero unexpected external requests.

Chromium measurements use CSS pixels and an 800 px viewport height. Both page
and chat scroll widths matched their client widths in all three cases.

| Viewport width | Page scroll width | Chat client / scroll width | Chat x extent | Chat y extent | Frame y extent | Bar y extent |
| --- | ---: | ---: | --- | --- | --- | --- |
| 320 | 320 | 286 / 286 | 22.5 to 312.5 | 39 to 734 | 2 to 651 | 740 to 800 |
| 390 | 390 | 356 / 356 | 22.5 to 382.5 | 39 to 734 | 2 to 669 | 740 to 800 |
| 1440 | 1440 | 416 / 416 | 1005 to 1425 | 34.5 to 729.5 | 2 to 687 | 740 to 800 |

## Release requirements

This integration uses the last known reviewed source and the shared deployment
verification. The default distribution has no deployment manifest. The local
browser fixture does not establish real gateway availability, redirect confinement,
production security headers, wallet device compatibility, or live Ethereum
behavior. Those require independent review with the real release environment.
The goal also requires exact-body checker receipts, a real paid continuation
with retrievable proof, and correct ENS/CID attribution and card publication.

Open IDs from the latest independent ledger and the chain adapter remain
`LC-01`, `LC-02`, `LC-04`, `LC-08`, `LC-10`, `CONFORMANCE-001`,
`FINAL-SITE-01`, `E4P-01`, `E4P-02` and `CHAIN-01`. This target made no
deployment, paid order or publication. See the [audit ledger](../audit/LEDGER.md)
and [chain evidence](../web-checks/chain/EVIDENCE.md).
