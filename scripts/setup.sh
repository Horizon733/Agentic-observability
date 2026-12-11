#!/usr/bin/env bash
# One command to build everything: kind cluster -> images -> telemetry -> app -> kagent -> agent-doctor.
# Set ENABLE_GRAFANA=true in .env to also install the optional Prometheus + Loki + Grafana add-on.
source "$(dirname "$0")/lib.sh"
load_env
START=$(date +%s)

step "1/8 Creating kind cluster 'campus'"
if kind get clusters 2>/dev/null | grep -qx campus; then ok "cluster already exists"
else kind create cluster --config k8s/kind-config.yaml; fi
kubectl config use-context kind-campus >/dev/null

step "2/8 Building images for this machine's architecture"
for svc in campus-agent campus-tools-mcp incident-service; do
  docker build -q -f "services/$svc/Dockerfile" -t "pdu/$svc:0.1.0" . >/dev/null && ok "pdu/$svc:0.1.0"
done

step "3/8 Loading images into kind (no registry needed)"
for img in $APP_IMAGES; do kind load docker-image "$img" --name campus >/dev/null && ok "$img"; done
# Multi-arch public images can fail to load with Docker's containerd image store; the node then pulls it.
load_public_images "$QDRANT_IMAGE" $OBS_IMAGES

step "4/8 Creating namespace, Secrets and config from .env"
kubectl apply -f k8s/campus/00-namespace.yaml >/dev/null
apply_secrets && ok "llm-secret (campus), kagent-llm (kagent), campus-config"

step "5/8 Deploying telemetry: OpenTelemetry Collector + Jaeger"
kubectl apply -f k8s/observability/00-namespace.yaml -f k8s/observability/jaeger.yaml \
  -f k8s/observability/otel-collector.yaml >/dev/null
for d in jaeger otel-collector; do kubectl -n observability rollout status "deploy/$d" --timeout=180s; done

step "6/8 Deploying the campus app"
kubectl apply -f k8s/campus/qdrant.yaml -f k8s/campus/campus-tools-mcp.yaml \
  -f k8s/campus/incident-service.yaml -f k8s/campus/campus-agent.yaml >/dev/null
kubectl -n campus rollout status deploy/qdrant --timeout=180s
run_seed_job
for d in campus-tools-mcp incident-service campus-agent; do kubectl -n campus rollout status "deploy/$d" --timeout=300s; done

step "7/8 Installing kagent $KAGENT_VERSION (trimmed values: no sample agents)"
helm upgrade --install kagent-crds oci://ghcr.io/kagent-dev/kagent/helm/kagent-crds \
  --version "$KAGENT_VERSION" -n kagent --create-namespace --wait >/dev/null && ok "kagent CRDs"
helm upgrade --install kagent oci://ghcr.io/kagent-dev/kagent/helm/kagent \
  --version "$KAGENT_VERSION" -n kagent -f k8s/kagent/values.yaml --wait --timeout 10m >/dev/null && ok "kagent"
kubectl -n kagent patch svc kagent-ui --type merge \
  -p '{"spec":{"type":"NodePort","ports":[{"name":"ui","port":8080,"targetPort":8080,"nodePort":30882}]}}' >/dev/null \
  && ok "kagent UI exposed on localhost:8082" || bad "could not expose kagent UI (use port-forward below)"

step "8/8 Creating agent-doctor"
EFFORT_SED="s|^    reasoningEffort: .*|    reasoningEffort: $LLM_REASONING_EFFORT|"; [ -n "$LLM_REASONING_EFFORT" ] || EFFORT_SED="/reasoningEffort:/d"
case "$LLM_PROVIDER" in
  groq)   sed -e "s|^  model: .*|  model: $DOCTOR_LLM_MODEL|" -e "$EFFORT_SED" k8s/kagent/model-config.yaml | kubectl apply -f - ;;
  openai) sed -e "s|^  model: .*|  model: $DOCTOR_LLM_MODEL|" -e "$EFFORT_SED" -e '/baseUrl:/d' k8s/kagent/model-config.yaml | kubectl apply -f - ;;
  gemini) printf 'apiVersion: kagent.dev/v1alpha2\nkind: ModelConfig\nmetadata: {name: groq-model-config, namespace: kagent}\nspec: {provider: Gemini, model: %s, apiKeySecret: kagent-llm, apiKeySecretKey: LLM_API_KEY}\n' "$DOCTOR_LLM_MODEL" | kubectl apply -f - ;;
  *) bad "LLM_PROVIDER=$LLM_PROVIDER: edit k8s/kagent/model-config.yaml by hand (see README)"; kubectl apply -f k8s/kagent/model-config.yaml ;;
esac
kubectl apply -f k8s/kagent/incident-mcp.yaml -f k8s/kagent/agent-doctor.yaml
printf "  waiting for the agent-doctor pod"
for _ in $(seq 1 60); do kubectl -n kagent get deploy agent-doctor >/dev/null 2>&1 && break; printf "."; sleep 3; done; echo
kubectl -n kagent rollout status deploy/agent-doctor --timeout=300s

[ "${ENABLE_GRAFANA:-false}" = "true" ] && ./scripts/addon-grafana.sh

bold "
Done in $(( $(date +%s) - START ))s.
  Campus agent UI : http://localhost:8000
  Incident board  : http://localhost:8080
  kagent UI       : http://localhost:8082
  Jaeger (traces) : http://localhost:16686
     (if one does not open: kubectl -n kagent port-forward svc/kagent-ui 8082:8080
                            kubectl -n observability port-forward svc/jaeger 16686:16686)

Try:  ./scripts/break-1.sh   then   ./scripts/ask-doctor.sh"
