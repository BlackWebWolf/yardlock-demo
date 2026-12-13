#!/usr/bin/env bash
# Scenario 11: OCI images: digest-pinned pulls, and approval is of a digest, not of a tag.
#
# What it proves:
#   1. Pulling by digest (docker.io/library/busybox@sha256:...) through <yardlock>/<feed>/ works once that digest
#      is approved; the tag resolves to the same digest. `yardlock export` shows the digest with its tags.
#   2. A tag that points at a digest that is NOT approved is refused with MANIFEST_UNKNOWN and the request link,
#      and so is that digest by name.
#   3. A MOVED TAG, for real, when the stack's optional local upstream registry is running (compose profile
#      `upstream`, docs/runbooks/local.md): the script publishes demo/app:1.0 there, alice requests it, it
#      pulls; the script then re-points demo/app:1.0 at another image upstream. The feed answers 404 for the tag
#      (the approval was of the old digest), the old digest still pulls, and `why` says the new one is not approved.
#      Without that registry the script falls back to a stand-in: busybox:1.36.1 (never approved) plays the moved tag.
# Idempotent: the approved digest lasts 30d in sandbox; the moved-to image is never requested. Each run resets
# upstream demo/app:1.0 to the first image before moving it. crane runs in the stack's clients image; the image
# is published with the host's docker (127.0.0.1:5001, the registry's published port).
source "$(dirname "$0")/../scripts/lib.sh"
source "$(dirname "$0")/infra-lib.sh"
ensure_cli
FEED=sandbox
REPO=docker.io/library/busybox
TAG_OK=1.37.0 TAG_MOVED=1.36.1
W=$DEMO_STATE/oci-scenario; mkdir -p "$W"; chmod 0700 "$W"

ensure_approved oci $REPO $TAG_OK $FEED bob

TOKEN=$(token alice)
# DOCKER_CONFIG is set inside the tool container only (setting it on the host would hide the docker CLI context)
RUN_TOOL_SET="DOCKER_CONFIG=$W/docker"
mkdir -p "$W/docker"
cr() { run_tool "$CLIENTS_IMAGE" crane "$@"; }
cr auth login "$YARDLOCK_HOST" -u alice -p "$TOKEN" >/dev/null 2>&1
REG=$YARDLOCK_HOST/$FEED/library/busybox

echo "--- what Yardlock approved: a digest (tags are aliases)"
DIGEST=$(as alice yardlock why oci $REPO $TAG_OK --feed $FEED --json | python3 -c 'import sys,json; print(json.load(sys.stdin)["resolved"]["digest"])')
echo "approved digest of busybox:$TAG_OK = $DIGEST"
as alice yardlock export --feed $FEED --format json | python3 -c '
import sys, json
for v in json.load(sys.stdin):
    if v["format"] == "oci" and v["package"] == "'$REPO'" and v["version"] == "'$DIGEST'":
        print("export: oci", v["package"], v["version"][:19] + "...", "approved, expires", v["expires_at"][:4] + "-..")'
[ "$(cr digest "$REG:$TAG_OK")" = "$DIGEST" ] || die "tag $TAG_OK does not resolve to the approved digest"

echo "--- pull by digest works (manifest and layers)"
cr manifest "$REG@$DIGEST" >"$W/manifest.json"
python3 -c 'import json; m=json.load(open("'$W/manifest.json'")); print("manifest media type:", m.get("mediaType"), "entries:", len(m.get("manifests", m.get("layers", []))))'
cr pull "$REG@$DIGEST" "$W/busybox.tar" >/dev/null && echo "crane pull by digest: ok ($(wc -c <"$W/busybox.tar" | tr -d ' ') bytes)"

