// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Changeme} from "../../src/Changeme.sol";
import {IntakeConfig, IIntake} from "../../src/intake/IIntake.sol";
import {MockIntake} from "../mocks/MockIntake.sol";
import {MockIMD} from "../mocks/MockIMD.sol";

contract ChangemeEngineTest is Test {
    bytes32 constant OPEN = IntakeConfig.ACTION_JOB_OPEN;
    bytes32 constant CONTINUE = IntakeConfig.ACTION_JOB_CONTINUE;
    uint256 constant PRICE = 0.5 ether;
    Changeme game;
    IIntake intake;
    MockIMD imd;
    address writer = address(0xA11CE);
    address[5] people = [address(0x101), address(0x102), address(0x103), address(0x104), address(0x105)];

    function setUp() public {
        MockIntake intakeImpl = new MockIntake(address(this), writer);
        vm.etch(IntakeConfig.INTAKE, address(intakeImpl).code);
        intake = IIntake(IntakeConfig.INTAKE);
        MockIntake(address(intake)).setPayTo(address(this));
        MockIntake(address(intake)).setWriter(writer);
        MockIntake(address(intake)).setCallbackGas(200_000);
        MockIntake(address(intake)).setPrice(OPEN, IntakeConfig.IMD, PRICE);
        MockIntake(address(intake)).setPrice(CONTINUE, IntakeConfig.IMD, PRICE);
        MockIMD tokenImpl = new MockIMD();
        vm.etch(IntakeConfig.IMD, address(tokenImpl).code);
        imd = MockIMD(IntakeConfig.IMD);
        game = new Changeme();
        for (uint256 i; i < 5; ++i) {
            imd.mint(people[i], PRICE);
            vm.prank(people[i]);
            imd.approve(address(game), type(uint256).max);
        }
    }

    function _add(uint256 i, bool push, bytes memory proof) internal {
        vm.prank(people[i]);
        game.add(string.concat("wish ", vm.toString(i)), push, proof);
    }

    function test_fiveMessagesOrderThenSuccessAndNextRoundUsesProof() public {
        for (uint256 i; i < 4; ++i) {
            _add(i, false, "");
        }
        assertFalse(_pending(1));
        bytes memory firstResult = bytes('{"nested":{"jobId":"4c4b6b52-15da-498c-8548-54561a2a340f"}}');
        _add(4, false, "");
        (,,,,,, bool pending,,,) = game.roundInfo(1);
        assertTrue(pending);
        bytes32 id1 = game.roundRequestId(1);
        string memory longUri = string.concat(
            "ipfs://",
            vm.toString(uint256(1)),
            "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
        );
        vm.prank(writer);
        intake.complete(id1, 0, keccak256(firstResult), longUri, abi.encode(id1, keccak256(firstResult), longUri));
        (,,,,,,,,, string memory storedUri) = game.roundInfo(1);
        assertEq(bytes(storedUri).length, 128);
        assertEq(game.currentRound(), 2);

        bytes memory secondResult = bytes('{"jobId":"aaaa6b52-15da-498c-8548-54561a2a340f"}');
        for (uint256 i; i < 4; ++i) {
            _add(i, false, "");
        }
        _add(4, true, firstResult);
        bytes32 id2 = game.roundRequestId(2);
        (,,,,,, bool pending2,,,) = game.roundInfo(2);
        assertTrue(pending2);
        vm.prank(writer);
        intake.complete(id2, 0, keccak256(secondResult), "done", abi.encode(id2, keccak256(secondResult), "done"));
        assertEq(game.lastSuccessfulRound(), 2);
        assertEq(game.currentRound(), 3);
    }

    function test_timeoutFailureSkipClockAndLateResultIsSuperseded() public {
        _add(0, true, "");
        bytes32 oldId = game.roundRequestId(1);
        vm.warp(block.timestamp + 1 days);
        game.markTimedOut();
        vm.warp(block.timestamp + 1 days);
        game.skip();
        assertEq(game.currentRound(), 2);
        // A callback for a skipped request is ignored and cannot revive the skipped round.
        vm.prank(writer);
        intake.complete(oldId, 0, keccak256("{}"), "late", abi.encode(oldId, keccak256("{}"), "late"));
        assertEq(game.lastSuccessfulRound(), 0);
    }

    function test_retryExplicitParentDoesNotBecomeStoredDefault() public {
        _add(0, true, "");
        bytes32 id = game.roundRequestId(1);
        vm.prank(writer);
        intake.complete(id, 2, bytes32("no"), "", abi.encode(id, uint8(2), bytes32(0), uint16(0), uint16(0), bytes("")));
        bytes memory explicitId = bytes("4c4b6b52-15da-498c-8548-54561a2a340f");
        vm.prank(people[1]);
        game.retry(explicitId);
        assertEq(game.originalParent(1), bytes(""));
        bytes32 retryId = game.roundRequestId(1);
        vm.prank(writer);
        intake.complete(
            retryId, 2, bytes32("again"), "", abi.encode(retryId, uint8(2), bytes32(0), uint16(0), uint16(0), bytes(""))
        );
        vm.prank(people[2]);
        game.retry("");
        assertTrue(game.roundRequestId(1) != retryId);
    }

    function _pending(uint256 round) private view returns (bool pending) {
        (,,,,,, pending,,,) = game.roundInfo(round);
    }
}
