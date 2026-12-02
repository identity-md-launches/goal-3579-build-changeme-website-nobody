// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Changeme} from "../../src/Changeme.sol";
import {IntakeConfig} from "../../src/intake/IIntake.sol";
import {MockIMD} from "../mocks/MockIMD.sol";
import {MockIntake} from "../mocks/MockIntake.sol";

contract ChangemeMoneyTest is Test {
    bytes private constant PROOF = '{"nested":[{"job\\u0049d":"12345678-1234-1234-1234-123456789abc"}]}';
    bytes private constant PARENT = "12345678-1234-1234-1234-123456789abc";
    bytes private constant OVERRIDE_PARENT = "87654321-4321-4321-4321-cba987654321";

    address private alice = makeAddr("alice");
    address private bob = makeAddr("bob");
    address private payee = makeAddr("payee");
    Changeme private game;
    MockIMD private imd;
    MockIntake private intake;

    function setUp() public {
        vm.etch(IntakeConfig.IMD, address(new MockIMD()).code);
        vm.etch(IntakeConfig.INTAKE, address(new MockIntake(payee, address(this))).code);
        imd = MockIMD(IntakeConfig.IMD);
        intake = MockIntake(IntakeConfig.INTAKE);
        intake.setPayTo(payee);
        intake.setWriter(address(this));
        intake.setCallbackGas(200_000);
        intake.setPrice(IntakeConfig.ACTION_JOB_OPEN, address(imd), 50);
        imd.mint(alice, 1_000);
        imd.mint(bob, 1_000);
        game = new Changeme();
    }

    function test_RecoveryRequotesAndRollsBackOnIntakeCollectionFailure() public {
        _firstSuccess();
        intake.setPrice(IntakeConfig.ACTION_JOB_CONTINUE, address(imd), 51);
        _approve(alice, 11);
        vm.prank(alice);
        game.add("second round", false, "");
        uint256 recoveryAt = game.proofRecoveryAt();
        vm.warp(recoveryAt);

        intake.setPrice(IntakeConfig.ACTION_JOB_CONTINUE, address(imd), 73);
        _approve(alice, 62);
        vm.mockCall(address(imd), abi.encodeCall(imd.transferFrom, (address(game), payee, 73)), abi.encode(false));
        vm.expectRevert(abi.encodeWithSelector(MockIntake.SafeERC20FailedOperation.selector, address(imd)));
        vm.prank(alice);
        game.recoverProof(PROOF);

        assertEq(imd.balanceOf(alice), 939);
        assertEq(imd.allowance(alice, address(game)), 62);
        assertEq(imd.balanceOf(address(game)), 11);
        assertEq(imd.balanceOf(payee), 50);
        assertEq(imd.allowance(address(game), address(intake)), 0);
        assertEq(game.proofRecoveryAt(), recoveryAt);
        assertEq(game.roundRequestId(2), bytes32(0));
        assertEq(game.originalParent(2), bytes(""));
        assertEq(game.totalSupply(), 2);
        assertEq(intake.nonce(), 1);

        vm.clearMockedCalls();
        vm.prank(alice);
        game.recoverProof(PROOF);
        assertEq(game.originalParent(2), PARENT);
        assertEq(game.proofRecoveryAt(), 0);
        assertEq(game.totalSupply(), 2);
        assertEq(imd.balanceOf(alice), 877);
        assertEq(imd.allowance(alice, address(game)), 0);
        assertEq(imd.balanceOf(address(game)), 0);
        assertEq(imd.balanceOf(payee), 123);
        assertEq(imd.allowance(address(game), address(intake)), 0);
        assertEq(intake.nonce(), 2);
    }

    function test_RecoveredOrderRetriesChargeFullPriceAndPreserveOriginalParent() public {
        _firstSuccess();
        intake.setPrice(IntakeConfig.ACTION_JOB_CONTINUE, address(imd), 101);
        _approve(alice, 21);
        vm.prank(alice);
        game.add("keep this wish", false, "");
        vm.warp(game.proofRecoveryAt());
        intake.setPrice(IntakeConfig.ACTION_JOB_CONTINUE, address(imd), 19);
        vm.prank(alice);
        game.recoverProof(PROOF);
        assertEq(imd.balanceOf(address(game)), 2);
        assertEq(imd.balanceOf(payee), 69);
        assertEq(imd.allowance(address(game), address(intake)), 0);

        _failCurrent();
        intake.setPrice(IntakeConfig.ACTION_JOB_CONTINUE, address(imd), 37);
        _approve(bob, 37);
        vm.prank(bob);
        game.retry(OVERRIDE_PARENT);
        assertEq(game.originalParent(2), PARENT);
        assertEq(imd.balanceOf(bob), 963);
        assertEq(imd.balanceOf(payee), 106);
        assertEq(imd.balanceOf(address(game)), 2);
        assertEq(imd.allowance(address(game), address(intake)), 0);

        _failCurrent();
        intake.setPrice(IntakeConfig.ACTION_JOB_CONTINUE, address(imd), 43);
        _approve(bob, 43);
        vm.expectEmit(true, false, false, true, address(game));
        emit Changeme.BuildOrdered(2, bytes32(0), 43, PARENT);
        vm.prank(bob);
        game.retry("");
        assertEq(imd.balanceOf(bob), 920);
        assertEq(imd.allowance(bob, address(game)), 0);
        assertEq(imd.balanceOf(payee), 149);
        assertEq(imd.balanceOf(address(game)), 2);
        assertEq(imd.allowance(address(game), address(intake)), 0);
        assertEq(game.totalSupply(), 2);
        assertEq(game.ownerOf(2), alice);
        assertEq(intake.nonce(), 4);
    }

    function test_CardTransferLeavesSubmissionAndRoundAccountingWithOriginalWallet() public {
        _approve(alice, 20);
        vm.startPrank(alice);
        game.add("alice wish", false, "");
        game.safeTransferFrom(alice, bob, 1);
        vm.expectRevert(Changeme.AlreadySubmitted.selector);
        game.add("second wish", false, "");
        vm.stopPrank();

        _approve(bob, 40);
        vm.prank(bob);
        game.add("bob wish", true, "");
        assertEq(game.totalSupply(), 2);
        assertEq(game.balanceOf(alice), 0);
        assertEq(game.balanceOf(bob), 2);
        (uint256 round, uint256 slot, string memory message) = game.cardOf(1);
        assertEq(round, 1);
        assertEq(slot, 1);
        assertEq(message, "alice wish");
        (address author,) = game.messageAt(1, 1);
        assertEq(author, alice);
        assertEq(imd.allowance(alice, address(game)), 10);
        assertEq(imd.balanceOf(bob), 960);
        assertEq(imd.balanceOf(payee), 50);
        assertEq(imd.allowance(address(game), address(intake)), 0);
    }

    function _firstSuccess() private {
        _approve(alice, 50);
        vm.prank(alice);
        game.add("first build", true, "");
        bytes32 id = game.roundRequestId(1);
        bytes32 hash = keccak256(PROOF);
        intake.complete(id, 0, hash, "done", abi.encode(id, hash, "done"));
        assertEq(game.lastSuccessfulRound(), 1);
    }

    function _failCurrent() private {
        bytes32 id = game.roundRequestId(game.currentRound());
        uint8 status = IntakeConfig.STATUS_FAILED;
        intake.complete(id, status, bytes32(0), "", abi.encode(id, status, bytes32(0), uint16(0), uint16(0), bytes("")));
    }

    function _approve(address user, uint256 amount) private {
        vm.prank(user);
        imd.approve(address(game), amount);
    }
}
