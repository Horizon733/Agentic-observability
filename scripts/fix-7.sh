#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
say "FIX 7: removing the poisoned search source (SEARCH_POISON)"
kubectl -n campus set env deploy/campus-tools-mcp SEARCH_POISON-
kubectl -n campus rollout status deploy/campus-tools-mcp --timeout=180s
