"""Hash the reviewed Git source and confirm matching checkout bytes. Run at repo root."""
import hashlib
import json
from pathlib import Path
import subprocess

REVISION = "e6a77cfa394f6e7eeb4152410ada4eaa8949d933"
EXPECTED = "811385172aa89f875df95590d22c2068ba36100bb17849f71b29957155f42730"


def git(*args):
    return subprocess.check_output(["git", *args])


tree = git("ls-tree", "-rz", "--full-tree", REVISION, "--",
           "src", "lib", "foundry.toml", "remappings.txt", "tools/solc")
entries = []
for record in tree.split(b"\0"):
    if not record:
        continue
    metadata, path = record.split(b"\t", 1)
    mode, kind, object_id = metadata.split()
    assert kind == b"blob" and mode in (b"100644", b"100755")
    entries.append((path, mode, object_id))
digest = hashlib.sha256(b"changeme-source-v1\0")
mismatches = []
for path, mode, object_id in sorted(entries):
    content = git("cat-file", "blob", object_id.decode("ascii"))
    digest.update(path + b"\0" + mode + b"\0" + hashlib.sha256(content).digest())
    if Path(path.decode()).read_bytes() != content:
        mismatches.append(path.decode())
result = {"reviewedCommit": REVISION, "sourceHash": digest.hexdigest(),
          "scheme": "changeme-source-v1", "sourceEntries": len(entries),
          "workingTreeByteMismatches": mismatches}
Path("audit/final/evidence/source.json").write_text(json.dumps(result, indent=2) + "\n")
print(json.dumps(result))
assert digest.hexdigest() == EXPECTED and not mismatches
