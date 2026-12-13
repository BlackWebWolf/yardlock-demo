#!/usr/bin/env bash
# Delete only the demo kind cluster. Idempotent.
source "$(dirname "$0")/../scripts/lib.sh"
CLUSTER=yardlock-demo
if kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then kind delete cluster --name "$CLUSTER"; else log "no cluster $CLUSTER"; fi
rm -rf "$DEMO_STATE/cluster"
