# Independent conformance review

## Scope and identity

Reviewed revision: `4ebe7bd1418618c1dfaf6b66790f82bb8b20a45d`.

Reviewed source set: `src/Changeme.sol`, `src/body/OrderBody.sol`,
`src/proof/ResultProof.sol`, `src/version/VersionCids.sol`, and
`src/cards/ChangemeCards.sol`, together with the integrated tests and their
validation fixtures. `sourceHash` in `findings.json` is the SHA-256 of the
ordered `sha256sum` output for those five files, then SHA-256 of that output.
The reviewer is independent of the implementation authors and made no
production-source changes.

## Rule coverage

The review covered the fixed Intake/IMD addresses and dynamic `priceOf`
quotes; ceiling division and top-up accounting; allowed message alphabet,
length, slot order, wallet uniqueness, push/fifth ordering, and rollback;
open/continue body variants; exact compact JSON objective text and IPFS
values; raw proof hashing, strict JSON parsing, nested/conflicting `jobId`
handling, and proof-derived parent selection; authenticated callbacks,
zero-hash failure, URI clipping, duplicate/stale/late callback handling,
200,000-gas callback behavior, timeout/retry/skip semantics, and request-id
uniqueness.

ENS coverage includes the exact registry and namehash constants, the 60,000
gas bounded resolver/contenthash read, malformed/oversized/reverting/gas-
burning resolver behavior, CID codec vectors, write-once historical CID
storage, stale-CID refusal, save behavior, and card CID attribution.

ERC-721 coverage includes name `changeme`, symbol `CHANGE`, sequential
uncapped minting, card round/slot/message retention, transfer and safe
receiver behavior, onchain SVG before a CID, exact JSON metadata and IPFS
image after a CID, and absence of owner, pause, proxy/upgrade, cap, and
ERC-2981 royalty controls. Reentrancy and hostile service/receiver behavior
were included.

## Exact body and validation receipts

`test/body/BodyFixtures.sol` and `docs/BODIES.md` provide byte-for-byte open,
continuation, pre-success explicit-parent, post-success explicit-parent, and
retry body receipts. `test/body/OrderBody.t.sol` validates every byte value,
boundary lengths, all parent forms, JSON injection rejection, round-number
paths, and the maximum body size. `test/proof/ResultProof.t.sol` supplies the
raw `result.json` proof receipts and malformed/duplicate/nested parser cases.
The integrated command recorded in `findings.json` passed all 141 tests.

## Findings and unresolved validation

One open medium conformance finding is recorded in `findings.json`:
`made-by-chat.identitymd.eth` has no resolver/contenthash in the repository's
mainnet evidence, so live ENS CID history and resulting IPFS card metadata are
not currently independently attestable. The contract correctly fails closed;
the passing reproduction is retained so a later repair/recheck can turn it
into a regression assertion. No separate critical, high, low, or informational
code finding was identified in the reviewed revision.

This audit artifact is not deployment authorization. The external ENS record,
live site/build receipts, and any unavailable mainnet validation must be
rechecked before deployment admission.
