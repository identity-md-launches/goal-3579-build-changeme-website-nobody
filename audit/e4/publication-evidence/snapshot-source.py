"""Pin the reviewed source using the repository's changeme-source-v1 scheme."""
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path("audit/e4/publication-evidence/evidence")
REVISION = "183f60ba8cee511c5163ad058d1a141c2dfce78a"


def git(*args):
    return subprocess.check_output(["git", *args])


tree = git("ls-tree", "-rz", "--full-tree", REVISION, "--",
           "src", "lib", "foundry.toml", "remappings.txt", "tools/solc")
entries = []
for record in tree.split(b"\0"):
    if record:
        metadata, path = record.split(b"\t", 1)
        mode, kind, object_id = metadata.split()
        assert kind == b"blob" and mode in (b"100644", b"100755")
        entries.append((path, mode, object_id))
digest = hashlib.sha256(b"changeme-source-v1\0")
mismatches = []
manifest = []
for path, mode, object_id in sorted(entries):
    content = git("cat-file", "blob", object_id.decode())
    sha = hashlib.sha256(content).digest()
    digest.update(path + b"\0" + mode + b"\0" + sha)
    decoded = path.decode()
    if Path(decoded).read_bytes() != content:
        mismatches.append(decoded)
    manifest.append({"path": decoded, "mode": mode.decode(), "sha256": sha.hex()})
    if decoded.startswith("src/") and decoded.endswith(".sol"):
        target = ROOT / "reviewed-source" / decoded
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(content)
result = {"reviewedCommit": REVISION, "sourceHash": digest.hexdigest(),
          "scheme": "changeme-source-v1", "sourceEntries": len(entries),
          "workingTreeByteMismatches": mismatches, "files": manifest}
(ROOT / "source.json").write_text(json.dumps(result, indent=2) + "\n")
print(f"{REVISION}: {len(entries)} source inputs; SHA-256 {digest.hexdigest()}; mismatches={mismatches}")
assert not mismatches
