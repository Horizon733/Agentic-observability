#!/usr/bin/env bash
# Scenario 3: someone rotates the LLM key wrongly. Only the campus Secret is touched,
# agent-doctor uses its own Secret in the kagent namespace and keeps working.
source "$(dirname "$0")/lib.sh"
kubectl -n campus delete events --all >/dev/null 2>&1 || true   # fresh evidence for agent-doctor
load_env
say "BREAK 3: overwriting the campus LLM key with an invalid one and restarting campus-agent"
kubectl -n campus create secret generic llm-secret \
  --from-literal=LLM_PROVIDER="$LLM_PROVIDER" --from-literal=LLM_MODEL="$LLM_MODEL" \
  --from-literal=LLM_API_KEY="invalid-key-rotated-by-mistake" --dry-run=client -o yaml | kubectl apply -f -
kubectl -n campus rollout restart deploy/campus-agent
kubectl -n campus rollout status deploy/campus-agent --timeout=300s
echo "Now ask campus-agent anything: the LLM dot is red and answers fail."
