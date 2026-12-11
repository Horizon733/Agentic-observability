#!/usr/bin/env bash
# Scenario 5 (bonus): everything is "green" in Kubernetes, but the knowledge base is gone.
source "$(dirname "$0")/lib.sh"
kubectl -n campus delete events --all >/dev/null 2>&1 || true   # fresh evidence for agent-doctor
say "BREAK 5: deleting the Qdrant collection pdu_faqs (all pods stay Running)"
kubectl -n campus exec deploy/campus-agent -- python -c \
  "import urllib.request as u; print(u.urlopen(u.Request('http://qdrant.campus:6333/collections/pdu_faqs', method='DELETE')).read().decode())"
echo "Now ask 'What is the hostel fee?': the agent says it doesn't know."
