# Recovery and proof rules

The tests use the fixed IMD and Intake addresses with the repository's token and Intake mocks. Successful orders assert one exact approval before Intake requests the build, full payment to Intake's payee, and zero remaining allowances for both payment steps. Retries use separate funds from a different wallet. No paid request was sent.

| Rule | Test |
| --- | --- |
| Empty retry repeats the original open body byte for byte, quotes the full current price, and leaves original contributions and cards intact. A one-unit allowance shortfall leaves the failure recoverable. | `test_EmptyRetryRepeatsOpenBodyAtFullCurrentPrice` |
| A 36-byte override before any success orders a continuation with the named IPFS value. The next empty retry returns to the original open body. | `test_OverrideBeforeSuccessUsesNamedIpfsAndDoesNotReplaceOpenDefault` |
| New orders after success authenticate the raw proof bytes, extract a nested job ID, and use boolean IPFS. Empty proofs, changes to whitespace, and proofs from an older successful round revert atomically. | `test_ProofChecksExactBytesAndUsesNestedJobIdThenRotatesHash` |
| After success, retry rejects invalid lengths, including authenticated result JSON, and rejects a malformed 36-byte ID. A valid override uses boolean IPFS and preserves the proof-derived parent for the next empty retry. | `test_RetryAfterSuccessRejectsInvalidLengthsAndKeepsProofDerivedDefault` |
| A silent request can be retried at the one-day boundary. Both callback types for the superseded request leave its replacement intact. | `test_TimeoutBoundaryAllowsRetryAndOldCallbackCannotMutateReplacement` |
| Skip waits a day from an explicit failure, keeps the minted card, and lets the same author order again in the next round. | `test_CallbackFailureSkipBoundaryAndSameWalletCanOrderNextRound` |
| Skip becomes available two days after a silent order. A skipped request cannot be revived by a late callback. | `test_SilentSkipAtTwoDaysWithoutTimeoutTransaction` |
| Delayed timeout recording and a failure callback after the deadline preserve the original timeout timestamp. | `test_DelayedTimeoutRecordingOrLateFailureUsesOriginalDeadline` |
| Late success can advance the round up until a retry or skip supersedes the request. | `test_LateSuccessCountsWithoutExplicitTimeoutRecording` |

## Timestamp semantics

A request ordered at timestamp `t` with no callback is effectively failed at `t + 1 days`, inclusive. The public round views expose that failure from the deadline. Anyone can record it with `markTimedOut`. A successful `retry` or `skip` records it atomically if needed. The skip deadline is `failedAt + 1 days`, inclusive. A failure callback before the timeout uses the callback timestamp. A failure callback at or after the timeout records the callback status and reason while retaining the timeout deadline even if nobody called `markTimedOut`. Retry replaces the active request and starts a fresh deadline. Skip invalidates the active request and advances the round. The existing timestamp and callback assertions outside this suite still pass.

## Checks and release gates

- `sh tools/forge-test.sh --match-path 'test/rules-recovery/*.t.sol'` passed all 9 tests.
- `sh tools/forge-test.sh` passed all 222 tests.
- `forge test --offline --use tools/solc/solc-linux-amd64-v0.8.28 --match-path 'test/rules-recovery/*.t.sol' -vvvv` passed all 9 tests and emitted 19 request bodies. The POST check used each of the 6 distinct bodies verbatim as the envelope's `input`, with the unversioned action. Each returned HTTP 200 with no blockers. [Request checker](https://api.imd.fun/requests/check)

The existing release constraints in [BODIES.md](../../docs/BODIES.md#release-gate) still apply. The checker can block a pre-success override whose parent already has a hosted site. Paid continuation authorization for the eventual contract and the ability to reserve or publish `made-by-chat` remain unverified. Independent security review and deployment admission are separate goal gates.
