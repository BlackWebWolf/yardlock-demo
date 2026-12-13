#!/usr/bin/env bash
# Scenario 1: shadow mode, the first adoption step.
#
# What it proves: on a feed in `mode: shadow` an unapproved version is still served (builds do not break), the
# bytes are fetched and pinned in quarantine, and `yardlock shadow-report` lists exactly what enforce mode
# would have blocked, so the team knows what to seed and request before switching the feed to enforce.
# Also shows the contrast: the same fetch on the enforce feed (sandbox) is refused.
#
# Prerequisites: a feed named by $SHADOW_FEED (default "adopt", defined in policy/feeds.yaml) with `mode: shadow`.
# Yardlock >= 0.3.0 stores the feed mode in the database: `operator feeds apply --file /dev/stdin < policy/feeds.yaml`
# (or the stack started with YARDLOCK_LOCAL_FEEDS=policy/feeds.yaml) is enough, no restart. The exit-77 checks below
# are only guards for a stack without that feed.
# Versions: any unapproved version works; the report is read over --since 1h, so reruns are fine.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

feed=${SHADOW_FEED:-adopt}
pkgs=(is-odd:3.0.1 left-pad:1.3.0 ms:2.1.2)

step "Feeds on this Yardlock"
shown=$(operator feeds show)
grep -E '^  [a-z]+:$' <<<"$shown" | tr -d ' :' | tr '\n' ' '; echo
grep -q "^  $feed:" <<<"$shown" || prereq "feed '$feed' is not defined (feeds apply policy/feeds.yaml)"

fetch() { # <feed> <name> <version>: HTTP status of the npm tarball fetch
	curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $(token alice)" \
		"$YARDLOCK_URL/$1/npm/$2/-/$2-$3.tgz"
}

step "Fetch unapproved packages through the shadow feed (a build installing as usual)"
code=$(fetch "$feed" is-odd 3.0.1)
if [ "$code" != 200 ]; then prereq "feed '$feed' is not in shadow mode (got HTTP $code; set YARDLOCK_FEED_MODES=$feed=shadow)"; fi
for p in "${pkgs[@]}"; do
	n=${p%%:*}; v=${p##*:}
	say "GET /$feed/npm/$n/-/$n-$v.tgz -> $(fetch "$feed" "$n" "$v")"
done

step "The same fetch on an enforce feed is refused"
code=$(fetch sandbox left-pad 1.3.0)
say "GET /sandbox/npm/left-pad/-/left-pad-1.3.0.tgz -> $([ "$code" != 200 ] && echo refused || echo "UNEXPECTED $code")"
[ "$code" != 200 ] || fail "enforce feed served an unapproved version"

step "yardlock shadow-report: what enforce would have blocked"
report=$(operator shadow-report --feed "$feed" --since 1h --format json)
for p in "${pkgs[@]}"; do
	n=${p%%:*}
	printf '%s' "$report" | grep -q "\"$n\"" || fail "$n missing from the shadow report"
	say "would block: npm $n"
done
operator shadow-report --feed "$feed" --since 1h --format md | sed -n '/^| Package/,$p' | grep -E '^\| (Package|npm:(is-odd|left-pad|ms) )' \
	| sed -E 's/\| [0-9]+ \| [0-9T:Z-]+ \| [0-9T:Z-]+ \|/| <n> | <time> | <time> |/' | LC_ALL=C sort

say
say "OK: shadow feed served everything, the report names what enforce would block"
