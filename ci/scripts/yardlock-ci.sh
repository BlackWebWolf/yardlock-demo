#!/bin/sh
# Shared by ci/.gitlab-ci.yml and ci/github-actions/yardlock.yml. POSIX sh + the yardlock CLI + jq.
# CI only asks (Yardlock >= 0.3.0): a pipeline may diff, request, explain and read. It never promotes or decides:
# approvers (people, or promotion_mode: auto in the feeds file) move a request along its promotion chain.
#
#   yardlock-ci.sh diff    FEED          fail when a lockfile entry is not approved in FEED (merge request gate)
#   yardlock-ci.sh request FEED TARGET   request every lockfile entry FEED lacks, up to TARGET (sandbox: merge
#                                        requests; prod: protected branch, through the chain sandbox>staging>prod)
#
# Environment: YARDLOCK_URL, YARDLOCK_TOKEN (GitLab: the job's id_token; GitHub: the OIDC token, see the workflow),
# LOCKFILES (space separated; default: the demo's two lockfiles), YARDLOCK_WAIT (e.g. 20m: `request` then waits
# for the decision and exits 8/9 while undecided/not installable).
set -eu
LOCKFILES=${LOCKFILES:-"services/web/package-lock.json services/api/go.sum"}
cmd=${1:?usage: yardlock-ci.sh diff|request ...}
run_url=${CI_PIPELINE_URL:-${GITHUB_SERVER_URL:-}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID:-}}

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
	feed=${2:?usage: yardlock-ci.sh request FEED TARGET} target=${3:?usage: yardlock-ci.sh request FEED TARGET}
	wait=""
	[ -z "${YARDLOCK_WAIT:-}" ] || wait="--wait=$YARDLOCK_WAIT --exit-code"
	rc=0
	for f in $LOCKFILES; do
		n=$(yardlock diff "$f" --feed "$feed" --json | jq '[.entries[] | select(.status == "missing")] | length')
		if [ "$n" -eq 0 ]; then echo "$f: nothing to request in $feed"; continue; fi
		# One request per lockfile; Yardlock skips what is already approved or pending. --target names the last feed
		# to reach: without it a request goes through the chain to prod. The request link is in the output.
		# shellcheck disable=SC2086
		yardlock request "$f" --feed "$feed" --target "$target" --reason "CI $run_url: $f" $wait || rc=$?
	done
	exit $rc
	;;
*) echo "unknown command $cmd" >&2; exit 2 ;;
esac
