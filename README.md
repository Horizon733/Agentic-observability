# Who Watches the Agent?

An **AI helpdesk agent** for a fictional university, running on Kubernetes, watched by a second AI
agent: **agent-doctor**, built with [kagent](https://kagent.dev). Break the first agent and the
second one finds the root cause and files an incident. Both agents send **OpenTelemetry** traces to
Jaeger, so every question can be followed from the chat request through each LLM call and MCP tool call.
An optional add-on adds Prometheus, Loki and a Grafana dashboard.

Want to build it step by step? The hands-on version lives on the [`workshop`](https://github.com/Horizon733/Agentic-observability/tree/workshop) branch:
see its WORKSHOP.md. Every milestone has a `step-N-start` and a `step-N-done` tag, plus
`./scripts/check.sh N` to verify your work.

> **Pune Demo University (PDU) is fictional.** All FAQs, fees, dates, emails and placement
> numbers in `data/` are sample data. PDU is not affiliated with any real university.

## Architecture

```
Browser ──► campus-agent  (FastAPI + Google ADK LlmAgent + chat UI)        localhost:8000
              ├── search_faqs (ADK function tool) ──► Qdrant "pdu_faqs"
              ├── McpToolset ──► campus-tools-mcp  (FastMCP)  web_search, match_eligibility
              ├── working memory  ──► ADK session (DatabaseSessionService, SQLite)
              ├── episodic memory ──► custom ADK memory service on Qdrant "episodes"
              └── LLM (Groq by default, via ADK's LiteLlm wrapper)

agent-doctor  (kagent Agent)
              ├── kagent built-in k8s tools, READ-ONLY (get, describe, logs, events)
              └── report_incident ──► incident-service (FastMCP + board)            localhost:8080

campus-agent, campus-tools-mcp, agent-doctor ──OTLP──► OpenTelemetry Collector  (namespace observability)
              ├── traces  ──► Jaeger                                                 localhost:16686
              ├── metrics ──► Prometheus  ┐ optional add-on (./scripts/addon-grafana.sh)
              └── logs    ──► Loki        ┘ both on a Grafana dashboard              localhost:3000
```

**Stack:**
- Google ADK 2.16
- Groq `openai/gpt-oss-120b` via LiteLLM
- Qdrant 1.20 with fastembed `bge-small-en-v1.5` embeddings
- FastMCP (streamable HTTP)
- kagent 0.10.7 (Go runtime)
- OpenTelemetry Collector 0.167, Jaeger 2.23 (optional: Prometheus 3.17, Loki 3.7, Grafana 13.3)
- Docker and kind

## Prerequisites

* **16 GB RAM** and about 10 GB free disk. macOS (Intel or Apple Silicon), Linux, or Windows with **WSL2**.
* **Docker Desktop** (or Docker Engine) with **at least 6 GB** of memory assigned.
* [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation), [kubectl](https://kubernetes.io/docs/tasks/tools/), [helm](https://helm.sh/docs/intro/install/) 3.x.
  The kagent CLI is not needed.
* A free **Groq API key**: <https://console.groq.com/keys>.

On Windows, run the scripts from a WSL2 (Ubuntu) terminal or Git Bash.

## Quick start

```bash
cp .env.example .env            # put your Groq key in LLM_API_KEY
./scripts/prereq-check.sh       # every line should be ✔
./scripts/setup.sh              # kind cluster, images, app, kagent, agent-doctor (~10 min)
```

If a script says "permission denied", run it with `bash scripts/<name>.sh`, or `chmod +x scripts/*.sh`.

| Service | URL |
|---|---|
| Campus agent chat UI | <http://localhost:8000> |
| Incident board | <http://localhost:8080> |
| kagent UI | <http://localhost:8082> (or `kubectl -n kagent port-forward svc/kagent-ui 8082:8080`) |
| Jaeger (traces) | <http://localhost:16686> (or `kubectl -n observability port-forward svc/jaeger 16686:16686`) |
| Grafana (optional add-on) | <http://localhost:3000>, no login (or `kubectl -n observability port-forward svc/grafana 3000:3000`) |

Clusters created before Jaeger and Grafana were added to `k8s/kind-config.yaml` don't map those two
ports; use the port-forward commands, or recreate the cluster.

`./scripts/reset.sh` restores a healthy state and re-seeds the FAQs. `./scripts/teardown.sh` deletes the cluster.

## Using the agent

Open <http://localhost:8000>, pick a student and try these questions. The **Inside the agent**
panel shows every tool call, the FAQ sources, the memory used and the token count.

| Try | What you should see |
|---|---|
| "What is the hostel fee?" | `search_faqs` call, FAQ sources with category `hostel` |
| "Compare PDU with IIT Bombay for M.Tech" | `web_search` tool call over MCP |
| As **Diya**: "I have a B.Sc Physics with 68%, can I do M.Sc Data Science?" | `match_eligibility` call with her details |
| "Am I eligible for a PhD in Computer Science with an M.Tech and 70%?" | `match_eligibility` with `target_level=phd` |
| **End session (save to memory)**, then "What did we talk about last time?" | An episodic memory card and an answer that recalls the last session |

The three dots in the top bar show Qdrant, tools and LLM health (`GET /healthz`).

## Observability

OpenTelemetry is configured entirely in YAML. The code only has to emit spans, and it already does:

* **campus-agent**: ADK creates a span for every agent run, LLM call (`generate_content`, with
  `gen_ai.usage.input_tokens` / `output_tokens`) and tool call, plus GenAI metrics. `services/campus-agent/telemetry.py`
  turns it on when the Deployment sets `OTEL_EXPORTER_OTLP_ENDPOINT`, adds a root `chat` span per question,
  and exports the log lines as OTLP logs. Every `ERROR code=` line and the `/chat` response carry the `trace_id`.
* **campus-tools-mcp**: FastMCP creates a span per tool call and continues the trace that ADK sends in
  the MCP request (`_meta.traceparent`), so one question is one trace across both services.
* **agent-doctor**: kagent's Helm chart has an `otel.tracing` section (`k8s/kagent/values.yaml`).
* **The collector** (`k8s/observability/otel-collector.yaml`) is the only address the apps know.
  Traces go to Jaeger; metrics and logs go to the collector's debug log unless the add-on is installed.

Optional add-on: `./scripts/addon-grafana.sh` (or `ENABLE_GRAFANA=true` in `.env` before `setup.sh`) installs
Prometheus (OTLP receiver), Loki (OTLP endpoint) and Grafana with a provisioned **Who Watches the Agent?**
dashboard: tokens per minute against the Groq limit, LLM and tool calls per agent run, latency, error codes
over time, and the error lines with a link to their trace in Jaeger. `--remove` uninstalls it.

Grafana's Jaeger datasource still calls Jaeger's v1 HTTP API, which Jaeger 2.23 no longer serves, so the
dashboard links trace IDs to the Jaeger UI instead of embedding traces.

## Failure scenarios

Each scenario breaks one dependency. agent-doctor should find the cause and file an incident:

```bash
./scripts/break-1.sh        # break something (prints what it did)
./scripts/ask-doctor.sh     # ask agent-doctor to investigate
# an incident appears on http://localhost:8080 within ~1 minute
./scripts/fix-1.sh          # put it back
```

| # | Break | What agent-doctor should find |
|---|---|---|
| 1 | Qdrant scaled to 0 | `ERROR code=RAG_UNREACHABLE`; `deployment/qdrant` has 0 replicas |
| 2 | `campus-tools-mcp` image tag does not exist | `ImagePullBackOff`; `ERROR code=TOOL_UNREACHABLE` |
| 3 | LLM Secret overwritten with a bad key | `ERROR code=LLM_AUTH_FAILED` |
| 4 | campus-agent memory limit lowered to 400Mi | `OOMKilled` → `CrashLoopBackOff` |
| 5 | Qdrant collection `pdu_faqs` deleted | `ERROR code=RAG_EMPTY`; every pod looks healthy |
| 6 | **Agent loop**: a bad prompt change (`AGENT_EXTRA_INSTRUCTION`) makes the agent repeat `search_faqs` | `ERROR code=AGENT_LOOP ... prompt_override=yes`; roll back the env var |
| 7 | **Prompt injection**: a poisoned web page ranks first in `web_search`, and a student types an attack | `ERROR code=PROMPT_INJECTION dependency=campus-tools-mcp source=<url>` (and `dependency=user`) |

Scenarios 6 and 7 break the agent, not the infrastructure: every pod stays Running. They send a
student question themselves, so the evidence is in the logs before you ask the doctor.

LLM output is not deterministic. If no incident appears, run `./scripts/ask-doctor.sh` again.

### Agent guardrails

`services/campus-agent/guards.py` turns agent-level failures into log lines instead of bad answers:

* **Loop guard** (ADK `before_tool_callback`): one request may call the same tool `AGENT_MAX_SAME_TOOL`
  times (default 2). Further calls are refused, and `AGENT_LOOP` is logged. `RunConfig(max_llm_calls=AGENT_MAX_LLM_CALLS)`
  (default 6, ADK's own default is 500) is the hard stop.
* **Injection guard** (ADK `after_tool_callback`): a tool result containing instructions for the assistant is
  replaced with an error, and `PROMPT_INJECTION` is logged with the tool and source URL. Messages typed by
  users are checked too and logged with `dependency=user`.

### How agent-doctor works

* `k8s/kagent/agent-doctor.yaml` is a kagent `Agent` whose system prompt is an SRE runbook.
  - Its tools are only `k8s_get_resources`, `k8s_describe_resource`, `k8s_get_pod_logs`, `k8s_get_events` and `k8s_get_resource_yaml`, from kagent's built-in tool server.
  - The one exception is `report_incident`, from incident-service, registered by `k8s/kagent/incident-mcp.yaml`.
  - It cannot apply, patch, delete, scale or exec. A human runs the suggested fix.
* Every service logs one greppable line per failure, and agent-doctor looks for these lines:

  ```
  ERROR code=RAG_UNREACHABLE dependency=qdrant target=qdrant.campus:6333 trace_id=3e9d39d6... detail="..."
  ERROR code=TOOL_UNREACHABLE dependency=campus-tools-mcp target=http://campus-tools-mcp.campus:8001/mcp detail="..."
  ERROR code=LLM_AUTH_FAILED dependency=llm provider=groq detail="401 unauthorized"
  ERROR code=RAG_EMPTY dependency=qdrant collection=pdu_faqs detail="collection not found"
  ```

  Other codes: `AGENT_LOOP`, `PROMPT_INJECTION`, `LLM_KEY_MISSING`, `LLM_RATE_LIMITED`, `LLM_ERROR`, `MEMORY_UNREACHABLE`, `MEMORY_WRITE_FAILED`.

## Project layout

```
data/                      faqs.json (79 FAQs, 12 categories), programs.json, search_cache.json
services/campus-agent/     agent.py (ADK agent), app.py (FastAPI + Runner), memory.py (episodic memory),
                           rag.py (search_faqs), config.py (LLM + error logging), guards.py (loop + injection guards),
                           telemetry.py (OpenTelemetry), seed.py, static/index.html
services/campus-tools-mcp/ server.py (FastMCP), eligibility.py (rules), search.py (ddgs + cache), telemetry.py
services/incident-service/ server.py (report_incident MCP tool + board), ask_doctor.py (A2A client)
k8s/campus/                namespace, qdrant, campus-tools-mcp, campus-agent, incident-service, seed job
k8s/kagent/                values.yaml (trimmed kagent install + tracing), model-config, incident-mcp, agent-doctor
k8s/observability/         otel-collector, jaeger; addon/: prometheus, loki, grafana (+ dashboard), add-on collector config
scripts/                   prereq-check, setup, prepull, break-N / fix-N, ask-doctor, reset, teardown,
                           addon-grafana.sh, check.sh N (milestone checks), redeploy.sh (apply YAML or rebuild a service)
scripts/dev/               make-milestones.mjs (builds the step-N tags)
docker-compose.yml         run the app without Kubernetes
```

## Development

### Without Kubernetes

```bash
docker compose up --build -d
docker compose run --rm seed       # load the FAQs into Qdrant once
# http://localhost:8000 and http://localhost:8080
```

### After changing a service

```bash
./scripts/redeploy.sh campus-agent   # rebuild an image: campus-agent | campus-tools-mcp | incident-service
./scripts/redeploy.sh campus kagent  # apply YAML: campus | observability | kagent | agent-doctor | grafana
```

### Another LLM provider

campus-agent reads `LLM_PROVIDER`, `LLM_MODEL` and `LLM_API_KEY` from `.env`.
- **Gemini** runs natively in ADK (`LLM_MODEL=gemini-2.5-flash`).
- **Any other provider** goes through ADK's `LiteLlm` as `"<provider>/<model>"`, for example `openai` + `gpt-4.1-mini`.

`setup.sh` writes the matching kagent `ModelConfig` for `groq`, `openai` and `gemini`. For other providers, edit
`k8s/kagent/model-config.yaml` (see `kubectl explain modelconfig.spec`).

### Offline web search

Set `SEARCH_MODE=offline` in `.env`, run `./scripts/fix-3.sh` (re-applies config), then
`kubectl -n campus rollout restart deploy/campus-tools-mcp`. `web_search` then answers from
`data/search_cache.json`, with results marked `"source": "cached sample"`. It also falls back to the cache
automatically when DuckDuckGo fails.

### Milestone tags

`main` holds the full solution. `scripts/dev/make-milestones.mjs` generates the
`step-N-start`/`step-N-done` tags from an authoring copy marked with `# >>> M<n> TODO` regions.
Each region keeps the real YAML and a commented stub. The milestones only touch YAML: the Python is complete
at every step.

### Resource budget

| Component | Memory request / limit |
|---|---|
| campus-agent | 512Mi / 1Gi (about 650 MiB steady) |
| campus-tools-mcp | 64Mi / 192Mi |
| incident-service | 64Mi / 128Mi |
| qdrant | 256Mi / 512Mi |
| seed-faqs Job (short-lived) | 384Mi / 1Gi |
| kagent controller / UI / Postgres / tools / agent-doctor | 128Mi/384Mi, 128Mi/512Mi, 128Mi/384Mi, 96Mi/256Mi, 96Mi/256Mi |
| otel-collector / jaeger | 64Mi/160Mi, 64Mi/256Mi |
| add-on: prometheus / loki / grafana | 96Mi/384Mi, 96Mi/384Mi, 96Mi/320Mi |

`docker stats` shows the total: the `campus-control-plane` container is the whole cluster (about 3.3 GiB with the Grafana add-on).

## Design notes

1. **kagent is pinned to 0.10.7** (`kagent.dev/v1alpha2`).
   - kagent 1.x moved to `api.kagent.dev/v1alpha3`. There, every Agent needs a `harnessRef` backed by an Agent Substrate worker pool: gVisor or microVM sandboxes plus snapshot object storage. That is too heavy for kind on a laptop.
   - 0.10.7 runs each agent as a plain Deployment. agent-doctor uses the lighter Go runtime (`runtime: go`).
2. **Groq in kagent.** kagent has no Groq provider. Because Groq is OpenAI-compatible, the `ModelConfig` uses `provider: OpenAI` with `openAI.baseUrl: https://api.groq.com/openai/v1`.
3. **campus-agent needs 512Mi/1Gi.** At idle, litellm takes about 190 MiB, ADK about 120 MiB and the ONNX embedding model about 210 MiB.
4. **Probes use `/livez`** (process only). `/healthz` reports dependency status for the UI. If readiness depended on Qdrant, an outage would make the UI unreachable and hide the failure.
5. **Tool failures degrade the agent.** campus-agent wraps `McpToolset`, so an unreachable tool server logs `TOOL_UNREACHABLE` and FAQ answers keep working.
6. **Qdrant runs on a PVC with the `Recreate` strategy,** so scaling to 0 and back keeps the data.
7. **`ask-doctor.sh` sends a plain A2A `message/send` from inside the cluster** (`services/incident-service/ask_doctor.py`). It does not use the kagent CLI: the v0.10.7 CLI's `invoke` is rejected by the v0.10.7 controller with `-32602 invalid params`.
8. **ADK 2.x packaging.** `DatabaseSessionService` needs `google-adk[db]`, and MCP needs the `mcp` package. The toolset class is `McpToolset`.

## Troubleshooting

| Symptom | Fix |
|---|---|
| LLM dot red after setup | Wrong or missing key in `.env`. Fix it, then run `./scripts/fix-3.sh` (updates both Secrets, restarts campus-agent and agent-doctor). |
| `LLM_RATE_LIMITED` in logs | Groq's free tier allows **8,000 tokens per minute per model**, and one answer uses about 3k tokens (the debug panel shows the count). Wait a minute. `LLM_REASONING_EFFORT=low` (the default) keeps answers small. |
| agent-doctor fails with `413 Request Entity Too Large` | One request went over 8k tokens. Give the doctor its own per-model budget with `DOCTOR_LLM_MODEL=openai/gpt-oss-20b` in `.env`, then run `./scripts/setup.sh`. |
| LLM returns 404 "model not found" | Your key may not have that model. `openai/gpt-oss-120b` and `openai/gpt-oss-20b` work on the free tier. |
| Ports 8000/8080/8082 in use | Stop whatever uses them (for example `docker compose down`), then `./scripts/teardown.sh && ./scripts/setup.sh`. |
| Pods stuck `Pending` | Give Docker more memory (6 GB+). |
| `kind load` fails for Qdrant | Happens with Docker's containerd image store; `setup.sh` falls back to letting the node pull the image. |

## Ideas

kagent can run bring-your-own ADK agents (`spec.type: BYO`), so campus-agent itself could be deployed by kagent.
