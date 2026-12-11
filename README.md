# Who Watches the Agent?

A hands-on workshop (CNCF Pune meetup): an **AI helpdesk agent** for a fictional university runs on
Kubernetes, and a second AI agent, **agent-doctor** (built with [kagent](https://kagent.dev)),
watches it. We break the first agent on purpose and let the second one find the root cause.

**Hands-on, in milestones:** see [WORKSHOP.md](WORKSHOP.md). Start at `git checkout -f step-1-start`;
every milestone has a `step-N-start` and a `step-N-done` tag, plus `./scripts/check.sh N`.
Slides: [slides/who-watches-the-agent.pptx](slides/who-watches-the-agent.pptx).

> **Pune Demo University (PDU) is fictional.** All FAQs, fees, dates, emails and placement
> numbers in `data/` are sample data. PDU is not affiliated with any real university.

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
```

## 1. What you need

* A laptop with **16 GB RAM** and ~10 GB free disk. macOS (Intel or Apple Silicon), Linux, or Windows with **WSL2**.
* **Docker Desktop** (or Docker Engine) with **at least 6 GB** memory assigned.
* [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation), [kubectl](https://kubernetes.io/docs/tasks/tools/), [helm](https://helm.sh/docs/intro/install/) 3.x.
* The kagent CLI is **not** needed (scripts use helm and kubectl).
* A free **Groq API key**: <https://console.groq.com/keys>.

Windows: run every script from a WSL2 (Ubuntu) terminal, or from Git Bash.

## 2. Setup (about 10 minutes)

```bash
cp .env.example .env            # then put your Groq key in LLM_API_KEY
./scripts/prereq-check.sh       # every line should be ✔
./scripts/setup.sh              # kind cluster, images, app, kagent, agent-doctor
```

If a script says "permission denied", run it with `bash scripts/setup.sh` (or `chmod +x scripts/*.sh`).

When it finishes:

| What | URL |
|---|---|
| Campus agent chat UI | <http://localhost:8000> |
| Incident board | <http://localhost:8080> |
| kagent UI | <http://localhost:8082> (fallback: `kubectl -n kagent port-forward svc/kagent-ui 8082:8080`) |

On bad Wi-Fi: set `SEARCH_MODE=offline` in `.env` and run `./scripts/fix-3.sh` (re-applies
config), then `kubectl -n campus rollout restart deploy/campus-tools-mcp`. `web_search` then
answers from `data/search_cache.json` (marked `"source": "cached sample"`). It also falls back to
the cache automatically when DuckDuckGo fails.

## 3. The workshop

### Part A: meet campus-agent (healthy)

Open <http://localhost:8000>, pick a student on the left and click the example questions.
Watch the **"Inside the agent"** panel on the right:

| Try | What you should see |
|---|---|
| "What is the hostel fee?" | `search_faqs` call, FAQ sources with category `hostel` |
| "Compare PDU with IIT Bombay for M.Tech" | `web_search` tool call via MCP |
| As **Diya**: "I have a B.Sc Physics with 68%, can I do M.Sc Data Science?" | `match_eligibility` call with her details |
| "Am I eligible for a PhD in Computer Science with an M.Tech and 70%?" | `match_eligibility` with `target_level=phd` |
| Click **End session (save to memory)**, then in the new session ask "What did we talk about last time?" | an **episodic memory** card and an answer that recalls the last session |

The three dots in the top bar show Qdrant / Tools / LLM health (`GET /healthz`).

### Part B: break it, let agent-doctor find out why

For each scenario:

```bash
./scripts/break-1.sh        # break something (it prints what it did)
# ...use the chat UI and see what the student sees...
./scripts/ask-doctor.sh     # "Is campus-agent healthy? Investigate and report."
# ...an incident appears on http://localhost:8080 within ~1 minute...
./scripts/fix-1.sh          # put it back
```

| # | Break | What agent-doctor should find |
|---|---|---|
| 1 | Qdrant scaled to 0 | `ERROR code=RAG_UNREACHABLE`; `deployment/qdrant` has 0 replicas |
| 2 | `campus-tools-mcp` image tag does not exist | `ImagePullBackOff`; `ERROR code=TOOL_UNREACHABLE` |
| 3 | campus LLM Secret overwritten with a bad key | `ERROR code=LLM_AUTH_FAILED` |
| 4 | campus-agent memory limit lowered to 400Mi | `OOMKilled` → `CrashLoopBackOff` |
| 5 (bonus) | Qdrant collection `pdu_faqs` deleted | `ERROR code=RAG_EMPTY`; pods all look fine |

`./scripts/reset.sh` undoes every break, clears the board and re-seeds the FAQs.
`./scripts/teardown.sh` deletes the cluster.

### How agent-doctor works

* `k8s/kagent/agent-doctor.yaml`: a kagent `Agent` whose system prompt is an SRE runbook.
  Its tools are **only** `k8s_get_resources`, `k8s_describe_resource`, `k8s_get_pod_logs`,
  `k8s_get_events`, `k8s_get_resource_yaml` (from kagent's built-in tool server) and
  `report_incident` (from our incident-service, registered by `k8s/kagent/incident-mcp.yaml`).
  It cannot apply, patch, delete, scale or exec: a human runs the suggested fix.
* Every service logs one greppable line per failure, which is what agent-doctor looks for:

  ```
  ERROR code=RAG_UNREACHABLE dependency=qdrant target=qdrant.campus:6333 detail="..."
  ERROR code=TOOL_UNREACHABLE dependency=campus-tools-mcp target=http://campus-tools-mcp.campus:8001/mcp detail="..."
  ERROR code=LLM_AUTH_FAILED dependency=llm provider=groq detail="401 unauthorized"
  ERROR code=RAG_EMPTY dependency=qdrant collection=pdu_faqs detail="collection not found"
  ```

## 4. Repo tour

```
data/                     faqs.json (79 FAQs, 12 categories), programs.json (12 programmes), search_cache.json
services/campus-agent/    agent.py (the ADK agent), app.py (FastAPI + Runner), memory.py (episodic memory),
                          rag.py (search_faqs), config.py (LLM + logging), seed.py, static/index.html
services/campus-tools-mcp server.py (FastMCP), eligibility.py (pure Python rules), search.py (ddgs + cache)
services/incident-service server.py (report_incident MCP tool + board), ask_doctor.py (A2A client)
k8s/campus/               namespace, qdrant, campus-tools-mcp, campus-agent, incident-service, seed job
k8s/kagent/               values.yaml (trimmed kagent install), model-config, incident-mcp, agent-doctor
scripts/                  prereq-check, setup, prepull, break-N / fix-N, ask-doctor, reset, teardown,
                          check.sh N (milestone checks), redeploy.sh (rebuild + roll out after edits)
scripts/dev/              make-milestones.mjs (authors only: builds the step-N tags)
slides/                   who-watches-the-agent.pptx (the workshop deck)
WORKSHOP.md               the milestones, step by step
docker-compose.yml        optional: run the app without Kubernetes while developing
```

### Developing without Kubernetes

```bash
docker compose up --build -d
docker compose run --rm seed       # load the FAQs into Qdrant once
# http://localhost:8000 and http://localhost:8080
```

### Using another LLM provider

campus-agent reads `LLM_PROVIDER`, `LLM_MODEL`, `LLM_API_KEY` from `.env`. `gemini` is used
natively by ADK (`LLM_MODEL=gemini-2.5-flash`); anything else goes through ADK's `LiteLlm`
as `"<provider>/<model>"` (e.g. `openai` + `gpt-4.1-mini`). `setup.sh` writes the matching kagent
`ModelConfig` for `groq`, `openai` and `gemini`; for other providers edit
`k8s/kagent/model-config.yaml` (see `kubectl explain modelconfig.spec`).

### Resource budget

| Component | Memory request / limit |
|---|---|
| campus-agent | 512Mi / 1Gi (measured ~665 MiB steady) |
| campus-tools-mcp | 64Mi / 192Mi |
| incident-service | 64Mi / 128Mi |
| qdrant | 256Mi / 512Mi |
| seed-faqs Job (short-lived) | 384Mi / 1Gi |
| kagent controller / UI / Postgres / tools / agent-doctor | 128Mi/384Mi, 128Mi/512Mi, 128Mi/384Mi, 96Mi/256Mi, 96Mi/256Mi |

Check with `docker stats` (the `campus-control-plane` container is the whole cluster).

## 5. Troubleshooting

| Symptom | Fix |
|---|---|
| LLM dot red right after setup | Wrong or missing key in `.env`. Fix it, then run `./scripts/fix-3.sh` (updates both Secrets and restarts campus-agent and agent-doctor). |
| `LLM_RATE_LIMITED` in logs | Groq's free tier allows **8,000 tokens per minute per model**. One answer uses ~3k tokens (the debug panel shows the exact count), so wait a minute. `LLM_REASONING_EFFORT=low` (the default) keeps answers cheap. |
| agent-doctor fails with `413 Request Entity Too Large` | One doctor request went over 8k tokens. Its runbook already asks for small tool output and `maxCompletionTokens: 1024`; give it its own per-model budget with `DOCTOR_LLM_MODEL=openai/gpt-oss-20b` in `.env`, then `./scripts/setup.sh`. |
| LLM returns 404 "model not found" | Your key may not have every model. `openai/gpt-oss-120b` and `openai/gpt-oss-20b` work on the free tier; check console.groq.com for yours. |
| Ports 8000/8080/8082 already in use | Stop whatever uses them (e.g. `docker compose down`), then `./scripts/teardown.sh && ./scripts/setup.sh`. |
| Pods `Pending` | Docker Desktop needs more memory (6 GB+). |

## 6. Deviations from the original brief

These follow how the libraries actually work today (checked against ADK 2.16 and the kagent charts):

1. **kagent is pinned to 0.10.7** (`kagent.dev/v1alpha2`). kagent 1.0 moved to `api.kagent.dev/v1alpha3`,
   where every Agent needs a `harnessRef` backed by an "Agent Substrate" worker pool (gVisor/microVM
   sandboxes + snapshot object storage), which is too heavy for kind on a laptop. 0.10.7 runs each
   agent as a plain Deployment.
2. **Groq in kagent**: kagent has no Groq provider, so the `ModelConfig` uses `provider: OpenAI`
   with `openAI.baseUrl: https://api.groq.com/openai/v1` (Groq is OpenAI-compatible).
3. **campus-agent memory is 512Mi/1Gi, not 384Mi/768Mi.** Measured: litellm alone is ~190 MiB,
   ADK ~120 MiB, the ONNX embedding model ~210 MiB; idle RSS is ~650 MiB, so 768Mi was one spike
   from an OOM. The whole cluster still stays well under 6 GB.
4. **Scenario 4 uses a 400Mi limit**; the pod is OOMKilled at startup while loading the embedding
   model (verified with both 400Mi and 500Mi), so the CrashLoopBackOff is reliable.
5. **ADK 2.x packaging**: `DatabaseSessionService` needs `google-adk[db]`, MCP needs the `mcp`
   package installed explicitly, and the toolset class is `McpToolset` (`MCPToolset` is deprecated).
6. `campus-agent` wraps `McpToolset` so an unreachable tool server logs `TOOL_UNREACHABLE` and the
   agent keeps answering FAQ questions without those tools (instead of failing every request).
7. The debug panel's "episodic memories recalled" re-runs the same `search_memory` query that ADK's
   `PreloadMemoryTool` runs (the tool injects memories into the prompt but does not emit an event).
8. `match_eligibility` has an extra optional `category` argument (5% relaxation for reserved categories).
9. Probes use `/livez` (process only); `/healthz` reports dependencies for the UI. Otherwise a Qdrant
   outage would make campus-agent "unready" and the UI unreachable, hiding the failure from students.
10. Qdrant uses a PVC and `Recreate` strategy so scaling to 0 and back keeps the data; the tools and
    agent Deployments use `Recreate` so a bad rollout actually takes the old pod down.
11. agent-doctor uses kagent's Go runtime (`runtime: go`), which is lighter than the Python one.
12. `ask-doctor.sh` does **not** use the kagent CLI: `kagent invoke` from CLI v0.10.7 is rejected
    by the v0.10.7 controller (`jsonrpc error -32602: invalid params`), while a plain A2A
    `message/send` works. The script sends that request from inside the cluster
    (`services/incident-service/ask_doctor.py`), so attendees need only kubectl.
13. Public multi-arch images (Qdrant) can fail `kind load` with Docker's containerd image store;
    setup.sh then lets the kind node pull the image itself.

14. **Milestones**: the code on `main` is the full solution. `scripts/dev/make-milestones.mjs` builds the
    `step-N-start`/`step-N-done` tags from `# >>> M<n> TODO` regions in the authoring source (branch
    `authoring`). Each region keeps the real code and a commented stub.
15. **gVisor is covered on slides only.** runsc cannot run inside kind on Docker Desktop, and kagent 0.10.7
    does not need it.

## 7. Stretch idea

campus-agent is a plain ADK agent, and kagent runs ADK agents. kagent supports **bring-your-own (BYO)
ADK agents** (`spec.type: BYO`), so campus-agent could later be deployed *by* kagent itself.
