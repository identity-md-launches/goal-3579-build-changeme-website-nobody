// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Changeme} from "../../src/Changeme.sol";
import {OrderBody} from "../../src/body/OrderBody.sol";
import {IntakeConfig} from "../../src/intake/IIntake.sol";
import {MockIMD} from "../mocks/MockIMD.sol";
import {MockIntake} from "../mocks/MockIntake.sol";

contract ChangemeAddTest is Test {
    uint256 private constant PRICE = 50;
    uint256 private constant FUNDS = 1000;
    bytes32 private constant OPEN = IntakeConfig.ACTION_JOB_OPEN;
    bytes32 private constant CONTINUE = IntakeConfig.ACTION_JOB_CONTINUE;
    bytes private constant ALPHABET = "abcdefghijklmnopqrstuvwxyz0123456789 .,!?-";
    bytes private constant RESULT = '{"jobId":"4c4b6b52-15da-498c-8548-54561a2a340f"}';

    Changeme private game;
    MockIMD private imd;
    MockIntake private intake;
    address private recipient = makeAddr("recipient");
    address private writer = makeAddr("writer");
    address[5] private users;

    function setUp() public {
        vm.etch(IntakeConfig.IMD, address(new MockIMD()).code);
        vm.etch(IntakeConfig.INTAKE, address(new MockIntake(recipient, writer)).code);
        imd = MockIMD(IntakeConfig.IMD);
        intake = MockIntake(IntakeConfig.INTAKE);
        intake.setPayTo(recipient);
        intake.setWriter(writer);
        intake.setCallbackGas(200_000);
        _price(PRICE);
        intake.setPrice(CONTINUE, address(imd), 61);
        game = new Changeme();
        for (uint256 i; i < users.length; ++i) {
            users[i] = vm.addr(i + 1);
            imd.mint(users[i], FUNDS);
        }
    }

    function test_All256SingleByteMessages() public {
        address user = users[0];
        _approve(user, 10);
        bytes32 beforeAdd = _snapshot(user);
        for (uint256 value; value < 256; ++value) {
            bytes1 character = bytes1(uint8(value));
            string memory message = string(abi.encodePacked(character));
            if (_allowed(character)) {
                uint256 checkpoint = vm.snapshotState();
                _add(user, message, false, "");
                _assertCard(1, user, 1, 1, message);
                _assertRound(1, 1, 10, false);
                assertEq(imd.balanceOf(user), FUNDS - 10);
                assertTrue(vm.revertToStateAndDelete(checkpoint));
            } else {
                vm.expectRevert(OrderBody.InvalidMessage.selector);
                _add(user, message, false, "");
                assertEq(_snapshot(user), beforeAdd, vm.toString(value));
            }
        }
    }

    function test_LengthsZeroOneEightyAndEightyOne() public {
        bytes memory message = new bytes(81);
        for (uint256 i; i < message.length; ++i) {
            message[i] = ALPHABET[i % ALPHABET.length];
        }
        address user = users[0];
        _approve(user, 10);
        bytes32 beforeAdd = _snapshot(user);
        vm.expectRevert(OrderBody.InvalidMessage.selector);
        _add(user, "", false, "");
        vm.expectRevert(OrderBody.InvalidMessage.selector);
        _add(user, string(message), false, "");
        assertEq(_snapshot(user), beforeAdd);

        _add(user, "a", false, "");
        _assertCard(1, user, 1, 1, "a");
        bytes memory eighty = new bytes(80);
        for (uint256 i; i < eighty.length; ++i) {
            eighty[i] = message[i];
        }
        _approve(users[1], 10);
        _add(users[1], string(eighty), false, "");
        _assertCard(2, users[1], 1, 2, string(eighty));
        _assertRound(1, 2, 20, false);
    }

    function test_OnePerWalletPerRoundAndAddLockedDuringBuild() public {
        address user = users[0];
        _approve(user, 23);
        _add(user, "first", false, "");
        bytes32 beforeAdd = _snapshot(user);
        vm.expectRevert(Changeme.AlreadySubmitted.selector);
        _add(user, "another", true, "");
        assertEq(_snapshot(user), beforeAdd);

        _approve(users[1], 40);
        _add(users[1], "build", true, "");
        _approve(users[2], 10);
        beforeAdd = _snapshot(users[2]);
        vm.expectRevert(Changeme.BuildRunning.selector);
        _add(users[2], "wait", false, "");
        assertEq(_snapshot(users[2]), beforeAdd);

        _complete();
        _add(user, "next round", false, "");
        _assertCard(3, user, 2, 1, "next round");
        _assertRound(2, 1, 13, false);
        assertEq(imd.allowance(user, address(game)), 0);
    }

    function testFuzz_ExactCeilDue(uint128 quotedPrice) public {
        uint256 price = bound(uint256(quotedPrice), 1, type(uint128).max);
        uint256 due = (price + 4) / 5;
        address user = users[0];
        _price(price);
        imd.mint(user, due);
        _approve(user, due);
        _add(user, "paid", false, "");
        _assertRound(1, 1, due, false);
        assertEq(imd.balanceOf(user), FUNDS);
        assertEq(imd.balanceOf(address(game)), due);
        assertEq(imd.allowance(user, address(game)), 0);
        assertEq(imd.balanceOf(recipient), 0);
        assertEq(intake.nonce(), 0);
        _assertCard(1, user, 1, 1, "paid");
    }

    function test_MaxUint256QuoteDoesNotOverflowCeiling() public {
        uint256 price = type(uint256).max;
        uint256 due = price / 5; // 2^256 - 1 is divisible by five.
        _price(price);
        imd.mint(users[0], due);
        _approve(users[0], due);
        _add(users[0], "large quote", false, "");
        _assertRound(1, 1, due, false);
        assertEq(imd.balanceOf(address(game)), due);
        assertEq(imd.balanceOf(users[0]), FUNDS);
    }

    function test_FifthMessageCoversPriceIncrease() public {
        _fourAdds();
        _price(61);
        _approve(users[4], 21);
        _add(users[4], "fifth", false, "");
        _assertOrder(5, 53, 61, 0);
        assertEq(imd.balanceOf(users[4]), FUNDS - 21);
        assertEq(imd.allowance(users[4], address(game)), 0);
        _assertCard(5, users[4], 1, 5, "fifth");
    }

    function test_FifthMessageKeepsCeilingDuesAndPaysExactPrice() public {
        _price(11);
        for (uint256 i; i < users.length; ++i) {
            _approve(users[i], 3);
            _add(users[i], "wish", false, "");
            assertEq(imd.balanceOf(users[i]), FUNDS - 3);
            assertEq(imd.allowance(users[i], address(game)), 0);
        }
        _assertOrder(5, 15, 11, 4);
    }

    function test_EarlyPushUsesPriorDuesAndCoversRemainder() public {
        _approve(users[0], 10);
        _add(users[0], "first", false, "");
        _price(53);
        _approve(users[1], 43);
        _add(users[1], "push", true, "");
        _assertOrder(2, 21, 53, 0);
        assertEq(imd.balanceOf(users[0]), FUNDS - 10);
        assertEq(imd.balanceOf(users[1]), FUNDS - 43);
        assertEq(imd.allowance(users[1], address(game)), 0);
        _assertCard(2, users[1], 1, 2, "push");
    }

    function test_PriceDecreaseNeedsNoTopUpAndPreservesSurplus() public {
        _fourAdds();
        _price(26);
        _approve(users[4], 6);
        _add(users[4], "fifth", false, "");
        _assertOrder(5, 46, 26, 20);
        assertEq(imd.balanceOf(users[4]), FUNDS - 6);
        assertEq(imd.allowance(users[4], address(game)), 0);
    }

    function test_InitialTransferRevertOrFalseLeavesAddUnchanged() public {
        address user = users[0];
        _approve(user, 9);
        bytes32 beforeAdd = _snapshot(user);
        vm.expectRevert(abi.encodeWithSelector(MockIMD.ERC20InsufficientAllowance.selector, address(game), 9, 10));
        _add(user, "short allowance", false, "");
        assertEq(_snapshot(user), beforeAdd);

        _approve(user, 10);
        beforeAdd = _snapshot(user);
        vm.mockCall(address(imd), abi.encodeCall(imd.transferFrom, (user, address(game), 10)), abi.encode(false));
        vm.expectRevert(Changeme.TransferFailed.selector);
        _add(user, "false return", false, "");
        assertEq(_snapshot(user), beforeAdd);
        vm.clearMockedCalls();

        _add(user, "success", false, "");
        _assertCard(1, user, 1, 1, "success");
    }

    function test_ZeroQuoteAndInsufficientBalanceCannotMint() public {
        address user = users[0];
        _approve(user, FUNDS + 1);
        bytes32 beforeAdd = _snapshot(user);

        _price(0);
        vm.expectRevert(Changeme.RetryPriceZero.selector);
        _add(user, "no quote", false, "");
        _assertRollback(user, beforeAdd, 1);

        _price(5 * (FUNDS + 1));
        vm.expectRevert(abi.encodeWithSelector(MockIMD.ERC20InsufficientBalance.selector, user, FUNDS, FUNDS + 1));
        _add(user, "short balance", false, "");
        _assertRollback(user, beforeAdd, 1);
    }

    function test_FailedFifthTopUpRollsBackPaymentAndMint() public {
        _fourAdds();
        _price(61);
        address user = users[4];
        _approve(user, 20);
        bytes32 beforeAdd = _snapshot(user);
        vm.expectRevert(abi.encodeWithSelector(MockIMD.ERC20InsufficientAllowance.selector, address(game), 7, 8));
        _add(user, "fifth", false, "");
        _assertRollback(user, beforeAdd, 5);

        _approve(user, 21);
        _add(user, "fifth", false, "");
        _assertCard(5, user, 1, 5, "fifth");
        _assertOrder(5, 53, 61, 0);
    }

    function test_FailedIntakeCollectionRollsBackRequestAndBothPayments() public {
        _approve(users[0], 10);
        _add(users[0], "first", false, "");
        address user = users[1];
        _approve(user, 40);
        bytes32 beforeAdd = _snapshot(user);
        bytes32 nextId = keccak256(abi.encode(block.chainid, address(intake), intake.nonce() + 1));

        vm.mockCall(
            address(imd), abi.encodeCall(imd.transferFrom, (address(game), recipient, PRICE)), abi.encode(false)
        );
        vm.expectRevert(abi.encodeWithSelector(MockIntake.SafeERC20FailedOperation.selector, address(imd)));
        _add(user, "push", true, "");
        _assertRollback(user, beforeAdd, 2);
        (address payer, address callbackTarget, bytes4 callbackSelector, bool completed) = intake.requests(nextId);
        assertEq(payer, address(0));
        assertEq(callbackTarget, address(0));
        assertEq(callbackSelector, bytes4(0));
        assertFalse(completed);
        assertEq(intake.failureSelectorOf(nextId), bytes4(0));
        assertFalse(game.knownRequest(nextId));
        assertEq(game.requestRound(nextId), 0);
        _assertCard(1, users[0], 1, 1, "first");

        vm.clearMockedCalls();
        _add(user, "push", true, "");
        _assertCard(2, user, 1, 2, "push");
        _assertOrder(2, 20, PRICE, 0);
    }

    function test_MissingOrderProofRollsBackThenValidProofPaysContinuePrice() public {
        address user = users[0];
        _approve(user, PRICE);
        _add(user, "first", true, "");
        _complete();

        _approve(user, 61);
        bytes32 beforeAdd = _snapshot(user);
        vm.expectRevert(Changeme.InvalidProof.selector);
        _add(user, "next", true, "");
        _assertRollback(user, beforeAdd, 2);
        _add(user, "next", true, RESULT);
        _assertCard(2, user, 2, 1, "next");
        _assertRound(2, 1, 13, true);
        assertEq(imd.balanceOf(recipient), PRICE + 61);
        assertEq(imd.balanceOf(user), FUNDS - PRICE - 61);
        assertEq(imd.allowance(user, address(game)), 0);
        assertEq(intake.nonce(), 2);
    }

    function test_UncappedIssuanceAcrossRoundsWithSequentialCardFields() public {
        uint256 tokenId;
        for (uint256 round = 1; round <= 26; ++round) {
            uint256 due = round == 1 ? 10 : 13;
            for (uint256 slot = 1; slot <= users.length; ++slot) {
                address user = users[slot - 1];
                string memory message = string.concat("wish ", vm.toString(++tokenId));
                _approve(user, due);
                bytes memory proof = round > 1 && slot == users.length ? RESULT : bytes("");
                _add(user, message, false, proof);
                _assertCard(tokenId, user, round, slot, message);
            }
            _complete();
        }
        assertEq(game.currentRound(), 27);
        assertEq(game.totalSupply(), 130);
        assertEq(intake.nonce(), 26);
        assertEq(imd.balanceOf(recipient), PRICE + 25 * 61);
        assertEq(imd.balanceOf(address(game)), 25 * 4);
        for (uint256 i; i < users.length; ++i) {
            assertEq(game.balanceOf(users[i]), 26);
            assertEq(imd.balanceOf(users[i]), FUNDS - 10 - 25 * 13);
        }
        _assertCard(1, users[0], 1, 1, "wish 1");
    }

    function _allowed(bytes1 character) private pure returns (bool) {
        for (uint256 i; i < ALPHABET.length; ++i) {
            if (character == ALPHABET[i]) return true;
        }
        return false;
    }

    function _price(uint256 price) private {
        intake.setPrice(OPEN, address(imd), price);
    }

    function _approve(address user, uint256 amount) private {
        vm.prank(user);
        imd.approve(address(game), amount);
    }

    function _add(address user, string memory message, bool push, bytes memory proof) private {
        vm.prank(user);
        game.add(message, push, proof);
    }

    function _fourAdds() private {
        for (uint256 i; i < 4; ++i) {
            _approve(users[i], 10);
            _add(users[i], "wish", false, "");
            assertEq(imd.balanceOf(users[i]), FUNDS - 10);
        }
        _assertRound(1, 4, 40, false);
        assertEq(intake.nonce(), 0);
    }

    function _complete() private {
        bytes32 id = game.roundRequestId(game.currentRound());
        bytes32 hash = keccak256(RESULT);
        vm.prank(writer);
        intake.complete(id, 0, hash, "done", abi.encode(id, hash, "done"));
    }

    function _assertCard(uint256 tokenId, address user, uint256 round, uint256 slot, string memory message)
        private
        view
    {
        assertEq(game.ownerOf(tokenId), user);
        (uint256 storedRound, uint256 storedSlot, string memory storedMessage) = game.cardOf(tokenId);
        assertEq(storedRound, round);
        assertEq(storedSlot, slot);
        assertEq(storedMessage, message);
        (address author, string memory roundMessage) = game.messageAt(round, slot - 1);
        assertEq(author, user);
        assertEq(roundMessage, message);
    }

    function _assertRound(uint256 round, uint256 count, uint256 contributed, bool pending) private view {
        (uint256 actualCount, uint256 actualContributed, bytes32 id,,,, bool actualPending,,,) = game.roundInfo(round);
        assertEq(actualCount, count);
        assertEq(actualContributed, contributed);
        assertEq(actualPending, pending);
        assertEq(id != bytes32(0), pending);
    }

    function _assertOrder(uint256 count, uint256 dues, uint256 price, uint256 surplus) private view {
        _assertRound(1, count, dues, true);
        assertEq(game.totalSupply(), count);
        assertEq(intake.nonce(), 1);
        assertEq(imd.balanceOf(recipient), price);
        assertEq(imd.balanceOf(address(game)), surplus);
        assertEq(imd.allowance(address(game), address(intake)), 0);
        bytes32 id = game.roundRequestId(1);
        assertTrue(game.knownRequest(id));
        assertEq(game.requestRound(id), 1);
        (address payer, address callbackTarget, bytes4 callbackSelector, bool completed) = intake.requests(id);
        assertEq(payer, address(game));
        assertEq(callbackTarget, address(game));
        assertEq(callbackSelector, game.onResult.selector);
        assertEq(intake.failureSelectorOf(id), game.onFailure.selector);
        assertFalse(completed);
    }

    function _snapshot(address user) private view returns (bytes32) {
        (bool ok, bytes memory roundInfo) =
            address(game).staticcall(abi.encodeCall(game.roundInfo, (game.currentRound())));
        assertTrue(ok);
        return keccak256(
            abi.encode(
                roundInfo,
                game.currentRound(),
                game.lastSuccessfulRound(),
                game.totalSupply(),
                game.balanceOf(user),
                intake.nonce(),
                imd.balanceOf(user),
                imd.balanceOf(address(game)),
                imd.balanceOf(recipient),
                imd.allowance(user, address(game)),
                imd.allowance(address(game), address(intake))
            )
        );
    }

    function _assertRollback(address user, bytes32 beforeAdd, uint256 missingToken) private {
        assertEq(_snapshot(user), beforeAdd);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, missingToken));
        game.cardOf(missingToken);
    }
}
