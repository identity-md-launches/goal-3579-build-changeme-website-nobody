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

    // LC-01 retained reproductions (audit/e4/proof-repair): a hashed proof with conflicting or
    // missing jobId has no semantic parent, so neither a normal order nor recovery can order.
    function test_LC01_ConflictingNestedJobIdStaysLocked() public {
        _lockedAfterBadProof(PARENT_PROOF, abi.encodeWithSelector(ResultProof.JobIdConflict.selector, uint256(66)));
    }

    function test_LC01_MissingJobIdStaysLocked() public {
        _lockedAfterBadProof(JOB_ID_SNAKE_PROOF, abi.encodeWithSelector(ResultProof.JobIdMissing.selector));
    }

    function test_LC01_OverCapResultStaysLocked() public {
        bytes memory big =
            bytes.concat('{"jobId":"', bytes(JOB_A), '","log":"', _fill(ResultProof.MAX_PROOF_BYTES), '"}');
        _lockedAfterBadProof(big, abi.encodeWithSelector(ResultProof.ProofTooLarge.selector, big.length));
    }

    // LC-01 repair: a 16 KiB+ authentic result now orders normally.
    function test_LC01_OversizedResultOrders() public {
        bytes memory big = bytes.concat('{"jobId":"', bytes(JOB_A), '","log":"', _fill(16_400), '"}');
        _result(_add(address(0x1001), "build a page", true, ""), keccak256(big), "ipfs://site");
        _add(address(0x1002), "more blue", true, big);
        assertEq(game.originalParent(2), bytes(JOB_A));
        assertTrue(game.roundRequestId(2) != 0);
    }

    // RC-01 repair (audit/followup): recovery is bound to the hashed result.json, so a result whose
    // bytes nobody can supply can no longer be recovered with a chosen job id.
    function test_LC01_UnavailableResultNeedsTheHashedBytes() public {
        _result(_add(address(0x1001), "build a page", true, ""), keccak256(GOOD_PROOF), "ipfs://site");
        _add(address(0x1001), "more blue", false, "");
        vm.warp(game.proofRecoveryAt());
        vm.expectRevert(ResultProof.ProofEmpty.selector);
        vm.prank(address(0x1001));
        game.recoverProof("");
        bytes memory forged = bytes.concat('{"status":"done","jobId":"', bytes(JOB_A), '" }');
        vm.expectRevert(
            abi.encodeWithSelector(ResultProof.ProofHashMismatch.selector, keccak256(GOOD_PROOF), keccak256(forged))
        );
        vm.prank(address(0x1001));
        game.recoverProof(forged);
        assertEq(game.roundRequestId(2), bytes32(0));
        vm.prank(address(0x1001));
        game.recoverProof(GOOD_PROOF);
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
        game.recoverProof(GOOD_PROOF);
    }

    function _lockedAfterBadProof(bytes memory resultJson, bytes memory expectedError) private {
        bytes32 id = _add(address(0x1001), "build a page", true, "");
        _result(id, keccak256(resultJson), "ipfs://site");
        for (uint256 i = 0; i < 4; ++i) {
            _add(address(uint160(0x2000 + i)), "more blue", false, "");
        }
        address fifth = address(0x2004);
        _fund(fifth, CONTINUE_PRICE);
        vm.expectRevert(expectedError);
        vm.prank(fifth);
        game.add("more blue", true, resultJson);
        vm.warp(game.proofRecoveryAt());
        vm.expectRevert(expectedError);
        vm.prank(address(0x2000));
        game.recoverProof(resultJson);
        vm.warp(block.timestamp + 365 days);
        vm.expectRevert(Changeme.NotFailed.selector);
        game.retry(bytes(JOB_A));
        vm.expectRevert(Changeme.NotFailed.selector);
        game.skip();
        assertEq(game.roundRequestId(2), bytes32(0));
        assertEq(imd.balanceOf(address(game)), 4 * (CONTINUE_PRICE / 5));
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
        console.log("add+order with MAX_PROOF_BYTES proof, gas:", used);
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
