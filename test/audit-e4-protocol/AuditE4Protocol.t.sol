// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test, console} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {Changeme} from "../../src/Changeme.sol";
import {ResultProof} from "../../src/proof/ResultProof.sol";
import {IntakeConfig, IIntake} from "../../src/intake/IIntake.sol";
import {MockIntake} from "../mocks/MockIntake.sol";
import {MockIMD} from "../mocks/MockIMD.sol";
import {IntakeMainnetCode} from "../mocks/IntakeMainnetCode.sol";
import {IIntakeAdmin} from "../intake/IntakeBehaviour.sol";
import {MockRegistry, MockResolver} from "../version/VersionCids.t.sol";

interface IE4ProtocolCoolCheat {
    function cool(address target) external;
}

interface IE4ProtocolWriter {
    function complete(bytes32 requestId, uint8 status, bytes32 resultHash, string calldata uri, bytes calldata args)
        external;
}

/// @notice Independent e4 protocol review reproductions (audit/e4/protocol). A passing test pins
///         the observed behaviour: for an OPEN finding the pass demonstrates the defect, for a
///         closure it demonstrates the fix. See audit/e4/protocol/REPORT.md.
abstract contract E4ProtocolBase is Test {
    bytes32 internal constant OPEN = IntakeConfig.ACTION_JOB_OPEN;
    bytes32 internal constant CONTINUE = IntakeConfig.ACTION_JOB_CONTINUE;
    uint256 internal constant OPEN_PRICE = 500;
    uint256 internal constant CONTINUE_PRICE = 700;
    address internal constant PAYEE = address(0xA11CE);
    address internal constant WRITER = address(0xB0B);
    address internal constant STRANGER = address(0x5157);
    string internal constant JOB_A = "4c4b6b52-15da-498c-8548-54561a2a340f";
    string internal constant JOB_B = "6c283b0c-103c-43a4-a4f8-bb78284b009e";
    bytes internal constant GOOD_PROOF = '{"status":"done","jobId":"4c4b6b52-15da-498c-8548-54561a2a340f"}';
    bytes internal constant CID_A = hex"e3010170122029f2d17be6139079dc48696d1f582a8530eb9805b561eda517e22a892c7e3f1f";
    bytes internal constant CID_B = hex"e30101701220c3c4733ec8affd06cf9e9ff50ffc6bcd2ec85a6170004bb709669c31de94391a";

    Changeme internal game;
    IIntake internal intake;
    MockIMD internal imd;
    MockResolver internal resolver;
    uint160 private _nextUser = 0x10000;

    function _installIntake() internal virtual;

    function setUp() public {
        vm.warp(20_000);
        vm.etch(IntakeConfig.IMD, address(new MockIMD()).code);
        imd = MockIMD(IntakeConfig.IMD);
        _installIntake();
        intake = IIntake(IntakeConfig.INTAKE);
        IIntakeAdmin(address(intake)).setPayTo(PAYEE);
        IIntakeAdmin(address(intake)).setWriter(WRITER);
        IIntakeAdmin(address(intake)).setCallbackGas(200_000);
        IIntakeAdmin(address(intake)).setPrice(OPEN, address(imd), OPEN_PRICE);
        IIntakeAdmin(address(intake)).setPrice(CONTINUE, address(imd), CONTINUE_PRICE);
        game = new Changeme();
        vm.etch(game.ENS_REGISTRY(), address(new MockRegistry()).code);
        resolver = new MockResolver();
        MockRegistry(game.ENS_REGISTRY()).setResolver(game.VERSION_NODE(), address(resolver));
    }

    // ------------------------------------------------------------------ helpers

    function _user() internal returns (address) {
        return address(++_nextUser);
    }

    function _fund(address who, uint256 amount) internal {
        imd.mint(who, amount);
        vm.prank(who);
        imd.approve(address(game), amount);
    }

    function _add(address who, bool push, bytes memory proof) internal returns (bytes32) {
        _fund(who, CONTINUE_PRICE);
        vm.prank(who);
        game.add("more blue", push, proof);
        return game.roundRequestId(game.currentRound());
    }

    function _complete(bytes32 id, uint8 status, bytes32 hash, string memory uri, bytes memory args)
        internal
        returns (bool delivered)
    {
        vm.recordLogs();
        vm.prank(WRITER);
        IE4ProtocolWriter(address(intake)).complete(id, status, hash, uri, args);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool seen;
        for (uint256 i = 0; i < logs.length; ++i) {
            if (logs[i].emitter == address(intake) && logs[i].topics[0] == IIntake.Completed.selector) {
                (,,, delivered) = abi.decode(logs[i].data, (uint8, bytes32, string, bool));
                seen = true;
            }
        }
        assertTrue(seen, "Completed emitted");
    }

    function _result(bytes32 id, bytes32 hash, string memory uri) internal returns (bool) {
        return _complete(id, 0, hash, uri, abi.encode(id, hash, uri));
    }

    function _failure(bytes32 id) internal returns (bool) {
        uint8 status = IntakeConfig.STATUS_FAILED;
        return _complete(id, status, bytes32(0), "", abi.encode(id, status, bytes32("x"), uint16(0), uint16(0), ""));
    }

    function _lastRequestBody() internal returns (bytes memory body) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; ++i) {
            if (logs[i].emitter == address(intake) && logs[i].topics[0] == IIntake.Requested.selector) {
                (body,,,,) = abi.decode(logs[i].data, (bytes, address, bytes4, address, uint256));
            }
        }
        assertTrue(body.length != 0, "Requested emitted");
    }

    function _contains(bytes memory hay, bytes memory needle) internal pure returns (bool) {
        if (needle.length > hay.length) return false;
        for (uint256 i = 0; i + needle.length <= hay.length; ++i) {
            bool same = true;
            for (uint256 j = 0; j < needle.length && same; ++j) {
                same = hay[i + j] == needle[j];
            }
            if (same) return true;
        }
        return false;
    }

    function _firstSuccess(bytes32 resultHash) internal {
        bytes32 id = _add(_user(), true, "");
        assertTrue(_result(id, resultHash, "ipfs://site"));
        assertEq(game.lastSuccessfulRound(), 1);
    }
}

