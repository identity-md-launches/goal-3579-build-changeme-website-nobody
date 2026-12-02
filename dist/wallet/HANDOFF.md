# Wallet adapter handoff

Import `createWallet` from `dist/wallet/index.mjs`. Factory and module import
never request accounts or send transactions. Use the SITE-API v1 methods and
partial onState updates. Call `connect()` only from a connect intent,
`switchChain()` only from a separate switch intent, and `execute(q.id)` only
from an explicit confirmation of the immutable quote. Neither event detail
nor wallet discovery metadata provides a transaction recipient.

## Connection

EIP-6963 announces providers through the outer window. The adapter deduplicates
instances, observes legacy ethereum.providers and ethereum, and recognizes the
Coinbase extension provider. Mobile wallet in-app browsers with EIP-1193
injection use the same flow. No script or SDK is downloaded, no remote QR
session is created and no automatic navigation to a wallet occurs. A supported
external connector may supply its already explicitly selected EIP-1193 provider
through the factory's provider option. No external connector SDK is bundled;
ordinary non-injected mobile browsers must open the site in a wallet browser
or use an installed wallet. Actual mobile/Coinbase compatibility needs device
testing prior to release.

When more than one provider is available, `wallet.providers()` returns
{id,name} choices for the shell to render as text; `wallet.selectProvider(id)`
selects one while disconnected. The adapter never silently picks the first
among multiple candidates. Provider names are untrusted display strings.
No wallet icon URLs are used. Disconnect is local only, not a revoke.
Account or chain changes invalidate the review and any ongoing operation;
do not reuse a previously reviewed quote after changing account.

## Live actions

The history reader can intentionally trail head by confirmations. The wallet
uses a separate ephemeral zero-confirmation reader on the selected provider,
after fresh pinned deployment verification. It requires archive deployment
reads, canonical block reads, logs, estimates and simulation; unsupported RPC
methods fail closed. The supplied proofClient uses the existing proof reader
for accepted proof retrieval. All proof bytes are copied to immutable hex and
checked again against the accepted binding. No proof is substituted on retry.

Show the exact IMD due, current balance/allowance, fixed spender, reviewed
round, order flag and gas estimate. Extra quote fields:
- `approvalGasEstimate`: exact approval estimate or 0n.
- `mainGasEstimate`: main estimate or null if approval is necessary first.
- `gasEstimateIncomplete`: true when the main estimate is not yet possible.
- `gasEstimate`: sum of known estimates, not a maximum fee or an entire
  action estimate when incomplete.
- `orderedParent`, `messageSlot`, `lastSuccessfulRound`: expected event
  reconciliation details, also bound into the quote ID.

The token allowance is a prerequisite for a successful main simulation.
Without sufficient allowance, preparation simulates the exact approval only;
the primary call is estimated and simulated after confirmed approval, before
the main wallet prompt. The updated estimate is emitted as
`action.mainGasEstimate`. Display that distinction; never present incomplete
gas as total. If allowance already permits the main call, both simulations
are performed in preparation when needed. The wallet's own prompts provide
the final network fee review.

A positive due with any different existing allowance (including excess) uses
approve(Changeme,due), not approve(Changeme,difference). An exact existing
allowance is reused. Zero due sends no approval; clearAllowance separately
reviews approve(Changeme,0). Display residual allowance and the possibility of
clearing it even on error/cancelled/stale actions. No automatic revoke.

Receipt validation checks canonical inclusion, success, exact mined transaction
and matching logs, then fresh account funds. Approval success is not action
success. Confirmed means canonical at the time of checking, not finalized.
On a timeout, cancellation, wallet change, or other error after submission,
inspect and retain the hash; cancellation here cannot cancel a submitted
transaction. Refresh before any fresh attempt. The contract lacks expected
round, price cap and deadline inputs. Exact positive approval limits the
pull, not the round or timing; free calls with existing allowance can still
be affected by price drift. Neither an allowance nor simulation removes
mempool race risk. Do not promise atomicity or finality.

## Scope and evidence

Run `node --test web-checks/wallet/*.test.mjs` from the root. Fixture uses
the pinned compiled runtime and deterministic recording provider; no network
wallet prompts, actual approvals, orders or payments. Independent wallet,
browser and release review remain outstanding. No deployment address is
provided by the adapter, and no deployment or publication is authorized.
