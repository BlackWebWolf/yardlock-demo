#!/usr/bin/env bash
# Scenario 3: Enforce. A new npm dependency is refused with the request link, `yardlock why` explains,
# alice requests it, bob (staging approver) approves, and the install then works.
#
# What it proves:
#   - an unapproved package cannot be installed through an enforcing feed (404 + request link in npm's output);
#   - `yardlock why` names the state and the exact next step;
#   - the requester cannot approve her own request (403 self_approval), a staging approver can;
#   - a request names where it stops (`--target staging`): without --target a 0.3.0 request goes through the chain to
#     prod. Sandbox approves the clean version by policy, then the staging step waits for a staging approver;
#   - an item that no auto rule matches goes to a human (default: review), after a clean scan.
# Idempotent: the package is the first entry of POOL_03 (ci-lib.sh) that Yardlock has never seen, so every run uses
# a fresh package; the stack is not reset. Pool exhausted -> the script says so and fails.
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/ci-lib.sh"
ensure_cli
FEED=staging
read -r PKG_NAME PKG_VER < <(fresh_pkg POOL_03 "${SCENARIO_PKG:-}")
export PKG_NAME PKG_VER YARDLOCK_FEED=$FEED
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
npm_project "$WORK" "$FEED" alice

step "1. alice adds a new dependency; the feed refuses it"
say "\$ npm install $PKG_NAME@$PKG_VER   (registry: <yardlock>/$FEED/npm/)"
out=$(cd "$WORK" && npm install "$PKG_NAME@$PKG_VER" 2>&1) && die "install of an unapproved package succeeded"
printf '%s\n' "$out" | redact | grep -E 'E404|404 Not Found|not approved|request it at' | sed -E 's/^npm (error|ERR!) //' | head -3
printf '%s\n' "$out" | grep -q 'requests/new' || die "npm output has no request link"

step "2. yardlock why explains and prints the next step"
show as alice yardlock why npm "$PKG_NAME" "$PKG_VER" --feed $FEED

step "3. alice files the request: target staging, so it walks sandbox > staging and stops there"
ensure_request "$PKG_NAME" "$PKG_VER" "demo: new dependency for acme-shop-web" $FEED
RID=$(request_id "$PKG_NAME" "$PKG_VER" $FEED)
[ -n "$RID" ] || die "no request id"
wait_step "$RID" $FEED in_review
show_chain "$RID"
show as alice yardlock why npm "$PKG_NAME" "$PKG_VER" --feed $FEED

step "4. self-approval is refused"
expect_fail "alice approving her own request" 'self_approval' as alice yardlock approve "$RID" --feed $FEED --reason "looks fine to me"

step "5. bob (staging-approvers) approves the staging step"
as bob yardlock approve "$RID" --feed $FEED --reason "reviewed: maintained, no install scripts, clean scan" | sed -n 1p | redact
wait_state "$PKG_NAME" "$PKG_VER" $FEED approved 60
show_chain "$RID"

step "6. the install now works"
(cd "$WORK" && npm install "$PKG_NAME@$PKG_VER" 2>&1 | tail -1) | redact
[ -d "$WORK/node_modules/$PKG_NAME" ] || die "package not installed"
say "installed: node_modules/$PKG_NAME"
log "scenario 03 OK"
