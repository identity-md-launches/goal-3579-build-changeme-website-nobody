// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IIntake} from "../../src/intake/IIntake.sol";

interface IERC20Like {
    function transferFrom(address from, address to, uint256 value) external returns (bool);
}

/// @title MockIntake
/// @notice A line-for-line port of the `request`, `requestWithFailure` and `complete` paths of the
///         verified Intake v2 (mainnet 0xa43e6F75ee006411F79Ac1C84120606C2330DE82), with the
///         same errors, events, request ids, storage getters and callback stipend. test/intake
///         runs the same scenarios against this mock and against the real runtime bytecode
///         (test/mocks/IntakeMainnetCode.sol) to keep the two equal.
/// @dev Differences, all test conveniences: there is no owner (setters are open), no quote
///      `pay()` path and no EIP-712; `setPrice`, `setWriter`, `setPayTo` and `setCallbackGas` keep
///      the verified names and events. Nothing is added to storage, so
///      gas costs track the verified contract; read bodies from the `Requested` event.
contract MockIntake is IIntake {
    struct Request {
        address payer;
        address callbackTarget;
        bytes4 callbackSelector;
        bool completed;
    }

    uint256 public constant MAX_BODY_BYTES = 16_384;
    uint256 internal constant CALLBACK_RESERVE = 20_000;

    error ZeroAddress();
    error ForwardFailed();
    error SafeERC20FailedOperation(address token);

    event PriceSet(bytes32 indexed action, address indexed asset, uint256 amount);
    event PayToSet(address indexed payTo);
    event WriterSet(address indexed writer);
    event CallbackGasSet(uint64 gas);

    address public payTo;
    address public writer;
    uint64 public callbackGas = 200_000;
    mapping(bytes32 action => mapping(address asset => uint256 amount)) public priceOf;
    mapping(bytes32 requestId => Request) public requests;
    mapping(bytes32 requestId => bytes4 selector) public failureSelectorOf;
    uint256 public nonce;

    constructor(address payTo_, address writer_) {
        if (payTo_ == address(0) || writer_ == address(0)) revert ZeroAddress();
        payTo = payTo_;
        writer = writer_;
        emit PayToSet(payTo_);
        emit WriterSet(writer_);
    }

    // ---- the way in (verified logic) ----

    function request(bytes32 action, bytes calldata body, Callback calldata callback, address asset, uint256 amount)
        external
        payable
        returns (bytes32 requestId)
    {
        requestId = _request(action, body, callback, bytes4(0), asset, amount);
    }

    function requestWithFailure(
        bytes32 action,
        bytes calldata body,
        Callback calldata callback,
        bytes4 onFailure,
        address asset,
        uint256 amount
    ) external payable returns (bytes32 requestId) {
        if (onFailure != bytes4(0) && callback.target == address(0)) {
            revert FailureHookWithoutTarget();
        }
        requestId = _request(action, body, callback, onFailure, asset, amount);
    }

    function _request(
        bytes32 action,
        bytes calldata body,
        Callback calldata callback,
        bytes4 onFailure,
        address asset,
        uint256 amount
    ) private returns (bytes32 requestId) {
        uint256 price = priceOf[action][asset];
        if (price == 0) revert ActionNotSold(action, asset);
        if (amount < price) revert PriceNotMet(price, amount);
        if (body.length == 0) revert EmptyBody();
        if (body.length > MAX_BODY_BYTES) revert BodyTooLong(body.length);
        requestId = keccak256(abi.encode(block.chainid, address(this), ++nonce));
        requests[requestId] = Request(msg.sender, callback.target, callback.selector, false);
        if (onFailure != bytes4(0)) failureSelectorOf[requestId] = onFailure;
        _collect(asset, amount);
        emit Requested(requestId, msg.sender, action, body, callback.target, callback.selector, asset, amount);
        if (onFailure != bytes4(0)) emit FailureHookSet(requestId, onFailure);
    }

    // ---- the way out (verified logic) ----

    function complete(bytes32 requestId, uint8 status, bytes32 resultHash, string calldata uri, bytes calldata args)
        external
    {
        if (msg.sender != writer) revert NotWriter();
        Request storage stored = requests[requestId];
        if (stored.payer == address(0)) revert UnknownRequest(requestId);
        if (stored.completed) revert AlreadyCompleted(requestId);
        stored.completed = true;
        bytes4 selector = stored.callbackSelector;
        if (status != 0) {
            selector = failureSelectorOf[requestId];
            if (selector != bytes4(0) && args.length != 0) {
                if (args.length < 64 || bytes32(args[0:32]) != requestId || uint256(bytes32(args[32:64])) != status) {
                    revert FailureArgsMismatch(requestId, status);
                }
            } else {
                selector = bytes4(0);
            }
        }
        bool delivered;
        if ((status == 0 || selector != bytes4(0)) && stored.callbackTarget != address(0)) {
            uint256 stipend = callbackGas;
            uint256 needed = stipend + stipend / 63 + CALLBACK_RESERVE;
            if (gasleft() < needed) revert CallbackGasShort(needed, gasleft());
            bytes memory data = bytes.concat(selector, args);
            address target = stored.callbackTarget;
            if (target.code.length > 0) {
                assembly ("memory-safe") {
                    delivered := call(stipend, target, 0, add(data, 0x20), mload(data), 0, 0)
                }
            }
        }
        emit Completed(requestId, status, resultHash, uri, delivered);
    }

    // ---- the operator (open in the mock) ----

    function setPrice(bytes32 action, address asset, uint256 amount) external {
        priceOf[action][asset] = amount;
        emit PriceSet(action, asset, amount);
    }

    function setPayTo(address to) external {
        if (to == address(0)) revert ZeroAddress();
        payTo = to;
        emit PayToSet(to);
    }

    function setWriter(address to) external {
        if (to == address(0)) revert ZeroAddress();
        writer = to;
        emit WriterSet(to);
    }

    function setCallbackGas(uint64 gas) external {
        callbackGas = gas;
        emit CallbackGasSet(gas);
    }

    /// @dev Native payments and SafeERC20.safeTransferFrom semantics: a revert bubbles up, a
    ///      `false` return or a call to an address without code (and no return data) reverts
    ///      `SafeERC20FailedOperation`.
    function _collect(address asset, uint256 amount) private {
        if (asset == address(0)) {
            if (msg.value != amount) revert WrongValue(amount, msg.value);
            (bool ok,) = payTo.call{value: amount}("");
            if (!ok) revert ForwardFailed();
        } else {
            if (msg.value != 0) revert WrongValue(0, msg.value);
            (bool ok, bytes memory ret) =
                asset.call(abi.encodeCall(IERC20Like.transferFrom, (msg.sender, payTo, amount)));
            if (!ok) {
                assembly ("memory-safe") {
                    revert(add(ret, 0x20), mload(ret))
                }
            }
            if (ret.length == 0 ? asset.code.length == 0 : !abi.decode(ret, (bool))) {
                revert SafeERC20FailedOperation(asset);
            }
        }
    }
}
