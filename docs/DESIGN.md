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
failed state. A request records `orderedAt`; if no callback arrives by `orderedAt + 1 day`, anyone
may call `markTimedOut`. That timestamp begins the failed-round skip clock. An Intake failure
callback starts the same skip clock at callback time. `skip` becomes available one day after
`failedAt`, invalidates the request id, and advances the round. A callback after timeout remains
valid until retry or skip: it can still resolve the failed round. Retry replaces the active request
id, so a later callback for the older id is ignored. Skip also invalidates the id, so late results
cannot revive it.

## Proofs and retry parents

For an order after a successful build, `add` requires the raw result JSON as proof. The engine
checks its exact keccak-256 against that successful round's stored `resultHash` and uses the
`jobId` found by `ResultProof` as the `job.continue` parent. The parser runs only in the ordering
transaction, never in callbacks. Proof bytes are consumed as call input and not retained; the next
successful callback replaces the hash a future order must authenticate against. First build uses
`job.open` and `ipfs: "made-by-chat"`; later
builds use `job.continue` and `ipfs: true`.

`retry("")` repeats the round's original parent. `retry(jobId)` accepts a 36-byte explicit job id;
other nonempty bytes are treated as raw result JSON and must authenticate against the last successful
result hash. An explicit retry parent is used only to encode that request and is never saved as the
round's default. Thus a later empty retry repeats the original parent. Before any success, an
explicit parent uses `job.continue` while retaining the initial `"made-by-chat"` IPFS setting.

## Callbacks, URI, and versions

Only the fixed Intake may call `onResult` or `onFailure`, and the request id must be known. Callback
work stores the result hash, clipped URI, and outcome state and emits the outcome. Result URIs are
clipped to 128 bytes before storage and emission. The round cursor packs active and last-successful
round numbers into one storage word, keeping both callback paths within Intake's 200,000 gas
stipend. A zero result hash is treated as a failure. The callbacks do not parse JSON, resolve ENS,
or invoke other contracts.

When an order is prepared, the engine attempts to save the current last-successful version CID; the
operation is best effort and cannot block ordering. Anyone may call `save` to retry the ENS read for
the last successful round. The inherited resolver caps the full read at 60,000 gas and declines to
store an absent, malformed, repeated, or stale CID. Cards use their onchain SVG until a CID exists,
then use `ipfs://{CID}/cards/{ROUND}.png`.
