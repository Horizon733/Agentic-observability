#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
say "FIX 6: rolling back the prompt change (removing AGENT_EXTRA_INSTRUCTION)"
kubectl -n campus set env deploy/campus-agent AGENT_EXTRA_INSTRUCTION-
kubectl -n campus rollout status deploy/campus-agent --timeout=300s
