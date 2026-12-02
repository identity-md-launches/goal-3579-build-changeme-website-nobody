# Changeme order bodies

`src/body/OrderBody.sol` is an internal Solidity library. The engine can call
`validateMessage(string)` before recording or charging for a message. The validator
reverts with `InvalidMessage` unless the input is 1–80 bytes of ASCII lowercase letters,
digits, space, or `.`, `,`, `!`, `?`, `-`. It preserves every allowed byte,
including leading and trailing spaces.

`encode(uint256 round, string[] messages, bool hasSuccess, bytes parent)` returns
`(bytes32 action, bytes body)`. Give it the one-based round and the one to five
messages in slot order. Use the same returned action for `priceOf(action, IMD)` and
`requestWithFailure`. Each message is individually bracketed and adjacent brackets
are separated by one space. Both card placeholders use the round number in decimal.
The body is the compact UTF-8 input object with `skill: "build-website"`, the full
`objective`, `ipfs`, and `parentJobId` for continuations. The allowed message and
job ID bytes can be embedded verbatim as JSON string contents.

| Order | Intake action | `ipfs` | `parentJobId` |
| --- | --- | --- | --- |
| First build or later round before any success | `job.open@job-1` | `"made-by-chat"` | omitted |
| Normal order after a success | `job.continue@job-1` | `true` | ID from verified prior result proof |
| Empty-parent retry before any success | `job.open@job-1` | `"made-by-chat"` | omitted |
| Empty-parent retry after a success | `job.continue@job-1` | `true` | original round's proof-derived parent |
| Explicit-parent retry before any success | `job.continue@job-1` | `"made-by-chat"` | supplied ID |
| Explicit-parent retry after a success | `job.continue@job-1` | `true` | supplied ID |
| Delayed proof recovery after a success | `job.continue@job-1` | `true` | supplied original ID |

`encodeRetry(round, messages, hasSuccess, originalParent, overrideParent)` uses the
original round parent when the override is empty. The engine supplies the same round,
messages and success flag used for the original order. Before any success,
`originalParent` is empty. After a success, the engine verifies raw result bytes
with `ResultProof.verifyAndExtract` for the first order of the round and can keep that
proof-derived parent for the round's default retries. The library accepts job IDs
in 36-byte 8-4-4-4-12 hex form and reverts with `InvalidParent` on malformed IDs or
a missing continuation parent after a success. The library also reverts on round
zero or a message count outside one to five.

An explicit retry parent is scoped to the current attempt. Empty retries use the
round's original order even after an explicit attempt. Replaying a previous explicit
attempt requires the caller to supply its parent again. The initial proof recovery
order sets the original parent and uses the same encoder as a normal continuation.

## Check receipts

`test/body/receipts/` contains the POST envelopes and the HTTP status and JSON
response from [the request checker](https://api.imd.fun/requests/check). The checker
takes the unversioned action and the onchain body as its `input` object. For example:

```sh
curl -sS -H 'Content-Type: application/json' --data-binary @test/body/receipts/open.input.json -w '\n%{http_code}\n' https://api.imd.fun/requests/check
```

| Fixture | HTTP | Checker outcome |
| --- | --- | --- |
| `open` | 200 | No blockers |
| `continue` | 200 | No blockers |
| `explicit-before-success` | 200 | No blockers for a public parent with no IMD-hosted site in the checker summary |
| `explicit-before-success-hosted-parent` | 200 | Blocked because the parent already has the `plain-page-test` site name and requires `ipfs: true` |
| `explicit-after-success` | 200 | No blockers |
| `recovery` | 200 | No blockers for the four-message continuation example |

Empty retries reproduce the `open` or `continue` fixture byte for byte and share
their receipts. `BodyFixtures.sol` embeds all five input objects. The Solidity
tests compare the exact body bytes offline and require no fixture file permissions.
They also cover the ASCII alphabet, message bounds, malformed parents, slot order,
skipped initial rounds and the maximum round number.
The recovery input and its result are recorded in [the repair report](../audit/repairs/REPORT.md).

The [current engine-emitted receipts](../audit/e4/publication-repair/evidence/request-checks.json)
cover 13 order paths, including recovery and empty retries after explicit overrides. Each
receipt links the exact emitted body, checker envelope and response by SHA-256 through the
[body manifest](../audit/e4/publication-repair/evidence/emitted-bodies.json).
The hosted-parent pre-success refusal remains open as LC-08.

## Release gate

- The parent IDs are public completed website project heads. The checker identified
  distinct owners for both heads. These receipts are checks of public example
  bodies, and paid continuation authorization for the eventual Changeme contract
  remains unverified. Confirm that the real onchain requester can continue from its
  own proof-derived project head and which, if any, explicit recovery parents it
  is authorized to continue. No paid request was submitted in this target.
  [Public unhosted parent](https://api.imd.fun/jobs/6c283b0c-103c-43a4-a4f8-bb78284b009e) ·
  [Public hosted parent](https://api.imd.fun/jobs/4c4b6b52-15da-498c-8548-54561a2a340f)
- The named IPFS value can pass checking against a parent without an existing site
  binding. The hosted-parent refusal remains an availability constraint for
  pre-success recovery. Confirm a compatible and authorized recovery parent, or
  resolve the service constraint before release. The receipt does not establish
  that an actual request can reserve or publish `made-by-chat`.
- Engine integration, real deployment admission and independent review remain
  separate goal gates.
