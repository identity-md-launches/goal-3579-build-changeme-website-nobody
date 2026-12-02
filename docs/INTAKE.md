# Intake: what changeme calls, and how it was confirmed

changeme orders every build through the IdentityMD **Intake** on Ethereum mainnet and pays it in
**IMD**. This page records the verified facts, where each came from, and what the code in
`src/intake/` and `test/mocks/` relies on.

| | |
|---|---|
| Intake | `0xa43e6F75ee006411F79Ac1C84120606C2330DE82` (chain 1) |
| IMD | `0xD34a99Bc0f67aE1bbd63C660e6d0b0dd03E263B7` (chain 1) |
| Actions | `job.open@job-1`, `job.continue@job-1`, right-padded to `bytes32` |
| Price (both actions, in IMD) | `500000000000000000` (0.5 IMD) at block 26,539,294 |
| Callback stipend | `callbackGas() == 200000` |
| Max body | `MAX_BODY_BYTES() == 16384` |

## Files

- `src/intake/IIntake.sol`: `IIntake` (the verified functions, events and errors changeme uses),
  `IIntakeJobCallbacks` (`onResult`, `onFailure`) and `IntakeConfig` (addresses, action ids,
  stipend, statuses).
- `src/intake/abi/Intake.abi.json`: the full verified Intake ABI, as Sourcify serves it.
- `src/intake/abi/IMD.erc20.abi.json`: the ERC-20 part of the verified IMD ABI.
- `src/intake/abi/facts.json`: every value below with its source (compiler, deployment, code hash,
  storage read, public API entry).
- `test/mocks/IntakeMainnetCode.sol`: the Intake's mainnet runtime bytecode, byte for byte
  (7,384 bytes, keccak `0xdf76139e…0bdaf`), plus its storage slots.
- `test/mocks/MockIntake.sol`: a line-for-line port of the verified `request`,
  `requestWithFailure`, `complete` and `_collect` (SafeERC20 semantics), without owner, EIP-712
  or `pay()`. Setters are open. It adds no storage, so gas tracks the real contract.
- `test/mocks/MockIMD.sol`: OpenZeppelin v5 ERC-20 behaviour (ERC-6093 errors, infinite allowance
  not spent), "Identity.md"/"IMD"/18, open `mint`, and `setFailTransfers` to model a refusing token.
- `test/mocks/IntakeHostile.sol`: `JobCallbackRecorder` (records, reverts, burns gas, re-enters
  `complete` or `request` from a callback) and `ReentrantToken` (re-enters the Intake from
  `transferFrom`, or returns `false`).
- `test/intake/IntakeBehaviour.sol` + `.t.sol`: one scenario suite run twice, against the real
  bytecode etched at the Intake's address (`IntakeRealTest`) and against `MockIntake`
  (`IntakeMockTest`). Both must pass, so the mock cannot drift from the chain.
- `test/intake/IntakeInterface.t.sol`: selectors, event topics, errors, action ids, addresses and
  the embedded code hash, against the literals read from the verified ABI.

## Sources

1. **Verified source.** Sourcify v2, chain 1, Intake: match id 55896583, creation and runtime
   `match`, verified 2026-10-10. `src/Intake.sol:Intake` ("Version 2"), solc 0.8.26, optimizer 200,
   cancun. Deployed in tx `0x75acc7ce…0db` at block 26,164,897.
2. **Chain.** `cast code` at the Intake equals Sourcify's runtime bytecode. `cast call` and
   `cast storage` at block 26,539,294 returned the prices, `callbackGas`, `MAX_BODY_BYTES`, `payTo`
   (`0x4e0fA57B…ADbc`), `writer`, `signer` and `nonce` listed in `facts.json`. IMD returned
   `name() == "Identity.md"`, `symbol() == "IMD"`, `decimals() == 18`.
3. **Public API.** `https://api.imd.fun/openapi.json` `x-imd-actions` lists `job.open` and
   `job.continue` version `job-1` on `eip155:1`, asset IMD, amount `500000000000000000`, payTo
   `0x4e0fa57b…adbc`. That matches the chain.
