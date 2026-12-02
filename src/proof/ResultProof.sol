// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// @title ResultProof
/// @notice Authenticates a raw IMD Intake `result.json` against its stored keccak-256
///         `resultHash` and extracts the `jobId` member (a 36-byte UUID string) at any depth.
/// @dev Pure, bounded, and never reserializes: the caller's proof bytes are hashed as given.
///      Meant to run inside `add` when ordering, never inside Intake callbacks.
///      Bounds: at most MAX_PROOF_BYTES bytes, at most MAX_DEPTH nested containers.
library ResultProof {
    uint256 internal constant MAX_PROOF_BYTES = 32768;
    uint256 internal constant MAX_DEPTH = 64;
    uint256 internal constant ID_LENGTH = 36;

    error ProofEmpty();
    error ProofTooLarge(uint256 length);
    error ProofHashMismatch(bytes32 expected, bytes32 actual);
    error ZeroResultHash();
    error MalformedJson(uint256 position);
    error TooDeep(uint256 position);
    error JobIdMissing();
    error JobIdInvalid(uint256 position);
    error JobIdConflict(uint256 position);

    // parser states
    uint8 private constant S_VALUE = 0; // expect a value
    uint8 private constant S_AFTER = 1; // after a value: ',' or closer or end
    uint8 private constant S_KEY_OR_END = 2; // just after '{'
    uint8 private constant S_VALUE_OR_END = 3; // just after '['
    uint8 private constant S_KEY = 4; // after ',' in an object

    /// @notice Verify `proof` hashes to `resultHash` and return its single jobId.
    /// @return jobId the 36 raw bytes of the jobId string value (lowercase or uppercase hex UUID).
    function verifyAndExtract(bytes memory proof, bytes32 resultHash) internal pure returns (bytes memory jobId) {
        if (resultHash == bytes32(0)) revert ZeroResultHash();
        if (proof.length == 0) revert ProofEmpty();
        if (proof.length > MAX_PROOF_BYTES) revert ProofTooLarge(proof.length);
        bytes32 actual = keccak256(proof);
        if (actual != resultHash) revert ProofHashMismatch(resultHash, actual);
        return extractJobId(proof);
    }

    /// @notice Parse `json` strictly (RFC 8259) and return the value of every `"jobId"` member,
    ///         which must exist, be a 36-char UUID string, and agree everywhere it appears.
    function extractJobId(bytes memory json) internal pure returns (bytes memory jobId) {
        // The size cap bounds all scanned offsets. Additions are by fixed token widths,
        // and each subtraction is made after recognizing the required delimiter.
        unchecked {
            if (json.length > MAX_PROOF_BYTES) revert ProofTooLarge(json.length);
            uint256 n = json.length;
            uint256 i = 0;
            uint256 depth = 0;
            uint256 kinds = 0; // bit d set => container at depth d+1 is an object
            uint8 state = S_VALUE;
            bool keyIsJobId = false;

            while (true) {
                i = _ws(json, i);
                if (i >= n) {
                    if (state == S_AFTER && depth == 0) break;
                    revert MalformedJson(i);
                }
                bytes1 c = json[i];
                if (state == S_VALUE || state == S_VALUE_OR_END) {
                    if (state == S_VALUE_OR_END && c == "]") {
                        (depth, i, state) = _close(kinds, depth, i, false);
                        continue;
                    }
                    bool wasJobId = keyIsJobId;
                    keyIsJobId = false;
                    if (c == "{" || c == "[") {
                        if (wasJobId) revert JobIdInvalid(i);
                        if (depth >= MAX_DEPTH) revert TooDeep(i);
                        if (c == "{") {
                            kinds |= (1 << depth);
                            state = S_KEY_OR_END;
                        } else {
                            kinds &= ~(1 << depth);
                            state = S_VALUE_OR_END;
                        }
                        depth++;
                        i++;
                        continue;
                    }
                    uint256 start = i;
                    if (c == '"') {
                        i = _string(json, i);
                        if (wasJobId) {
                            // Compare decoded values so escapes cannot hide or fake an ID.
                            bytes memory id = _decode(json, start + 1, i - 1);
                            if (id.length != ID_LENGTH || !_isUuid(id)) revert JobIdInvalid(start);
                            if (jobId.length == 0) {
                                jobId = id;
                            } else if (keccak256(id) != keccak256(jobId)) {
                                revert JobIdConflict(start);
                            }
                        }
                    } else {
                        if (wasJobId) revert JobIdInvalid(start);
                        i = _scalar(json, i);
                    }
                    state = S_AFTER;
                    if (depth == 0) {
                        i = _ws(json, i);
                        if (i != n) revert MalformedJson(i);
                        break;
                    }
                    continue;
                }
                if (state == S_KEY_OR_END || state == S_KEY) {
                    if (state == S_KEY_OR_END && c == "}") {
                        (depth, i, state) = _close(kinds, depth, i, true);
                        continue;
                    }
                    if (c != '"') revert MalformedJson(i);
                    uint256 ks = i;
                    i = _string(json, i);
                    // Semantic key: escaped spellings such as "job\u0049d" are the same member.
                    keyIsJobId = keccak256(_decode(json, ks + 1, i - 1)) == keccak256("jobId");
                    i = _ws(json, i);
                    if (i >= n || json[i] != ":") revert MalformedJson(i);
                    i++;
                    state = S_VALUE;
                    continue;
                }
                // S_AFTER: trailing bytes after the root value are malformed
                if (depth == 0) revert MalformedJson(i);
                bool isObj = (kinds >> (depth - 1)) & 1 == 1;
                if (c == ",") {
                    state = isObj ? S_KEY : S_VALUE;
                    i++;
                } else if (c == (isObj ? bytes1("}") : bytes1("]"))) {
                    (depth, i, state) = _close(kinds, depth, i, isObj);
                } else {
                    revert MalformedJson(i);
                }
            }
            if (jobId.length == 0) revert JobIdMissing();
        }
    }

    function _close(uint256 kinds, uint256 depth, uint256 i, bool isObj)
        private
        pure
        returns (uint256, uint256, uint8)
    {
        unchecked {
            if (depth == 0 || (((kinds >> (depth - 1)) & 1 == 1) != isObj)) revert MalformedJson(i);
            return (depth - 1, i + 1, S_AFTER);
        }
    }

    function _ws(bytes memory b, uint256 i) private pure returns (uint256) {
        unchecked {
            while (i < b.length) {
                bytes1 c = b[i];
                if (c != 0x20 && c != 0x09 && c != 0x0a && c != 0x0d) break;
                i++;
            }
            return i;
        }
    }

    /// @dev `i` at opening quote. Returns the index after the closing quote.
    function _string(bytes memory b, uint256 i) private pure returns (uint256 next) {
        unchecked {
            uint256 n = b.length;
            i++;
            while (true) {
                if (i >= n) revert MalformedJson(i);
                uint8 c = uint8(b[i]);
                if (c == 0x22) return i + 1;
                if (c < 0x20) revert MalformedJson(i);
                if (c == 0x5c) {
                    if (i + 1 >= n) revert MalformedJson(i);
                    bytes1 e = b[i + 1];
                    if (e == "u") {
                        if (i + 5 >= n) revert MalformedJson(i);
                        for (uint256 k = 2; k < 6; k++) {
                            if (!_isHex(b[i + k])) revert MalformedJson(i + k);
                        }
                        i += 6;
                    } else if (
                        e == '"' || e == "\\" || e == "/" || e == "b" || e == "f" || e == "n" || e == "r" || e == "t"
                    ) {
                        i += 2;
                    } else {
                        revert MalformedJson(i);
                    }
                } else {
                    i++;
                }
            }
        }
    }

    function _scalar(bytes memory b, uint256 i) private pure returns (uint256) {
        unchecked {
            bytes1 c = b[i];
            if (c == "t") return _lit(b, i, "true");
            if (c == "f") return _lit(b, i, "false");
            if (c == "n") return _lit(b, i, "null");
            uint256 n = b.length;
            if (c == "-") i++;
            if (i >= n) revert MalformedJson(i);
            if (b[i] == "0") {
                i++;
            } else if (b[i] >= "1" && b[i] <= "9") {
                while (i < n && b[i] >= "0" && b[i] <= "9") i++;
            } else {
                revert MalformedJson(i);
            }
            if (i < n && b[i] == ".") {
                i++;
                uint256 s = i;
                while (i < n && b[i] >= "0" && b[i] <= "9") i++;
                if (i == s) revert MalformedJson(i);
            }
            if (i < n && (b[i] == "e" || b[i] == "E")) {
                i++;
                if (i < n && (b[i] == "+" || b[i] == "-")) i++;
                uint256 s = i;
                while (i < n && b[i] >= "0" && b[i] <= "9") i++;
                if (i == s) revert MalformedJson(i);
            }
            return i;
        }
    }

    function _lit(bytes memory b, uint256 i, bytes memory w) private pure returns (uint256) {
        unchecked {
            if (i + w.length > b.length) revert MalformedJson(i);
            for (uint256 k = 0; k < w.length; k++) {
                if (b[i + k] != w[k]) revert MalformedJson(i + k);
            }
            return i + w.length;
        }
    }

    /// @dev Decode the string content b[s..e) (already validated by `_string`). Returns at most
    ///      ID_LENGTH + 1 bytes: a longer value, or a non-ASCII `\u` escape, yields length 37,
    ///      which matches neither the key "jobId" nor a UUID.
    function _decode(bytes memory b, uint256 s, uint256 e) private pure returns (bytes memory out) {
        out = new bytes(ID_LENGTH + 1);
        assembly ("memory-safe") {
            let src := add(b, 32)
            let k := 0
            for {} and(lt(s, e), lt(k, 37)) {} {
                let c := byte(0, mload(add(src, s)))
                s := add(s, 1)
                if eq(c, 0x5c) {
                    c := byte(0, mload(add(src, s)))
                    s := add(s, 1)
                    switch c
                    case 0x75 {
                        // \uXXXX: hex digits were validated by _string
                        c := 0
                        for { let j := 0 } lt(j, 4) { j := add(j, 1) } {
                            let h := or(byte(0, mload(add(src, add(s, j)))), 0x20)
                            c := add(mul(c, 16), sub(h, sub(0x57, mul(lt(h, 0x3a), 0x27))))
                        }
                        s := add(s, 4)
                        if gt(c, 0x7f) { k := 36 }
                    }
                    case 0x22 {}
                    case 0x2f {}
                    case 0x5c {}
                    // \b \f \n \r \t decode to control characters: never a key or ID byte
                    default { c := 1 }
                }
                mstore8(add(add(out, 32), k), c)
                k := add(k, 1)
            }
            if lt(s, e) { k := 37 }
            mstore(out, k)
        }
    }

    function _isHex(bytes1 c) private pure returns (bool) {
        return (c >= "0" && c <= "9") || (c >= "a" && c <= "f") || (c >= "A" && c <= "F");
    }

    /// @dev 8-4-4-4-12 hex with dashes.
    function _isUuid(bytes memory b) private pure returns (bool) {
        unchecked {
            for (uint256 k = 0; k < ID_LENGTH; k++) {
                bytes1 c = b[k];
                if (k == 8 || k == 13 || k == 18 || k == 23) {
                    if (c != "-") return false;
                } else if (!_isHex(c)) {
                    return false;
                }
            }
            return true;
        }
    }
}
