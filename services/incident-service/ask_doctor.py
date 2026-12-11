"""Send one question to agent-doctor over A2A and print its answer.

Runs inside the incident-service pod (it already has Python + httpx), so the
presenter's laptop needs nothing but kubectl:
    kubectl -n campus exec deploy/incident-service -- python ask_doctor.py "Is campus-agent healthy?"
"""
import json
import os
import sys
import uuid

import httpx

URL = os.getenv("DOCTOR_A2A_URL", "http://kagent-controller.kagent:8083/api/a2a/kagent/agent-doctor/")
question = " ".join(sys.argv[1:]) or "Is campus-agent healthy? Investigate and report."

body = {
    "jsonrpc": "2.0", "id": str(uuid.uuid4()), "method": "message/send",
    "params": {"message": {"role": "user", "messageId": str(uuid.uuid4()),
                           "parts": [{"kind": "text", "text": question}]}},
}
print(f">>> {question}\n(agent-doctor is investigating, this can take a minute...)\n", flush=True)
resp = httpx.post(URL, json=body, timeout=300)
resp.raise_for_status()
data = resp.json()
if "error" in data:
    sys.exit(f"A2A error: {json.dumps(data['error'])}")

result = data.get("result", {})
texts = []
# A2A returns either a Task (with artifacts, history and a status) or a single Message.
for artifact in result.get("artifacts", []):
    texts += [p.get("text", "") for p in artifact.get("parts", []) if p.get("kind") == "text"]
status = result.get("status", {})
if not texts and status.get("message"):
    texts = [p.get("text", "") for p in status["message"].get("parts", []) if p.get("kind") == "text"]
if status.get("state") == "failed":
    texts.insert(0, "agent-doctor FAILED:")
if not texts:
    for msg in [result] + result.get("history", [])[::-1]:
        if msg.get("role") == "agent":
            texts = [p.get("text", "") for p in msg.get("parts", []) if p.get("kind") == "text"]
            if texts:
                break
print("\n".join(t for t in texts if t) or json.dumps(result, indent=2)[:4000])
