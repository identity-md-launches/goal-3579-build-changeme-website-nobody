// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script} from "forge-std/Script.sol";
import {Changeme} from "../src/Changeme.sol";

/// @notice Deploys the single, no-argument, immutable `Changeme` to Ethereum mainnet (chain 1).
/// @dev `Changeme` has no constructor arguments, no owner, no proxy and no library to link
/// separately: `forge build` reports empty `linkReferences` for its runtime code, and this script
/// deploys exactly one contract. Running this script against mainnet, with a broadcasting key and
/// `--rpc-url`/`--broadcast`, is the deploying holder's decision; this repository does not invoke
/// it and no target in this batch publishes or broadcasts on the holder's behalf. See
/// docs/DEPLOY.md for the readiness gate (`tools/check-release.mjs`) that must report
/// `releaseReady: true` with zero blockers before anyone runs this with `--broadcast`.
contract DeployChangeme is Script {
    function run() external returns (Changeme changeme) {
        vm.startBroadcast();
        changeme = new Changeme();
        vm.stopBroadcast();
    }
}
