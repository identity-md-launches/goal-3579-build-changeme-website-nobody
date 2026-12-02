"""Verify saved evidence without a network or trusting HTTP success alone."""
import base64
import hashlib
import json
from pathlib import Path

ROOT = Path("audit/e4/publication-evidence")
EVIDENCE = ROOT / "evidence"


def read(path):
    return json.loads(Path(path).read_text())


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


metadata = list(EVIDENCE.rglob("*.meta.json"))
for path in metadata:
    record = read(path)
    assert sha(record["bodyFile"]) == record["sha256"], path
    assert Path(record["bodyFile"]).stat().st_size == record["bytes"], path
    if "requestFile" in record:
        assert sha(record["requestFile"]) == record["requestSha256"], path
    assert record["url"].startswith("https://")
    assert record["startedAt"] <= record["finishedAt"]

source = read(EVIDENCE / "source.json")
digest = hashlib.sha256(b"changeme-source-v1\0")
for entry in source["files"]:
    digest.update(entry["path"].encode() + b"\0" + entry["mode"].encode() + b"\0" + bytes.fromhex(entry["sha256"]))
    saved = EVIDENCE / "reviewed-source" / entry["path"]
    if saved.exists():
        assert sha(saved) == entry["sha256"]
assert digest.hexdigest() == source["sourceHash"]
assert source["workingTreeByteMismatches"] == []

emitted = read(EVIDENCE / "emitted-bodies.json")
assert emitted["exitCode"] == 0
assert sha(ROOT / "EmissionProbe.sol.txt") == emitted["probeTemplateSha256"]
assert sha(emitted["proofFile"]) == emitted["proofSha256"]
by_variant = {entry["variant"]: entry for entry in emitted["variants"]}
assert len(by_variant) == 12
for entry in by_variant.values():
    assert sha(entry["bodyFile"]) == entry["bodySha256"]
    assert sha(entry["inputFile"]) == entry["inputSha256"]
    raw = Path(entry["bodyFile"]).read_bytes()
    action = bytes.fromhex(entry["actionTopic"][2:]).rstrip(b"\0").decode()
    assert action == entry["action"]
    exact = b'{"action":' + json.dumps(action.split("@")[0]).encode() + b',"input":' + raw + b'}'
    assert Path(entry["inputFile"]).read_bytes() == exact
    body = json.loads(raw)
    assert json.dumps(body, separators=(",", ":")).encode() == raw
    assert body["skill"] == "build-website"
    if "before-success" in entry["variant"] or entry["action"].startswith("job.open") or "pre-success" in entry["variant"]:
        assert body["ipfs"] == "made-by-chat"
    else:
        assert body["ipfs"] is True
for left, right in [("open", "empty-retry-before-success"),
                    ("open", "empty-retry-after-pre-success-overrides"),
                    ("continue", "empty-retry-after-success"),
                    ("continue", "empty-retry-after-post-success-overrides")]:
    assert by_variant[left]["bodySha256"] == by_variant[right]["bodySha256"]

checks = read(EVIDENCE / "request-checks.json")
blocked = []
for entry in checks:
    assert sha(entry["inputFile"]) == entry["inputSha256"]
    assert sha(entry["responseFile"]) == entry["responseSha256"]
    response = read(entry["responseFile"])
    assert response["blockers"] == entry["blockers"]
    assert entry["httpStatus"] == 200
    if entry["kind"] == "emitted":
        assert Path(entry["inputFile"]).read_bytes() == Path(by_variant[entry["variant"]]["inputFile"]).read_bytes()
    if entry["blockers"]:
        blocked.append(entry["variant"])
        assert entry["blockers"] == [{"code": "invalid_input", "detail": "this project's site is plain-page-test, and its next version keeps that name: send ipfs: true"}]
    elif entry["action"] == "job.continue":
        parent = read(entry["inputFile"])["input"]["parentJobId"]
        parent_file = "unhosted-parent.json" if parent == "6c283b0c-103c-43a4-a4f8-bb78284b009e" else "hosted-parent.json"
        job = read(EVIDENCE / parent_file)
        assert parent == job["id"] == job["project"]["head"]
        assert response["owner"] == job["paidBy"]
