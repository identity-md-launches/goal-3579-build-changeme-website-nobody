# Changeme static browser API v1

This is the shared interface for the `changeme-prerelease-e5` browser targets. The
original goal remains binding: one immutable, unowned Ethereum mainnet Changeme
ERC-721 (`changeme` / `CHANGE`), five paid messages or push to order a build, no
supply cap or royalties, and the specified outer shell and generated page. This
interface neither authorizes deployment nor resolves the independent findings.
No deployment address is supplied or invented. The delivered default is a
read-only shell, without fictional messages, versions, wallet accounts or prices.

The runtime exports are [dist/core/index.mjs](../dist/core/index.mjs). Named data
and adapter types are [types.d.ts](../dist/core/types.d.ts). The other components
below are **interfaces for their assigned targets**, not implementations claimed
by site-core. Integration imports their `index.mjs` entry points after they land.

## Build and identity

The checkout starts at merged trunk `c9a2e73f708850708bfaeac30c5177ed3704e368`.
The contract inputs match reviewed commit
`2483a92a88c9489417adc2ecfeb9e9fd15d48e62`, with `changeme-source-v1` sourceHash
`45455d738dc3859a230c64b8218889f4f61a00acecfd9c53172021b140f4b7b7`.
[build-info.mjs](../dist/core/build-info.mjs) records the source files and compiler
SHA-256, exact metadata settings, full runtime and ABI identities, and constructor
bytecode identity. It contains no deployment configuration.

| Property | Reproduced value |
| --- | --- |
| Compiler | solc `0.8.28+commit.7893614a`, repository-pinned executable |
| Optimizer / EVM | enabled, 200 runs / Cancun |
| Runtime | 24,528 bytes, including Solidity metadata |
| Runtime Ethereum Keccak-256 | `0x0ca288f4ff1d2febceab2cd1cf366bb278bb979d27c295364da65daf3a0bcebb` |
| ABI Ethereum Keccak-256 | `0x6ba81f9cbe27f24e90136db832488e61aacb02ecc7e2f3275200b32d9a68361f` |
| Recovery | `recoverProof(bytes)`, selector `0x2b68492a` |

`CHANGEME_ABI` is the complete 98-entry compiled Foundry artifact ABI. The local
Intake and IMD subsets are copied from the repository's verified service ABIs.
ABI hashing means `keccak256(utf8Bytes(canonicalJson(CHANGEME_ABI)))`: recursively
sort object keys, retain array order, no whitespace. Raw solc and Foundry group
entries differently; tests compare every complete ABI entry across these formats,
then check the delivered artifact's ordered hash. Runtime comparison is exact:
no metadata stripping, proxy resolution, immutable masking or hash from the
untrusted deployment file is used as the expected identity.

The locally bundled ABI and Ethereum Keccak implementation is pinned to ethers
6.13.5 and @noble/hashes 1.3.2, with MIT notices and tarball/output integrity in
[dist/vendor](../dist/vendor/README.md). No CDN, bare module import, Node built-in,
installation or network access is needed to import and use the core at runtime.
It exposes neither a signer nor a provider. Importing any core module performs
no fetch, connection, account request, timer, signing or transaction.

## Deployment handoff and read-only state

A future separately authorized release supplies **`/deployment.json` on the
outer shell's own HTTPS origin**, `application/json`, at most 16,384 decoded bytes.
This task does not deliver that file. Its required fields are:

| Field | Wire type and requirement |
| --- | --- |
| `schemaVersion` | JSON number `1` |
| `chainId` | JSON number `1` |
| `address` | Actual nonzero Changeme address, 20-byte `0x` hex; valid checksum if mixed case |
| `inceptionBlock` | Minimal positive decimal **string**, the actual deployment block |
| `inceptionBlockHash` | Nonzero 32-byte canonical deployment-block hash |
| `runtimeKeccak256` | Exact `BUILD.runtimeKeccak256` above |
| `abiKeccak256` | Exact `BUILD.abiKeccak256` above |
| `sourceHash` | Exact `BUILD.sourceHash`, unprefixed 64-character SHA-256 |

