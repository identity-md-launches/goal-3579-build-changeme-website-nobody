# Offline Ethereum tooling

`ethereum.mjs` is a browser ES module bundled from **ethers 6.13.5** and
**@noble/hashes 1.3.2**, both MIT licensed. Full notices are adjacent.
Only the ABI coder, Interface, address checksum validator and Ethereum Keccak
implementation remain in the emitted bundle. There is no provider, wallet,
remote module, installation requirement or runtime dependency on Node.js.

`manifest.json` pins the package tarball integrity, output SHA-256, entry and
esbuild 0.25.0 options. Bundling traversed other ethers package dependencies;
they contribute no emitted bytes. The two packages listed in the manifest
are the ones with code in the output. esbuild is build-time tooling only.

To reproduce, install the exact versions in disposable checkout scratch,
write the manifest's `entry` to an `.mjs` file next to that installation, then
bundle with its recorded options. No package manifest or lockfile is needed
by the delivered static site. Keep fixtures and installation outside `dist/`.
The core test checks the delivered bundle digest and its license notices.

Hash API background: [ethers crypto](https://docs.ethers.org/v6/api/crypto/).
ABI API background: [ethers ABI](https://docs.ethers.org/v6/api/abi/).
Version-pinned source is the npm tarball identified in the manifest; these
live documentation links do not select or upgrade the bundled implementation.
