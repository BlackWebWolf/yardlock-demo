#!/bin/sh
# Shared by ci/.gitlab-ci.yml and ci/github-actions/yardlock.yml. POSIX sh + the yardlock CLI + jq.
#
#   yardlock-ci.sh diff    FEED            fail when a lockfile entry is not approved in FEED (merge request gate)
#   yardlock-ci.sh request FEED            file one request for every lockfile entry missing from FEED
#   yardlock-ci.sh promote FROM TO         promote every entry approved in FROM but not in TO (protected branch only)
#
# Environment: YARDLOCK_URL, YARDLOCK_TOKEN (GitLab: the job's id_token; GitHub: a static secret, see README), and
# LOCKFILES (space separated; default: the demo's two lockfiles).
set -eu
LOCKFILES=${LOCKFILES:-"services/web/package-lock.json services/api/go.sum"}
cmd=${1:?usage: yardlock-ci.sh diff|request|promote ...}

missing() { # missing FEED -> "format<TAB>name<TAB>version" per entry not approved in FEED (pending counts as missing)
	for f in $LOCKFILES; do
		yardlock diff "$f" --feed "$1" --json | jq -r '.entries[] | select(.status != "approved") | [.format,.package,.version] | @tsv' || true
	done
}

case "$cmd" in
diff)
	rc=0
	for f in $LOCKFILES; do
		echo "== $f against feed $2"
		yardlock diff "$f" --feed "$2" || rc=1
	done
	exit $rc
	;;
request)
	for f in $LOCKFILES; do
		n=$(yardlock diff "$f" --feed "$2" --json | jq '[.entries[] | select(.status == "missing")] | length')
		if [ "$n" -eq 0 ]; then echo "$f: nothing to request in $2"; continue; fi
		# One request per lockfile; Yardlock skips what is already approved or pending. The link is in the output.
		yardlock request "$f" --feed "$2" --reason "CI ${CI_PIPELINE_URL:-${GITHUB_SERVER_URL:-}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID:-}}: $f"
	done
	;;
promote)
	from=$2 to=$3
	missing "$to" | while IFS="$(printf '\t')" read -r format name version; do
		[ -n "$name" ] || continue
		id=$(yardlock why "$format" "$name" "$version" --feed "$from" --json | jq -r --arg f "$from" \
			'select(any(.feeds[]?; .feed==$f and .state=="approved")) | .resolved.id // empty')
		if [ -z "$id" ]; then echo "skip $format $name $version: not approved in $from (request it on the merge request first)"; continue; fi
		echo "promote $format $name $version -> $to"
		yardlock promote "$id" --to "$to" --reason "CI promotion from ${CI_COMMIT_SHORT_SHA:-${GITHUB_SHA:-local}}"
	done
	;;
*) echo "unknown command $cmd" >&2; exit 2 ;;
esac
