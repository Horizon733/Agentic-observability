#!/usr/bin/env bash
# Ask agent-doctor to investigate. Usage: ./scripts/ask-doctor.sh ["your question"]
#
# Sends an A2A "message/send" request to agent-doctor through the kagent controller.
# It runs from inside the cluster (the incident-service pod has Python), so your laptop
# needs nothing but kubectl. You can also chat with agent-doctor in the kagent UI.
source "$(dirname "$0")/lib.sh"
QUESTION="${*:-Is campus-agent healthy? Investigate and report.}"
kubectl -n campus exec deploy/incident-service -- python ask_doctor.py "$QUESTION"
echo; bold "Incident board: http://localhost:8080"
