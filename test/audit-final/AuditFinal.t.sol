// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Changeme} from "../../src/Changeme.sol";
import {ResultProof} from "../../src/proof/ResultProof.sol";
import {IntakeConfig} from "../../src/intake/IIntake.sol";
import {MockIMD} from "../mocks/MockIMD.sol";
import {MockIntake} from "../mocks/MockIntake.sol";

/// Independent reproductions: a passing test can establish an OPEN defect.
contract AuditFinalTest is Test {
    string constant JOB = "4c4b6b52-15da-498c-8548-54561a2a340f";
    string constant OTHER = "6c283b0c-103c-43a4-a4f8-bb78284b009e";
    Changeme game;
    MockIMD token;
    MockIntake intake;

    function setUp() public {
        vm.warp(20_000);
        vm.etch(IntakeConfig.IMD, address(new MockIMD()).code);
        vm.etch(IntakeConfig.INTAKE, address(new MockIntake(address(this), address(this))).code);
        token = MockIMD(IntakeConfig.IMD);
        intake = MockIntake(IntakeConfig.INTAKE);
        intake.setPayTo(address(this));
        intake.setWriter(address(this));
        intake.setCallbackGas(200_000);
        intake.setPrice(IntakeConfig.ACTION_JOB_OPEN, address(token), 500);
        intake.setPrice(IntakeConfig.ACTION_JOB_CONTINUE, address(token), 500);
        game = new Changeme();
        token.mint(address(this), 10_000);
        token.approve(address(game), 10_000);
    }

    // RC-01 remains open: the strict parser accepts whitespace, while recovery's compact
    // byte scan misses the genuine jobId and permits an unrelated parentJobId instead.
    function testFuzz_RC01_WhitespaceLetsRecoveryChooseDifferentParent(uint8 choice) public {
        bytes memory ws =
            choice % 4 == 0 ? bytes(" ") : choice % 4 == 1 ? bytes("\t") : choice % 4 == 2 ? bytes("\n") : bytes("\r");
        bytes memory proof = bytes.concat('{"jobId":', ws, '"', bytes(JOB), '","parentJobId":"', bytes(OTHER), '"}');
        assertEq(ResultProof.verifyAndExtract(proof, keccak256(proof)), bytes(JOB));
        _recovery(proof);
        game.recoverProof(proof, _offset(proof, OTHER));
        assertEq(game.originalParent(2), bytes(OTHER));
        assertTrue(game.roundRequestId(2) != bytes32(0));
        // The incorrectly selected parent persists across an empty retry.
        bytes32 request = game.roundRequestId(2);
        uint8 status = IntakeConfig.STATUS_FAILED;
        intake.complete(
            request, status, bytes32(0), "", abi.encode(request, status, bytes32(0), uint16(0), uint16(0), bytes(""))
        );
        game.retry("");
        assertEq(game.originalParent(2), bytes(OTHER));
    }

    function test_RC01_CompactProofRejectsOtherParentAndAcceptsJobId() public {
        bytes memory proof = bytes.concat('{"jobId":"', bytes(JOB), '","parentJobId":"', bytes(OTHER), '"}');
        _recovery(proof);
        vm.expectRevert(Changeme.InvalidProof.selector);
        game.recoverProof(proof, _offset(proof, OTHER));
        game.recoverProof(proof, _offset(proof, JOB));
        assertEq(game.originalParent(2), bytes(JOB));
    }

    // LC-01 regression: an available valid oversized result with a spaced jobId has no
    // normal-order or recovery path. Waiting does not make an unordered round skippable.
    function test_LC01_OversizedWhitespaceProofRemainsLocked() public {
        bytes memory padding = new bytes(16_384);
        for (uint256 i; i < padding.length; ++i) {
            padding[i] = " ";
        }
        bytes memory proof = bytes.concat('{"jobId": "', bytes(JOB), '"}', padding);
        _recovery(proof);
        address next = makeAddr("next contributor");
        token.mint(next, 500);
        vm.prank(next);
        token.approve(address(game), 500);
        vm.expectRevert(abi.encodeWithSelector(ResultProof.ProofTooLarge.selector, proof.length));
        vm.prank(next);
        game.add("blue", true, proof);
        vm.expectRevert(Changeme.InvalidProof.selector);
        game.recoverProof(proof, _offset(proof, JOB));
        vm.warp(block.timestamp + 365 days);
        vm.expectRevert(Changeme.TooEarly.selector);
        game.markTimedOut();
        vm.expectRevert(Changeme.NotFailed.selector);
        game.retry(bytes(JOB));
        vm.expectRevert(Changeme.NotFailed.selector);
        game.skip();
        assertEq(game.roundRequestId(2), bytes32(0));
        assertEq(token.balanceOf(address(game)), 100);
    }

    function test_LC01_UnavailableRawBytesCannotBeReplacedByKnownJobId() public {
        bytes memory proof = bytes.concat('{"jobId":"', bytes(JOB), '","other":"unavailable bytes"}');
        _recovery(proof);
        bytes memory reconstructed = bytes.concat('{"jobId":"', bytes(JOB), '"}');
        vm.expectRevert(Changeme.InvalidProof.selector);
        game.recoverProof(reconstructed, 10);
        vm.warp(block.timestamp + 365 days);
        vm.expectRevert(Changeme.NotFailed.selector);
        game.retry(bytes(JOB));
        vm.expectRevert(Changeme.NotFailed.selector);
        game.skip();
        assertEq(game.currentRound(), 2);
        assertEq(token.balanceOf(address(game)), 100);
    }

    function _recovery(bytes memory proof) private {
        game.add("build", true, "");
        bytes32 id = game.roundRequestId(1);
        bytes32 hash = keccak256(proof);
        intake.complete(id, 0, hash, "ipfs://result", abi.encode(id, hash, "ipfs://result"));
        assertEq(game.lastSuccessfulRound(), 1);
        game.add("blue", false, "");
        vm.warp(game.proofRecoveryAt());
    }

    function _offset(bytes memory proof, string memory value) private pure returns (uint256) {
        bytes memory needle = bytes(value);
        for (uint256 i; i + needle.length <= proof.length; ++i) {
            bool same = true;
            for (uint256 j; j < needle.length; ++j) {
                if (proof[i + j] != needle[j]) {
                    same = false;
                    break;
                }
            }
            if (same) return i;
        }
        revert("fixture value absent");
    }
}
