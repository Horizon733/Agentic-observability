#!/usr/bin/env bash
# Back to a clean, healthy state: undo every break, clear incidents, re-seed the FAQs.
source "$(dirname "$0")/lib.sh"
for n in 1 2 3 4 5 6 7; do "./scripts/fix-$n.sh" >/dev/null 2>&1 && ok "fix-$n" || bad "fix-$n (check manually)"; done
kubectl -n campus exec deploy/incident-service -- python -c \
  "import urllib.request as u; u.urlopen(u.Request('http://localhost:8080/clear', method='POST'))" && ok "incidents cleared"
bold "Reset complete."
