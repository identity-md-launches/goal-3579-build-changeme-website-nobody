// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test, Vm} from "forge-std/Test.sol";
import {VersionCids} from "../../src/version/VersionCids.sol";

/// Minimal ENS registry: resolver(node) only. Etched at the mainnet registry address.
contract MockRegistry {
    mapping(bytes32 => address) public resolver;

    function setResolver(bytes32 node, address r) external {
        resolver[node] = r;
    }
}

/// Registry that answers with a dirty (non-address) word.
contract DirtyRegistry {
    fallback() external {
        assembly {
            mstore(0, not(0))
            return(0, 32)
        }
    }
}

contract RevertingRegistry {
    fallback() external {
        revert("no");
    }
}

/// Public-resolver-like: contenthash stored per node (storage-backed, like the real resolver).
contract MockResolver {
    mapping(bytes32 => bytes) internal hashes;

    function setContenthash(bytes32 node, bytes calldata h) external {
        hashes[node] = h;
    }

    function contenthash(bytes32 node) external view returns (bytes memory) {
        return hashes[node];
    }
}

contract RevertingResolver {
    function contenthash(bytes32) external pure returns (bytes memory) {
        revert("nope");
    }
}

contract GasBurningResolver {
    function contenthash(bytes32) external pure returns (bytes memory) {
        while (true) {}
        return "";
    }
}

/// Returns raw, caller-chosen return data for any call.
contract RawResolver {
    bytes public raw;

    function setRaw(bytes calldata r) external {
        raw = r;
    }

    fallback() external {
        bytes memory r = raw;
        assembly {
            return(add(r, 32), mload(r))
        }
    }
}

/// Returns a huge buffer, to show that oversized returns are refused before being copied.
contract HugeResolver {
    fallback() external {
        assembly {
            mstore(0, 32)
            mstore(32, 38)
            return(0, 100000)
        }
    }
}

contract VersionHarness is VersionCids {
    function read() external view returns (bool ok, bytes memory cid) {
        return _readVersionCid();
    }

    function save(uint256 round) external returns (bool) {
        return _saveVersionCid(round);
    }

    function gasOk() external view returns (bool) {
        return _versionGasAvailable();
    }
}

