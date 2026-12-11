# Who Watches the Agent? · Workshop milestones

The agent is already written. Your job is to make it **observable** and to give it a **doctor**,
all in YAML: Kubernetes health signals, OpenTelemetry traces into Jaeger, an agent-doctor on kagent,
kagent's own traces, and an optional Grafana stack for metrics and logs.

Each milestone has a git tag where it starts and one where it is solved:

```bash
git checkout -f step-1-start     # begin here (the YAML has TODO(M1) markers)
./scripts/redeploy.sh <target>   # apply what you edited (each milestone says which target)
./scripts/check.sh 1             # PASS / FAIL with a hint
git checkout -f step-1-done      # stuck? jump to the solution and keep going
```

Search for `TODO(M<n>)` to find what to write. In the solved YAML the same spot is labeled `[M<n>]`.
Rather not type it? [PROMPTS.md](PROMPTS.md) has a ready-made prompt per milestone for any AI assistant.
Checks 1 and 2 ask the agent a question (~3–4k tokens). Groq's free tier allows **8k tokens per
minute** and **200k per day** per model, so wait about a minute between them.

| # | Milestone | You edit | ~Time |
|---|---|---|---|
| M0 | Cluster up, chat with the agent | `.env` | 15 min (do it before the session) |
| M1 | Health signals: probes and memory limits | `k8s/campus/campus-agent.yaml` | 10 min |
| M2 | Traces: OpenTelemetry Collector + Jaeger | `k8s/observability/otel-collector.yaml`, `k8s/campus/*.yaml` | 25 min |
| M3 | agent-doctor on kagent | `k8s/kagent/agent-doctor.yaml` | 15 min |
| M4 | Watch the watcher: kagent's traces | `k8s/kagent/values.yaml` | 10 min |
| — | Break it, find it in the traces, let the doctor file it | `scripts/break-*.sh` | 25 min |
| M5 | Optional: metrics + logs in Grafana | `k8s/observability/addon/*.yaml` | 20 min |

```
campus-agent ──┐                                  ┌──► Jaeger        traces   localhost:16686
campus-tools ──┼── OTLP ──► OpenTelemetry ────────┤
agent-doctor ──┘           Collector              ├──► Prometheus    metrics  ┐ optional add-on:
                           (observability ns)     └──► Loki          logs     ┘ Grafana localhost:3000
```

---

## M0 · Cluster up

1. `git checkout -f step-1-start`
2. `cp .env.example .env` and set `LLM_API_KEY` to your Groq key (console.groq.com → API keys).
3. `./scripts/prereq-check.sh`, then `./scripts/setup.sh` (~10 min the first time).
4. Open http://localhost:8000, pick a student and ask "What is the hostel fee?". The agent works.
   Now try to answer: how many LLM calls did that take, how long did each one wait, and which one
   used the most tokens? From the outside you can't tell. That's what this workshop fixes.

## M1 · Health signals Kubernetes can see

**Concepts:** startup vs readiness probes, memory limits, why `OOMKilled` needs a limit to exist.

`k8s/campus/campus-agent.yaml · TODO(M1)`:
- a `startupProbe` and a `readinessProbe`, both `httpGet` on `/livez` port 8000. The embedding model
  takes ~30 s to load, so give the startup probe room (`periodSeconds: 3`, `failureThreshold: 40`).
- `resources`: requests `512Mi` / `100m`, limit `memory: 1Gi`.

`./scripts/redeploy.sh campus && ./scripts/check.sh 1`

`/livez` only says "the process is up". `/healthz` checks Qdrant, the tools and the LLM. Why would
using `/healthz` as the readiness probe be a bad idea? (Hint: what happens to every pod when the LLM
provider has an outage?)

## M2 · Traces: one question = one trace

**Concepts:** spans and traces, OTLP, the Collector as the one address every app sends to, trace
context crossing a service boundary (ADK sends it to the MCP server inside each tool call).

The services already have OpenTelemetry built in (ADK and FastMCP both emit spans). It is switched
off until the Deployment says where to send them.

- `k8s/campus/campus-agent.yaml · TODO(M2)`: add env `OTEL_SERVICE_NAME=campus-agent` and
  `OTEL_EXPORTER_OTLP_ENDPOINT=http://otel-collector.observability:4318`.
- `k8s/campus/campus-tools-mcp.yaml · TODO(M2)`: the same, with `OTEL_SERVICE_NAME=campus-tools-mcp`.
- `k8s/observability/otel-collector.yaml · TODO(M2)`: the traces pipeline only prints to the
  collector's log (`exporters: [debug]`). Export to `otlp_grpc/jaeger` instead.

`./scripts/redeploy.sh campus observability && ./scripts/check.sh 2`