UPSTREAM=127.0.0.1:${YARDLOCK_LOCAL_UPSTREAM_PORT:-5001}
UP=upstream.localhost/demo/app; PUB=$UPSTREAM/demo/app; UREG=$YARDLOCK_HOST/$FEED/$UP
publish() { # publish <busybox tag>: re-point upstream demo/app:1.0 at that image
	docker pull -q busybox:$1 >/dev/null && docker tag busybox:$1 $PUB:1.0 && docker push -q $PUB:1.0 >/dev/null
}
updigest() { curl -fsSI -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' "http://$UPSTREAM/v2/demo/app/manifests/1.0" | tr -d '\r' | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}'; }
# The real thing needs the stack's optional upstream registry AND a gateway that may fetch from it: the local
# compose file does not set YARDLOCK_UPSTREAM_ALLOW_CIDRS / _ALLOW_HTTP_HOSTS, so a gateway started from it answers
# 502 for upstream.localhost (docs/yardlock-prerequisites.md, "0.3.0 re-run"). Probe with a request.
real=0 why_not="the local upstream registry is not running (docs/runbooks/local.md, compose profile upstream)"
if curl -fsS -o /dev/null "http://$UPSTREAM/v2/" 2>/dev/null; then
	publish $TAG_OK; D1=$(updigest)
	if out=$(as alice yardlock request pkg oci $UP $D1 --feed $FEED --target $FEED --reason "demo: scenario 11 moved tag" 2>&1) || ! grep -q 'upstream' <<<"$out"; then real=1
	else why_not="the gateway answers 502 for upstream.localhost; the local stack sets neither YARDLOCK_UPSTREAM_ALLOW_CIDRS nor YARDLOCK_UPSTREAM_ALLOW_HTTP_HOSTS"; fi
fi
if [ $real = 1 ]; then
	echo "--- local upstream registry: publish demo/app:1.0 (= busybox:$TAG_OK), request it, pull it"
	publish $TAG_OK
	D1=$(updigest)
	echo "upstream demo/app:1.0 -> $D1"
	ensure_approved oci $UP $D1 $FEED bob
	as alice yardlock why oci $UP 1.0 --feed $FEED | scrub | sed -n 1,3p
	[ "$(cr digest "$UREG:1.0")" = "$D1" ] || die "the tag does not resolve to the approved digest"
	cr manifest "$UREG@$D1" >/dev/null && echo "pull by tag and by digest: ok, both $D1"

	echo "--- the tag is moved upstream (demo/app:1.0 now points at busybox:$TAG_MOVED)"
	publish $TAG_MOVED
	D2=$(updigest)
	echo "upstream demo/app:1.0 -> $D2"
	[ "$D1" != "$D2" ] || die "the tag did not move"
	set +e; out=$(cr manifest "$UREG:1.0" 2>&1); rc=$?; set -e
	echo "$out" | scrub | cut -c1-330
	[ $rc -ne 0 ] || die "the moved tag was served"
	echo "$out" | grep -q 'not approved in this feed' || die "refusal does not say the manifest is not approved"
	echo "--- the new digest is a different version: not approved, and not requested by moving the tag"
	set +e; out=$(cr manifest "$UREG@$D2" 2>&1); rc=$?; set -e
	echo "$out" | scrub | cut -c1-200
	[ $rc -ne 0 ] || die "an unapproved digest was served"
	as alice yardlock why oci $UP "$D2" --feed $FEED | scrub | sed -n 1,4p
	echo "--- everyone pinned to the old digest keeps pulling it"
	cr manifest "$UREG@$D1" >/dev/null && echo "still ok: $D1"
	publish $TAG_OK   # leave the upstream as the next run expects it
else
	echo "--- no real moved tag here ($why_not): a stand-in"
	echo "--- a tag whose digest is not approved is refused (what a moved tag looks like)"
	set +e; out=$(cr manifest "$REG:$TAG_MOVED" 2>&1); rc=$?; set -e
	echo "$out" | scrub | cut -c1-330
	[ $rc -ne 0 ] || die "a tag with an unapproved digest was served"
	echo "$out" | grep -q 'not approved in this feed' || die "refusal does not say the manifest is not approved"
	BAD=$(crane digest docker.io/library/busybox:$TAG_MOVED)
	echo "--- pulling the unapproved digest directly is refused too"
	set +e; out=$(cr manifest "$REG@$BAD" 2>&1); rc=$?; set -e
	echo "$out" | scrub | cut -c1-200
	[ $rc -ne 0 ] || die "an unapproved digest was served"
	echo "--- yardlock why for the unapproved one"
	as alice yardlock why oci $REPO $TAG_MOVED --feed $FEED | scrub | sed -n 1,4p
	echo "--- the approved digest is still pullable by digest"
	cr manifest "$REG@$DIGEST" >/dev/null && echo "still ok"
fi
echo "OK: scenario 11"
