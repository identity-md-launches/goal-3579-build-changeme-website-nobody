// Reproduced from the reviewed build; this is identity evidence, not release authorization.
import { deepFreeze } from "./values.mjs";
export const BUILD = deepFreeze({
  "schemaVersion": 1,
  "contract": "src/Changeme.sol:Changeme",
  "trunkCommit": "c9a2e73f708850708bfaeac30c5177ed3704e368",
  "reviewedCommit": "2483a92a88c9489417adc2ecfeb9e9fd15d48e62",
  "sourceHashScheme": "changeme-source-v1",
  "sourceHash": "45455d738dc3859a230c64b8218889f4f61a00acecfd9c53172021b140f4b7b7",
  "compiler": "0.8.28+commit.7893614a",
  "compilerPath": "tools/solc/solc-linux-amd64-v0.8.28",
  "compilerSha256": "9a0fb7e0db2c0641dbae1c5cc645dc686820c83af516226abb1c0a2f76636f25",
  "settings": {
    "evmVersion": "cancun",
    "libraries": {},
    "metadata": {
      "bytecodeHash": "ipfs"
    },
    "optimizer": {
      "enabled": true,
      "runs": 200
    },
    "remappings": [
      ":@openzeppelin/contracts/=lib/openzeppelin-contracts/contracts/",
      ":forge-std/=lib/forge-std/src/",
      ":openzeppelin-contracts/=lib/openzeppelin-contracts/contracts/"
    ]
  },
  "sources": {
    "lib/openzeppelin-contracts/contracts/interfaces/draft-IERC6093.sol": "56380323009ef4a119d44550b910fde1bff9cedde8f7f4c690152c7629bc3338",
    "lib/openzeppelin-contracts/contracts/token/ERC721/ERC721.sol": "1c470376ac5b8d29fd44139aa0fadf4904ea161ed460050ffd7866e0eea1e982",
    "lib/openzeppelin-contracts/contracts/token/ERC721/IERC721.sol": "83dcde4af9ba4ded8b6e68e0cb8f4a9430dd23c423f6840d9f93fc6bb475f9ae",
    "lib/openzeppelin-contracts/contracts/token/ERC721/IERC721Receiver.sol": "2eae310f371d9107d81d4b1285f897e56074465f7caeeff90b5e3e1770dda7d6",
    "lib/openzeppelin-contracts/contracts/token/ERC721/extensions/IERC721Metadata.sol": "63d104c065c281e8d8e1fabe0eda19ff83d4660ce1378f9dad2471226d2bf34f",
    "lib/openzeppelin-contracts/contracts/token/ERC721/utils/ERC721Utils.sol": "368171cf1ce8adbf7b95515ecf3f2f2ca38b194c38bf43dab07b6e6c0fc32f3a",
    "lib/openzeppelin-contracts/contracts/utils/Base64.sol": "c3738c1be3c48c5f78e311119a74256f2df0336951369b1d8290838459f8b4a1",
    "lib/openzeppelin-contracts/contracts/utils/Context.sol": "847fda5460fee70f56f4200f59b82ae622bb03c79c77e67af010e31b7e2cc5b6",
    "lib/openzeppelin-contracts/contracts/utils/Panic.sol": "270fc8401c1a13fae6a7a4a2dd6e381b95d658896701e51f0d3e2688acab3dec",
    "lib/openzeppelin-contracts/contracts/utils/ReentrancyGuard.sol": "32fbb1c908ec1b4de85cc1bb10091aebd5816ffe80dfdd5ca5e084fbea67a462",
    "lib/openzeppelin-contracts/contracts/utils/Strings.sol": "27ab8a578913671cdda422a97e96c2239157be7a7c2cfb6d042ddd6963f200f9",
    "lib/openzeppelin-contracts/contracts/utils/introspection/ERC165.sol": "7fdc4dc9e3872f6a4c1ec9cfa9583a1fc18ccd7a416397a6e698bd5bbf92f32b",
    "lib/openzeppelin-contracts/contracts/utils/introspection/IERC165.sol": "7c5c3f98ab876991e7dd34b84d41137e836306eb9f36f6386a631f5be3f5d6d4",
    "lib/openzeppelin-contracts/contracts/utils/math/Math.sol": "68cf79a637995d5ed243c4a5856b42a5e134ee8786a05034e24d75927fc40ebc",
    "lib/openzeppelin-contracts/contracts/utils/math/SafeCast.sol": "9769274bf53f26a7c7896c526ea1980dc9bea5bf5c2a5fd04870008c4afc1de9",
    "lib/openzeppelin-contracts/contracts/utils/math/SignedMath.sol": "1ed50b1056af886752f0fb48a0165d381e69bb4a4b18b893b066dc144a7e08d7",
    "src/Changeme.sol": "559cb8187a8ad29af96afbfa1e85f45ced928779872f0aad9f7f0af1fc379bd8",
    "src/body/OrderBody.sol": "bfbda4eaba2895f1332eb9f4ef9f5d3a944953e77ab81d87f60448eae2241934",
    "src/cards/ChangemeCards.sol": "f0f890e9929b8c951d56edde98a12f954a1eaf0c8409736c92d7a29b4d76818e",
    "src/intake/IIntake.sol": "1ff8d34204f821ae2976b464f5209c95014716edba541604b1ac20496c2317e0",
    "src/proof/ResultProof.sol": "22f25e6bf3893a38265f2d5ba82a4d36c8a8d1aadea9a7cebc749476f339ddc9",
    "src/version/CidCodec.sol": "52071d1ead82eab1355a0bfea673501d3445a03e9b91a930af72fcbbdc3bd926",
    "src/version/VersionCids.sol": "70e357d7c06c7efde71907fa3632660d3f20b674824e1560057a6f0e31f456be"
  },
  "abiKeccak256": "0x6ba81f9cbe27f24e90136db832488e61aacb02ecc7e2f3275200b32d9a68361f",
  "runtimeKeccak256": "0x0ca288f4ff1d2febceab2cd1cf366bb278bb979d27c295364da65daf3a0bcebb",
  "runtimeBytes": 24528,
  "initcodeKeccak256": "0x8b04858409af1558f4f43a36f7bc246218385ecfb106a35590495c9db04026ad",
  "initcodeBytes": 25004,
  "recoverProofSignature": "recoverProof(bytes)",
  "recoverProofSelector": "0x2b68492a",
  "deployment": null
});
