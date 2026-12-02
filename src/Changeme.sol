// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ChangemeCards} from "./cards/ChangemeCards.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IIntake, IIntakeJobCallbacks, IntakeConfig} from "./intake/IIntake.sol";
import {OrderBody} from "./body/OrderBody.sol";
import {ResultProof} from "./proof/ResultProof.sol";
import {VersionCids} from "./version/VersionCids.sol";

interface IChangemeIMD {
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function approve(address spender, uint256 amount) external returns (bool);
}

/// @title Changeme round engine
/// @notice Unowned, immutable front end for message rounds and Intake website builds.
contract Changeme is ChangemeCards, ReentrancyGuard, IIntakeJobCallbacks, VersionCids {
    uint256 public constant TIMEOUT = 1 days;
    IIntake public constant INTAKE = IIntake(IntakeConfig.INTAKE);
    IChangemeIMD public constant IMD = IChangemeIMD(IntakeConfig.IMD);

    struct Round {
        string[] messages;
        address[] authors;
        mapping(address => bool) submitted;
        uint256 contributed;
        bytes32 requestId;
        bytes32 resultHash;
        uint64 orderedAt;
        uint64 failedAt;
        bool pending;
        bool failed;
        bool succeeded;
        // Set by the first callback for the current request; later duplicates are ignored.
        bool answered;
        uint8 failStatus;
        uint8 uriLength;
        uint64 proofRecoveryAt;
        bytes32[4] uriWords;
        bytes32 failReason;
    }
    mapping(uint256 => Round) private _rounds;
    mapping(bytes32 => uint256) public requestRound;
    mapping(uint256 => bytes) private _originalParent;
    // Pack active and last-successful rounds so callbacks need one cursor write.
    uint256 private _roundCursor = 1;

    event MessageAdded(
        uint256 indexed round, uint256 indexed slot, address indexed author, string message, uint256 paid
    );
    event BuildOrdered(uint256 indexed round, bytes32 indexed requestId, uint256 amount, bytes parent);
    event BuildResult(uint256 indexed round, bytes32 indexed requestId, bytes32 resultHash, string uri);
    event BuildFailed(uint256 indexed round, bytes32 indexed requestId, uint8 status, bytes32 reason, uint64 failedAt);
    event BuildSkipped(uint256 indexed round);
    event Saved(uint256 indexed round, bool versionStored);

    error BuildRunning();
    error RoundFull();
    error AlreadySubmitted();
    error InvalidProof();
    error UnexpectedProof();
    error ProofRecoveryUnavailable();
    error UnknownRequestId();
    error IntakeRequestIncomplete();
    error NotIntake();
    error NotFailed();
    error RoundFailed();
    error TooEarly();
    error MissingMessages();
    error TransferFailed();
    error RetryPriceZero();
    error DuplicateRequestId();
    error InvalidRequestId();
    error InvalidServiceResponse();
    error InvalidSlot();

    constructor() {}

    function currentRound() public view returns (uint256) {
        return uint128(_roundCursor);
    }

    function lastSuccessfulRound() public view returns (uint256) {
        return uint128(_roundCursor >> 128);
    }

    function add(string calldata message, bool push, bytes calldata proof) external nonReentrant {
        uint256 round = currentRound();
        Round storage r = _rounds[round];
        if (r.pending) revert BuildRunning();
        if (r.failed) revert RoundFailed();
        uint256 slot = r.messages.length + 1;
        if (slot > 5) revert RoundFull();
        if (r.submitted[msg.sender]) revert AlreadySubmitted();
        OrderBody.validateMessage(message);
        bool order = slot == 5 || push;
        uint256 previous = lastSuccessfulRound();
        if (order && proof.length > ResultProof.MAX_PROOF_BYTES) revert ResultProof.ProofTooLarge(proof.length);
        if (proof.length != 0 && previous == 0) revert UnexpectedProof();
        if (!order && proof.length != 0) revert InvalidProof();
        _collectMessage(round, r, slot, message, previous != 0);
        if (order) {
            bytes memory parent;
            if (previous != 0) {
                if (proof.length == 0) revert InvalidProof();
                parent = ResultProof.verifyAndExtract(proof, _rounds[previous].resultHash);
            }
            _order(round, parent, false);
        } else if (previous != 0) {
            r.proofRecoveryAt = uint64(block.timestamp + TIMEOUT);
        }
    }

    function _collectMessage(uint256 round, Round storage r, uint256 slot, string calldata message, bool hasSuccess)
        private
    {
        uint256 price = _price(hasSuccess ? IntakeConfig.ACTION_JOB_CONTINUE : IntakeConfig.ACTION_JOB_OPEN);
        if (price == 0) revert RetryPriceZero();
        uint256 due = price / 5 + (price % 5 == 0 ? 0 : 1);
        _take(due);
        r.contributed += due;
        r.submitted[msg.sender] = true;
        r.messages.push(message);
        r.authors.push(msg.sender);
        _mintCard(msg.sender, round, slot, message);
        emit MessageAdded(round, slot, msg.sender, message, due);
    }

    /// @notice A contributor can order the collected messages if the previous proof does not parse.
    /// @dev `proof` must still be the raw result.json whose keccak-256 is the last success's
    /// resultHash. The parent is the 36-byte string value starting at offset `at` (at least 9),
    /// framed as a member value (`":"<id>"`). If the proof has any compact `"jobId":"` member, the
    /// value must be one of those. Any failed binding reverts `InvalidProof`. Normal proof-based orders stay available until this call succeeds. The
    /// caller covers only the missing portion of the initial price. This sets the round's
    /// original order.
    function recoverProof(bytes calldata proof, uint256 at) external nonReentrant {
        uint256 round = currentRound();
        Round storage r = _rounds[round];
        uint256 availableAt = proofRecoveryAt();
        if (availableAt == 0 || !r.submitted[msg.sender]) revert ProofRecoveryUnavailable();
        if (block.timestamp < availableAt) revert TooEarly();
        bytes32 expected = _rounds[lastSuccessfulRound()].resultHash;
        bytes memory parent;
        bool ok;
        assembly ("memory-safe") {
            parent := mload(0x40)
            let len := proof.length
            calldatacopy(parent, proof.offset, len)
            let p := add(proof.offset, at)
            // 9 <= at and at + 37 <= length (at < length, so the sum cannot wrap), the bytes hash
            // to the stored result, and the value is framed as `":"<36 bytes>"`.
            ok := and(and(gt(at, 8), lt(at, len)), iszero(gt(add(at, 37), len)))
            ok := and(ok, eq(keccak256(parent, len), expected))
            ok := and(ok, eq(shr(232, calldataload(sub(p, 3))), 0x223a22))
            ok := and(ok, eq(shr(248, calldataload(add(p, 36))), 0x22))
            // A value that is not a `"jobId":"` member is refused when the proof has any.
            if and(ok, iszero(eq(shr(184, calldataload(sub(p, 9))), 0x226a6f624964223a22))) {
                for { let q := proof.offset } iszero(gt(add(q, 9), add(proof.offset, len))) { q := add(q, 1) } {
                    if eq(shr(184, calldataload(q)), 0x226a6f624964223a22) {
                        ok := 0
                        break
                    }
                }
            }
            mstore(parent, 36)
            calldatacopy(add(parent, 32), p, 36)
            mstore(0x40, add(parent, 68))
        }
        if (!ok) revert InvalidProof();
        _order(round, parent, false);
    }

    function proofRecoveryAt() public view returns (uint256) {
        Round storage r = _rounds[currentRound()];
        return r.requestId == bytes32(0) ? r.proofRecoveryAt : 0;
    }

    function retry(bytes calldata parent) external nonReentrant {
        uint256 round = currentRound();
        Round storage r = _rounds[round];
        _recordTimeout(round, r);
        if (!r.failed) revert NotFailed();
        if (parent.length != 0 && parent.length != 36) revert OrderBody.InvalidParent();
        bytes memory retryParent = parent;
        if (parent.length == 0) retryParent = _originalParent[round];
        _order(round, retryParent, true);
    }

    function skip() external nonReentrant {
        uint256 round = currentRound();
        Round storage r = _rounds[round];
        _recordTimeout(round, r);
        if (!r.failed) revert NotFailed();
        if (block.timestamp < uint256(r.failedAt) + TIMEOUT) revert TooEarly();
        r.failed = false;
        emit BuildSkipped(round);
        r.requestId = bytes32(0);
        _roundCursor = (uint256(lastSuccessfulRound()) << 128) | (round + 1);
    }

    function save() external nonReentrant returns (bool stored) {
        uint256 round = lastSuccessfulRound();
        if (round != 0) stored = _saveVersionCid(round);
        emit Saved(round, stored);
    }

    function onResult(bytes32 requestId, bytes32 resultHash, string calldata uri) external override {
        if (msg.sender != address(INTAKE)) revert NotIntake();
        if (_reentrancyGuardEntered()) revert ReentrancyGuardReentrantCall();
        uint256 round = requestRound[requestId];
        if (round == 0) revert UnknownRequestId();
        Round storage r = _rounds[round];
        if (r.requestId != requestId || r.answered) return;
        // Intake marks its request completed before dispatch. Check that the supplied live ID
        // has reached that state before accepting the success arguments.
        (,,, bool completed) = INTAKE.requests(requestId);
        if (!completed) revert IntakeRequestIncomplete();
        r.answered = true;
        r.resultHash = resultHash;
        string memory clippedUri = _cut(uri);
        _storeUri(r, bytes(clippedUri));
        if (resultHash == bytes32(0)) {
            _fail(r, IntakeConfig.STATUS_FAILED, bytes32(0));
            emit BuildFailed(round, requestId, IntakeConfig.STATUS_FAILED, bytes32(0), r.failedAt);
        } else {
            r.pending = false;
            r.failed = false;
            r.succeeded = true;
            r.failedAt = 0;
            r.failStatus = 0;
            _roundCursor = (round << 128) | (round + 1);
            emit BuildResult(round, requestId, resultHash, clippedUri);
        }
    }

    function onFailure(bytes32 requestId, uint8 status, bytes32 reason, uint16, uint16, bytes calldata)
        external
        override
    {
        if (msg.sender != address(INTAKE)) revert NotIntake();
        if (_reentrancyGuardEntered()) revert ReentrancyGuardReentrantCall();
        uint256 round = requestRound[requestId];
        if (round == 0) revert UnknownRequestId();
        Round storage r = _rounds[round];
        if (r.requestId != requestId || r.answered) return;
        r.answered = true;
        _fail(r, status, reason);
        emit BuildFailed(round, requestId, status, reason, r.failedAt);
    }

    /// @dev Marks the round failed. A late failure after a timeout keeps the timeout's clock for skip.
    function _fail(Round storage r, uint8 status, bytes32 reason) private {
        if (!r.failed) r.failedAt = uint64(_hasTimedOut(r) ? uint256(r.orderedAt) + TIMEOUT : block.timestamp);
        r.pending = false;
        r.failed = true;
        r.failStatus = status;
        r.failReason = reason;
    }

    function markTimedOut() external nonReentrant {
        uint256 round = currentRound();
        Round storage r = _rounds[round];
        if (!_recordTimeout(round, r)) revert TooEarly();
    }

    function _hasTimedOut(Round storage r) private view returns (bool) {
        return r.pending && block.timestamp >= uint256(r.orderedAt) + TIMEOUT;
    }

    function _recordTimeout(uint256 round, Round storage r) private returns (bool) {
        if (!_hasTimedOut(r)) return false;
        _fail(r, IntakeConfig.STATUS_FAILED, bytes32(0));
        emit BuildFailed(round, r.requestId, IntakeConfig.STATUS_FAILED, bytes32(0), r.failedAt);
        return true;
    }

    function _order(uint256 round, bytes memory parent, bool isRetry) private {
        Round storage r = _rounds[round];
        (bytes32 action, bytes memory body) = OrderBody.encode(round, r.messages, lastSuccessfulRound() != 0, parent);
        uint256 price = _price(action);
        if (price == 0) revert RetryPriceZero();
        if (isRetry) _take(price);
        else if (r.contributed < price) _take(price - r.contributed);
        if (
            _serviceCall(address(IMD), abi.encodeCall(IMD.approve, (address(INTAKE), price)), false)
                != bytes32(uint256(1))
        ) {
            revert TransferFailed();
        }
        _saveVersionCid(lastSuccessfulRound());
        bytes4 okSelector = IIntakeJobCallbacks.onResult.selector;
        bytes32 id = _serviceCall(
            address(INTAKE),
            abi.encodeCall(
                INTAKE.requestWithFailure,
                (
                    action,
                    body,
                    IIntake.Callback(address(this), okSelector),
                    IIntakeJobCallbacks.onFailure.selector,
                    address(IMD),
                    price
                )
            ),
            false
        );
        if (id == bytes32(0)) revert InvalidRequestId();
        if (knownRequest(id)) revert DuplicateRequestId();
        r.requestId = id;
        r.orderedAt = uint64(block.timestamp);
        r.pending = true;
        r.failed = false;
        r.answered = false;
        if (isRetry) {
            r.failedAt = 0;
            r.failStatus = 0;
            r.failReason = 0;
            r.uriLength = 0;
        } else if (parent.length != 0) {
            _originalParent[round] = parent;
        }
        requestRound[id] = round;
        emit BuildOrdered(round, id, price, parent);
    }

    function _take(uint256 amount) private {
        if (amount == 0) return;
        bytes memory input = abi.encodeCall(IMD.transferFrom, (msg.sender, address(this), amount));
        if (_serviceCall(address(IMD), input, false) != bytes32(uint256(1))) revert TransferFailed();
    }

    function _price(bytes32 action) private returns (uint256) {
        return uint256(_serviceCall(address(INTAKE), abi.encodeCall(INTAKE.priceOf, (action, address(IMD))), true));
    }

    /// @dev These fixed services return one word. Preserve small errors without copying larger responses.
    function _serviceCall(address target, bytes memory input, bool readOnly) private returns (bytes32 word) {
        bool ok;
        uint256 size;
        assembly ("memory-safe") {
            switch readOnly
            case 0 { ok := call(gas(), target, 0, add(input, 32), mload(input), 0, 32) }
            default { ok := staticcall(gas(), target, add(input, 32), mload(input), 0, 32) }
            size := returndatasize()
            if and(iszero(ok), iszero(gt(size, 256))) {
                let ptr := mload(0x40)
                returndatacopy(ptr, 0, size)
                revert(ptr, size)
            }
            word := mload(0)
        }
        if (!ok || size != 32) revert InvalidServiceResponse();
    }

    function _cut(string calldata value) private pure returns (string memory) {
        bytes calldata b = bytes(value);
        uint256 n = b.length > 128 ? 128 : b.length;
        return string(b[:n]);
    }

    /// @dev Pack the length with round state. Up to four storage writes hold the URI itself.
    function _storeUri(Round storage r, bytes memory uri) private {
        r.uriLength = uint8(uri.length);
        for (uint256 offset; offset < uri.length; offset += 32) {
            bytes32 word;
            assembly ("memory-safe") {
                word := mload(add(add(uri, 32), offset))
            }
            r.uriWords[offset / 32] = word;
        }
    }

    function _readUri(Round storage r) private view returns (string memory) {
        uint256 length = r.uriLength;
        bytes memory uri = new bytes(length);
        for (uint256 offset; offset < length; offset += 32) {
            bytes32 word = r.uriWords[offset / 32];
            assembly ("memory-safe") {
                mstore(add(add(uri, 32), offset), word)
            }
        }
        return string(uri);
    }

    function roundCid(uint256 round) public view override returns (string memory) {
        return versionCid(round);
    }

    function roundRequestId(uint256 round) external view returns (bytes32) {
        return _rounds[round].requestId;
    }

    function knownRequest(bytes32 requestId) public view returns (bool) {
        return requestRound[requestId] != 0;
    }

    function originalParent(uint256 round) external view returns (bytes memory) {
        return _originalParent[round];
    }

    function roundInfo(uint256 round)
        external
        view
        returns (
            uint256 count,
            uint256 contributed,
            bytes32 requestId,
            bytes32 resultHash,
            uint256 orderedAt,
            uint256 failedAt,
            bool pending,
            bool failed,
            bool succeeded,
            string memory uri
        )
    {
        Round storage r = _rounds[round];
        bool timedOut = _hasTimedOut(r);
        return (
            r.messages.length,
            r.contributed,
            r.requestId,
            r.resultHash,
            r.orderedAt,
            timedOut ? uint256(r.orderedAt) + TIMEOUT : r.failedAt,
            r.pending && !timedOut,
            r.failed || timedOut,
            r.succeeded,
            _readUri(r)
        );
    }

    /// @notice Status and reason of the current attempt's failure, if any.
    function roundFailure(uint256 round) external view returns (uint8 status, bytes32 reason, bool answered) {
        Round storage r = _rounds[round];
        if (_hasTimedOut(r)) return (IntakeConfig.STATUS_FAILED, bytes32(0), false);
        return (r.failStatus, r.failReason, r.answered);
    }

    /// @notice Read a message by its one-based slot from MessageAdded or card metadata.
    function messageAt(uint256 round, uint256 slot) external view returns (address author, string memory message) {
        Round storage r = _rounds[round];
        if (slot == 0 || slot > r.messages.length) revert InvalidSlot();
        return (r.authors[slot - 1], r.messages[slot - 1]);
    }
}