No example address, environment-variable fallback, query parameter, localStorage
record, child-frame message or wallet-suggested contract may populate the handoff.
The ABI always comes from the bundled reviewed build. Additional manifest fields
never grant write permission or supply alternative URLs, ABI, expected hashes or
chain IDs. A same-origin manifest is an operator handoff, not proof of release
approval or a substitute for clearing findings.

`loadDeployment({origin, fetch, request, signal})` fetches the fixed path with
`redirect:'error'`, `credentials:'omit'`, `cache:'no-store'`; it checks status,
response URL, content type, stream limit and UTF-8/JSON before verification.
`origin` defaults to `location.origin`; injected fetch/request are test and
transport seams, never page query parameters. `verifyDeployment({manifest,
request,signal})` also accepts an already loaded **wire** record. A transport is
an EIP-1193-shaped function `request({method,params}) -> Promise<unknown>`.
Always bind an injected provider's `request` method to that provider.

Verification requires chain 1 at both ends, a canonical latest block and inception
block/hash, no code at inception minus one, the exact reviewed runtime at inception
and the pinned latest block, and ABI-decoded `IMD()`, `INTAKE()` and `TIMEOUT()`
constants equal to the fixed service addresses and 86,400. It rechecks both block
hashes after reading. Reads use explicit block-number tags, never an unpinned
sequence of `latest` calls. An archive-capable read transport is necessary to
verify inception; missing historic state fails closed. RPC is a trusted read
transport: these comparisons are not consensus proofs against a lying server.

Successful output is `{status:'verified', reason:null, manifest, verifiedAt}`;
`manifest` has normalized lowercase addresses, chainId/inceptionBlock as bigint,
and pinned identities. Every other outcome is `{status:'read-only', reason,
manifest:null, verifiedAt:null}`. Reasons include `deployment-missing`,
`deployment-invalid`, `deployment-unavailable`, `origin-invalid`, `rpc-unavailable`,
`rpc-invalid`, `chain-mismatch`, `inception-mismatch`, `runtime-mismatch`,
`service-mismatch`, `reorg`, and `aborted`.

The view keeps branding, chat toggle and honest unavailable states usable when
read-only. It disables all wallet writes, including approval, retry, skip, save
and allowance clearing. Verified cached history may remain visible as stale,
explicitly labelled data; unverified data never becomes a live snapshot. A
verified deployment alone is insufficient to write: refresh its verification,
snapshot, chain, account, proof and quote before each action. Any disagreement or
transport error invalidates the prepared action. This core is not a release gate;
future deployment remains subject to the independent no-open-finding decision.

## Shared values and shapes

`types.d.ts` is the complete structural definition. These conventions apply to
all adapters and events:

- Contract integers, token amounts, block numbers, timestamps, rounds, slots and
  failure statuses are **bigint**, never JavaScript number or floating point.
  Only ABI bytes, counts used for DOM array indexing after bounds checking, schema
  versions and UI booleans use their natural non-bigint types. Chain ID is `1n`.
- `Address` is normalized lowercase 20-byte hex. `Hex` has a `0x` prefix and an
  even number of hex digits; `Hash` is exactly 32 bytes. `0x` means empty bytes.
  The real contract's zero hash and zero counters are legitimate protocol states,
  never default deployment values. Unknown browser values are `null`.
- `Block = {number,hash,parentHash,timestamp}` is a mined canonical block.
  Wall-clock time must not enable protocol deadlines. A UI countdown may estimate
  time, but the latest canonical chain timestamp decides eligibility.
- Snapshots are coherent at one block. An adapter failure rejects the read and
  leaves the previous snapshot explicitly stale; it does not fill missing fields
  with zeros. Readers must validate flags, tuple lengths, messages and bindings.
- All chain, proof, message, error and wallet metadata shown in the page is text.
  Use text nodes and fixed attributes, never `innerHTML` or arbitrary URL props.

