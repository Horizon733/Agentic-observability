# Prompts for your AI assistant

Don't want to type the YAML? Each milestone below has a prompt you can paste into any AI assistant
(Claude, ChatGPT, Gemini, Copilot Chat, Cursor...).

How to use one:
1. Copy the prompt.
2. Paste the file(s) it names right below it. In an IDE assistant you can attach or `@`-mention them instead.
3. Read the answer before you save it. The prompts ask for the change only inside the `TODO(M<n>)` block,
   so the diff should be small. If the AI touches anything else, throw that part away.
4. Apply and check, as WORKSHOP.md says (`./scripts/redeploy.sh ...` then `./scripts/check.sh <n>`).

The point of the workshop is understanding what you deploy, so every prompt ends by asking the AI to
explain its change. Read that part.

---

## M1 · Health signals: probes and memory limits

File: `k8s/campus/campus-agent.yaml`

```text
You are helping me with a Kubernetes workshop. Below is a Deployment for "campus-agent", a FastAPI app
on port 8000. Edit ONLY the block marked "TODO(M1)" (replace the placeholder line `resources: {}` under it)
and leave every other line exactly as it is.

Add, on the campus-agent container:
1. A startupProbe: httpGet on path /livez, port 8000, periodSeconds 3, failureThreshold 40
   (the app loads an embedding model for about 30 seconds at startup).
2. A readinessProbe: httpGet on path /livez, port 8000, periodSeconds 10.
3. resources: requests memory 512Mi and cpu 100m; limits memory 1Gi (no CPU limit).

Keep the indentation of the surrounding YAML. Return the complete file.
Then explain in 3 short bullets: what each probe does, why the startup probe needs a high
failureThreshold, and what Kubernetes does when the container goes over its memory limit.

Here is the file:
<paste k8s/campus/campus-agent.yaml>
```

Apply: `./scripts/redeploy.sh campus && ./scripts/check.sh 1`

---

## M2 · Traces: OpenTelemetry Collector + Jaeger

Files: `k8s/campus/campus-agent.yaml`, `k8s/campus/campus-tools-mcp.yaml`, `k8s/observability/otel-collector.yaml`

```text
You are helping me with an OpenTelemetry workshop on Kubernetes. Two Python services already emit
OpenTelemetry traces, metrics and logs; they only start exporting when their Deployment sets the
standard OTEL_* environment variables. An OpenTelemetry Collector runs as Service "otel-collector"
in namespace "observability" (OTLP gRPC on 4317, OTLP HTTP on 4318), and Jaeger receives traces from it.

Edit ONLY the blocks marked "TODO(M2)" in the three files below. Leave every other line exactly as it is.

1. campus-agent.yaml, in the container's `env` list: set OTEL_SERVICE_NAME to "campus-agent" and
   OTEL_EXPORTER_OTLP_ENDPOINT to the collector's OTLP HTTP address using the in-cluster DNS name
   (http://otel-collector.observability:4318). Use the same `- {name: ..., value: ...}` style as the
   other entries.
2. campus-tools-mcp.yaml, in the container's `env` list: the same two variables, with
   OTEL_SERVICE_NAME "campus-tools-mcp".
3. otel-collector.yaml, inside the ConfigMap's collector config: the `traces` pipeline currently has
   `exporters: [debug]`. Make it export to the `otlp_grpc/jaeger` exporter that is already defined in the
   `exporters:` section. Don't change the metrics or logs pipelines.

Return the three complete files. Then explain in 4 short bullets: what OTLP is, why the apps send to a
collector instead of straight to Jaeger, what OTEL_SERVICE_NAME changes in Jaeger, and why port 4318
(HTTP) here but 4317 (gRPC) between the collector and Jaeger.

Here are the files:
<paste k8s/campus/campus-agent.yaml>
<paste k8s/campus/campus-tools-mcp.yaml>
<paste k8s/observability/otel-collector.yaml>
```

Apply: `./scripts/redeploy.sh campus observability && ./scripts/check.sh 2`

---

## M3 · agent-doctor on kagent

File: `k8s/kagent/agent-doctor.yaml`

```text
You are helping me with a kagent (kagent.dev, v1alpha2 API) workshop. Below is an Agent resource
called agent-doctor: an SRE agent that investigates a Kubernetes namespace and files incidents.
It must be strictly READ-ONLY: it may never apply, patch, delete, scale, restart or exec anything.

Edit ONLY the two blocks marked "TODO(M3)". Leave every other line exactly as it is.

1. In the existing McpServer tool entry for the RemoteMCPServer "kagent-tool-server", the `toolNames`
   list currently has only k8s_get_resources. Make it exactly these five read-only tools:
   k8s_get_resources, k8s_describe_resource, k8s_get_pod_logs, k8s_get_events, k8s_get_resource_yaml.
2. Add a second entry to `spec.declarative.tools`, in the same shape as the first one
   (type: McpServer, mcpServer with name / kind: RemoteMCPServer / apiGroup: kagent.dev / toolNames),
   for the RemoteMCPServer named "incident-mcp", allowing only the tool "report_incident".

Return the complete file. Then explain in 3 short bullets: why the doctor gets a tool allow-list instead
of all tools, what a RemoteMCPServer is in kagent, and what a human still has to do after the doctor
files an incident.

Here is the file:
<paste k8s/kagent/agent-doctor.yaml>
```

