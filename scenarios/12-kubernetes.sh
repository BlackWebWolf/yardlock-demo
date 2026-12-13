#!/usr/bin/env bash
# Scenario 12: Kubernetes enforcement. Kyverno admits only digest-pinned images of the namespace's Yardlock feed,
# and containerd on the node has no way to reach Docker Hub even when admission is bypassed.
#
# What it proves:
#   1. A digest-pinned image from the staging feed (approved by bob after alice's request) runs in shop-staging
#      (pulled with an imagePullSecret created from alice's token; nothing secret is committed).
#   2. Kyverno rejects, in the labelled namespace: a Docker Hub image, and a Yardlock image without a digest.
#   3. Bypassing admission (namespace without the feed label) still cannot pull from Docker Hub: containerd's
#      hosts.toml for docker.io points at Yardlock only, so the pull fails with Yardlock's readable 401 (0.3.0), which
#      names the <host>/<feed>/<repository> convention. The node pulls without credentials (hosts.toml has none).
#   4. NetworkPolicy: default-deny egress with DNS + Yardlock allowed. The same pod and command are blocked with the
#      policy, allowed with it deleted, blocked again once restored: the block is the policy's (kindnet enforces it).
# Idempotent. Needs the cluster (this script runs cluster/up.sh, which is a no-op when it is up).
# Version rotation: none; the image is pinned by digest and stays approved (alpine 3.20, staging).
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
CLUSTER_DIR=$DEMO_DIR/cluster
export KUBECONFIG=$DEMO_STATE/cluster/kubeconfig
REG=$YARDLOCK_HOST
ALPINE=sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc
NODE=yardlock-demo-control-plane

step "0. cluster up (one kind node, containerd mirrors -> Yardlock only, Kyverno)"
"$CLUSTER_DIR/up.sh" >/dev/null 2>&1 || fail "cluster/up.sh failed (run it directly to see why)"
kubectl get nodes --no-headers | awk '{print "node " $2}'
kubectl get clusterpolicy images-from-yardlock --no-headers 2>/dev/null | awk '{print "policy " $1 " ready=" $4}'
kubectl get ns shop-staging -L yardlock.example.com/feed --no-headers | awk '{print "namespace " $1 " feed=" $NF}'

step "1. a digest-pinned Yardlock image runs"
say "\$ kubectl -n shop-staging run ok --image=<yardlock>/staging/library/alpine@$ALPINE"
kubectl -n shop-staging delete pod ok --ignore-not-found --wait >/dev/null
kubectl -n shop-staging apply -f - >/dev/null <<EOF || fail "pod was not admitted"
apiVersion: v1
kind: Pod
metadata: {name: ok}
spec:
  imagePullSecrets: [{name: yardlock}]
  containers: [{name: ok, image: "$REG/staging/library/alpine@$ALPINE", command: [sleep, "3600"]}]
EOF
kubectl -n shop-staging wait pod/ok --for=condition=Ready --timeout=180s >/dev/null || {
	kubectl -n shop-staging describe pod ok | tail -8 >&2; fail "pod did not become Ready"; }
kubectl -n shop-staging get pod ok --no-headers | awk '{print "pod " $1 " " $2 " " $3}'

step "2. Kyverno rejects images that are not from the feed"
say "\$ kubectl -n shop-staging run hub --image=nginx:1.27-alpine"
out=$(kubectl -n shop-staging run hub --image=nginx:1.27-alpine 2>&1) && fail "Docker Hub image admitted"
printf '%s\n' "$out" | grep -E 'admission webhook|Images must' | sed -E 's/^Error from server //; s/(rule [a-z-]+ failed at path [^ ]*).*/\1/; s/^ +//' | head -2
say "\$ kubectl -n shop-staging run notag --image=<yardlock>/staging/library/alpine:3.20   (no digest)"
out=$(kubectl -n shop-staging run notag --image="$REG/staging/library/alpine:3.20" 2>&1) && fail "tag-only image admitted"
printf '%s\n' "$out" | grep -E 'Images must' | head -1
say "\$ kubectl -n shop-staging run prodfeed --image=<yardlock>/prod/library/alpine@sha256:...   (other feed)"
out=$(kubectl -n shop-staging run prodfeed --image="$REG/prod/library/alpine@$ALPINE" 2>&1) && fail "other feed admitted"
printf '%s\n' "$out" | grep -E 'Images must' | head -1

