// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IIntake, IIntakeJobCallbacks} from "../../src/intake/IIntake.sol";

/// @title JobCallbackRecorder
/// @notice A callback target for the Intake's job callbacks with switchable behaviour, to model
///         what a callback can do on its 200,000-gas stipend.
/// @dev Modes: Record stores the call; Revert reverts; BurnGas loops until out of gas; BurnUnder
///      stores the call then burns `burnUntil` gas so a test can find the stipend boundary;
///      ReenterComplete calls `intake.complete` again for the same request (as if the target were
///      the writer); ReenterRequest asks the Intake for another request from inside the callback.
contract JobCallbackRecorder is IIntakeJobCallbacks {
    enum Mode {
        Record,
        Revert,
        BurnGas,
        BurnUnder,
        ReenterComplete,
        ReenterRequest
    }

    IIntake public immutable intake;
    Mode public mode;
    uint256 public burnUntil;

    uint256 public results;
    uint256 public failures;
    bytes32 public lastRequestId;
    bytes32 public lastResultHash;
    string public lastUri;
    uint8 public lastStatus;
    bytes32 public lastReason;
    uint16 public lastAgreed;
    uint16 public lastAnswered;
    bytes public lastSignature;
    address public lastSender;
    uint256 public gasAtEntry;
    bool public reentrySucceeded;
    bytes public reentryError;

    bytes32 public reenterAction;
    address public reenterAsset;
    uint256 public reenterAmount;

    constructor(IIntake intake_) {
        intake = intake_;
    }

    /// @notice Makes every recorded slot non-zero, so a later callback pays ~5k per write instead
    ///         of ~22k. Without it the recorder alone spends ~130k of the 200k stipend.
    function prime() external {
        results = 1;
        failures = 1;
        lastRequestId = bytes32(uint256(1));
        lastResultHash = bytes32(uint256(1));
        lastUri = "p";
        lastSender = address(1);
        gasAtEntry = 1;
        reentryError = hex"01";
    }

    function setMode(Mode m) external {
        mode = m;
    }

    function setBurnUntil(uint256 g) external {
        burnUntil = g;
    }

    function setReenterRequest(bytes32 action, address asset, uint256 amount) external {
        reenterAction = action;
        reenterAsset = asset;
        reenterAmount = amount;
    }

    function onResult(bytes32 requestId, bytes32 resultHash, string calldata uri) external {
        uint256 g = gasleft();
        _before();
        gasAtEntry = g;
        results++;
        lastSender = msg.sender;
        lastRequestId = requestId;
        lastResultHash = resultHash;
        lastUri = uri;
        _after(requestId);
    }

    function onFailure(
        bytes32 requestId,
        uint8 status,
        bytes32 reason,
        uint16 agreed,
        uint16 answered,
        bytes calldata signature
    ) external {
        uint256 g = gasleft();
        _before();
        gasAtEntry = g;
        failures++;
        lastSender = msg.sender;
        lastRequestId = requestId;
        lastStatus = status;
        lastReason = reason;
        lastAgreed = agreed;
        lastAnswered = answered;
        lastSignature = signature;
        _after(requestId);
    }

    function _before() private view {
        if (mode == Mode.Revert) revert("callback refuses");
        if (mode == Mode.BurnGas) {
            while (true) {}
        }
    }

    function _after(bytes32 requestId) private {
        if (mode == Mode.BurnUnder) {
            while (gasleft() > burnUntil) {}
        } else if (mode == Mode.ReenterComplete) {
            try intake.complete(requestId, 0, bytes32(uint256(1)), "again", "") {
                reentrySucceeded = true;
            } catch (bytes memory err) {
                reentryError = err;
            }
        } else if (mode == Mode.ReenterRequest) {
            try intake.request(
                reenterAction, "x", IIntake.Callback(address(0), bytes4(0)), reenterAsset, reenterAmount
            ) returns (
                bytes32
            ) {
                reentrySucceeded = true;
            } catch (bytes memory err) {
                reentryError = err;
            }
        }
    }
}

/// @title ReentrantToken
/// @notice A hostile ERC-20 whose `transferFrom` calls back into the Intake before moving funds,
///         to check that the Intake records a request before the payment moves and that a
///         nested request gets its own id. IMD itself has no hooks; this models the worst case.
contract ReentrantToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    IIntake public intake;
    bytes32 public action;
    bool public armed;
    bool public returnFalse;
    bytes32 public seenNested;
    bool public sawPendingRequest;
    bytes32 public probeId;

    function mint(address to, uint256 a) external {
        balanceOf[to] += a;
    }

    function approve(address s, uint256 a) external returns (bool) {
        allowance[msg.sender][s] = a;
        return true;
    }

    function arm(IIntake intake_, bytes32 action_, bytes32 probeId_) external {
        intake = intake_;
        action = action_;
        probeId = probeId_;
        armed = true;
    }

    function setReturnFalse(bool f) external {
        returnFalse = f;
    }

    function transferFrom(address from, address to, uint256 a) external returns (bool) {
        if (returnFalse) return false;
        if (armed) {
            armed = false;
            (address payer,,,) = intake.requests(probeId);
            sawPendingRequest = payer != address(0);
            // The Intake calls transferFrom(from = original caller). Re-enter as this token.
            balanceOf[address(this)] += a;
            allowance[address(this)][address(intake)] = a;
            seenNested = intake.request(action, "nested", IIntake.Callback(address(0), bytes4(0)), address(this), a);
        }
        uint256 al = allowance[from][msg.sender];
        require(al >= a, "allowance");
        allowance[from][msg.sender] = al - a;
        require(balanceOf[from] >= a, "balance");
        balanceOf[from] -= a;
        balanceOf[to] += a;
        return true;
    }
}
