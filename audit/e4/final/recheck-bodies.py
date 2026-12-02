"""Re-emit the landed matrix locally and replay its exact inputs against the unpaid checker."""
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess

FINAL = Path("audit/e4/final")
REPAIR = Path("audit/e4/publication-repair")
EARLIER = Path("audit/e4/publication-evidence/evidence")
SCRATCH = Path("test/scratch/e4-final-bodies")
URL = "https://api.imd.fun/requests/check"


def capture():
    SCRATCH.mkdir(parents=True, exist_ok=True)
    probe = SCRATCH / "EmissionProbe.t.sol"
    template = (REPAIR / "EmissionProbe.sol.txt").read_text()
    probe.write_text(template.replace("__PUBLIC_RESULT_HEX__", (EARLIER / "hosted-result.json").read_bytes().hex()))
    try:
        log = subprocess.check_output(
            ["forge", "test", "--offline", "--use", "tools/solc/solc-linux-amd64-v0.8.28",
             "--out", str(SCRATCH / "out"), "--cache-path", str(SCRATCH / "cache"),
             "--match-path", str(probe), "-vvvv"], text=True
        )
    finally:
        probe.unlink()
    actions = dict(re.findall(r"^\s*E4_ACTION_([a-z-]+): 0x([0-9a-f]+)\s*$", log, re.M))
    bodies = dict(re.findall(r"^\s*E4_BODY_([a-z-]+): 0x([0-9a-f]+)\s*$", log, re.M))
    assert len(bodies) == 13 and actions.keys() == bodies.keys()
    return actions, bodies


def check(item):
    name, raw = item
    raw_response = subprocess.check_output(
        ["curl", "-sS", "--max-time", "30", "--write-out", "\n%{http_code}",
         "-H", "Content-Type: application/json", "--data-binary", "@-", URL],
        input=raw,
    )
    payload, status = raw_response.rsplit(b"\n", 1)
    return {
        "variant": name, "inputSha256": sha256(raw).hexdigest(),
        "httpStatus": int(status), "responseSha256": sha256(payload).hexdigest(),
        "responseText": payload.decode("utf-8"),
    }


actions, bodies = capture()
variants = json.loads((REPAIR / "evidence/emitted-bodies.json").read_text())["variants"]
inputs = {}
for variant in variants:
    name = variant["variant"]
    body = bytes.fromhex(bodies[name])
    action = bytes.fromhex(actions[name]).rstrip(b"\0").decode()
    assert action == variant["action"] and body == Path(variant["bodyFile"]).read_bytes(), name
    envelope = b'{"action":' + json.dumps(action.split("@")[0]).encode() + b',"input":' + body + b'}'
    assert envelope == Path(variant["inputFile"]).read_bytes(), name
    inputs[name] = envelope

with ThreadPoolExecutor(max_workers=4) as pool:
    results = list(pool.map(check, inputs.items()))
(FINAL / "body-rechecks.json").write_text(json.dumps({"url": URL, "checks": results}, indent=2) + "\n")
for item in results:
    print(item["variant"], item["httpStatus"], json.loads(item["responseText"]).get("blockers"))
assert all(item["httpStatus"] == 200 for item in results)
for item in results:
    blockers = json.loads(item["responseText"])["blockers"]
    if item["variant"] == "override-before-success-hosted":
        assert len(blockers) == 1 and blockers[0]["code"] == "invalid_input"
        assert "ipfs: true" in blockers[0]["detail"]
    else:
        assert blockers == [], item["variant"]
