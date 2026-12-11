#!/usr/bin/env bash
# Pull every public image ahead of time (do this at home, not on venue Wi-Fi).
source "$(dirname "$0")/lib.sh"
KIND_NODE="kindest/node:$(kind version 2>/dev/null | grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
step "Pulling base and runtime images"
docker pull python:3.12-slim
docker pull "$QDRANT_IMAGE"
for img in $OBS_IMAGES $ADDON_IMAGES; do docker pull -q "$img" >/dev/null && ok "$img"; done
step "Pulling kagent charts"
helm pull oci://ghcr.io/kagent-dev/kagent/helm/kagent-crds --version "$KAGENT_VERSION" -d /tmp >/dev/null && ok "kagent-crds chart"
helm pull oci://ghcr.io/kagent-dev/kagent/helm/kagent --version "$KAGENT_VERSION" -d /tmp >/dev/null && ok "kagent chart"
step "Building app images (downloads Python packages + the embedding model)"
for svc in campus-agent campus-tools-mcp incident-service; do
  docker build -q -f "services/$svc/Dockerfile" -t "pdu/$svc:0.1.0" . >/dev/null && ok "pdu/$svc:0.1.0"
done
echo
bold "Done. The kind node image ($KIND_NODE) and kagent images are pulled during setup.sh;"
bold "run setup.sh once at home and keep the cluster (don't run teardown.sh) to be fully offline-ready."