/// @notice Reproductions against MockIntake (same verified completion logic) plus ENS mocks.
contract AuditE4ProtocolTest is E4ProtocolBase {
    /// Raw build-website result.json of job 83037b2a (audit/e4/website-evidence/fixtures), byte for byte.
    bytes internal constant REAL_RESULT =
        '{"complete":true,"delivery":{"commit":null,"deliveredAt":null,"failure":null,"mode":"repository","repoUrl":"https://github.com/identity-md-launches/launch-2144-build-one-page-website-adam","requested":true},"files":[],"jobId":"83037b2a-00ec-4f10-9019-d80d9ac76f6d","launch":{"chainId":null,"id":null,"kind":null,"requested":false,"status":null},"projectId":"83037b2a-00ec-4f10-9019-d80d9ac76f6d","source":[{"evaluation":"structural","hash":"42cb5477558ddb11bbe94fa2c1cec63ff8f59417e2895d8701db8bbc7af2b107","node":"build_website","profile":"none","submissionHash":"96a9773c5e4ce4ca486108a100f91e09b207c0c588be909729a6ef91f69d8633","url":"https://api.imd.fun/bundles/42cb5477558ddb11bbe94fa2c1cec63ff8f59417e2895d8701db8bbc7af2b107"}],"state":"completed"}';
    /// resultHash of the mainnet Intake Completed event for request 0xffe6e2fc…8c5e (fixtures/completed-log.json).
    bytes32 internal constant REAL_RESULT_HASH = 0xf8f7052c673c8f73842a601ac4f97252c2b1f9e2afe0b11e1b7779aae1f664e4;

    function _installIntake() internal override {
        vm.etch(IntakeConfig.INTAKE, address(new MockIntake(PAYEE, WRITER)).code);
    }

    // ------------------------------------------------------------------ RC-01 (retest: closed)

    /// Normal order and recovery select the same semantic jobId for every JSON whitespace form,
    /// with a compact decoy parentJobId and an escaped-key spelling of jobId.
    function testFuzz_E4_RC01_RecoveryAndNormalOrderAgree(uint8 shape, bool escapedKey) public {
        bytes1[4] memory spaces = [bytes1(" "), bytes1("\t"), bytes1("\n"), bytes1("\r")];
        bytes memory ws = new bytes(1 + shape % 3);
        for (uint256 i = 0; i < ws.length; ++i) {
            ws[i] = spaces[(shape / 3 + i) % 4];
        }
        bytes memory proof = bytes.concat(
            '{"parentJobId":"',
            bytes(JOB_B),
            '","note":"jobId",',
            escapedKey ? bytes('"job\\u0049d"') : bytes('"jobId"'),
            ws,
            ":",
            ws,
            '"',
            bytes(JOB_A),
            '"}'
        );
        _firstSuccess(keccak256(proof));
        address solo = _user();
        _add(solo, false, "");

        uint256 snap = vm.snapshotState();
        vm.recordLogs();
        _add(_user(), true, proof);
        bytes memory normalBody = _lastRequestBody();
        assertEq(game.originalParent(2), bytes(JOB_A));
        vm.revertToState(snap);

        vm.warp(game.proofRecoveryAt());
        vm.recordLogs();
        vm.prank(solo);
        game.recoverProof(proof);
        bytes memory recoveryBody = _lastRequestBody();
        assertEq(game.originalParent(2), bytes(JOB_A));
        bytes memory suffix = bytes.concat('"ipfs":true,"parentJobId":"', bytes(JOB_A), '"}');
        assertTrue(_contains(normalBody, suffix), "normal order parent");
        assertTrue(_contains(recoveryBody, suffix), "recovery parent");
        assertFalse(_contains(normalBody, bytes(JOB_B)));
        assertFalse(_contains(recoveryBody, bytes(JOB_B)));
    }

    // ------------------------------------------------------------------ LC-01 (open)

    /// When the bytes behind the stored resultHash are not available to contributors, the round
    /// can never be ordered, failed, retried or skipped; four contributions stay in the contract.
    function test_E4_LC01_UnavailableProofHoldsContributionsIndefinitely() public {
        _firstSuccess(keccak256("result bytes nobody can supply"));
        address first = _user();
        _add(first, false, "");
        for (uint256 i = 0; i < 3; ++i) {
            _add(_user(), false, "");
        }
        uint256 held = imd.balanceOf(address(game));
        assertEq(held, 4 * (CONTINUE_PRICE / 5));

        address fifth = _user();
        _fund(fifth, CONTINUE_PRICE);
        vm.prank(fifth);
        vm.expectRevert(Changeme.InvalidProof.selector);
        game.add("more blue", true, "");
        vm.prank(fifth);
        vm.expectRevert(
            abi.encodeWithSelector(
                ResultProof.ProofHashMismatch.selector,
                keccak256("result bytes nobody can supply"),
                keccak256(GOOD_PROOF)
            )
        );
        game.add("more blue", true, GOOD_PROOF);

        vm.warp(game.proofRecoveryAt() + 3650 days);
        vm.prank(first);
        vm.expectRevert();
        game.recoverProof(GOOD_PROOF);
        vm.expectRevert(Changeme.TooEarly.selector);
        game.markTimedOut();
        _fund(STRANGER, CONTINUE_PRICE);
        vm.prank(STRANGER);
        vm.expectRevert(Changeme.NotFailed.selector);
        game.retry(bytes(JOB_A));
        vm.expectRevert(Changeme.NotFailed.selector);
        game.skip();
        assertEq(game.roundRequestId(2), bytes32(0));
        assertEq(game.currentRound(), 2);
        assertEq(imd.balanceOf(address(game)), held);
    }

    /// An authentic result one byte over MAX_PROOF_BYTES locks the round the same way.
    function test_E4_LC01_AuthenticOverCapResultLocks() public {
        bytes memory head = bytes.concat('{"jobId":"', bytes(JOB_A), '","log":"');
        bytes memory fill = new bytes(ResultProof.MAX_PROOF_BYTES + 1 - head.length - 2);
        for (uint256 i = 0; i < fill.length; ++i) {
            fill[i] = "x";
        }
        bytes memory big = bytes.concat(head, fill, '"}');
        assertEq(big.length, ResultProof.MAX_PROOF_BYTES + 1);
        _firstSuccess(keccak256(big));
        address solo = _user();
        _add(solo, false, "");
        vm.warp(game.proofRecoveryAt());
        vm.prank(solo);
        vm.expectRevert(abi.encodeWithSelector(ResultProof.ProofTooLarge.selector, big.length));
        game.recoverProof(big);
        _fund(STRANGER, CONTINUE_PRICE);
        vm.prank(STRANGER);
        vm.expectRevert(abi.encodeWithSelector(ResultProof.ProofTooLarge.selector, big.length));
        game.add("more blue", true, big);
        assertEq(game.roundRequestId(2), bytes32(0));
    }

    // ------------------------------------------------------------------ LC-10 (open; format part)

    /// The real build-website result.json hashes to the mainnet Completed resultHash and yields its
    /// top-level jobId (the equal projectId is ignored), ordering job.continue with ipfs true.
    /// This proves the format only; no Changeme-owned project or paid continuation exists.
    function test_E4_LC10_RealBuildWebsiteResultOrdersContinuation() public {
        assertEq(REAL_RESULT.length, 754);
        assertEq(keccak256(REAL_RESULT), REAL_RESULT_HASH);
        _firstSuccess(REAL_RESULT_HASH);
        vm.recordLogs();
        _add(_user(), true, REAL_RESULT);
        bytes memory body = _lastRequestBody();
        assertEq(game.originalParent(2), bytes("83037b2a-00ec-4f10-9019-d80d9ac76f6d"));
        assertTrue(_contains(body, '"ipfs":true,"parentJobId":"83037b2a-00ec-4f10-9019-d80d9ac76f6d"}'));
        assertTrue(_contains(body, '{"skill":"build-website","objective":"Change the website as the messages'));
    }

    // ------------------------------------------------------------------ LC-08 (open)

    /// Before the first success a 36-byte retry parent orders job.continue with ipfs "made-by-chat",
    /// the body /requests/check rejected for a hosted parent; the override is never stored.
    function test_E4_LC08_PreSuccessOverrideBody() public {
        bytes32 id = _add(_user(), true, "");
        assertTrue(_failure(id));
        _fund(STRANGER, CONTINUE_PRICE);
        vm.recordLogs();
        vm.prank(STRANGER);
        game.retry(bytes(JOB_A));
        bytes memory body = _lastRequestBody();
        assertTrue(_contains(body, bytes.concat('"ipfs":"made-by-chat","parentJobId":"', bytes(JOB_A), '"}')));
        assertEq(game.originalParent(1), "");
        // The full continuation price was taken from the retrier for an attempt the service may refuse.
        assertEq(imd.balanceOf(STRANGER), 0);

        assertTrue(_failure(game.roundRequestId(1)));
        _fund(STRANGER, OPEN_PRICE);
        vm.recordLogs();
        vm.prank(STRANGER);
        game.retry("");
        body = _lastRequestBody();
        assertFalse(_contains(body, "parentJobId"));
        assertTrue(_contains(body, '"ipfs":"made-by-chat"}'));
    }

    // ------------------------------------------------------------------ E4P-01 (new, open)

    /// Control: when ENS is updated before the next order, versions are stored per round.
    function test_E4P01_Control_TimelyPublicationStoresVersions() public {
        _firstSuccess(keccak256(GOOD_PROOF));
        resolver.setContenthash(game.VERSION_NODE(), CID_A);
        bytes32 id = _add(_user(), true, GOOD_PROOF);
        assertEq(game.lastVersionRound(), 1);
        assertTrue(_result(id, keccak256(GOOD_PROOF), "ipfs://site2"));
        resolver.setContenthash(game.VERSION_NODE(), CID_B);
        assertTrue(game.save());
        assertEq(game.lastVersionRound(), 2);
    }

    /// An order placed before ENS reflects the last success (publication lag, a missed publication,
    /// or any paying user pushing right after onResult) latches _versionHistoryAmbiguous forever:
    /// no later round ever gets a version CID and every card keeps the onchain SVG.
    function test_E4P01_PublicationLagPermanentlyDisablesVersions() public {
        _firstSuccess(keccak256(GOOD_PROOF));
        uint256 card = game.totalSupply();
        string memory before = game.tokenURI(card);
        bytes32 id = _add(_user(), true, GOOD_PROOF); // ENS not yet updated for round 1
        resolver.setContenthash(game.VERSION_NODE(), CID_A);
        assertFalse(game.save());
        assertTrue(_result(id, keccak256(GOOD_PROOF), "ipfs://site2"));
        resolver.setContenthash(game.VERSION_NODE(), CID_B);
        assertFalse(game.save());
        for (uint256 round = 3; round <= 5; ++round) {
            id = _add(_user(), true, GOOD_PROOF);
            assertTrue(_result(id, keccak256(GOOD_PROOF), "ipfs://next"));
            resolver.setContenthash(game.VERSION_NODE(), round % 2 == 0 ? CID_A : CID_B);
            assertFalse(game.save());
        }
        assertEq(game.lastSuccessfulRound(), 5);
        assertEq(game.lastVersionRound(), 0);
        assertEq(game.versionCid(1), "");
        assertEq(game.versionCid(5), "");
        assertEq(game.tokenURI(card), before);
    }

    /// The same permanent latch follows a successful build whose ENS contenthash did not change
    /// (identical output, or the next publication not yet visible) before the next order.
    function test_E4P01_UnchangedContenthashLatches() public {
        _firstSuccess(keccak256(GOOD_PROOF));
        resolver.setContenthash(game.VERSION_NODE(), CID_A);
        bytes32 id = _add(_user(), true, GOOD_PROOF);
        assertEq(game.lastVersionRound(), 1);
        assertTrue(_result(id, keccak256(GOOD_PROOF), "ipfs://site2"));
        _add(_user(), true, GOOD_PROOF); // ENS still CID_A for round 2
        resolver.setContenthash(game.VERSION_NODE(), CID_B);
        assertFalse(game.save());
        assertEq(game.lastVersionRound(), 1);
        assertEq(game.versionCid(2), "");
    }
}

