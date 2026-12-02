// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test, Vm} from "forge-std/Test.sol";
import {IIntake, IIntakeJobCallbacks, IntakeConfig} from "../../src/intake/IIntake.sol";
import {MockIMD} from "../mocks/MockIMD.sol";
import {JobCallbackRecorder, ReentrantToken} from "../mocks/IntakeHostile.sol";

/// @dev Owner functions shared by the verified Intake and MockIntake.
interface IIntakeAdmin {
    function setPrice(bytes32 action, address asset, uint256 amount) external;
    function setPayTo(address to) external;
    function setWriter(address to) external;
    function setCallbackGas(uint64 gas) external;
}

/// @title IntakeBehaviour
/// @notice Every scenario changeme relies on, written once and run against two Intakes: the
///         verified mainnet runtime bytecode (IntakeRealTest) and MockIntake (IntakeMockTest).
///         A scenario that passes on one and fails on the other means the mock is not faithful.
abstract contract IntakeBehaviour is Test {
    bytes32 internal constant OPEN = IntakeConfig.ACTION_JOB_OPEN;
    bytes32 internal constant CONTINUE = IntakeConfig.ACTION_JOB_CONTINUE;
    uint256 internal constant PRICE = 0.5 ether; // mainnet priceOf(job.*@job-1, IMD) at block 26539294

    IIntake internal intake;
    MockIMD internal imd;
    JobCallbackRecorder internal target;
    address internal payTo = makeAddr("payTo");
    address internal writer = makeAddr("writer");
    address internal payer = makeAddr("payer");

    bytes4 internal constant ON_RESULT = IIntakeJobCallbacks.onResult.selector;
    bytes4 internal constant ON_FAILURE = IIntakeJobCallbacks.onFailure.selector;

    function _deployIntake() internal virtual returns (IIntake);

    function setUp() public virtual {
        imd = new MockIMD();
        intake = _deployIntake();
        IIntakeAdmin(address(intake)).setPayTo(payTo);
        IIntakeAdmin(address(intake)).setWriter(writer);
        IIntakeAdmin(address(intake)).setCallbackGas(uint64(IntakeConfig.CALLBACK_GAS));
        IIntakeAdmin(address(intake)).setPrice(OPEN, address(imd), PRICE);
        IIntakeAdmin(address(intake)).setPrice(CONTINUE, address(imd), PRICE);
        target = new JobCallbackRecorder(intake);
        imd.mint(payer, 10 ether);
    }

    // ---- helpers ----

    function _cb() internal view returns (IIntake.Callback memory) {
        return IIntake.Callback(address(target), ON_RESULT);
    }

    function _order(bytes32 action, uint256 amount) internal returns (bytes32 id) {
        vm.startPrank(payer);
        imd.approve(address(intake), amount);
        id = intake.requestWithFailure(action, bytes('{"x":1}'), _cb(), ON_FAILURE, address(imd), amount);
        vm.stopPrank();
    }

    function _nextId() internal view returns (bytes32) {
        return keccak256(abi.encode(block.chainid, address(intake), intake.nonce() + 1));
    }

    function _failArgs(bytes32 id, uint8 status) internal pure returns (bytes memory) {
        return abi.encode(id, status, bytes32("reason"), uint16(3), uint16(5), hex"beef");
    }

    // ---- prices and the way in ----

    function test_priceOf_readsActionAndAsset() public view {
        assertEq(intake.priceOf(OPEN, address(imd)), PRICE);
        assertEq(intake.priceOf(CONTINUE, address(imd)), PRICE);
        assertEq(intake.priceOf(OPEN, address(0)), 0);
        assertEq(intake.priceOf("job.open@job-2", address(imd)), 0);
    }

    function test_request_pullsAmountFromCallerToPayTo() public {
        bytes32 expected = _nextId();
        uint256 n = intake.nonce();
        vm.startPrank(payer);
        imd.approve(address(intake), PRICE);
        vm.expectEmit(true, true, true, true, address(intake));
        emit IIntake.Requested(expected, payer, OPEN, bytes("{}"), address(target), ON_RESULT, address(imd), PRICE);
        vm.expectEmit(true, false, false, true, address(intake));
        emit IIntake.FailureHookSet(expected, ON_FAILURE);
        bytes32 id = intake.requestWithFailure(OPEN, bytes("{}"), _cb(), ON_FAILURE, address(imd), PRICE);
        vm.stopPrank();

        assertEq(id, expected, "id = keccak(chainid, intake, ++nonce)");
        assertEq(intake.nonce(), n + 1);
        assertEq(imd.balanceOf(payTo), PRICE);
        assertEq(imd.balanceOf(payer), 10 ether - PRICE);
        assertEq(imd.balanceOf(address(intake)), 0, "intake holds nothing");
        assertEq(imd.allowance(payer, address(intake)), 0, "exactly the approval is spent");
        (address p, address t, bytes4 s, bool done) = intake.requests(id);
        assertEq(p, payer);
        assertEq(t, address(target));
        assertEq(s, ON_RESULT);
        assertFalse(done);
        assertEq(intake.failureSelectorOf(id), ON_FAILURE);
    }

    function test_request_forwardsOverpaymentWhole() public {
        _order(OPEN, PRICE + 1);
        assertEq(imd.balanceOf(payTo), PRICE + 1);
    }

    function test_request_plainHasNoFailureSelector() public {
        vm.startPrank(payer);
        imd.approve(address(intake), PRICE);
        bytes32 id = intake.request(CONTINUE, "{}", _cb(), address(imd), PRICE);
        vm.stopPrank();
        assertEq(intake.failureSelectorOf(id), bytes4(0));
    }

    function test_request_revertsWhenActionNotSold() public {
        vm.prank(payer);
        vm.expectRevert(abi.encodeWithSelector(IIntake.ActionNotSold.selector, bytes32("job.open@job-2"), address(imd)));
        intake.requestWithFailure("job.open@job-2", "{}", _cb(), ON_FAILURE, address(imd), PRICE);
    }

    function test_request_revertsBelowPrice() public {
        vm.prank(payer);
        vm.expectRevert(abi.encodeWithSelector(IIntake.PriceNotMet.selector, PRICE, PRICE - 1));
        intake.requestWithFailure(OPEN, "{}", _cb(), ON_FAILURE, address(imd), PRICE - 1);
    }

    function test_request_bodyLimits() public {
        vm.startPrank(payer);
        imd.approve(address(intake), type(uint256).max);
        vm.expectRevert(IIntake.EmptyBody.selector);
        intake.requestWithFailure(OPEN, "", _cb(), ON_FAILURE, address(imd), PRICE);
        vm.expectRevert(abi.encodeWithSelector(IIntake.BodyTooLong.selector, uint256(16_385)));
        intake.requestWithFailure(OPEN, new bytes(16_385), _cb(), ON_FAILURE, address(imd), PRICE);
        intake.requestWithFailure(OPEN, new bytes(16_384), _cb(), ON_FAILURE, address(imd), PRICE);
        vm.stopPrank();
        assertEq(intake.MAX_BODY_BYTES(), IntakeConfig.MAX_BODY_BYTES);
    }

    function test_requestWithFailure_needsTarget() public {
        vm.prank(payer);
        vm.expectRevert(IIntake.FailureHookWithoutTarget.selector);
        intake.requestWithFailure(OPEN, "{}", IIntake.Callback(address(0), ON_RESULT), ON_FAILURE, address(imd), PRICE);
    }

    function test_request_rejectsEtherWithToken() public {
        vm.deal(payer, 1);
        vm.prank(payer);
        vm.expectRevert(abi.encodeWithSelector(IIntake.WrongValue.selector, uint256(0), uint256(1)));
        intake.requestWithFailure{value: 1}(OPEN, "{}", _cb(), ON_FAILURE, address(imd), PRICE);
    }

    // ---- payment failures ----

    function test_payment_withoutAllowanceReverts() public {
        uint256 n = intake.nonce();
        vm.prank(payer);
        vm.expectRevert(
            abi.encodeWithSelector(MockIMD.ERC20InsufficientAllowance.selector, address(intake), uint256(0), PRICE)
        );
        intake.requestWithFailure(OPEN, "{}", _cb(), ON_FAILURE, address(imd), PRICE);
        assertEq(intake.nonce(), n, "nothing recorded");
    }

    function test_payment_shortAllowanceReverts() public {
        vm.startPrank(payer);
        imd.approve(address(intake), PRICE - 1);
        vm.expectRevert(
            abi.encodeWithSelector(MockIMD.ERC20InsufficientAllowance.selector, address(intake), PRICE - 1, PRICE)
        );
        intake.requestWithFailure(OPEN, "{}", _cb(), ON_FAILURE, address(imd), PRICE);
        vm.stopPrank();
    }

    function test_payment_shortBalanceReverts() public {
        address poor = makeAddr("poor");
        imd.mint(poor, PRICE - 1);
        vm.startPrank(poor);
        imd.approve(address(intake), PRICE);
        vm.expectRevert(abi.encodeWithSelector(MockIMD.ERC20InsufficientBalance.selector, poor, PRICE - 1, PRICE));
        intake.requestWithFailure(OPEN, "{}", _cb(), ON_FAILURE, address(imd), PRICE);
        vm.stopPrank();
    }

    function test_payment_tokenRefusalBubbles() public {
        imd.setFailTransfers(true);
        vm.startPrank(payer);
        imd.approve(address(intake), PRICE);
        vm.expectRevert(MockIMD.TransfersDisabled.selector);
        intake.requestWithFailure(OPEN, "{}", _cb(), ON_FAILURE, address(imd), PRICE);
        vm.stopPrank();
    }

    function test_payment_falseReturnReverts() public {
        ReentrantToken t = new ReentrantToken();
        IIntakeAdmin(address(intake)).setPrice(OPEN, address(t), PRICE);
        t.setReturnFalse(true);
        vm.prank(payer);
        vm.expectRevert(abi.encodeWithSignature("SafeERC20FailedOperation(address)", address(t)));
        intake.requestWithFailure(OPEN, "{}", _cb(), ON_FAILURE, address(t), PRICE);
    }

    // ---- hostile reentry through the token ----

    function test_reentrantToken_requestRecordedBeforePayment() public {
        ReentrantToken t = new ReentrantToken();
        IIntakeAdmin(address(intake)).setPrice(OPEN, address(t), PRICE);
        t.mint(payer, PRICE);
        bytes32 outer = _nextId();
        bytes32 nested = keccak256(abi.encode(block.chainid, address(intake), intake.nonce() + 2));
        t.arm(intake, OPEN, outer);
        vm.startPrank(payer);
        t.approve(address(intake), PRICE);
        bytes32 id = intake.requestWithFailure(OPEN, "{}", _cb(), ON_FAILURE, address(t), PRICE);
        vm.stopPrank();
        assertEq(id, outer);
        assertTrue(t.sawPendingRequest(), "outer request stored before transferFrom");
        assertEq(t.seenNested(), nested, "nested request gets the next id");
        (address p,,,) = intake.requests(nested);
        assertEq(p, address(t));
    }

    // ---- the way out ----

    function test_complete_onlyWriter() public {
        bytes32 id = _order(OPEN, PRICE);
        vm.expectRevert(IIntake.NotWriter.selector);
        intake.complete(id, 0, bytes32(uint256(1)), "u", abi.encode(id, bytes32(uint256(1)), "u"));
    }

    function test_complete_unknownRequest() public {
        vm.prank(writer);
        vm.expectRevert(abi.encodeWithSelector(IIntake.UnknownRequest.selector, bytes32(uint256(7))));
        intake.complete(bytes32(uint256(7)), 0, 0, "", "");
    }

    function test_onResult_deliveredOnceWithStipend() public {
        bytes32 id = _order(OPEN, PRICE);
        bytes32 h = keccak256("result.json");
        string memory uri = "ipfs://bafy/result.json";
        vm.expectEmit(true, false, false, true, address(intake));
        emit IIntake.Completed(id, 0, h, uri, true);
        vm.prank(writer);
        intake.complete(id, 0, h, uri, abi.encode(id, h, uri));

        assertEq(target.results(), 1);
        assertEq(target.lastSender(), address(intake));
        assertEq(target.lastRequestId(), id);
        assertEq(target.lastResultHash(), h);
        assertEq(target.lastUri(), uri);
        assertLe(target.gasAtEntry(), IntakeConfig.CALLBACK_GAS, "never more than the stipend");
        assertGt(target.gasAtEntry(), IntakeConfig.CALLBACK_GAS - 10_000, "the whole stipend arrives");
        (,,, bool done) = intake.requests(id);
        assertTrue(done);

        vm.prank(writer);
        vm.expectRevert(abi.encodeWithSelector(IIntake.AlreadyCompleted.selector, id));
        intake.complete(id, 0, h, uri, abi.encode(id, h, uri));
    }

    function test_onResult_zeroResultHashStillDelivered() public {
        // The Intake does not judge a zero hash; changeme must treat it as a failure itself.
        bytes32 id = _order(OPEN, PRICE);
        vm.prank(writer);
        intake.complete(id, 0, bytes32(0), "", abi.encode(id, bytes32(0), ""));
        assertEq(target.results(), 1);
        assertEq(target.lastResultHash(), bytes32(0));
    }

    function test_callbackRevert_isRecordedNotDelivered() public {
        bytes32 id = _order(OPEN, PRICE);
        target.setMode(JobCallbackRecorder.Mode.Revert);
        vm.expectEmit(true, false, false, true, address(intake));
        emit IIntake.Completed(id, 0, bytes32(uint256(1)), "u", false);
        vm.prank(writer);
        intake.complete(id, 0, bytes32(uint256(1)), "u", abi.encode(id, bytes32(uint256(1)), "u"));
        (,,, bool done) = intake.requests(id);
        assertTrue(done, "a reverting callback cannot block completion");
        assertEq(target.results(), 0);
    }

    function test_callbackOutOfGas_costsOnlyStipend() public {
        bytes32 id = _order(OPEN, PRICE);
        target.setMode(JobCallbackRecorder.Mode.BurnGas);
        vm.prank(writer);
        uint256 g = gasleft();
        intake.complete(id, 0, bytes32(uint256(1)), "u", abi.encode(id, bytes32(uint256(1)), "u"));
        uint256 used = g - gasleft();
        assertLt(used, IntakeConfig.CALLBACK_GAS + 60_000, "writer pays at most the stipend plus overhead");
        assertGe(used, IntakeConfig.CALLBACK_GAS, "the stipend was handed over");
        assertEq(target.results(), 0);
    }

    function test_callbackUsingMostOfStipend_succeeds() public {
        bytes32 id = _order(OPEN, PRICE);
        target.setMode(JobCallbackRecorder.Mode.BurnUnder);
        target.setBurnUntil(3_000);
        vm.prank(writer);
        intake.complete(id, 0, bytes32(uint256(1)), "u", abi.encode(id, bytes32(uint256(1)), "u"));
        assertEq(target.results(), 1);
    }

    function test_writerShortOnGas_reverts() public {
        bytes32 id = _order(OPEN, PRICE);
        vm.prank(writer);
        (bool ok, bytes memory err) = address(intake).call{gas: 150_000}(
            abi.encodeCall(
                IIntake.complete, (id, 0, bytes32(uint256(1)), "u", abi.encode(id, bytes32(uint256(1)), "u"))
            )
        );
        assertFalse(ok);
        assertEq(bytes4(err), IIntake.CallbackGasShort.selector);
        (,,, bool done) = intake.requests(id);
        assertFalse(done, "a starved callback is refused, not marked tried");
    }

    function test_onFailure_calledWithItsArgs() public {
        for (uint8 status = 1; status <= 2; status++) {
            bytes32 id = _order(CONTINUE, PRICE);
            vm.expectEmit(true, false, false, true, address(intake));
            emit IIntake.Completed(id, status, bytes32(0), "", true);
            vm.prank(writer);
            intake.complete(id, status, bytes32(0), "", _failArgs(id, status));
            assertEq(target.lastRequestId(), id);
            assertEq(target.lastStatus(), status);
            assertEq(target.lastReason(), bytes32("reason"));
            assertEq(target.lastAgreed(), 3);
            assertEq(target.lastAnswered(), 5);
            assertEq(target.lastSignature(), hex"beef");
            assertLe(target.gasAtEntry(), IntakeConfig.CALLBACK_GAS);
        }
        assertEq(target.failures(), 2);
        assertEq(target.results(), 0);
    }

    function test_onFailure_argsMustNameRequestAndStatus() public {
        bytes32 id = _order(OPEN, PRICE);
        vm.startPrank(writer);
        vm.expectRevert(abi.encodeWithSelector(IIntake.FailureArgsMismatch.selector, id, uint8(2)));
        intake.complete(id, 2, 0, "", _failArgs(id, 1));
        vm.expectRevert(abi.encodeWithSelector(IIntake.FailureArgsMismatch.selector, id, uint8(2)));
        intake.complete(id, 2, 0, "", _failArgs(bytes32(uint256(id) ^ 1), 2));
        vm.expectRevert(abi.encodeWithSelector(IIntake.FailureArgsMismatch.selector, id, uint8(2)));
        intake.complete(id, 2, 0, "", abi.encode(id));
        vm.stopPrank();
    }

    function test_onFailure_emptyArgsSkipsCallback() public {
        bytes32 id = _order(OPEN, PRICE);
        vm.expectEmit(true, false, false, true, address(intake));
        emit IIntake.Completed(id, 2, bytes32(0), "", false);
        vm.prank(writer);
        intake.complete(id, 2, 0, "", "");
        assertEq(target.failures(), 0);
        (,,, bool done) = intake.requests(id);
        assertTrue(done, "a silent failure still closes the request: changeme needs its own 1-day timeout");
    }

    function test_failureOnPlainRequest_noCallback() public {
        vm.startPrank(payer);
        imd.approve(address(intake), PRICE);
        bytes32 id = intake.request(OPEN, "{}", _cb(), address(imd), PRICE);
        vm.stopPrank();
        vm.prank(writer);
        intake.complete(id, 2, 0, "", _failArgs(id, 2));
        assertEq(target.failures(), 0);
        assertEq(target.results(), 0);
    }

    function test_codelessTarget_notDelivered() public {
        address eoa = makeAddr("eoa");
        vm.startPrank(payer);
        imd.approve(address(intake), PRICE);
        bytes32 id =
            intake.requestWithFailure(OPEN, "{}", IIntake.Callback(eoa, ON_RESULT), ON_FAILURE, address(imd), PRICE);
        vm.stopPrank();
        vm.expectEmit(true, false, false, true, address(intake));
        emit IIntake.Completed(id, 0, bytes32(uint256(1)), "", false);
        vm.prank(writer);
        intake.complete(id, 0, bytes32(uint256(1)), "", abi.encode(id, bytes32(uint256(1)), ""));
    }

    // ---- hostile reentry through the callback ----

    function test_callbackReenteringComplete_isRefused() public {
        bytes32 id = _order(OPEN, PRICE);
        IIntakeAdmin(address(intake)).setWriter(address(target));
        target.prime();
        target.setMode(JobCallbackRecorder.Mode.ReenterComplete);
        vm.prank(address(target));
        intake.complete(id, 0, bytes32(uint256(1)), "u", abi.encode(id, bytes32(uint256(1)), "u"));
        assertFalse(target.reentrySucceeded());
        assertEq(target.reentryError(), abi.encodeWithSelector(IIntake.AlreadyCompleted.selector, id));
        assertEq(target.results(), 2, "delivered exactly once (primed from 1)");
    }

    function test_callbackReenteringAsNonWriter_isRefused() public {
        bytes32 id = _order(OPEN, PRICE);
        target.prime();
        target.setMode(JobCallbackRecorder.Mode.ReenterComplete);
        vm.prank(writer);
        intake.complete(id, 0, bytes32(uint256(1)), "u", abi.encode(id, bytes32(uint256(1)), "u"));
        assertEq(target.reentryError(), abi.encodeWithSelector(IIntake.NotWriter.selector));
    }

    function test_callbackReenteringRequest_staysInsideStipend() public {
        bytes32 id = _order(OPEN, PRICE);
        imd.mint(address(target), PRICE);
        vm.prank(address(target));
        imd.approve(address(intake), PRICE);
        target.setReenterRequest(CONTINUE, address(imd), PRICE);
        target.prime();
        target.setMode(JobCallbackRecorder.Mode.ReenterRequest);
        uint256 n = intake.nonce();
        vm.prank(writer);
        intake.complete(id, 0, bytes32(uint256(1)), "u", abi.encode(id, bytes32(uint256(1)), "u"));
        (,,, bool done) = intake.requests(id);
        assertTrue(done);
        assertTrue(target.reentrySucceeded(), "a callback can order the next job within 200k gas");
        assertEq(intake.nonce(), n + 1);
        assertEq(imd.balanceOf(payTo), 2 * PRICE);
    }

    function test_callbackWritingFreshSlots_canRunOutOfStipend() public {
        // Unprimed, the recorder writes ~6 fresh slots (~22k each) and then re-enters: together
        // more than 200,000 gas. The Intake records delivered == false and moves on, so a
        // callback that must not be lost has to stay well inside the stipend.
        bytes32 id = _order(OPEN, PRICE);
        IIntakeAdmin(address(intake)).setWriter(address(target));
        target.setMode(JobCallbackRecorder.Mode.ReenterComplete);
        vm.expectEmit(true, false, false, true, address(intake));
        emit IIntake.Completed(id, 0, bytes32(uint256(1)), "u", false);
        vm.prank(address(target));
        intake.complete(id, 0, bytes32(uint256(1)), "u", abi.encode(id, bytes32(uint256(1)), "u"));
        assertEq(target.results(), 0, "the out-of-gas callback's writes are rolled back");
    }

    function testFuzz_requestIds_areSequential(uint8 count) public {
        count = uint8(bound(count, 1, 12));
        vm.prank(payer);
        imd.approve(address(intake), type(uint256).max);
        for (uint256 i; i < count; i++) {
            bytes32 expected = _nextId();
            vm.prank(payer);
            bytes32 id = intake.requestWithFailure(OPEN, "{}", _cb(), ON_FAILURE, address(imd), PRICE);
            assertEq(id, expected);
        }
    }
}
