#!/usr/bin/env bash
# Rebuild and redeploy after you edit code: ./scripts/redeploy.sh [campus-agent|campus-tools-mcp|incident-service|agent-doctor ...]
# With no arguments it redeploys campus-agent, campus-tools-mcp and agent-doctor.
source "$(dirname "$0")/lib.sh"
TARGETS=("${@:-campus-agent campus-tools-mcp agent-doctor}"); TARGETS=(${TARGETS[*]})
for t in "${TARGETS[@]}"; do
  case "$t" in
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
