"""Run a local emission probe, retaining exact Requested body bytes. No network."""
import hashlib
import json
from pathlib import Path
import re
import subprocess

ROOT = Path("audit/e4/publication-repair")
EVIDENCE = ROOT / "evidence"
SCRATCH = Path("test/scratch/publication-repair")
SCRATCH.mkdir(parents=True, exist_ok=True)
source = (ROOT / "EmissionProbe.sol.txt").read_text()
proof_path = Path("audit/e4/publication-evidence/evidence/hosted-result.json")
proof = proof_path.read_bytes()
assert json.loads(proof)["jobId"] == "4c4b6b52-15da-498c-8548-54561a2a340f"
probe = SCRATCH / "EmissionProbe.t.sol"
probe.write_text(source.replace("__PUBLIC_RESULT_HEX__", proof.hex()))
command = ["forge", "test", "--offline", "--use", "tools/solc/solc-linux-amd64-v0.8.28",
           "--out", str(SCRATCH / "out"), "--cache-path", str(SCRATCH / "cache"),
           "--match-path", str(probe), "-vvvv"]
try:
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
finally:
    probe.unlink()
(SCRATCH / "emission-probe.txt").write_bytes(result.stdout)
print(result.stdout.decode()[-2500:])
assert result.returncode == 0, "local probe failed; see scratch emission-probe.txt"
raw = result.stdout.decode()
actions = dict(re.findall(r"^\s*E4_ACTION_([a-z-]+): (0x[0-9a-f]+)\s*$", raw, re.M))
bodies = dict(re.findall(r"^\s*E4_BODY_([a-z-]+): (0x[0-9a-f]+)\s*$", raw, re.M))
assert len(actions) == len(bodies) == 13, (len(actions), len(bodies))
output = EVIDENCE / "bodies"
output.mkdir(parents=True, exist_ok=True)
manifest = []
for variant, body_hex in bodies.items():
    body = bytes.fromhex(body_hex[2:])
    action = bytes.fromhex(actions[variant][2:]).rstrip(b"\0").decode()
    assert action in ("job.open@job-1", "job.continue@job-1")
    parsed = json.loads(body)
    assert json.dumps(parsed, separators=(",", ":")).encode() == body
    path = output / (variant + ".body.json")
    path.write_bytes(body)
    # Embed the body bytes verbatim, rather than serializing them again.
    envelope = b'{"action":' + json.dumps(action.split("@")[0]).encode() + b',"input":' + body + b'}'
    input_path = output / (variant + ".input.json")
    input_path.write_bytes(envelope)
    manifest.append({"variant": variant, "actionTopic": actions[variant], "action": action,
                     "bodyFile": str(path), "bodySha256": hashlib.sha256(body).hexdigest(),
                     "inputFile": str(input_path), "inputSha256": hashlib.sha256(envelope).hexdigest(),
                     "ipfs": parsed["ipfs"], "parentJobId": parsed.get("parentJobId")})
by_name = {x["variant"]: x for x in manifest}
for left, right in [("open", "empty-retry-before-success"),
                    ("open", "empty-retry-after-pre-success-overrides"),
                    ("continue", "empty-retry-after-success"),
                    ("continue", "empty-retry-after-post-success-overrides")]:
    assert by_name[left]["bodySha256"] == by_name[right]["bodySha256"]
(EVIDENCE / "emitted-bodies.json").write_text(json.dumps({
    "command": command, "exitCode": result.returncode,
    "probeTemplateSha256": hashlib.sha256((ROOT / "EmissionProbe.sol.txt").read_bytes()).hexdigest(),
    "generatedProbeSha256": hashlib.sha256(source.replace("__PUBLIC_RESULT_HEX__", proof.hex()).encode()).hexdigest(),
    "proofFile": str(proof_path),
    "proofSha256": hashlib.sha256(proof).hexdigest(),
    "limitation": "Local mock Intake/token/callback. Real public result bytes, but the resultHash association is mocked. No paid requests or live authorization tested.",
    "variants": manifest}, indent=2) + "\n")
print(f"Captured {len(manifest)} actual Requested bodies; empty-retry equality verified")
