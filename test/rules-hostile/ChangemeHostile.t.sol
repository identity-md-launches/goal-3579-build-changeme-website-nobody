// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Base64} from "@openzeppelin/contracts/utils/Base64.sol";
import {Changeme} from "../../src/Changeme.sol";
import {IntakeConfig, IIntake} from "../../src/intake/IIntake.sol";
import {ResultProof} from "../../src/proof/ResultProof.sol";
import {MockIMD} from "../mocks/MockIMD.sol";
import {MockIntake} from "../mocks/MockIntake.sol";
import {
    MockRegistry,
    MockResolver,
    HugeResolver,
    GasBurningResolver,
    RevertingResolver
} from "../version/VersionCids.t.sol";

/// Test-only adapter with immutable settings so delegated calls retain the mock storage layout.
contract CheckedService {
    address immutable implementation;
    Changeme immutable game;
    bytes4 immutable trigger;
    uint8 immutable response;
    bytes32 immutable requestId;

    constructor(address implementation_, Changeme game_, bytes4 trigger_, uint8 response_, bytes32 requestId_) {
        implementation = implementation_;
        game = game_;
        trigger = trigger_;
        response = response_;
        requestId = requestId_;
    }

    fallback() external {
        if (msg.sig == trigger) {
            if (response != 0) {
                uint256 mode = response;
                bytes32 id = requestId;
                assembly {
                    mstore(0, id)
                    switch mode
                    case 1 { return(0, 32) }
                    case 2 { return(0, 1) }
                    case 3 { return(0, 0x100000) }
                    default { revert(0, 0x100000) }
                }
            }
            LifecycleChecks.checkLock(game, false);
            bytes4 expected = address(this) == IntakeConfig.INTAKE
                ? ReentrancyGuard.ReentrancyGuardReentrantCall.selector
                : Changeme.NotIntake.selector;
            LifecycleChecks.check(
                game, abi.encodeCall(game.onResult, (requestId, bytes32(uint256(1)), "nested")), false, expected
            );
            LifecycleChecks.check(
                game, abi.encodeCall(game.onFailure, (requestId, 2, bytes32(0), 0, 0, "")), false, expected
            );
        }
        address target = implementation;
        assembly {
            calldatacopy(0, 0, calldatasize())
            let ok := delegatecall(gas(), target, 0, calldatasize(), 0, 0)
            returndatacopy(0, 0, returndatasize())
            switch ok
            case 0 { revert(0, returndatasize()) }
            default { return(0, returndatasize()) }
        }
    }
}

library LifecycleChecks {
    function check(Changeme game, bytes memory data, bool readOnly, bytes4 expected) internal {
        (bool ok, bytes memory result) = readOnly ? address(game).staticcall(data) : address(game).call(data);
        require(!ok && bytes4(result) == expected, "unexpected nested response");
    }

    function checkLock(Changeme game, bool readOnly) internal {
        bytes4 locked = ReentrancyGuard.ReentrancyGuardReentrantCall.selector;
        check(game, abi.encodeCall(game.add, ("nested", false, "")), readOnly, locked);
        check(game, abi.encodeCall(game.retry, ("")), readOnly, locked);
        check(game, abi.encodeCall(game.skip, ()), readOnly, locked);
        check(game, abi.encodeCall(game.save, ()), readOnly, locked);
        check(game, abi.encodeCall(game.markTimedOut, ()), readOnly, locked);
    }
}

contract CheckingResolver {
    Changeme immutable game;

    constructor(Changeme game_) {
        game = game_;
    }

    function contenthash(bytes32 node) external returns (bytes memory) {
        require(node == game.VERSION_NODE(), "wrong ENS node");
        LifecycleChecks.checkLock(game, true);
        LifecycleChecks.check(
            game, abi.encodeCall(game.onResult, (bytes32(0), bytes32(0), "")), true, Changeme.NotIntake.selector
        );
        LifecycleChecks.check(
            game,
            abi.encodeCall(game.onFailure, (bytes32(0), 2, bytes32(0), 0, 0, "")),
            true,
            Changeme.NotIntake.selector
        );
        return hex"e3010170122029f2d17be6139079dc48696d1f582a8530eb9805b561eda517e22a892c7e3f1f";
    }
}

