// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {Changeme} from "../../src/Changeme.sol";
import {ResultProof} from "../../src/proof/ResultProof.sol";
import {OrderBody} from "../../src/body/OrderBody.sol";
import {IntakeConfig, IIntake} from "../../src/intake/IIntake.sol";
import {MockIntake} from "../mocks/MockIntake.sol";
import {MockIMD} from "../mocks/MockIMD.sol";

interface IRecheckCoolCheat {
    function cool(address target) external;
}

/// @notice Independent recheck of the repaired engine (audit/recheck). Each test pins one
///         retest or one new observation recorded in audit/recheck/findings.json.
contract AuditRecheckTest is Test {
    bytes32 constant OPEN = IntakeConfig.ACTION_JOB_OPEN;
    bytes32 constant CONTINUE = IntakeConfig.ACTION_JOB_CONTINUE;
    uint256 constant OPEN_PRICE = 500;
    uint256 constant CONTINUE_PRICE = 700;
    uint256 constant START = 20_000;
    address constant PAYEE = address(0xA11CE);
    address constant WRITER = address(0xB0B);
    address constant STRANGER = address(0x5157);
    string constant JOB_A = "4c4b6b52-15da-498c-8548-54561a2a340f";
    string constant JOB_B = "6c283b0c-103c-43a4-a4f8-bb78284b009e";
    bytes constant GOOD_PROOF = '{"status":"done","jobId":"4c4b6b52-15da-498c-8548-54561a2a340f"}';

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

    // RC-01 (reproduced here by the recheck, repaired in audit/followup): with a usable proof for
    // the last success, one contributor could order the round from an arbitrary foreign job id
    // after one quiet day. Recovery is now bound to the hashed result.json, so the foreign id is
    // refused and the only parent the solo contributor can order from is the proof's jobId,
    // which an empty retry repeats.
    function test_RC01_RecoveryParentIsBoundToTheHashedProof() public {
        _result(_add(address(0x1001), "build a page", true, ""), keccak256(GOOD_PROOF), "ipfs://site");
        assertEq(game.lastSuccessfulRound(), 1);

        address solo = address(0x2001);
        _add(solo, "more blue", false, "");
        vm.warp(game.proofRecoveryAt());

        bytes memory foreign = bytes.concat('{"status":"done","jobId":"', bytes(JOB_B), '"}');
        vm.expectRevert(
            abi.encodeWithSelector(ResultProof.ProofHashMismatch.selector, keccak256(GOOD_PROOF), keccak256(foreign))
        );
        vm.prank(solo);
        game.recoverProof(foreign);
        assertEq(game.roundRequestId(2), bytes32(0));

        uint256 before = imd.balanceOf(solo);
        vm.recordLogs();
        vm.prank(solo);
        game.recoverProof(GOOD_PROOF);
        bytes memory body = _lastRequestBody();
        assertTrue(_contains(body, bytes.concat('"parentJobId":"', bytes(JOB_A), '"')));
        assertFalse(_contains(body, bytes(JOB_B)));
        assertEq(game.originalParent(2), bytes(JOB_A));
        // The solo contributor paid the whole continuation price over two calls.
        assertEq(before - imd.balanceOf(solo) + CONTINUE_PRICE / 5, CONTINUE_PRICE);

        _failure(game.roundRequestId(2), IntakeConfig.STATUS_FAILED, "x");
        _fund(STRANGER, CONTINUE_PRICE);
        vm.recordLogs();
        vm.prank(STRANGER);
        game.retry("");
        assertEq(_lastRequestBody(), body);
    }

    function test_RC_RecoveryGuards() public {
        // Before the first success there is no proof to recover from.
        _add(address(0x1001), "build a page", false, "");
        assertEq(game.proofRecoveryAt(), 0);
        vm.warp(block.timestamp + 10 days);
        vm.expectRevert(Changeme.ProofRecoveryUnavailable.selector);
        vm.prank(address(0x1001));
        game.recoverProof(GOOD_PROOF);

        bytes32 id = _add(address(0x1002), "go", true, "");
        // Pending round.
        vm.expectRevert(Changeme.ProofRecoveryUnavailable.selector);
        vm.prank(address(0x1001));
        game.recoverProof(GOOD_PROOF);
        // Failed round.
        _failure(id, IntakeConfig.STATUS_FAILED, "x");
        vm.expectRevert(Changeme.ProofRecoveryUnavailable.selector);
        vm.prank(address(0x1001));
        game.recoverProof(GOOD_PROOF);
        // After skip the new round has no contributors.
        vm.warp(block.timestamp + 1 days);
        game.skip();
        vm.expectRevert(Changeme.ProofRecoveryUnavailable.selector);
        vm.prank(address(0x1001));
        game.recoverProof(GOOD_PROOF);
    }

    // LC-04 residual: once the live request is completed but undelivered, a completion of a
    // superseded request whose args name the live id is accepted with the writer's hash.
    function test_RC_LC04ResidualAfterUndeliveredLiveCompletion() public {
        bytes32 first = _add(address(0x1001), "build a page", true, "");
        vm.warp(block.timestamp + 1 days);
        _fund(STRANGER, OPEN_PRICE);
        vm.prank(STRANGER);
        game.retry("");
        bytes32 live = game.roundRequestId(1);
        assertTrue(live != first);

        intake.setCallbackGas(20_000);
        vm.prank(WRITER);
        intake.complete(live, 0, keccak256("real"), "ipfs://real", abi.encode(live, keccak256("real"), "ipfs://real"));
        assertEq(game.lastSuccessfulRound(), 0);

        intake.setCallbackGas(200_000);
        bytes32 wrong = keccak256("wrong");
        vm.prank(WRITER);
        intake.complete(first, 0, wrong, "ipfs://wrong", abi.encode(live, wrong, "ipfs://wrong"));
        assertEq(game.lastSuccessfulRound(), 1);
        (,,, bytes32 stored,,,,,,) = game.roundInfo(1);
        assertEq(stored, wrong);
    }

    // LC-04 fix retest: a superseded completion naming an uncompleted live id is refused.
    function test_RC_LC04FixRefusesUncompletedLive() public {
        bytes32 first = _add(address(0x1001), "build a page", true, "");
        vm.warp(block.timestamp + 1 days);
        _fund(STRANGER, OPEN_PRICE);
        vm.prank(STRANGER);
        game.retry("");
        bytes32 live = game.roundRequestId(1);
        vm.prank(WRITER);
        intake.complete(first, 0, keccak256("w"), "u", abi.encode(live, keccak256("w"), "u"));
        assertEq(game.lastSuccessfulRound(), 0);
        _result(live, keccak256(GOOD_PROOF), "ipfs://site");
        assertEq(game.lastSuccessfulRound(), 1);
    }

    // Gas bound retest at the specified 200,000 stipend with a cold contract and a URI above
    // 128 bytes, which must be cut to 128.
    function test_RC_ColdResultDeliversAt200kAndCutsUri() public {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        bytes memory longUri = new bytes(300);
        for (uint256 i = 0; i < 300; ++i) {
            longUri[i] = "z";
        }
        IRecheckCoolCheat(address(vm)).cool(address(game));
        vm.recordLogs();
        vm.prank(WRITER);
        intake.complete(
            id, 0, keccak256(GOOD_PROOF), string(longUri), abi.encode(id, keccak256(GOOD_PROOF), string(longUri))
        );
        assertTrue(_lastDelivered());
        (,,,,,,,,, string memory uri) = game.roundInfo(1);
        assertEq(bytes(uri).length, 128);
    }

    // Skip clears the request; a late success for the skipped request is then ignored.
    function test_RC_LateSuccessAfterSkipIgnored() public {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        vm.warp(block.timestamp + 2 days);
        game.skip();
        _result(id, keccak256(GOOD_PROOF), "ipfs://late");
        assertEq(game.lastSuccessfulRound(), 0);
        assertEq(game.currentRound(), 2);
    }

    // ------------------------------------------------------------------ helpers

    function _fund(address who, uint256 amount) private {
        imd.mint(who, amount);
        vm.prank(who);
        imd.approve(address(game), amount);
    }

    function _add(address who, string memory message, bool push, bytes memory proof) private returns (bytes32) {
        _fund(who, CONTINUE_PRICE);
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

    function _lastDelivered() private returns (bool delivered) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; ++i) {
            if (logs[i].emitter == address(intake) && logs[i].topics[0] == IIntake.Completed.selector) {
                (,,, delivered) = abi.decode(logs[i].data, (uint8, bytes32, string, bool));
            }
        }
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
