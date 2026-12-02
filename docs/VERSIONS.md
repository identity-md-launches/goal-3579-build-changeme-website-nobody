# Version CIDs (`src/version/`)

The goal says: *"Version CID: when ordering (in a try, never blocking) and in save(), store the ENS
contenthash of made-by-chat.identitymd.eth for the last built round (60,000 gas)."* The card layer
then shows `ipfs://{CID}/cards/{ROUND}.png` once a round has a CID.

| File | What it is |
| --- | --- |
| `src/version/CidCodec.sol` | `library CidCodec` (internal only, inlined, nothing linked): varint, contenthash -> CIDv1, base32 |
| `src/version/VersionCids.sol` | `abstract contract VersionCids`: capped ENS read, write-once per-round storage, views |
| `test/version/CidCodec.t.sol` | encodings, invalid varints, invalid multicodecs, fuzz |
| `test/version/VersionCids.t.sol` | missing/reverting/gas-burning/oversized/malformed resolvers, save rules |

The engine inherits `VersionCids` into the one `Changeme` contract. No separate contract or linked
library is deployed.

## Mainnet ENS constants (checked from public evidence)

| Constant | Value | Evidence |
| --- | --- | --- |
| `ENS_REGISTRY` | `0x00000000000C2E074eC69A0dFb2997BA6C7d2e1e` | The ENS registry (with fallback) address in the ENS docs, used by every ENS client. `cast code` on mainnet returns its bytecode, and `owner(namehash("eth"))` returns the .eth base registrar `0x57f1887a8BF19b14fC0dF6Fd9B2acc9Af147eA85`. |
| `VERSION_NODE` | `0xc6b13660620ed6a877c2494c7be2cdfdd507666f344d3c004656e51cb7fe5fc8` | `cast namehash made-by-chat.identitymd.eth`. The test `test_Constants_MatchEnsNamehash` recomputes the EIP-137 namehash onchain. |
| `resolver(bytes32)` | `0x0178b8bf` | EIP-137. Checked by the test above and by `cast sig`. |
| `contenthash(bytes32)` | `0xbc1c58d1` | EIP-1577 / ENSIP-7. The public resolver answers `supportsInterface(0xbc1c58d1) = true`. |
| ipfs namespace | `0xe3` (varint `e3 01`) | multicodec table, ENSIP-7 |

What mainnet showed on 2026-12-02 (block ~26,539,293, through a public RPC):

- `identitymd.eth`: owner `0x563B629Ca68277A502e5a3C065BC917a1c3104d5`, resolver
  `0xF29100983E058B709F3D539b0c765937B804AC15` (ENS PublicResolver), `contenthash` = `0x` (empty).
- `made-by-chat.identitymd.eth`: **no record in the registry yet**. `owner` and `resolver` are both
  `0x0`, and the Universal Resolver reverts with `ResolverNotFound`.
- `cast estimate` of `PublicResolver.contenthash(node)` was 27,4xx gas. That is about 6,400 gas of
  execution on top of the 21,000 base cost, so a real read sits well inside 60,000.

An absent resolver is an expected state before the first paid build. Until the IMD side gives `made-by-chat.identitymd.eth` a resolver and a contenthash,
every read returns "no CID". The contract handles that safely: no CID is stored and cards keep
their onchain SVG. Reads follow the registry record of the exact node. ENSIP-10 wildcard and
CCIP-read (offchain) resolvers are not followed, because offchain data cannot be read from a
transaction, and a wildcard walk would not fit the 60,000 budget reliably. If IMD publishes this
name only through a wildcard or offchain resolver, the engine will never store a CID.
Exact-node publication by the contract-owned project remains an open release gate.

## Reading: one call capped at 60,000 gas

`_readVersionCid()` does a single `staticcall` back into the contract,
`this.resolveVersionCid()`, with `gas: 60_000`. Everything happens inside that call: the registry
lookup, the resolver call, the return-data checks and the CID decoding. So the whole external
resolution and read is bounded, whatever the registry or resolver does. Before the call it checks
`gasleft() >= 60,000 + 60,000/63 + 5,000`, so the 63/64 rule cannot quietly shrink the budget. If
there is not enough gas it returns `(false, "")`.

Every one of these yields `(false, "")`. None of them reverts the caller:

- registry has no code, reverts, returns anything but exactly one clean address word
- resolver is `0x0`, has no code, reverts, or burns all its gas (the cap takes the call down, not
  the caller)
