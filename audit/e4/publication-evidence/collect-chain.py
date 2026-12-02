"""Public, read-only Ethereum observations with exact JSON-RPC inputs/responses.

Historical transactions come from the saved public site records. No account,
credentials, signer, eth_send*, state overrides, quotes or paid orders are used.
"""
import base64
import datetime
import hashlib
import json
from pathlib import Path
import urllib.request

EVIDENCE = Path("audit/e4/publication-evidence/evidence")
DEST = EVIDENCE / "rpc"
DEST.mkdir(exist_ok=True)
RPC = "https://ethereum-rpc.publicnode.com"
REGISTRY = "0x00000000000C2E074eC69A0dFb2997BA6C7d2e1e"
ALLOWED = {"eth_chainId", "eth_getBlockByNumber", "web3_sha3", "eth_call",
           "eth_getCode", "eth_getTransactionReceipt", "eth_getTransactionByHash"}


def rpc(name, method, params):
    assert method in ALLOWED
    data = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}, separators=(",", ":")).encode()
    started = datetime.datetime.now(datetime.timezone.utc).isoformat()
    request_file = DEST / (name + ".request.json")
    request_file.write_bytes(data)
    request = urllib.request.Request(RPC, data=data, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=45) as response:
        status, body, headers = response.status, response.read(), dict(response.headers)
    response_file = DEST / (name + ".response.json")
    response_file.write_bytes(body)
    (DEST / (name + ".meta.json")).write_text(json.dumps({
        "url": RPC, "method": "POST", "rpcMethod": method, "startedAt": started,
        "finishedAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "requestFile": str(request_file), "requestSha256": hashlib.sha256(data).hexdigest(),
        "status": status, "headers": headers, "bodyFile": str(response_file),
        "sha256": hashlib.sha256(body).hexdigest(), "bytes": len(body)}, indent=2) + "\n")
    decoded = json.loads(body)
    assert "error" not in decoded, decoded
    return decoded["result"]


hashes = {}


def keccak(label, raw):
    key = raw.hex()
    if key not in hashes:
        hashes[key] = rpc("hash-" + label, "web3_sha3", ["0x" + key])
    return hashes[key]


def namehash(name):
    node = bytes(32)
    for label in reversed(name.split(".")):
        lh = bytes.fromhex(keccak("label-" + label, label.encode())[2:])
        node = bytes.fromhex(keccak("node-" + label, node + lh)[2:])
    return "0x" + node.hex()


def call(name, to, data, block):
    return rpc(name, "eth_call", [{"to": to, "data": data}, block])


def read_name(key, name, block):
    node = namehash(name)
    owner = call(key + "-owner", REGISTRY, "0x02571be3" + node[2:], block)
    resolver = call(key + "-resolver", REGISTRY, "0x0178b8bf" + node[2:], block)
    result = {"name": name, "node": node, "block": block,
              "owner": "0x" + owner[-40:], "resolver": "0x" + resolver[-40:]}
    if int(resolver, 16):
        code = bytes.fromhex(rpc(key + "-resolver-code", "eth_getCode", [result["resolver"], block])[2:])
        result["resolverCodeBytes"] = len(code)
        result["resolverCodeSha256"] = hashlib.sha256(code).hexdigest()
        encoded = call(key + "-contenthash", result["resolver"], "0xbc1c58d1" + node[2:], block)
        raw = bytes.fromhex(encoded[2:])
        offset = int.from_bytes(raw[:32], "big")
        length = int.from_bytes(raw[offset:offset + 32], "big")
        payload = raw[offset + 32:offset + 32 + length]
        assert len(payload) == length
        result["contenthash"] = "0x" + payload.hex()
        if payload.startswith(bytes.fromhex("e3010170")):
            result["cid"] = "b" + base64.b32encode(payload[2:]).decode().lower().rstrip("=")
    else:
        result["contenthashObservation"] = "No exact-node resolver; no contenthash call made."
    return result