contract CheckingReceiver is IERC721Receiver {
    Changeme immutable game;
    uint256 public hooks;

    constructor(Changeme game_) {
        game = game_;
    }

    function post() external {
        MockIMD(IntakeConfig.IMD).approve(address(game), type(uint256).max);
        game.add("from receiver", true, "");
    }

    function onERC721Received(address, address, uint256 tokenId, bytes calldata) external returns (bytes4) {
        require(msg.sender == address(game) && game.ownerOf(tokenId) == address(this), "transfer incomplete");
        ++hooks;
        LifecycleChecks.check(
            game, abi.encodeCall(game.add, ("nested", false, "")), false, Changeme.BuildRunning.selector
        );
        LifecycleChecks.check(game, abi.encodeCall(game.retry, ("")), false, Changeme.NotFailed.selector);
        LifecycleChecks.check(game, abi.encodeCall(game.skip, ()), false, Changeme.NotFailed.selector);
        LifecycleChecks.check(game, abi.encodeCall(game.markTimedOut, ()), false, Changeme.TooEarly.selector);
        LifecycleChecks.check(
            game, abi.encodeCall(game.onResult, (bytes32(0), bytes32(0), "")), false, Changeme.NotIntake.selector
        );
        LifecycleChecks.check(
            game,
            abi.encodeCall(game.onFailure, (bytes32(0), 2, bytes32(0), 0, 0, "")),
            false,
            Changeme.NotIntake.selector
        );
        require(!game.save(), "unexpected version save");
        game.transferFrom(address(this), address(0xCAFE), tokenId);
        return IERC721Receiver.onERC721Received.selector;
    }
}

contract LargeRevertReceiver {
    fallback() external {
        assembly {
            revert(0, 0x100000)
        }
    }
}

