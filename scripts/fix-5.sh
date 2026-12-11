#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
say "FIX 5: re-running the seed-faqs Job to rebuild pdu_faqs"
kubectl -n campus rollout status deploy/qdrant --timeout=180s >/dev/null
run_seed_job
