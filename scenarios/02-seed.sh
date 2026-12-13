#!/usr/bin/env bash
# Scenario 2: seed the baseline from what repositories already use.
#
# What it proves: `yardlock seed --repo DIR` reads lockfiles (package-lock.json, go.mod/go.sum, ...), prints a
# plan without changing anything (dry run is the default), and with --dry-run=false files one seed request that
# follows the promotion chain up to --target (default: prod). Filed by a member of the policy's seed group
# (alice, yardlock-seeders), clean versions past the release-age gate are auto-approved by the seed gate
# step by step (sandbox, then staging), with no manual promote and no approver.
#
# Prerequisites: policy with `feeds.staging.seed: {groups: [yardlock-seeders]}` (policy/policy.yaml; alice is a
# seeder in the local stack since yardlock 0.3.0). Without the gate the items wait for a staging approver:
# set SEED_GATE=0 to accept that outcome (default 1: the script fails unless the baseline is approved).
# Repo: scenarios/fixtures/seed-repo (two npm packages, one Go module, pinned, all older than 7 days).
# SEED_REPO=. seeds the whole demo repo instead. SEED_TARGET (default staging) is the last feed to reach.
# Each run files a new request (nothing to rotate).
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

repo=${SEED_REPO:-$SCN_DIR/fixtures/seed-repo}
cd "$(dirname "$repo")"; repo=./$(basename "$repo")
[ "$repo" != ./. ] || repo=.

target=${SEED_TARGET:-staging}

step "Dry run: the plan (nothing is filed)"
as alice yardlock seed --repo "$repo" --target "$target" | sed -n '/^Entries/,$p'

step "File the seed request"
out=$(as alice yardlock seed --repo "$repo" --target "$target" --dry-run=false --reason "demo scenario 2: baseline of what the repo uses today" --json)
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
python3 -I -c '
import json,sys
d=json.load(sys.stdin)
for c in d.get("chains", []):
    print(" chain:", " -> ".join("%s %s" % (x["feed"], x["state"]) for x in c["steps"]))' <<<"$st" | sort | uniq -c | sed -E 's/^ +//'
say "request status: $(jget 'd["status"]' <<<"$st")"
case $(jget 'd["status"]' <<<"$st") in
approved | decided) [ "$(jget 'all(x["state"] == "approved" for c in d["chains"] for x in c["steps"])' <<<"$st")" = True ] \
	|| fail "request decided but a chain step is not approved"
	say "seed gate admitted the baseline: clean, aged versions auto-approved up to $target" ;;
*) [ "${SEED_GATE:-1}" != 1 ] || fail "SEED_GATE=1 but the baseline was not auto-approved (status $(jget 'd["status"]' <<<"$st"))"
	say "no seed gate in this stack's policy: items wait for an approver ($YARDLOCK_URL/requests/$id)" ;;
esac

say
say "OK: plan printed, seed request filed and decided by the seed gate"
