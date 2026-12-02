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
        string uri;
        bytes32 failReason;
    }
    mapping(uint256 => Round) private _rounds;
    mapping(bytes32 => uint256) public requestRound;
    mapping(bytes32 => bool) public knownRequest;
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
    error UnknownRequestId();
    error NotIntake();
    error NotFailed();
    error TooEarly();
    error MissingMessages();
    error TransferFailed();
    error RetryPriceZero();
    error DuplicateRequestId();
    error InvalidRequestId();
    error InvalidServiceResponse();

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
        if (r.failed) revert NotFailed();
        uint256 slot = r.messages.length + 1;
        if (slot > 5) revert RoundFull();
        if (r.submitted[msg.sender]) revert AlreadySubmitted();
        OrderBody.validateMessage(message);
        bool order = slot == 5 || push;
        if (order && proof.length > ResultProof.MAX_PROOF_BYTES) revert ResultProof.ProofTooLarge(proof.length);
        bytes32 quoteAction =
            lastSuccessfulRound() == 0 ? IntakeConfig.ACTION_JOB_OPEN : IntakeConfig.ACTION_JOB_CONTINUE;
        uint256 price = _price(quoteAction);
        if (price == 0) revert RetryPriceZero();
        uint256 due = price / 5 + (price % 5 == 0 ? 0 : 1);
        _take(due);
        r.contributed += due;
        r.submitted[msg.sender] = true;
        r.messages.push(message);
        r.authors.push(msg.sender);
        _mintCard(msg.sender, round, slot, message);
        emit MessageAdded(round, slot, msg.sender, message, due);
        if (order) {
            _order(round, proof, new bytes(0), false);
        } else if (proof.length != 0) {
            revert InvalidProof();
        }
    }

    function retry(bytes calldata parent) external nonReentrant {
        uint256 round = currentRound();
        Round storage r = _rounds[round];
        _recordTimeout(round, r);
        if (!r.failed) revert NotFailed();
        if (parent.length != 0 && parent.length != 36) revert OrderBody.InvalidParent();
        bytes memory retryParent = parent;
        if (parent.length == 0) retryParent = _originalParent[round];
        _order(round, bytes(""), retryParent, true);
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
        if (!knownRequest[requestId]) revert UnknownRequestId();
        uint256 round = requestRound[requestId];
        Round storage r = _rounds[round];
        if (r.requestId != requestId || r.answered) return;
        r.answered = true;
        r.resultHash = resultHash;
        string memory clippedUri = _cut(uri);
        r.uri = clippedUri;
        if (resultHash == bytes32(0)) {
            _fail(r, IntakeConfig.STATUS_FAILED, bytes32(0));
            emit BuildFailed(round, requestId, IntakeConfig.STATUS_FAILED, bytes32(0), r.failedAt);
        } else {
            r.pending = false;
            r.failed = false;
            r.succeeded = true;
            uint256 next = currentRound();
            _roundCursor = (round << 128) | (round == next ? next + 1 : next);
            emit BuildResult(round, requestId, resultHash, clippedUri);
        }
    }

    function onFailure(bytes32 requestId, uint8 status, bytes32 reason, uint16, uint16, bytes calldata)
        external
        override
    {
        if (msg.sender != address(INTAKE)) revert NotIntake();
        if (_reentrancyGuardEntered()) revert ReentrancyGuardReentrantCall();
        if (!knownRequest[requestId]) revert UnknownRequestId();
        uint256 round = requestRound[requestId];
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

    function _order(uint256 round, bytes memory proof, bytes memory parent, bool isRetry) private {
        Round storage r = _rounds[round];
        if (proof.length != 0) {
            bytes32 proofHash = lastSuccessfulRound() == 0 ? r.resultHash : _rounds[lastSuccessfulRound()].resultHash;
            parent = ResultProof.verifyAndExtract(proof, proofHash);
        }
        if (lastSuccessfulRound() != 0 && parent.length == 0) revert InvalidProof();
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
        if (knownRequest[id]) revert DuplicateRequestId();
        r.requestId = id;
        r.orderedAt = uint64(block.timestamp);
        r.pending = true;
        r.failed = false;
        r.answered = false;
        knownRequest[id] = true;
        requestRound[id] = round;
        if (!isRetry) _originalParent[round] = parent;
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

    function roundCid(uint256 round) public view override returns (string memory) {
        return versionCid(round);
    }

    function roundRequestId(uint256 round) external view returns (bytes32) {
        return _rounds[round].requestId;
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
            r.uri
        );
    }

    /// @notice Status and reason of the round's last failure (0, 0 if it never failed).
    function roundFailure(uint256 round) external view returns (uint8 status, bytes32 reason, bool answered) {
        Round storage r = _rounds[round];
        if (_hasTimedOut(r)) return (IntakeConfig.STATUS_FAILED, bytes32(0), false);
        return (r.failStatus, r.failReason, r.answered);
    }

    function messageAt(uint256 round, uint256 slot) external view returns (address author, string memory message) {
        Round storage r = _rounds[round];
        return (r.authors[slot], r.messages[slot]);
    }
}
