// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test, console} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {Changeme} from "../../src/Changeme.sol";
import {ResultProof} from "../../src/proof/ResultProof.sol";
import {IntakeConfig, IIntake, IIntakeJobCallbacks} from "../../src/intake/IIntake.sol";
import {MockIntake} from "../mocks/MockIntake.sol";
import {MockIMD} from "../mocks/MockIMD.sol";

/// @dev Foundry cheatcode that marks an account's storage cold again (not in the vendored forge-std).
interface ICoolCheat {
    function cool(address target) external;
}

/// @title Lifecycle audit reproductions (audit/lifecycle/REPORT.md)
/// @notice Each `test_LCxx_*` passes while the defect or risk it names is present. A repair should
///         flip the documented assertion into a regression assertion. `test_Check_*` record
///         measurements used by the report and are not findings.
contract AuditLifecycleTest is Test {
    bytes32 constant OPEN = IntakeConfig.ACTION_JOB_OPEN;
    bytes32 constant CONTINUE = IntakeConfig.ACTION_JOB_CONTINUE;
    uint256 constant OPEN_PRICE = 500;
    uint256 constant CONTINUE_PRICE = 700;
    uint256 constant FUNDS = 1_000_000;
    uint256 constant START = 20_000;
    address constant PAYEE = address(0xA11CE);
    address constant WRITER = address(0xB0B);
    address constant STRANGER = address(0x5157);
    address constant RETRIER = address(0x7E7);
    string constant JOB_A = "4c4b6b52-15da-498c-8548-54561a2a340f";
    string constant JOB_B = "6c283b0c-103c-43a4-a4f8-bb78284b009e";
    bytes constant GOOD_PROOF = '{"status":"done","jobId":"4c4b6b52-15da-498c-8548-54561a2a340f"}';
    // A result that names its own job and, nested, the job it continued from.
    bytes constant PARENT_PROOF =
        '{"jobId":"4c4b6b52-15da-498c-8548-54561a2a340f","parent":{"jobId":"6c283b0c-103c-43a4-a4f8-bb78284b009e"}}';
    // A result that carries the id under another key.
    bytes constant JOB_ID_SNAKE_PROOF = '{"status":"done","job_id":"4c4b6b52-15da-498c-8548-54561a2a340f"}';

    Changeme game;
    MockIntake intake;
    MockIMD imd;

    function setUp() public {
        vm.warp(START);
        vm.etch(IntakeConfig.INTAKE, address(new MockIntake(PAYEE, WRITER)).code);
        vm.etch(IntakeConfig.IMD, address(new MockIMD()).code);
        intake = MockIntake(IntakeConfig.INTAKE);
        imd = MockIMD(IntakeConfig.IMD);
        intake.setPayTo(PAYEE);
        intake.setWriter(WRITER);
        intake.setCallbackGas(200_000);
        intake.setPrice(OPEN, address(imd), OPEN_PRICE);
        intake.setPrice(CONTINUE, address(imd), CONTINUE_PRICE);
        game = new Changeme();
    }

    // ------------------------------------------------------------------ LC-01

    /// LC-01: once a build has succeeded, an unusable result.json (here: a nested parent jobId)
    /// makes every ordering path revert, and no timeout, retry or skip can ever unlock the round.
    function test_LC01_ConflictingNestedJobIdLocksContractForever() public {
        _lockedAfterSuccess(PARENT_PROOF, abi.encodeWithSelector(ResultProof.JobIdConflict.selector, uint256(66)));
    }

    /// LC-01: a result.json that carries the id under another key has the same effect.
    function test_LC01_MissingJobIdLocksContractForever() public {
        _lockedAfterSuccess(JOB_ID_SNAKE_PROOF, abi.encodeWithSelector(ResultProof.JobIdMissing.selector));
    }

    /// LC-01: a result.json above MAX_PROOF_BYTES (16 KiB) has the same effect.
    function test_LC01_OversizedResultLocksContractForever() public {
        bytes memory big = bytes.concat('{"jobId":"', bytes(JOB_A), '","log":"', _fill(16_400), '"}');
        _lockedAfterSuccess(big, abi.encodeWithSelector(ResultProof.ProofTooLarge.selector, big.length));
    }

    function _lockedAfterSuccess(bytes memory resultJson, bytes memory expectedError) private {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        _result(id, keccak256(resultJson), "ipfs://site");
        assertEq(game.lastSuccessfulRound(), 1);
        assertEq(game.currentRound(), 2);

        for (uint256 i = 0; i < 4; ++i) {
            _add(address(uint160(0x2000 + i)), "more blue", false, "");
        }
        address fifth = address(0x2004);
        _fund(fifth, CONTINUE_PRICE);
        vm.expectRevert(expectedError);
        vm.prank(fifth);
        game.add("more blue", false, resultJson);
        // A push from any earlier slot is the only other ordering path and it fails the same way.
        vm.expectRevert(expectedError);
        vm.prank(fifth);
        game.add("more blue", true, resultJson);

        // Months later nothing has moved: no request exists, so there is nothing to time out,
        // retry (including with the explicit 36-byte job id docs/PROOF.md names as a fallback)
        // or skip.
        vm.warp(block.timestamp + 365 days);
        vm.expectRevert(Changeme.TooEarly.selector);
        game.markTimedOut();
        _fund(RETRIER, CONTINUE_PRICE);
        vm.expectRevert(Changeme.NotFailed.selector);
        vm.prank(RETRIER);
        game.retry(bytes(JOB_A));
        vm.expectRevert(Changeme.NotFailed.selector);
        vm.prank(RETRIER);
        game.retry("");
        vm.expectRevert(Changeme.NotFailed.selector);
        game.skip();

        (uint256 count, uint256 contributed, bytes32 requestId,,,, bool pending, bool failed,,) = game.roundInfo(2);
        assertEq(count, 4);
        assertEq(requestId, bytes32(0));
        assertFalse(pending);
        assertFalse(failed);
        // Four contributions stay in the contract with no path to Intake or back to their payers.
        assertEq(contributed, 4 * (CONTINUE_PRICE / 5));
        assertEq(imd.balanceOf(address(game)), 4 * (CONTINUE_PRICE / 5));
        assertEq(game.currentRound(), 2);
    }

    // ------------------------------------------------------------------ LC-02

    /// LC-02: the callback stipend is set by Intake's owner. Below about 157,500 gas (see
    /// test_Check_MinimumDeliveringStipend) a cold success callback with a 128-byte URI is not delivered, Intake marks the request completed, and the success
    /// can never be replayed: the round can only time out.
    function test_LC02_SuccessLostBelowStipendMarginAndCannotBeReplayed() public {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        string memory uri = string(_fill(128));
        bytes32 hash = keccak256(GOOD_PROOF);

        uint256 snap = vm.snapshotState();
        assertTrue(_resultDelivered(id, hash, uri), "200k stipend delivers");
        assertEq(game.lastSuccessfulRound(), 1);
        vm.revertToState(snap);

        intake.setCallbackGas(150_000);
        assertFalse(_resultDelivered(id, hash, uri), "150k stipend does not deliver");
        assertEq(game.lastSuccessfulRound(), 0);
        vm.expectRevert(abi.encodeWithSelector(IIntake.AlreadyCompleted.selector, id));
        vm.prank(WRITER);
        intake.complete(id, 0, hash, uri, abi.encode(id, hash, uri));

        vm.warp(block.timestamp + 1 days);
        game.markTimedOut();
        (,,,,,, bool pending, bool failed, bool succeeded,) = game.roundInfo(1);
        assertFalse(pending);
        assertTrue(failed);
        assertFalse(succeeded);
    }

    // ------------------------------------------------------------------ LC-03

    /// LC-03: a free skip by anyone, two days after a silent order, discards a finished build whose
    /// late success callback is still on its way.
    function test_LC03_FreeSkipDiscardsPaidLateSuccess() public {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        vm.warp(block.timestamp + 2 days);
        vm.prank(STRANGER); // holds no IMD and has no card
        game.skip();
        assertEq(game.currentRound(), 2);

        vm.recordLogs();
        vm.prank(WRITER);
        intake.complete(id, 0, keccak256(GOOD_PROOF), "ipfs://site", abi.encode(id, keccak256(GOOD_PROOF), "ipfs://site"));
        assertTrue(_lastDelivered(), "Intake reports the paid result delivered");
        assertEq(game.lastSuccessfulRound(), 0, "but it was discarded");
        (,,,,,,,, bool succeeded,) = game.roundInfo(1);
        assertFalse(succeeded);
        assertEq(imd.balanceOf(PAYEE), OPEN_PRICE);
    }

    // ------------------------------------------------------------------ LC-04

    /// LC-04: Intake does not bind success-callback arguments to the request being completed.
    /// Completing a superseded request with arguments naming the live request succeeds the round,
    /// and the live request's own completion is then ignored.
    function test_LC04_SuccessArgsNotBoundToCompletedRequest() public {
        bytes32 first = _add(address(0x1001), "build a page", true, "");
        vm.warp(block.timestamp + 1 days);
        _fund(RETRIER, OPEN_PRICE);
        vm.prank(RETRIER);
        game.retry("");
        bytes32 live = game.roundRequestId(1);
        assertTrue(live != first);

        bytes32 wrongHash = keccak256("result of the superseded attempt");
        vm.prank(WRITER);
        intake.complete(first, 0, wrongHash, "old", abi.encode(live, wrongHash, "old"));
        assertEq(game.lastSuccessfulRound(), 1);
        (,,, bytes32 storedHash,,,,,, string memory uri) = game.roundInfo(1);
        assertEq(storedHash, wrongHash);
        assertEq(uri, "old");

        _result(live, keccak256(GOOD_PROOF), "new");
        (,,, storedHash,,,,,,) = game.roundInfo(1);
        assertEq(storedHash, wrongHash, "the live request's own result is ignored");
    }

    // ------------------------------------------------------------------ LC-05

    /// LC-05: a late success keeps the timeout's failure status, and a retry keeps the previous
    /// attempt's status and reason while the new attempt is pending.
    function test_LC05_StaleFailureDataOnSucceededAndRetriedRounds() public {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        vm.warp(block.timestamp + 1 days);
        game.markTimedOut();
        _result(id, keccak256(GOOD_PROOF), "late");
        (,,,,, uint256 failedAt, bool pending, bool failed, bool succeeded,) = game.roundInfo(1);
        assertTrue(succeeded);
        assertFalse(failed);
        assertFalse(pending);
        assertEq(failedAt, START + 1 days, "a succeeded round still reports a failure time");
        (uint8 status,, bool answered) = game.roundFailure(1);
        assertEq(status, IntakeConfig.STATUS_FAILED, "a succeeded round still reports failure status");
        assertTrue(answered);

        // Round 2: explicit failure, then a retry; the pending attempt reports the old failure.
        bytes32 id2 = _add(address(0x1002), "more blue", true, GOOD_PROOF);
        _failure(id2, 1, bytes32("refused"));
        _fund(RETRIER, CONTINUE_PRICE);
        vm.prank(RETRIER);
        game.retry("");
        (,,,,,, pending, failed,,) = game.roundInfo(2);
        assertTrue(pending);
        assertFalse(failed);
        bytes32 reason;
        (status, reason, answered) = game.roundFailure(2);
        assertEq(status, 1);
        assertEq(reason, bytes32("refused"));
        assertFalse(answered);
    }

    // ------------------------------------------------------------------ LC-06

    /// LC-06: before the first success a proof is checked against the current round's zero
    /// result hash, so it always reverts ZeroResultHash rather than a proof-specific error.
    function test_LC06_PreSuccessProofAlwaysRevertsZeroResultHash() public {
        _fund(address(0x1001), OPEN_PRICE);
        vm.expectRevert(ResultProof.ZeroResultHash.selector);
        vm.prank(address(0x1001));
        game.add("build a page", true, GOOD_PROOF);
    }

    // ------------------------------------------------------------------ LC-07

    /// LC-07: add on a failed round reverts with NotFailed, the opposite of the round's state.
    function test_LC07_AddOnFailedRoundRevertsNotFailed() public {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        _failure(id, 2, bytes32("x"));
        _fund(address(0x1002), OPEN_PRICE);
        vm.expectRevert(Changeme.NotFailed.selector);
        vm.prank(address(0x1002));
        game.add("hello", false, "");
    }

    // ------------------------------------------------------------------ LC-08

    /// LC-08: any payer can retry a failed first round from an arbitrary job id; the order publishes
    /// to "made-by-chat" and is never stored as the round's default.
    function test_LC08_ArbitraryOverrideParentBeforeFirstSuccessPublishesMadeByChat() public {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        _failure(id, 2, bytes32("x"));
        _fund(RETRIER, CONTINUE_PRICE);
        vm.recordLogs();
        vm.prank(RETRIER);
        game.retry(bytes(JOB_B));
        bytes memory body = _lastRequestBody();
        assertTrue(_contains(body, bytes.concat('"ipfs":"made-by-chat","parentJobId":"', bytes(JOB_B), '"')));
        assertEq(game.originalParent(1).length, 0);
    }

    // ------------------------------------------------------------------ LC-09

    /// LC-09: messageAt is zero-based while MessageAdded and cards use one-based slots.
    function test_LC09_MessageAtSlotIsZeroBased() public {
        _add(address(0x1001), "first", false, "");
        (address author, string memory message) = game.messageAt(1, 0);
        assertEq(author, address(0x1001));
        assertEq(message, "first");
        vm.expectRevert();
        game.messageAt(1, 1);
    }

    // ------------------------------------------------------------------ measurements

    /// Worst-case proof parse: a 16 KiB result.json, measured through a full fifth-message order.
    function test_Check_MaxProofOrderGas() public {
        bytes memory head = bytes.concat('{"jobId":"', bytes(JOB_A), '","log":"');
        bytes memory big = bytes.concat(head, _fill(ResultProof.MAX_PROOF_BYTES - head.length - 2), '"}');
        assertEq(big.length, ResultProof.MAX_PROOF_BYTES);
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        _result(id, keccak256(big), "ipfs://site");
        _fund(address(0x1002), CONTINUE_PRICE);
        uint256 before = gasleft();
        vm.prank(address(0x1002));
        game.add("more blue", true, big);
        uint256 used = before - gasleft();
        console.log("add+order with 16384-byte proof, gas:", used);
        assertLt(used, 10_000_000);
        assertEq(game.originalParent(2), bytes(JOB_A));
    }

    /// Cold onResult with a 128-byte URI, measured with an explicit gas limit.
    function test_Check_ColdResultCallbackGas() public {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        bytes memory data =
            abi.encodeCall(IIntakeJobCallbacks.onResult, (id, keccak256(GOOD_PROOF), string(_fill(128))));
        ICoolCheat(address(vm)).cool(address(game));
        vm.prank(address(intake));
        uint256 before = gasleft();
        (bool ok,) = address(game).call{gas: 200_000}(data);
        uint256 used = before - gasleft();
        assertTrue(ok);
        console.log("cold onResult(128-byte uri) gas incl. call overhead:", used);
    }

    /// Smallest Intake stipend that still delivers a cold success with a 128-byte URI (100-gas steps).
    function test_Check_MinimumDeliveringStipend() public {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        string memory uri = string(_fill(128));
        uint256 lo = 100_000;
        uint256 hi = 200_000;
        while (hi - lo > 100) {
            uint256 mid = (lo + hi) / 2;
            uint256 snap = vm.snapshotState();
            intake.setCallbackGas(uint64(mid));
            bool delivered = _resultDelivered(id, keccak256(GOOD_PROOF), uri) && game.lastSuccessfulRound() == 1;
            vm.revertToState(snap);
            if (delivered) hi = mid;
            else lo = mid;
        }
        console.log("minimum delivering stipend (cold, 128-byte uri):", hi);
        assertLt(hi, 200_000);
        assertGt(hi, 140_000);
    }

    // ------------------------------------------------------------------ helpers

    function _fund(address who, uint256 amount) private {
        imd.mint(who, amount);
        vm.prank(who);
        imd.approve(address(game), amount);
    }

    function _add(address who, string memory message, bool push, bytes memory proof) private returns (bytes32) {
        _fund(who, CONTINUE_PRICE > OPEN_PRICE ? CONTINUE_PRICE : OPEN_PRICE);
        vm.prank(who);
        game.add(message, push, proof);
        return game.roundRequestId(game.currentRound());
    }

    function _result(bytes32 id, bytes32 hash, string memory uri) private {
        vm.prank(WRITER);
        intake.complete(id, 0, hash, uri, abi.encode(id, hash, uri));
    }

    function _failure(bytes32 id, uint8 status, bytes32 reason) private {
        vm.prank(WRITER);
        intake.complete(id, status, bytes32(0), "", abi.encode(id, status, reason, uint16(0), uint16(0), bytes("")));
    }

    function _resultDelivered(bytes32 id, bytes32 hash, string memory uri) private returns (bool) {
        ICoolCheat(address(vm)).cool(address(game));
        vm.recordLogs();
        vm.prank(WRITER);
        intake.complete(id, 0, hash, uri, abi.encode(id, hash, uri));
        return _lastDelivered();
    }

    function _lastDelivered() private returns (bool delivered) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool seen;
        for (uint256 i = 0; i < logs.length; ++i) {
            if (logs[i].emitter == address(intake) && logs[i].topics[0] == IIntake.Completed.selector) {
                (,,, delivered) = abi.decode(logs[i].data, (uint8, bytes32, string, bool));
                seen = true;
            }
        }
        assertTrue(seen, "Completed emitted");
    }

    function _lastRequestBody() private returns (bytes memory body) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; ++i) {
            if (logs[i].emitter == address(intake) && logs[i].topics[0] == IIntake.Requested.selector) {
                (body,,,,) = abi.decode(logs[i].data, (bytes, address, bytes4, address, uint256));
            }
        }
        assertTrue(body.length != 0, "Requested emitted");
    }

    function _fill(uint256 n) private pure returns (bytes memory out) {
        out = new bytes(n);
        for (uint256 i = 0; i < n; ++i) {
            out[i] = "a";
        }
    }

    function _contains(bytes memory hay, bytes memory needle) private pure returns (bool) {
        if (needle.length > hay.length) return false;
        for (uint256 i = 0; i + needle.length <= hay.length; ++i) {
            bool same = true;
            for (uint256 j = 0; j < needle.length; ++j) {
                if (hay[i + j] != needle[j]) {
                    same = false;
                    break;
                }
            }
            if (same) return true;
        }
        return false;
    }
}
