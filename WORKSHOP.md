# Who Watches the Agent? · Workshop milestones

Six milestones. Each one has a git tag where it starts and one where it is solved:

```bash
git checkout -f step-1-start     # begin here (your code has TODO(M1) markers)
./scripts/redeploy.sh            # rebuild + redeploy after every edit
./scripts/check.sh 1             # PASS / FAIL with a hint
git checkout -f step-1-done      # stuck? jump to the solution and keep going
```

Search for `TODO(M<n>)` to find what to write. In the solved code the same spot is labeled `[M<n>]`.
Each LLM check uses ~3–6k tokens, and Groq's free tier allows **8k tokens per minute per model**, so wait about a minute between checks.

| # | Milestone | You touch | ~Time |
|---|---|---|---|
| M0 | Cluster up, chat with the agent | `.env`, `scripts/setup.sh` | 15 min (do it before the session) |
| M1 | ADK agent answers from the FAQ (RAG) | `services/campus-agent/rag.py` | 15 min |
| M2 | Tools over MCP | `services/campus-agent/agent.py`, `services/campus-tools-mcp/server.py` | 15 min |
| M3 | Working + episodic memory | `services/campus-agent/memory.py`, `agent.py` | 20 min |
| M4 | agent-doctor on kagent | `k8s/kagent/agent-doctor.yaml` | 15 min |
| M5 | Structured errors, then break it | `services/campus-agent/config.py`, `scripts/break-*.sh` | 25 min |

---

## M0 · Cluster up

1. `git checkout -f step-1-start`
2. `cp .env.example .env` and set `LLM_API_KEY` to your Groq key (console.groq.com → API keys).
3. `./scripts/prereq-check.sh`, then `./scripts/setup.sh` (~10 min the first time).
4. Open http://localhost:8000 and pick a student. Ask "What is the hostel fee?"
   It fails: the debug panel shows `RAG_UNREACHABLE … NotImplementedError: TODO M1`. That's your first job.

## M1 · An ADK agent that answers from the FAQ

**Concepts:** an ADK `LlmAgent`, a Python function as a tool, RAG.
**Read first:** `agent.py` (the agent plus its instruction) and `rag.py` (embed → search → return).

- `rag.py · TODO(M1)`: embed the question with `embed_query(query)`, then call
  `qdrant.query_points(FAQ_COLLECTION, query=..., limit=4).points`.
- `rag.py · TODO(M1)`: return `{"results": [...]}` with `category`, `question` and `answer` from each hit's `payload`.

`./scripts/redeploy.sh campus-agent && ./scripts/check.sh 1`. The answer should cite `[hostel]`.

## M2 · Tools over MCP

**Concepts:** MCP servers, tool descriptions, the agent choosing a tool.

- `campus-tools-mcp/server.py · TODO(M2)`: put `@mcp.tool` on `match_eligibility`. Its docstring becomes the tool description the LLM reads.
- `agent.py · TODO(M2)`: add `SafeMcpToolset(connection_params=StreamableHTTPConnectionParams(url=TOOLS_MCP_URL, timeout=5))` to `tools`.

`./scripts/redeploy.sh campus-agent campus-tools-mcp && ./scripts/check.sh 2`.
Try "Compare PDU with IIT Bombay for M.Tech" in the UI and watch `web_search` appear in the debug panel.

## M3 · Memory

**Concepts:** working memory (ADK sessions in SQLite) vs episodic memory (summaries in Qdrant).

- `memory.py · TODO(M3)`: in `add_session_to_memory`, upsert one point: vector `embed_passages([summary])[0]`, payload `student_id`, `session_id`, `created_at`, `summary`.
- `memory.py · TODO(M3)`: in `search_memory`, query `EPISODE_COLLECTION`, limit 3, filtered with `models.FieldCondition(key="student_id", match=models.MatchValue(value=user_id))`.
- `agent.py · TODO(M3)`: add `PreloadMemoryTool()` to `tools`.

`./scripts/redeploy.sh campus-agent && ./scripts/check.sh 3`.
In the UI: chat, click **End session (save to memory)**, start a new session and ask "What did we talk about last time?"

## M4 · agent-doctor on kagent

**Concepts:** an agent as a Kubernetes resource (CRD), least-privilege tools, A2A.

- `agent-doctor.yaml · TODO(M4)`: give it the read-only tools `k8s_get_resources`, `k8s_describe_resource`, `k8s_get_pod_logs`, `k8s_get_events` and `k8s_get_resource_yaml`. Nothing that writes.
- `agent-doctor.yaml · TODO(M4)`: add the `incident-mcp` RemoteMCPServer with the `report_incident` tool.

`./scripts/redeploy.sh agent-doctor && ./scripts/check.sh 4`, then `./scripts/ask-doctor.sh`. A healthy cluster gets no incident.

## M5 · Who watches the agent?

**Concepts:** logs for machines, not just humans, plus a failure taxonomy.

- `config.py · TODO(M5)`: replace `log.error("something went wrong")` with one structured line:
  `log.error('code=%s %s detail="%s"', code, pairs, detail)`.
  Before you fix it, run `./scripts/break-1.sh` and `./scripts/ask-doctor.sh` and see how much the doctor has to guess.

`./scripts/redeploy.sh campus-agent && ./scripts/check.sh 5`.

**Break it.** For each scenario: run `break-N.sh`, try the chat UI, run `./scripts/ask-doctor.sh`, read the incident at http://localhost:8080, then run `fix-N.sh`.

| # | Break | What you'll see |
|---|---|---|
| 1 | Qdrant scaled to 0 | `RAG_UNREACHABLE`, red Qdrant dot |
| 2 | Tools image tag typo | `ImagePullBackOff` + `TOOL_UNREACHABLE` |
| 3 | Wrong LLM key | `LLM_AUTH_FAILED` (the doctor's own key still works) |
| 4 | Memory limit too low | `OOMKilled` → `CrashLoopBackOff` |
| 5 | FAQ collection deleted | `RAG_EMPTY`: "I don't know" for every question |

**Stretch:** write `break-6.sh` yourself (an idea: point `TOOLS_MCP_URL` at the wrong port) and see whether the doctor finds it.

`./scripts/reset.sh` puts everything back.
