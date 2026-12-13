#!/usr/bin/env bash
# Scenario 8: Go modules through GOPROXY, go.sum verified via the sumdb pass-through, unapproved version refused.
#
# What it proves:
#   1. `go build` works with GOPROXY pointing at one feed only (no ",direct"), authenticated through GOAUTH.
#   2. go.sum is written/verified by the go command against sum.golang.org, reached through the gateway's
#      <feed>/go/sumdb/ proxy (GOSUMDB is left at its default; GONOSUMDB/GOPRIVATE are not set).
#   3. A module version nobody requested is refused with a 404 whose body names the request link.
# Uses a throwaway module (scenarios/fixtures/go-hello), not services/api. Idempotent: modules stay approved
# (30d TTL in sandbox); the "unapproved" version (uuid v1.5.0) is never requested, so it stays refused.
# Needs Go >= 1.24 (GOAUTH).
source "$(dirname "$0")/../scripts/lib.sh"
source "$(dirname "$0")/infra-lib.sh"
ensure_cli
FEED=sandbox
GOFX=$DEMO_DIR/scenarios/fixtures/go-hello
W=$DEMO_STATE/go-scenario
{ [ ! -d "$W" ] || chmod -R u+w "$W"; }; rm -rf "$W"; mkdir -p "$W/src" "$W/mod"
cp "$GOFX"/go.mod "$GOFX"/main.go "$W/src/"

log "alice requests the module (sandbox auto-approves a clean, scanned version)"
ensure_approved go github.com/google/uuid v1.6.0 $FEED

# GOAUTH program: prints the Authorization header for the gateway (docs/clients/go.md).
cat >"$W/goauth" <<AUTH
#!/bin/sh
printf 'https://$YARDLOCK_HOST/\n\nAuthorization: Bearer %s\n\n' "\$YARDLOCK_TOKEN"
AUTH
chmod 700 "$W/goauth"
export GOAUTH="$W/goauth" GOPROXY="$YARDLOCK_URL/$FEED/go" GOFLAGS=-mod=mod GOMODCACHE="$W/mod" GOPATH="$W/gopath"
export GOTOOLCHAIN=local GONOSUMDB= GOPRIVATE= GONOSUMCHECK= GOSUMDB=sum.golang.org
export YARDLOCK_TOKEN; YARDLOCK_TOKEN=$(token alice)
RUN_TOOL_ENV="GOAUTH GOPROXY GOFLAGS GOMODCACHE GOPATH GOTOOLCHAIN GOSUMDB GONOSUMDB GOPRIVATE YARDLOCK_TOKEN GOCACHE GOFLAGS"
export GOCACHE="$W/gocache"; mkdir -p "$W/home"

echo "--- go build (go.sum is created and verified through the sumdb pass-through)"
(cd "$W/src" && gocmd go build ./... && gocmd go run .)
grep -q 'github.com/google/uuid v1.6.0 h1:' "$W/src/go.sum" || die "go.sum lacks the uuid hash"
echo "go.sum:"; sed 's/ h1:.*/ h1:<hash>/' "$W/src/go.sum" | sort
echo "--- GOSUMDB stayed default: go verifies against sum.golang.org via $FEED/go/sumdb/"
(cd "$W/src" && GOFLAGS=-mod=mod gocmd go mod verify)

echo "--- an unapproved version (uuid v1.5.0, never requested) is refused"
cd "$W/src"
set +e
out=$(gocmd go get github.com/google/uuid@v1.5.0 2>&1); rc=$?
set -e
echo "$out" | scrub
[ $rc -ne 0 ] || die "go get of an unapproved version succeeded"
echo "$out" | grep -q 'not approved in this feed' || die "refusal lacks the explanation"
echo "$out" | grep -q 'request it at' || die "refusal lacks the request link"
echo "--- yardlock why"
as alice yardlock why go github.com/google/uuid v1.5.0 --feed $FEED | scrub
echo "OK: scenario 8"
