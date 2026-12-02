"""Public HTTP availability evidence, not a browser/wallet conformance test."""
import concurrent.futures
import hashlib
import json
from pathlib import Path
import re
import urllib.error
import urllib.request


def probe(url):
    try:
        with urllib.request.urlopen(url, timeout=30) as response:
            status, body, final_url = response.status, response.read(), response.url
    except urllib.error.HTTPError as error:
        status, body, final_url = error.code, error.read(), url
    title = re.search(b"<title[^>]*>(.*?)</title>", body, re.I | re.S)
    return {"url": url, "finalUrl": final_url, "httpStatus": status,
            "bytes": len(body), "sha256": hashlib.sha256(body).hexdigest(),
            "title": title.group(1).decode(errors="replace") if title else None,
            "iframeCount": len(re.findall(b"<iframe", body, re.I))}


urls = ["https://changeme.imd.site", "https://made-by-chat.imd.site",
        "https://fivewords.imd.site"]
with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
    results = list(pool.map(probe, urls))
Path("audit/final/evidence/site-probes.json").write_text(json.dumps(results, indent=2) + "\n")
for result in results:
    print(result["url"], result["httpStatus"], result["title"])
# Capturing HTTP 404 successfully does not establish goal conformance.