assert len(checks) == 18 and sorted(blocked) == ["fixture-explicit-before-success-hosted-parent", "override-before-success-hosted"]

chain = read(EVIDENCE / "publication-chain.json")
assert chain["chainId"] == 1
head = read(EVIDENCE / "rpc/snapshot-block.response.json")["result"]
assert chain["snapshotBlock"] == int(head["number"], 16) and chain["snapshotBlockHash"] == head["hash"]
made = chain["currentNames"][0]
assert made["name"] == "made-by-chat.identitymd.eth"
assert int(made["owner"], 16) == int(made["resolver"], 16) == 0
assert made["node"] == "0xc6b13660620ed6a877c2494c7be2cdfdd507666f344d3c004656e51cb7fe5fc8"
assert int(read(EVIDENCE / "rpc/current-made-by-chat-owner.response.json")["result"], 16) == 0
assert int(read(EVIDENCE / "rpc/current-made-by-chat-resolver.response.json")["result"], 16) == 0
for entry in chain["publicationHistory"]:
    receipt = read(EVIDENCE / "rpc" / (entry["sourceJob"] + "-naming-receipt.response.json"))["result"]
    assert receipt["status"] == "0x1"
    assert receipt["transactionHash"] == entry["namingTxHash"]
    assert int(receipt["blockNumber"], 16) == entry["blockNumber"]
    log = next(log for log in receipt["logs"] if log["logIndex"] == entry["eventLogIndex"])
    assert log["topics"][1] == entry["node"]
    assert log["topics"][0] == read(EVIDENCE / "rpc/hash-contenthash-event.response.json")["result"]
    raw = bytes.fromhex(log["data"][2:])
    contenthash = raw[64:64 + int.from_bytes(raw[32:64], "big")]
    assert "0x" + contenthash.hex() == entry["eventContenthash"]
    cid = "b" + base64.b32encode(contenthash[2:]).decode().lower().rstrip("=")
    assert cid == entry["eventCid"] == read(EVIDENCE / (entry["sourceJob"] + ".json"))["site"]["cid"]
assert chain["currentNames"][2]["cid"] == chain["publicationHistory"][-1]["eventCid"]
assert (EVIDENCE / "intake-source.sol.txt").read_text() == read(EVIDENCE / "intake-sourcify.json")["sources"]["src/Intake.sol"]["content"]
match = read(EVIDENCE / "intake-match.json")
assert match["runtimeMatch"] == match["creationMatch"] == "match"
assert match["address"].lower() == "0xa43e6f75ee006411f79ac1c84120606c2330de82"
comparison = read(EVIDENCE / "landed-comparison.json")
assert all(comparison["byteEquality"].values())
assert comparison["reviewedCommit"] == source["reviewedCommit"]
correlation = read(EVIDENCE / "callback-publication.json")
assert correlation["completionBlock"] == 26217478 and correlation["namingBlock"] == 26217481
assert correlation["completionPrecedesNamingByBlocks"] == 3 and correlation["delivered"] is True

assert "3 passed; 0 failed; 0 skipped" in (EVIDENCE / "emission-probe.txt").read_text()
assert "late previous CID saved for newer successful round" in (EVIDENCE / "emission-probe.txt").read_text()
assert "forge-test: 71 passed, 0 failed, 0 skipped" in (EVIDENCE / "regression-tests.txt").read_text()
if (ROOT / "findings.json").exists():
    findings = read(ROOT / "findings.json")
    assert findings["reviewedCommit"] == source["reviewedCommit"]
    assert findings["sourceHash"] == source["sourceHash"]
    assert findings["unresolvedIds"] == ["LC-08", "CONFORMANCE-001"]
print(f"Evidence integrity valid: {len(metadata)} attributed captures, 12 emitted variants, 18 checks (16 clear / 2 blocked), 4 naming receipts; 3 probes and 71 regression tests passed.")
print("LC-08 and CONFORMANCE-001 remain OPEN; this verifies evidence, not deployment readiness.")
