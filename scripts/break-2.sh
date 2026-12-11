#!/usr/bin/env bash
# Scenario 2: a bad deploy of the MCP tool server.
source "$(dirname "$0")/lib.sh"
kubectl -n campus delete events --all >/dev/null 2>&1 || true   # fresh evidence for agent-doctor
say "BREAK 2: deploying campus-tools-mcp with an image tag that does not exist"
kubectl -n campus set image deploy/campus-tools-mcp campus-tools-mcp=pdu/campus-tools-mcp:9.9.9-does-not-exist
echo "Now ask 'Compare PDU with IIT Bombay for M.Tech'. FAQ questions still work (graceful degradation)."