| Shape | Fields and meaning |
| --- | --- |
| `Message` | `round, slot, author, message, paid, tokenId`; round and slot are one-based; author is the original sender, never current NFT owner; paid/tokenId may be null when not yet reconciled |
| `RoundInfo` | `round, count, contributed, requestId, resultHash, orderedAt, failedAt, pending, failed, succeeded, uri, originalParent`; first ten contract values preserve `roundInfo` tuple order; parent comes from `originalParent(round)` |
| `Failure` | `status, reason, answered` from `roundFailure`; timeout may be effective before it is recorded |
| `Snapshot` | `chainId,address,block,currentRound,lastSuccessfulRound,lastVersionRound,round,failure,messages,proofRecoveryAt,prices,lastSuccess`; `prices={open,continue}` contains live base-unit quotes, zero meaning unavailable; lastSuccess is a ProofBinding or null |
| `HistoryEntry` | ProofBinding plus `cid,resultBlock,versionBlock`; canonical accepted success only; CID null means awaiting/unavailable historical publication, not an alias substitution |
| `History` | `block,entries`; entries sorted by successful round ascending; no failed/skipped round becomes a version |
| `Account` | `status,address,chainId,balance,allowance,block,error`; statuses disconnected, connecting, connected, wrong-chain, rejected, unavailable, error; absent funds and account are null |
| `ProofBinding` | `chainId,address,round,requestId,resultHash,uri` for the **last accepted success**; nonzero hash and current request linkage are mandatory |
| `Proof` | `status,binding,bytes,hex,jobId,sourceUrl,error`; statuses idle, loading, verified, unavailable, error; verified bytes are the original Uint8Array and hex encodes precisely those bytes |
| `Action` | `status,kind,quote,approvalHash,transactionHash,error`; approval receipt is distinct from the main receipt; status is idle, preparing, review, approving, approval-pending, simulating, awaiting-signature, pending, confirmed, cancelled, stale or error |
| `View` | `chatOpen,selectedRound,message,retryParent,notice`; selectedRound is null before selection or a real successful round; preserve an older selection when new versions arrive |
| `ShellState` | `apiVersion:1,deployment,snapshot,history,account,proof,action,view`; `createShellState()` returns this with no fabricated live data |

`Quote` binds `id,intent,chainId,address,account,block,round,requestId,
lastSuccessHash,proofHash,action,price,contributed,due,balance,allowance,to,
calldata,gasEstimate,ordersBuild,requiresProof`. The wallet creates an immutable
review record; its ID is a hash over every execution-relevant field, with bigint
values serialized as minimal decimal strings and hex normalized. A changed round,
attempt, account, chain, proof hash, price, calldata, recipient, due, allowance or
balance invalidates the review even when the new amount is lower. A newer block
alone may be revalidated without another review if these fields and canonical
ancestry still match. IDs and event payloads are references to stored validated
quotes, never transaction parameters accepted directly from an event.

## Core exports

All of these names are re-exported by `dist/core/index.mjs`:

