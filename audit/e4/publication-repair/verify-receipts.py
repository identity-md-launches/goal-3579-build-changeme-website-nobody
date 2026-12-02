"""Verify the stored receipts offline against the exact engine-emitted bytes."""
import hashlib
import json
from pathlib import Path

ROOT = Path("audit/e4/publication-repair/evidence")
EARLIER_BODIES = Path("audit/e4/publication-evidence/evidence/bodies")
variants = json.loads((ROOT / "emitted-bodies.json").read_text())["variants"]
receipts = {receipt["variant"]: receipt for receipt in json.loads((ROOT / "request-checks.json").read_text())}
assert len(variants) == len(receipts) == 13


def sha256(data):
    return hashlib.sha256(data).hexdigest()


for variant in variants:
    name = variant["variant"]
    receipt = receipts[name]
    body = Path(variant["bodyFile"]).read_bytes()
    envelope = Path(receipt["inputFile"]).read_bytes()
    response = Path(receipt["responseFile"]).read_bytes()
    previous = "continue" if name == "recovery" else name
    assert body == (EARLIER_BODIES / (previous + ".body.json")).read_bytes(), name
    action = variant["action"].split("@")[0]
    assert envelope == b'{"action":' + json.dumps(action).encode() + b',"input":' + body + b'}', name
    assert sha256(body) == variant["bodySha256"] == receipt["bodySha256"], name
    assert sha256(envelope) == variant["inputSha256"] == receipt["inputSha256"], name
    assert sha256(response) == receipt["responseSha256"], name
    blockers = json.loads(response)["blockers"]
    assert blockers == receipt["blockers"] and receipt["httpStatus"] == 200, name
    if name == "override-before-success-hosted":
        assert len(blockers) == 1 and blockers[0]["code"] == "invalid_input", name
        assert "ipfs: true" in blockers[0]["detail"], name
    else:
        assert blockers == [], name

print("13 receipt hash chains verified. All 12 earlier bodies are byte-identical; recovery matches continuation.")