/// @notice Reproductions against the verified mainnet Intake runtime (IntakeMainnetCode).
contract AuditE4ProtocolRealIntakeTest is E4ProtocolBase {
    function _installIntake() internal override {
        bytes memory code = IntakeMainnetCode.runtime();
        assertEq(keccak256(code), IntakeMainnetCode.RUNTIME_CODEHASH);
        vm.etch(IntakeConfig.INTAKE, code);
        vm.store(IntakeConfig.INTAKE, bytes32(IntakeMainnetCode.SLOT_OWNER), bytes32(uint256(uint160(address(this)))));
    }

    // ------------------------------------------------------------------ LC-02 (open)

    /// Within the specified 200,000 stipend a cold success with a 300-byte URI is delivered and cut.
    function test_E4_LC02_RealIntakeDeliversColdResultAt200k() public {
        bytes32 id = _add(_user(), true, "");
        bytes memory longUri = new bytes(300);
        for (uint256 i = 0; i < longUri.length; ++i) {
            longUri[i] = "z";
        }
        IE4ProtocolCoolCheat(address(vm)).cool(address(game));
        uint256 before = gasleft();
        bool delivered = _result(id, keccak256(GOOD_PROOF), string(longUri));
        console.log("real Intake complete + cold onResult (300-byte uri), gas:", before - gasleft());
        assertTrue(delivered);
        (,,,,,,,,, string memory uri) = game.roundInfo(1);
        assertEq(bytes(uri).length, 128);
        assertEq(game.lastSuccessfulRound(), 1);
    }

    /// The Intake owner can lower callbackGas without a floor. A paid success is then completed
    /// undelivered, cannot be replayed, times out, and a full new price is needed to retry.
    function test_E4_LC02_RealIntakeLowStipendLosesPaidSuccess() public {
        bytes32 id = _add(_user(), true, "");
        IIntakeAdmin(address(intake)).setCallbackGas(100_000);
        IE4ProtocolCoolCheat(address(vm)).cool(address(game));
        assertFalse(_result(id, keccak256(GOOD_PROOF), _uri128()), "undelivered at 100k");
        assertEq(game.lastSuccessfulRound(), 0, "no success");

        IIntakeAdmin(address(intake)).setCallbackGas(200_000);
        vm.prank(WRITER);
        vm.expectRevert(abi.encodeWithSelector(IIntake.AlreadyCompleted.selector, id));
        IE4ProtocolWriter(address(intake))
            .complete(id, 0, keccak256(GOOD_PROOF), "ipfs://site", abi.encode(id, keccak256(GOOD_PROOF), "ipfs://site"));

        vm.warp(block.timestamp + 1 days);
        game.markTimedOut();
        _fund(STRANGER, OPEN_PRICE);
        vm.prank(STRANGER);
        game.retry("");
        assertEq(imd.balanceOf(STRANGER), 0, "retrier paid full price");
        assertEq(imd.balanceOf(PAYEE), 2 * OPEN_PRICE, "payee got two prices");
    }

    /// Smallest stipend of the real Intake that still delivers a cold success with a 128-byte URI.
    function test_E4_LC02_RealIntakeMinimumDeliveringStipend() public {
        bytes32 id = _add(_user(), true, "");
        uint256 lo = 50_000;
        uint256 hi = 200_000;
        while (hi - lo > 100) {
            uint256 mid = (lo + hi) / 2;
            uint256 snap = vm.snapshotState();
            IIntakeAdmin(address(intake)).setCallbackGas(uint64(mid));
            IE4ProtocolCoolCheat(address(vm)).cool(address(game));
            bool delivered = _result(id, keccak256(GOOD_PROOF), _uri128()) && game.lastSuccessfulRound() == 1;
            vm.revertToState(snap);
            if (delivered) hi = mid;
            else lo = mid;
        }
        console.log("real Intake minimum delivering stipend (cold, 128-byte uri):", hi);
        assertLt(hi, 200_000);
        assertGt(hi, 100_000);
    }

    function _uri128() private pure returns (string memory) {
        bytes memory b = new bytes(128);
        for (uint256 i = 0; i < 128; ++i) {
            b[i] = "u";
        }
        return string(b);
    }

    // ------------------------------------------------------------------ LC-04 (open)

    /// On the real bytecode: after the live attempt is completed undelivered, the writer completes
    /// the superseded attempt with success args naming the live id; Changeme stores that hash.
    function test_E4_LC04_RealIntakeResidual() public {
        bytes32 first = _add(_user(), true, "");
        vm.warp(block.timestamp + 1 days);
        _fund(STRANGER, OPEN_PRICE);
        vm.prank(STRANGER);
        game.retry("");
        bytes32 live = game.roundRequestId(1);
        assertTrue(live != first);

        // Failure args are bound to the completing request by Intake; success args are not.
        vm.prank(WRITER);
        vm.expectRevert(abi.encodeWithSelector(IIntake.FailureArgsMismatch.selector, first, uint8(2)));
        IE4ProtocolWriter(address(intake))
            .complete(first, 2, bytes32(0), "", abi.encode(live, uint8(2), bytes32("x"), uint16(0), uint16(0), ""));

        IIntakeAdmin(address(intake)).setCallbackGas(20_000);
        assertFalse(_result(live, keccak256("real"), "ipfs://real"));
        assertEq(game.lastSuccessfulRound(), 0);

        IIntakeAdmin(address(intake)).setCallbackGas(200_000);
        bytes32 wrong = keccak256("wrong");
        assertTrue(_complete(first, 0, wrong, "ipfs://wrong", abi.encode(live, wrong, "ipfs://wrong")));
        assertEq(game.lastSuccessfulRound(), 1);
        (,,, bytes32 stored,,,,,,) = game.roundInfo(1);
        assertEq(stored, wrong);
    }
}