| Module | Exports |
| --- | --- |
| `constants.mjs` | `API_VERSION`, `CHAIN_ID`, `CHAIN_ID_HEX`, `IMD_ADDRESS`, `INTAKE_ADDRESS`, `IMD_DECIMALS`, `TIMEOUT_SECONDS`, `MAX_PROOF_BYTES`, `MAX_MESSAGE_BYTES`, `ZERO_HASH`, `ACTION_OPEN`, `ACTION_CONTINUE`, `DEPLOYMENT_PATH`, `LIVE_SITE_URL`, `IPFS_ORIGIN`, `FRAME_ORIGINS`, `FRAME_POLICY` |
| `abi.mjs`, `build-info.mjs` | Frozen `CHANGEME_ABI`, `INTAKE_ABI`, `IMD_ABI`, `BUILD` |
| `values.mjs` | `deepFreeze(jsonValue)`, `canonicalJson(jsonValue)`, `uint(bigint,label?)`; reject non-JSON, sparse arrays, unsafe JSON numbers and non-uint256 values respectively; byte arrays must be copied rather than frozen |
| `ethereum.mjs` | `assertHex(value,bytes?)`, `hexToBytes`, `bytesToHex`, `utf8Bytes`, `utf8Text`, `keccak256`, `hashJson`, `functionSelector`, `normalizeAddress`, `parseQuantity`, `toQuantity`, `createInterface`, `encodeCall`, `decodeCall`, `decodeResult`, `encodeParameters`, `decodeParameters`, `eventTopic`, `decodeLog`, `decodeError` |
| `model.mjs` | `validateMessage`, `retryParentBytes`, `formatIMD`, `hasSubmitted`, `actionFor`, `quoteAction`, `roundState`, `recoveryState`, `createShellState` |
| `http.mjs` | `readBoundedBytes(response,maxBytes,signal?)` |
| `deployment.mjs` | `parseBlock`, `validateDeploymentManifest`, `verifyDeployment`, `loadDeployment` |
| `events.mjs` | `UI_EVENTS`, `emitUiEvent(target,type,detail?)` |

ABI calls take `(contract,signature,args=[])`; contract is `changeme`, `intake` or
`imd`. Decoders take `(contract,signature,data)` and return ethers Result values
(indexed and named, integers bigint); `encodeParameters/decodeParameters` take
`(types,values/data)`. `createInterface(contract='changeme')` returns a fresh
Interface, so clients do not share mutable coder instances. `eventTopic` takes
`(contract,signature)`. `decodeLog(contract,{topics,data})` returns a parsed event;
it does not certify log address, chain, block, request linkage or canonicality.
Strict decoders round-trip the encoding and reject truncation, noncanonical
booleans/offsets/padding, unexpected trailing bytes and deferred decode errors.
A clipped callback URI can end in malformed UTF-8; treat such data as unavailable
and fail closed, never replace bytes with guessed text. Low-level Interface access
is available for readers that handle the other tuple fields independently.

`keccak256` accepts only Uint8Array or data hex, never implicit text, JSON or
NIST SHA3-256. `utf8Bytes` rejects lone UTF-16 surrogates; `utf8Text` decodes
fatally and preserves a BOM. Neither normalizes raw proof data. RPC quantities
must be canonical lowercase `0x0` or unpadded positive hex; `toQuantity` takes
bigint. `readBoundedBytes` counts actual decoded streamed bytes, cancels oversized
or aborted bodies, and never first materializes an unbounded response.

`validateMessage(text)` returns `{valid,bytes,reason}` without trimming or changing
the message; reason is null, `type`, `length` or `characters`. Exactly 1–80 bytes
from lowercase ASCII letters, digits, space and `.,!?-` are accepted.
`retryParentBytes(text='')` returns `0x` or the exact case-preserving UTF-8 hex of
an untrimmed 36-byte UUID-shaped ID; invalid input throws. `formatIMD(bigint)`
formats all 18 decimals exactly and trims only trailing fractional zeros.

`actionFor({kind,lastSuccessfulRound=0n,originalParent='0x',retryParent=''})`
selects the Intake action or null for a free engine action. `quoteAction` takes
the same fields plus `price=0n,contributed=0n,count=0n,push=false` and returns
`{kind,action,price,messageDue,due,ordersBuild,requiresProof}`. Supported kinds
are add, retry, recoverProof, skip, save and markTimedOut. These are arithmetic
helpers: they do not prove eligibility, proof availability or transaction safety.
Choose the correct live price for `actionFor` before quoting.

Let P be that price, C be the round's recorded contributions and D=ceil(P/5):

| Action | Due and proof |
| --- | --- |
| Nonordering add | D; empty proof |
| Push or fifth add | D + max(P-C-D,0); empty proof before first success, authenticated proof afterward |
| Recovery | max(P-C,0), continuation price; authenticated proof required |
| Retry | Full P; explicit parent or nonempty originalParent chooses continuation, otherwise open; no proof argument |
| Skip / save / timeout recording | 0 IMD; normal network gas still applies |

