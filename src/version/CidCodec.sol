// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @title CidCodec
/// @notice Decodes an ENSIP-7 contenthash (multicodec namespace + CID) into canonical binary CIDv1
///         bytes, and renders binary CIDv1 as the multibase base32 string ("b" + RFC 4648 lowercase,
///         no padding) used in `ipfs://{CID}/...` URLs.
/// @dev All functions are `internal`, so they are inlined into the one contract that uses them:
///      no externally linked library is deployed. Nothing here reverts on malformed input; decoding
///      reports failure with `ok == false`.
library CidCodec {
    /// @dev multicodec `ipfs` namespace (0xe3, varint 0xe3 0x01).
    uint256 internal constant IPFS_NS = 0xe3;
    /// @dev multicodec `dag-pb`: the only content codec accepted (a site directory with `cards/`).
    uint256 internal constant DAG_PB = 0x70;
    /// @dev multihash functions accepted, with their required digest lengths.
    uint256 internal constant SHA2_256 = 0x12; // 32 bytes
    uint256 internal constant SHA2_512 = 0x13; // 64 bytes
    uint256 internal constant BLAKE3 = 0x1e; // 32 bytes
    uint256 internal constant BLAKE2B_256 = 0xb220; // 32 bytes
    /// @dev Longest contenthash accepted (a sha2-512 CIDv1 needs 2 + 1 + 1 + 1 + 1 + 64 = 70 bytes).
    uint256 internal constant MAX_CONTENTHASH = 128;
    /// @dev Multiformats unsigned-varint is limited to 9 bytes (63 bits).
    uint256 internal constant MAX_VARINT_BYTES = 9;

    /// @notice Reads one minimal unsigned LEB128 varint from `data` at `pos`.
    /// @return ok    false if truncated, longer than 9 bytes, or not minimally encoded
    /// @return value the decoded value
    /// @return next  the index just past the varint
    function readVarint(bytes memory data, uint256 pos)
        internal
        pure
        returns (bool ok, uint256 value, uint256 next)
    {
        uint256 len = data.length;
        for (uint256 i = 0; i < MAX_VARINT_BYTES; ++i) {
            if (pos + i >= len) return (false, 0, pos);
            uint256 b = uint8(data[pos + i]);
            value |= (b & 0x7f) << (7 * i);
            if (b & 0x80 == 0) {
                // Minimal encoding: a multi-byte varint may not end in a zero group.
                if (i > 0 && b == 0) return (false, 0, pos);
                return (true, value, pos + i + 1);
            }
        }
        return (false, 0, pos);
    }

    function _digestLength(uint256 fn) private pure returns (uint256) {
        if (fn == SHA2_256 || fn == BLAKE3 || fn == BLAKE2B_256) return 32;
        if (fn == SHA2_512) return 64;
        return 0;
    }

    /// @notice Decodes an ENS contenthash into canonical binary CIDv1 (dag-pb).
    /// @dev Accepts `0xe301` followed by either a CIDv1 (`0x01 0x70 <multihash>`) or, leniently, a
    ///      bare CIDv0 multihash (`0x12 0x20 <32 bytes>`), which is normalised to CIDv1 dag-pb. The
    ///      multihash must use an accepted function, its exact digest length, and end the input.
    /// @return ok  false for anything unsupported or malformed
    /// @return cid binary CIDv1 bytes (version, codec, multihash), empty when `ok` is false
    function decodeContenthash(bytes memory ch) internal pure returns (bool ok, bytes memory cid) {
        uint256 len = ch.length;
        if (len == 0 || len > MAX_CONTENTHASH) return (false, cid);
        (bool v, uint256 ns, uint256 i) = readVarint(ch, 0);
        if (!v || ns != IPFS_NS) return (false, cid);

        // CIDv0 form: sha2-256 multihash only.
        if (len - i == 34 && uint8(ch[i]) == 0x12 && uint8(ch[i + 1]) == 0x20) {
            cid = new bytes(36);
            cid[0] = 0x01;
            cid[1] = 0x70;
            for (uint256 k = 0; k < 34; ++k) {
                cid[k + 2] = ch[i + k];
            }
            return (true, cid);
        }

        uint256 start = i;
        uint256 x;
        (v, x, i) = readVarint(ch, i);
        if (!v || x != 1) return (false, cid); // CID version
        (v, x, i) = readVarint(ch, i);
        if (!v || x != DAG_PB) return (false, cid); // content multicodec
        (v, x, i) = readVarint(ch, i);
        if (!v) return (false, cid);
        uint256 want = _digestLength(x); // multihash function
        if (want == 0) return (false, cid);
        (v, x, i) = readVarint(ch, i);
        if (!v || x != want || len - i != want) return (false, cid); // digest length, exact end

        uint256 n = len - start;
        cid = new bytes(n);
        for (uint256 k = 0; k < n; ++k) {
            cid[k] = ch[start + k];
        }
        return (true, cid);
    }

    /// @notice Multibase base32 (lowercase, unpadded) string of binary CID bytes; "" for empty input.
    function toBase32(bytes memory cid) internal pure returns (string memory) {
        uint256 len = cid.length;
        if (len == 0) return "";
        bytes memory alphabet = "abcdefghijklmnopqrstuvwxyz234567";
        bytes memory out = new bytes(1 + (len * 8 + 4) / 5);
        out[0] = "b";
        uint256 o = 1;
        uint256 buffer;
        uint256 bits;
        for (uint256 i = 0; i < len; ++i) {
            buffer = (buffer << 8) | uint8(cid[i]);
            bits += 8;
            while (bits >= 5) {
                bits -= 5;
                out[o++] = alphabet[(buffer >> bits) & 31];
            }
            buffer &= (1 << bits) - 1;
        }
        if (bits > 0) out[o++] = alphabet[(buffer << (5 - bits)) & 31];
        return string(out);
    }
}
