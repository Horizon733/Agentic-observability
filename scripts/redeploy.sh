#!/usr/bin/env bash
# Apply what you edited: ./scripts/redeploy.sh <target ...>
#   campus           k8s/campus/*.yaml (campus-agent + campus-tools-mcp Deployments)
#   observability    k8s/observability/otel-collector.yaml + jaeger.yaml (restarts the collector to reload it)
#   kagent           k8s/kagent/values.yaml (helm upgrade) and agent-doctor
#   agent-doctor     k8s/kagent/agent-doctor.yaml
#   grafana          the optional add-on in k8s/observability/addon/
#   campus-agent | campus-tools-mcp | incident-service   rebuild the image from services/ and roll it out
# With no arguments it applies campus, observability and agent-doctor.
source "$(dirname "$0")/lib.sh"
TARGETS=("${@:-campus observability agent-doctor}"); TARGETS=(${TARGETS[*]})
for t in "${TARGETS[@]}"; do
  case "$t" in
    campus)
      say "Applying k8s/campus (campus-agent, campus-tools-mcp)"
      kubectl apply -f k8s/campus/campus-agent.yaml -f k8s/campus/campus-tools-mcp.yaml
      for d in campus-tools-mcp campus-agent; do kubectl -n campus rollout status "deploy/$d" --timeout=240s; done ;;
    observability)
      say "Applying k8s/observability (collector + Jaeger)"
      kubectl apply -f k8s/observability/00-namespace.yaml -f k8s/observability/jaeger.yaml \
        -f k8s/observability/otel-collector.yaml
      if kubectl -n observability get deploy grafana >/dev/null 2>&1; then   # add-on installed: keep its collector config
        kubectl apply -f k8s/observability/addon/otel-collector.yaml >/dev/null && ok "kept the Grafana add-on collector config"
      fi
      kubectl -n observability rollout restart deploy/otel-collector >/dev/null   # a ConfigMap change needs a restart
      kubectl -n observability rollout status deploy/otel-collector --timeout=120s ;;
    kagent)
      say "helm upgrade kagent with k8s/kagent/values.yaml"
      helm upgrade kagent oci://ghcr.io/kagent-dev/kagent/helm/kagent --version "$KAGENT_VERSION" \
        -n kagent -f k8s/kagent/values.yaml --wait --timeout 10m >/dev/null && ok "kagent upgraded"
      expose_kagent_ui
      kubectl -n kagent rollout restart deploy/agent-doctor >/dev/null    # pick up the new OTEL_* settings
      kubectl -n kagent rollout status deploy/agent-doctor --timeout=240s ;;
    grafana)
      ./scripts/addon-grafana.sh ;;
    agent-doctor)
      say "Applying k8s/kagent/agent-doctor.yaml"
      kubectl apply -f k8s/kagent/agent-doctor.yaml
      kubectl -n kagent rollout status deploy/agent-doctor --timeout=180s 2>/dev/null || true ;;
    campus-agent|campus-tools-mcp|incident-service)
      say "Building pdu/$t:0.1.0 and loading it into kind"
      docker build -q -f "services/$t/Dockerfile" -t "pdu/$t:0.1.0" . >/dev/null
      kind load docker-image "pdu/$t:0.1.0" --name campus >/dev/null
      kubectl -n campus rollout restart "deploy/$t" >/dev/null
      kubectl -n campus rollout status "deploy/$t" --timeout=240s ;;
    *) bad "unknown target: $t"; exit 1 ;;
  esac
done
ok "Redeployed: ${TARGETS[*]}"