Both add buttons order at count four. Every message pays D even if older
contributions already cover P. A zero paid-action price is unavailable.
`roundState(round,timestamp)` returns phase, effective failure/deadline values,
and canRetry/canSkip. `recoveryState({proofRecoveryAt,round,messages,account,
timestamp})` returns availableAt, eligible and canRecover. Both use bigint chain
time. A silent pending order fails at orderedAt+86400; skip opens at that failure
plus another 86400. Explicit failure starts its own one-day skip timer. Late
callbacks can still win until retry or skip supersedes the request; authoritative
reads always replace derived local countdown states. Recovery is for a contributor
in an unordered collecting round, after the latest contribution's recovery timer;
it cannot help without the authentic proof.

## Component entry points and responsibilities

Factories have no automatic wallet actions. Each adapter accepts injected
transports, supports cancellation where specified, cleans up in `destroy()` and
uses only local ES module imports. Operational read failures reject promises;
UI-facing errors become bounded `{code,message}` notices rendered as text.

### Read: `dist/chain/index.mjs`

Export `createReader({request,deployment}) -> Reader`; deployment must be a fresh
VerifiedDeployment. Reader methods:

- `readSnapshot({signal}?) -> Promise<Snapshot>`: pin a canonical block, read
  currentRound/lastSuccessfulRound/lastVersionRound, current roundInfo,
  roundFailure, originalParent, proofRecoveryAt, messages at slots 1..count and
  both Intake prices at that same tag. Read the last-success binding from its
  actual round. Recheck the block hash before publishing; reject a mixed snapshot.
- `readHistory({signal,previous}?) -> Promise<History>`: page scoped canonical
  logs from inception to one pinned head, reconcile accepted `BuildResult` and
  `VersionSaved` with state, deduplicate by blockHash/transactionHash/logIndex,
  and remove/replay data on reorg. No unexplained success or ENS alias inference.
- `readAccount(address,{block,signal}?) -> Promise<AccountFunds>`: IMD balance
  and allowance(account,Changeme) at the same canonical block. It never requests
  wallet accounts. If block is omitted, pin and return a coherent new block.
- `findCompletion(binding,{signal}?) -> Promise<Completion|null>`: only the fixed
  Intake address's canonical Completed log for that request, with matching hash,
  successful status and `delivered=true`, checked against accepted Changeme state.
- `destroy()`: cancel adapter work. Polling, if needed, belongs in integration;
  callers can refresh on blocks and wallet events without an adapter-owned timer.

Only Changeme acceptance advances the shell; Intake completion alone does not.
Original sender identity comes from messageAt/MessageAdded, independent of card
transfers. CardMinted/cardOf/tokenURI/ownerOf may be reconciled without using NFT
ownership to decide one-per-wallet eligibility. All log queries are constrained
to the verified address and actual inception block (Intake queries to its fixed
address and matching request). Cached history carries its block identity.

### Proof: `dist/proof/index.mjs`

Export `createProofClient({fetch,reader}) -> ProofClient`, with
`load(binding,{signal}?) -> Promise<Proof>` and `clear()`.
Bind bytes to chain, Changeme address, successful round, request ID and resultHash.
Retrieve the raw result.json from a validated canonical IPFS path; a clipped URI
may be recovered from reader.findCompletion for the exact accepted request.
Never substitute the generic jobs API's JSON, another round or another parent.

Require CORS, HTTPS, omitted credentials, redirect rejection, a final validated
URL, and <=32,768 decoded bytes while streaming. Check nonzero Ethereum Keccak
against the stored accepted hash. Preserve bytes, whitespace, escapes, encoding
and trailing newline for calldata. Parse only for validation/preview: semantic
jobId keys may occur anywhere, even escaped and duplicated, and all values must
be the same valid 36-byte UUID-shaped ID. Reject malformed JSON, depth >64,
conflicting IDs and missing/invalid IDs, including duplicate keys hidden by
JSON.parse's last-member behavior. A parse/serialization round trip is never a
proof. Simulate the compiled contract parser before signing. Verified byte arrays
must be privately copied or rehashed before use; they cannot be made immutable
with Object.freeze. Rebind/revalidate on reorg or last-success change.