step "3. admission bypassed (unlabelled namespace): containerd still cannot pull from Docker Hub"
say "\$ kubectl -n demo-bypass run hub --image=docker.io/library/nginx:1.27-alpine"
kubectl -n demo-bypass delete pod hub --ignore-not-found --wait >/dev/null
kubectl -n demo-bypass run hub --image=docker.io/library/nginx:1.27-alpine >/dev/null || fail "bypass namespace should admit"
for _ in $(seq 1 40); do
	st=$(kubectl -n demo-bypass get pod hub -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}' 2>/dev/null || true)
	case $st in ErrImagePull | ImagePullBackOff) break ;; esac; sleep 3
done
say "pod status: $st"
[ "$st" = ErrImagePull ] || [ "$st" = ImagePullBackOff ] || fail "bypass pod is not failing to pull (status '$st')"
say "\$ crictl pull docker.io/library/nginx:1.27-alpine   (on the node)"
out=$(docker exec "$NODE" crictl pull docker.io/library/nginx:1.27-alpine 2>&1) && fail "node pulled from Docker Hub"
printf '%s\n' "$out" | grep -o -E "GET request to https://[^ ]*/v2/[^ ]*: [0-9]+ [A-Za-z ]+" | head -1 | sed -E 's/\?.*:/ ...:/'
printf '%s\n' "$out" | grep -q -E "registry-1\.docker\.io|index\.docker\.io" && fail "containerd tried Docker Hub"
say "containerd contacted only the Yardlock host (no registry-1.docker.io in the error)"
# 0.3.0: the credential-less pull gets a readable 401 whose message names the <host>/<feed>/<repository> convention.
# containerd drops the response body and only prints the status, so show what the node was sent: the same two requests.
say "\$ curl https://<yardlock>/v2/library/nginx/manifests/1.27-alpine   (what the node asks, no credentials)"
msg=$(curl -s "$YARDLOCK_URL/v2/library/nginx/manifests/1.27-alpine" | jget 'd["errors"][0]["message"]')
say "$msg"
case $msg in *"<feed>"*"<repository>"*"imagePullSecret"*) ;; *) fail "Yardlock's pull-convention message is missing: $msg" ;; esac
say "\$ curl https://<yardlock>/v2/token?service=yardlock&scope=repository:library/nginx:pull   (the token request containerd makes)"
msg=$(curl -s "$YARDLOCK_URL/v2/token?service=yardlock&scope=repository:library/nginx:pull" | jget 'd["errors"][0]["message"]')
say "$msg"
case $msg in "credentials required: anonymous pull is disabled"*) ;; *) fail "unexpected token answer: $msg" ;; esac
kubectl -n demo-bypass delete pod hub --wait=false >/dev/null

step "4. NetworkPolicy: the egress block comes from the policy (same pod, same command, with and without it)"
NETPOL=$CLUSTER_DIR/netpol/default-deny-egress.yaml
HOST_IP=$(cat "$DEMO_STATE/cluster/host-ip")
apply_netpol() { sed -e "s#__YARDLOCK_IP__#$HOST_IP#" "$NETPOL" | kubectl -n shop-staging apply -f - >/dev/null; }
egress() { # <namespace> <pod>: reach the internet from the pod (busybox wget, 5s)
	if kubectl -n "$1" exec "$2" -- wget -q -T 5 -O /dev/null http://example.com 2>/dev/null; then echo ALLOWED; else echo BLOCKED; fi
}
kubectl -n shop-staging get networkpolicy --no-headers | awk '{print "networkpolicy " $1}'
say "\$ kubectl -n shop-staging exec ok -- wget -T 5 http://example.com   (policies applied)"
with=$(egress shop-staging ok); say "egress to the internet: $with"
[ "$with" = BLOCKED ] || fail "egress is allowed with the NetworkPolicy applied (the CNI does not enforce it?)"
say "\$ kubectl -n shop-staging delete networkpolicy --all   (same pod, same command)"
kubectl -n shop-staging delete networkpolicy --all >/dev/null
trap apply_netpol EXIT   # put the policies back even if the check below fails
without=$(egress shop-staging ok); say "egress to the internet: $without"
apply_netpol; trap - EXIT
[ "$without" = ALLOWED ] || fail "egress is still blocked without the NetworkPolicy: the block is not from the policy (node network?)"
say "\$ kubectl -n shop-staging apply -f netpol/default-deny-egress.yaml   (policies restored)"
again=$(egress shop-staging ok); say "egress to the internet: $again"
[ "$again" = BLOCKED ] || fail "egress is not blocked again after restoring the policy"
kubectl -n shop-staging delete pod ok --wait=false >/dev/null
