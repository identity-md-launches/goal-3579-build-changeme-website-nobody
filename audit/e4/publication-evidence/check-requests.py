"""Unpaid /requests/check only. Keep exact inputs, response bytes and HTTP metadata.

Run from the repository root after capture-bodies.py. This checks compatibility;
it does not demand that known incompatible variants suddenly become accepted.
"""
import concurrent.futures
import datetime
import hashlib
import json
from pathlib import Path
import urllib.error
import urllib.request

ROOT = Path("audit/e4/publication-evidence")
EVIDENCE = ROOT / "evidence"
DEST = EVIDENCE / "request-check"
DEST.mkdir(exist_ok=True)
URL = "https://api.imd.fun/requests/check"
manifest = json.loads((EVIDENCE / "emitted-bodies.json").read_text())
inputs = [(x["variant"], Path(x["inputFile"]), "emitted") for x in manifest["variants"]]
inputs += [("fixture-" + p.name.removesuffix(".input.json"), p, "existing-fixture")
           for p in sorted(Path("test/body/receipts").glob("*.input.json"))]
inputs += [("fixture-recovery", Path("audit/repairs/recovery.input.json"), "existing-fixture")]


def check(item):
    name, source, kind = item
    raw = source.read_bytes()
    started = datetime.datetime.now(datetime.timezone.utc).isoformat()
    request_path = DEST / (name + ".input.json")
    request_path.write_bytes(raw)
    request = urllib.request.Request(URL, data=raw, headers={
        "Content-Type": "application/json", "User-Agent": "changeme-publication-evidence/1.0"})
    try:
        response = urllib.request.urlopen(request, timeout=45)
    except urllib.error.HTTPError as error:
        response = error
    with response:
        status, body, headers, final_url = response.status, response.read(), dict(response.headers), response.url
    response_path = DEST / (name + ".response.json")
    response_path.write_bytes(body)
    metadata = {"url": URL, "method": "POST", "startedAt": started,
                "finishedAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
                "sourceInput": str(source), "kind": kind, "requestFile": str(request_path),
                "requestSha256": hashlib.sha256(raw).hexdigest(), "status": status,
                "finalUrl": final_url, "headers": headers, "bodyFile": str(response_path),
                "sha256": hashlib.sha256(body).hexdigest(), "bytes": len(body)}
    (DEST / (name + ".meta.json")).write_text(json.dumps(metadata, indent=2) + "\n")
    parsed = json.loads(body)
    return {"variant": name, "kind": kind, "httpStatus": status,
            "inputFile": str(request_path), "inputSha256": metadata["requestSha256"],
            "responseFile": str(response_path), "responseSha256": metadata["sha256"],
            "action": parsed.get("action"), "owner": parsed.get("owner"),
            "blockers": parsed.get("blockers"), "judged": parsed.get("judged")}


with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
    results = list(pool.map(check, inputs))
(EVIDENCE / "request-checks.json").write_text(json.dumps(results, indent=2) + "\n")
for result in results:
    print(result["variant"], result["httpStatus"], json.dumps(result["blockers"]))
# Assertions are filled from the evidence rather than treating HTTP 200 as success.
assert len(results) == 18
for result in results:
    assert result["httpStatus"] == 200
    if result["variant"] in ("override-before-success-hosted", "fixture-explicit-before-success-hosted-parent"):
        assert len(result["blockers"]) == 1 and result["blockers"][0]["code"] == "invalid_input"
        assert "ipfs: true" in result["blockers"][0]["detail"]
    else:
        assert result["blockers"] == [], result
print("Expected compatibility matrix confirmed; blockers remain unresolved.")
