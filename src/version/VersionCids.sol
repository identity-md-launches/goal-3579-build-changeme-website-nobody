// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {CidCodec} from "./CidCodec.sol";

/// @title VersionCids
/// @notice Reads the ENS contenthash of made-by-chat.identitymd.eth on Ethereum mainnet and stores
///         it, decoded to a CID, as the version of the last successfully built round.
/// @dev Inherited by the round engine (the one `Changeme` contract); nothing is deployed separately.
///      The whole external resolution (registry lookup, resolver call, return-data checks and CID
///      decoding) runs inside one self-`staticcall` capped at `VERSION_READ_GAS` (60,000). Any
///      missing resolver, revert, malformed or oversized return, unsupported CID, or gas exhaustion
///      yields "no CID" and never reverts the caller. See docs/VERSIONS.md.
abstract contract VersionCids {
    /// @notice ENS registry (with fallback) on mainnet, the same address on every ENS deployment.
    address public constant ENS_REGISTRY = 0x00000000000C2E074eC69A0dFb2997BA6C7d2e1e;
    /// @notice namehash("made-by-chat.identitymd.eth").
    bytes32 public constant VERSION_NODE = 0xc6b13660620ed6a877c2494c7be2cdfdd507666f344d3c004656e51cb7fe5fc8;
    /// @notice Gas cap of the complete resolution/read operation.
    uint256 public constant VERSION_READ_GAS = 60_000;
    /// @dev Largest resolver return accepted: offset + length words + up to 192 bytes of payload.
    uint256 internal constant MAX_RETURN = 256;
    /// @dev Gas the caller must hold so that the self-call really receives VERSION_READ_GAS
    ///      (EIP-150 keeps 1/64 back) plus the call's own overhead.
    uint256 internal constant VERSION_GAS_NEEDED = VERSION_READ_GAS + VERSION_READ_GAS / 63 + 5_000;

    bytes4 private constant RESOLVER_SELECTOR = 0x0178b8bf; // resolver(bytes32)
    bytes4 private constant CONTENTHASH_SELECTOR = 0xbc1c58d1; // contenthash(bytes32)

    /// @dev round => binary CIDv1 (empty while the round has none). Written once per round.
    mapping(uint256 => bytes) private _versionCid;
    /// @notice Highest round that has a stored version (0 = none yet).
    uint256 public lastVersionRound;
    /// @dev keccak256 of the CID stored for `lastVersionRound`.
    bytes32 private _lastVersionHash;

    /// @notice A version CID was stored for `round`.
    event VersionSaved(uint256 indexed round, string cid);

    // ------------------------------------------------------------------ reading

    /// @notice Resolves and decodes the current contenthash; empty when there is no usable CID.
    /// @dev Public reads use the same hard gas cap as saves.
    function resolveVersionCid() external view returns (bytes memory cid) {
        if (msg.sender != address(this)) {
            (, cid) = _readVersionCid();
            return cid;
        }
        bytes memory ch = _fetchContenthash();
        if (ch.length == 0) return cid;
        (bool ok, bytes memory decoded) = CidCodec.decodeContenthash(ch);
        if (ok) cid = decoded;
    }

    /// @dev Unbounded body of the read; only ever executed inside the capped self-call.
    function _fetchContenthash() private view returns (bytes memory ch) {
        address registry = ENS_REGISTRY;
        bytes32 node = VERSION_NODE;
        bytes4 rsel = RESOLVER_SELECTOR;
        bytes4 csel = CONTENTHASH_SELECTOR;
        uint256 maxReturn = MAX_RETURN;
        uint256 maxLen = CidCodec.MAX_CONTENTHASH;
        assembly ("memory-safe") {
            ch := 0x60 // empty bytes
            let p := mload(0x40)
            mstore(p, rsel)
            mstore(add(p, 4), node)
            // resolver(node): exactly one clean address word, with code.
            let ok := staticcall(gas(), registry, p, 36, 0, 0)
            let resolver := 0
            if and(ok, eq(returndatasize(), 32)) {
                returndatacopy(p, 0, 32)
                resolver := mload(p)
                if shr(160, resolver) { resolver := 0 }
            }
            if and(iszero(iszero(resolver)), gt(extcodesize(resolver), 0)) {
                mstore(p, csel)
                mstore(add(p, 4), node)
                ok := staticcall(gas(), resolver, p, 36, 0, 0)
                let rds := returndatasize()
                // Size is checked before anything is copied: oversized returns are never loaded.
                if and(ok, and(iszero(lt(rds, 64)), iszero(gt(rds, maxReturn)))) {
                    returndatacopy(p, 0, rds)
                    let len := mload(add(p, 32))
                    if and(eq(mload(p), 32), and(iszero(gt(len, maxLen)), iszero(gt(add(64, len), rds)))) {
                        // Reuse the copied buffer as a `bytes` value: [len][data].
                        ch := add(p, 32)
                        mstore(0x40, add(ch, and(add(add(len, 32), 31), not(31))))
                    }
                }
            }
        }
    }

    /// @notice Runs the complete resolution under VERSION_READ_GAS. Never reverts.
    /// @return ok  true when a supported CID was read
    /// @return cid binary CIDv1 bytes
    function _readVersionCid() internal view returns (bool ok, bytes memory cid) {
        if (gasleft() < VERSION_GAS_NEEDED) return (false, cid);
        bytes memory ret;
        (ok, ret) = address(this).staticcall{gas: VERSION_READ_GAS}(abi.encodeCall(this.resolveVersionCid, ()));
        // Our own function returns abi.encode(bytes) of at most 70 bytes: 64 + 96 = 160.
        if (!ok || ret.length < 64 || ret.length > 160) return (false, cid);
        cid = abi.decode(ret, (bytes));
        ok = cid.length != 0;
    }

    /// @notice True when the caller holds enough gas for a full, uncut read.
    function _versionGasAvailable() internal view returns (bool) {
        return gasleft() >= VERSION_GAS_NEEDED;
    }

    // ------------------------------------------------------------------ saving

    /// @notice Stores the current contenthash as the version of `round`, the last built round.
    /// @dev Used when ordering (must never block the order) and by save(). Never reverts. Stores
    ///      nothing when: `round` is 0; `round` already has a version or is older than the latest
    ///      stored one (a history entry is never replaced by later content); the read fails; or the
    ///      CID equals the one stored for the previous version (ENS not yet updated for `round`).
    /// @return saved true when a CID was stored for `round`
    function _saveVersionCid(uint256 round) internal returns (bool saved) {
        if (round == 0 || round <= lastVersionRound) return false;
        (bool ok, bytes memory cid) = _readVersionCid();
        if (!ok) return false;
        bytes32 h = keccak256(cid);
        if (h == _lastVersionHash) return false;
        _versionCid[round] = cid;
        lastVersionRound = round;
        _lastVersionHash = h;
        emit VersionSaved(round, CidCodec.toBase32(cid));
        return true;
    }

    // ------------------------------------------------------------------ views

    /// @notice Version CID of `round` as a base32 CIDv1 string ("b..."), or "" if none. Never reverts.
    /// @dev The engine's `roundCid(round)` (cards layer hook) can return this directly.
    function versionCid(uint256 round) public view returns (string memory) {
        return CidCodec.toBase32(_versionCid[round]);
    }

    /// @notice Binary CIDv1 stored for `round` (empty if none).
    function versionCidBytes(uint256 round) public view returns (bytes memory) {
        return _versionCid[round];
    }
}
