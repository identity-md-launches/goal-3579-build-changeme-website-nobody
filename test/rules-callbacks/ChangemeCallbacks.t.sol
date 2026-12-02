// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test, Vm} from "forge-std/Test.sol";
import {Changeme} from "../../src/Changeme.sol";
import {IIntake, IntakeConfig} from "../../src/intake/IIntake.sol";
import {MockIMD} from "../mocks/MockIMD.sol";
import {MockIntake} from "../mocks/MockIntake.sol";

/// @dev Foundry cheatcode that marks an account's storage cold again (not in the vendored forge-std).
interface ICoolCheat {
    function cool(address target) external;
}

/// @notice Callback and build-lock rules: Intake authentication, unknown, duplicate, stale and
///         superseded callbacks, success versus zero-hash failure, failure storage, the one-day
///         timeout, late callbacks, and both callbacks inside the 200,000-gas stipend.
contract ChangemeCallbacksTest is Test {
    uint256 private constant PRICE = 50;
    uint256 private constant FUNDS = 10_000;
    uint256 private constant STIPEND = 200_000;
    /// @dev Every callback must also finish with this much, leaving a 10,000-gas margin under the stipend.
    uint256 private constant TIGHT = 190_000;
    bytes32 private constant OPEN = IntakeConfig.ACTION_JOB_OPEN;
    bytes32 private constant CONTINUE = IntakeConfig.ACTION_JOB_CONTINUE;
    bytes private constant RESULT1 = '{"jobId":"4c4b6b52-15da-498c-8548-54561a2a340f"}';
    bytes private constant RESULT2 = '{"x":[1,{"jobId":"aaaa6b52-15da-498c-8548-54561a2a340f"}]}';
    address private constant INTAKE = IntakeConfig.INTAKE;

    event BuildResult(uint256 indexed round, bytes32 indexed requestId, bytes32 resultHash, string uri);
    event BuildFailed(uint256 indexed round, bytes32 indexed requestId, uint8 status, bytes32 reason, uint64 failedAt);
    event Completed(bytes32 indexed requestId, uint8 status, bytes32 resultHash, string uri, bool delivered);

    Changeme private game;
    MockIMD private imd;
    MockIntake private intake;
    address private recipient = makeAddr("recipient");
    address private writer = makeAddr("writer");
    address[6] private users;

    function setUp() public {
        vm.etch(IntakeConfig.IMD, address(new MockIMD()).code);
        vm.etch(INTAKE, address(new MockIntake(recipient, writer)).code);
        imd = MockIMD(IntakeConfig.IMD);
        intake = MockIntake(INTAKE);
        intake.setPayTo(recipient);
        intake.setWriter(writer);
        intake.setCallbackGas(uint64(STIPEND));
        intake.setPrice(OPEN, address(imd), PRICE);
        intake.setPrice(CONTINUE, address(imd), PRICE);
        game = new Changeme();
        for (uint256 i; i < users.length; ++i) {
            users[i] = vm.addr(i + 1);
            imd.mint(users[i], FUNDS);
            vm.prank(users[i]);
            imd.approve(address(game), type(uint256).max);
        }
    }

    // ---------------------------------------------------------------- authentication and ids

    function test_OnlyIntakeMayCallBack() public {
        bytes32 id = _push(0, "");
        address[4] memory callers = [users[1], writer, address(game), recipient];
        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert(Changeme.NotIntake.selector);
            game.onResult(id, keccak256(RESULT1), "uri");
            vm.prank(callers[i]);
            vm.expectRevert(Changeme.NotIntake.selector);
            game.onFailure(id, 2, "boom", 0, 0, "");
        }
        assertTrue(_pending(1));
        assertEq(game.lastSuccessfulRound(), 0);
        // The genuine Intake path is accepted.
        _complete(id, keccak256(RESULT1), "uri");
        assertEq(game.lastSuccessfulRound(), 1);
    }

    function test_UnknownRequestIdsRevert() public {
        bytes32 id = _push(0, "");
        bytes32[3] memory unknown = [bytes32(0), bytes32(uint256(id) ^ 1), keccak256("never ordered")];
        for (uint256 i; i < unknown.length; ++i) {
            vm.prank(INTAKE);
            vm.expectRevert(Changeme.UnknownRequestId.selector);
            game.onResult(unknown[i], keccak256(RESULT1), "uri");
            vm.prank(INTAKE);
            vm.expectRevert(Changeme.UnknownRequestId.selector);
            game.onFailure(unknown[i], 2, "boom", 0, 0, "");
        }
        assertTrue(_pending(1));
        assertFalse(game.knownRequest(unknown[1]));
        assertTrue(game.knownRequest(id));
        assertEq(game.requestRound(id), 1);
    }

    // ---------------------------------------------------------------- success versus failure

    function test_NonzeroResultSucceedsAndStores() public {
        bytes32 id = _push(0, "");
        bytes32 h = keccak256(RESULT1);
        vm.expectEmit(true, true, false, true, address(game));
        emit BuildResult(1, id, h, "ipfs://bafy/");
        _complete(id, h, "ipfs://bafy/");
        (,,, bytes32 resultHash,,, bool pending, bool failed, bool succeeded, string memory uri) = game.roundInfo(1);
        assertEq(resultHash, h);
        assertEq(uri, "ipfs://bafy/");
        assertFalse(pending);
        assertFalse(failed);
        assertTrue(succeeded);
        assertEq(game.lastSuccessfulRound(), 1);
        assertEq(game.currentRound(), 2);
    }

    function test_ZeroResultHashIsFailure() public {
        bytes32 id = _push(0, "");
        vm.warp(1000);
        vm.expectEmit(true, true, false, true, address(game));
        emit BuildFailed(1, id, IntakeConfig.STATUS_FAILED, bytes32(0), 1000);
        _complete(id, bytes32(0), "ipfs://partial");
        (,,, bytes32 resultHash,, uint256 failedAt, bool pending, bool failed, bool succeeded, string memory uri) =
            game.roundInfo(1);
        assertEq(resultHash, bytes32(0));
        assertEq(uri, "ipfs://partial");
        assertEq(failedAt, 1000);
        assertFalse(pending);
        assertTrue(failed);
        assertFalse(succeeded);
        assertEq(game.lastSuccessfulRound(), 0);
        assertEq(game.currentRound(), 1);
        (uint8 status, bytes32 reason, bool answered) = game.roundFailure(1);
        assertEq(status, IntakeConfig.STATUS_FAILED);
        assertEq(reason, bytes32(0));
        assertTrue(answered);
        // A failed round is retryable and still locks adds.
        vm.prank(users[2]);
        vm.expectRevert(Changeme.RoundFailed.selector);
        game.add("more", false, "");
        vm.prank(users[2]);
        game.retry("");
        assertTrue(_pending(1));
    }

    function test_FailureCallbackStoresStatusReasonAndEmits() public {
        for (uint8 status = 1; status <= 2; ++status) {
            uint256 snap = vm.snapshotState();
            bytes32 id = _push(0, "");
            vm.warp(5000 + status);
            bytes32 reason = bytes32(uint256(0xbeef) + status);
            vm.expectEmit(true, true, false, true, address(game));
            emit BuildFailed(1, id, status, reason, uint64(5000 + status));
            vm.expectEmit(true, false, false, true, INTAKE);
            emit Completed(id, status, bytes32(0), "", true);
            vm.prank(writer);
            intake.complete(
                id, status, bytes32(0), "", abi.encode(id, status, reason, uint16(3), uint16(4), bytes("x"))
            );
            (,,,,, uint256 failedAt, bool pending, bool failed, bool succeeded,) = game.roundInfo(1);
            assertEq(failedAt, 5000 + status);
            assertFalse(pending);
            assertTrue(failed);
            assertFalse(succeeded);
            (uint8 s, bytes32 r, bool answered) = game.roundFailure(1);
            assertEq(s, status);
            assertEq(r, reason);
            assertTrue(answered);
            assertEq(game.currentRound(), 1);
            assertTrue(vm.revertToStateAndDelete(snap));
        }
    }

    // ---------------------------------------------------------------- duplicates and stale callbacks

    function test_DuplicateResultIsIgnored() public {
        bytes32 id = _push(0, "");
        _complete(id, keccak256(RESULT1), "first");
        bytes32 before = _roundState(1);
        vm.recordLogs();
        _direct(id, keccak256("other"), "second");
        _direct(id, bytes32(0), "zero");
        vm.prank(INTAKE);
        game.onFailure(id, 2, "late", 0, 0, "");
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(_roundState(1), before);
        assertEq(game.lastSuccessfulRound(), 1);
        assertEq(game.currentRound(), 2);
    }

    /// @dev Repaired defect: a repeated success for round 1 used to rewrite the cursor and roll
    ///      lastSuccessfulRound back from 2 to 1.
    function test_StaleDuplicateCannotRollBackLastSuccess() public {
        bytes32 id1 = _push(0, "");
        _complete(id1, keccak256(RESULT1), "one");
        bytes32 id2 = _push(1, RESULT1);
        _complete(id2, keccak256(RESULT2), "two");
        assertEq(game.lastSuccessfulRound(), 2);
        _direct(id1, keccak256(RESULT1), "one again");
        assertEq(game.lastSuccessfulRound(), 2);
        assertEq(game.currentRound(), 3);
        // A stale round-1 result also cannot disturb a pending round 3.
        bytes32 id3 = _push(2, RESULT2);
        _direct(id1, keccak256("x"), "stale");
        vm.prank(INTAKE);
        game.onFailure(id2, 2, "stale", 0, 0, "");
        assertTrue(_pending(3));
        assertEq(game.lastSuccessfulRound(), 2);
        assertEq(game.currentRound(), 3);
        (,,, bytes32 h2,,,, bool failed2, bool ok2,) = game.roundInfo(2);
        assertEq(h2, keccak256(RESULT2));
        assertFalse(failed2);
        assertTrue(ok2);
        _complete(id3, keccak256("three"), "three");
        assertEq(game.lastSuccessfulRound(), 3);
    }

    function test_ResultAfterFailureForSameRequestIsIgnored() public {
        bytes32 id = _push(0, "");
        vm.prank(INTAKE);
        game.onFailure(id, 1, "refused", 0, 0, "");
        bytes32 before = _roundState(1);
        _direct(id, keccak256(RESULT1), "late success");
        assertEq(_roundState(1), before);
        assertEq(game.lastSuccessfulRound(), 0);
        (uint8 s, bytes32 r,) = game.roundFailure(1);
        assertEq(s, 1);
        assertEq(r, bytes32("refused"));
    }

    function test_SupersededRequestIgnoredAfterRetry() public {
        bytes32 oldId = _push(0, "");
        _fail(oldId, 2, "first");
        vm.prank(users[3]);
        game.retry("");
        bytes32 newId = game.roundRequestId(1);
        assertTrue(newId != oldId);
        assertEq(game.requestRound(oldId), 1);
        vm.recordLogs();
        _direct(oldId, keccak256(RESULT1), "old");
        vm.prank(INTAKE);
        game.onFailure(oldId, 2, "old", 0, 0, "");
        assertEq(vm.getRecordedLogs().length, 0);
        assertTrue(_pending(1));
        _complete(newId, keccak256(RESULT1), "new");
        (,,,,,,,,, string memory uri) = game.roundInfo(1);
        assertEq(uri, "new");
        assertEq(game.lastSuccessfulRound(), 1);
    }

    // ---------------------------------------------------------------- build lock

    function test_AddLockedWhileBuildRuns() public {
        _push(0, "");
        for (uint256 i = 1; i < users.length; ++i) {
            vm.prank(users[i]);
            vm.expectRevert(Changeme.BuildRunning.selector);
            game.add("wish", false, "");
            vm.prank(users[i]);
            vm.expectRevert(Changeme.BuildRunning.selector);
            game.add("wish", true, "");
        }
        // Still locked after a day without callback until someone marks it failed.
        vm.warp(block.timestamp + 2 days);
        vm.prank(users[1]);
        vm.expectRevert(Changeme.BuildRunning.selector);
        game.add("wish", false, "");
        (uint256 count,,,,,,,,,) = game.roundInfo(1);
        assertEq(count, 1);
    }

    // ---------------------------------------------------------------- one-day timeout

    function test_NoCallbackAtOneDayFails() public {
        vm.warp(10_000);
        bytes32 id = _push(0, "");
        vm.warp(10_000 + 1 days - 1);
        vm.expectRevert(Changeme.TooEarly.selector);
        game.markTimedOut();
        vm.warp(10_000 + 1 days);
        vm.expectEmit(true, true, false, true, address(game));
        emit BuildFailed(1, id, IntakeConfig.STATUS_FAILED, bytes32(0), uint64(10_000 + 1 days));
        vm.prank(users[5]);
        game.markTimedOut();
        (,,,,, uint256 failedAt, bool pending, bool failed,,) = game.roundInfo(1);
        assertEq(failedAt, 10_000 + 1 days);
        assertFalse(pending);
        assertTrue(failed);
        (,, bool answered) = game.roundFailure(1);
        assertFalse(answered);
        vm.expectRevert(Changeme.TooEarly.selector);
        game.markTimedOut();
        // Skip waits a further day from the failure.
        vm.warp(10_000 + 2 days - 1);
        vm.expectRevert(Changeme.TooEarly.selector);
        game.skip();
        vm.warp(10_000 + 2 days);
        game.skip();
        assertEq(game.currentRound(), 2);
    }

    function test_LateResultBeforeRetryOrSkipCounts() public {
        bytes32 id = _push(0, "");
        vm.warp(block.timestamp + 1 days);
        game.markTimedOut();
        vm.warp(block.timestamp + 3 days);
        _complete(id, keccak256(RESULT1), "late");
        (,,,,,, bool pending, bool failed, bool succeeded, string memory uri) = game.roundInfo(1);
        assertFalse(pending);
        assertFalse(failed);
        assertTrue(succeeded);
        assertEq(uri, "late");
        assertEq(game.lastSuccessfulRound(), 1);
        assertEq(game.currentRound(), 2);
        vm.expectRevert(Changeme.NotFailed.selector);
        game.skip();
    }

    function test_LateFailureBeforeRetryCountsButKeepsSkipClock() public {
        vm.warp(10_000);
        bytes32 id = _push(0, "");
        vm.warp(10_000 + 1 days);
        game.markTimedOut();
        vm.warp(10_000 + 1 days + 12 hours);
        _fail(id, 1, "refused");
        (,,,,, uint256 failedAt,, bool failed,,) = game.roundInfo(1);
        assertTrue(failed);
        assertEq(failedAt, 10_000 + 1 days);
        (uint8 s, bytes32 r, bool answered) = game.roundFailure(1);
        assertEq(s, 1);
        assertEq(r, bytes32("refused"));
        assertTrue(answered);
        vm.warp(10_000 + 2 days);
        game.skip();
        assertEq(game.currentRound(), 2);
    }

    function test_LateCallbackAfterRetryIsIgnored() public {
        bytes32 id = _push(0, "");
        vm.warp(block.timestamp + 1 days);
        game.markTimedOut();
        vm.prank(users[4]);
        game.retry("");
        bytes32 retryId = game.roundRequestId(1);
        vm.recordLogs();
        _complete(id, keccak256(RESULT1), "late");
        _directFailure(id);
        assertEq(_eventsFrom(address(game)), 0);
        assertTrue(_pending(1));
        assertEq(game.lastSuccessfulRound(), 0);
        _complete(retryId, keccak256(RESULT2), "retry");
        assertEq(game.lastSuccessfulRound(), 1);
    }

    function test_LateCallbackAfterSkipIsIgnored() public {
        bytes32 id = _push(0, "");
        vm.warp(block.timestamp + 1 days);
        game.markTimedOut();
        vm.warp(block.timestamp + 1 days);
        game.skip();
        vm.recordLogs();
        _complete(id, keccak256(RESULT1), "late");
        _directFailure(id);
        assertEq(_eventsFrom(address(game)), 0);
        assertEq(game.lastSuccessfulRound(), 0);
        assertEq(game.currentRound(), 2);
        (,,,,,, bool pending, bool failed, bool succeeded,) = game.roundInfo(1);
        assertFalse(pending);
        assertFalse(failed);
        assertFalse(succeeded);
        // Round 2 is open for adds.
        vm.prank(users[0]);
        game.add("again", false, "");
    }

    // ---------------------------------------------------------------- gas bound

    function test_GasResultUriLengthsThroughStipendCold() public {
        uint256[7] memory lengths = [uint256(0), 1, 127, 128, 129, 4096, 200_000];
        for (uint256 i; i < lengths.length; ++i) {
            uint256 snap = vm.snapshotState();
            bytes32 id = _push(0, "");
            string memory uri = _uri(lengths[i]);
            uint256 used = _directMeasured(id, keccak256(RESULT1), uri);
            if (lengths[i] <= 129) assertLt(used, TIGHT, vm.toString(lengths[i]));
            (,,,,,,,,, string memory stored) = game.roundInfo(1);
            assertEq(bytes(stored).length, lengths[i] > 128 ? 128 : lengths[i]);
            assertEq(stored, string(_prefix(bytes(uri), bytes(stored).length)));
            assertEq(game.lastSuccessfulRound(), 1);
            if (lengths[i] <= 129) {
                emit log_named_uint(string.concat("onResult gas, uri bytes ", vm.toString(lengths[i])), used);
            }
            assertTrue(vm.revertToStateAndDelete(snap));
        }
    }

    function test_GasZeroHashResultAndFailureThroughStipendCold() public {
        uint256[4] memory lengths = [uint256(0), 128, 129, 100_000];
        for (uint256 i; i < lengths.length; ++i) {
            uint256 snap = vm.snapshotState();
            bytes32 id = _push(0, "");
            uint256 used = _directMeasured(id, bytes32(0), _uri(lengths[i]));
            if (lengths[i] <= 129) assertLt(used, TIGHT);
            (,,,,,,, bool failed,, string memory stored) = game.roundInfo(1);
            assertTrue(failed);
            assertEq(bytes(stored).length, lengths[i] > 128 ? 128 : lengths[i]);
            assertTrue(vm.revertToStateAndDelete(snap));

            snap = vm.snapshotState();
            id = _push(0, "");
            bytes memory err = bytes(_uri(lengths[i]));
            used = _measure(
                abi.encodeCall(game.onFailure, (id, 2, bytes32("reason"), type(uint16).max, type(uint16).max, err))
            );
            if (lengths[i] <= 129) assertLt(used, TIGHT);
            if (lengths[i] <= 129) {
                emit log_named_uint(string.concat("onFailure gas, err bytes ", vm.toString(lengths[i])), used);
            }
            (uint8 s, bytes32 r,) = game.roundFailure(1);
            assertEq(s, 2);
            assertEq(r, bytes32("reason"));
            assertTrue(vm.revertToStateAndDelete(snap));
        }
    }

    /// @dev The Intake path: the stipend is exactly 200,000 and `delivered` must be true.
    function test_GasThroughIntakeCompleteDelivers() public {
        bytes32 id = _push(0, "");
        string memory uri = _uri(100_000);
        ICoolCheat(address(vm)).cool(address(game));
        vm.expectEmit(true, false, false, true, INTAKE);
        emit Completed(id, 0, keccak256(RESULT1), uri, true);
        vm.prank(writer);
        intake.complete(id, 0, keccak256(RESULT1), uri, abi.encode(id, keccak256(RESULT1), uri));
        (,,,,,,,,, string memory stored) = game.roundInfo(1);
        assertEq(bytes(stored).length, 128);
        assertEq(game.lastSuccessfulRound(), 1);

        // A later round after a failure: zero-hash success then a failure hook, both delivered.
        bytes32 id2 = _push(1, RESULT1);
        ICoolCheat(address(vm)).cool(address(game));
        vm.expectEmit(true, false, false, true, INTAKE);
        emit Completed(id2, 0, bytes32(0), uri, true);
        vm.prank(writer);
        intake.complete(id2, 0, bytes32(0), uri, abi.encode(id2, bytes32(0), uri));
        (,,,,,,, bool failed,,) = game.roundInfo(2);
        assertTrue(failed);
        vm.prank(users[5]);
        game.retry("");
        (,,,,,,,,, stored) = game.roundInfo(2);
        assertEq(stored, "");
        bytes32 id3 = game.roundRequestId(2);
        ICoolCheat(address(vm)).cool(address(game));
        vm.expectEmit(true, false, false, true, INTAKE);
        emit Completed(id3, 2, bytes32(0), "", true);
        vm.prank(writer);
        intake.complete(
            id3, 2, bytes32(0), "", abi.encode(id3, uint8(2), bytes32("r"), uint16(1), uint16(1), bytes(uri))
        );
        (uint8 s, bytes32 r,) = game.roundFailure(2);
        assertEq(s, 2);
        assertEq(r, bytes32("r"));
    }

    function test_CallbacksNeitherParseProofsNorResolveEns() public {
        bytes32 id = _push(0, "");
        vm.expectCall(game.ENS_REGISTRY(), bytes(""), 0);
        vm.expectCall(address(imd), bytes(""), 0);
        vm.expectCall(address(game), abi.encodeCall(game.resolveVersionCid, ()), 0);
        _complete(id, keccak256(RESULT1), "ok");
        assertEq(game.lastSuccessfulRound(), 1);
    }

    function test_FailureCallbackNeitherParsesProofsNorResolvesEns() public {
        bytes32 id = _push(0, "");
        _complete(id, keccak256(RESULT1), "ok");
        bytes32 id2 = _push(1, RESULT1);
        vm.expectCall(game.ENS_REGISTRY(), bytes(""), 0);
        vm.expectCall(address(imd), bytes(""), 0);
        vm.expectCall(address(game), abi.encodeCall(game.resolveVersionCid, ()), 0);
        vm.prank(INTAKE);
        game.onFailure(id2, 2, "r", 0, 0, RESULT1);
        (,,,,,,, bool failed,,) = game.roundInfo(2);
        assertTrue(failed);
    }

    function testFuzz_ResultUriClippedWithinStipend(uint16 len, bytes32 h) public {
        bytes32 id = _push(0, "");
        string memory uri = _uri(uint256(len) % 3000);
        uint256 used = _directMeasured(id, h, uri);
        if (bytes(uri).length <= 129) assertLt(used, TIGHT);
        (,,,,,,, bool failed, bool ok, string memory stored) = game.roundInfo(1);
        assertEq(failed, h == bytes32(0));
        assertEq(ok, h != bytes32(0));
        assertEq(bytes(stored).length, bytes(uri).length > 128 ? 128 : bytes(uri).length);
    }

    // ---------------------------------------------------------------- helpers

    /// @dev users[i] adds with push, ordering the current round; returns the request id.
    function _push(uint256 i, bytes memory proof) private returns (bytes32) {
        vm.prank(users[i]);
        game.add(string.concat("wish ", vm.toString(i)), true, proof);
        return game.roundRequestId(game.currentRound());
    }

    function _complete(bytes32 id, bytes32 h, string memory uri) private {
        vm.prank(writer);
        intake.complete(id, 0, h, uri, abi.encode(id, h, uri));
    }

    function _fail(bytes32 id, uint8 status, bytes32 reason) private {
        vm.prank(writer);
        intake.complete(id, status, bytes32(0), "", abi.encode(id, status, reason, uint16(0), uint16(0), bytes("")));
    }

    function _direct(bytes32 id, bytes32 h, string memory uri) private {
        vm.prank(INTAKE);
        game.onResult{gas: STIPEND}(id, h, uri);
    }

    function _directFailure(bytes32 id) private {
        vm.prank(INTAKE);
        game.onFailure{gas: STIPEND}(id, 2, "late", 0, 0, "");
    }

    function _directMeasured(bytes32 id, bytes32 h, string memory uri) private returns (uint256 used) {
        // Model the completed flag set by Intake before dispatch. The separate end-to-end gas
        // tests exercise the real getter and callback under the same stipend.
        vm.mockCall(
            INTAKE,
            abi.encodeCall(intake.requests, (id)),
            abi.encode(address(game), address(game), game.onResult.selector, true)
        );
        used = _measure(abi.encodeCall(game.onResult, (id, h, uri)));
        vm.clearMockedCalls();
    }

    /// @dev Calls the game as Intake with only TIGHT (190,000) gas, from pre-encoded calldata, with the
    ///      game's storage cold, and requires the call to succeed: that alone proves completion below the
    ///      200,000 stipend for every input size. Also returns the measured consumption, which forge
    ///      reports accurately for small calldata only (very large calldata under-reports), so it is
    ///      asserted and logged only for inputs up to 129 bytes.
    function _measure(bytes memory data) private returns (uint256 used) {
        address target = address(game);
        uint256 stipend = TIGHT;
        ICoolCheat(address(vm)).cool(target);
        vm.prank(INTAKE);
        bool ok;
        uint256 before;
        uint256 afterCall;
        assembly ("memory-safe") {
            before := gas()
            ok := call(stipend, target, 0, add(data, 0x20), mload(data), 0, 0)
            afterCall := gas()
        }
        assertTrue(ok, "callback failed inside the stipend");
        // Subtract the cold-account access and call overhead paid by the caller, not the callee.
        used = before - afterCall;
        used = used > 2_700 ? used - 2_700 : 0;
    }

    function _pending(uint256 round) private view returns (bool pending) {
        (,,,,,, pending,,,) = game.roundInfo(round);
    }

    function _roundState(uint256 round) private view returns (bytes32) {
        return
            keccak256(
                abi.encode(_infoHash(round), _failureHash(round), game.currentRound(), game.lastSuccessfulRound())
            );
    }

    function _infoHash(uint256 round) private view returns (bytes32) {
        (bool ok, bytes memory ret) = address(game).staticcall(abi.encodeCall(game.roundInfo, (round)));
        assertTrue(ok);
        return keccak256(ret);
    }

    function _failureHash(uint256 round) private view returns (bytes32) {
        (bool ok, bytes memory ret) = address(game).staticcall(abi.encodeCall(game.roundFailure, (round)));
        assertTrue(ok);
        return keccak256(ret);
    }

    function _eventsFrom(address emitter) private returns (uint256 n) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == emitter) ++n;
        }
    }

    function _uri(uint256 len) private pure returns (string memory) {
        bytes memory b = new bytes(len);
        for (uint256 i; i < len; ++i) {
            b[i] = bytes1(uint8(0x61 + (i % 26)));
        }
        return string(b);
    }

    function _prefix(bytes memory b, uint256 n) private pure returns (bytes memory out) {
        out = new bytes(n);
        for (uint256 i; i < n; ++i) {
            out[i] = b[i];
        }
    }
}