### Wallet: `dist/wallet/index.mjs`

Export `createWallet({reader,proofClient,deployment,getState,onState,provider?})
-> Wallet`. `getState()` returns the latest ShellState; `onState` reports account
and action changes as partial `{account?,action?}` updates. An optional provider
is an explicitly selected EIP-1193 provider, not a private key or signer. Discover
EIP-6963/injected providers without requesting accounts until connect intent.

Methods: `connect()`, `switchChain()`, `disconnect()`, `prepare(intent) -> Quote`,
`execute(quoteId) -> Action`, `cancel()`, `destroy()`. Connect/switch require user
action; disconnect clears local session/listeners and claims no provider revoke
unless supported. Account/chain changes invalidate prepared and pending reviews.
`prepare` does read-only validation, exact dues, proof retrieval, simulation and
gas estimate, then sets review. `execute` only accepts the ID of the stored
reviewed quote after explicit confirm intent. No secret/key/password UI, signing
messages, permit, delegation, ERC-721 approvals or infinite token allowances.

Before approval and again before submission: verify deployment, live chain,
selected account, canonical state, eligibility, price, proof and exact calldata.
Read IMD balance and allowance; spender is **Changeme**, never Intake. If existing
allowance differs from positive due, approve exactly due, not the difference;
confirm the standalone approval, re-read allowance/balance and simulate again.
If allowance already equals due, reuse it. Due zero causes no positive approval;
show any surplus and offer separate explicit clearing. After a stale/cancelled or
failed action, display and offer clearing leftover allowance. `clearAllowance`
is a reviewed `approve(Changeme,0)` action to the fixed IMD contract.

Normal add before first success and nonordering add always attach empty bytes.
Ordering continuation and recovery attach the exact verified bytes. Retry takes
empty bytes or the exact field's UUID bytes, preserving the original stored
parent after temporary overrides. Failed rounds allow retry and timed skip;
unordered proof-stranded rounds do not. Save/skip pay no IMD. Free operations
still require verified deployment, mainnet, simulation and user confirmation.
Review both IMD and network gas. Receipts require canonical successful status
and state/event reconciliation; an included approval is not an included add.
The ABI has no expected-round, deadline or maximum-price argument. Exact
allowance bounds the maximum pull but cannot make a quote atomic or prevent all
mempool drift; keep this limitation visible in the review.

### Frame: `dist/frame/index.mjs`

Export `createFrame({container,onStatus}) -> Frame`,
`resolveFrameUrl(selection) -> string`, and `validateFrameUrl(url) -> boolean`.
Frame has `show(selection)`, `clear(reason?)`, `destroy()`; onStatus receives
FrameStatus `{status,url,reason}`. Selection is `{kind:'saved',round,cid}` or
`{kind:'live'}`. Integration offers live only after an accepted success and
available publication, explicitly labelled as a moving live alias.

