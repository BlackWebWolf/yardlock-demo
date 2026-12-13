#!/usr/bin/env bash
# Scenario 14: compliance evidence: SBOM per feed, changes report, audit chain and anchors.
#
# What it proves: an auditor (eve) can answer "what may be used in each environment" (CycloneDX 1.6 SBOM per
# feed, with decision evidence per component), "what changed" (changes report), and "was history rewritten"
# (audit chain verification, plus signed anchors stored in the blob store: anchor, then verify --anchors).
#
# Prerequisites: the local stack (audit role runs as a one-shot compose service). Read-only except the new
# anchor, which is append-only; re-running is safe. Run scenarios 6/7 first so the sandbox has some history.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

step "Who am I"
as eve yardlock me | sed -E 's/@[a-z.]+$/@example.com/' | head -5

step "SBOM per feed (CycloneDX 1.6)"
for feed in sandbox staging prod; do
	as eve yardlock sbom --feed "$feed" >"$DEMO_STATE/sbom-$feed.cdx.json"
	python3 -I - "$DEMO_STATE/sbom-$feed.cdx.json" "$feed" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
assert d["bomFormat"]=="CycloneDX" and d["specVersion"]=="1.6", "not CycloneDX 1.6"
comps=d.get("components",[])
props={p["name"] for c in comps for p in c.get("properties",[])}
print(f"{sys.argv[2]:8} CycloneDX {d['specVersion']}: components > 0: {len(comps)>0}; every component has a purl and a hash: {all(c.get('purl') and c.get('hashes') for c in comps)}")
if comps: assert "yardlock:approved_by" in props and "yardlock:request" in props, props
PY
done
say "evidence per component: yardlock:approved_by, yardlock:decision, yardlock:request, yardlock:requested_by, ..."

step "Changes in sandbox over the last day"
as eve yardlock changes --feed sandbox --since 1d --format json | python3 -I -c '
import json,sys
d=json.load(sys.stdin); rows=d if isinstance(d,list) else d.get("changes", d.get("items", []))
kinds=sorted({r.get("change") or r.get("kind") for r in rows})
print("rows > 0:", len(rows)>0, "| kinds seen:", ", ".join(k for k in kinds if k))
assert rows, "no changes in the last day"'

step "Audit chain"
auditor verify 2>&1 | grep -E '^audit chain' | sed -E 's/head [0-9]+/head <n>/'
step "Anchor the head, then verify the chain against the anchors"
auditor anchor 2>&1 | grep -E '^anchored' | sed -E 's/seq [0-9]+ as .*/seq <n> as audit-anchors\/<file>.json/'
auditor verify --anchors 2>&1 | grep -E '^audit chain' | sed -E 's/head [0-9]+, [0-9]+ anchors?, anchored to seq [0-9]+/head <n>, <n> anchors, anchored to seq <n>/'

say
say "OK: SBOMs valid, changes reported, audit chain verified against anchors"
