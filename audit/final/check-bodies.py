"""Read-only request validation; never submits paid jobs. Run at repo root."""
import concurrent.futures
import hashlib
import json
from pathlib import Path
import urllib.error
import urllib.request


def check(path):
    data = path.read_bytes()
    request = urllib.request.Request("https://api.imd.fun/requests/check", data=data,
                                     headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=45) as response:
            status, body = response.status, response.read()
    except urllib.error.HTTPError as error:
        status, body = error.code, error.read()
    return {"inputFile": str(path), "inputSha256": hashlib.sha256(data).hexdigest(),
            "httpStatus": status, "response": json.loads(body)}


files = sorted(Path("test/body/receipts").glob("*.input.json"))
files.append(Path("audit/repairs/recovery.input.json"))
with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
    results = list(pool.map(check, files))
Path("audit/final/evidence/body-checks.json").write_text(json.dumps(results, indent=2) + "\n")
for result in results:
    print(result["inputFile"], result["httpStatus"], result["response"].get("blockers"))
# Assert the observed compatibility matrix, NOT that every body is release-ready.
assert len(results) == 6
for result in results:
    assert result["httpStatus"] == 200
    blockers = result["response"]["blockers"]
    if "hosted-parent" in result["inputFile"]:
        assert len(blockers) == 1 and blockers[0]["code"] == "invalid_input"
    else:
        assert blockers == []
