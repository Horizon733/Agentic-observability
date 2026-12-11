#!/usr/bin/env bash
# Optional add-on: metrics -> Prometheus, logs -> Loki, both on one Grafana dashboard (~0.5 GiB more RAM).
#   ./scripts/addon-grafana.sh            install (or re-apply after you edit k8s/observability/addon/)
#   ./scripts/addon-grafana.sh --remove   uninstall and put the traces-only collector config back
source "$(dirname "$0")/lib.sh"
if [ "${1:-}" = "--remove" ]; then
  step "Removing the Grafana add-on"
  kubectl delete --ignore-not-found -f k8s/observability/addon/grafana.yaml \
    -f k8s/observability/addon/loki.yaml -f k8s/observability/addon/prometheus.yaml >/dev/null
  kubectl apply -f k8s/observability/otel-collector.yaml >/dev/null
  kubectl -n observability rollout restart deploy/otel-collector >/dev/null
  ok "removed; traces still go to Jaeger"; exit 0
fi

step "Grafana add-on: Prometheus (metrics) + Loki (logs) + Grafana"
load_public_images $ADDON_IMAGES
kubectl apply -f k8s/observability/addon/prometheus.yaml -f k8s/observability/addon/loki.yaml \
  -f k8s/observability/addon/grafana.yaml >/dev/null
for d in prometheus loki grafana; do kubectl -n observability rollout status "deploy/$d" --timeout=300s; done
# The add-on's collector config replaces the base one (same ConfigMap name): metrics + logs get real exporters.
kubectl apply -f k8s/observability/addon/otel-collector.yaml >/dev/null
kubectl -n observability rollout restart deploy/grafana deploy/otel-collector >/dev/null
kubectl -n observability rollout status deploy/otel-collector --timeout=120s >/dev/null
kubectl -n observability rollout status deploy/grafana --timeout=180s >/dev/null
ui_hint "Grafana dashboard" 3000 observability grafana 3000
echo "  Metrics arrive every 60 s: ask the agent a question, then give the dashboard a minute."
