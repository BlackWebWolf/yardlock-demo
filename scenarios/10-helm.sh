#!/usr/bin/env bash
# Scenario 10: Helm through Yardlock: repository alias, OCI chart, trivy-config review, image inventory.
#
# What it proves:
#   1. `helm repo add jetstack <yardlock>/<feed>/helm/jetstack` + `helm template` work; the feed's index.yaml
#      lists only approved chart versions (an unapproved one is "not found").
#   2. An OCI chart (ghcr.io/stefanprodan/charts/podinfo) is pulled and templated through the OCI registry.
#   3. The trivy-config review path, for real: both charts carry high/critical misconfiguration findings (operator
#      RBAC on secrets, default security contexts), so policy sends them to review instead of approving or
#      rejecting them (0.2.1: trivy-config no longer fails a chart). alice cannot approve; bob (sandbox-approvers)
#      reads `yardlock status <id> --findings` and decides with a reason that names the findings.
#   4. helm-images inventories the images the chart references (finding `helm-image`, info); they are separate
#      oci approvals, and the chart's approval does not approve them.
# Fresh chart versions (cert-manager v1.21.3, podinfo 6.11.0), requested with --target sandbox. Idempotent: approved
# versions last 30d in sandbox; after that (or on a new stack) the script requests and bob decides again. The
# refused versions (cert-manager v1.21.1, podinfo 6.10.2) are never requested. Helm runs in the stack's clients
# image (macOS Helm ignores SSL_CERT_FILE).
source "$(dirname "$0")/../scripts/lib.sh"
source "$(dirname "$0")/infra-lib.sh"
ensure_cli
FEED=sandbox
HELMDIR=$DEMO_DIR/infra/helm
W=$DEMO_STATE/helm-scenario
mkdir -p "$W"; chmod 0700 "$W"
CM_VER=v1.21.3 CM_REQ_BAD=v1.21.1 PI_VER=6.11.0 PI_BAD=6.10.2
PI=ghcr.io/stefanprodan/charts/podinfo

log "approvals (alice requests with --target $FEED; scans run; the policy sends both charts to review; bob decides)"
APPROVE_REASON="operator chart: RBAC on secrets and webhook configurations (trivy-config KSV-0041, KSV-0114) is what cert-manager does; accepted in sandbox" \
	ensure_approved helm jetstack/cert-manager $CM_VER $FEED bob
APPROVE_REASON="sample app chart, sandbox only: findings are the chart's default security context (KSV-0014, KSV-0118), nothing in the chart reaches secrets or the API server; a real team sets securityContext values before staging" \
	ensure_approved helm $PI $PI_VER $FEED bob

TOKEN=$(token alice)
# fresh directories per run (re-creating a just-deleted bind-mounted path confuses Docker Desktop mounts)
H=$W/h-$(date +%s)-$$; rm -rf "$W"/h-* 2>/dev/null || true
export HELM_CONFIG_HOME="$H/config" HELM_CACHE_HOME="$H/cache" HELM_DATA_HOME="$H/data"
export RUN_TOOL_ENV="HELM_CONFIG_HOME HELM_CACHE_HOME HELM_DATA_HOME"
mkdir -p "$H/config" "$H/cache/repository" "$H/data"
h() { run_tool "$CLIENTS_IMAGE" helm "$@"; }

for chart in "jetstack/cert-manager $CM_VER" "$PI $PI_VER"; do
	set -- $chart
	rid=$(request_id_of helm $1 $2 $FEED)
	[ -n "$rid" ] || continue
	echo "--- $1 $2: review path (request $rid)"
	as alice yardlock status "$rid" --json | python3 -c '
import sys, json, collections
d = json.load(sys.stdin); d = d[0] if isinstance(d, list) else d
for s in d["scans"]:
    c = collections.Counter(f["severity"] for f in s["findings"] if f["id"].startswith("KSV"))
    print("trivy-config findings by severity:", dict(sorted(c.items())))
    print("top rules:", ", ".join(sorted({f["id"] + " " + f["title"] for f in s["findings"] if f["id"].startswith("KSV") and f["severity"] in ("critical", "high")})[:3]))
    print("helm-images inventory:", ", ".join(sorted(f["location"].split(":")[-1] + "=" + f["title"] for f in s["findings"] if f["id"] == "helm-image")) or "(no images)")
for dec in d.get("decisions", []):
    print("decision:", dec["decider"]["subject"], dec["kind"], "in", ",".join(dec["feeds"]), "-", (dec.get("reason") or "")[:100])
' | scrub
done

echo "--- classic repository alias: helm repo add, search, template"
h repo add jetstack "$YARDLOCK_URL/$FEED/helm/jetstack" --username token --password "$TOKEN" | scrub
h repo update | grep -E 'Successfully' || true
h search repo jetstack/cert-manager --versions | awk -v v=$CM_VER 'NR==1 || $2 == v {print $1, $2}'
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

echo "--- the images the charts reference are not approved by approving the charts"
as alice yardlock why oci quay.io/jetstack/cert-manager-controller $CM_VER --feed $FEED | scrub | sed -n 1,3p
echo "OK: scenario 10"
