"""Offline comparison against retained landed-target data and public API evidence."""
import datetime
import hashlib
import json
from pathlib import Path

E = Path("audit/e4/publication-evidence/evidence")
START = "183f60ba8cee511c5163ad058d1a141c2dfce78a"
LANDED = "e9dae185bbdccadcfb158ec754c64d9ce4e4677a"
before = (E / "reviewed-source/src/Changeme.sol").read_text()
after = (E / "landed/Changeme.txt").read_text()


def section(source, name):
    start = source.index("    function " + name + "(")
    end = source.find("\n    function ", start + 1)
    return source[start:end if end != -1 else len(source)]


equality = {name: section(before, name) == section(after, name)
            for name in ("retry", "save", "onResult", "_order")}
equality.update({"OrderBody.sol": (E / "reviewed-source/src/body/OrderBody.sol").read_bytes() == (E / "landed/OrderBody.txt").read_bytes(),
                 "VersionCids.sol": (E / "reviewed-source/src/version/VersionCids.sol").read_bytes() == (E / "landed/VersionCids.txt").read_bytes()})
assert all(equality.values())
(E / "landed-comparison.json").write_text(json.dumps({
    "reviewedCommit": START, "landedCommit": LANDED, "byteEquality": equality,
    "limitation": "Local tests remain pinned to reviewedCommit; only listed publication functions and complete encoder/version files were compared to raw source at the landed commit. Proof changes belong to proof-fix."}, indent=2) + "\n")

log_path = E / "landed-completed-log.txt"
assert hashlib.sha256(log_path.read_bytes()).hexdigest() == "5e9e4402a9a03db0cfe3f3eba7b2ad8a7765d2dbf4f858842a4d7be374a484a3"
logs = json.loads(log_path.read_text())
api = json.loads((E / "public-callback-intake.json").read_text())["entries"][0]
job = json.loads((E / "public-callback-job.json").read_text())
assert api["admission"]["result"]["jobId"] == job["id"] == "83037b2a-00ec-4f10-9019-d80d9ac76f6d"
log = next(row for row in logs if row["topics"][1] == api["requestId"])
assert log["transactionHash"] == api["completion"]["txHash"]
assert log["address"] == api["intake"] == "0xa43e6f75ee006411f79ac1c84120606c2330de82"
raw = bytes.fromhex(log["data"][2:])
status = int.from_bytes(raw[:32], "big")
result_hash = "0x" + raw[32:64].hex()
offset = int.from_bytes(raw[64:96], "big")
delivered = int.from_bytes(raw[96:128], "big") == 1
uri_length = int.from_bytes(raw[offset:offset + 32], "big")
uri = raw[offset + 32:offset + 32 + uri_length].decode()
assert api["completion"]["state"] == "confirmed"
assert status == api["completion"]["status"] == 0
assert delivered == api["completion"]["delivered"] is True
assert result_hash == api["completion"]["resultHash"] and uri == api["completion"]["uri"]
completion_block = int(log["blockNumber"], 16)
assert completion_block == 26217478
assert job["site"]["status"] == "named" and job["site"]["blockNumber"] == 26217481
assert completion_block < job["site"]["blockNumber"]
summary = {"jobId": job["id"], "completionTransaction": log["transactionHash"],
           "completionBlock": completion_block, "delivered": delivered, "status": status,
           "completionBlockTime": datetime.datetime.fromtimestamp(int(log["blockTimestamp"], 16), datetime.timezone.utc).isoformat(),
           "resultHash": result_hash, "uri": uri, "publisherRecord": job["site"],
           "namingTransaction": job["site"]["txHash"], "namingBlock": job["site"]["blockNumber"],
           "completionPrecedesNamingByBlocks": job["site"]["blockNumber"] - completion_block,
           "logProvenance": "Completed log captured by website-evidence from BlockPI, retained in its landed commit and fetched byte-for-byte at pinned GitHub commit. Cross-checked here against fresh primary Intake API and job/site API.",
           "limitation": "This is an older automatically hosted .site.identitymd.eth example, not exact made-by-chat named hosting or a Changeme order. This worker's PublicNode receipt probes returned null and BlockPI receipt probes HTTP 403. No independent re-fetch of the older receipt succeeded here; exact inputs/results retained."}
(E / "callback-publication.json").write_text(json.dumps(summary, indent=2) + "\n")
print("Landed source comparison: complete body/version files and retry/save/onResult/_order are byte-identical.")
print("Public example: delivered completion block 26217478 precedes publisher-record naming block 26217481 by 3 blocks; log/API association confirmed.")
