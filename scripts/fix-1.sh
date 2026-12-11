#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
say "FIX 1: scaling Qdrant back to 1 replica (data is on a PVC, so the FAQs are still there)"
kubectl -n campus scale deploy/qdrant --replicas=1
kubectl -n campus rollout status deploy/qdrant --timeout=180s
