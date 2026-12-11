#!/usr/bin/env bash
# Check a milestone: ./scripts/check.sh <1-5>
# Runs from inside the cluster (the incident-service pod has Python), so your laptop needs only kubectl.
# Each LLM check costs ~3-6k tokens: on Groq's free tier run one check per minute.
source "$(dirname "$0")/lib.sh"
N="${1:-}"
[[ "$N" =~ ^[1-5]$ ]] || { echo "usage: $0 <1-5>"; exit 2; }

chat_check() {  # chat_check <milestone> : talks to campus-agent and asserts on the JSON it returns
  kubectl -n campus exec -i deploy/incident-service -- python - "$1" <<'PY'
import json, sys, uuid, urllib.request
BASE = "http://campus-agent.campus:8000"
def post(path, body):
    req = urllib.request.Request(BASE + path, json.dumps(body).encode(), {"Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(req, timeout=120))
def chat(student, msg, sid):
    d = post("/chat", {"student_id": student, "session_id": sid, "message": msg})
    tools = [t["name"] for t in d["tool_calls"]]
    print(f"  Q: {msg}\n  tools={tools} sources={len(d['sources'])} episodic={len(d['memory']['episodic'])} errors={d['errors']}")
    print("  A:", d["answer"][:220].replace("\n", " "))
    return d, tools
m, sid = sys.argv[1], f"check-{uuid.uuid4().hex[:8]}"
if m == "1":
    d, tools = chat("aarav", "What is the hostel fee?", sid)
    ok = "search_faqs" in tools and d["sources"] and not d["errors"]
    hint = "search_faqs must return FAQ results (rag.py, TODO M1)"
elif m == "2":
    d, tools = chat("diya", "Am I eligible for M.Sc Data Science?", sid)
    ok = "match_eligibility" in tools and not d["errors"]
    hint = "the agent must call match_eligibility over MCP (agent.py + campus-tools-mcp/server.py, TODO M2)"
else:
    chat("kabir", "Hi! My favourite subject is operations research. What MBA electives are there?", sid)
    e = post("/session/end", {"student_id": "kabir", "session_id": sid})
    print("  session saved:", e["saved"], "|", (e["summary"] or "")[:160])
    d, tools = chat("kabir", "What did we talk about last time?", sid + "-2")
    ok = e["saved"] and d["memory"]["episodic"]
    hint = "episodic memory must save and recall (memory.py + agent.py, TODO M3)"
print("PASS" if ok else f"FAIL: {hint}")
sys.exit(0 if ok else 1)
PY
}

case "$N" in
  1|2|3) say "Checking milestone $N (talks to campus-agent)"; chat_check "$N" ;;
  4) say "Checking milestone 4 (agent-doctor on kagent)"
     tools=$(kubectl -n kagent get agent agent-doctor -o jsonpath='{.spec.declarative.tools[*].mcpServer.toolNames}')
     ready=$(kubectl -n kagent get agent agent-doctor -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')
     echo "  tools: $tools"; echo "  Ready: $ready"
     for t in k8s_get_pod_logs k8s_get_events report_incident; do
       [[ "$tools" == *"$t"* ]] || { bad "FAIL: agent-doctor has no $t tool (k8s/kagent/agent-doctor.yaml, TODO M4)"; exit 1; }
     done
     [[ "$tools" =~ (apply|patch|delete|scale|exec) ]] && { bad "FAIL: agent-doctor must be READ-ONLY"; exit 1; }
     [ "$ready" = "True" ] || { bad "FAIL: agent-doctor is not Ready yet (kubectl -n kagent describe agent agent-doctor)"; exit 1; }
     ok "PASS" ;;
  5) say "Checking milestone 5: break Qdrant, read the campus-agent logs, fix it"
     kubectl -n campus scale deploy/qdrant --replicas=0 >/dev/null
     sleep 5; curl -s -X POST localhost:8000/chat -H "Content-Type: application/json" -d "{\"student_id\":\"aarav\",\"session_id\":\"check-5\",\"message\":\"What is the hostel fee?\"}" >/dev/null || true; sleep 2
     line=$(kubectl -n campus logs deploy/campus-agent --since=60s | grep "ERROR code=RAG_UNREACHABLE" | tail -1 || true)
     kubectl -n campus scale deploy/qdrant --replicas=1 >/dev/null
     echo "  log line: ${line:-<none>}"
     [[ "$line" == *"dependency=qdrant"*"target="*"detail="* ]] || { bad "FAIL: no structured ERROR line (config.py report_error, TODO M5)"; exit 1; }
     ok "PASS  (qdrant is scaling back to 1)" ;;
esac
