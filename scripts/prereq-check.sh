#!/usr/bin/env bash
# Checks that this laptop can run the workshop. Prints a clear pass/fail list.
source "$(dirname "$0")/lib.sh"
set +e
FAIL=0
check_cmd() {  # name, install hint
  if command -v "$1" >/dev/null 2>&1; then ok "$1 found ($("$1" $3 2>/dev/null | head -1))"
  else bad "$1 missing -> $2"; FAIL=1; fi
}

bold "Prerequisites for 'Who Watches the Agent?'"
check_cmd docker  "https://docs.docker.com/get-docker/"            "--version"
check_cmd kind    "https://kind.sigs.k8s.io/docs/user/quick-start/#installation" "version"
check_cmd kubectl "https://kubernetes.io/docs/tasks/tools/"        "version --client"
check_cmd helm    "https://helm.sh/docs/intro/install/"            "version --short"
if command -v kagent >/dev/null 2>&1; then ok "kagent CLI found (optional, not used by the scripts)"
else printf "  - kagent CLI not found (optional, not needed)\n"; fi

if docker info >/dev/null 2>&1; then
  ok "Docker daemon is running"
  MEM_GB=$(( $(docker info --format '{{.MemTotal}}') / 1024 / 1024 / 1024 ))
  if [ "$MEM_GB" -ge 6 ]; then ok "Docker has ${MEM_GB} GB RAM (need 6+)"
  else bad "Docker has only ${MEM_GB} GB RAM. Give Docker Desktop at least 6 GB (Settings > Resources)"; FAIL=1; fi
else
  bad "Docker daemon not running. Start Docker Desktop."; FAIL=1
fi

FREE_GB=$(df -Pk . | awk 'NR==2 {print int($4/1024/1024)}')
if [ "${FREE_GB:-0}" -ge 10 ]; then ok "${FREE_GB} GB free disk (need 10+)"
else bad "Only ${FREE_GB} GB free disk; images + cluster need about 10 GB"; FAIL=1; fi

if [ -f .env ] && grep -qE '^LLM_API_KEY=.+' .env; then ok ".env has an LLM_API_KEY"
else bad ".env missing or LLM_API_KEY empty -> cp .env.example .env and add your Groq key"; FAIL=1; fi

echo
if [ $FAIL -eq 0 ]; then bold "All good! Next: ./scripts/setup.sh"; else bold "Fix the items marked ✘ and run this again."; exit 1; fi
