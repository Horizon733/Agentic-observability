#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
say "FIX 2: rolling campus-tools-mcp back to the good image"
kubectl -n campus set image deploy/campus-tools-mcp campus-tools-mcp=pdu/campus-tools-mcp:0.1.0
kubectl -n campus rollout status deploy/campus-tools-mcp --timeout=180s
