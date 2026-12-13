#!/usr/bin/env bash
# Scenario 2: seed the baseline from what repositories already use.
#
# What it proves: `yardlock seed --repo DIR` reads lockfiles (package-lock.json, go.mod/go.sum, ...), prints a
# plan without changing anything (dry run is the default), and with --dry-run=false files one seed request
# for the staging/prod chain. Past the release-age gate and with a clean scan, the policy's seed gate can
# auto-approve the whole baseline; without the gate every item waits for a person.
#
# Prerequisites: none for the plan and the filing. For the auto-approve half the stack's policy needs
# `feeds.staging.seed: {groups: [...], until: ...}` (docs/yardlock-prerequisites.md); set SEED_GATE=1 to
# require it. Otherwise the script reports "in review" and still passes.
# Repo: scenarios/fixtures/seed-repo (two npm packages, one Go module, pinned). SEED_REPO=. seeds the whole
# demo repo instead. Each run files a new request (nothing to rotate).
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

repo=${SEED_REPO:-$SCN_DIR/fixtures/seed-repo}
cd "$(dirname "$repo")"; repo=./$(basename "$repo")
[ "$repo" != ./. ] || repo=.

step "Dry run: the plan (nothing is filed)"
as alice yardlock seed --repo "$repo" | sed -n '/^Entries/,$p'

step "File the seed request"
out=$(as alice yardlock seed --repo "$repo" --dry-run=false --reason "demo scenario 2: baseline of what the repo uses today" --json)
id=$(jget 'd[0]["id"] if isinstance(d,list) else d["id"]' <<<"$out")
st=$(wait_decided alice "$id")
say "request kind:   $(jget 'd["kind"]' <<<"$st")"
say "target feeds:   $(jget '",".join(d["feeds"])' <<<"$st")"
say "items:          $(jget 'len(d["items"])' <<<"$st")"
python3 -I -c '
import json,sys
d=json.load(sys.stdin)
for i in d["items"]:
    v=i["version"]; print(" -", v["format"], v["package"], v["display_version"])' <<<"$st" | sort
[ "$(jget 'd["kind"]' <<<"$st")" = seed ] || fail "request kind is not seed"
[ "$(jget 'len(d["items"])' <<<"$st")" -ge 3 ] || fail "expected at least 3 seed items"
case $(jget 'd["status"]' <<<"$st") in
approved) say "seed gate admitted the baseline: clean, aged versions auto-approved" ;;
*) [ "${SEED_GATE:-0}" != 1 ] || fail "SEED_GATE=1 but the baseline was not auto-approved"
	say "no seed gate in this stack's policy: items wait for a staging approver ($YARDLOCK_URL/requests/$id)" ;;
esac

say
say "OK: plan printed, seed request filed"
