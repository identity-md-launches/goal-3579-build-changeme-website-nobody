// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Changeme} from "../../src/Changeme.sol";
import {IntakeConfig} from "../../src/intake/IIntake.sol";
import {MockIMD} from "../mocks/MockIMD.sol";
import {MockIntake} from "../mocks/MockIntake.sol";
import {MockRegistry, MockResolver} from "../version/VersionCids.t.sol";

/// @notice Offline regression for ENS publication after a successful build.
contract ConformanceAuditTest is Test {
    function test_RuntimeFitsMainnetCodeSizeLimit() public {
        Changeme game = new Changeme();
        assertLe(address(game).code.length, 24_576);
    }

    function test_Conformance001_MissingEnsLeavesSvgAndLaterPublicationCanBeSaved() public {
        address payee = makeAddr("payee");
        vm.etch(IntakeConfig.INTAKE, address(new MockIntake(payee, address(this))).code);
        vm.etch(IntakeConfig.IMD, address(new MockIMD()).code);
        MockIntake intake = MockIntake(IntakeConfig.INTAKE);
        MockIMD imd = MockIMD(IntakeConfig.IMD);
        intake.setPayTo(payee);
        intake.setWriter(address(this));
        intake.setCallbackGas(200_000);
        intake.setPrice(IntakeConfig.ACTION_JOB_OPEN, address(imd), 500);

        Changeme game = new Changeme();
        vm.etch(game.ENS_REGISTRY(), bytes(""));
        imd.mint(address(this), 500);
        imd.approve(address(game), 500);
        game.add("more blue", true, "");
        bytes32 id = game.roundRequestId(1);
        bytes32 hash = keccak256('{"jobId":"4c4b6b52-15da-498c-8548-54561a2a340f"}');
        intake.complete(id, 0, hash, "ipfs://result", abi.encode(id, hash, "ipfs://result"));

        assertEq(game.lastSuccessfulRound(), 1);
        string memory svgMetadata = game.tokenURI(1);
        assertFalse(game.save());
        assertEq(game.resolveVersionCid(), bytes(""));
        assertEq(game.versionCid(1), "");
        assertEq(game.lastVersionRound(), 0);
        assertEq(game.tokenURI(1), svgMetadata);

        vm.etch(game.ENS_REGISTRY(), address(new MockRegistry()).code);
        MockResolver resolver = new MockResolver();
        MockRegistry(game.ENS_REGISTRY()).setResolver(game.VERSION_NODE(), address(resolver));
        assertFalse(game.save());
        resolver.setContenthash(
            game.VERSION_NODE(), hex"e3010170122029f2d17be6139079dc48696d1f582a8530eb9805b561eda517e22a892c7e3f1f"
        );
        assertTrue(game.save());
        assertEq(game.versionCid(1), "bafybeibj6lixxzqtsb45ysdjnupvqkufgdvzqbnvmhw2kf7cfkesy7r7d4");
        assertEq(game.lastVersionRound(), 1);
        assertNotEq(game.tokenURI(1), svgMetadata);
    }
}
