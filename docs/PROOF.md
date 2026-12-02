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

The engine calls the parser from a normal `add` that orders a continuation. It authenticates
the raw bytes against the previous successful round's result hash. The parser's returned ID is
the new round's original parent and can be reused by an empty retry. The callback stores the
hash and leaves parsing to the order transaction.

## Format evidence and proof recovery

- An Ethereum mainnet `job.open` receipt for `create-image` matched the Keccak-256 of the
  815-byte published result and parsed to its top-level job ID. The raw bytes and receipt hash
  are pinned in `test_MainnetJobOpenResultMatchesIntakeReceipt`. Validation of an Intake
  `build-website` result is still open. See [repair evidence](../audit/repairs/REPORT.md).
- A result with a different spelling such as `job_id` or `"job\u0049d"` can fail with
  `JobIdMissing`. Conflicting IDs and oversized proofs have their own errors.
- With a proof the strict parser rejects, a paid contributor can order the collected messages
  through `recoverProof(proof, at)` one day after the latest contribution. `proof` must still be
  the raw result.json whose keccak-256 equals the stored `resultHash`. `at` is the offset of a
  36-byte UUID string value framed as `":"<id>"` (offset at least 9). If the proof contains any
  compact `"jobId":"` member, the value must be one of those members. A wrong hash, a bad frame
  or a non-jobId value reverts `InvalidProof`. Recovery therefore cannot choose a foreign job id
  (RC-01, see [follow-up](../audit/followup/REPORT.md)). A result whose bytes nobody can supply,
  or one whose only `jobId` is written with whitespace (`"jobId": "…"`), cannot be recovered.
  Copy, hash and scan cost about 100 gas per proof byte. The ordinary order still requires
  verification of the full raw proof. See [round engine](DESIGN.md#proofs-and-retry-parents).
