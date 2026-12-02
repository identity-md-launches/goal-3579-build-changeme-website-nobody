// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test, console} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {Changeme} from "../../src/Changeme.sol";
import {OrderBody} from "../../src/body/OrderBody.sol";
import {ResultProof} from "../../src/proof/ResultProof.sol";
import {IntakeConfig, IIntake} from "../../src/intake/IIntake.sol";
import {MockIntake} from "../mocks/MockIntake.sol";
import {MockIMD} from "../mocks/MockIMD.sol";
import {IntakeMainnetCode} from "../mocks/IntakeMainnetCode.sol";
import {IIntakeAdmin} from "../intake/IntakeBehaviour.sol";

/// @dev Foundry cheatcode that marks an account's storage cold again (not in the vendored forge-std).
interface ICoolCheat {
    function cool(address target) external;
}

/// @title Lifecycle regressions for the findings in audit/lifecycle/REPORT.md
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

    function test_LC01_ConflictingNestedJobIdCanRecover() public {
        _recoverAfterBadProof(PARENT_PROOF, abi.encodeWithSelector(ResultProof.JobIdConflict.selector, uint256(66)));
    }

    function test_LC01_MissingJobIdCanRecover() public {
        _recoverAfterBadProof(JOB_ID_SNAKE_PROOF, abi.encodeWithSelector(ResultProof.JobIdMissing.selector));
    }

    function test_LC01_OversizedResultCanRecover() public {
        bytes memory big = bytes.concat('{"jobId":"', bytes(JOB_A), '","log":"', _fill(16_400), '"}');
        _recoverAfterBadProof(big, abi.encodeWithSelector(ResultProof.ProofTooLarge.selector, big.length));
    }

    // RC-01 repair (audit/followup): recovery is bound to the hashed result.json, so a result whose
    // bytes nobody can supply can no longer be recovered with a chosen job id.
    function test_LC01_UnavailableResultNeedsTheHashedBytes() public {
        _result(_add(address(0x1001), "build a page", true, ""), keccak256(GOOD_PROOF), "ipfs://site");
        _add(address(0x1001), "more blue", false, "");
        vm.warp(game.proofRecoveryAt());
        vm.expectRevert(Changeme.InvalidProof.selector);
        vm.prank(address(0x1001));
        game.recoverProof("", 0);
        bytes memory forged = bytes.concat('{"status":"done","jobId":"', bytes(JOB_A), '" }');
        vm.expectRevert(Changeme.InvalidProof.selector);
        vm.prank(address(0x1001));
        game.recoverProof(forged, _at(forged, JOB_A));
        assertEq(game.roundRequestId(2), bytes32(0));
        vm.prank(address(0x1001));
        game.recoverProof(GOOD_PROOF, _at(GOOD_PROOF, JOB_A));
        assertEq(game.originalParent(2), bytes(JOB_A));
        assertTrue(game.roundRequestId(2) != 0);
        assertEq(imd.balanceOf(PAYEE), OPEN_PRICE + CONTINUE_PRICE);
    }

    function test_LC01_NormalProofOrderRemainsAvailableAfterRecoveryOpens() public {
        _result(_add(address(0x1001), "build a page", true, ""), keccak256(GOOD_PROOF), "ipfs://site");
        _add(address(0x1001), "more blue", false, "");
        vm.warp(game.proofRecoveryAt());
        _add(address(0x1002), "more blue", true, GOOD_PROOF);
        assertEq(game.originalParent(2), bytes(JOB_A));
        vm.expectRevert(Changeme.ProofRecoveryUnavailable.selector);
        vm.prank(address(0x1001));
        game.recoverProof(GOOD_PROOF, _at(GOOD_PROOF, JOB_A));
    }

    function _recoverAfterBadProof(bytes memory resultJson, bytes memory expectedError) private {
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
        vm.expectRevert(expectedError);
        vm.prank(fifth);
        game.add("more blue", true, resultJson);
        assertEq(game.roundRequestId(2), bytes32(0));
        assertEq(imd.balanceOf(address(game)), 4 * (CONTINUE_PRICE / 5));

        uint256 availableAt = game.proofRecoveryAt();
        assertEq(availableAt, block.timestamp + 1 days);
        vm.warp(availableAt - 1);
        vm.expectRevert(Changeme.TooEarly.selector);
        vm.prank(address(0x2000));
        game.recoverProof(resultJson, _at(resultJson, JOB_A));
        vm.warp(availableAt);
        vm.expectRevert(Changeme.ProofRecoveryUnavailable.selector);
        vm.prank(fifth);
        game.recoverProof(resultJson, _at(resultJson, JOB_A));
        vm.expectRevert(Changeme.InvalidProof.selector);
        vm.prank(address(0x2000));
        game.recoverProof("", 0);
        vm.expectRevert(Changeme.InvalidProof.selector);
        vm.prank(address(0x2000));
        game.recoverProof(resultJson, _at(resultJson, JOB_A) + 1);
        vm.expectRevert(Changeme.NotFailed.selector);
        vm.prank(fifth);
        game.retry("");
        vm.expectRevert(Changeme.NotFailed.selector);
        game.skip();

        uint256 balance = imd.balanceOf(address(0x2000));
        vm.recordLogs();
        vm.prank(address(0x2000));
        game.recoverProof(resultJson, _at(resultJson, JOB_A));
        bytes memory body = _lastRequestBody();
        // Exact input bytes checked in audit/repairs/recovery.input.json.
        assertEq(keccak256(body), 0x2a6ccc6ffec069e299d683e5436c70d684a027ba71848a519480f51cfae8fd9f);
        assertTrue(_contains(body, bytes.concat('"ipfs":true,"parentJobId":"', bytes(JOB_A), '"')));
        assertTrue(_contains(body, "[more blue] [more blue] [more blue] [more blue]"));
        assertEq(game.originalParent(2), bytes(JOB_A));
        (uint256 count,, bytes32 requestId,,,, bool pending, bool failed,,) = game.roundInfo(2);
        assertEq(count, 4);
        assertTrue(requestId != 0);
        assertTrue(pending);
        assertFalse(failed);
        assertEq(imd.balanceOf(address(game)), 0);
        assertEq(imd.balanceOf(PAYEE), OPEN_PRICE + CONTINUE_PRICE);
        assertEq(balance - imd.balanceOf(address(0x2000)), CONTINUE_PRICE / 5);

        _failure(requestId, IntakeConfig.STATUS_FAILED, "failed");
        _fund(RETRIER, CONTINUE_PRICE);
        vm.recordLogs();
        vm.prank(RETRIER);
        game.retry("");
        assertEq(_lastRequestBody(), body);
        assertEq(game.originalParent(2), bytes(JOB_A));
        assertEq(imd.balanceOf(PAYEE), OPEN_PRICE + 2 * CONTINUE_PRICE);
        _result(game.roundRequestId(2), keccak256(GOOD_PROOF), "ipfs://recovered");
        assertEq(game.lastSuccessfulRound(), 2);
    }

    // ------------------------------------------------------------------ LC-02

    function test_LC02_DeliversAtReducedStipendAndRetainsTimeoutFallback() public {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        string memory uri = string(_fill(128));
        bytes32 hash = keccak256(GOOD_PROOF);

        uint256 snap = vm.snapshotState();
        assertTrue(_resultDelivered(id, hash, uri), "200k stipend delivers");
        assertEq(game.lastSuccessfulRound(), 1);
        assertTrue(vm.revertToState(snap));

        intake.setCallbackGas(150_000);
        assertTrue(_resultDelivered(id, hash, uri), "150k stipend delivers");
        assertEq(game.lastSuccessfulRound(), 1);
        (,,,,,,,,, string memory stored) = game.roundInfo(1);
        assertEq(stored, uri);
        assertTrue(vm.revertToStateAndDelete(snap));

        intake.setCallbackGas(100_000);
        assertFalse(_resultDelivered(id, hash, uri), "a sufficiently low stipend still loses delivery");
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

    function test_LC02_VerifiedIntakeDeliversColdResultAt150k() public {
        bytes memory code = IntakeMainnetCode.runtime();
        assertEq(keccak256(code), IntakeMainnetCode.RUNTIME_CODEHASH);
        vm.etch(address(intake), code);
        vm.store(address(intake), bytes32(IntakeMainnetCode.SLOT_OWNER), bytes32(uint256(uint160(address(this)))));
        IIntakeAdmin admin = IIntakeAdmin(address(intake));
        admin.setPayTo(PAYEE);
        admin.setWriter(WRITER);
        admin.setPrice(OPEN, address(imd), OPEN_PRICE);
        admin.setCallbackGas(150_000);

        bytes32 id = _add(address(0x1001), "build a page", true, "");
        string memory uri = string(_fill(128));
        assertTrue(_resultDelivered(id, keccak256(GOOD_PROOF), uri));
        assertEq(game.lastSuccessfulRound(), 1);
        (,,,,,,,,, string memory stored) = game.roundInfo(1);
        assertEq(stored, uri);
    }

    // ------------------------------------------------------------------ LC-03

    /// LC-03: a free skip by anyone, two days after a silent order, discards a finished build whose
    /// late success callback is still on its way.
    function test_LC03_EligibleSkipBeforeLateSuccessIsFinal() public {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        vm.warp(block.timestamp + 2 days);
        vm.prank(STRANGER); // holds no IMD and has no card
        game.skip();
        assertEq(game.currentRound(), 2);

        vm.recordLogs();
        vm.prank(WRITER);
        intake.complete(
            id, 0, keccak256(GOOD_PROOF), "ipfs://site", abi.encode(id, keccak256(GOOD_PROOF), "ipfs://site")
        );
        assertTrue(_lastDelivered(), "Intake reports the paid result delivered");
        assertEq(game.lastSuccessfulRound(), 0, "the skip settled the round first");
        (,,,,,,,, bool succeeded,) = game.roundInfo(1);
        assertFalse(succeeded);
        assertEq(imd.balanceOf(PAYEE), OPEN_PRICE);
    }

    // ------------------------------------------------------------------ LC-04

    function test_LC04_PrematureSuccessCannotSettleLiveRequest() public {
        bytes32 first = _add(address(0x1001), "build a page", true, "");
        vm.warp(block.timestamp + 1 days);
        _fund(RETRIER, OPEN_PRICE);
        vm.prank(RETRIER);
        game.retry("");
        bytes32 live = game.roundRequestId(1);
        assertTrue(live != first);

        bytes32 oldHash = keccak256("result of the superseded attempt");
        vm.recordLogs();
        vm.prank(WRITER);
        intake.complete(first, 0, oldHash, "old", abi.encode(live, oldHash, "old"));
        assertFalse(_lastDelivered());
        assertEq(game.lastSuccessfulRound(), 0);
        (,,, bytes32 storedHash,,, bool pending,,, string memory uri) = game.roundInfo(1);
        assertTrue(pending);
        assertEq(storedHash, bytes32(0));
        assertEq(uri, "");

        _result(live, keccak256(GOOD_PROOF), "new");
        (,,, storedHash,,,,,, uri) = game.roundInfo(1);
        assertEq(game.lastSuccessfulRound(), 1);
        assertEq(storedHash, keccak256(GOOD_PROOF));
        assertEq(uri, "new");
    }

    // ------------------------------------------------------------------ LC-05

    function test_LC05_SuccessAndRetryClearFailureData() public {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        vm.warp(block.timestamp + 1 days);
        game.markTimedOut();
        _result(id, keccak256(GOOD_PROOF), "late");
        (,,,,, uint256 failedAt, bool pending, bool failed, bool succeeded,) = game.roundInfo(1);
        assertTrue(succeeded);
        assertFalse(failed);
        assertFalse(pending);
        assertEq(failedAt, 0);
        (uint8 status, bytes32 reason, bool answered) = game.roundFailure(1);
        assertEq(status, 0);
        assertEq(reason, bytes32(0));
        assertTrue(answered);

        // Round 2: explicit failure, then a retry with a clean attempt state.
        bytes32 id2 = _add(address(0x1002), "more blue", true, GOOD_PROOF);
        _failure(id2, 1, bytes32("refused"));
        _fund(RETRIER, CONTINUE_PRICE);
        vm.prank(RETRIER);
        game.retry("");
        (,,,,, failedAt, pending, failed,,) = game.roundInfo(2);
        assertEq(failedAt, 0);
        assertTrue(pending);
        assertFalse(failed);
        (status, reason, answered) = game.roundFailure(2);
        assertEq(status, 0);
        assertEq(reason, bytes32(0));
        assertFalse(answered);
    }

    // ------------------------------------------------------------------ LC-06

    function test_LC06_ProofBeforeFirstSuccessIsUnexpected() public {
        _fund(address(0x1001), OPEN_PRICE);
        vm.expectRevert(Changeme.UnexpectedProof.selector);
        vm.prank(address(0x1001));
        game.add("build a page", true, GOOD_PROOF);
    }

    // ------------------------------------------------------------------ LC-07

    function test_LC07_AddOnFailedRoundReportsFailure() public {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        _failure(id, 2, bytes32("x"));
        _fund(address(0x1002), OPEN_PRICE);
        vm.expectRevert(Changeme.RoundFailed.selector);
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

    function test_LC09_MessageSlotsMatchCardsAndEvents() public {
        _add(address(0x1001), "first", false, "");
        (address author, string memory message) = game.messageAt(1, 1);
        assertEq(author, address(0x1001));
        assertEq(message, "first");
        vm.expectRevert(Changeme.InvalidSlot.selector);
        game.messageAt(1, 0);
        vm.expectRevert(Changeme.InvalidSlot.selector);
        game.messageAt(1, 2);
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

    /// Includes the writer call and its event, in addition to the cold callback.
    function test_Check_ColdResultCallbackGas() public {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        string memory uri = string(_fill(128));
        ICoolCheat(address(vm)).cool(address(game));
        uint256 before = gasleft();
        _result(id, keccak256(GOOD_PROOF), uri);
        uint256 used = before - gasleft();
        assertEq(game.lastSuccessfulRound(), 1);
        console.log("cold onResult(128-byte uri) gas incl. Intake complete:", used);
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
        assertLe(hi, 150_000);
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

    /// @dev Offset of the first occurrence of `needle` in `hay`.
    function _at(bytes memory hay, string memory needle) private pure returns (uint256) {
        bytes memory n = bytes(needle);
        for (uint256 i = 0; i + n.length <= hay.length; ++i) {
            bool same = true;
            for (uint256 j = 0; j < n.length && same; ++j) {
                same = hay[i + j] == n[j];
            }
            if (same) return i;
        }
        revert("needle not found");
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
