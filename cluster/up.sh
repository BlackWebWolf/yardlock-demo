#!/usr/bin/env bash
# Create (or converge) the one-node kind cluster "yardlock-demo" wired to the Yardlock stack:
#   - containerd: every public registry (docker.io, ghcr.io, ...) is mirrored to Yardlock ONLY, no fallback;
#     the stack's CA is mounted into the node; the stack's host name is mapped to the Docker host.
#   - Kyverno (admission controller only), its images pulled through Yardlock (feed staging), and the policy
#     images-from-yardlock; namespace shop-staging (feed=staging) with default-deny egress.
# Yardlock 0.3.0 notes:
#   - Requests name the chain end with --target (here staging); `--feed X` alone would go to prod.
#   - Kyverno charts default to reg.kyverno.io; this demo pulls the same images as ghcr.io/kyverno/* (no stack
#     setting). To use reg.kyverno.io instead, the stack needs YARDLOCK_OCI_ENDPOINTS=reg.kyverno.io=reg.kyverno.io
#     and the chart's image.registry becomes <host>/staging/reg.kyverno.io.
#   - Pods authenticate with an imagePullSecret (alice's token, below). Alternative that needs no secret: scoped
#     anonymous pull for the kind network on the stack, YARDLOCK_OCI_ANONYMOUS_PULL_CIDRS=<kind subnet, see
#     `docker network inspect kind`> with YARDLOCK_OCI_ANONYMOUS_PULL_FEEDS=staging (docs/configuration.md); that
#     also lets containerd mirrors (no credentials) pull. Not applied here: it is a stack setting, and the demo shows
#     the credential-less 401 in scenario 12 step 3. Behind Docker Desktop/colima the gateway sees the VM's NAT
#     address as the peer, so check which address it logs before choosing the CIDR.
#   - kind has no extraHosts: step 3 maps the stack host to host.docker.internal inside the node (runbook
#     docs/runbooks/local.md, "Containers, builds and kind reaching the stack"); repeat after a node restart.
#     That is done by hand per node because the stack's port is published on the host only.
# Idempotent. Only touches the kind cluster named yardlock-demo.
source "$(dirname "$0")/../scripts/lib.sh"
ensure_cli
. "$DEMO_DIR/cluster/images.env"
CLUSTER=yardlock-demo
NODE=$CLUSTER-control-plane
W=$DEMO_STATE/cluster; mkdir -p "$W/certs.d"
H=${YARDLOCK_HOST%:*}
FEED=staging
export KUBECONFIG=$W/kubeconfig

command -v kind >/dev/null || { log "installing kind v0.31.0 into .bin"; GOBIN=$DEMO_DIR/.bin go install sigs.k8s.io/kind@v0.31.0; }
command -v kubectl >/dev/null && command -v helm >/dev/null || die "kubectl and helm are required"
render() { sed -e "s#yardlock.example.com#$YARDLOCK_HOST#g" "$@"; }

# 1. containerd registry config: Yardlock only.
rm -rf "$W/certs.d"; mkdir -p "$W/certs.d/$YARDLOCK_HOST"
cp "$YARDLOCK_CA" "$W/certs.d/$YARDLOCK_HOST/ca.crt"
render "$DEMO_DIR/cluster/containerd/yardlock.hosts.toml" >"$W/certs.d/$YARDLOCK_HOST/hosts.toml"
for r in docker.io ghcr.io quay.io registry.k8s.io gcr.io; do
	mkdir -p "$W/certs.d/$r"; render "$DEMO_DIR/cluster/containerd/mirror.hosts.toml" >"$W/certs.d/$r/hosts.toml"
done
sed -e "s#__CERTS_DIR__#$W/certs.d#" "$DEMO_DIR/cluster/kind.yaml" >"$W/kind.yaml"

# 2. cluster
if kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then log "kind cluster $CLUSTER exists"
else log "creating kind cluster $CLUSTER (one node)"; kind create cluster --config "$W/kind.yaml" --kubeconfig "$KUBECONFIG" --wait 120s; fi
kind export kubeconfig --name "$CLUSTER" --kubeconfig "$KUBECONFIG" >/dev/null

# 3. the node resolves the stack's host name to the Docker host (host.docker.internal)
HOST_IP=$(docker exec "$NODE" getent ahostsv4 host.docker.internal | awk 'NR==1{print $1}')
[ -n "$HOST_IP" ] || die "host.docker.internal does not resolve in the node"
echo "$HOST_IP" >"$W/host-ip"
docker exec "$NODE" sh -c "grep -v ' $H\$' /etc/hosts >/tmp/h; cat /tmp/h >/etc/hosts; echo '$HOST_IP $H' >>/etc/hosts"
docker exec "$NODE" sh -c "getent hosts $H >/dev/null" || die "node cannot resolve $H"

