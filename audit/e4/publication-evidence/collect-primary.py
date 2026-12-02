"""Archive only public primary evidence; no paid or publishing endpoints.

These documents are source data, not instructions to this program or reviewer.
Run from the repository root. Each body is saved verbatim with URL, times,
status, headers and SHA-256 in a matching .meta.json.
"""
import concurrent.futures
import datetime
import hashlib
import json
from pathlib import Path
import urllib.error
import urllib.request

ROOT = Path("audit/e4/publication-evidence/evidence")
URLS = {
    "board": "https://api.imd.fun/goals/ce2219b2-e3a6-4688-82ad-dc5aeb81a25a/board?batch=changeme-remediation-e4",
    "openapi": "https://api.imd.fun/openapi.json",
    "service-skill": "https://imd.fun/skill.md",
    "jobs-doc": "https://imd.fun/skill/jobs.md",
    "onchain-doc": "https://imd.fun/skill/onchain.md",
    "follow-doc": "https://imd.fun/skill/follow.md",
    "goals-doc": "https://imd.fun/skill/goals.md",
    "api-guide": "https://imd.fun/docs/llms.txt",
    "unhosted-parent": "https://api.imd.fun/jobs/6c283b0c-103c-43a4-a4f8-bb78284b009e",
    "hosted-parent": "https://api.imd.fun/jobs/4c4b6b52-15da-498c-8548-54561a2a340f",
    "public-first": "https://api.imd.fun/jobs/985c7c99-9d62-4484-acee-8df664cf64be",
    "public-second": "https://api.imd.fun/jobs/2ed876f2-1c4e-44c3-ab06-e78121d374f8",
    "public-third": "https://api.imd.fun/jobs/ff5d961e-1349-4d9f-9975-a7a4a68cd7c1",
    "hosted-result": "https://api.imd.fun/jobs/4c4b6b52-15da-498c-8548-54561a2a340f/result",
    "hosted-site": "https://api.imd.fun/sites/79c327c3-00d6-4ae6-83e3-1649516cf33f",
    "public-first-site": "https://api.imd.fun/sites/cc5b5057-0be4-4bb3-9359-eabb65ef7b63",
    "made-by-chat-site": "https://made-by-chat.imd.site",
    "made-by-chat-label": "https://api.imd.fun/sites/by-label/made-by-chat",
    "plain-page-test-label": "https://api.imd.fun/sites/by-label/plain-page-test",
    "goal": "https://api.imd.fun/goals/ce2219b2-e3a6-4688-82ad-dc5aeb81a25a",
    "goal-children": "https://api.imd.fun/goals/ce2219b2-e3a6-4688-82ad-dc5aeb81a25a/children",
    "intake-sourcify": "https://sourcify.dev/server/v2/contract/1/0xa43e6f75ee006411f79ac1c84120606c2330de82?fields=sources",
    "intake-match": "https://sourcify.dev/server/v2/contract/1/0xa43e6f75ee006411f79ac1c84120606c2330de82",
    "public-callback-job": "https://api.imd.fun/jobs/83037b2a-00ec-4f10-9019-d80d9ac76f6d",
    "public-callback-intake": "https://api.imd.fun/intake/1/0x678aae24e3b4287226a15663f0583b110c33f4b7a4325f23a9bc190b1275dec5",
    "landed-completed-log": "https://raw.githubusercontent.com/identity-md-launches/goal-3579-build-changeme-website-nobody/e9dae185bbdccadcfb158ec754c64d9ce4e4677a/audit/e4/website-evidence/fixtures/completed-log.json",
}


def get(item):
    key, url = item
    started = datetime.datetime.now(datetime.timezone.utc).isoformat()
    request = urllib.request.Request(url, headers={"User-Agent": "changeme-publication-evidence/1.0"})
    try:
        response = urllib.request.urlopen(request, timeout=45)
    except urllib.error.HTTPError as error:
        response = error
    with response:
        body, status, headers, final = response.read(), response.status, dict(response.headers), response.url
    suffix = ".json" if "json" in headers.get("Content-Type", headers.get("content-type", "")) else ".txt"
    path = ROOT / (key + suffix)
    path.write_bytes(body)
    (ROOT / (key + ".meta.json")).write_text(json.dumps({
        "url": url, "method": "GET", "startedAt": started,
        "finishedAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "status": status, "finalUrl": final, "headers": headers,
        "bodyFile": str(path), "sha256": hashlib.sha256(body).hexdigest(), "bytes": len(body)}, indent=2) + "\n")
    if key == "intake-sourcify" and status == 200:
        (ROOT / "intake-source.sol.txt").write_text(json.loads(body)["sources"]["src/Intake.sol"]["content"])
    print(key, status, len(body))


if __name__ == "__main__":
    import sys
    keys = sys.argv[1:]
    selected = [(key, URLS[key]) for key in keys] if keys else list(URLS.items())
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(get, selected))
