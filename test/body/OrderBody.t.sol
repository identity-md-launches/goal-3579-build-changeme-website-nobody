// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {OrderBody} from "../../src/body/OrderBody.sol";
import {IntakeConfig} from "../../src/intake/IIntake.sol";
import {ResultProof} from "../../src/proof/ResultProof.sol";
import {BodyFixtures} from "./BodyFixtures.sol";

contract OrderBodyTest is Test {
    bytes private constant PUBLIC_HEAD = "4c4b6b52-15da-498c-8548-54561a2a340f";
    bytes private constant PUBLIC_UNHOSTED_HEAD = "6c283b0c-103c-43a4-a4f8-bb78284b009e";
    bytes private constant PUBLIC_FIRST = "985c7c99-9d62-4484-acee-8df664cf64be";

    function test_Open() public pure {
        (bytes32 action, bytes memory body) = OrderBody.encode(1, _firstMessages(), false, "");
        assertEq(action, bytes32("job.open@job-1"));
        assertEq(body, bytes(BodyFixtures.OPEN));
    }

    function test_ContinuationWithVerifiedProofParent() public pure {
        bytes memory proof = abi.encodePacked('{"result":{"jobId":"', PUBLIC_HEAD, '"}}');
        bytes memory parent = ResultProof.verifyAndExtract(proof, keccak256(proof));

        (bytes32 action, bytes memory body) = OrderBody.encode(2, _nextMessages(), true, parent);
        assertEq(action, bytes32("job.continue@job-1"));
        assertEq(body, bytes(BodyFixtures.CONTINUE));
    }

    function test_EmptyRetryBeforeSuccessRepeatsOpen() public pure {
        (bytes32 action, bytes memory body) = OrderBody.encodeRetry(1, _firstMessages(), false, "", "");
        assertEq(action, bytes32("job.open@job-1"));
        assertEq(body, bytes(BodyFixtures.OPEN));
    }

    function test_EmptyRetryAfterSuccessRepeatsContinuation() public pure {
        (bytes32 action, bytes memory body) = OrderBody.encodeRetry(2, _nextMessages(), true, PUBLIC_HEAD, "");
        assertEq(action, bytes32("job.continue@job-1"));
        assertEq(body, bytes(BodyFixtures.CONTINUE));
    }

    function test_ExplicitRetryBeforeSuccessContinuesWithNamedSite() public pure {
        (bytes32 action, bytes memory body) =
            OrderBody.encodeRetry(1, _firstMessages(), false, "", PUBLIC_UNHOSTED_HEAD);
        assertEq(action, bytes32("job.continue@job-1"));
        assertEq(body, bytes(BodyFixtures.EXPLICIT_BEFORE_SUCCESS));
    }

    function test_PreSuccessRetryKeepsNamedIpfsWithHostedParent() public pure {
        (bytes32 action, bytes memory body) = OrderBody.encodeRetry(1, _firstMessages(), false, "", PUBLIC_HEAD);
        assertEq(action, bytes32("job.continue@job-1"));
        assertEq(body, bytes(BodyFixtures.EXPLICIT_BEFORE_SUCCESS_HOSTED_PARENT));
    }

    function test_ExplicitRetryAfterSuccessReplacesOriginalParent() public pure {
        (bytes32 action, bytes memory body) = OrderBody.encodeRetry(3, _nextMessages(), true, PUBLIC_FIRST, PUBLIC_HEAD);
        assertEq(action, bytes32("job.continue@job-1"));
        assertEq(body, bytes(BodyFixtures.EXPLICIT_AFTER_SUCCESS));
    }

    function test_RoundTwoCanOpenAfterSkippedFirstRound() public {
        (bytes32 action, bytes memory body) = OrderBody.encode(2, _nextMessages(), false, "");
        assertEq(action, bytes32("job.open@job-1"));
        assertEq(vm.parseJsonString(string(body), ".ipfs"), "made-by-chat");
        assertEq(vm.keyExistsJson(string(body), ".parentJobId"), false);
        assertTrue(_contains(vm.parseJsonString(string(body), ".objective"), "Then save cards/2.png:"));
    }

    function test_MaxLengthMessagesAndRoundFitIntake() public {
        string[] memory messages = new string[](5);
        bytes memory raw = new bytes(80);
        for (uint256 i = 0; i < raw.length; ++i) {
            raw[i] = "z";
        }
        for (uint256 i = 0; i < messages.length; ++i) {
            messages[i] = string(raw);
        }
        (, bytes memory body) = OrderBody.encode(type(uint256).max, messages, true, PUBLIC_HEAD);
        assertLt(body.length, IntakeConfig.MAX_BODY_BYTES);
        string memory objective = vm.parseJsonString(string(body), ".objective");
        string memory number = vm.toString(type(uint256).max);
        assertTrue(_contains(objective, string.concat("cards/", number, ".png")));
        assertTrue(_contains(objective, string.concat("'version ", number, "'")));
        assertTrue(_contains(objective, string.concat("[", string(raw), "]")));
        assertTrue(vm.parseJsonBool(string(body), ".ipfs"));
    }

    function test_MessageAlphabetForEveryByte() public {
        bytes memory valid = "abcdefghijklmnopqrstuvwxyz0123456789 .,!?-";
        for (uint256 i = 0; i <= 255; ++i) {
            bytes1 c = bytes1(uint8(i));
            bool allowed;
            for (uint256 j = 0; j < valid.length; ++j) {
                if (valid[j] == c) allowed = true;
            }
            if (!allowed) vm.expectRevert(OrderBody.InvalidMessage.selector);
            this.validate(string(abi.encodePacked(c)));
        }
    }

    function test_MessageLengthBounds() public {
        vm.expectRevert(OrderBody.InvalidMessage.selector);
        this.validate("");

        bytes memory raw = new bytes(81);
        for (uint256 i = 0; i < raw.length; ++i) {
            raw[i] = "a";
        }
        vm.expectRevert(OrderBody.InvalidMessage.selector);
        this.validate(string(raw));
    }

    function test_WhitespaceAndPunctuationArePreserved() public {
        string[] memory messages = new string[](2);
        messages[0] = " ";
        messages[1] = " a0 .,!?- ";
        (, bytes memory body) = OrderBody.encode(1, messages, false, "");
        assertTrue(_contains(vm.parseJsonString(string(body), ".objective"), "[ ] [ a0 .,!?- ]."));
    }

    function test_BodyRevalidatesMessages() public {
        string[] memory messages = _firstMessages();
        messages[0] = 'test"],"ipfs":true';
        vm.expectRevert(OrderBody.InvalidMessage.selector);
        this.encode(1, messages, false, "");
    }

    function test_RejectsInvalidMessageCountAndRound() public {
        vm.expectRevert(OrderBody.InvalidMessageCount.selector);
        this.encode(1, new string[](0), false, "");
        vm.expectRevert(OrderBody.InvalidMessageCount.selector);
        this.encode(1, new string[](6), false, "");
        vm.expectRevert(OrderBody.InvalidRound.selector);
        this.encode(0, _firstMessages(), false, "");
    }

    function test_RejectsMalformedParentAndMissingContinuationParent() public {
        string[] memory messages = _firstMessages();
        vm.expectRevert(OrderBody.InvalidParent.selector);
        this.encode(1, messages, false, "short");
        vm.expectRevert(OrderBody.InvalidParent.selector);
        this.encode(1, messages, false, '4c4b6b52-15da-498c-8548-54561a2a340"');
        vm.expectRevert(OrderBody.InvalidParent.selector);
        this.encode(1, messages, false, "4c4b6b52015da-498c-8548-54561a2a340f");
        vm.expectRevert(OrderBody.InvalidParent.selector);
        this.encode(2, messages, true, "");
    }

    function test_ParentHexMayBeUppercase() public pure {
        (bytes32 action,) = OrderBody.encode(1, _firstMessages(), false, "4C4B6B52-15DA-498C-8548-54561A2A340F");
        assertEq(action, bytes32("job.continue@job-1"));
    }

    function validate(string calldata message) external pure {
        OrderBody.validateMessage(message);
    }

    function encode(uint256 round, string[] calldata messages, bool hasSuccess, bytes calldata parent)
        external
        pure
        returns (bytes32, bytes memory)
    {
        return OrderBody.encode(round, messages, hasSuccess, parent);
    }

    function _contains(string memory haystack, string memory needle) private pure returns (bool) {
        return vm.indexOf(haystack, needle) != type(uint256).max;
    }

    function _firstMessages() private pure returns (string[] memory messages) {
        messages = new string[](1);
        messages[0] = "blue background.";
    }

    function _nextMessages() private pure returns (string[] memory messages) {
        messages = new string[](2);
        messages[0] = "title bright blue";
        messages[1] = "keep the button, please!";
    }
}
