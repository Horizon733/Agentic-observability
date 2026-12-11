#!/usr/bin/env bash
# Scenario 1: the vector database disappears.
source "$(dirname "$0")/lib.sh"
kubectl -n campus delete events --all >/dev/null 2>&1 || true   # fresh evidence for agent-doctor
say "BREAK 1: scaling Qdrant (the RAG + memory database) to 0 replicas"
kubectl -n campus scale deploy/qdrant --replicas=0
echo "Now ask campus-agent 'What is the hostel fee?' and watch the Qdrant dot turn red."
