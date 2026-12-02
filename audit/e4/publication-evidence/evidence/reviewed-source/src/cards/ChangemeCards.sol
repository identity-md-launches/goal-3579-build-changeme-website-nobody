// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {Base64} from "@openzeppelin/contracts/utils/Base64.sol";

/// @title ChangemeCards
/// @notice Card layer of changeme: an uncapped ERC-721 "changeme" / "CHANGE" with no royalties
///         (no ERC-2981) and no owner. Every card records the round, the slot and the original
///         message it was minted for; these never change, whoever holds the card.
/// @dev Abstract. The round engine (the final Changeme contract) inherits it, validates messages,
///      collects payment, calls `_mintCard`, and implements `roundCid`.
///      tokenURI is fully onchain JSON: before the card's round has a CID the image is an onchain
///      SVG of the message; afterwards it is `ipfs://{CID}/cards/{ROUND}.png`.
abstract contract ChangemeCards is ERC721 {
    using Strings for uint256;

    /// @notice What a card remembers.
    struct Card {
        uint64 round;
        uint8 slot;
        string message;
    }

    /// @notice Emitted once per mint, beside the ERC-721 Transfer event.
    event CardMinted(uint256 indexed tokenId, address indexed to, uint256 indexed round, uint256 slot, string message);

    /// @dev tokenId => card. Token ids start at 1 and are sequential.
    mapping(uint256 => Card) private _cards;

    /// @dev Number of cards minted so far (also the last token id). Cards are never burned.
    uint256 private _minted;

    constructor() ERC721("changeme", "CHANGE") {}

    // ------------------------------------------------------------------ engine hooks

    /// @notice The version CID stored for `round`, or "" while that round has none.
    /// @dev Implemented by the round engine. Must not revert for unknown rounds.
    function roundCid(uint256 round) public view virtual returns (string memory);

    /// @notice Mint the next card to `to` for (`round`, `slot`, `message`). Returns its token id.
    /// @dev No validation of the message here: the engine checks charset/length before calling.
    ///      Uses `_mint` (not `_safeMint`) so a receiver contract can never re-enter a paid add().
    function _mintCard(address to, uint256 round, uint256 slot, string memory message)
        internal
        returns (uint256 tokenId)
    {
        require(round <= type(uint64).max && slot <= type(uint8).max, "ChangemeCards: range");
        tokenId = ++_minted;
        _cards[tokenId] = Card({round: uint64(round), slot: uint8(slot), message: message});
        _mint(to, tokenId);
        emit CardMinted(tokenId, to, round, slot, message);
    }

    function safeTransferFrom(address from, address to, uint256 tokenId, bytes memory data) public override {
        transferFrom(from, to, tokenId);
        if (to.code.length == 0) return;
        bytes memory input = abi.encodeCall(IERC721Receiver.onERC721Received, (_msgSender(), from, tokenId, data));
        bool ok;
        uint256 size;
        bytes32 response;
        assembly ("memory-safe") {
            ok := call(gas(), to, 0, add(input, 32), mload(input), 0, 32)
            size := returndatasize()
            // Preserve conventional receiver errors while bounding revert-data copying.
            if and(iszero(ok), and(gt(size, 0), iszero(gt(size, 256)))) {
                let ptr := mload(0x40)
                returndatacopy(ptr, 0, size)
                revert(ptr, size)
            }
            response := mload(0)
        }
        if (!ok || size < 32 || response != bytes32(IERC721Receiver.onERC721Received.selector)) {
            revert ERC721InvalidReceiver(to);
        }
    }

    // ------------------------------------------------------------------ views

    /// @notice Cards minted so far. Supply is uncapped.
    function totalSupply() public view returns (uint256) {
        return _minted;
    }

    /// @notice Round, slot and message of an existing card. Reverts for unknown ids.
    function cardOf(uint256 tokenId) public view returns (uint256 round, uint256 slot, string memory message) {
        _requireOwned(tokenId);
        Card storage c = _cards[tokenId];
        return (c.round, c.slot, c.message);
    }

    /// @notice Onchain JSON metadata (base64 data URI). Reverts for unknown ids.
    function tokenURI(uint256 tokenId) public view virtual override returns (string memory) {
        _requireOwned(tokenId);
        Card storage c = _cards[tokenId];
        string memory round = uint256(c.round).toString();
        string memory cid = roundCid(c.round);
        string memory image = bytes(cid).length == 0
            ? string.concat("data:image/svg+xml;base64,", Base64.encode(bytes(cardSvg(c.round, c.message))))
            : string.concat("ipfs://", cid, "/cards/", round, ".png");
        string memory json = string.concat(
            '{"name":"changeme #',
            tokenId.toString(),
            '","description":"A message for version ',
            round,
            ' of changeme, the page by strangers.","image":"',
            image,
            '","attributes":[{"trait_type":"round","value":',
            round,
            '},{"trait_type":"slot","value":',
            uint256(c.slot).toString(),
            '},{"trait_type":"message","value":"',
            _escape(c.message, false),
            '"}]}'
        );
        return string.concat("data:application/json;base64,", Base64.encode(bytes(json)));
    }

    /// @notice The onchain SVG for a message of `round`: white, black outline, monospace.
    function cardSvg(uint256 round, string memory message) public pure returns (string memory) {
        bytes memory m = bytes(message);
        string memory lines;
        uint256 y = 230;
        for (uint256 i = 0; i < m.length; i += 20) {
            uint256 width = m.length - i > 20 ? 20 : m.length - i;
            bytes memory part = new bytes(width);
            assembly ("memory-safe") {
                mcopy(add(part, 32), add(add(m, 32), i), width)
            }
            lines = string.concat(
                lines, '<text x="40" y="', y.toString(), '" font-size="28">', _escape(string(part), true), "</text>"
            );
            y += 44;
        }
        return string.concat(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" font-family="monospace">',
            '<rect x="4" y="4" width="504" height="504" fill="#fff" stroke="#000" stroke-width="8"/>',
            '<text x="40" y="90" font-size="40" font-weight="bold">changeme</text>',
            '<text x="40" y="140" font-size="24">version ',
            round.toString(),
            "</text>",
            lines,
            "</svg>"
        );
    }

    // ------------------------------------------------------------------ internal

    /// @dev Escapes for a JSON string (`xml` false) or SVG text (`xml` true). Defensive only:
    ///      the engine's charset (a-z 0-9 space . , ! ? -) needs no escaping.
    function _escape(string memory s, bool xml) internal pure returns (string memory) {
        bytes memory b = bytes(s);
        // Longest escape is six bytes. The extra space allows a word write even for
        // the last replacement. Set the logical length to the bytes actually written.
        bytes memory out = new bytes(b.length * 6 + 31);
        uint256 length;
        for (uint256 i = 0; i < b.length; ++i) {
            bytes1 ch = b[i];
            bytes6 replacement = bytes6(ch);
            uint256 width = 1;
            if (uint8(ch) < 0x20) {
                replacement = xml ? bytes6(" ") : bytes6("?");
            } else if (xml) {
                if (ch == "<") (replacement, width) = (bytes6("&lt;"), 4);
                else if (ch == ">") (replacement, width) = (bytes6("&gt;"), 4);
                else if (ch == "&") (replacement, width) = (bytes6("&amp;"), 5);
                else if (ch == '"') (replacement, width) = (bytes6("&quot;"), 6);
                else if (ch == "'") (replacement, width) = (bytes6("&#39;"), 5);
            } else if (ch == '"') {
                (replacement, width) = (bytes6('\\"'), 2);
            } else if (ch == "\\") {
                (replacement, width) = (bytes6("\\\\"), 2);
            }
            assembly ("memory-safe") {
                mstore(add(add(out, 32), length), replacement)
                length := add(length, width)
            }
        }
        assembly ("memory-safe") {
            mstore(out, length)
        }
        return string(out);
    }
}
