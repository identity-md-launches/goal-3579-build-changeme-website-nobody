// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {CidCodec} from "../../src/version/CidCodec.sol";

contract CidCodecHarness {
    function decode(bytes memory ch) external pure returns (bool ok, bytes memory cid) {
        return CidCodec.decodeContenthash(ch);
    }

    function b32(bytes memory cid) external pure returns (string memory) {
        return CidCodec.toBase32(cid);
    }

    function varint(bytes memory data, uint256 pos) external pure returns (bool, uint256, uint256) {
        return CidCodec.readVarint(data, pos);
    }
}

/// Reference strings computed independently with Python's base64.b32encode; the first one is the
/// ENSIP-7 example contenthash, the IPFS documentation CID `bafybei...bzdi` decodes to QM_DOC.
contract CidCodecTest is Test {
    CidCodecHarness h;

    bytes constant ENSIP7_CID = hex"0170122029f2d17be6139079dc48696d1f582a8530eb9805b561eda517e22a892c7e3f1f";
    string constant ENSIP7_B32 = "bafybeibj6lixxzqtsb45ysdjnupvqkufgdvzqbnvmhw2kf7cfkesy7r7d4";
    bytes constant DOC_CID = hex"01701220c3c4733ec8affd06cf9e9ff50ffc6bcd2ec85a6170004bb709669c31de94391a";
    string constant DOC_B32 = "bafybeigdyrzt5sfp7udm7hu76uh7y26nf3efuylqabf3oclgtqy55fbzdi";

    function setUp() public {
        h = new CidCodecHarness();
    }

    function _rep(bytes1 b, uint256 n) internal pure returns (bytes memory out) {
        out = new bytes(n);
        for (uint256 i = 0; i < n; ++i) {
            out[i] = b;
        }
    }

    // ---------------------------------------------------------------- supported encodings

    function test_Decode_CidV1Sha256_Ensip7Vector() public view {
        (bool ok, bytes memory cid) = h.decode(bytes.concat(hex"e301", ENSIP7_CID));
        assertTrue(ok);
        assertEq(cid, ENSIP7_CID);
        assertEq(h.b32(cid), ENSIP7_B32);
    }

    function test_Decode_IpfsDocVector() public view {
        (bool ok, bytes memory cid) = h.decode(bytes.concat(hex"e301", DOC_CID));
        assertTrue(ok);
        assertEq(h.b32(cid), DOC_B32);
    }

    function test_Decode_CidV0NormalisedToV1() public view {
        // e301 + bare sha2-256 multihash (CIDv0 form) -> CIDv1 dag-pb with the same digest.
        bytes memory mh = hex"122029f2d17be6139079dc48696d1f582a8530eb9805b561eda517e22a892c7e3f1f";
        (bool ok, bytes memory cid) = h.decode(bytes.concat(hex"e301", mh));
        assertTrue(ok);
        assertEq(cid, ENSIP7_CID);
        assertEq(h.b32(cid), ENSIP7_B32);
    }

    function test_Decode_Blake3() public view {
        bytes memory c = bytes.concat(hex"01701e20", _rep(0xab, 32));
        (bool ok, bytes memory cid) = h.decode(bytes.concat(hex"e301", c));
        assertTrue(ok);
        assertEq(h.b32(cid), "bafyb4iflvov2xk5lvov2xk5lvov2xk5lvov2xk5lvov2xk5lvov2xk5lvm");
    }

    function test_Decode_Sha512() public view {
        bytes memory c = bytes.concat(hex"01701340", _rep(0xcd, 64));
        (bool ok, bytes memory cid) = h.decode(bytes.concat(hex"e301", c));
        assertTrue(ok);
        assertEq(
            h.b32(cid),
            "bafybgqgnzxg43tonzxg43tonzxg43tonzxg43tonzxg43tonzxg43tonzxg43tonzxg43tonzxg43tonzxg43tonzxg43tonzxg43tonzxg42"
        );
    }

    function test_Decode_Blake2b256MultiByteVarint() public view {
        bytes memory c = bytes.concat(hex"0170a0e40220", _rep(0x11, 32));
        (bool ok, bytes memory cid) = h.decode(bytes.concat(hex"e301", c));
        assertTrue(ok);
        assertEq(h.b32(cid), "bafykbzaceairceirceirceirceirceirceirceirceirceirceirceirceirc");
    }

    function test_Base32_Empty() public view {
        assertEq(h.b32(""), "");
    }

    // ---------------------------------------------------------------- invalid varints

    function test_Varint_Truncated() public view {
        (bool ok,,) = h.varint(hex"e3", 0);
        assertFalse(ok);
        (ok,) = h.decode(hex"e3");
        assertFalse(ok);
    }

    function test_Varint_NonMinimal() public view {
        (bool ok,,) = h.varint(hex"8000", 0);
        assertFalse(ok);
        // ipfs-ns written as e3 81 00 (overlong) is refused.
        (ok,) = h.decode(bytes.concat(hex"e38100", ENSIP7_CID));
        assertFalse(ok);
        // CID version 1 written as 81 00.
        (ok,) = h.decode(bytes.concat(hex"e3018100701220", _rep(0x29, 32)));
        assertFalse(ok);
    }

    function test_Varint_TooLong() public view {
        (bool ok,,) = h.varint(hex"ffffffffffffffffff01", 0);
        assertFalse(ok);
        (bool ok9, uint256 v,) = h.varint(hex"ffffffffffffffff7f", 0);
        assertTrue(ok9);
        assertEq(v, (uint256(1) << 63) - 1);
    }

    function test_Varint_TruncatedInsideCid() public view {
        (bool ok,) = h.decode(hex"e30101701280");
        assertFalse(ok);
    }

    // ---------------------------------------------------------------- invalid multicodecs

    function test_Reject_IpnsNamespace() public view {
        (bool ok,) = h.decode(bytes.concat(hex"e501", ENSIP7_CID));
        assertFalse(ok);
    }

    function test_Reject_SwarmNamespace() public view {
        (bool ok,) = h.decode(bytes.concat(hex"e40101fa011b20", _rep(0x01, 32)));
        assertFalse(ok);
    }

    function test_Reject_RawCodec() public view {
        (bool ok,) = h.decode(bytes.concat(hex"e30101551220", _rep(0x29, 32)));
        assertFalse(ok);
    }

    function test_Reject_DagCborCodec() public view {
        (bool ok,) = h.decode(bytes.concat(hex"e30101711220", _rep(0x29, 32)));
        assertFalse(ok);
    }

    function test_Reject_CidVersion2And0() public view {
        (bool ok,) = h.decode(bytes.concat(hex"e30102701220", _rep(0x29, 32)));
        assertFalse(ok);
        (ok,) = h.decode(bytes.concat(hex"e30100701220", _rep(0x29, 32)));
        assertFalse(ok);
    }

    function test_Reject_IdentityAndUnknownHash() public view {
        (bool ok,) = h.decode(bytes.concat(hex"e30101700020", _rep(0x29, 32)));
        assertFalse(ok);
        (ok,) = h.decode(bytes.concat(hex"e30101701120", _rep(0x29, 32)));
        assertFalse(ok);
    }

    function test_Reject_WrongDigestLength() public view {
        (bool ok,) = h.decode(bytes.concat(hex"e30101701210", _rep(0x29, 16)));
        assertFalse(ok);
        (ok,) = h.decode(bytes.concat(hex"e30101701220", _rep(0x29, 31)));
        assertFalse(ok);
        (ok,) = h.decode(bytes.concat(hex"e30101701220", _rep(0x29, 33)));
        assertFalse(ok);
    }

    function test_Reject_EmptyAndOversized() public view {
        (bool ok,) = h.decode("");
        assertFalse(ok);
        (ok,) = h.decode(bytes.concat(hex"e301017012", _rep(0x29, 124)));
        assertFalse(ok);
    }

    /// Arbitrary input never reverts; whatever is accepted is a CIDv1 dag-pb that re-decodes.
    function testFuzz_DecodeNeverReverts(bytes memory ch) public view {
        (bool ok, bytes memory cid) = h.decode(ch);
        if (ok) {
            assertEq(uint8(cid[0]), 1);
            assertEq(uint8(cid[1]), 0x70);
            (bool again, bytes memory cid2) = h.decode(bytes.concat(hex"e301", cid));
            assertTrue(again);
            assertEq(cid2, cid);
        } else {
            assertEq(cid.length, 0);
        }
    }
}
