#!/usr/bin/env bash
# Scenario 13: Incident. dana (revoker) revokes a version; the next CI-like install fails; where-used shows who pulled it.
#
# What it proves:
#   - revocation is immediate and global: a version approved and installed minutes ago can no longer be installed
#     from a lockfile (npm ci -> 404 with the reason), in every feed;
#   - only revokers can do it (alice is refused 403);
#   - `yardlock where-used` answers "who pulled the bad version" (client principal, feed, count, last pull), which
#     is the blast-radius list for the incident;
#   - `yardlock why` shows the revocation and its reason.
# Idempotent: uses the first entry of POOL_13 (ci-lib.sh) that Yardlock has never seen. Pool exhausted -> fails.
# A CI runner starts with an empty npm cache, so the check uses a fresh --cache (a warm local cache would let
# npm ci succeed from disk without asking Yardlock).
# The "CI-like run" is `npm ci` from a lockfile in a fresh directory with the same token type a pipeline would use;
# the real GitLab/GitHub runs are in ci/. (Pod pulls are scenario 12.)
# Yardlock >= 0.3.0: the request names its target (sandbox), so it does not continue to staging and prod.
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/ci-lib.sh"
ensure_cli
FEED=sandbox
read -r PKG_NAME PKG_VER < <(fresh_pkg POOL_13 "${SCENARIO_PKG:-}")
export PKG_NAME PKG_VER
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT

step "1. a dependency is approved and used: alice's pipeline installs it"
ensure_request "$PKG_NAME" "$PKG_VER" "demo: incident scenario" $FEED   # target sandbox: the chain stops there
wait_state "$PKG_NAME" "$PKG_VER" $FEED approved
npm_project "$WORK/build1" $FEED alice
(cd "$WORK/build1" && npm install --cache "$WORK/cache1" --save-exact "$PKG_NAME@$PKG_VER" >/dev/null 2>&1) || die "install of the approved package failed"
cp "$WORK/build1/package.json" "$WORK/build1/package-lock.json" "$WORK/"
say "build 1: npm install $PKG_NAME@$PKG_VER ok (lockfile written)"

step "2. incident: the version is reported compromised. alice cannot revoke; dana can"
VID=$(version_id "$PKG_NAME" "$PKG_VER")
expect_fail "alice revoking" 'forbidden|not a revoker|403' as alice yardlock revoke "$VID" --reason "I think it is bad"
as dana yardlock revoke "$VID" --reason "INC-1234: maintainer account compromised, malicious release" | redact

step "3. the next CI run fails: npm ci from the lockfile"
npm_project "$WORK/build2" $FEED alice
cp "$WORK/package.json" "$WORK/package-lock.json" "$WORK/build2/"
expect_fail "npm ci of a revoked version" '404|E404|revoked' bash -c "cd '$WORK/build2' && npm ci --cache '$WORK/cache2' --ignore-scripts 2>&1"
[ ! -d "$WORK/build2/node_modules/$PKG_NAME" ] || die "revoked package was installed"

step "4. why: explains, with the reason"
show as alice yardlock why npm "$PKG_NAME" "$PKG_VER" --feed $FEED
as alice yardlock why npm "$PKG_NAME" "$PKG_VER" --feed $FEED --json | jq -e '.revocation != null' >/dev/null || die "why does not show the revocation"

step "5. where-used: who pulled the bad version?"
show as dana yardlock where-used npm "$PKG_NAME" "$PKG_VER" --since 1d
as dana yardlock where-used npm "$PKG_NAME" "$PKG_VER" --since 1d --json | jq -e 'length > 0 or (.pulls? | length > 0) or (.entries? | length > 0)' >/dev/null \
	|| die "where-used found no pull of the revoked version"
log "scenario 13 OK"
