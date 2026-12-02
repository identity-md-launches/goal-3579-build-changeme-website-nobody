"""Independently verify the reviewed source pin and the built handoff ABI from the repo root."""
import hashlib
import json
import subprocess
import sys
from pathlib import Path


def git(*args):
    return subprocess.check_output(["git", *args])


def fingerprint(revision):
    paths = ["src", "lib", "foundry.toml", "remappings.txt", "tools/solc"]
    listing = git("ls-tree", "-rz", "--full-tree", revision, "--", *paths)
    entries = {}
    for entry in listing.split(b"\0")[:-1]:
        metadata, name = entry.split(b"\t", 1)
        mode, kind, oid = metadata.split()
        assert kind == b"blob" and mode in (b"100644", b"100755"), name
        entries[name] = (mode, oid)
    digest = hashlib.sha256(b"changeme-source-v1\0")
    for name, (mode, oid) in sorted(entries.items()):
        blob = git("cat-file", "blob", oid.decode())
        file = Path(name.decode())
        assert not file.is_symlink() and file.read_bytes() == blob, name
        assert bool(file.stat().st_mode & 0o111) == (mode == b"100755"), name
        digest.update(name + b"\0" + mode + b"\0" + hashlib.sha256(blob).digest())
    assert not git("ls-files", "--others", "--", *paths)
    print(f"{revision}: {len(entries)} blobs verified against checkout, {digest.hexdigest()}")
    return digest.hexdigest()


review = json.loads(Path("audit/e4/final/findings.json").read_bytes())
for revision in (review["reviewedCommit"], git("rev-parse", "HEAD").decode().strip()):
    assert fingerprint(revision) == review["sourceHash"]

artifact = json.loads(Path("out/Changeme.sol/Changeme.json").read_bytes())
abi = json.loads(Path("docs/ABI.json").read_bytes())
old_revision = review["reviewedCommit"]
if len(sys.argv) > 1:
    old_abi_path = sys.argv[1]
    recorded_oid = git("rev-parse", f"{old_revision}:docs/ABI.json").strip()
    assert git("hash-object", old_abi_path).strip() == recorded_oid
    old_abi = json.loads(Path(old_abi_path).read_bytes())
else:
    old_abi = json.loads(git("show", f"{old_revision}:docs/ABI.json"))
assert abi == artifact["abi"]
old_recovery, = [entry for entry in old_abi if entry.get("name") == "recoverProof"]
new_recovery, = [entry for entry in abi if entry.get("name") == "recoverProof"]
assert [item["type"] for item in old_recovery["inputs"]] == ["bytes", "uint256"]
assert [item["type"] for item in new_recovery["inputs"]] == ["bytes"]
assert [entry for entry in old_abi if entry != old_recovery] == [
    entry for entry in abi if entry != new_recovery
]
print(f"ABI equals compiled artifact ({len(abi)} entries). Sole delta: recoverProof(bytes,uint256) -> recoverProof(bytes).")
print("Sizes:", *(len(bytes.fromhex(artifact[key]["object"][2:])) for key in ("deployedBytecode", "bytecode")))
