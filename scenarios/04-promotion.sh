#!/usr/bin/env bash
# Scenario 4: Promotion sandbox -> staging -> prod, step by step, with separation of duties (Yardlock >= 0.3.0).
#
# What it proves:
#   - a request for prod walks the promotion chain: sandbox is decided first (policy sandbox-open approves a clean new
#     package, nobody had to decide), then staging (bob), then prod (carol). No feed is skipped, and a step only opens
#     once the one before it is approved: carol cannot decide prod while staging still waits for bob;
#   - four-eyes holds on every step: alice (the requester) cannot approve any of them, and an approver of another
#     feed cannot decide a step (bob not prod, carol not staging);
#   - promotion by approvers stays available: `yardlock promote --format --package --version --to FEED`. promotes_from
#     is enforced (a version not approved in staging cannot be promoted to prod: 409 not_approved), only approvers of
#     the target feed may promote (alice: 403), and a promotion that policy does not auto-approve is a request in
#     the target feed whose requester is the promoter, so bob cannot approve his own staging promotion but grace
#     (staging and prod approver, now with an API token) can, and carol's prod promotion is decided by grace.
# Idempotent: uses the first two entries of POOL_04 (ci-lib.sh) that Yardlock has never seen: package A walks the whole
# chain as ONE request for prod, package B is promoted feed by feed with `yardlock promote`. Pool exhausted -> fails.
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/ci-lib.sh"
ensure_cli
read -r PKG_NAME PKG_VER < <(fresh_pkg POOL_04 "${SCENARIO_PKG:-}")

step "1. one request for prod: alice names the target, Yardlock walks the chain"
ensure_request "$PKG_NAME" "$PKG_VER" "demo: promotion chain" prod
RID=$(request_id "$PKG_NAME" "$PKG_VER" prod)
[ -n "$RID" ] || die "no request id"
wait_step "$RID" staging in_review
show_chain "$RID"
say "sandbox was approved by policy; staging waits for staging-approvers; prod has not started."

step "2. no step is skipped, and the requester decides none of them"
expect_fail "carol deciding prod before staging" 'conflict' as carol yardlock approve "$RID" --feed prod --reason "skip staging"
expect_fail "alice approves staging" 'self_approval' as alice yardlock approve "$RID" --feed staging --reason "me again"
expect_fail "carol approves staging" 'not an approver of feed staging' as carol yardlock approve "$RID" --feed staging --reason "wrong feed"

step "3. staging: bob decides his step"
as bob yardlock approve "$RID" --feed staging --reason "staging approver: scan clean, same bytes as sandbox" | sed -n 1p | redact
wait_step "$RID" prod in_review 60
show_chain "$RID"

step "4. prod: only now open; bob is not a prod approver, carol is"
expect_fail "bob approves prod" 'not an approver of feed prod' as bob yardlock approve "$RID" --feed prod --reason "not mine to decide"
expect_fail "alice approves prod" 'self_approval' as alice yardlock approve "$RID" --feed prod --reason "and prod too"
as carol yardlock approve "$RID" --feed prod --reason "prod approver: staged first, scan clean" | sed -n 1p | redact
wait_state "$PKG_NAME" "$PKG_VER" prod approved 60
show_chain "$RID"
show as alice yardlock why npm "$PKG_NAME" "$PKG_VER" --feed sandbox --feed staging --feed prod

step "5. approvers can also promote: package B, feed by feed with 'yardlock promote'"
read -r B_NAME B_VER < <(fresh_pkg POOL_04 "${SCENARIO_PKG_B:-}")
ensure_request "$B_NAME" "$B_VER" "demo: promotion by approvers" sandbox >/dev/null
wait_state "$B_NAME" "$B_VER" sandbox approved
B=(--format npm --package "$B_NAME" --version "$B_VER")
say "carol tries to promote B straight to prod (promotes_from is staging):"
expect_fail "skip staging" 'not_approved' as carol yardlock promote "${B[@]}" --to prod --reason "skip staging"
say "alice (a requester, not an approver) tries to promote B to staging:"
expect_fail "non-approver promote" 'not an approver' as alice yardlock promote "${B[@]}" --to staging --reason "let me"

step "6. a promotion that policy does not auto-approve is a request: the promoter cannot approve it"
out=$(as bob yardlock promote "${B[@]}" --to staging --reason "promote B to staging"); printf '%s\n' "$out" | sed -E "s/$B_NAME/<pkg-b>/g" | redact
printf '%s' "$out" | grep -q 'needs review' || die "promotion of a new package did not become a request: $out"
BR=$(printf '%s' "$out" | sed -nE 's/.*filed request ([0-9]+).*/\1/p')
expect_fail "bob approves his own promotion" 'self_approval' as bob yardlock approve "$BR" --feed staging --reason "my own promotion"
as grace yardlock approve "$BR" --feed staging --reason "second staging approver"  | sed -n 1p | redact
wait_state "$B_NAME" "$B_VER" staging approved 60
say "staging: promoted by bob, approved by grace"

step "7. the same for prod: carol promotes, grace approves"
out=$(as carol yardlock promote "${B[@]}" --to prod --reason "promote B to prod"); printf '%s\n' "$out" | sed -E "s/$B_NAME/<pkg-b>/g" | redact
CR=$(printf '%s' "$out" | sed -nE 's/.*filed request ([0-9]+).*/\1/p')
[ -n "$CR" ] || die "prod promotion did not become a request: $out"
expect_fail "carol approves her own promotion" 'self_approval' as carol yardlock approve "$CR" --feed prod --reason "my own promotion"
as grace yardlock approve "$CR" --feed prod --reason "second prod approver" | sed -n 1p | redact
wait_state "$B_NAME" "$B_VER" prod approved 60
say "prod: promoted by carol, approved by grace"
log "scenario 04 OK"
