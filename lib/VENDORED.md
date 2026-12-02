# Vendored sources

Copied as ordinary files (no git submodules), unmodified.

## openzeppelin-contracts (lib/openzeppelin-contracts)

- Package: `@openzeppelin/contracts@5.1.0` from the npm registry, MIT.
- Tarball sha512 integrity (verified): `sha512-p1ULhl7BXzjjbha5aqst+QMLY+4/LCWADXOCsmLHRM77AqiPjnd9vvUN9sosUfhL9JGKpZ0TjEGxgvnizmWGSA==`
- Only the files ERC-721 and ReentrancyGuard need: ERC721 (+ IERC721, IERC721Receiver,
  IERC721Metadata, ERC721Utils), ERC165/IERC165, Context, Strings, Base64, Panic, Math,
  SignedMath, SafeCast, ReentrancyGuard, draft-IERC6093.
- Remapping (foundry.toml): `@openzeppelin/contracts/=lib/openzeppelin-contracts/contracts/`

## forge-std (lib/forge-std)

- `foundry-rs/forge-std` tag v1.9.4 (GitHub tarball sha256
  `9bf191808ba79584a69ee4f288bfb9f217d1187c43d46f59780d86cab9196a15`), MIT OR Apache-2.0.
- `src/` only, test-time dependency. Remapping: `forge-std/=lib/forge-std/src/`
