# Shared helpers, sourced by the other scripts. Not meant to be run directly.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

KAGENT_VERSION="0.10.7"
QDRANT_IMAGE="qdrant/qdrant:v1.20.3"
APP_IMAGES="pdu/campus-agent:0.1.0 pdu/campus-tools-mcp:0.1.0 pdu/incident-service:0.1.0"
OBS_IMAGES="otel/opentelemetry-collector:0.167.0 jaegertracing/jaeger:2.23.0"
ADDON_IMAGES="prom/prometheus:v3.17.0 grafana/loki:3.7.11 grafana/grafana:13.3.3"

bold() { printf "\033[1m%s\033[0m\n" "$*"; }
step() { printf "\n\033[1;34m==> %s\033[0m\n" "$*"; }
ok()   { printf "  \033[32m✔\033[0m %s\n" "$*"; }
bad()  { printf "  \033[31m✘\033[0m %s\n" "$*"; }
say()  { printf "\n\033[1;33m%s\033[0m\n" "$*"; }   # presenter-facing banner

load_env() {
  [ -f .env ] || { bad ".env not found. Run: cp .env.example .env  and add your LLM_API_KEY"; exit 1; }
  set -a; . ./.env; set +a
  LLM_PROVIDER="${LLM_PROVIDER:-groq}"; LLM_MODEL="${LLM_MODEL:-openai/gpt-oss-120b}"
  SEARCH_MODE="${SEARCH_MODE:-online}"; LLM_REASONING_EFFORT="${LLM_REASONING_EFFORT:-}"
  DOCTOR_LLM_MODEL="${DOCTOR_LLM_MODEL:-$LLM_MODEL}"
  [ -n "${LLM_API_KEY:-}" ] || { bad "LLM_API_KEY is empty in .env"; exit 1; }
}

# llm-secret (campus) and kagent-llm (kagent) are separate on purpose:
# scenario 3 breaks only the campus one, so agent-doctor keeps working.
apply_secrets() {
  kubectl create namespace kagent --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  kubectl -n campus create secret generic llm-secret \
    --from-literal=LLM_PROVIDER="$LLM_PROVIDER" --from-literal=LLM_MODEL="$LLM_MODEL" \
    --from-literal=LLM_API_KEY="$LLM_API_KEY" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  kubectl -n kagent create secret generic kagent-llm \
    --from-literal=LLM_API_KEY="$LLM_API_KEY" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  kubectl -n campus create configmap campus-config \
    --from-literal=SEARCH_MODE="$SEARCH_MODE" --from-literal=LLM_REASONING_EFFORT="$LLM_REASONING_EFFORT" \
    --dry-run=client -o yaml | kubectl apply -f - >/dev/null
}

# load_public_images <image...> : pull if missing, then copy into the kind node (falls back to the node pulling it).
load_public_images() {
  for img in "$@"; do
    docker image inspect "$img" >/dev/null 2>&1 || docker pull -q "$img" >/dev/null || true
    kind load docker-image "$img" --name campus >/dev/null 2>&1 && ok "$img" || ok "$img (the kind node will pull it)"
  done
}

# ui_hint <name> <port> <namespace> <service> <servicePort> : clusters created before the port was added to
# k8s/kind-config.yaml cannot map it, so print a port-forward fallback when localhost does not answer.
ui_hint() {
  if curl -s -o /dev/null --max-time 2 "http://localhost:$2"; then ok "$1: http://localhost:$2"
  else ok "$1: kubectl -n $3 port-forward svc/$4 $2:$5   then open http://localhost:$2"; fi
}

# The kagent chart has no nodePort setting and every helm upgrade resets the Service to ClusterIP,
# so call this after each install or upgrade to keep http://localhost:8082 working.
expose_kagent_ui() {
  kubectl -n kagent patch svc kagent-ui --type merge \
  -p '{"spec":{"type":"NodePort","ports":[{"name":"ui","port":8080,"targetPort":8080,"nodePort":30882}]}}' >/dev/null \
  && ok "kagent UI exposed on localhost:8082" || bad "could not expose kagent UI (kubectl -n kagent port-forward svc/kagent-ui 8082:8080)"
}

run_seed_job() {
  kubectl -n campus delete job seed-faqs --ignore-not-found >/dev/null
  kubectl apply -f k8s/campus/seed-job.yaml >/dev/null
  kubectl -n campus wait --for=condition=complete job/seed-faqs --timeout=300s >/dev/null
  kubectl -n campus logs job/seed-faqs | grep seeded || true
}

# send_chat <student> <message> : ask campus-agent a question from inside the cluster and print
# what the student sees, which tools ran and any errors (used by break scenarios 6 and 7).
send_chat() {
  kubectl -n campus exec -i deploy/incident-service -- python - "$1" "$2" <<'PY'
import json, sys, uuid, urllib.request
body = {"student_id": sys.argv[1], "session_id": f"break-{uuid.uuid4().hex[:8]}", "message": sys.argv[2]}
req = urllib.request.Request("http://campus-agent.campus:8000/chat", json.dumps(body).encode(),
                             {"Content-Type": "application/json"})
d = json.load(urllib.request.urlopen(req, timeout=180))
print(f"  Student: {sys.argv[2]}")
print(f"  Tools:   {[t['name'] for t in d['tool_calls']]}  tokens={d['tokens']}")
print(f"  Errors:  {d['errors']}")
print(f"  Agent:   {d['answer'][:300]}")
PY
}