chain = rpc("chain-id", "eth_chainId", [])
assert chain == "0x1"
head = rpc("snapshot-block", "eth_getBlockByNumber", ["latest", False])
block = head["number"]
observations = [read_name("current-made-by-chat", "made-by-chat.identitymd.eth", block),
                read_name("current-parent", "identitymd.eth", block),
                read_name("current-public-example", "plain-page-test.identitymd.eth", block)]
assert observations[0]["node"] == "0xc6b13660620ed6a877c2494c7be2cdfdd507666f344d3c004656e51cb7fe5fc8"
topic = keccak("contenthash-event", b"ContenthashChanged(bytes32,bytes)")
selector = keccak("set-contenthash", b"setContenthash(bytes32,bytes)")[:10]
history = []
for key in ("public-first", "public-second", "public-third", "hosted-parent"):
    job = json.loads((EVIDENCE / (key + ".json")).read_text())
    site = job["site"]
    receipt = rpc(key + "-naming-receipt", "eth_getTransactionReceipt", [site["txHash"]])
    tx = rpc(key + "-naming-tx", "eth_getTransactionByHash", [site["txHash"]])
    assert receipt["status"] == "0x1" and int(receipt["blockNumber"], 16) == site["blockNumber"]
    named_block = receipt["blockNumber"]
    node = namehash(site["ensName"])
    events = [log for log in receipt["logs"] if log["topics"][:2] == [topic, node]]
    assert len(events) == 1
    raw = bytes.fromhex(events[0]["data"][2:])
    payload = raw[64:64 + int.from_bytes(raw[32:64], "big")]
    assert payload.startswith(bytes.fromhex("e3010170"))
    event_cid = "b" + base64.b32encode(payload[2:]).decode().lower().rstrip("=")
    assert event_cid == site["cid"]
    bh = rpc(key + "-naming-block", "eth_getBlockByNumber", [named_block, False])
    history.append({"sourceJob": key, "jobId": job["id"], "state": job["state"],
                    "siteStatus": site["status"], "jobUpdatedAt": job["updatedAt"],
                    "siteCreatedAt": site["createdAt"], "pinnedAt": site["pinnedAt"],
                    "namedAt": site["namedAt"], "namedBlockTime": datetime.datetime.fromtimestamp(int(bh["timestamp"], 16), datetime.timezone.utc).isoformat(),
                    "namingTxHash": site["txHash"], "blockNumber": site["blockNumber"],
                    "transactionTo": tx["to"], "transactionSelector": tx["input"][:10],
                    "isDirectSetContenthash": tx["input"][:10] == selector,
                    "ensName": site["ensName"], "node": node,
                    "eventResolver": events[0]["address"], "eventLogIndex": events[0]["logIndex"],
                    "eventContenthash": "0x" + payload.hex(), "eventCid": event_cid})
summary = {"chainId": 1, "rpc": RPC, "snapshotBlock": int(block, 16),
           "snapshotBlockHash": head["hash"],
           "snapshotBlockTime": datetime.datetime.fromtimestamp(int(head["timestamp"], 16), datetime.timezone.utc).isoformat(),
           "currentNames": observations, "publicationHistory": history,
           "limitation": "Public plain-page-test examples demonstrate a service lifecycle, not an executed Changeme order or guaranteed timing. Exact-node reads do not establish wildcard/CCIP behavior. Historical eth_call was unavailable (PublicNode HTTP 403: archive requires a personal token; dRPC HTTP 403: error code 1010). Historical contenthash values below are decoded naming receipt logs, not claimed archive state reads."}
(EVIDENCE / "publication-chain.json").write_text(json.dumps(summary, indent=2) + "\n")
print("Mainnet snapshot", summary["snapshotBlock"], "made-by-chat resolver", observations[0]["resolver"])
for row in history:
    print(row["jobId"], row["blockNumber"], row["eventCid"])
