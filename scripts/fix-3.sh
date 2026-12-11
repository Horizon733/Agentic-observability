#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
load_env
say "FIX 3: restoring the LLM key from .env and restarting campus-agent"
apply_secrets
kubectl -n campus rollout restart deploy/campus-agent
kubectl -n campus rollout status deploy/campus-agent --timeout=300s
# agent-doctor reads its key (kagent-llm Secret) at startup; restart it too in case .env changed.
kubectl -n kagent rollout restart deploy/agent-doctor >/dev/null 2>&1 || true