contract ChangemeHostileTest is Test {
    address constant TREASURY = address(0x5151);
    uint256 constant FUNDS = 100 ether;
    uint256 constant PRICE = 11;
    bytes constant PROOF = '{"jobId":"4c4b6b52-15da-498c-8548-54561a2a340f"}';
    bytes constant CID_A = hex"e3010170122029f2d17be6139079dc48696d1f582a8530eb9805b561eda517e22a892c7e3f1f";
    bytes constant CID_B = hex"e30101701220c3c4733ec8affd06cf9e9ff50ffc6bcd2ec85a6170004bb709669c31de94391a";
    string constant B32_A = "bafybeibj6lixxzqtsb45ysdjnupvqkufgdvzqbnvmhw2kf7cfkesy7r7d4";
    string constant B32_B = "bafybeigdyrzt5sfp7udm7hu76uh7y26nf3efuylqabf3oclgtqy55fbzdi";

    Changeme game;
    MockIMD token;
    MockIntake intake;
    MockResolver resolver;
    address tokenImplementation;
    address intakeImplementation;

    function setUp() public {
        tokenImplementation = address(new MockIMD());
        intakeImplementation = address(new MockIntake(TREASURY, address(this)));
        vm.etch(IntakeConfig.IMD, tokenImplementation.code);
        vm.etch(IntakeConfig.INTAKE, intakeImplementation.code);
        game = new Changeme();
        token = MockIMD(IntakeConfig.IMD);
        intake = MockIntake(IntakeConfig.INTAKE);
        intake.setPayTo(TREASURY);
        intake.setWriter(address(this));
        intake.setCallbackGas(200_000);
        _price(PRICE);

        vm.etch(game.ENS_REGISTRY(), address(new MockRegistry()).code);
        resolver = new MockResolver();
        _point(address(resolver));
        for (uint256 i; i < 5; ++i) {
            address user = _user(i);
            token.mint(user, FUNDS);
            vm.prank(user);
            token.approve(address(game), type(uint256).max);
        }
    }

    function _price(uint256 price) private {
        intake.setPrice(IntakeConfig.ACTION_JOB_OPEN, address(token), price);
        intake.setPrice(IntakeConfig.ACTION_JOB_CONTINUE, address(token), price);
    }

    function _point(address target) private {
        MockRegistry(game.ENS_REGISTRY()).setResolver(game.VERSION_NODE(), target);
    }

    function _user(uint256 index) private pure returns (address) {
        return address(uint160(0xA110 + index));
    }

    function _add(uint256 index, bool push, bytes memory proof) private {
        vm.prank(_user(index));
        game.add("a small wish!", push, proof);
    }

    function _success(bytes32 id) private {
        intake.complete(id, 0, keccak256(PROOF), "ipfs://result", abi.encode(id, keccak256(PROOF), "ipfs://result"));
    }

    function _staleSuccess(bytes32 id) private {
        vm.prank(address(intake));
        game.onResult(id, keccak256(PROOF), "ipfs://result");
    }

    function _failure(bytes32 id) private {
        vm.prank(address(intake));
        game.onFailure(id, 2, bytes32("failed"), 0, 0, "");
    }

    function _replace(address service, bytes4 selector, uint8 mode, bytes32 id) private {
        address impl = service == address(intake) ? intakeImplementation : tokenImplementation;
        vm.etch(service, address(new CheckedService(impl, game, selector, mode, id)).code);
    }

    function test_TokenTransferAndApproveCannotReenterLifecycle() public {
        _replace(address(token), MockIMD.transferFrom.selector, 0, 0);
        _add(0, false, "");
        _replace(address(token), MockIMD.approve.selector, 0, 0);
        _add(1, true, "");
        assertEq(game.totalSupply(), 2);
        assertEq(token.balanceOf(TREASURY), PRICE);
        assertEq(token.allowance(address(game), address(intake)), 0);
    }

    function test_IntakeCannotCompleteOldRequestInsideTimeoutRetry() public {
        _add(0, true, "");
        bytes32 first = game.roundRequestId(1);
        vm.warp(block.timestamp + game.TIMEOUT());
        _replace(address(intake), IIntake.requestWithFailure.selector, 0, first);
        vm.prank(_user(1));
        game.retry("");
        bytes32 second = game.roundRequestId(1);
        assertNotEq(first, second);
        assertEq(game.lastSuccessfulRound(), 0);
        assertEq(game.currentRound(), 1);
        _success(first);
        assertEq(game.currentRound(), 1);
        _success(second);
        assertEq(game.currentRound(), 2);
        assertEq(token.balanceOf(TREASURY), 2 * PRICE);
    }

    function test_IntakeCannotReuseHistoricalRequestId() public {
        _add(0, true, "");
        bytes32 first = game.roundRequestId(1);
        _success(first);
        _replace(address(intake), IIntake.requestWithFailure.selector, 1, first);
        vm.expectRevert(Changeme.DuplicateRequestId.selector);
        _add(1, true, PROOF);
        assertEq(game.requestRound(first), 1);
        assertEq(game.roundRequestId(2), bytes32(0));
        assertEq(game.totalSupply(), 1);
        assertEq(token.balanceOf(_user(1)), FUNDS);
        assertEq(token.allowance(address(game), address(intake)), 0);
    }

    function test_IntakeCannotReturnClearedRequestSentinel() public {
        _replace(address(intake), IIntake.requestWithFailure.selector, 1, 0);
        vm.expectRevert(Changeme.InvalidRequestId.selector);
        _add(0, true, "");
        assertFalse(game.knownRequest(0));
        assertEq(game.totalSupply(), 0);
        assertEq(token.balanceOf(_user(0)), FUNDS);
    }

    function test_ResolverSeesLifecycleLockDuringSave() public {
        _add(0, true, "");
        _success(game.roundRequestId(1));
        _point(address(new CheckingResolver(game)));
        assertTrue(game.save());
        assertEq(game.versionCid(1), B32_A);
    }

    function test_OrderingCanSaveThroughCheckingResolver() public {
        _add(0, true, "");
        _success(game.roundRequestId(1));
        _point(address(new CheckingResolver(game)));
        _add(0, true, PROOF);
        assertEq(game.versionCid(1), B32_A);
        assertEq(game.versionCid(2), "");
    }

    function test_ReceiverHookOnlyRunsOnSafeTransferAndSeesConsistentState() public {
        CheckingReceiver receiver = new CheckingReceiver(game);
        token.mint(address(receiver), PRICE);
        _add(0, false, "");
        receiver.post();
        assertEq(game.ownerOf(2), address(receiver));
        assertEq(receiver.hooks(), 0);
        vm.prank(_user(0));
        game.safeTransferFrom(_user(0), address(receiver), 1);
        assertEq(receiver.hooks(), 1);
        assertEq(game.ownerOf(1), address(0xCAFE));
        assertEq(game.totalSupply(), 2);
        assertEq(game.currentRound(), 1);
        assertEq(token.balanceOf(TREASURY), PRICE);
    }

    function test_ReceiverRevertCopyIsBoundedAndTransferRollsBack() public {
        _add(0, false, "");
        address receiver = address(new LargeRevertReceiver());
        address user = _user(0);
        vm.prank(user);
        (bool ok, bytes memory reason) = address(game).call{gas: 3_200_000}(
            abi.encodeWithSignature("safeTransferFrom(address,address,uint256)", user, receiver, 1)
        );
        assertFalse(ok);
        assertEq(reason, abi.encodeWithSignature("ERC721InvalidReceiver(address)", receiver));
        assertEq(game.ownerOf(1), user);
        assertEq(game.balanceOf(receiver), 0);
    }

    function test_RejectsShortAndLargeServiceReturnsAndBoundsRevertCopy() public {
        _replace(address(token), MockIMD.transferFrom.selector, 2, 0);
        vm.expectRevert(Changeme.InvalidServiceResponse.selector);
        _add(0, false, "");

        vm.etch(address(token), tokenImplementation.code);
        _replace(address(intake), IIntake.priceOf.selector, 3, 0);
        vm.expectRevert(Changeme.InvalidServiceResponse.selector);
        _add(0, false, "");

        _replace(address(intake), IIntake.requestWithFailure.selector, 4, 0);
        // A megabyte revert payload costs over 2M gas for the callee alone. Leave
        // room for one allocation, so bubbling a second copy would exhaust this call.
        vm.prank(_user(0));
        (bool ok, bytes memory reason) =
            address(game).call{gas: 3_200_000}(abi.encodeCall(game.add, ("a small wish!", true, "")));
        assertFalse(ok);
        assertEq(reason, abi.encodeWithSelector(Changeme.InvalidServiceResponse.selector));
        assertEq(game.totalSupply(), 0);
        assertEq(token.balanceOf(_user(0)), FUNDS);
        assertEq(token.allowance(address(game), address(intake)), 0);
    }

    function test_OversizedProofRejectedBeforeOrdering() public {
        uint256 length = ResultProof.MAX_PROOF_BYTES + 1;
        bytes memory oversized = new bytes(length);
        // Before the first success any proof is unexpected; the size cap itself is covered in
        // test/proof (ProofTooLarge) and test/proof/SemanticRecovery.t.sol.
        vm.expectRevert(Changeme.UnexpectedProof.selector);
        _add(0, true, oversized);
        assertEq(game.totalSupply(), 0);
        assertEq(intake.nonce(), 0);
    }

    function test_FailingEnsReadsLeaveOrderLive() public {
        _add(0, true, "");
        _success(game.roundRequestId(1));
        _point(address(new GasBurningResolver()));
        (bool ok, bytes memory returned) =
            address(game).staticcall{gas: 100_000}(abi.encodeCall(game.resolveVersionCid, ()));
        assertTrue(ok);
        assertEq(abi.decode(returned, (bytes)), bytes(""));
        assertFalse(game.save());
        _point(address(new HugeResolver()));
        assertFalse(game.save());
        _point(address(new RevertingResolver()));
        _add(0, true, PROOF);
        assertNotEq(game.roundRequestId(2), bytes32(0));
        assertEq(game.versionCid(1), "");
        resolver.setContenthash(game.VERSION_NODE(), CID_A);
        _point(address(resolver));
        assertFalse(game.save());
        assertEq(game.versionCid(1), "");
        assertEq(game.versionCid(2), "");
    }

    /// Reconciles RULES.md row "ENS saves select the latest successful round...including while a
    /// newer build is pending": save() keeps targeting lastSuccessfulRound() while a later round sits
    /// pending, never backfills with that pending round's eventual CID, and the already-attributed
    /// historical round stays fixed.
    function test_SaveTargetsLastSuccessfulRoundWhileNewerBuildPending() public {
        _add(0, true, "");
        _success(game.roundRequestId(1));
        resolver.setContenthash(game.VERSION_NODE(), CID_A);
        assertTrue(game.save());
        assertEq(game.versionCid(1), B32_A);

        _add(0, true, PROOF);
        assertNotEq(game.roundRequestId(2), bytes32(0));
        assertEq(game.currentRound(), 2);
        assertEq(game.lastSuccessfulRound(), 1);

        resolver.setContenthash(game.VERSION_NODE(), CID_B);
        assertFalse(game.save());
        assertEq(game.lastVersionRound(), 1);
        assertEq(game.versionCid(1), B32_A);
        assertEq(game.versionCid(2), "");
    }

    function test_MetadataTracksOnlyLastBuiltRoundAndHistoricalCidIsImmutable() public {
        resolver.setContenthash(game.VERSION_NODE(), CID_A);
        assertFalse(game.save());
        _add(0, true, "");
        _assertMetadata(
            1,
            1,
            string.concat(
                "data:image/svg+xml;base64,",
                Base64.encode(
                    bytes(
                        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" font-family="monospace"><rect x="4" y="4" width="504" height="504" fill="#fff" stroke="#000" stroke-width="8"/><text x="40" y="90" font-size="40" font-weight="bold">changeme</text><text x="40" y="140" font-size="24">version 1</text><text x="40" y="230" font-size="28">a small wish!</text></svg>'
                    )
                )
            )
        );
        _success(game.roundRequestId(1));
        _add(0, true, PROOF);
        _assertMetadata(1, 1, string.concat("ipfs://", B32_A, "/cards/1.png"));
        _failure(game.roundRequestId(2));
        vm.warp(block.timestamp + game.TIMEOUT());
        game.skip();
        _add(0, true, PROOF);
        _success(game.roundRequestId(3));
        assertFalse(game.save()); // ENS still advertises version 1.
        resolver.setContenthash(game.VERSION_NODE(), CID_B);
        assertTrue(game.save());
        assertEq(game.lastVersionRound(), 3);
        assertEq(game.versionCid(2), "");
        _assertMetadata(3, 3, string.concat("ipfs://", B32_B, "/cards/3.png"));
        _assertMetadata(1, 1, string.concat("ipfs://", B32_A, "/cards/1.png"));

        string memory beforeTransfer = game.tokenURI(1);
        vm.prank(_user(0));
        game.transferFrom(_user(0), _user(1), 1);
        assertEq(game.ownerOf(1), _user(1));
        assertEq(game.tokenURI(1), beforeTransfer);
        (uint256 round, uint256 slot, string memory message) = game.cardOf(1);
        assertEq(round, 1);
        assertEq(slot, 1);
        assertEq(message, "a small wish!");
    }

    function test_RevertedSuccessorOrderLeavesSnapshotWindowOpen() public {
        _add(0, true, "");
        _success(game.roundRequestId(1));

        _replace(address(intake), IIntake.requestWithFailure.selector, 1, 0);
        vm.expectRevert(Changeme.InvalidRequestId.selector);
        _add(0, true, PROOF);
        assertEq(game.roundRequestId(2), bytes32(0));

        resolver.setContenthash(game.VERSION_NODE(), CID_A);
        assertTrue(game.save());
        assertEq(game.versionCid(1), B32_A);
    }

    function test_LatePreviousPublicationKeepsAmbiguousCardsOnchain() public {
        _add(0, true, "");
        _success(game.roundRequestId(1));
        assertFalse(game.save());
        string memory firstSvg = game.tokenURI(1);

        _add(0, true, PROOF);
        string memory secondSvg = game.tokenURI(2);
        resolver.setContenthash(game.VERSION_NODE(), CID_A);
        assertFalse(game.save()); // Either round could have published during the build.

        _success(game.roundRequestId(2));
        assertFalse(game.save()); // Round 1's late CID must never be assigned to round 2.
        resolver.setContenthash(game.VERSION_NODE(), CID_B);
        assertFalse(game.save()); // Another ENS update still carries no round identity.
        assertEq(game.lastVersionRound(), 0);
        assertEq(game.versionCid(1), "");
        assertEq(game.versionCid(2), "");
        assertEq(game.tokenURI(1), firstSvg);
        assertEq(game.tokenURI(2), secondSvg);
        _add(0, true, PROOF);
        assertNotEq(game.roundRequestId(3), bytes32(0));
        assertEq(game.lastVersionRound(), 0);
    }

    function _assertMetadata(uint256 id, uint256 round, string memory image) private view {
        bytes memory metadata = abi.encodePacked(
            '{"name":"changeme #',
            vm.toString(id),
            '","description":"A message for version ',
            vm.toString(round),
            ' of changeme, the page by strangers.","image":"',
            image,
            '","attributes":[{"trait_type":"round","value":',
            vm.toString(round),
            '},{"trait_type":"slot","value":1},{"trait_type":"message","value":"a small wish!"}]}'
        );
        assertEq(game.tokenURI(id), string.concat("data:application/json;base64,", Base64.encode(metadata)));
    }

    function testFuzz_PaymentConservationAndRoundIsolation(uint32 seed, uint8 size, bool skipFirst) public {
        uint256 slots = bound(size, 1, 5);
        uint256 paid;
        uint256 treasury;
        uint256[5] memory spent;
        bytes32 previous;
        for (uint256 round = 1; round <= 2; ++round) {
            uint256 contributions;
            for (uint256 i; i < slots; ++i) {
                uint256 price = 1 + uint256(keccak256(abi.encode(seed, round, i))) % 1 ether;
                _price(price);
                uint256 due = (price + 4) / 5;
                contributions += due;
                bool order = i + 1 == slots;
                uint256 debit = order && price > contributions ? due + price - contributions : due;
                _add(i, order && slots < 5, order && round == 2 && !skipFirst ? PROOF : bytes(""));
                paid += debit;
                spent[i] += debit;
                if (order) treasury += price;
                assertEq(token.balanceOf(TREASURY), treasury);
                assertEq(token.balanceOf(address(game)), paid - treasury);
                assertEq(token.balanceOf(_user(i)), FUNDS - spent[i]);
                assertEq(token.allowance(address(game), address(intake)), 0);
            }
            bytes32 first = game.roundRequestId(round);
            _failure(first);
            uint256 retryPrice = uint256(seed) + 1;
            _price(retryPrice);
            vm.prank(_user(4));
            game.retry("");
            paid += retryPrice;
            treasury += retryPrice;
            spent[4] += retryPrice;
            assertEq(token.balanceOf(_user(4)), FUNDS - spent[4]);
            assertEq(token.balanceOf(TREASURY), treasury);
            assertEq(token.balanceOf(address(game)), paid - treasury);
            assertEq(token.allowance(address(game), address(intake)), 0);
            bytes32 retryId = game.roundRequestId(round);
            assertNotEq(first, retryId);
            assertEq(game.requestRound(first), round);
            assertEq(game.requestRound(retryId), round);
            _success(first);
            assertEq(game.currentRound(), round);
            if (round == 2) {
                _failure(previous);
                _staleSuccess(previous);
                assertEq(game.currentRound(), 2);
                assertEq(game.lastSuccessfulRound(), skipFirst ? 0 : 1);
            }
            if (round == 1 && skipFirst) {
                _failure(retryId);
                vm.warp(block.timestamp + game.TIMEOUT());
                game.skip();
                _success(retryId);
                assertEq(game.lastSuccessfulRound(), 0);
            } else {
                _success(retryId);
                assertEq(game.lastSuccessfulRound(), round);
            }
            assertEq(game.currentRound(), round + 1);
            assertEq(game.totalSupply(), slots * round);
            previous = retryId;
        }
    }

    function test_UncappedCardsAndNoAdministrativeOrRoyaltySurface() public {
        assertEq(game.name(), "changeme");
        assertEq(game.symbol(), "CHANGE");
        assertTrue(game.supportsInterface(0x80ac58cd));
        assertTrue(game.supportsInterface(0x5b5e139f));
        assertFalse(game.supportsInterface(0x2a55205a));
        string[12] memory signatures = [
            "owner()",
            "transferOwnership(address)",
            "renounceOwnership()",
            "pause()",
            "unpause()",
            "paused()",
            "implementation()",
            "admin()",
            "upgradeTo(address)",
            "upgradeToAndCall(address,bytes)",
            "proxiableUUID()",
            "royaltyInfo(uint256,uint256)"
        ];
        for (uint256 i; i < signatures.length; ++i) {
            bytes4 selector = bytes4(keccak256(bytes(signatures[i])));
            (bool ok, bytes memory reason) = address(game).call(abi.encodePacked(selector, new bytes(128)));
            assertFalse(ok, signatures[i]);
            assertEq(reason.length, 0, signatures[i]);
        }
        // Check implementation and admin slots defined by ERC-1967.
        assertEq(vm.load(address(game), bytes32(uint256(keccak256("eip1967.proxy.implementation")) - 1)), 0);
        assertEq(vm.load(address(game), bytes32(uint256(keccak256("eip1967.proxy.admin")) - 1)), 0);
        for (uint256 round = 1; round <= 27; ++round) {
            for (uint256 i; i < 5; ++i) {
                _add(i, false, i == 4 && round != 1 ? PROOF : bytes(""));
            }
            _success(game.roundRequestId(round));
        }
        assertEq(game.totalSupply(), 135);
        assertEq(game.currentRound(), 28);
        assertEq(game.ownerOf(135), _user(4));
    }
}
