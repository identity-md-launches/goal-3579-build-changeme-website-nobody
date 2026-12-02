# Changeme round engine

`Changeme` is the single unowned ERC-721 and round engine. It inherits `ChangemeCards`,
`ReentrancyGuard`, and `VersionCids`; the only external services it calls are the fixed IMD,
Intake, and ENS addresses from their landed modules. It has no constructor arguments or privileged
entry point.

## Message and payment accounting

A message is validated before collection or minting. There are at most five messages and a wallet
may submit once per round. For a quoted action price `P`, each add collects `ceil(P / 5)` IMD.
Contributions are recorded in the round. At order time the engine quotes the actual action again
and collects `max(0, currentPrice - contributions)` from the caller who caused the order. This
means an Intake price increase is covered by the final caller; a decrease leaves excess IMD in the
contract, since there is no refund rule. The engine approves Intake for exactly the current request
price, and Intake pulls that amount atomically. A retry is a new purchase: its caller pays the
entire then-current price, independently of the initial round contributions.

## Round states and clocks

A round stays current while its request is pending or failed. No add can run while pending or in a
failed state. A request records `orderedAt`. Silence reaches the failure boundary at
`orderedAt + 1 day`, when the views report failure. Anyone may record it with `markTimedOut`,
and `retry` and `skip` can record it in the same transaction. An Intake failure callback before
the boundary starts the skip clock at callback time. `skip` becomes available one day after
`failedAt`, invalidates the request id, and advances the round. A callback after timeout remains
valid until retry or skip: it can still resolve the failed round. Retry replaces the active request
id, so a later callback for the older id is ignored. Skip also invalidates the id, so late results
cannot revive it. Transaction order settles a race between a late callback and an eligible retry
or skip. An authorized callback reported as delivered by Intake might therefore leave no build
result on Changeme. Consumers can match the active request and Changeme's `BuildResult` event to
determine which result took effect.

## Proofs and retry parents

For an order after a successful build, `add` requires the raw result JSON as proof. The engine
checks its exact keccak-256 against that successful round's stored `resultHash` and uses the
`jobId` found by `ResultProof` as the `job.continue` parent. The parser runs only in the ordering
transaction. The next successful callback replaces the hash a future order must authenticate
against. Normal builds before any success use `job.open` and `ipfs: "made-by-chat"`. Normal
builds after a success use `job.continue` and `ipfs: true`. Before the first success, `add`
rejects an unexpected proof.

After a success, `proofRecoveryAt()` reports the opening time for recovery on an unordered round
with at least one message. One day after the latest recorded contribution, any wallet that
submitted a message in that round may call `recoverProof(proof)`. It orders the existing
messages as a continuation, using those contributions and charging the caller the difference to
the current continuation price. The parent comes from exactly the same call a normal order makes,
`ResultProof.verifyAndExtract(proof, resultHash)`: the raw bytes must hash to the last success's
`resultHash` and the parent is the one semantic `jobId` of that JSON (whitespace, nesting and
escapes decoded). Recovery therefore can never pick a different parent than `add` would, and no
caller can name a job outside the result (RC-01, audit/e4/proof-repair). This first order sets the
round's original parent so empty retries can repeat it. Regular proof-based fifth adds and pushes
remain available until one transaction orders the round. Proofs up to 32 KiB order within about
8.5M gas. A result whose raw bytes nobody can supply, a result without a single agreeing `jobId`,
or one above 32 KiB cannot order: no request exists, so the timeout, retry and skip rules cannot
release the round. This residual LC-01 conflict is documented in audit/e4/proof-repair/REPORT.md.

`retry("")` repeats the round's original order. A nonempty `retry(jobId)` must be a 36-byte
UUID and sets a parent for that attempt. A retry override lives in the request and its events.
It never replaces the round's original parent. Before any success, an explicit retry uses
`job.continue` with `ipfs: "made-by-chat"`. The documented Intake parent and publication
constraints also apply to proof recovery. See [body receipts](BODIES.md).

## Callbacks, URI, and versions

Only the fixed Intake may call `onResult` or `onFailure`, and the request id must be known. Callback
work stores the result hash, clipped URI, and outcome state and emits the outcome. Result URIs are
clipped to 128 bytes before storage and emission. The success hook checks Intake's completion
flag for the supplied active request. Intake exposes no per-request result hash or URI for
comparison, so those values rely on its authorized writer. The URI length shares a storage word
with round state, and up to four additional words hold the URI. The round cursor packs active and
last-successful rounds into one word. A zero result hash is treated as a failure. A successful
resolution clears timeout state, and a retry starts with fresh failure and URI fields. Intake's
stipend and the absence of replay make the minimum delivery gas a release gate.

When an order is prepared, the engine attempts to save the current last-successful version CID; the
operation is best effort and cannot block ordering. Anyone may call `save` to retry the ENS read for
the last successful round. The inherited resolver caps the full read at 60,000 gas and declines to
store an absent, malformed, repeated, or stale CID. Cards use their onchain SVG until a CID exists,
then use `ipfs://{CID}/cards/{ROUND}.png`.

`messageAt(round, slot)` takes the one-based slot from the message event or card and reverts
with `InvalidSlot` for zero or a slot past the recorded messages.
