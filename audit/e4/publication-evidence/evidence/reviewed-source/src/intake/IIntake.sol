// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @title IIntake
/// @notice The part of the IdentityMD Intake (version 2) that changeme uses, copied from the
///         source verified on Ethereum mainnet at 0xa43e6f75ee006411f79ac1c84120606c2330de82
///         (Sourcify match 55896583, `src/Intake.sol:Intake`, solc 0.8.26). The full verified ABI
///         is `src/intake/abi/Intake.abi.json`; docs/INTAKE.md lists the facts and their sources.
/// @dev Behaviour of the verified source that callers depend on:
///      - `request*` reverts `ActionNotSold` when `priceOf(action, asset) == 0`, `PriceNotMet` when
///        `amount < price`, `EmptyBody` / `BodyTooLong` outside 1..16384 bytes, and pulls `amount`
///        (not the price) from `msg.sender` to `payTo` with SafeERC20 `transferFrom` in the same
///        call: the caller must have approved the Intake for `amount` beforehand.
///      - `requestWithFailure` reverts `FailureHookWithoutTarget` when `onFailure != 0` and
///        `callback.target == 0`.
///      - The request id is `keccak256(abi.encode(block.chainid, address(intake), ++nonce))` and
///        is recorded before the payment moves.
///      - `complete` (writer only) calls the callback once with exactly `callbackGas()` gas
///        (200,000 on mainnet), no value, inside a low-level call whose failure is only recorded as
///        `delivered == false`. Status 0 calls `callback.selector` with `args`; any other status
///        calls the failure selector, and only when `args` is non-empty and starts with
///        (requestId, status). A target without code is never called.
interface IIntake {
    struct Callback {
        address target;
        bytes4 selector;
    }

    error ActionNotSold(bytes32 action, address asset);
    error PriceNotMet(uint256 price, uint256 amount);
    error EmptyBody();
    error BodyTooLong(uint256 length);
    error WrongValue(uint256 expected, uint256 sent);
    error UnknownRequest(bytes32 requestId);
    error AlreadyCompleted(bytes32 requestId);
    error NotWriter();
    error CallbackGasShort(uint256 needed, uint256 left);
    error FailureHookWithoutTarget();
    error FailureArgsMismatch(bytes32 requestId, uint8 status);

    event Requested(
        bytes32 indexed requestId,
        address indexed payer,
        bytes32 indexed action,
        bytes body,
        address callbackTarget,
        bytes4 callbackSelector,
        address asset,
        uint256 amount
    );
    event FailureHookSet(bytes32 indexed requestId, bytes4 selector);
    event Completed(bytes32 indexed requestId, uint8 status, bytes32 resultHash, string uri, bool delivered);

    /// @notice Price of `action` paid in `asset`; zero means not sold.
    function priceOf(bytes32 action, address asset) external view returns (uint256);

    /// @notice Buys `action`, pulling `amount` of `asset` from the caller to `payTo`.
    function request(bytes32 action, bytes calldata body, Callback calldata callback, address asset, uint256 amount)
        external
        payable
        returns (bytes32 requestId);

    /// @notice `request` plus a failure function on `callback.target`.
    function requestWithFailure(
        bytes32 action,
        bytes calldata body,
        Callback calldata callback,
        bytes4 onFailure,
        address asset,
        uint256 amount
    ) external payable returns (bytes32 requestId);

    /// @notice (payer, callbackTarget, callbackSelector, completed) of a request.
    function requests(bytes32 requestId)
        external
        view
        returns (address payer, address callbackTarget, bytes4 callbackSelector, bool completed);

    function failureSelectorOf(bytes32 requestId) external view returns (bytes4);
    function callbackGas() external view returns (uint64);
    function nonce() external view returns (uint256);
    function payTo() external view returns (address);
    function writer() external view returns (address);
    function MAX_BODY_BYTES() external view returns (uint256);

    /// @notice Writer only. Records the outcome and calls the callback once (see contract notes).
    function complete(bytes32 requestId, uint8 status, bytes32 resultHash, string calldata uri, bytes calldata args)
        external;
}

/// @title IIntakeJobCallbacks
/// @notice The two functions changeme exposes to the Intake for a job request.
/// @dev `onResult` receives the job result's args `(bytes32 requestId, bytes32 resultHash, string uri)`;
///      `onFailure` receives `(bytes32 requestId, uint8 status, bytes32 reason, uint16 agreed,
///      uint16 answered, bytes signature)`. Both run on a 200,000-gas stipend and must check
///      `msg.sender == INTAKE` and a known request id.
interface IIntakeJobCallbacks {
    function onResult(bytes32 requestId, bytes32 resultHash, string calldata uri) external;
    function onFailure(
        bytes32 requestId,
        uint8 status,
        bytes32 reason,
        uint16 agreed,
        uint16 answered,
        bytes calldata signature
    ) external;
}

/// @title IntakeConfig
/// @notice The goal's fixed addresses and the facts read from mainnet for them.
library IntakeConfig {
    /// @notice The verified Intake (version 2) on Ethereum mainnet.
    address internal constant INTAKE = 0xa43e6F75ee006411F79Ac1C84120606C2330DE82;
    /// @notice IMD ("Identity.md", 18 decimals, a LayerZero OFT ERC-20 without transfer hooks).
    address internal constant IMD = 0xD34a99Bc0f67aE1bbd63C660e6d0b0dd03E263B7;

    /// @notice "job.open@job-1" right-padded to 32 bytes.
    bytes32 internal constant ACTION_JOB_OPEN = "job.open@job-1";
    /// @notice "job.continue@job-1" right-padded to 32 bytes.
    bytes32 internal constant ACTION_JOB_CONTINUE = "job.continue@job-1";

    /// @notice The gas the Intake gives a callback (`callbackGas()` on mainnet; owner-settable there).
    uint256 internal constant CALLBACK_GAS = 200_000;
    /// @notice Largest body the Intake accepts.
    uint256 internal constant MAX_BODY_BYTES = 16_384;

    /// @notice `complete` statuses.
    uint8 internal constant STATUS_RESULT = 0;
    uint8 internal constant STATUS_REFUSED = 1;
    uint8 internal constant STATUS_FAILED = 2;
}
