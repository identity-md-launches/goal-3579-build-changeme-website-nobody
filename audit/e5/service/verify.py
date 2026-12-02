"""Verify archived service evidence offline from the checkout."""
import base64
import hashlib
import json
from pathlib import Path
import re
import sys


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
INTAKE = "0xa43e6f75ee006411f79ac1c84120606c2330de82"
IMD = "0xd34a99bc0f67ae1bbd63c660e6d0b0dd03e263b7"
REQUESTED = "0x1c521a43c9b0f72a335bc80a6918abce08af7949ebbd1c41fe2a576074379063"
FAILURE_HOOK = "0xf81fcc576dbae5cfe8e4207ac87f503fb624fad6e2ff5d8698580154cdf2772c"
COMPLETED = "0xd4ad2d2ef4e8ea9995103f34e322dbefb2534f3a52984a308f7db8e257b76fa1"
CONTENTHASH = "0xe379c1624ed7e714cc0937528a32359d69d5281337765313dba4e081b72d7578"


def require(condition, context):
    if not condition:
        raise ValueError(context)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def binary(value):
    require(value.startswith("0x"), "Missing hex prefix")
    return bytes.fromhex(value[2:])


def word(data, index):
    field = data[index * 32:(index + 1) * 32]
    require(len(field) == 32, "Truncated ABI word")
    return field


def dynamic(data, index):
    start = int.from_bytes(word(data, index), "big")
    size = int.from_bytes(data[start:start + 32], "big")
    end = start + 32 + size
    require(start % 32 == 0 and end <= len(data), "Invalid ABI dynamic field")
    return data[start + 32:end]


def one_log(logs, topic):
    matches = [log for log in logs if log["topics"][0] == topic]
    require(len(matches) == 1, f"Expected one log for {topic}")
    return matches[0]


def verify_references(inventory):
    references = inventory["references"]
    require(references and len(references) == len({ref["path"] for ref in references}),
            "Missing or duplicate evidence references")
    for ref in references:
        path = ROOT / ref["path"]
        require(path.resolve().is_relative_to(ROOT / "audit"), f"Reference outside audit: {path}")
        require(ref["source"].startswith("https://"), f"Missing provenance: {path}")
        require(digest(path.read_bytes()) == ref["sha256"], f"SHA-256 mismatch: {ref['path']}")
    report = (HERE / "REPORT.md").read_text()
    for target in re.findall(r"\]\(([^)]+)\)", report):
        if not target.startswith("https://"):
            path = (HERE / target.split("#", 1)[0]).resolve()
            require(path.is_relative_to(ROOT / "audit") and path.is_file(),
                    f"Broken report reference: {target}")
    return {ref["path"] for ref in references}


def verify_purchase(row, codes, hub):
    req = row["requestTx"]
    log = one_log(row["requestLogs"], REQUESTED)
    data = binary(log["data"])
    _, req_id, payer_topic, action_topic = log["topics"]
    payer = "0x" + payer_topic[-40:]
    action = binary(action_topic).rstrip(b"\0").decode()
    require(log["address"] == INTAKE and req_id == row["requestId"], f"Intake request: {req}")
    require(payer == row["payer"] == row["jobPaidBy"] != row["transactionFrom"],
            f"Payer identity: {req}")
    code = binary(codes[payer])
    require(len(code) == 2093 and digest(code) == row["payerCodeSha256"],
            f"Historical contract code: {req}")
    require(row["transactionTo"] == hub and word(data, 1)[-20:] == binary(hub),
            f"Hub and callback target: {req}")
    require(word(data, 3)[-20:] == binary(IMD)
            and int.from_bytes(word(data, 4), "big") == 500_000_000_000_000_000,
            f"Request amount or asset: {req}")
    failure = one_log(row["requestLogs"], FAILURE_HOOK)
    require(failure["address"] == INTAKE and failure["topics"][1] == req_id
            and word(binary(failure["data"]), 0)[:4] != bytes(4), f"Failure hook: {req}")
    body = json.loads(dynamic(data, 0))
    require(action == row["action"] == "job.open@job-1" and body == row["body"]
            and body["skill"] == "build-website" and body["host"] is True,
            f"Request body: {req}")
    require(row["parent"] is None and row["projectVersions"] == [row["jobId"]]
            and row["head"] == row["jobId"], f"Open-only project lineage: {req}")
    completion = row["completion"]
    site = row["site"]
    if completion is None:
        require(row["intakeState"] == "admitted" and row["jobState"] == "blocked"
                and site is None, f"Blocked project: {req}")
        return False
    log = one_log(completion["logs"], COMPLETED)
    data = binary(log["data"])
    require(log["address"] == INTAKE and log["topics"][1] == req_id
            and completion["receiptStatus"] == "0x1", f"Completion receipt: {req}")
    require(int.from_bytes(word(data, 0), "big") == completion["status"] == 0
            and word(data, 1) == binary(completion["resultHash"])
            and dynamic(data, 2).decode() == completion["uri"]
            and int.from_bytes(word(data, 3), "big") == 1 and completion["delivered"],
            f"Completion fields: {req}")
    raw = completion["rawUtf8"].encode()
    require(digest(raw) == completion["rawSha256"] and json.loads(raw)["jobId"] == row["jobId"]
            and completion["rawUrl"] == "https://imd-ipfs.xyz/ipfs/" + completion["uri"][7:],
            f"Raw proof bytes and source: {req}")
    require(any(log["address"] == hub and log["topics"][1] == req_id
                for log in completion["logs"]), f"Hub callback event: {req}")
    log = one_log(site["logs"], CONTENTHASH)
    contenthash = dynamic(binary(log["data"]), 0)
    cid = "b" + base64.b32encode(contenthash[2:]).decode().lower().rstrip("=")
    require(contenthash[:2] == bytes.fromhex("e301") and cid == site["cid"]
            and log["topics"][1] == site["node"] and site["receiptStatus"] == "0x1",
            f"Naming receipt: {req}")
    return True


