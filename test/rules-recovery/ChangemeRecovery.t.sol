// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {Changeme} from "../../src/Changeme.sol";
import {OrderBody} from "../../src/body/OrderBody.sol";
import {ResultProof} from "../../src/proof/ResultProof.sol";
import {IntakeConfig, IIntake, IIntakeJobCallbacks} from "../../src/intake/IIntake.sol";
import {MockIntake} from "../mocks/MockIntake.sol";
import {MockIMD} from "../mocks/MockIMD.sol";

contract ChangemeRecoveryTest is Test {
    bytes32 constant OPEN = IntakeConfig.ACTION_JOB_OPEN;
    bytes32 constant CONTINUE = IntakeConfig.ACTION_JOB_CONTINUE;
    uint256 constant OPEN_PRICE = 500;
    uint256 constant CONTINUE_PRICE = 700;
    uint256 constant FUNDS = 10_000;
    uint256 constant START = 20_000;
    address constant AUTHOR = address(0x101);
    address constant RETRIER = address(0x102);
    address constant PAYEE = address(0x103);
    address constant WRITER = address(0x104);
    string constant JOB = "4c4b6b52-15da-498c-8548-54561a2a340f";
    string constant OVERRIDE = "6c283b0c-103c-43a4-a4f8-bb78284b009e";
    bytes constant PROOF = '{"result":[{"data":{"jobId":"4c4b6b52-15da-498c-8548-54561a2a340f"}}]}';
    bytes constant NEXT_PROOF = '{"jobId":"6c283b0c-103c-43a4-a4f8-bb78284b009e"}';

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
        imd.mint(AUTHOR, FUNDS);
        imd.mint(RETRIER, FUNDS);
        game = new Changeme();
    }

    function test_EmptyRetryRepeatsOpenBodyAtFullCurrentPrice() public {
        (bytes32 first, bytes memory firstBody) = _order(false, "", OPEN, OPEN_PRICE);
        _failure(first);
        uint256 newPrice = OPEN_PRICE + 17;
        intake.setPrice(OPEN, address(imd), newPrice);

        _approve(RETRIER, newPrice - 1);
        vm.expectRevert(
            abi.encodeWithSelector(MockIMD.ERC20InsufficientAllowance.selector, address(game), newPrice - 1, newPrice)
        );
        vm.prank(RETRIER);
        game.retry("");
        assertEq(intake.nonce(), 1);
        assertEq(game.roundRequestId(1), first);
        assertEq(imd.balanceOf(RETRIER), FUNDS);
        assertEq(imd.allowance(RETRIER, address(game)), newPrice - 1);
        assertEq(imd.balanceOf(PAYEE), OPEN_PRICE);

        (bytes32 replacement, bytes memory body) = _order(true, "", OPEN, newPrice);
        assertNotEq(replacement, first);
        assertEq(body, firstBody);
        assertEq(imd.balanceOf(AUTHOR), FUNDS - OPEN_PRICE);
        (uint256 count, uint256 contributed,,,,, bool pending, bool failed,,) = game.roundInfo(1);
        assertEq(count, 1);
        assertEq(contributed, OPEN_PRICE / 5);
        assertTrue(pending);
        assertFalse(failed);
        assertEq(game.totalSupply(), 1);
    }

    function test_OverrideBeforeSuccessUsesNamedIpfsAndDoesNotReplaceOpenDefault() public {
        (bytes32 first, bytes memory openBody) = _order(false, "", OPEN, OPEN_PRICE);
        assertEq(vm.parseJsonString(string(openBody), ".ipfs"), "made-by-chat");
        _failure(first);

        (bytes32 overrideId, bytes memory body) = _order(true, bytes(OVERRIDE), CONTINUE, CONTINUE_PRICE);
        assertEq(vm.parseJsonString(string(body), ".ipfs"), "made-by-chat");
        assertEq(vm.parseJsonString(string(body), ".parentJobId"), OVERRIDE);
        assertEq(game.originalParent(1), bytes(""));
        _failure(overrideId);

        (, bytes memory repeatedBody) = _order(true, "", OPEN, OPEN_PRICE);
        assertEq(repeatedBody, openBody);
        assertEq(game.lastSuccessfulRound(), 0);
    }

    function test_ProofChecksExactBytesAndUsesNestedJobIdThenRotatesHash() public {
        _firstSuccess();
        _approve(AUTHOR, CONTINUE_PRICE);
        _rejectAdd("", abi.encodeWithSelector(Changeme.InvalidProof.selector));
        bytes memory altered = bytes.concat(PROOF, " ");
        _rejectAdd(altered, _hashMismatch(PROOF, altered));
        (bytes32 second, bytes memory body) = _order(false, PROOF, CONTINUE, CONTINUE_PRICE);
        assertTrue(vm.parseJsonBool(string(body), ".ipfs"));
        assertEq(vm.parseJsonString(string(body), ".parentJobId"), JOB);
        assertEq(game.originalParent(2), bytes(JOB));

        _result(second, keccak256(NEXT_PROOF), "second");
        _approve(AUTHOR, CONTINUE_PRICE);
        _rejectAdd(PROOF, _hashMismatch(NEXT_PROOF, PROOF));
        (, bytes memory nextBody) = _order(false, NEXT_PROOF, CONTINUE, CONTINUE_PRICE);
        assertTrue(vm.parseJsonBool(string(nextBody), ".ipfs"));
        assertEq(vm.parseJsonString(string(nextBody), ".parentJobId"), OVERRIDE);
    }

    function test_RetryAfterSuccessRejectsInvalidLengthsAndKeepsProofDerivedDefault() public {
        _firstSuccess();
        (bytes32 second, bytes memory original) = _order(false, PROOF, CONTINUE, CONTINUE_PRICE);
        _failure(second);

        _approve(RETRIER, CONTINUE_PRICE);
        _rejectParent(new bytes(1), second);
        _rejectParent(new bytes(35), second);
        _rejectParent(new bytes(37), second);
        _rejectParent(PROOF, second); // Authenticated JSON is still an invalid retry argument.
        _rejectParent(new bytes(36), second); // Correct length, invalid job ID.

        (bytes32 overrideId, bytes memory overrideBody) = _order(true, bytes(OVERRIDE), CONTINUE, CONTINUE_PRICE);
        assertTrue(vm.parseJsonBool(string(overrideBody), ".ipfs"));
        assertEq(vm.parseJsonString(string(overrideBody), ".parentJobId"), OVERRIDE);
        assertEq(game.originalParent(2), bytes(JOB));
        _failure(overrideId);
        (, bytes memory repeated) = _order(true, "", CONTINUE, CONTINUE_PRICE);
        assertEq(repeated, original);
        assertEq(game.originalParent(2), bytes(JOB));
        assertEq(game.lastSuccessfulRound(), 1);
        assertEq(game.totalSupply(), 2);
    }

    function test_TimeoutBoundaryAllowsRetryAndOldCallbackCannotMutateReplacement() public {
        (bytes32 first,) = _order(false, "", OPEN, OPEN_PRICE);
        vm.warp(START + 1 days - 1);
        _assertState(1, true, false, 0);
        vm.expectRevert(Changeme.NotFailed.selector);
        vm.prank(RETRIER);
        game.retry("");
        vm.expectRevert(Changeme.NotFailed.selector);
        game.skip();

        vm.warp(START + 1 days);
        _assertState(1, false, true, START + 1 days);
        vm.expectRevert(Changeme.TooEarly.selector);
        game.skip();
        (bytes32 replacement,) = _order(true, "", OPEN, OPEN_PRICE);
        _result(first, keccak256(PROOF), "stale");
        vm.prank(address(intake));
        game.onFailure(first, 2, bytes32("stale"), 0, 0, "");

        (
            ,,
            bytes32 active,
            bytes32 hash,
            uint256 orderedAt,,
            bool pending,
            bool failed,
            bool succeeded,
            string memory uri
        ) = game.roundInfo(1);
        assertEq(active, replacement);
        assertEq(hash, bytes32(0));
        assertEq(uri, "");
        assertEq(orderedAt, START + 1 days);
        assertTrue(pending);
        assertFalse(failed);
        assertFalse(succeeded);
        (,, bool answered) = game.roundFailure(1);
        assertFalse(answered);
        assertEq(game.currentRound(), 1);
        assertEq(game.lastSuccessfulRound(), 0);

        _result(replacement, keccak256(PROOF), "replacement");
        assertEq(game.lastSuccessfulRound(), 1);
        assertEq(game.currentRound(), 2);
    }

    function test_CallbackFailureSkipBoundaryAndSameWalletCanOrderNextRound() public {
        (bytes32 first,) = _order(false, "", OPEN, OPEN_PRICE);
        vm.warp(START + 6 hours);
        _failure(first);
        _assertState(1, false, true, START + 6 hours);
        vm.warp(START + 6 hours + 1 days - 1);
        vm.expectRevert(Changeme.TooEarly.selector);
        game.skip();
        vm.warp(START + 6 hours + 1 days);
        game.skip();

        assertEq(game.currentRound(), 2);
        assertEq(game.lastSuccessfulRound(), 0);
        assertEq(game.roundRequestId(1), bytes32(0));
        assertEq(game.ownerOf(1), AUTHOR);
        assertEq(imd.balanceOf(PAYEE), OPEN_PRICE);
        assertEq(imd.balanceOf(AUTHOR), FUNDS - OPEN_PRICE);
        (, bytes memory body) = _order(false, "", OPEN, OPEN_PRICE);
        assertEq(vm.parseJsonString(string(body), ".ipfs"), "made-by-chat");
        (uint256 round, uint256 slot,) = game.cardOf(2);
        assertEq(round, 2);
        assertEq(slot, 1);
    }

    function test_SilentSkipAtTwoDaysWithoutTimeoutTransaction() public {
        (bytes32 first,) = _order(false, "", OPEN, OPEN_PRICE);
        vm.warp(START + 2 days - 1);
        _assertState(1, false, true, START + 1 days);
        vm.expectRevert(Changeme.TooEarly.selector);
        game.skip();
        vm.warp(START + 2 days);
        game.skip();
        _result(first, keccak256(PROOF), "stale");
        assertEq(game.currentRound(), 2);
        assertEq(game.lastSuccessfulRound(), 0);
        assertEq(game.roundRequestId(1), bytes32(0));
        assertEq(intake.nonce(), 1);
        assertEq(imd.balanceOf(PAYEE), OPEN_PRICE);
    }

    function test_DelayedTimeoutRecordingOrLateFailureUsesOriginalDeadline() public {
        (bytes32 first,) = _order(false, "", OPEN, OPEN_PRICE);
        vm.warp(START + 2 days);
        uint256 snapshot = vm.snapshotState();
        game.markTimedOut();
        _assertState(1, false, true, START + 1 days);
        game.skip();
        assertEq(game.currentRound(), 2);

        assertTrue(vm.revertToState(snapshot));
        _failure(first);
        _assertState(1, false, true, START + 1 days);
        game.skip();
        assertEq(game.currentRound(), 2);
    }

    function test_LateSuccessCountsWithoutExplicitTimeoutRecording() public {
        (bytes32 first,) = _order(false, "", OPEN, OPEN_PRICE);
        vm.warp(START + 3 days);
        _assertState(1, false, true, START + 1 days);
        _result(first, keccak256(PROOF), "late");
        assertEq(game.lastSuccessfulRound(), 1);
        assertEq(game.currentRound(), 2);
        vm.expectRevert(Changeme.NotFailed.selector);
        game.skip();
    }

    function _firstSuccess() private {
        (bytes32 first,) = _order(false, "", OPEN, OPEN_PRICE);
        _result(first, keccak256(PROOF), "first");
        assertEq(game.lastSuccessfulRound(), 1);
        assertEq(game.currentRound(), 2);
    }

    function _order(bool retrying, bytes memory input, bytes32 action, uint256 price)
        private
        returns (bytes32 id, bytes memory body)
    {
        address payer = retrying ? RETRIER : AUTHOR;
        uint256 payerBefore = imd.balanceOf(payer);
        uint256 payeeBefore = imd.balanceOf(PAYEE);
        uint256 nonceBefore = intake.nonce();
        _approve(payer, price);
        vm.recordLogs();
        vm.prank(payer);
        if (retrying) game.retry(input);
        else game.add("blue sky", true, input);
        id = game.roundRequestId(game.currentRound());
        body = _requestAndApproval(vm.getRecordedLogs(), id, action, price);
        assertEq(intake.nonce(), nonceBefore + 1);
        assertEq(imd.balanceOf(payer), payerBefore - price);
        assertEq(imd.balanceOf(PAYEE), payeeBefore + price);
        assertEq(imd.balanceOf(address(game)), 0);
        assertEq(imd.allowance(payer, address(game)), 0);
        assertEq(imd.allowance(address(game), address(intake)), 0);
        assertEq(intake.failureSelectorOf(id), IIntakeJobCallbacks.onFailure.selector);
    }

    function _requestAndApproval(Vm.Log[] memory logs, bytes32 id, bytes32 action, uint256 price)
        private
        view
        returns (bytes memory body)
    {
        uint256 approvals;
        uint256 requests;
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory entry = logs[i];
            if (entry.emitter == address(imd) && entry.topics[0] == MockIMD.Approval.selector) {
                assertEq(entry.topics[1], bytes32(uint256(uint160(address(game)))));
                assertEq(entry.topics[2], bytes32(uint256(uint160(address(intake)))));
                assertEq(abi.decode(entry.data, (uint256)), price);
                ++approvals;
            }
            if (entry.emitter == address(intake) && entry.topics[0] == IIntake.Requested.selector) {
                assertEq(approvals, 1, "approval must precede request");
                assertEq(entry.topics[1], id);
                assertEq(entry.topics[2], bytes32(uint256(uint160(address(game)))));
                assertEq(entry.topics[3], action);
                address target;
                bytes4 selector;
                address asset;
                uint256 amount;
                (body, target, selector, asset, amount) =
                    abi.decode(entry.data, (bytes, address, bytes4, address, uint256));
                assertEq(target, address(game));
                assertEq(selector, IIntakeJobCallbacks.onResult.selector);
                assertEq(asset, address(imd));
                assertEq(amount, price);
                ++requests;
            }
        }
        assertEq(approvals, 1);
        assertEq(requests, 1);
    }

    function _approve(address payer, uint256 amount) private {
        vm.prank(payer);
        imd.approve(address(game), amount);
    }

    function _hashMismatch(bytes memory expected, bytes memory actual) private pure returns (bytes memory) {
        return abi.encodeWithSelector(ResultProof.ProofHashMismatch.selector, keccak256(expected), keccak256(actual));
    }

    function _rejectAdd(bytes memory input, bytes memory expectedError) private {
        uint256 supply = game.totalSupply();
        uint256 nonce = intake.nonce();
        uint256 balance = imd.balanceOf(AUTHOR);
        uint256 payeeBalance = imd.balanceOf(PAYEE);
        vm.expectRevert(expectedError);
        vm.prank(AUTHOR);
        game.add("blue sky", true, input);
        assertEq(game.totalSupply(), supply);
        assertEq(intake.nonce(), nonce);
        assertEq(imd.balanceOf(AUTHOR), balance);
        assertEq(imd.balanceOf(PAYEE), payeeBalance);
        assertEq(imd.balanceOf(address(game)), 0);
        assertEq(imd.allowance(AUTHOR, address(game)), CONTINUE_PRICE);
        assertEq(imd.allowance(address(game), address(intake)), 0);
        assertEq(game.roundRequestId(game.currentRound()), bytes32(0));
    }

    function _rejectParent(bytes memory input, bytes32 active) private {
        uint256 nonce = intake.nonce();
        uint256 payeeBalance = imd.balanceOf(PAYEE);
        vm.expectRevert(OrderBody.InvalidParent.selector);
        vm.prank(RETRIER);
        game.retry(input);
        assertEq(intake.nonce(), nonce);
        assertEq(imd.balanceOf(RETRIER), FUNDS);
        assertEq(imd.balanceOf(PAYEE), payeeBalance);
        assertEq(imd.balanceOf(address(game)), 0);
        assertEq(imd.allowance(RETRIER, address(game)), CONTINUE_PRICE);
        assertEq(imd.allowance(address(game), address(intake)), 0);
        assertEq(game.roundRequestId(2), active);
        _assertState(2, false, true, START);
    }

    function _assertState(uint256 round, bool pending, bool failed, uint256 failedAt) private view {
        (,,,,, uint256 at, bool isPending, bool isFailed, bool succeeded,) = game.roundInfo(round);
        assertEq(at, failedAt);
        assertEq(isPending, pending);
        assertEq(isFailed, failed);
        assertFalse(succeeded);
    }

    function _failure(bytes32 id) private {
        bytes32 reason = bytes32("failed");
        vm.prank(WRITER);
        intake.complete(id, 2, reason, "", abi.encode(id, uint8(2), reason, uint16(0), uint16(0), bytes("")));
        (uint8 status, bytes32 storedReason, bool answered) = game.roundFailure(game.currentRound());
        assertEq(status, 2);
        assertEq(storedReason, reason);
        assertTrue(answered);
    }

    function _result(bytes32 id, bytes32 hash, string memory uri) private {
        vm.prank(WRITER);
        intake.complete(id, 0, hash, uri, abi.encode(id, hash, uri));
    }
}
