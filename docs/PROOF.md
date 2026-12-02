# Result proof (`src/proof/ResultProof.sol`)

The next order after a successful build carries the raw `result.json` of that build as `proof`.
`ResultProof` authenticates it and extracts the job id the engine uses for `job.continue`.

## API (internal library, pure)

- `verifyAndExtract(bytes proof, bytes32 resultHash) returns (bytes jobId)`
  - reverts `ZeroResultHash` (a zero hash is a failure, never a proof), `ProofEmpty`,
    `ProofTooLarge(len)` above `MAX_PROOF_BYTES` = 32768, `ProofHashMismatch(expected, actual)`
    when `keccak256(proof) != resultHash`.
  - then calls `extractJobId`.
- `extractJobId(bytes json) returns (bytes jobId)` — strict RFC 8259 single-pass parse:
  - `MalformedJson(pos)` for any syntax error, trailing bytes, bad escapes, raw control chars.
  - `TooDeep(pos)` above `MAX_DEPTH` = 64 nested containers.
  - Every object member whose key decodes to `jobId` (any depth, in objects inside arrays too;
    escaped spellings such as `"job\u0049d"` are the same member) must have a string value that
    decodes to exactly 36 ASCII bytes of UUID shape 8-4-4-4-12 hex, else `JobIdInvalid(pos)`.
    Escapes in the value are decoded (`"\u0034c4b…"` is `4c4b…`); `\b \f \n \r \t` and
    non-ASCII `\u` escapes never form a key or ID byte.
  - All decoded `jobId` values must be byte-equal, else `JobIdConflict(pos)`. None: `JobIdMissing`.
  - Returns the 36 decoded bytes (case preserved; the engine stores/forwards them as-is).

Proof bytes are hashed exactly as supplied; nothing is reserialized. Only member keys count:
`"jobId"` text inside another string value, `myjobId`, `jobIds`, or an array element equal to
`"jobId"` is ignored. Gas is linear in proof length; the 32 KiB cap bounds a full order to about 8.5M gas.

## Use by the engine

The engine calls the parser from a normal `add` that orders a continuation. It authenticates
the raw bytes against the previous successful round's result hash. The parser's returned ID is
the new round's original parent and can be reused by an empty retry. The callback stores the
hash and leaves parsing to the order transaction.

## Format evidence and proof recovery

- An Ethereum mainnet `job.open` receipt for `create-image` matched the Keccak-256 of the
  815-byte published result and parsed to its top-level job ID. The raw bytes and receipt hash
  are pinned in `test_MainnetJobOpenResultMatchesIntakeReceipt`. Validation of an Intake
  `build-website` result is still open. See [repair evidence](../audit/repairs/REPORT.md).
- A result with a different key such as `job_id` fails with `JobIdMissing`; conflicting IDs
  and proofs above 32 KiB have their own errors.
- `recoverProof(proof)`: one day after the latest contribution, a paid contributor of an
  unordered round can order its messages. It runs the same `verifyAndExtract` as `add`, so the
  hash binding and the selected parent are identical to a normal order (RC-01 repair,
  [proof repair](../audit/e4/proof-repair/REPORT.md)). Recovery only removes the need for a new
  wallet's message; it cannot help when the raw bytes are unavailable, the jobId is missing or
  conflicting, or the proof exceeds the cap. Those rounds stay unordered (residual LC-01).
  See [round engine](DESIGN.md#proofs-and-retry-parents).
