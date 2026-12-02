// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test, Vm} from "forge-std/Test.sol";
import {Changeme} from "../../src/Changeme.sol";
import {ResultProof} from "../../src/proof/ResultProof.sol";
import {IntakeConfig, IIntake} from "../../src/intake/IIntake.sol";
import {MockIMD} from "../mocks/MockIMD.sol";
import {MockIntake} from "../mocks/MockIntake.sol";

contract ProofHarness {
    function extract(bytes memory json) external pure returns (bytes memory) {
        return ResultProof.extractJobId(json);
    }
}

/// RC-01 / LC-01 repair (audit/e4/proof-repair): one semantic jobId for add and recoverProof.
contract SemanticRecoveryTest is Test {
    bytes constant JOB = "4c4b6b52-15da-498c-8548-54561a2a340f";
    bytes constant OTHER = "6c283b0c-103c-43a4-a4f8-bb78284b009e";
    ProofHarness h;
    Changeme game;
    MockIMD token;
    MockIntake intake;

    function setUp() public {
        h = new ProofHarness();
        vm.warp(20_000);
        vm.etch(IntakeConfig.IMD, address(new MockIMD()).code);
        vm.etch(IntakeConfig.INTAKE, address(new MockIntake(address(this), address(this))).code);
        token = MockIMD(IntakeConfig.IMD);
        intake = MockIntake(IntakeConfig.INTAKE);
        intake.setPayTo(address(this));
        intake.setWriter(address(this));
        intake.setCallbackGas(200_000);
        intake.setPrice(IntakeConfig.ACTION_JOB_OPEN, address(token), 500);
        intake.setPrice(IntakeConfig.ACTION_JOB_CONTINUE, address(token), 500);
        game = new Changeme();
        token.mint(address(this), 10_000);
        token.approve(address(game), 10_000);
    }

    // ---------------------------------------------------------------- parser semantics

    function test_WhitespaceEverywhere() public view {
        assertEq(h.extract(bytes.concat(' \t\n{\r\n "jobId" \t:\n "', JOB, '" , "parentJobId":"', OTHER, '"}\n')), JOB);
    }

    function test_NestedArraysAndObjects() public view {
        bytes memory p = bytes.concat('[1,{"a":[{"b":{"jobId":"', JOB, '"}},[],{}]},"x",{"jobId":"', JOB, '"}]');
        assertEq(h.extract(p), JOB);
    }

    function test_EscapedKeyIsTheSameMember() public view {
        assertEq(h.extract(bytes.concat('{"job\\u0049d":"', JOB, '"}')), JOB);
        assertEq(h.extract(bytes.concat('{"\\u006a\\u006F\\u0062\\u0049\\u0064":"', JOB, '"}')), JOB);
    }

    function test_EscapedKeyConflictIsDetected() public {
        bytes memory p = bytes.concat('{"jobId":"', JOB, '","job\\u0049d":"', OTHER, '"}');
        vm.expectRevert(abi.encodeWithSelector(ResultProof.JobIdConflict.selector, uint256(61)));
        h.extract(p);
    }

    function test_EscapedValueIsDecoded() public view {
        // "\u0034" is "4", "\/"-free UUID otherwise.
        bytes memory p = bytes.concat('{"jobId":"\\u0034c4b6b52-15da-498c-8548-54561a2a340f"}');
        assertEq(h.extract(p), JOB);
        // Same ID written raw and escaped elsewhere agrees.
        assertEq(
            h.extract(bytes.concat('{"jobId":"', JOB, '","n":{"jobId":"\\u0034c4b6b52-15da-498c-8548-54561a2a340f"}}')),
            JOB
        );
    }

    function test_EscapedValueThatDecodesBadlyIsInvalid() public {
        vm.expectRevert(abi.encodeWithSelector(ResultProof.JobIdInvalid.selector, uint256(9)));
        h.extract('{"jobId":"\\n4c4b6b52-15da-498c-8548-54561a2a340"}');
        vm.expectRevert(abi.encodeWithSelector(ResultProof.JobIdInvalid.selector, uint256(9)));
        h.extract('{"jobId":"\\u00e9c4b6b52-15da-498c-8548-54561a2a340f"}');
    }

    function test_NonAsciiOrControlEscapedKeysAreOtherMembers() public view {
        assertEq(h.extract(bytes.concat('{"job\\u0130d":"x","jo\\bId":"y","jobId":"', JOB, '"}')), JOB);
    }

    function test_JobIdLookingStringsAreIgnored() public view {
        bytes memory p = bytes.concat(
            '{"note":"\\"jobId\\":\\"',
            OTHER,
            '\\"","arr":["jobId","',
            OTHER,
            '"],"myjobId":"',
            OTHER,
            '","jobId":"',
            JOB,
            '"}'
        );
        assertEq(h.extract(p), JOB);
    }

    function test_ConflictingIdsRevert() public {
        bytes memory p = bytes.concat('{"jobId":"', JOB, '","x":[{"jobId": "', OTHER, '"}]}');
        vm.expectRevert(abi.encodeWithSelector(ResultProof.JobIdConflict.selector, uint256(63)));
        h.extract(p);
    }

    // ---------------------------------------------------------------- add == recoverProof

    function testFuzz_RecoveryAndNormalOrderSelectTheSameParent(uint8 shape) public {
        bytes[6] memory proofs = [
            bytes.concat('{"jobId" : "', JOB, '","parentJobId":"', OTHER, '"}'),
            bytes.concat('{"parentJobId":"', OTHER, '",\n"jobId":\t"', JOB, '"}'),
            bytes.concat('{"r":[{"jobId":"', JOB, '"}],"p":{"parentJobId":"', OTHER, '"}}'),
            bytes.concat('{"job\\u0049d":"', JOB, '","s":"\\"jobId\\":\\"', OTHER, '\\""}'),
            bytes.concat('{"s":"\\"jobId\\":\\"', OTHER, '\\"","jobId":"\\u0034c4b6b52-15da-498c-8548-54561a2a340f"}'),
            bytes.concat('{"a":["jobId","', OTHER, '"],"jobId" :"', JOB, '"}')
        ];
        bytes memory proof = proofs[shape % 6];

        uint256 snap = vm.snapshotState();
        _success(proof);
        game.add("blue", false, "");
        address next = makeAddr("next");
        token.mint(next, 500);
        vm.prank(next);
        token.approve(address(game), 500);
        vm.recordLogs();
        vm.prank(next);
        game.add("green", true, proof);
        bytes memory normalParent = game.originalParent(2);
        bytes memory normalBody = _lastBody();
        vm.revertToState(snap);

        _success(proof);
        game.add("blue", false, "");
        vm.warp(game.proofRecoveryAt());
        vm.recordLogs();
        game.recoverProof(proof);
        assertEq(normalParent, JOB);
        assertEq(game.originalParent(2), JOB);
        assertTrue(_contains(normalBody, bytes.concat('"parentJobId":"', JOB, '"')));
        assertTrue(_contains(_lastBody(), bytes.concat('"parentJobId":"', JOB, '"')));
    }

    function test_RecoveryNeedsTheExactHashedBytes() public {
        bytes memory proof = bytes.concat('{"jobId":"', JOB, '","extra":"only in the raw result"}');
        _success(proof);
        game.add("blue", false, "");
        vm.warp(game.proofRecoveryAt());
        bytes memory rebuilt = bytes.concat('{"jobId":"', JOB, '"}');
        vm.expectRevert(
            abi.encodeWithSelector(ResultProof.ProofHashMismatch.selector, keccak256(proof), keccak256(rebuilt))
        );
        game.recoverProof(rebuilt);
        game.recoverProof(proof);
        assertEq(game.originalParent(2), JOB);
    }

    function test_MaxSizeWhitespaceProofOrdersWithinGas() public {
        bytes memory head = bytes.concat('{"jobId" :\n"', JOB, '"}');
        bytes memory proof = new bytes(ResultProof.MAX_PROOF_BYTES);
        for (uint256 i; i < proof.length; ++i) {
            proof[i] = i < head.length ? head[i] : bytes1(" ");
        }
        _success(proof);
        address next = makeAddr("next");
        token.mint(next, 500);
        vm.prank(next);
        token.approve(address(game), 500);
        uint256 before = gasleft();
        vm.prank(next);
        game.add("green", true, proof);
        uint256 used = before - gasleft();
        emit log_named_uint("add+order gas, 32768-byte proof", used);
        assertLt(used, 10_000_000);
        assertEq(game.originalParent(2), JOB);
    }

    // ---------------------------------------------------------------- helpers

    function _success(bytes memory proof) private {
        game.add("build", true, "");
        bytes32 id = game.roundRequestId(1);
        bytes32 hash = keccak256(proof);
        intake.complete(id, 0, hash, "ipfs://result", abi.encode(id, hash, "ipfs://result"));
        assertEq(game.lastSuccessfulRound(), 1);
    }

    function _lastBody() private returns (bytes memory body) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; ++i) {
            if (logs[i].emitter == address(intake) && logs[i].topics[0] == IIntake.Requested.selector) {
                (body,,,,) = abi.decode(logs[i].data, (bytes, address, bytes4, address, uint256));
            }
        }
        assertTrue(body.length != 0, "Requested emitted");
    }

    function _contains(bytes memory hay, bytes memory needle) private pure returns (bool) {
        for (uint256 i; i + needle.length <= hay.length; ++i) {
            bool same = true;
            for (uint256 j; j < needle.length; ++j) {
                if (hay[i + j] != needle[j]) {
                    same = false;
                    break;
                }
            }
            if (same) return true;
        }
        return false;
    }
}