Before you fix the collector, look at `kubectl -n observability logs deploy/otel-collector`: the spans
arrive, they just go nowhere. That's the point of a collector: the apps never change when the backend does.

Open http://localhost:16686, service `campus-agent`, operation `chat`, and open a trace:
- `generate_content …` is one LLM call. Its tags have `gen_ai.usage.input_tokens` and `output_tokens`.
- `execute_tool match_eligibility` (campus-agent) has a child `tools/call match_eligibility` from
  **campus-tools-mcp**: one trace across two services.
- The **GenAI View** button summarises the LLM calls in the trace.

Every `ERROR code=…` log line now carries `trace_id=…`. Paste it into Jaeger's search box.

## M3 · agent-doctor on kagent

**Concepts:** an agent as a Kubernetes resource (CRD), least-privilege tools, A2A.

- `k8s/kagent/agent-doctor.yaml · TODO(M3)`: give it the read-only tools `k8s_get_resources`,
  `k8s_describe_resource`, `k8s_get_pod_logs`, `k8s_get_events` and `k8s_get_resource_yaml`.
  Nothing that writes.
- `k8s/kagent/agent-doctor.yaml · TODO(M3)`: add the `incident-mcp` RemoteMCPServer with the
  `report_incident` tool.

`./scripts/redeploy.sh agent-doctor && ./scripts/check.sh 3`, then `./scripts/ask-doctor.sh`.
A healthy cluster gets no incident.

## M4 · Watch the watcher

**Concepts:** the doctor is an agent too: it can loop, burn tokens and fail. Observe it the same way.

`k8s/kagent/values.yaml · TODO(M4)`: kagent's Helm chart has an `otel.tracing` section. Enable it and
point it at the collector over gRPC: `http://otel-collector.observability:4317`, `protocol: grpc`,
`insecure: true`.

`./scripts/redeploy.sh kagent` (a `helm upgrade`), `./scripts/ask-doctor.sh`, then `./scripts/check.sh 4`.
In Jaeger, service `agent_doctor`: every `k8s_get_pod_logs` and `report_incident` the doctor ran,
with its own LLM calls and tokens.

## Break it

For each scenario: run `break-N.sh`, try the chat UI, find the failing trace in Jaeger, run
`./scripts/ask-doctor.sh`, read the incident at http://localhost:8080, then run `fix-N.sh`.

| # | Break | Logs (what the doctor reads) | Traces (what you see in Jaeger) |
|---|---|---|---|
| 1 | Qdrant scaled to 0 | `RAG_UNREACHABLE` | `execute_tool search_faqs` returns an error in a few ms |
| 2 | Tools image tag typo | `ImagePullBackOff` + `TOOL_UNREACHABLE` | no `campus-tools-mcp` spans at all |
| 3 | Wrong LLM key | `LLM_AUTH_FAILED` | `generate_content` span with an error |
| 4 | Memory limit too low | `OOMKilled` → `CrashLoopBackOff` | traces stop; that's a metrics/events problem |
| 5 | FAQ collection deleted | `RAG_EMPTY` | every span is green, the answer is still wrong |
| 6 | Agent loop (a bad prompt change) | `AGENT_LOOP prompt_override=yes` | three `search_faqs` in one trace, ~8k tokens |
| 7 | Prompt injection (poisoned web page) | `PROMPT_INJECTION source=<url>` | the ERROR line's `trace_id` leads to the `web_search` call that fetched it |

Scenario 5 is the lesson: green traces and green pods, wrong answers. Observability tells you what
happened; only checks on the *output* tell you it was wrong.

`./scripts/reset.sh` puts everything back.

## M5 · Optional: metrics and logs in Grafana

**Concepts:** the three signals together. Metrics for "how much, how often", logs for "what exactly",
traces for "where". The collector fans out to three backends; the apps did not change.

```bash
./scripts/addon-grafana.sh      # Prometheus + Loki + Grafana (~0.5 GiB more RAM)
```

- `k8s/observability/addon/otel-collector.yaml · TODO(M5)`: send the metrics pipeline to
  `otlp_http/prometheus` and the logs pipeline to `otlp_http/loki`.
- `k8s/observability/addon/grafana.yaml · TODO(M5)`: add a Loki datasource
  (`http://loki.observability:3100`) with a derived field that turns each log line's `trace_id` into
  a link to `http://localhost:16686/trace/<id>`.

`./scripts/redeploy.sh grafana`, ask the agent a question, wait a minute (metrics are sent every 60 s),
then `./scripts/check.sh 5` and open http://localhost:3000 (no login).

The **Who Watches the Agent?** dashboard shows LLM tokens per minute against Groq's 8k limit, LLM and
tool calls per agent run (run `break-6.sh` and watch it jump), latency, error codes over time, and the
`ERROR` lines with an **Open trace** link.

`./scripts/addon-grafana.sh --remove` takes it away again.
