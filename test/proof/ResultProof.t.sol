// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {ResultProof} from "../../src/proof/ResultProof.sol";

contract ProofHarness {
    function verify(bytes memory p, bytes32 h) external pure returns (bytes memory) {
        return ResultProof.verifyAndExtract(p, h);
    }

    function extract(bytes memory p) external pure returns (bytes memory) {
        return ResultProof.extractJobId(p);
    }
}

contract ResultProofTest is Test {
    ProofHarness h;
    string constant ID = "ce2219b2-e3a6-4688-82ad-dc5aeb81a25a";
    string constant ID2 = "5c7af6fb-b410-4a9d-b4e9-ed5bed9d7754";

    function setUp() public {
        h = new ProofHarness();
    }

    function ok(bytes memory p) internal view {
        assertEq(h.verify(p, keccak256(p)), bytes(ID));
    }

    function bad(bytes memory p, bytes4 sel) internal view {
        try h.extract(p) {
            revert("expected revert");
        } catch (bytes memory err) {
            assertEq(bytes4(err), sel);
        }
    }

    /// Raw IPFS bytes from a successful Ethereum mainnet job.open (see audit/repairs/REPORT.md).
    function test_MainnetJobOpenResultMatchesIntakeReceipt() public view {
        bytes memory proof = bytes.concat(
            '{"complete":true,"delivery":{"commit":null,"deliveredAt":null,"failure":null,"mode":"repository",',
            '"repoUrl":"https://github.com/identity-md-launches/launch-3564-swarmvent-calendar-door-1",',
            '"requested":true},"files":[{"bytes":3363212,"evaluation":"structural",',
            '"hash":"0ecf5ddf42cfd19093ef8c33868c36b4fe9b403596bbe12ed7e2440ee2495177","mediaType":"image/png",',
            '"name":"print","path":"artifacts/print.png","profile":"none",',
            '"submissionHash":"15ede80995e4d1a86f35c5acd0e8fde3af332b8f30b54896ca262b2c4ee2ab35",',
            '"url":"https://api.imd.fun/artifacts/0ecf5ddf42cfd19093ef8c33868c36b4fe9b403596bbe12ed7e2440ee2495177"}],',
            '"jobId":"8128468f-61fd-4fab-9d13-4ab2f2c6e7e8","launch":{"chainId":null,"id":null,"kind":null,',
            '"requested":false,"status":null},"projectId":"8128468f-61fd-4fab-9d13-4ab2f2c6e7e8","source":[],',
            '"state":"completed"}'
        );
        bytes32 resultHash = 0x78de85a1c4445a4bb0e4de5e02f3ce583953697013be6d1a84ef623532715376;
        assertEq(proof.length, 815);
        assertEq(h.verify(proof, resultHash), bytes("8128468f-61fd-4fab-9d13-4ab2f2c6e7e8"));
    }

    function test_TopLevel() public view {
        ok(abi.encodePacked('{"jobId":"', ID, '","status":"done"}'));
    }

    function test_NestedObjectsAndArrays() public view {
        ok(abi.encodePacked('{"a":[1,2,{"b":[{"c":{"jobId":"', ID, '"}}]}],"x":null,"y":-1.5e+3}'));
    }

    function test_WhitespaceAndEscapes() public view {
        ok(abi.encodePacked(' \n{ "s" : "q\\"\\\\ \\u00e9 \\n" ,\t"jobId"\r\n:\t"', ID, '" , "t":[ true , false ] }\n'));
    }

    function test_UppercaseHexAccepted() public view {
        bytes memory p = '{"jobId":"CE2219B2-E3A6-4688-82AD-DC5AEB81A25A"}';
        assertEq(h.verify(p, keccak256(p)), bytes("CE2219B2-E3A6-4688-82AD-DC5AEB81A25A"));
    }

    function test_SameIdRepeatedIsFine() public view {
        ok(abi.encodePacked('{"jobId":"', ID, '","job":{"jobId":"', ID, '"}}'));
    }

    function test_BytesPreservedNotReserialized() public {
        bytes memory p = abi.encodePacked('{ "jobId" : "', ID, '" }');
        bytes memory compact = abi.encodePacked('{"jobId":"', ID, '"}');
        vm.expectRevert();
        h.verify(compact, keccak256(p));
        ok(p);
    }

    function test_WrongHash() public {
        bytes memory p = abi.encodePacked('{"jobId":"', ID, '"}');
        bytes32 wrong = keccak256("other");
        vm.expectRevert(abi.encodeWithSelector(ResultProof.ProofHashMismatch.selector, wrong, keccak256(p)));
        h.verify(p, wrong);
    }

    function test_ZeroHash() public {
        vm.expectRevert(ResultProof.ZeroResultHash.selector);
        h.verify("{}", bytes32(0));
    }

    function test_Empty() public {
        vm.expectRevert(ResultProof.ProofEmpty.selector);
        h.verify("", keccak256(""));
    }

    function test_TooLarge() public {
        bytes memory p = new bytes(ResultProof.MAX_PROOF_BYTES + 1);
        vm.expectRevert(abi.encodeWithSelector(ResultProof.ProofTooLarge.selector, p.length));
        h.verify(p, keccak256(p));
    }

    function test_Malformed() public {
        bytes4 m = ResultProof.MalformedJson.selector;
        bad(abi.encodePacked('{"jobId":"', ID, '"'), m);
        bad(abi.encodePacked('{"jobId":"', ID, '",}'), m);
        bad(abi.encodePacked('{"jobId":"', ID, '"]'), m);
        bad(abi.encodePacked('{"jobId" "', ID, '"}'), m);
        bad(abi.encodePacked('{"jobId":"', ID, '"} x'), m);
        bad(abi.encodePacked('{"a":01,"jobId":"', ID, '"}'), m);
        bad(abi.encodePacked('{"a":tru,"jobId":"', ID, '"}'), m);
        bad(abi.encodePacked('{"a":"\\x","jobId":"', ID, '"}'), m);
        bad(abi.encodePacked('{"a":"\n","jobId":"', ID, '"}'), m);
        bad(abi.encodePacked("{'jobId':'", ID, "'}"), m);
        bad(abi.encodePacked("[1,]"), m);
        bad(abi.encodePacked('{"jobId":"', ID, '"}{}'), m);
    }

    function test_TooDeep() public {
        bytes memory p = new bytes(130);
        for (uint256 k = 0; k < 65; k++) {
            p[k] = "[";
            p[129 - k] = "]";
        }
        bad(p, ResultProof.TooDeep.selector);
    }

    function test_Absent() public {
        bad('{"status":"done","files":[]}', ResultProof.JobIdMissing.selector);
        bad("[]", ResultProof.JobIdMissing.selector);
    }

    function test_SubstringInsideStringDoesNotCount() public {
        bad(abi.encodePacked('{"note":"\\"jobId\\":\\"', ID, '\\""}'), ResultProof.JobIdMissing.selector);
        bad(abi.encodePacked('{"log":["jobId: ', ID, '"]}'), ResultProof.JobIdMissing.selector);
        bad(abi.encodePacked('{"myjobId":"', ID, '","jobIds":"', ID, '"}'), ResultProof.JobIdMissing.selector);
        // a value equal to "jobId" is not a key
        bad(abi.encodePacked('["jobId","', ID, '"]'), ResultProof.JobIdMissing.selector);
    }

    function test_InvalidIds() public {
        bytes4 s = ResultProof.JobIdInvalid.selector;
        bad('{"jobId":"ce2219b2-e3a6-4688-82ad-dc5aeb81a25"}', s);
        bad('{"jobId":"ce2219b2-e3a6-4688-82ad-dc5aeb81a25ab"}', s);
        bad('{"jobId":"ce2219b2xe3a6-4688-82ad-dc5aeb81a25a"}', s);
        bad('{"jobId":"ge2219b2-e3a6-4688-82ad-dc5aeb81a25a"}', s);
        bad('{"jobId":"ce2219b2-e3a6-4688-82ad-dc5aeb81a2\\u0035"}', s);
        bad('{"jobId":123}', s);
        bad('{"jobId":null}', s);
        bad(abi.encodePacked('{"jobId":["', ID, '"]}'), s);
        bad(abi.encodePacked('{"jobId":{"id":"', ID, '"}}'), s);
    }

    function test_ConflictingIds() public {
        bad(abi.encodePacked('{"jobId":"', ID, '","x":[{"jobId":"', ID2, '"}]}'), ResultProof.JobIdConflict.selector);
    }

    function test_RealisticResultShape() public view {
        ok(
            abi.encodePacked(
                '{"status":"done","jobId":"',
                ID,
                '","files":["src/proof/ResultProof.sol"],"checks":[{"command":"forge test","exitCode":0}],',
                '"findings":[],"ipfs":{"cid":"bafy"}}'
            )
        );
    }

    function testFuzz_HashMismatch(bytes32 hsh) public {
        bytes memory p = abi.encodePacked('{"jobId":"', ID, '"}');
        vm.assume(hsh != keccak256(p) && hsh != 0);
        vm.expectRevert();
        h.verify(p, hsh);
    }
}
