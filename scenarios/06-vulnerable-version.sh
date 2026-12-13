#!/usr/bin/env bash
# Scenario 6: a version with known vulnerabilities does not auto-approve.
#
# What it proves: the osv and trivy checks read the offline vulnerability databases. A critical finding
# (minimist 0.0.8, prototype pollution) makes the verdict "fail" and the policy rejects the version on its own.
# A high finding (lodash 4.17.20) is a "warn": no auto-approval, the request waits for a person (needs_review).
# Findings are shown by `yardlock status` and, in the web UI, on the request page (Scans card, link printed below).
#
# Prerequisites: stack with the osv/trivy checks and the standard policy (the local stack default).
# Versions: fixed (the finding is a property of the version); each run files a new request, nothing else changes.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

summarize() { # <status-json>: one line per severity of the combined scan
	python3 -I -c '
import json,sys,collections
d=json.load(sys.stdin); s=d["scans"][0]; c=collections.Counter(f["severity"] for f in s["findings"])
print("scan verdict:", s["status"], "| checks:", s["summary"])
print("findings:", ", ".join(f"{k}={c[k]}" for k in ("critical","high","medium","low") if c[k]) or "none")
print("example:", sorted(set(f["id"] for f in s["findings"]))[0])' <<<"$1"
}

step "Critical finding: npm minimist@0.0.8 into sandbox"
id=$(req_id alice npm minimist 0.0.8 sandbox "demo scenario 6: vulnerable version, expect reject")
st=$(wait_decided alice "$id")
say "request status: $(jget 'd["status"]' <<<"$st")"
say "policy rule:    $(jget 'd["items"][0]["outcome"]["rule_ids"][0]' <<<"$st")"
summarize "$st" | sed -E 's/^example: .*/example: <finding id>/'
[ "$(jget 'd["status"]' <<<"$st")" = rejected ] || fail "expected the critical version to be rejected"
[ "$(jget 'd["items"][0]["outcome"]["rule_ids"][0]' <<<"$st")" = reject-failed-scan ] || fail "expected rule reject-failed-scan"
say "web UI: $(jget 'd["id"]' <<<"$st" | sed "s#^#$YARDLOCK_URL/requests/#") (request page, Scans card lists every finding)"

step "Why is it not installable?"
as alice yardlock why npm minimist 0.0.8 --feed sandbox | sed -n 1,6p || true

step "High finding: npm lodash@4.17.20 into sandbox"
id=$(req_id alice npm lodash 4.17.20 sandbox "demo scenario 6: vulnerable version, expect review")
st=$(wait_decided alice "$id")
say "request status: $(jget 'd["status"]' <<<"$st")"
say "item state:     $(jget 'd["items"][0]["outcome"]["kind"]' <<<"$st")"
summarize "$st" | sed -E 's/^example: .*/example: <finding id>/'
[ "$(jget 'd["items"][0]["outcome"]["kind"]' <<<"$st")" = needs_review ] || fail "expected needs_review for the high finding"
say "A person decides in the web UI ($YARDLOCK_URL/requests/$id); the requester cannot."

say
say "OK: critical -> rejected by policy, high -> held for review"