Apply: `./scripts/redeploy.sh agent-doctor && ./scripts/check.sh 3`, then `./scripts/ask-doctor.sh`

---

## M4 · Watch the watcher: kagent's own traces

File: `k8s/kagent/values.yaml`

```text
You are helping me with a kagent workshop. Below are my Helm values for the kagent 0.10.7 chart.
The chart has this section for OpenTelemetry tracing (shown with its defaults):

otel:
  tracing:
    enabled: false
    exporter:
      otlp:
        endpoint: ""
        protocol: "grpc"
        timeout: 15000
        insecure: true

Edit ONLY the block marked "TODO(M4)" at the end of the file, and leave everything else exactly as it is.
Turn tracing on and send it to my OpenTelemetry Collector: Service "otel-collector" in namespace
"observability", OTLP over gRPC on port 4317, no TLS. Use the in-cluster address
http://otel-collector.observability:4317, protocol grpc, insecure true.

Return the complete file. Then explain in 2 short bullets: what agent-doctor's traces will show in
Jaeger, and why it is worth observing the agent that observes the other agent.

Here is the file:
<paste k8s/kagent/values.yaml>
```

Apply: `./scripts/redeploy.sh kagent && ./scripts/ask-doctor.sh && ./scripts/check.sh 4`

---

## M5 · Optional: metrics and logs in Grafana

Files: `k8s/observability/addon/otel-collector.yaml`, `k8s/observability/addon/grafana.yaml`
(install the add-on first: `./scripts/addon-grafana.sh`)

```text
You are helping me with an observability workshop on Kubernetes. Everything runs in namespace
"observability": an OpenTelemetry Collector, Prometheus (OTLP receiver enabled), Loki (native OTLP
endpoint), Jaeger and Grafana. Edit ONLY the blocks marked "TODO(M5)" in the two files below and leave
every other line exactly as it is.

1. otel-collector.yaml (a ConfigMap holding the collector config): the `metrics` and `logs` pipelines
   both export to `debug`. Send metrics to the `otlp_http/prometheus` exporter and logs to the
   `otlp_http/loki` exporter. Both exporters are already defined in the `exporters:` section.
2. grafana.yaml (a ConfigMap with Grafana datasource provisioning): add a Loki datasource named "Loki",
   uid "loki", type loki, url http://loki.observability:3100. Give it a derived field so every log line's
   trace_id opens the trace in the Jaeger UI:
     jsonData.derivedFields: name trace_id, matcherType "label" (the logs arrive over OTLP, so trace_id
     is structured metadata, not text in the line), matcherRegex "trace_id",
     url "http://localhost:16686/trace/$${__value.raw}", urlDisplayLabel "Open trace".
   Keep the double "$$": Grafana's provisioning would otherwise treat ${...} as an environment variable.

Return both complete files. Then explain in 3 short bullets: what each signal (metrics, logs, traces)
is best at, why the apps did not need any change to send to two more backends, and how the trace_id
connects a log line in Loki to a trace in Jaeger.

Here are the files:
<paste k8s/observability/addon/otel-collector.yaml>
<paste k8s/observability/addon/grafana.yaml>
```

Apply: `./scripts/redeploy.sh grafana`, ask the agent a question, wait a minute, then `./scripts/check.sh 5`

---

## Bonus · Ask the AI to read the evidence with you

After a `break-N.sh`, these help you think like agent-doctor:

```text
Here is the output of `kubectl -n campus get pods`, `kubectl -n campus get events --sort-by=.lastTimestamp`
and the last 50 lines of `kubectl -n campus logs deploy/campus-agent`. Lines starting with
"ERROR code=" are structured error logs. What is broken, what is the root cause (not the symptom),
and which single kubectl command would you run to confirm it? Don't suggest a fix yet.
<paste the output>
```

```text
Here is a trace exported from Jaeger as JSON (one question to an AI agent: spans for each LLM call,
tool call and MCP request). Summarise it as a timeline: each span, its duration, token counts where
present, and any error. Then tell me where the time and the tokens went, and whether anything looks
like a loop or a wasted call.
<paste the trace JSON: Jaeger UI, open the trace, top-right menu, "Trace JSON">
```