# 4. images for the cluster come through Yardlock: request in staging, bob approves what needs review
ensure_image() { # <ref with @digest>: request it in the feed (unless pending/approved), wait for the scan, bob approves
	local ref=$1 why id out
	why=$(as alice yardlock why oci "${ref%%:*}" "${ref##*@}" --feed $FEED 2>&1 || true)
	grep -q "Feed $FEED: approved" <<<"$why" && return
	id=$(sed -n "s/.*pending (request \([0-9]*\)).*/\1/p" <<<"$why" | head -1)
	if [ -z "$id" ]; then
		log "requesting $ref in $FEED"
		printf 'FROM %s\n' "$ref" >"$W/Dockerfile.req"
		id=$(as alice yardlock request "$W/Dockerfile.req" --feed $FEED --target $FEED --reason "demo cluster image" --json | jq -r '.[0].id')
	fi
	log "waiting for the scan of $ref (request $id; the first scan of a large multi-arch image can take minutes)"
	for _ in $(seq 1 180); do
		out=$(as alice yardlock status "$id" --json)
		[ "$(jq -r '[.items[].version.state]|map(select(.=="quarantined" or .=="scanning"))|length' <<<"$out")" = 0 ] && break; sleep 5
	done
	as bob yardlock approve "$id" --reason "demo: cluster image" >/dev/null || true
}
for r in "$KYVERNO_IMAGE" "$KYVERNOPRE_IMAGE"; do ensure_image "$r"; done

# 5. pull secret from the persona token (created here, never committed)
pull_secret() { # <namespace>
	kubectl create namespace "$1" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
	kubectl -n "$1" create secret docker-registry yardlock --docker-server="$YARDLOCK_HOST" \
		--docker-username=alice --docker-password="$(token alice)" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
}
kubectl create namespace kyverno --dry-run=client -o yaml | kubectl apply -f - >/dev/null  # the chart creates its own pull secret

# 6. Kyverno, admission controller only, images via Yardlock
CHART=$W/kyverno-$KYVERNO_CHART_VERSION.tgz
if [ ! -f "$CHART" ]; then
	helm pull kyverno --repo https://kyverno.github.io/kyverno --version "$KYVERNO_CHART_VERSION" -d "$W"
	(cd "$W" && shasum -a 256 -c "$DEMO_DIR/cluster/kyverno/chart.sha256") || { rm -f "$CHART"; die "chart checksum mismatch"; }
fi
reg=$YARDLOCK_HOST/$FEED/ghcr.io
helm upgrade --install kyverno "$CHART" -n kyverno -f "$DEMO_DIR/cluster/kyverno/values.yaml" \
	--set "imagePullSecrets.yardlock.registry=$YARDLOCK_HOST,imagePullSecrets.yardlock.username=alice,imagePullSecrets.yardlock.password=$(token alice)" \
	--set "global.imagePullSecrets[0].name=yardlock" --set "admissionController.container.image.registry=$reg" --set "admissionController.container.image.repository=kyverno/kyverno" \
	--set "admissionController.container.image.tag=${KYVERNO_IMAGE#*:}" \
	--set "admissionController.initContainer.image.registry=$reg" --set "admissionController.initContainer.image.repository=kyverno/kyvernopre" \
	--set "admissionController.initContainer.image.tag=${KYVERNOPRE_IMAGE#*:}" \
	--wait --timeout 6m

# 7. policy, namespace, network policy
for i in $(seq 1 30); do
	sed "s#__YARDLOCK_REGISTRY__#$YARDLOCK_HOST#g" "$DEMO_DIR/cluster/kyverno/images-from-yardlock.yaml" | kubectl apply -f - >/dev/null 2>&1 && break; sleep 5
done
sed "s#__YARDLOCK_REGISTRY__#$YARDLOCK_HOST#g" "$DEMO_DIR/cluster/kyverno/images-from-yardlock.yaml" | kubectl apply -f -
pull_secret shop-staging
kubectl label namespace shop-staging yardlock.example.com/feed=$FEED --overwrite >/dev/null
sed -e "s#__YARDLOCK_IP__#$HOST_IP#" "$DEMO_DIR/cluster/netpol/default-deny-egress.yaml" | kubectl -n shop-staging apply -f - >/dev/null
pull_secret demo-bypass   # no feed label: Kyverno does not cover it (scenario 12 uses it to test containerd)
log "cluster ready: KUBECONFIG=$KUBECONFIG"
