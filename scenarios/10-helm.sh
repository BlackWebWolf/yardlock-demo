#!/usr/bin/env bash
# Scenario 10: Helm through Yardlock: repository alias, OCI chart, trivy-config review, image inventory.
#
# What it proves:
#   1. `helm repo add jetstack <yardlock>/<feed>/helm/jetstack` + `helm template` work; the feed's index.yaml
#      lists only approved chart versions (an unapproved one is "not found").
#   2. An OCI chart (ghcr.io/stefanprodan/charts/podinfo) is pulled and templated through the OCI registry.
#   3. If trivy-config finds a high misconfiguration the chart is held for a human (needs_review). In sandbox
#      and staging the approver is bob (group sandbox-approvers/staging-approvers); alice cannot approve.
#      `yardlock status <request>` shows the finding counts and the approver decision.
#   4. helm-images inventories the images the chart references; those are separate oci approvals.
# Idempotent: approved versions last 30d in sandbox. The refused versions (cert-manager v1.19.3, podinfo 6.7.0)
# are never requested. Helm runs in the stack's clients image (macOS Helm ignores SSL_CERT_FILE).
source "$(dirname "$0")/../scripts/lib.sh"
source "$(dirname "$0")/infra-lib.sh"
ensure_cli
FEED=sandbox
HELMDIR=$DEMO_DIR/infra/helm
W=$DEMO_STATE/helm-scenario
mkdir -p "$W"; chmod 0700 "$W"
CM_VER=v1.19.4 CM_REQ_BAD=v1.19.3 PI_VER=6.7.1 PI_BAD=6.7.0
PI=ghcr.io/stefanprodan/charts/podinfo

log "approvals (alice requests; scans run; bob decides if the policy asks for a human)"
ensure_approved helm jetstack/cert-manager $CM_VER $FEED bob
ensure_approved helm $PI $PI_VER $FEED bob

TOKEN=$(token alice)
# fresh directories per run (re-creating a just-deleted bind-mounted path confuses Docker Desktop mounts)
H=$W/h-$(date +%s)-$$; rm -rf "$W"/h-* 2>/dev/null || true
export HELM_CONFIG_HOME="$H/config" HELM_CACHE_HOME="$H/cache" HELM_DATA_HOME="$H/data"
export RUN_TOOL_ENV="HELM_CONFIG_HOME HELM_CACHE_HOME HELM_DATA_HOME"
mkdir -p "$H/config" "$H/cache/repository" "$H/data"
h() { run_tool "$CLIENTS_IMAGE" helm "$@"; }

echo "--- who decided (yardlock changes: approvals in the feed, by whom)"
as alice yardlock changes --feed $FEED --since 30d | awk '$3 == "approved" && $4 == "helm" {print $3, $4, $5, $6, $7}' | sort -u
rid=$(request_id_of helm jetstack/cert-manager $CM_VER $FEED)
[ -z "$rid" ] || { echo "--- request $rid with its scan summary (findings, decision)"; as alice yardlock status "$rid" | scrub | cut -c1-230; }

echo "--- classic repository alias: helm repo add, search, template"
h repo add jetstack "$YARDLOCK_URL/$FEED/helm/jetstack" --username token --password "$TOKEN" | scrub
h repo update | grep -E 'Successfully' || true
h search repo jetstack/cert-manager --versions | awk '{print $1, $2}'
h template cert-manager jetstack/cert-manager --version $CM_VER -n cert-manager -f "$HELMDIR/cert-manager.values.yaml" >"$W/cert-manager.yaml"
echo "cert-manager rendered: $(grep -c '^kind:' "$W/cert-manager.yaml") objects"
grep -E '^\s+image: ' "$W/cert-manager.yaml" | sed 's/^ *//' | sort -u
[ "$(grep -c '^kind: Deployment' "$W/cert-manager.yaml")" -ge 3 ] || die "cert-manager did not render"

echo "--- unapproved chart version ($CM_REQ_BAD) is not listed"
set +e; out=$(h pull jetstack/cert-manager --version $CM_REQ_BAD -d "$W" 2>&1); rc=$?; set -e
echo "$out" | scrub
[ $rc -ne 0 ] || die "pulling an unapproved chart version succeeded"
as alice yardlock why helm jetstack/cert-manager $CM_REQ_BAD --feed $FEED | scrub | sed -n 1,5p

echo "--- OCI chart: helm registry login, template"
printf '%s' "$TOKEN" | h registry login "$YARDLOCK_HOST" --username token --password-stdin | scrub
h template podinfo "oci://$YARDLOCK_HOST/$FEED/$PI" --version $PI_VER -n shop -f "$HELMDIR/podinfo.values.yaml" >"$W/podinfo.yaml"
echo "podinfo rendered: $(grep -c '^kind:' "$W/podinfo.yaml") objects"
grep -E '^\s+image: ' "$W/podinfo.yaml" | sed 's/^ *//' | sort -u
grep -q '^kind: Deployment' "$W/podinfo.yaml" || die "podinfo did not render"

echo "--- unapproved OCI chart version ($PI_BAD) is refused"
set +e; out=$(h pull "oci://$YARDLOCK_HOST/$FEED/$PI" --version $PI_BAD -d "$W" 2>&1); rc=$?; set -e
echo "$out" | scrub | cut -c1-300
[ $rc -ne 0 ] || die "pulling an unapproved OCI chart succeeded"

echo "--- helm-images / trivy-config scan results for the approved charts"
for r in "$(request_id_of helm jetstack/cert-manager $CM_VER $FEED)" "$(request_id_of helm $PI $PI_VER $FEED)"; do
	[ -z "$r" ] || as alice yardlock status "$r" --json | python3 -c '
import sys, json
d = json.load(sys.stdin)
def walk(o):
    if isinstance(o, dict):
        if "scanner" in o and ("findings" in o or "summary" in o): yield o
        for v in o.values(): yield from walk(v)
    elif isinstance(o, list):
        for v in o: yield from walk(v)
for s in walk(d): print({k: s[k] for k in ("scanner", "result", "summary") if k in s})
' | scrub
done
echo "OK: scenario 10"