Saved selection constructs `https://imd-ipfs.xyz/ipfs/{CID}/` from canonical
lowercase base32 CIDv1 dag-pb, validated digest length and supported hashes matching
CidCodec: sha2-256 (`0x12`, 32 bytes), sha2-512 (`0x13`, 64 bytes), blake3
(`0x1e`, 32 bytes), blake2b-256 (`0xb220`, 32 bytes). Hash names follow the
[multicodec registry](https://github.com/multiformats/multicodec/blob/master/table.csv);
these four encodings are fixed by the reviewed contract. No arbitrary path segments.
The live URL is exactly `https://made-by-chat.imd.site/`. Historical rounds without
a saved CID remain unavailable/pending and never silently use the live alias.
Reject userinfo, explicit ports (even :443), alternate schemes, protocol-relative
URLs, percent-encoded host/path tricks, traversal, query and fragment **before**
URL normalization. Proof paths allow only that validated publication's result.json.

Use FRAME_POLICY: sandbox `allow-scripts` only, opaque child origin,
referrerPolicy no-referrer, sensitive features denied. Omit same-origin, forms,
popups, downloads, top-navigation and protocol-handler grants. Never send wallet
or account data into the frame, and never navigate or transact in response to
postMessage. A visible outer link may leave the tab only after a deliberate user
click/keyboard activation of a prevalidated destination. Version selection and
child load events are not navigation authorization.

Outer response CSP must constrain frame-src to the two exact origins, use bundled
shell scripts/styles, and deny base/object/forms/ancestors. Sandbox and outer CSP
do not prove that a cross-origin document's redirects/subresources stay confined
or that a historical path remains immutable. Gateway/publication policy, redirect
checks and real browser evidence remain required; loaded status means only a
load event, not verified content integrity. The frame target owns its enforcement
and acceptance evidence, and must surface a blocked/unverifiable state when needed.

### View: `dist/view/index.mjs`

Export `createView({root}) -> {render(state),destroy()}`. Render ShellState,
preserve input focus and local draft during refresh, and emit the UI events
below on root. It receives data and expresses intent; it never fetches chain data,
connects, approves, signs or submits. Place the frame container where integration
can mount the frame; expose it as `root.querySelector('[data-changeme-frame]')`.
The view must not replace that element on routine render calls.

The generated page fills the frame above a persistent bar: changeme, page by
strangers, previous/next successful version, chat. Use #BFE3FF accent with the
fivewords visual direction. The right chat overlay has text bubbles and original
senders, input, exact live add/build prices, and explicit wallet controls.
Arrows use ordinal over actual successes while retaining each round's identity.
No success means no version yet; success without CID means publication pending
or historical snapshot unavailable. Show a build only for an outstanding order.

Lock the composer during pending builds. For failed rounds show failure state,
retry parent input and a skip countdown based on chain time. Initial collecting
input remains available with a verified deployment, valid price and eligible
account. Separate disconnected, wrong-chain, unavailable RPC, unavailable proof,
approval pending and transaction pending states; keep browsing and chat usable.
Include confirmation, cancellation and allowance clearing controls when relevant.
Provide keyboard focus, accessible labels, status announcements, responsive
layout and reduced motion. All variable strings are plain text.

## UI events and integration

The view calls `emitUiEvent(root,UI_EVENTS.KEY,detail)`, producing a bubbling,
non-composed CustomEvent with a frozen copy of permitted detail fields. Extra
fields are discarded. Events are **intent**, not authority. Listen on the shell
root; do not bridge iframe messages to this event channel. Only explicit outer
controls drive wallet methods. Synthetic events are useful for tests and never
replace preflight and wallet confirmation.

| UI_EVENTS key / event name | Detail | Integration action |
| --- | --- | --- |
| CONNECT / `changeme:connect` | `{}` | wallet.connect after click |
| SWITCH_CHAIN / `changeme:switch-chain` | `{}` | wallet.switchChain after click |
| DISCONNECT / `changeme:disconnect` | `{}` | clear local wallet session |
| ADD / `changeme:add` | `{message:string,push:boolean}` | prepare add; push=true for build now |
| RETRY / `changeme:retry` | `{parent:string}` | prepare retry, empty means original |
| SKIP / `changeme:skip` | `{}` | prepare skip only when eligible |
| RECOVER_PROOF / `changeme:recover-proof` | `{}` | prepare contributor recovery |
| SAVE / `changeme:save` | `{}` | prepare save |
| CLEAR_ALLOWANCE / `changeme:clear-allowance` | `{}` | prepare explicit clearing |
| CONFIRM / `changeme:confirm-action` | `{quoteId:Hash}` | execute stored reviewed quote |
| CANCEL / `changeme:cancel-action` | `{}` | cancel unsent action; never imply mined transactions were cancelled |
| SELECT_VERSION / `changeme:select-version` | `{round:bigint}` | select only a canonical success and show its saved frame or unavailable state |
| CHAT / `changeme:chat` | `{open:boolean}` | update view.chatOpen |
| REFRESH / `changeme:refresh` | `{}` | refresh read data, no wallet prompt |

Integration owns state, refresh/cancellation, selected version and component
lifecycle. Start with createShellState, verify deployment, then createReader and
read a coherent snapshot/history before enabling preparation. Do not construct
fake Snapshot data for missing configuration. Derive action eligibility from the
current snapshot, account and proof, refresh on canonical blocks, receipts and
wallet events, and discard outdated asynchronous responses by generation ID.
Frame status is a presentation notice, never a successful chain build.

## Offline checks, evidence and remaining requirements

Run from the repository root:

```sh
node --test web-checks/core/*.test.mjs
```

Tests use only Node built-ins, local modules and the pinned solc executable.
They compile in memory with recorded settings; no network, RPC account, injected
wallet, paid order or deployment is needed. All fixtures and synthetic addresses
are under web-checks/core, never dist. Tests cover known Keccak vectors, rate
boundaries and 32 KiB bytes (independently cross-checked with cast), ABI calls,
returns, events/errors and malformed input, all reviewed source pins, exact
runtime/initcode reproduction, the compiled recovery selector, service ABI
subsets, vendor digest/licenses, deployment rejection paths, exact dues, message
bytes, retry IDs, timeout/recovery boundaries, UI intent events, bounded streaming
and aborts. The deployment positive case uses the **freshly compiled runtime**,
not a fake code value or a test hash injected into production verification.

Initial build command, completed locally:
`forge build src/Changeme.sol --offline --use tools/solc/solc-linux-amd64-v0.8.28
--out test/scratch/core-build/out --cache-path test/scratch/core-build/cache
--skip test --skip script` (exit 0; existing contract lint warnings).
The first direct-solc ABI comparison detected only Foundry/raw-solc entry order;
comparison now checks every full entry and separately pins the delivered order.
No contract source or historical audit was edited.

Local validation outcomes:

| Check | Outcome |
| --- | --- |
| `node --test web-checks/core/*.test.mjs` | Exit 0: 29 passed, zero failed/skipped; includes aborting a stalled provider |
| TypeScript 5.7.3 `tsc --noEmit --strict --lib ES2022,DOM dist/core/types.d.ts` | Exit 0 |
| `git diff --check`; changed-path inventory; TypeScript parser import scan | Exit 0; only assigned sources and named result; 25 local runtime imports, no dynamic imports or parse errors |
| Optional `node web-checks/core/browser-smoke.mjs` with scratch-installed playwright-core 1.55.0 and local Chromium | Exit 1 before page execution: browser runtime denied socket creation (`Operation not permitted`), fatal `chrome/browser/process_singleton_posix.cc:292`, launch at `web-checks/core/browser-smoke.mjs:25`; browser behavior remains unverified |

The optional browser runner accepts two positional arguments: a locally installed
playwright-core ESM entry path and a Chromium executable path. It installs
nothing, serves only local modules and checks import, ABI/Keccak, read-only
initial state and UI events without any wallet or external request. It is not
part of the mandatory offline test glob and is available for a browser-capable
review environment. No browser assertion ran in this environment.

Core checks do not certify downstream adapters, real browser confinement,
publication or mainnet behavior. As recorded by the existing independent e4
verdict, unresolved IDs remain `LC-01`, `LC-02`, `LC-04`, `LC-08`, `LC-10`,
`CONFORMANCE-001`, `FINAL-SITE-01`, `E4P-01`, `E4P-02`. This target does not close
any of them. The real deployment handoff, independently reviewed release gate,
chain/proof/wallet/frame/view integration, browser acceptance, checker receipts
for every exact body, canonical result availability, ENS/CID attribution and
real screenshot publication remain their assigned targets or release requirements.
No deployment, paid order or publication occurred.
