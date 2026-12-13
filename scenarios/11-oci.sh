#!/usr/bin/env bash
# Scenario 11: OCI images: digest-pinned pulls, and approval is of a digest, not of a tag.
#
# What it proves:
#   1. Pulling by digest (docker.io/library/busybox@sha256:...) through <yardlock>/<feed>/ works once that digest
#      is approved; the tag resolves to the same digest.
#   2. `yardlock why`/`export` show what was approved: the digest. Tags are aliases of it.
#   3. A tag that points at a digest that is NOT approved is refused with MANIFEST_UNKNOWN and the request
#      link, even though the same repository has an approved image. That is exactly what happens when upstream
#      MOVES a tag: busybox:1.37.0 is approved (digest A); if upstream re-points 1.37.0 at digest B the feed
#      answers 404 for the tag until B is requested and approved, and everyone pinned to A keeps pulling A.
#      Upstream tags cannot be moved from a demo, so the second tag busybox:1.36.1 (digest B, never approved)
#      plays "the moved tag": the feed's decision for it is the same code path (digest not approved in this feed).
#   4. Pulling the unapproved digest directly is refused the same way.
# Idempotent: the approved digest lasts 30d in sandbox; the unapproved image is never requested.
# crane runs in the stack's clients image.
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
echo "OK: scenario 11"
