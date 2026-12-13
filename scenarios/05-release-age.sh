#!/usr/bin/env bash
# Scenario 5: Release-age gate. A release younger than the feed's min_release_age (7d in staging and prod) is held,
# even with a clean scan; the sandbox (no gate) is not. Yardlock >= 0.3.0: a request walks the promotion chain.
#
# What it proves:
#   - the request for prod passes sandbox first (approved by policy, no gate there), then the
#     staging step is held by the release-age gate, and prod waits behind staging (the chain view says so);
#   - policy rule hold-young-release parks the item: `yardlock why` says "younger than the feed release-age gate"
#     and the version is not installable in staging/prod;
#   - the gate is the registry's publish time, not the request time (npm `time` metadata, pinned at scan);
#   - the hold is not a rejection: once published + 7d has passed the same item is evaluated again; a clean
#     non-major release then matches patch-minor-clean and is approved without a human (see "After the gate").
# Run-time input: a REAL release published in the last 6 days is looked up in the public registry metadata
# (`npm view <pkg> time`, read-only) over the packages in POOL_05 (ci-lib.sh) and the newest one Yardlock has never
# seen is used, so every run (and every day) uses a different one. If no pool package released in the last 6 days
# the script exits 3 ("no fresh release"): extend POOL_05 or run it later. The stack's 7d gate is NOT changed.
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/ci-lib.sh"
ensure_cli
command -v npm >/dev/null || die "npm is needed to read registry metadata"

pick_fresh() { # prints "name version published_epoch"
	local now cand name ver t
	now=$(date -u +%s)
	for cand in $POOL_05; do
		npm view "$cand" time --json 2>/dev/null | jq -r --argjson now "$now" '
			to_entries | map(select(.key | test("^[0-9]+\\.[0-9]+\\.[0-9]+$")))
			| map({v: .key, t: (.value | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601)})
			| map(select(($now - .t) < 6*86400 and ($now - .t) > 3600)) | sort_by(.t) | last // empty
			| "\(.v) \(.t)"' | while read -r ver t; do
				[ -n "$ver" ] || continue
				[ "$(why_json alice "$cand" "$ver" | jq -r .known)" = false ] && { echo "$cand $ver $t"; break; } || true
			done || true
	done | head -1
}
# SCENARIO_PKG=name@ver resumes a run whose request is already filed (no new request, no rescan).
if [ -n "${SCENARIO_PKG:-}" ]; then PKG_NAME=${SCENARIO_PKG%@*} PKG_VER=${SCENARIO_PKG##*@} PUB=0
else read -r PKG_NAME PKG_VER PUB < <(pick_fresh) || true; fi
[ -n "${PKG_NAME:-}" ] || { log "no fresh release (< 6 days, unseen) among the pool packages; extend POOL_05 or retry later"; exit 3; }
export PKG_NAME PKG_VER
say "picked: $PKG_NAME@$PKG_VER, published within the last 6 days (feeds staging and prod hold releases younger than 7d)"

step "1. request it for prod: the chain starts in sandbox"
ensure_request "$PKG_NAME" "$PKG_VER" "demo: fresh release" prod
# The scan worker is shared and can be minutes behind: wait (bounded, 50 min) for the policy outcome.
for i in $(seq 1 1000); do
	W=$(as alice yardlock why npm "$PKG_NAME" "$PKG_VER" --feed staging)
	case "$W" in *'hold until'*) break ;; esac
	sleep 3
done
RID=$(request_id "$PKG_NAME" "$PKG_VER" prod)
[ -n "$RID" ] || die "no request id"

step "2. sandbox approved it, the scan passes, but staging holds the release (and prod waits behind staging)"
show_chain "$RID"
OUT=$(as alice yardlock why npm "$PKG_NAME" "$PKG_VER" --feed sandbox --feed staging --feed prod)
printf '%s\n' "$OUT" | redact
printf "%s" "$OUT" | grep -q "younger than the feed release-age gate" || die "version was not held by the age gate"
[ "$(feed_state "$PKG_NAME" "$PKG_VER" sandbox)" = approved ] || die "sandbox (no age gate) did not approve the fresh release"
for f in staging prod; do
	[ "$(feed_state "$PKG_NAME" "$PKG_VER" $f)" = approved ] && die "$f approved a release younger than its age gate"
done

step "3. not installable in staging (the sandbox has no gate, but its tarball is not fetched here: dependencies would need their own approvals)"
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
npm_project "$WORK/st" staging alice
expect_fail "install of a held release" '404|E404|ETARGET' bash -c "cd '$WORK/st' && npm install --cache '$WORK/c2' '$PKG_NAME@$PKG_VER' 2>&1"

step "4. the hold is a state of the chain, not a person's queue"
[ "$(chain_state "$RID" staging)" = held ] || die "staging step is not held: $(chain_state "$RID" staging)"
[ "$(chain_state "$RID" prod)" = waiting ] || die "prod step should wait behind staging: $(chain_state "$RID" prod)"
say "staging: held; prod: waiting. Nobody has to decide anything until the gate passes."

step "5. nobody can waive the hold: a staging approver's approval is refused (yardlock >= bc0af8e)"
expect_fail "bob approving the held staging step" 'held' as bob yardlock approve "$RID" --feed staging --reason "try to skip the release-age gate"
[ "$(chain_state "$RID" staging)" = held ] || die "the refused approval changed the staging step: $(chain_state "$RID" staging)"
say "rule hold-young-release (staging, prod): age <= feed min_release_age (7d) -> hold, until published + 7d."
say "After the gate: the jobs worker re-evaluates the held step at 'hold until'. A patch/minor stable release with a"
say "clean scan then matches patch-minor-clean and is approved without a human, and the chain moves on to prod and"
say "its own gate; a new package or a major bump goes to review (scenario 3). A release the gate has already passed"
say "needs no waiting (scenarios 3 and 4 use old versions)."
log "scenario 05 OK"
