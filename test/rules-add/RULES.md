# Paid-message rules

All cases call the deployed `Changeme` test instance through its public entry points. The tests use the repository's IMD and Intake mocks at the fixed integration addresses. Amounts in payment examples are IMD base units.

| Rule or boundary | Test | Result |
| --- | --- | --- |
| Every byte value, including NUL, ASCII control bytes, uppercase letters, punctuation and bytes above ASCII | `test_All256SingleByteMessages` | Pass. All 42 allowed bytes mint and charge the correct due. All 214 other bytes revert without changing payment, mint or round state. |
| Lengths 0, 1, 80 and 81 bytes | `test_LengthsZeroOneEightyAndEightyOne` | Pass. Only 1 and 80 succeed and the stored messages match byte for byte. |
| One submission per wallet per round, lock during a build, and wallet eligibility in the next round | `test_OnePerWalletPerRoundAndAddLockedDuringBuild` | Pass. Duplicate and pending adds leave state unchanged. The original wallet can add once the build succeeds. |
| Exact ceiling due for positive quotes, including large prices | `testFuzz_ExactCeilDue`, `test_MaxUint256QuoteDoesNotOverflowCeiling` | Pass. The exact allowance is consumed and the due stays in Changeme until ordering. The maximum quote is accepted without overflow. |
| No mint at a zero quote or when the wallet balance falls short | `test_ZeroQuoteAndInsufficientBalanceCannotMint` | Pass. Both revert with the expected error and leave the next card unminted. |
| Fifth add orders automatically and covers a higher current price | `test_FifthMessageCoversPriceIncrease` | Pass. Four dues of 10 and a fifth due of 13 leave a top-up of 8 on a quote of 61. |
| Rounding surplus and lower quotes | `test_FifthMessageKeepsCeilingDuesAndPaysExactPrice`, `test_PriceDecreaseNeedsNoTopUpAndPreservesSurplus` | Pass. Intake receives exactly 11 and 26 respectively. Surpluses of 4 and 20 stay in Changeme. |
| Early push spends prior dues and collects the remaining current price from the triggering wallet | `test_EarlyPushUsesPriorDuesAndCoversRemainder` | Pass. The second wallet pays 43 after the first paid 10, and Intake collects 53. |
| Initial token pull reverts or returns false | `test_InitialTransferRevertOrFalseLeavesAddUnchanged` | Pass. Both failures preserve balances, allowances and game state. The wallet can then mint card 1. |
| Top-up fails after the initial due and mint steps | `test_FailedFifthTopUpRollsBackPaymentAndMint` | Pass. The fifth card and payment roll back. The same wallet can retry with the exact allowance and receive card 5. |
| Intake fails while collecting payment after creating the request | `test_FailedIntakeCollectionRollsBackRequestAndBothPayments` | Pass. Both payment steps, allowances, mint, request record and round state roll back. The previous card persists and a subsequent push orders successfully. |
| Post-success order requires proof and uses the continue quote | `test_MissingOrderProofRollsBackThenValidProofPaysContinuePrice` | Pass. Missing proof rolls back payment and mint. A valid proof lets the same wallet pay exactly 61 and order. |
| Card ownership, round, slot and message, and issuance across rounds | `test_UncappedIssuanceAcrossRoundsWithSequentialCardFields` and successful-add cases | Pass. The live add path issues 130 sequential cards over 26 completed rounds, with all card fields checked. Source inspection found no separate supply cap. |

No source repair was needed for the paid-message rules covered here.
