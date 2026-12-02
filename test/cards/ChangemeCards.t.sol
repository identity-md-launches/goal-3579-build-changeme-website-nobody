// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {ChangemeCards} from "../../src/cards/ChangemeCards.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC721Metadata} from "@openzeppelin/contracts/token/ERC721/extensions/IERC721Metadata.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Base64} from "@openzeppelin/contracts/utils/Base64.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";

/// @dev Minimal engine stand-in: exposes the internal mint and a settable per-round CID.
contract CardsHarness is ChangemeCards {
    mapping(uint256 => string) internal _cid;

    function mint(address to, uint256 round, uint256 slot, string calldata message) external returns (uint256) {
        return _mintCard(to, round, slot, message);
    }

    function setCid(uint256 round, string calldata cid) external {
        _cid[round] = cid;
    }

    function roundCid(uint256 round) public view override returns (string memory) {
        return _cid[round];
    }
}

contract Receiver is IERC721Receiver {
    function onERC721Received(address, address, uint256, bytes calldata) external pure returns (bytes4) {
        return IERC721Receiver.onERC721Received.selector;
    }
}

contract NonReceiver {}

contract ChangemeCardsTest is Test {
    using Strings for uint256;

    CardsHarness cards;
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address carol = makeAddr("carol");

    string constant CID = "bafybeigdyrzt5sfp7udm7hu76uh7y26nf3efuylqabf3oclgtqy55fbzdi";

    event Transfer(address indexed from, address indexed to, uint256 indexed tokenId);
    event CardMinted(uint256 indexed tokenId, address indexed to, uint256 indexed round, uint256 slot, string message);

    function setUp() public {
        cards = new CardsHarness();
    }

    function _json(string memory uri) internal pure returns (string memory) {
        bytes memory b = bytes(uri);
        bytes memory prefix = bytes("data:application/json;base64,");
        for (uint256 i = 0; i < prefix.length; i++) {
            require(b[i] == prefix[i], "bad prefix");
        }
        return string(_b64decode(_slice(b, prefix.length)));
    }

    function _b64val(bytes1 c) internal pure returns (uint256) {
        uint8 x = uint8(c);
        if (x >= 65 && x <= 90) return x - 65;
        if (x >= 97 && x <= 122) return x - 71;
        if (x >= 48 && x <= 57) return x + 4;
        if (x == 43) return 62;
        if (x == 47) return 63;
        revert("bad base64");
    }

    function _b64decode(bytes memory d) internal pure returns (bytes memory out) {
        require(d.length % 4 == 0, "bad base64 length");
        uint256 pad = d.length == 0 ? 0 : (d[d.length - 1] == "=" ? (d[d.length - 2] == "=" ? 2 : 1) : 0);
        out = new bytes(d.length / 4 * 3 - pad);
        uint256 k;
        for (uint256 i = 0; i < d.length; i += 4) {
            uint256 n = (_b64val(d[i]) << 18) | (_b64val(d[i + 1]) << 12)
                | (d[i + 2] == "=" ? 0 : _b64val(d[i + 2]) << 6) | (d[i + 3] == "=" ? 0 : _b64val(d[i + 3]));
            if (k < out.length) out[k++] = bytes1(uint8(n >> 16));
            if (k < out.length) out[k++] = bytes1(uint8(n >> 8));
            if (k < out.length) out[k++] = bytes1(uint8(n));
        }
    }

    function _contains(string memory hay, string memory needle) internal pure returns (bool) {
        bytes memory h = bytes(hay);
        bytes memory n = bytes(needle);
        if (n.length > h.length) return false;
        for (uint256 i = 0; i + n.length <= h.length; i++) {
            bool ok = true;
            for (uint256 j = 0; j < n.length; j++) {
                if (h[i + j] != n[j]) {
                    ok = false;
                    break;
                }
            }
            if (ok) return true;
        }
        return false;
    }

    function _slice(bytes memory b, uint256 from) internal pure returns (bytes memory out) {
        out = new bytes(b.length - from);
        for (uint256 i = from; i < b.length; i++) {
            out[i - from] = b[i];
        }
    }

    function _expectedUri(uint256 id, uint256 round, uint256 slot, string memory message, string memory image)
        internal
        pure
        returns (string memory)
    {
        string memory json = string.concat(
            '{"name":"changeme #',
            id.toString(),
            '","description":"A message for version ',
            round.toString(),
            ' of changeme, the page by strangers.","image":"',
            image,
            '","attributes":[{"trait_type":"round","value":',
            round.toString(),
            '},{"trait_type":"slot","value":',
            slot.toString(),
            '},{"trait_type":"message","value":"',
            message,
            '"}]}'
        );
        return string.concat("data:application/json;base64,", Base64.encode(bytes(json)));
    }

    // ---------------------------------------------------------------- identity

    function test_NameSymbol() public view {
        assertEq(cards.name(), "changeme");
        assertEq(cards.symbol(), "CHANGE");
    }

    function test_SupportsInterfaces() public view {
        assertTrue(cards.supportsInterface(type(IERC165).interfaceId));
        assertTrue(cards.supportsInterface(type(IERC721).interfaceId));
        assertTrue(cards.supportsInterface(type(IERC721Metadata).interfaceId));
        assertEq(type(IERC721).interfaceId, bytes4(0x80ac58cd));
        assertEq(type(IERC721Metadata).interfaceId, bytes4(0x5b5e139f));
        // No royalties: ERC-2981 is not claimed.
        assertFalse(cards.supportsInterface(0x2a55205a));
        assertFalse(cards.supportsInterface(0xffffffff));
    }

    // ---------------------------------------------------------------- minting

    function test_MintAccounting() public {
        assertEq(cards.totalSupply(), 0);
        vm.expectEmit(true, true, true, true);
        emit Transfer(address(0), alice, 1);
        vm.expectEmit(true, true, true, true);
        emit CardMinted(1, alice, 1, 0, "hello world");
        uint256 id1 = cards.mint(alice, 1, 0, "hello world");
        uint256 id2 = cards.mint(alice, 1, 1, "make it blue");
        uint256 id3 = cards.mint(bob, 2, 0, "add a cat!");
        assertEq(id1, 1);
        assertEq(id2, 2);
        assertEq(id3, 3);
        assertEq(cards.totalSupply(), 3);
        assertEq(cards.balanceOf(alice), 2);
        assertEq(cards.balanceOf(bob), 1);
        assertEq(cards.ownerOf(2), alice);
        assertEq(cards.ownerOf(3), bob);
        (uint256 r, uint256 s, string memory m) = cards.cardOf(3);
        assertEq(r, 2);
        assertEq(s, 0);
        assertEq(m, "add a cat!");
    }

    function test_MintToContractWithoutReceiverHook() public {
        // _mint, not _safeMint: no callback into the recipient during a paid add().
        address nr = address(new NonReceiver());
        uint256 id = cards.mint(nr, 1, 0, "hi");
        assertEq(cards.ownerOf(id), nr);
    }

    function test_MintToZeroReverts() public {
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, address(0)));
        cards.mint(address(0), 1, 0, "hi");
    }

    function test_MintRangeReverts() public {
        vm.expectRevert(bytes("ChangemeCards: range"));
        cards.mint(alice, uint256(type(uint64).max) + 1, 0, "hi");
        vm.expectRevert(bytes("ChangemeCards: range"));
        cards.mint(alice, 1, 256, "hi");
        assertEq(cards.totalSupply(), 0);
    }

    function testFuzz_SupplyUncapped(uint8 n) public {
        for (uint256 i = 0; i < n; i++) {
            cards.mint(alice, i / 5 + 1, i % 5, "x");
        }
        assertEq(cards.totalSupply(), n);
        assertEq(cards.balanceOf(alice), n);
    }

    // ---------------------------------------------------------------- nonexistent

    function test_NonexistentTokenReverts() public {
        bytes memory err = abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 1);
        vm.expectRevert(err);
        cards.tokenURI(1);
        vm.expectRevert(err);
        cards.ownerOf(1);
        vm.expectRevert(err);
        cards.cardOf(1);
        vm.expectRevert(err);
        cards.getApproved(1);
        cards.mint(alice, 1, 0, "hi");
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 0));
        cards.tokenURI(0);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 2));
        cards.tokenURI(2);
    }

    // ---------------------------------------------------------------- metadata

    function test_TokenUriBeforeCidIsOnchainSvg() public {
        cards.mint(alice, 3, 2, "make the sky pink!");
        string memory svg = cards.cardSvg(3, "make the sky pink!");
        string memory image = string.concat("data:image/svg+xml;base64,", Base64.encode(bytes(svg)));
        assertEq(cards.tokenURI(1), _expectedUri(1, 3, 2, "make the sky pink!", image));

        string memory json = _json(cards.tokenURI(1));
        // Base64 of the expected JSON matched above; check the parsed fields too.
        assertEq(json, _json(_expectedUri(1, 3, 2, "make the sky pink!", image)));
        assertTrue(_contains(svg, "<svg xmlns=\"http://www.w3.org/2000/svg\""));
        assertTrue(_contains(svg, ">changeme</text>"));
        assertTrue(_contains(svg, ">version 3</text>"));
        assertTrue(_contains(svg, ">make the sky pink!</text>"));
        assertTrue(_contains(svg, "font-family=\"monospace\""));
        assertTrue(_contains(svg, "stroke=\"#000\""));
    }

    function test_TokenUriAfterCidIsIpfsPng() public {
        cards.mint(alice, 4, 0, "hello");
        cards.mint(bob, 5, 1, "bye");
        cards.setCid(4, CID);
        string memory image = string.concat("ipfs://", CID, "/cards/4.png");
        assertEq(cards.tokenURI(1), _expectedUri(1, 4, 0, "hello", image));
        // Another round without a CID stays onchain.
        string memory svg = string.concat("data:image/svg+xml;base64,", Base64.encode(bytes(cards.cardSvg(5, "bye"))));
        assertEq(cards.tokenURI(2), _expectedUri(2, 5, 1, "bye", svg));
        cards.setCid(5, "bafkreiabc");
        assertEq(cards.tokenURI(2), _expectedUri(2, 5, 1, "bye", "ipfs://bafkreiabc/cards/5.png"));
    }

    function test_TokenUriParsesAsJson() public {
        cards.mint(alice, 7, 4, "a, b. c? d! e-f 0 9");
        cards.setCid(7, CID);
        string memory json = _json(cards.tokenURI(1));
        assertEq(vm.parseJsonString(json, ".name"), "changeme #1");
        assertEq(vm.parseJsonString(json, ".image"), string.concat("ipfs://", CID, "/cards/7.png"));
        assertEq(vm.parseJsonUint(json, ".attributes[0].value"), 7);
        assertEq(vm.parseJsonUint(json, ".attributes[1].value"), 4);
        assertEq(vm.parseJsonString(json, ".attributes[2].value"), "a, b. c? d! e-f 0 9");
    }

    function test_SvgWrapsLongMessage() public view {
        string memory msg80 = "aaaaaaaaaaaaaaaaaaaabbbbbbbbbbbbbbbbbbbbccccccccccccccccccccdddddddddddddddddddd";
        assertEq(bytes(msg80).length, 80);
        string memory svg = cards.cardSvg(1, msg80);
        assertTrue(_contains(svg, ">aaaaaaaaaaaaaaaaaaaa</text>"));
        assertTrue(_contains(svg, ">dddddddddddddddddddd</text>"));
    }

    function test_EscapesHostileText() public {
        // The engine forbids these characters; the card layer still never emits broken JSON/SVG.
        cards.mint(alice, 1, 0, "<a href=\"x\">&'\\");
        string memory svg = cards.cardSvg(1, "<a href=\"x\">&'\\");
        assertTrue(_contains(svg, "&lt;a href=&quot;x&quot;&gt;&amp;&#39;\\"));
        string memory json = _json(cards.tokenURI(1));
        assertEq(vm.parseJsonString(json, ".attributes[2].value"), "<a href=\"x\">&'\\");
    }

    // ---------------------------------------------------------------- transfers & approvals

    function test_CardSurvivesTransfers() public {
        cards.mint(alice, 2, 3, "keep me");
        string memory before = cards.tokenURI(1);
        vm.prank(alice);
        cards.transferFrom(alice, bob, 1);
        vm.prank(bob);
        cards.safeTransferFrom(bob, carol, 1);
        assertEq(cards.ownerOf(1), carol);
        (uint256 r, uint256 s, string memory m) = cards.cardOf(1);
        assertEq(r, 2);
        assertEq(s, 3);
        assertEq(m, "keep me");
        assertEq(cards.tokenURI(1), before);
        assertEq(cards.balanceOf(alice), 0);
        assertEq(cards.balanceOf(carol), 1);
        assertEq(cards.totalSupply(), 1);
    }

    function test_ApproveAndTransfer() public {
        cards.mint(alice, 1, 0, "hi");
        vm.prank(alice);
        cards.approve(bob, 1);
        assertEq(cards.getApproved(1), bob);
        vm.prank(bob);
        cards.transferFrom(alice, carol, 1);
        assertEq(cards.ownerOf(1), carol);
        assertEq(cards.getApproved(1), address(0)); // cleared on transfer
    }

    function test_OperatorApproval() public {
        cards.mint(alice, 1, 0, "hi");
        cards.mint(alice, 1, 1, "yo");
        vm.prank(alice);
        cards.setApprovalForAll(bob, true);
        assertTrue(cards.isApprovedForAll(alice, bob));
        vm.startPrank(bob);
        cards.transferFrom(alice, bob, 1);
        cards.approve(carol, 2);
        vm.stopPrank();
        assertEq(cards.getApproved(2), carol);
        vm.prank(alice);
        cards.setApprovalForAll(bob, false);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InsufficientApproval.selector, bob, 2));
        cards.transferFrom(alice, bob, 2);
    }

    function test_UnauthorizedTransferReverts() public {
        cards.mint(alice, 1, 0, "hi");
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InsufficientApproval.selector, bob, 1));
        cards.transferFrom(alice, bob, 1);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidApprover.selector, bob));
        cards.approve(carol, 1);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, address(0)));
        cards.transferFrom(alice, address(0), 1);
    }

    function test_SafeTransferToContracts() public {
        cards.mint(alice, 1, 0, "hi");
        address ok = address(new Receiver());
        address bad = address(new NonReceiver());
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, bad));
        cards.safeTransferFrom(alice, bad, 1);
        vm.prank(alice);
        cards.safeTransferFrom(alice, ok, 1, "");
        assertEq(cards.ownerOf(1), ok);
    }
}
