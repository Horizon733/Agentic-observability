#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
say "FIX 4: restoring the campus-agent memory request/limit to 512Mi/1Gi"
kubectl -n campus set resources deploy/campus-agent --requests=memory=512Mi --limits=memory=1Gi
kubectl -n campus rollout status deploy/campus-agent --timeout=300s
