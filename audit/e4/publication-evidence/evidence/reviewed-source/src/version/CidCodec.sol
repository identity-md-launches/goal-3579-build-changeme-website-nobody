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
    /// @dev Longest contenthash accepted (a sha2-512 CIDv1 needs 2 + 1 + 1 + 1 + 1 + 64 = 70 bytes).
    uint256 internal constant MAX_CONTENTHASH = 128;
    /// @dev Multiformats unsigned-varint is limited to 9 bytes (63 bits).
    uint256 internal constant MAX_VARINT_BYTES = 9;

    /// @notice Reads one minimal unsigned LEB128 varint from `data` at `pos`.
    /// @return ok    false if truncated, longer than 9 bytes, or not minimally encoded
    /// @return value the decoded value
    /// @return next  the index just past the varint
    function readVarint(bytes memory data, uint256 pos) internal pure returns (bool ok, uint256 value, uint256 next) {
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

    /// @notice Decodes an ENS contenthash into canonical binary CIDv1 (dag-pb).
    /// @dev Every accepted prefix has a fixed minimal varint encoding. Match the bytes and
    ///      exact input length before copying so truncated and overlong encodings fail.
    function decodeContenthash(bytes memory ch) internal pure returns (bool ok, bytes memory cid) {
        uint256 length = ch.length;
        if (length < 36 || length > 70) return (false, cid);
        bytes8 prefix;
        assembly ("memory-safe") {
            prefix := mload(add(ch, 32))
        }

        // e301 is the IPFS namespace; 0170 is CIDv1 dag-pb. Remaining bytes specify the hash.
        if (length == 36 && bytes4(prefix) == hex"e3011220") {
            cid = new bytes(36);
            assembly ("memory-safe") {
                mstore(add(cid, 32), shl(224, 0x01701220))
                mcopy(add(cid, 36), add(ch, 36), 32)
            }
            return (true, cid);
        }

        bool supported = (length == 38 && (bytes6(prefix) == hex"e30101701220" || bytes6(prefix) == hex"e30101701e20"))
            || (length == 40 && prefix == hex"e3010170a0e40220")
            || (length == 70 && bytes6(prefix) == hex"e30101701340");
        if (!supported) return (false, cid);

        // Skip the namespace while preserving the original canonical CID bytes.
        uint256 cidLength = length - 2;
        cid = new bytes(cidLength);
        assembly ("memory-safe") {
            mcopy(add(cid, 32), add(ch, 34), cidLength)
        }
        return (true, cid);
    }

    /// @notice Multibase base32 (lowercase, unpadded) string of binary CID bytes; "" for empty input.
    function toBase32(bytes memory cid) internal pure returns (string memory) {
        // A memory byte array's length fits within the EVM's 64-bit allocation limit.
        unchecked {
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
}