def verify_checks(checks, adam, controls):
    expectations = {
        "open": (None, None),
        "continue": (controls["hostedPayer"], None),
        "override-before-success-hosted": (None, "send ipfs: true"),
        "override-before-success-unhosted": (controls["unhostedPayer"], None),
        "stale": (None, controls["head"]),
        "adam-continue": (adam["payer"], None),
        "adam-override-before-success-hosted": (None, "send ipfs: true"),
    }
    require(set(checks) == set(expectations), "Free check coverage")
    for name, (owner, blocker) in expectations.items():
        check = checks[name]
        raw = check["responseUtf8"]
        response = json.loads(raw)
        require(check["httpStatus"] == 200 and digest(raw.encode()) == check["responseSha256"]
                and response.get("owner") == owner and response["action"] == check["request"]["action"],
                f"Free check receipt: {name}")
        blockers = response["blockers"]
        if blocker is None:
            require(not blockers, f"Unexpected blocker: {name}")
        else:
            require(len(blockers) == 1 and blockers[0]["code"] == "invalid_input"
                    and blocker in blockers[0]["detail"], f"Expected blocker: {name}")
        if name in {"open", "continue", "override-before-success-hosted",
                    "override-before-success-unhosted"}:
            folder = ROOT / "audit/e4/publication-evidence/evidence/request-check"
            require(check["request"] == json.loads((folder / f"{name}.input.json").read_bytes()),
                    f"E4 request replay: {name}")
        if name.startswith("adam-"):
            require(check["request"]["input"]["parentJobId"] == adam["jobId"],
                    f"Contract-owned parent: {name}")



def verify_e4_projects(controls, references):
    for entry in controls:
        path = entry["jobReference"]
        require(path in references, f"Unpinned job record: {path}")
        job = json.loads((ROOT / path).read_bytes())
        require(entry["payer"] == job["paidBy"] and entry["parent"] == job["parentJobId"]
                and entry["head"] == job["project"]["head"], f"E4 lineage: {path}")
        site = entry["publication"]
        if site is None:
            require(job["site"] is None and entry["namingReceiptReference"] is None,
                    f"E4 unhosted control: {path}")
            continue
        receipt_path = entry["namingReceiptReference"]
        require(receipt_path in references, f"Unpinned naming receipt: {path}")
        receipt = json.loads((ROOT / receipt_path).read_bytes())["result"]
        require(receipt["transactionHash"] == site["namingTxHash"] == job["site"]["txHash"]
                and int(receipt["blockNumber"], 16) == site["blockNumber"]
                and job["site"]["cid"] == site["eventCid"], f"E4 naming receipt: {path}")


def main():
    inventory = json.loads((HERE / "inventory.json").read_bytes())
    references = verify_references(inventory)
    verify_e4_projects(inventory["e4Projects"], references)
    records = json.loads((HERE / "records.json").read_bytes())
    purchases = records["websiteBuyerRecords"]
    codes = records["payerCode"]
    hub = records["discoveryLeads"]["buyer"]["deployment"]["artifact"]["address"]
    ids = inventory["websiteBuyerRequests"]
    require([row["requestTx"] for row in purchases] == ids and len(set(ids)) == len(ids) == 7,
            "WebsiteBuyer index coverage")
    completed = sum(verify_purchase(row, codes, hub) for row in purchases)
    require(len(codes) == 4 and completed == 6, "Contract-payer or completion count")
    adam = next(row for row in purchases if row["jobId"].startswith("83037b2a-"))
    fixture = ROOT / "audit/e4/website-evidence/fixtures/83037b2a-result.json"
    require(adam["completion"]["rawUtf8"].encode() == fixture.read_bytes(), "E4 raw proof drift")
    verify_checks(records["freeChecks"], adam, inventory["e4Controls"])
    print(f"Verified {len(references)} evidence digests, {len(ids)} contract-paid opens, "
          f"{completed} proof/naming pairs, and {len(records['freeChecks'])} free checks.")
    print("Offline evidence integrity passed. GATE-ORDER-01 remains open.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError, IndexError, StopIteration) as error:
        sys.exit(f"Evidence verification failed: {error}")