contract VersionCidsTest is Test {
    address constant REGISTRY = 0x00000000000C2E074eC69A0dFb2997BA6C7d2e1e;
    bytes32 constant NODE = 0xc6b13660620ed6a877c2494c7be2cdfdd507666f344d3c004656e51cb7fe5fc8;

    bytes constant CID_A = hex"0170122029f2d17be6139079dc48696d1f582a8530eb9805b561eda517e22a892c7e3f1f";
    string constant B32_A = "bafybeibj6lixxzqtsb45ysdjnupvqkufgdvzqbnvmhw2kf7cfkesy7r7d4";
    bytes constant CID_B = hex"01701220c3c4733ec8affd06cf9e9ff50ffc6bcd2ec85a6170004bb709669c31de94391a";
    string constant B32_B = "bafybeigdyrzt5sfp7udm7hu76uh7y26nf3efuylqabf3oclgtqy55fbzdi";

    VersionHarness v;
    MockResolver resolver;

    event VersionSaved(uint256 indexed round, string cid);

    function setUp() public {
        vm.etch(REGISTRY, address(new MockRegistry()).code);
        resolver = new MockResolver();
        MockRegistry(REGISTRY).setResolver(NODE, address(resolver));
        v = new VersionHarness();
    }

    function _point(address r) internal {
        MockRegistry(REGISTRY).setResolver(NODE, r);
    }

    function _setHash(bytes memory h) internal {
        resolver.setContenthash(NODE, h);
    }

    // ---------------------------------------------------------------- constants

    function test_Constants_MatchEnsNamehash() public view {
        bytes32 node = bytes32(0);
        node = keccak256(abi.encodePacked(node, keccak256("eth")));
        node = keccak256(abi.encodePacked(node, keccak256("identitymd")));
        node = keccak256(abi.encodePacked(node, keccak256("made-by-chat")));
        assertEq(v.VERSION_NODE(), node);
        assertEq(v.ENS_REGISTRY(), REGISTRY);
        assertEq(v.VERSION_READ_GAS(), 60_000);
        assertEq(bytes4(keccak256("resolver(bytes32)")), bytes4(0x0178b8bf));
        assertEq(bytes4(keccak256("contenthash(bytes32)")), bytes4(0xbc1c58d1));
    }

    // ---------------------------------------------------------------- reading

    function test_Read_ValidContenthash() public {
        _setHash(bytes.concat(hex"e301", CID_A));
        (bool ok, bytes memory cid) = v.read();
        assertTrue(ok);
        assertEq(cid, CID_A);
    }

    function test_Read_Sha512FitsBudget() public {
        bytes memory c = hex"01701340";
        for (uint256 i = 0; i < 64; ++i) {
            c = bytes.concat(c, hex"cd");
        }
        _setHash(bytes.concat(hex"e301", c));
        (bool ok, bytes memory cid) = v.read();
        assertTrue(ok);
        assertEq(cid, c);
    }

    function test_Read_NoResolver() public {
        _point(address(0));
        (bool ok, bytes memory cid) = v.read();
        assertFalse(ok);
        assertEq(cid.length, 0);
    }

    function test_Read_ResolverWithoutCode() public {
        _point(address(0xBEEF));
        (bool ok,) = v.read();
        assertFalse(ok);
    }

    function test_Read_RegistryWithoutCode() public {
        vm.etch(REGISTRY, "");
        (bool ok,) = v.read();
        assertFalse(ok);
    }

    function test_Read_RegistryReverts() public {
        vm.etch(REGISTRY, address(new RevertingRegistry()).code);
        (bool ok,) = v.read();
        assertFalse(ok);
    }

    function test_Read_RegistryDirtyWord() public {
        vm.etch(REGISTRY, address(new DirtyRegistry()).code);
        (bool ok,) = v.read();
        assertFalse(ok);
    }

    function test_Read_EmptyContenthash() public {
        (bool ok,) = v.read();
        assertFalse(ok);
    }

    function test_Read_ResolverReverts() public {
        _point(address(new RevertingResolver()));
        (bool ok,) = v.read();
        assertFalse(ok);
    }

    function test_Read_ResolverBurnsAllGas() public {
        _point(address(new GasBurningResolver()));
        uint256 before = gasleft();
        (bool ok,) = v.read();
        uint256 used = before - gasleft();
        assertFalse(ok);
        assertLt(used, 75_000, "read must be capped near 60,000 gas");
    }

    function test_Read_OversizedReturnRefused() public {
        _point(address(new HugeResolver()));
        uint256 before = gasleft();
        (bool ok,) = v.read();
        assertFalse(ok);
        assertLt(before - gasleft(), 75_000);
    }

    function test_Read_OversizedContenthashRefused() public {
        bytes memory h = hex"e301017012";
        for (uint256 i = 0; i < 160; ++i) {
            h = bytes.concat(h, hex"29");
        }
        _setHash(h);
        (bool ok,) = v.read();
        assertFalse(ok);
    }

    function test_Read_MalformedAbi() public {
        RawResolver raw = new RawResolver();
        _point(address(raw));
        // too short
        raw.setRaw(hex"0000");
        (bool ok,) = v.read();
        assertFalse(ok);
        // wrong offset
        raw.setRaw(abi.encodePacked(uint256(64), uint256(38), bytes.concat(hex"e301", CID_A), bytes26(0)));
        (ok,) = v.read();
        assertFalse(ok);
        // length beyond the returned data
        raw.setRaw(abi.encodePacked(uint256(32), uint256(100), bytes.concat(hex"e301", CID_A), bytes26(0)));
        (ok,) = v.read();
        assertFalse(ok);
        // well-formed raw return is accepted (the path above is exercised, not just reverts)
        raw.setRaw(abi.encodePacked(uint256(32), uint256(38), bytes.concat(hex"e301", CID_A), bytes26(0)));
        bytes memory cid;
        (ok, cid) = v.read();
        assertTrue(ok);
        assertEq(cid, CID_A);
    }

    function test_Read_UnsupportedCodecInResolver() public {
        _setHash(bytes.concat(hex"e501", CID_A)); // ipns
        (bool ok,) = v.read();
        assertFalse(ok);
    }

    function test_Read_LowGasFailsHarmlessly() public {
        _setHash(bytes.concat(hex"e301", CID_A));
        (bool callOk, bytes memory ret) = address(v).staticcall{gas: 50_000}(abi.encodeCall(v.read, ()));
        assertTrue(callOk, "must not revert");
        (bool ok,) = abi.decode(ret, (bool, bytes));
        assertFalse(ok);
        (callOk, ret) = address(v).staticcall{gas: 50_000}(abi.encodeCall(v.gasOk, ()));
        assertFalse(abi.decode(ret, (bool)));
    }

    function test_Read_ResolveVersionCidIsPublicView() public {
        _setHash(bytes.concat(hex"e301", CID_A));
        assertEq(v.resolveVersionCid(), CID_A);
    }

    // ---------------------------------------------------------------- saving

    function test_Save_StoresAndEmits() public {
        _setHash(bytes.concat(hex"e301", CID_A));
        vm.expectEmit(true, false, false, true, address(v));
        emit VersionSaved(1, B32_A);
        assertTrue(v.save(1));
        assertEq(v.versionCid(1), B32_A);
        assertEq(v.versionCidBytes(1), CID_A);
        assertEq(v.lastVersionRound(), 1);
        assertEq(v.versionCid(2), "");
    }

    function test_Save_NeverOverwritesHistory() public {
        _setHash(bytes.concat(hex"e301", CID_A));
        assertTrue(v.save(1));
        _setHash(bytes.concat(hex"e301", CID_B));
        assertFalse(v.save(1), "round 1 is write-once");
        assertEq(v.versionCid(1), B32_A);
        assertTrue(v.save(2));
        assertEq(v.versionCid(2), B32_B);
        assertFalse(v.save(1), "older round after a newer one");
        assertEq(v.versionCid(1), B32_A);
    }

    function test_Save_StaleCidNotAttributedToNewRound() public {
        _setHash(bytes.concat(hex"e301", CID_A));
        assertTrue(v.save(1));
        // ENS still shows round 1's site when round 2 is saved.
        assertFalse(v.save(2));
        assertEq(v.versionCid(2), "");
        assertEq(v.lastVersionRound(), 1);
        _setHash(bytes.concat(hex"e301", CID_B));
        assertTrue(v.save(2));
        assertEq(v.versionCid(2), B32_B);
    }

    function test_Save_RoundZeroRefused() public {
        _setHash(bytes.concat(hex"e301", CID_A));
        assertFalse(v.save(0));
    }

    function test_Save_FailuresStoreNothingAndDoNotRevert() public {
        _point(address(new GasBurningResolver()));
        assertFalse(v.save(1));
        _point(address(new RevertingResolver()));
        assertFalse(v.save(1));
        _point(address(0));
        assertFalse(v.save(1));
        assertEq(v.lastVersionRound(), 0);
        assertEq(v.versionCid(1), "");
        // a later successful save still works
        _point(address(resolver));
        _setHash(bytes.concat(hex"e301", CID_A));
        assertTrue(v.save(1));
    }

    function test_Save_NoEventOnFailure() public {
        _point(address(0));
        vm.recordLogs();
        v.save(1);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 0);
    }

    function test_Save_CidV0NormalisedOnSave() public {
        _setHash(hex"e301122029f2d17be6139079dc48696d1f582a8530eb9805b561eda517e22a892c7e3f1f");
        assertTrue(v.save(3));
        assertEq(v.versionCid(3), B32_A);
    }
}
