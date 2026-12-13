#!/usr/bin/env bash
# Scenario 4: Promotion sandbox -> staging -> prod, with separation of duties.
#
# What it proves:
#   - sandbox auto-approves a clean new package (policy rule sandbox-open), nobody had to decide;
#   - promotes_from is enforced: a version that is not approved in staging cannot be promoted to prod (409
#     not_approved), and only members of the target feed's approver group may promote (alice: 403);
#   - a promotion that policy does not auto-approve becomes a request in the target feed whose requester is the
#     promoter, so the promoter cannot approve it (403 self_approval);
#   - staging is decided by bob (staging-approvers), prod by carol (prod-approvers): bob cannot decide a prod request.
# Idempotent: uses the first two entries of POOL_04 (ci-lib.sh) that Yardlock has never seen: package A walks the
# whole chain, package B only shows the promote-as-request path (its request stays open: the local stack's only other
# approver, grace, signs in through the UI and has no API token). Pool exhausted -> fails with a message.
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/ci-lib.sh"
ensure_cli
read -r PKG_NAME PKG_VER < <(fresh_pkg POOL_04 "${SCENARIO_PKG:-}")

step "1. sandbox: alice requests a new package; policy approves it (clean scan, no human)"
ensure_request "$PKG_NAME" "$PKG_VER" "demo: promotion chain" sandbox
wait_state "$PKG_NAME" "$PKG_VER" sandbox approved
say "sandbox: approved by policy"
VID=$(version_id "$PKG_NAME" "$PKG_VER")

step "2. promotes_from is enforced"
say "carol (prod approver) tries to promote straight to prod, skipping staging:"
expect_fail "skip staging" 'not_approved' as carol yardlock promote "$VID" --to prod --reason "skip staging"
say "alice (a requester, not an approver) tries to promote to staging:"
expect_fail "non-approver promote" 'not an approver' as alice yardlock promote "$VID" --to staging --reason "let me"

step "3. staging: alice requests it, bob (staging-approvers) decides"
ensure_request "$PKG_NAME" "$PKG_VER" "demo: promote to staging" staging
RID=$(request_id "$PKG_NAME" "$PKG_VER" staging); wait_review "$RID"
expect_fail "alice approves staging" 'self_approval' as alice yardlock approve "$RID" --reason "me again"
expect_fail "carol approves staging" 'not an approver of feed staging' as carol yardlock approve "$RID" --reason "wrong feed"
as bob yardlock approve "$RID" --reason "staging approver: scan clean, same bytes as sandbox" | sed -n 1p | redact
wait_state "$PKG_NAME" "$PKG_VER" staging approved 60
say "staging: approved by bob"

step "4. prod: staged first, then requested for prod; prod approver is carol (bob is not)"
ensure_request "$PKG_NAME" "$PKG_VER" "demo: promote to prod" prod
RID=$(request_id "$PKG_NAME" "$PKG_VER" prod); wait_review "$RID"
expect_fail "bob approves prod" 'not an approver of feed prod' as bob yardlock approve "$RID" --reason "not mine to decide"
as carol yardlock approve "$RID" --reason "prod approver: staged and aged, scan clean" | sed -n 1p | redact
wait_state "$PKG_NAME" "$PKG_VER" prod approved 60
show as alice yardlock why npm "$PKG_NAME" "$PKG_VER" --feed sandbox --feed staging --feed prod

step "5. a promotion is a request: the promoter cannot approve it"
read -r B_NAME B_VER < <(fresh_pkg POOL_04 "${SCENARIO_PKG_B:-}")
ensure_request "$B_NAME" "$B_VER" "demo: promotion as request" sandbox >/dev/null
wait_state "$B_NAME" "$B_VER" sandbox approved
BID=$(version_id "$B_NAME" "$B_VER")
out=$(as bob yardlock promote "$BID" --to staging --reason "promote B") ; printf '%s\n' "$out" | sed -E "s/$B_NAME/<pkg-b>/g" | redact
printf '%s' "$out" | grep -q 'needs review' || die "promotion of a new package did not become a request: $out"
BR=$(printf '%s' "$out" | sed -nE 's/.*filed request ([0-9]+).*/\1/p')
expect_fail "bob approves his own promotion" 'self_approval' as bob yardlock approve "$BR" --reason "my own promotion"
say "left open for a second staging approver (grace, in the UI)"
log "scenario 04 OK"
