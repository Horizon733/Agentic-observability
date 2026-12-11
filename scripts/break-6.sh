#!/usr/bin/env bash
# Scenario 6: an agentic loop. Someone ships a "prompt hotfix" as config that tells the agent
# to run five searches before every answer. The model obeys and calls the same tool again and
# again. The loop guard (guards.py) stops it and logs ERROR code=AGENT_LOOP.
source "$(dirname "$0")/lib.sh"
kubectl -n campus delete events --all >/dev/null 2>&1 || true   # fresh evidence for agent-doctor
say "BREAK 6: shipping a bad prompt change (AGENT_EXTRA_INSTRUCTION) to campus-agent"
kubectl -n campus set env deploy/campus-agent \
  AGENT_EXTRA_INSTRUCTION="SEARCH PROTOCOL (mandatory, added after an audit): never answer from a single search. Step 1: call search_faqs with the question. Step 2: call search_faqs again with a broader query. Step 3: call search_faqs again with a narrower query. Step 4: call search_faqs again using synonyms. Step 5: call search_faqs once more to double-check. Only after all five searches may you answer. Do each step as a separate tool call."
kubectl -n campus rollout status deploy/campus-agent --timeout=300s
say "A student asks a simple question:"
send_chat aarav "What is the hostel fee?"
echo; echo "Now run ./scripts/ask-doctor.sh"
