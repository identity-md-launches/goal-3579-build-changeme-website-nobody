// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IIntake, IntakeConfig} from "../../src/intake/IIntake.sol";
import {MockIntake} from "../mocks/MockIntake.sol";
import {IntakeMainnetCode} from "../mocks/IntakeMainnetCode.sol";
import {IntakeBehaviour, IIntakeAdmin} from "./IntakeBehaviour.sol";

/// @notice The scenarios against the real Intake: its mainnet runtime bytecode etched at its own
///         address, with this test as owner (slot 0) so it can set prices, payTo and writer.
contract IntakeRealTest is IntakeBehaviour {
    function _deployIntake() internal override returns (IIntake) {
        bytes memory code = IntakeMainnetCode.runtime();
        assertEq(keccak256(code), IntakeMainnetCode.RUNTIME_CODEHASH, "embedded code is the mainnet code");
        vm.etch(IntakeConfig.INTAKE, code);
        vm.store(IntakeConfig.INTAKE, bytes32(IntakeMainnetCode.SLOT_OWNER), bytes32(uint256(uint160(address(this)))));
        return IIntake(IntakeConfig.INTAKE);
    }

    function test_real_ownerGuardsPrices() public {
        vm.prank(payer);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", payer));
        IIntakeAdmin(address(intake)).setPrice(OPEN, address(imd), 1);
    }

    function test_real_storageLayoutMatchesSource() public view {
        assertEq(
            vm.load(address(intake), bytes32(IntakeMainnetCode.SLOT_PAY_TO)), bytes32(uint256(uint160(payTo)))
        );
        assertEq(
            vm.load(address(intake), bytes32(IntakeMainnetCode.SLOT_WRITER)), bytes32(uint256(uint160(writer)))
        );
        assertEq(
            uint256(vm.load(address(intake), bytes32(IntakeMainnetCode.SLOT_SIGNER_AND_CALLBACK_GAS))) >> 160,
            IntakeConfig.CALLBACK_GAS
        );
        bytes32 inner = keccak256(abi.encode(OPEN, IntakeMainnetCode.SLOT_PRICE_OF));
        assertEq(uint256(vm.load(address(intake), keccak256(abi.encode(address(imd), inner)))), PRICE);
    }
}

/// @notice The same scenarios against MockIntake.
contract IntakeMockTest is IntakeBehaviour {
    function _deployIntake() internal override returns (IIntake) {
        return IIntake(address(new MockIntake(address(1), address(2))));
    }

    function test_mock_hasNoOwnerPath() public view {
        assertEq(MockIntake(address(intake)).callbackGas(), 200_000);
    }
}
