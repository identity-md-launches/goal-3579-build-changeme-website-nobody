// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Changeme} from "../../src/Changeme.sol";

/// @notice Reproduction for the external validation gap recorded by the conformance audit.
/// The contract correctly fails closed when the required ENS record is unavailable; this test
/// demonstrates that no version CID can be attributed until the record is published.
contract ConformanceAuditTest is Test {
    function test_EnsRecordUnavailableLeavesVersionCidUnvalidated() public {
        Changeme game = new Changeme();
        vm.etch(game.ENS_REGISTRY(), bytes(""));

        assertEq(game.resolveVersionCid(), bytes(""));
        assertEq(game.versionCid(1), "");
        assertEq(game.lastVersionRound(), 0);
    }
}
