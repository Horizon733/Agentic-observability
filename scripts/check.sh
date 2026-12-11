#!/usr/bin/env bash
# Check a milestone: ./scripts/check.sh <1-5>
# Runs its HTTP calls from inside the cluster (the incident-service pod has Python), so your laptop needs only kubectl.
# Checks 1 and 2 ask the agent one question (~3-4k LLM tokens): on Groq's free tier run one check per minute.
source "$(dirname "$0")/lib.sh"
N="${1:-}"
[[ "$N" =~ ^[1-5]$ ]] || { echo "usage: $0 <1-5>"; exit 2; }

# in_cluster <check> : the Python below talks to campus-agent, Jaeger, Prometheus, Loki and Grafana by Service name.
in_cluster() {
  kubectl -n campus exec -i deploy/incident-service -- python - "$1" <<'PY'
import datetime as dt, json, sys, time, uuid, urllib.parse as up, urllib.request as ur
def get(url):
    return json.load(ur.urlopen(url, timeout=30))
def chat(student, msg):
    body = {"student_id": student, "session_id": f"check-{uuid.uuid4().hex[:8]}", "message": msg}
    req = ur.Request("http://campus-agent.campus:8000/chat", json.dumps(body).encode(), {"Content-Type": "application/json"})
    d = json.load(ur.urlopen(req, timeout=180))
    print(f"  Q: {msg}\n  tools={[t['name'] for t in d['tool_calls']]} tokens={d['tokens']} errors={d['errors']}")
    return d
def trace_services(trace_id):
    """Service names that sent spans for one trace (Jaeger v2 query API)."""
    d = get(f"http://jaeger.observability:16686/api/v3/traces/{trace_id}")
    return {a["value"]["stringValue"] for rs in d["result"]["resourceSpans"]
            for a in rs["resource"]["attributes"] if a["key"] == "service.name"}

check, ok, hint = sys.argv[1], False, ""
if check == "1":
    d = chat("aarav", "What is the hostel fee?")
    ok = "search_faqs" in [t["name"] for t in d["tool_calls"]] and not d["errors"]
    hint = "the agent could not answer: kubectl -n campus logs deploy/campus-agent | grep ERROR"
elif check == "2":
    d = chat("diya", "Am I eligible for M.Sc Data Science?")
    tid = d.get("trace_id", "-")
    print(f"  trace_id={tid}")
    if tid == "-":
        hint = "campus-agent is not tracing: set OTEL_EXPORTER_OTLP_ENDPOINT in k8s/campus/campus-agent.yaml (TODO M2)"
    else:
        services = set()
        for _ in range(10):            # spans are sent in batches every few seconds
            time.sleep(3)
            try: services = trace_services(tid)
            except Exception: pass
            if {"campus-agent", "campus-tools-mcp"} <= services: break
        print(f"  services in this trace: {sorted(services) or 'none yet'}")
        ok = {"campus-agent", "campus-tools-mcp"} <= services
        hint = ("the trace never reached Jaeger: the collector's traces pipeline must export to otlp_grpc/jaeger "
                "(k8s/observability/otel-collector.yaml, TODO M2)" if not services else
                "campus-tools-mcp is missing: set its OTEL_* env in k8s/campus/campus-tools-mcp.yaml (TODO M2)")
        if ok: print(f"  open it: http://localhost:16686/trace/{tid}")
elif check == "4":
    services = get("http://jaeger.observability:16686/api/v3/services")["services"]
    print(f"  services in Jaeger: {sorted(services)}")
    ok = any("doctor" in s for s in services)
    hint = "no agent-doctor traces yet: run ./scripts/ask-doctor.sh once, then check again"
elif check == "5":
    p = get("http://prometheus.observability:9090/api/v1/query?" + up.urlencode(
        {"query": 'sum(gen_ai_client_inference_usage_input_tokens_total{service_name="campus-agent"})'}))["data"]["result"]
    tokens = p[0]["value"][1] if p else None
    now = int(time.time() * 1e9)
    l = get("http://loki.observability:3100/loki/api/v1/query_range?" + up.urlencode(
        {"query": '{service_name="campus-agent"}', "start": str(now - 3600 * 10**9), "end": str(now), "limit": "1"}))
    lines = sum(len(s["values"]) for s in l["data"]["result"])
    ds = get("http://grafana.observability:3000/api/datasources")
    names = sorted(x["type"] for x in ds)
    print(f"  Prometheus: input tokens so far = {tokens}\n  Loki: campus-agent log lines = {lines}\n  Grafana datasources: {names}")
    ok = tokens is not None and lines > 0 and "loki" in names
    hint = ("no metrics in Prometheus: the collector's metrics pipeline must export to otlp_http/prometheus "
            "(k8s/observability/addon/otel-collector.yaml, TODO M5). Metrics arrive every 60 s." if tokens is None else
            "no logs in Loki: the collector's logs pipeline must export to otlp_http/loki (TODO M5)" if not lines else
            "Grafana has no Loki datasource (k8s/observability/addon/grafana.yaml, TODO M5)")
print("PASS" if ok else f"FAIL: {hint}")
sys.exit(0 if ok else 1)
PY
}