- return data under 64 bytes or over 256 bytes. The size is checked **before** anything is copied,
  so an oversized return costs no memory.
- ABI offset other than `0x20`, a length over 128 bytes, or a length past the end of the data
- a contenthash `CidCodec` refuses (see below)

## Decoding (`CidCodec`)

Accepted, as `ipfs-ns` (`e3 01`) followed by:

- CIDv1: version `1`, codec `dag-pb` (`0x70`), a multihash with sha2-256 (`0x12`/32), sha2-512
  (`0x13`/64), blake3 (`0x1e`/32) or blake2b-256 (`0xb220`/32). The digest length must match and
  must end the input exactly.
- a bare CIDv0 multihash (`12 20` + 32 bytes), normalised to CIDv1 dag-pb.

Refused: other namespaces (ipns `e5`, swarm `e4`, ...), CID versions other than 1, codecs other
than dag-pb (raw, dag-cbor, ...; the site must be a directory holding `cards/`), identity or unknown
hash functions, wrong digest lengths, trailing bytes, inputs that are empty or over 128 bytes, and
varints that are truncated, longer than 9 bytes or not minimally encoded. Minimal varints mean a
CID has exactly one binary form, so equal CIDs have equal hashes.

The stored form is binary CIDv1. `versionCid(round)` renders it as multibase base32 (`b` + RFC 4648
lowercase, unpadded): `bafy...`, ready for `ipfs://{CID}/cards/{ROUND}.png`.

## Saving: which round gets which CID

`_saveVersionCid(round)` never reverts. It returns whether it stored anything.

1. `round == 0` -> nothing.
2. `round <= lastVersionRound` -> nothing. A round's version is **write-once**, and once a later
   round has a version an earlier round can never get one. At that point ENS already shows newer
   content, and storing it under the older round would rewrite history.
3. The capped read fails -> nothing.
4. The CID equals the one stored for `lastVersionRound` -> nothing. ENS has not yet moved to the
   new build, so the old CID is not credited to the new round. A later `save()` stores it once ENS
   updates.
5. Otherwise it stores `versionCidBytes(round)`, sets `lastVersionRound = round` and emits
   `VersionSaved(round, cidString)`.

### How the engine uses it

The ordering and public save paths are available until a successor order overtakes
an unsaved success. The engine first attempts its ordinary ordering-time snapshot.
If the preceding success still has no CID, this closes automatic version snapshots
for the rest of the lineage. Existing CIDs stay immutable, and cards without a CID
retain their SVG. Orders and callbacks continue. A reverted order rolls back both
the snapshot and the decision to close the window.

The exact-node ENS record supplies only a current CID. A later update could belong
to either build, and the order of ENS updates supplies no authenticated round mapping.
This guard prevents assigning a delayed previous CID to a newer round. A temporary
ENS failure at the order boundary can trigger the guard. Correct and complete
attribution across this boundary needs authenticated per-round publication data or
a service ordering guarantee. See [CONFORMANCE-001](../audit/e4/publication-repair/REPORT.md).

- **At ordering time** (`add` that orders a build, `retry`, `recoverProof`), it calls
  `_saveVersionCid(lastBuiltRound)`, where `lastBuiltRound` is the last round whose build
  **succeeded** (non-zero resultHash accepted in `onResult`). If no round has succeeded yet, there is
  nothing to save. The read uses a 60,000-gas self-call in a try/catch, so an unavailable or
  reverting ENS record leaves the order live.
- **`save()`** (public, anyone) calls `_saveVersionCid(lastBuiltRound)`. If there is too
  little gas to give the read the full budget, the read returns empty.
- **`roundCid(round)`** (card-layer hook) returns `versionCid(round)`: `""` until saved, and it never
  reverts.
- A failed or skipped round is never passed in. Only `lastBuiltRound` is. Rounds that never got a
  CID keep their onchain SVG cards.

### Gas

The read is capped at 60,000. Storing one sha2-256 CIDv1 (36 bytes: a length slot plus 2 data
slots), plus `lastVersionRound`, the hash and the event, costs roughly 110,000 to 140,000 gas more on
a first write (5 fresh storage slots at about 22,100 each). That is paid by the transaction that orders the build, or by whoever calls `save()`.
It is not part of the 200,000-gas callback budget, because callbacks never call this.

## Checks

`sh tools/forge-test.sh --match-path 'test/version/*.t.sol'` gives 44 passed, 0 failed.
