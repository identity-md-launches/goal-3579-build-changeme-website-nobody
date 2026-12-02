# Hostile dependencies and card metadata

| Rule | Regression tests |
| --- | --- |
| IMD transfer and approval hooks cannot reenter add, retry, skip, save or timeout recording. The hooks cannot deliver authenticated callbacks. | `test_TokenTransferAndApproveCannotReenterLifecycle` |
| Intake cannot mutate the round by calling back while a timeout retry replaces the old request. Duplicate IDs and the zero sentinel are refused atomically. | `test_IntakeCannotCompleteOldRequestInsideTimeoutRetry`, `test_IntakeCannotReuseHistoricalRequestId`, `test_IntakeCannotReturnClearedRequestSentinel` |
| Resolver calls run statically under the same lifecycle lock during save and ordering. Failed resolution leaves ordering and later saves available. | `test_ResolverSeesLifecycleLockDuringSave`, `test_OrderingCanSaveThroughCheckingResolver`, `test_FailingEnsReadsLeaveOrderLiveAndSaveAvailable` |
| Minting to a receiver skips the receiver hook. Safe transfer invokes it after ownership is updated. The receiver can forward its card and cannot bypass lifecycle rules or authenticate as Intake. A rejected hook rolls back ownership and balances. | `test_ReceiverHookOnlyRunsOnSafeTransferAndSeesConsistentState`, `test_ReceiverRevertCopyIsBoundedAndTransferRollsBack` |
| Changing quotes, early pushes, fifth-message builds, retries, and skipped rounds conserve payment across users, Changeme, and the treasury. Late callbacks cannot change another attempt or round. | `testFuzz_PaymentConservationAndRoundIsolation` |
| ENS saves select the latest successful round, including while a newer build is pending or after a skipped round. Empty, stale and invalid reads do not write. Historical CIDs stay fixed and a later save cannot backfill an older round. | `test_FailingEnsReadsLeaveOrderLiveAndSaveAvailable`, `test_MetadataTracksOnlyLastBuiltRoundAndHistoricalCidIsImmutable`, `test_SaveDoesNotBackfillAnOlderSuccessfulRound` |
| Metadata encodes the exact SVG fallback and later the CID image path. A transfer preserves the card's round, slot, message and current metadata. | `test_MetadataTracksOnlyLastBuiltRoundAndHistoricalCidIsImmutable` |
| The deployed contract exposes the ERC-721 interfaces without ERC-2981 or common ownership, pause and upgrade entry points. Minting continues across rounds with sequential IDs. | `test_UncappedCardsAndNoAdministrativeOrRoyaltySurface`; source review for the absence of a cap, forwarding fallback and delegatecalls |
| Short and oversized service replies and oversized receiver reverts cannot cause unbounded caller copies. Oversized proofs fail before ordering or payment. | `test_RejectsShortAndLargeServiceReturnsAndBoundsRevertCopy`, `test_ReceiverRevertCopyIsBoundedAndTransferRollsBack`, `test_OversizedProofRejectedBeforeOrdering` |

## Repairs and limits

- The round engine uses the existing guard for timeout marking and checks the guard in authenticated callbacks. Normal callbacks still pass the existing cold 200,000-gas stipend cases.
- Request IDs must be nonzero and unique for the lifetime of the contract. A refused request reverts the mint, payments and approval with the rest of the transaction.
- The public ENS lookup shares the 60,000-gas read cap with ordering and saves. CID attribution still depends on the ENS record's publication timing. A current contenthash alone cannot authenticate which build published it.
- Fixed-service success replies must be one word. The ERC-721 receiver may return the standard acceptance word with trailing bytes. Both call paths copy at most 256 bytes of revert data. Service and receiver execution stays subject to transaction gas. Required service failure or receiver rejection rolls back the enclosing call.
- Proof parsing retains its existing length and nesting limits. The engine rejects oversized ordering proofs in calldata before allocating a memory copy.

These checks use local service doubles for hostile behavior. The existing full suite also exercises the pinned Intake runtime. Independent review remains a deployment gate.
