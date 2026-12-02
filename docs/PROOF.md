# Result proof (`src/proof/ResultProof.sol`)

The next order after a successful build carries the raw `result.json` of that build as `proof`.
`ResultProof` authenticates it and extracts the job id the engine uses for `job.continue`.

## API (internal library, pure)

- `verifyAndExtract(bytes proof, bytes32 resultHash) returns (bytes jobId)`
  - reverts `ZeroResultHash` (a zero hash is a failure, never a proof), `ProofEmpty`,
    `ProofTooLarge(len)` above `MAX_PROOF_BYTES` = 16384, `ProofHashMismatch(expected, actual)`
    when `keccak256(proof) != resultHash`.
  - then calls `extractJobId`.
- `extractJobId(bytes json) returns (bytes jobId)` — strict RFC 8259 single-pass parse:
  - `MalformedJson(pos)` for any syntax error, trailing bytes, bad escapes, raw control chars.
  - `TooDeep(pos)` above `MAX_DEPTH` = 64 nested containers.
  - Every object member whose raw key is exactly `jobId` (any depth, in objects inside arrays too)
    must have a string value of exactly 36 bytes, UUID shape 8-4-4-4-12 hex, no escapes,
    else `JobIdInvalid(pos)`.
  - All `jobId` members must be byte-equal, else `JobIdConflict(pos)`. None: `JobIdMissing`.
  - Returns the 36 raw bytes as written (case preserved; the engine stores/forwards them as-is).

Proof bytes are hashed exactly as supplied; nothing is reserialized. Only member keys count:
`"jobId"` text inside another string value, `myjobId`, `jobIds`, or an array element equal to
`"jobId"` is ignored. Gas is linear in proof length; the 16 KiB cap bounds it.

## Use by the engine

Call only from `add`/`retry` when ordering, never from `onResult`/`onFailure` (those just store
`resultHash`, keeping them under 200,000 gas). The returned id is used for the order and never stored.

## Format evidence and mismatches with the goal

- Public Intake result documentation could not be fetched as authoritative evidence from this
  run; the shape tested (`status`, `jobId`, `files`, `checks[{command, exitCode}]`, `findings`)
  mirrors the IMD result documents these workers write. If a real result.json carries the id under
  a different key (e.g. `job_id`, `id`) or only in escaped form, this parser rejects it with
  `JobIdMissing` — the engine must then fall back to the explicit 36-byte job id path of `retry`.
- Keys spelled with escapes (e.g. `"job\u0049d"`) are deliberately not recognised.
