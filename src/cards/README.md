# Card layer (`src/cards/ChangemeCards.sol`)

`abstract contract ChangemeCards is ERC721` — ERC-721 "changeme" / "CHANGE", uncapped, no royalties
(ERC-2981 not claimed), no owner. OpenZeppelin 5.1.0 ERC721 vendored under `lib/`.

The round engine (final `Changeme` contract) inherits it and must implement `roundCid`.

```solidity
struct Card { uint64 round; uint8 slot; string message; }
event CardMinted(uint256 indexed tokenId, address indexed to, uint256 indexed round, uint256 slot, string message);

// engine hooks
function roundCid(uint256 round) public view virtual returns (string memory); // "" = no CID yet; must not revert
function _mintCard(address to, uint256 round, uint256 slot, string memory message) internal returns (uint256 tokenId);

// views
function totalSupply() public view returns (uint256);                 // cards minted; ids are 1..totalSupply
function cardOf(uint256 tokenId) public view returns (uint256 round, uint256 slot, string memory message);
function tokenURI(uint256 tokenId) public view returns (string memory);  // data:application/json;base64,...
function cardSvg(uint256 round, string memory message) public pure returns (string memory);
```

Notes for the engine:
- `_mintCard` does not validate the message (charset a-z 0-9 space . , ! ? -, 1-80 bytes): the engine does.
  It reverts with "ChangemeCards: range" if round > uint64 max or slot > 255.
- `_mintCard` uses `_mint`, not `_safeMint`: no receiver callback during a paid add().
- Image: onchain SVG (`data:image/svg+xml;base64,`) until `roundCid(round)` is non-empty, then
  `ipfs://{CID}/cards/{ROUND}.png`. JSON: `name` "changeme #{id}", `description`, `image`,
  `attributes` round/slot/message.
- `ReentrancyGuard` is vendored at `@openzeppelin/contracts/utils/ReentrancyGuard.sol`.
