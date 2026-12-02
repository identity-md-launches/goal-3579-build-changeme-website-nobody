// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {MockRegistry, MockResolver, VersionHarness} from "../version/VersionCids.t.sol";

interface ColdEnsCheats {
    function cool(address target) external;
}

contract ColdEnsTest is Test {
    function test_ColdEnsStoresLargeSupportedCid() public {
        VersionHarness versions = new VersionHarness();
        address registry = versions.ENS_REGISTRY();
        bytes32 node = versions.VERSION_NODE();
        MockResolver resolver = new MockResolver();
        vm.etch(registry, address(new MockRegistry()).code);
        MockRegistry(registry).setResolver(node, address(resolver));

        bytes memory digest = new bytes(64);
        for (uint256 i; i < digest.length; ++i) {
            digest[i] = bytes1(uint8(i));
        }
        bytes memory cid = bytes.concat(hex"01701340", digest);
        resolver.setContenthash(node, bytes.concat(hex"e301", cid));

        assertEq(versions.VERSION_READ_GAS(), 60_000);
        ColdEnsCheats(address(vm)).cool(registry);
        ColdEnsCheats(address(vm)).cool(address(resolver));
        uint256 beforeSave = gasleft();
        bool saved = versions.save(1);
        emit log_named_uint("cold ENS save including storage and event", beforeSave - gasleft());
        assertTrue(saved);
        assertEq(versions.versionCidBytes(1), cid);
    }
}
