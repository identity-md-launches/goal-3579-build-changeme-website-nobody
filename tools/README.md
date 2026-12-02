# Changeme test and audit tools

The test runner requires Linux x86-64, Forge and Node.js. The JSON result format was verified with Forge 1.9.0. The vendored executable is Solidity 0.8.28 build `7893614a` from the official [Solidity binary distribution](https://binaries.soliditylang.org/linux-amd64/solc-linux-amd64-v0.8.28+commit.7893614a).

From the repository root, verify the binary and run the cards tests.

```sh
printf '%s\n' '9a0fb7e0db2c0641dbae1c5cc645dc686820c83af516226abb1c0a2f76636f25  tools/solc/solc-linux-amd64-v0.8.28' | sha256sum -c -
sh tools/forge-test.sh --match-path 'test/cards/*.t.sol'
```

The runner passes test filters and other Forge test options through, uses the vendored compiler explicitly and sets `--offline`. It reserves `--use` and rejects `--skip`, which would exclude files during compilation. Use options compatible with Forge's JSON test report. The runner requires at least one result and fails on a skipped or failed test, an unusable report, or a Forge error. A test failure stays fatal with `--allow-failure`.

## Audit reports

Run `node tools/check-audit.mjs audit/<review>/findings.json` to validate the report structure.

- `reviewedCommit` is the full lowercase Git commit SHA-1 and `sourceHash` is the lowercase SHA-256 digest computed below.
- `reviewer` is a nonempty string and `independent` is `true`.
- `checks` is a nonempty array. Describe each check and its outcome in text or use an object with nonempty `command` and `outcome` strings.
- `findings` is an array, which may be empty. Each entry has a unique nonempty `id` and nonempty `severity`, `location`, `impact` and `status` strings. Both `reproduction` and `evidence` take a nonempty string or a nonempty array of nonempty strings. Use `location` for the reviewed source path and line, and cite the relevant test or transcript in `evidence`.

The validator accepts open findings and checks structure only. Record an independent review against the exact release source and resolve all open findings before deploying.

## Computing `sourceHash`

Run this from the repository root with the exact `reviewedCommit`. It hashes the tracked contract sources, vendored libraries, Foundry configuration, remappings if present, and pinned compiler assets in that commit. It uses raw Git blob bytes, so checkout line endings, timestamps, build outputs and report edits do not affect the digest. Review using the repository's default compiler settings and record Forge's version and any test options or build overrides in `checks`.

```sh
python3 - "$reviewedCommit" <<'PY'
import hashlib
import subprocess
import sys

def git(*args):
    return subprocess.check_output(["git", *args])

commit = git("rev-parse", "--verify", sys.argv[1] + "^{commit}").strip().decode("ascii")
tree = git("ls-tree", "-rz", "--full-tree", commit, "--",
           "src", "lib", "foundry.toml", "remappings.txt", "tools/solc")
entries = []
for record in tree.split(b"\0"):
    if not record:
        continue
    metadata, path = record.split(b"\t", 1)
    mode, kind, object_id = metadata.split()
    if kind != b"blob" or mode not in (b"100644", b"100755"):
        raise SystemExit(f"Unsupported source entry {path!r} ({mode!r}, {kind!r})")
    entries.append((path, mode, object_id))

digest = hashlib.sha256(b"changeme-source-v1\0")
for path, mode, object_id in sorted(entries):
    content = git("cat-file", "blob", object_id.decode("ascii"))
    digest.update(path + b"\0" + mode + b"\0" + hashlib.sha256(content).digest())
print(digest.hexdigest())
PY
```