case "$N" in
  1) say "Checking milestone 1: probes and limits on campus-agent"
     d=$(kubectl -n campus get deploy campus-agent -o jsonpath='{.spec.template.spec.containers[0].readinessProbe.httpGet.path} {.spec.template.spec.containers[0].startupProbe.httpGet.path} {.spec.template.spec.containers[0].resources.limits.memory}')
     read -r ready startup limit <<<"$d"
     echo "  readinessProbe=${ready:-<none>} startupProbe=${startup:-<none>} memory limit=${limit:-<none>}"
     [ -n "${ready:-}" ] && [ -n "${startup:-}" ] || { bad "FAIL: add a startupProbe and a readinessProbe on /livez (k8s/campus/campus-agent.yaml, TODO M1)"; exit 1; }
     [ -n "${limit:-}" ] || { bad "FAIL: set resources.limits.memory (k8s/campus/campus-agent.yaml, TODO M1)"; exit 1; }
     in_cluster 1 ;;
  2) say "Checking milestone 2: one question = one trace across campus-agent and campus-tools-mcp"
     in_cluster 2 ;;
  3) say "Checking milestone 3: agent-doctor on kagent"
     tools=$(kubectl -n kagent get agent agent-doctor -o jsonpath='{.spec.declarative.tools[*].mcpServer.toolNames}')
     ready=$(kubectl -n kagent get agent agent-doctor -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')
     echo "  tools: $tools"; echo "  Ready: $ready"
     for t in k8s_get_pod_logs k8s_get_events report_incident; do
       [[ "$tools" == *"$t"* ]] || { bad "FAIL: agent-doctor has no $t tool (k8s/kagent/agent-doctor.yaml, TODO M3)"; exit 1; }
     done
     [[ "$tools" =~ (apply|patch|delete|scale|exec) ]] && { bad "FAIL: agent-doctor must be READ-ONLY"; exit 1; }
     [ "$ready" = "True" ] || { bad "FAIL: agent-doctor is not Ready yet (kubectl -n kagent describe agent agent-doctor)"; exit 1; }
     ok "PASS" ;;
  4) say "Checking milestone 4: kagent sends its own traces to the collector"
     on=$(kubectl -n kagent get deploy agent-doctor -o jsonpath='{.spec.template.spec.containers[0].env[?(@.name=="OTEL_TRACING_ENABLED")].value}')
     echo "  agent-doctor OTEL_TRACING_ENABLED=${on:-<unset>}"
     [ "$on" = "true" ] || { bad "FAIL: enable otel.tracing in k8s/kagent/values.yaml (TODO M4), then ./scripts/redeploy.sh kagent"; exit 1; }
     in_cluster 4 ;;
  5) say "Checking milestone 5 (optional add-on): metrics in Prometheus, logs in Loki, both in Grafana"
     kubectl -n observability get deploy grafana >/dev/null 2>&1 || { bad "FAIL: the add-on is not installed: ./scripts/addon-grafana.sh"; exit 1; }
     in_cluster 5 ;;
esac