4. **IMD source.** Sourcify: `BridgedFP`, a LayerZero OFT over the OpenZeppelin ERC-20. Only the
   owner can rename it. It has no transfer hooks and no fee, so `transferFrom` cannot call back
   into changeme.

## Behaviour changeme must design for (verified, tested on the real bytecode)

- **Payment.** `requestWithFailure(action, body, (target, selector), onFailure, IMD, amount)` pulls
  `amount` (not the price) from `msg.sender` with `transferFrom` to `payTo` in the same call. The
  caller must approve the Intake first, and should approve exactly `amount`. Paying less than
  `priceOf` reverts `PriceNotMet`. An unsold action (price 0) reverts `ActionNotSold`. An
  overpayment is forwarded whole. A short balance or allowance makes the token's error bubble up
  and records nothing.
- **Price changes.** The owner can change `priceOf` at any time, or set it to 0 to retire an
  action. Changeme reads `priceOf(action, IMD)` when it orders. An order for a retired action
  reverts until Intake sells it again.
- **Request id.** `keccak256(abi.encode(1, intake, ++nonce))`. It is stored before the payment moves.
- **Body.** 1 to 16,384 bytes, otherwise `EmptyBody` / `BodyTooLong`. It is readable only from the
  `Requested` event.
- **`onFailure` needs a target.** A non-zero `onFailure` with a zero callback target reverts
  `FailureHookWithoutTarget`.
- **Callbacks** (`complete`, writer only):
  - status 0 calls `onResult(bytes32 requestId, bytes32 resultHash, string uri)`.
  - status 1 (refused) and status 2 (failed) call `onFailure(bytes32, uint8, bytes32, uint16,
    uint16, bytes)`, but only if the writer passes non-empty args whose first two words are
    (requestId, status). Otherwise no failure callback is made.
  - Each call gets exactly `callbackGas` gas (200,000) and no value, in a low-level call. A
    revert or out-of-gas becomes `delivered = false` in `Completed`, and the request stays
    completed. Nothing is retried.
  - A writer that sends too little gas is refused with `CallbackGasShort`, so the callback is
    never starved.
  - A target without code is never called.
  - `complete` runs once per request. A re-entering `complete` reverts `AlreadyCompleted`, or
    `NotWriter` if the caller is not the writer.
- **Zero `resultHash`.** The Intake does not check for one, so changeme's `onResult` must treat it
  as a failure.

## Consequences for changeme

1. **A callback can be lost.** This happens when the target reverts or runs out of gas, when the
   writer sends empty failure args, or when the request never completes. Changeme's one-day
   timeout opens recovery. A late callback still counts until a retry or skip.
2. **Stipend budget.** A fresh storage write costs about 22k gas. The test recorder writes about
   6 fresh slots and then re-enters, which goes over 200,000
   (`test_callbackWritingFreshSlots_canRunOutOfStipend`). `onResult`/`onFailure` must stay well
   inside 200,000. Changeme packs the URI length with round state and stores up to four URI data
   words. A cold 128-byte success passed with a 150,000 stipend against the embedded mainnet
   Intake bytecode. See [repair measurements](../audit/repairs/REPORT.md).
3. **A callback can order the next job.** A callback with primed storage can call `request` again
   within the stipend (`test_callbackReenteringRequest_staysInsideStipend`). Changeme guards
   its lifecycle functions and rejects callbacks that reenter them.
4. **Pricing.** `price / 5` per message is 0.1 IMD at today's price, which is what the site shows
   as "add · 0.1 IMD". "build now · 0.2 IMD" is the site's figure, not the Intake's. The amount
   due is `price - collected` for that round.
5. **Version risk.** The Intake has an owner, who can change `payTo`, `writer`, `callbackGas` and
   prices. changeme has no owner, so it cannot follow a change of Intake address. That is a
   standing trust assumption on the Intake operator. `onResult` checks the Intake completion
   flag for the supplied active request ID. Intake's ABI exposes no result hash, URI or callback
   dispatch identity for that completed request, so authentication of these values depends on
   the authorized writer.
