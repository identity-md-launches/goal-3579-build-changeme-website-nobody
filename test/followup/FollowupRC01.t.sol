// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {Changeme} from "../../src/Changeme.sol";
import {IntakeConfig, IIntake} from "../../src/intake/IIntake.sol";
import {MockIntake} from "../mocks/MockIntake.sol";
import {MockIMD} from "../mocks/MockIMD.sol";

/// @notice Regression tests for the audit/followup repair of RC-01: `recoverProof(proof, at)`
///         orders only from a 36-byte member value of the raw result.json that hashes to the
///         last success's resultHash, and only from a `"jobId"` member when the proof has one.
contract FollowupRC01Test is Test {
    bytes32 constant OPEN = IntakeConfig.ACTION_JOB_OPEN;
    bytes32 constant CONTINUE = IntakeConfig.ACTION_JOB_CONTINUE;
    uint256 constant OPEN_PRICE = 500;
    uint256 constant CONTINUE_PRICE = 700;
    uint256 constant START = 20_000;
    address constant PAYEE = address(0xA11CE);
    address constant WRITER = address(0xB0B);
    address constant SOLO = address(0x2001);
    string constant JOB_A = "4c4b6b52-15da-498c-8548-54561a2a340f";
    string constant JOB_B = "6c283b0c-103c-43a4-a4f8-bb78284b009e";
    string constant JOB_C = "8128468f-61fd-4fab-9d13-4ab2f2c6e7e8";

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

    /// A usable proof also names another UUID (a parent or project id). Recovery cannot pick it,
    /// cannot pick a foreign id, and orders exactly the parent the normal path would use.
    function test_FU_RC01_UsableProofOnlyYieldsItsJobId() public {
        bytes memory proof = bytes.concat(
            '{"jobId":"', bytes(JOB_A), '","parentJobId":"', bytes(JOB_B), '","projectId":"', bytes(JOB_C), '"}'
        );
        _openRecovery(proof);

        _expectRefused(proof, _at(proof, JOB_B));
        _expectRefused(proof, _at(proof, JOB_C));
        bytes memory foreign = bytes.concat('{"jobId":"', bytes(JOB_B), '"}');
        _expectRefused(foreign, 10);
        assertEq(game.roundRequestId(2), bytes32(0));

        vm.recordLogs();
        vm.prank(SOLO);
        game.recoverProof(proof, _at(proof, JOB_A));
        bytes memory body = _lastRequestBody();
        assertTrue(_contains(body, bytes.concat('"ipfs":true,"parentJobId":"', bytes(JOB_A), '"')));
        assertEq(game.originalParent(2), bytes(JOB_A));
    }

    /// The normal ordering path and recovery agree on the parent for the same valid proof.
    function test_FU_RC01_RecoveryMatchesNormalOrderBody() public {
        bytes memory proof = bytes.concat('{"status":"done","jobId":"', bytes(JOB_A), '"}');
        _openRecovery(proof);
        uint256 snap = vm.snapshotState();

        vm.recordLogs();
        vm.prank(SOLO);
        game.recoverProof(proof, _at(proof, JOB_A));
        bytes memory recovered = _lastRequestBody();

        vm.revertToState(snap);
        _fund(address(0x3001), CONTINUE_PRICE);
        vm.recordLogs();
        vm.prank(address(0x3001));
        game.add("more blue", true, proof);
        bytes memory normal = _lastRequestBody();
        // The normal order carries one more message; both continue from the same jobId.
        assertTrue(_contains(recovered, bytes.concat('"parentJobId":"', bytes(JOB_A), '"')));
        assertTrue(_contains(normal, bytes.concat('"parentJobId":"', bytes(JOB_A), '"')));
    }

    /// A proof with conflicting jobId members (rejected by the strict parser) can only recover from
    /// one of its own jobId values, never from another member or a foreign id.
    function test_FU_RC01_ConflictingProofRecoversOnlyFromItsJobIds() public {
        bytes memory proof =
            bytes.concat('{"jobId":"', bytes(JOB_A), '","x":"', bytes(JOB_C), '","p":{"jobId":"', bytes(JOB_B), '"}}');
        _openRecovery(proof);
        _expectRefused(proof, _at(proof, JOB_C));
        uint256 snap = vm.snapshotState();
        vm.prank(SOLO);
        game.recoverProof(proof, _at(proof, JOB_B));
        assertEq(game.originalParent(2), bytes(JOB_B));
        vm.revertToState(snap);
        vm.prank(SOLO);
        game.recoverProof(proof, _at(proof, JOB_A));
        assertEq(game.originalParent(2), bytes(JOB_A));
    }

    /// Without any compact `"jobId":"` member, a framed member value of the hashed proof is accepted.
    function test_FU_RC01_MissingJobIdKeyUsesAHashedMemberValue() public {
        bytes memory proof = bytes.concat('{"status":"done","job_id":"', bytes(JOB_A), '"}');
        _openRecovery(proof);
        vm.prank(SOLO);
        game.recoverProof(proof, _at(proof, JOB_A));
        assertEq(game.originalParent(2), bytes(JOB_A));
    }

    /// Offsets that do not frame a 36-byte member value are refused without a panic.
    function test_FU_RC01_FramingAndBounds() public {
        bytes memory proof = bytes.concat('{"list":["', bytes(JOB_B), '"],"a":"', bytes(JOB_A), '"}');
        _openRecovery(proof);
        uint256 good = _at(proof, JOB_A);
        _expectRefused(proof, _at(proof, JOB_B)); // array element, not a member value
        _expectRefused(proof, good - 1);
        _expectRefused(proof, good + 1);
        _expectRefused(proof, 0);
        _expectRefused(proof, 8);
        _expectRefused(proof, proof.length - 36);
        _expectRefused(proof, proof.length);
        _expectRefused(proof, type(uint256).max);
        _expectRefused(proof, type(uint256).max - 36);
        // One byte off the hashed document.
        bytes memory edited = bytes.concat(proof, " ");
        _expectRefused(edited, good);
        vm.prank(SOLO);
        game.recoverProof(proof, good);
        assertEq(game.originalParent(2), bytes(JOB_A));
    }

    /// The value must still be a UUID: the body encoder rejects other 36-byte strings.
    function test_FU_RC01_NonUuidValueIsRejectedByTheEncoder() public {
        bytes memory proof = '{"jobId":"zzzzzzzz-zzzz-zzzz-zzzz-zzzzzzzzzzzz"}';
        _openRecovery(proof);
        vm.expectRevert();
        vm.prank(SOLO);
        game.recoverProof(proof, 10);
        assertEq(game.roundRequestId(2), bytes32(0));
    }

    /// The gates are unchanged: a non-contributor and an early caller are refused before any proof check.
    function test_FU_RC01_GatesStillApply() public {
        bytes memory proof = bytes.concat('{"jobId":"', bytes(JOB_A), '"}');
        _result(_add(address(0x1001), "build a page", true, ""), keccak256(proof), "ipfs://site");
        _add(SOLO, "more blue", false, "");
        vm.expectRevert(Changeme.TooEarly.selector);
        vm.prank(SOLO);
        game.recoverProof(proof, 10);
        vm.warp(game.proofRecoveryAt());
        vm.expectRevert(Changeme.ProofRecoveryUnavailable.selector);
        vm.prank(address(0x9999));
        game.recoverProof(proof, 10);
    }

    /// An oversized (over 16 KiB) result whose jobId is past a large log is recoverable, and the
    /// scan for `"jobId":"` stays linear in the proof size.
    function test_FU_RC01_OversizedProofScanIsBounded() public {
        bytes memory log = new bytes(40_000);
        for (uint256 i = 0; i < log.length; ++i) {
            log[i] = "x";
        }
        bytes memory proof = bytes.concat('{"log":"', log, '","id":"', bytes(JOB_B), '","jobId":"', bytes(JOB_A), '"}');
        _openRecovery(proof);
        // The non-jobId value forces a full scan before it is refused.
        vm.prank(SOLO);
        (bool ok, bytes memory err) =
            address(game).call(abi.encodeCall(Changeme.recoverProof, (proof, _at(proof, JOB_B))));
        assertFalse(ok);
        assertEq(bytes4(err), Changeme.InvalidProof.selector);
        uint256 used = vm.lastCallGas().gasTotalUsed;
        emit log_named_uint("refused 40 KB recovery gas", used);
        // Linear in the proof size: about 100 gas per byte for the copy, hash and scan.
        assertLt(used, proof.length * 120);
        vm.prank(SOLO);
        game.recoverProof(proof, _at(proof, JOB_A));
        assertEq(game.originalParent(2), bytes(JOB_A));
    }

    // ------------------------------------------------------------------ helpers

    function _openRecovery(bytes memory proof) private {
        _result(_add(address(0x1001), "build a page", true, ""), keccak256(proof), "ipfs://site");
        assertEq(game.lastSuccessfulRound(), 1);
        _add(SOLO, "more blue", false, "");
        vm.warp(game.proofRecoveryAt());
        _fund(SOLO, CONTINUE_PRICE);
    }

    function _expectRefused(bytes memory proof, uint256 at) private {
        vm.expectRevert(Changeme.InvalidProof.selector);
        vm.prank(SOLO);
        game.recoverProof(proof, at);
    }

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

    function _lastRequestBody() private returns (bytes memory body) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; ++i) {
            if (logs[i].emitter == address(intake) && logs[i].topics[0] == IIntake.Requested.selector) {
                (body,,,,) = abi.decode(logs[i].data, (bytes, address, bytes4, address, uint256));
            }
        }
        assertTrue(body.length != 0, "Requested emitted");
    }

    function _at(bytes memory hay, string memory needle) private pure returns (uint256) {
        bytes memory n = bytes(needle);
        for (uint256 i = 0; i + n.length <= hay.length; ++i) {
            if (hay[i] == n[0] && keccak256(_slice(hay, i, n.length)) == keccak256(n)) return i;
        }
        revert("needle not found");
    }

    function _contains(bytes memory hay, bytes memory needle) private pure returns (bool) {
        for (uint256 i = 0; i + needle.length <= hay.length; ++i) {
            if (hay[i] == needle[0] && keccak256(_slice(hay, i, needle.length)) == keccak256(needle)) return true;
        }
        return false;
    }

    function _slice(bytes memory b, uint256 start, uint256 len) private pure returns (bytes memory out) {
        out = new bytes(len);
        for (uint256 i = 0; i < len; ++i) {
            out[i] = b[start + i];
        }
    }
}
