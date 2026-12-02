// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IIntake, IIntakeJobCallbacks, IntakeConfig} from "../../src/intake/IIntake.sol";
import {IntakeMainnetCode} from "../mocks/IntakeMainnetCode.sol";
import {MockIMD} from "../mocks/MockIMD.sol";

/// @notice The interface against the verified ABI: every selector, constant and address is the
///         one read from chain 1 (values recorded in docs/INTAKE.md and src/intake/abi/).
contract IntakeInterfaceTest is Test {
    function test_selectors_matchVerifiedAbi() public pure {
        // Literals from src/intake/abi/Intake.abi.json via `cast sig`.
        assertEq(IIntake.priceOf.selector, bytes4(0x51102885));
        assertEq(IIntake.priceOf.selector, bytes4(keccak256("priceOf(bytes32,address)")));
        assertEq(IIntake.requestWithFailure.selector, bytes4(0x9a78c321));
        assertEq(
            IIntake.requestWithFailure.selector,
            bytes4(keccak256("requestWithFailure(bytes32,bytes,(address,bytes4),bytes4,address,uint256)"))
        );
        assertEq(IIntake.request.selector, bytes4(0x380c2cda));
        assertEq(IIntake.complete.selector, bytes4(0x0f6261af));
        assertEq(IIntake.requests.selector, bytes4(0x9d866985));
        assertEq(IIntake.failureSelectorOf.selector, bytes4(0x0754d9e5));
    }

    function test_callbackSelectors() public pure {
        assertEq(IIntakeJobCallbacks.onResult.selector, bytes4(0x4374622e));
        assertEq(IIntakeJobCallbacks.onResult.selector, bytes4(keccak256("onResult(bytes32,bytes32,string)")));
        assertEq(IIntakeJobCallbacks.onFailure.selector, bytes4(0x5a0df71e));
        assertEq(
            IIntakeJobCallbacks.onFailure.selector,
            bytes4(keccak256("onFailure(bytes32,uint8,bytes32,uint16,uint16,bytes)"))
        );
    }

    function test_eventsAndErrors_matchVerifiedAbi() public pure {
        assertEq(
            IIntake.Requested.selector,
            keccak256("Requested(bytes32,address,bytes32,bytes,address,bytes4,address,uint256)")
        );
        assertEq(IIntake.FailureHookSet.selector, keccak256("FailureHookSet(bytes32,bytes4)"));
        assertEq(IIntake.Completed.selector, keccak256("Completed(bytes32,uint8,bytes32,string,bool)"));
        assertEq(IIntake.CallbackGasShort.selector, bytes4(keccak256("CallbackGasShort(uint256,uint256)")));
        assertEq(IIntake.FailureArgsMismatch.selector, bytes4(keccak256("FailureArgsMismatch(bytes32,uint8)")));
        assertEq(IIntake.PriceNotMet.selector, bytes4(keccak256("PriceNotMet(uint256,uint256)")));
        assertEq(IIntake.ActionNotSold.selector, bytes4(keccak256("ActionNotSold(bytes32,address)")));
    }

    function test_goalAddresses() public pure {
        assertEq(IntakeConfig.INTAKE, address(0xa43e6F75ee006411F79Ac1C84120606C2330DE82));
        assertEq(IntakeConfig.IMD, address(0xD34a99Bc0f67aE1bbd63C660e6d0b0dd03E263B7));
    }

    function test_actionTexts_areRightPadded() public pure {
        assertEq(IntakeConfig.ACTION_JOB_OPEN, bytes32(bytes.concat(bytes("job.open@job-1"), new bytes(18))));
        assertEq(IntakeConfig.ACTION_JOB_OPEN, 0x6a6f622e6f70656e406a6f622d31000000000000000000000000000000000000);
        assertEq(IntakeConfig.ACTION_JOB_CONTINUE, bytes32(bytes.concat(bytes("job.continue@job-1"), new bytes(14))));
        assertEq(
            IntakeConfig.ACTION_JOB_CONTINUE, 0x6a6f622e636f6e74696e7565406a6f622d310000000000000000000000000000
        );
    }

    function test_embeddedRuntime_isMainnetCode() public pure {
        bytes memory code = IntakeMainnetCode.runtime();
        assertEq(code.length, 7384);
        assertEq(keccak256(code), IntakeMainnetCode.RUNTIME_CODEHASH);
    }

    function test_realCode_hasSelectorsInDispatch() public {
        // The etched real code answers every interface function the way the ABI says.
        vm.etch(IntakeConfig.INTAKE, IntakeMainnetCode.runtime());
        IIntake i = IIntake(IntakeConfig.INTAKE);
        assertEq(i.MAX_BODY_BYTES(), 16_384);
        assertEq(i.priceOf(IntakeConfig.ACTION_JOB_OPEN, IntakeConfig.IMD), 0, "fresh storage");
        assertEq(i.nonce(), 0);
        assertEq(i.failureSelectorOf(bytes32(0)), bytes4(0));
        (address p,,,) = i.requests(bytes32(0));
        assertEq(p, address(0));
    }

    function test_mockImd_matchesMainnetMetadata() public {
        MockIMD t = new MockIMD();
        assertEq(t.name(), "Identity.md");
        assertEq(t.symbol(), "IMD");
        assertEq(t.decimals(), 18);
    }

    function test_mintPrice_isCeilFifth() public pure {
        // Mainnet price 0.5 IMD -> 0.1 IMD per message, what the site shows as "add · 0.1 IMD".
        uint256 price = 0.5 ether;
        assertEq((price + 4) / 5, 0.1 ether);
    }
}
