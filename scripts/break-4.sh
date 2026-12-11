#!/usr/bin/env bash
# Scenario 4: someone "optimises" memory. campus-agent needs ~650Mi (litellm + ADK +
# the ONNX embedding model); at 400Mi it is OOMKilled while loading the embedding model.
source "$(dirname "$0")/lib.sh"
kubectl -n campus delete events --all >/dev/null 2>&1 || true   # fresh evidence for agent-doctor
say "BREAK 4: lowering the campus-agent memory limit to 400Mi"
kubectl -n campus set resources deploy/campus-agent --requests=memory=256Mi --limits=memory=400Mi
echo "Watch it: kubectl -n campus get pods -w   (OOMKilled -> CrashLoopBackOff in ~30s)"
