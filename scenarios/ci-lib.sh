# Helpers shared by scenarios 03, 04, 05 and 13 (CI + approval flow). Source after scripts/lib.sh.
# shellcheck shell=bash

# Candidate pools: small npm packages without dependencies, all older than the 7d age gate. Each scenario owns its
# own pool, so a scenario never collides with another one. `fresh_pkg POOL` prints "name version" for the first pool
# entry Yardlock has never seen (never requested or fetched in any feed); that is how the scenarios stay re-runnable
# without resetting the stack. When a pool is exhausted the scenario asks for `make reset` (or extend the pool).
POOL_03="ms@2.1.3 wrappy@1.0.2 inherits@2.0.4 isarray@2.0.5 repeat-string@1.6.1 is-number@7.0.0 isobject@3.0.1 left-pad@1.3.0 concat-map@0.0.1 balanced-match@1.0.2"
POOL_04="ansi-regex@5.0.1 camelcase@6.3.0 escape-string-regexp@4.0.0 has-flag@4.0.0 color-name@1.1.4 depd@2.0.0 ee-first@1.1.1 media-typer@0.3.0 safe-buffer@5.2.1 yocto-queue@0.1.0"
POOL_13="array-flatten@1.1.1 fs.realpath@1.0.0 path-is-absolute@1.0.1 sprintf-js@1.0.3 strip-json-comments@3.1.1 p-try@2.2.0 is-fullwidth-code-point@3.0.0 bytes@3.1.2 negotiator@0.6.3 vary@1.1.2"
# Fresh releases for scenario 05 come from the registry at run time; these are the packages that release often.
POOL_05="typescript @types/node eslint prettier vite esbuild rollup zod axios dotenv commander chalk uuid nanoid tslib semver"

# fresh_pkg POOL [name@ver]: with an explicit "name@ver" (env SCENARIO_PKG in the scenarios) that entry is used as is, to
# resume a run whose scan was still queued (the scan worker is shared and can be minutes behind).
fresh_pkg() {
	local pool=$1 entry name ver known
	if [ -n "${2:-}" ]; then echo "${2%@*} ${2##*@}"; return 0; fi
	for entry in ${!pool}; do
		name=${entry%@*}; ver=${entry##*@}
		known=$(why_json alice "$name" "$ver" | jq -r .known)
		if [ "$known" = false ]; then echo "$name $ver"; return 0; fi
	done
	die "pool $pool is exhausted: every candidate is already known to Yardlock (reset the stack or extend the pool in ci-lib.sh)"
}

# why_json <persona> <name> <version> -> JSON on stdout
why_json() { as "$1" yardlock why npm "$2" "$3" --feed sandbox --feed staging --feed prod --json; }
# feed_state <name> <version> <feed>: approved|pending|rejected|revoked|unknown|requestable...
feed_state() { why_json alice "$1" "$2" | jq -r --arg f "$3" '(.feeds[]? | select(.feed==$f) | .state) // "none"'; }
version_id() { why_json alice "$1" "$2" | jq -r '.resolved.id // empty'; }
request_id() { why_json alice "$1" "$2" | jq -r --arg f "$3" '(.feeds[]? | select(.feed==$f) | .request_id) // empty'; }

# wait_state <name> <version> <feed> <state> [seconds]: poll until the feed state matches (scans take 10-60 s).
wait_state() {
	local i=0 max=${5:-3300} s
	while [ "$i" -lt "$max" ]; do
		s=$(feed_state "$1" "$2" "$3")
		[ "$s" = "$4" ] && return 0
		sleep 3; i=$((i+3))
	done
	die "timed out waiting for $1@$2 in $3 to become $4 (last state: $s)"
}
# wait_decidable: pending and the scan finished (item needs a person), via request status.
wait_review() {
	local rid=$1 i=0 st
	while [ "$i" -lt 3300 ]; do
		st=$(as alice yardlock status "$rid" | sed -nE '1s/^Request [0-9]+  (.*[^ ])  feeds=.*/\1/p')
		case "$st" in "in review") return 0;; esac
		sleep 3; i=$((i+3))
	done
	die "request $rid never reached review"
}

# expect_fail <description> <regex> <cmd...>: the command must exit non-zero and its output must match the regex.
expect_fail() {
	local desc=$1 re=$2 out rc=0; shift 2
	out=$("$@" 2>&1) || rc=$?
	[ "$rc" -ne 0 ] || die "$desc: expected a refusal, but the command succeeded: $out"
	printf '%s\n' "$out" | grep -Eq "$re" || die "$desc: refused, but not as expected (want /$re/): $out"
	printf '  refused: %s\n' "$(printf '%s' "$out" | grep -E "$re" | head -1 | cut -c1-200)"
}
proves() { printf '\nPROVES: %s\n' "$*"; }
step() { printf '\n== %s\n' "$*"; }

# npm_project <dir> <feed> <persona>: a throwaway npm project that installs through the feed as that persona.
npm_project() {
	mkdir -p "$1"
	printf '{"name":"demo-ci","version":"0.0.0","private":true}\n' >"$1/package.json"
	cat >"$1/.npmrc" <<RC
registry=$YARDLOCK_URL/$2/npm/
//$YARDLOCK_HOST/$2/npm/:_authToken=$(token "$3")
fund=false
audit=false
update-notifier=false
RC
	chmod 600 "$1/.npmrc"
}

# redact: stable output for the .expected.txt files: no host, ids, package names or timestamps.
# PKG_NAME/PKG_VER (set by the scenario) become <pkg>/<ver>; run `scenarios/capture.sh NN` to refresh the files.
redact() {
	PKG_NAME_RE=$(printf '%s' "${PKG_NAME:-__nopkg__}" | sed 's/[.]/\\./g')
	PKG_VER_RE=$(printf '%s' "${PKG_VER:-__nover__}" | sed 's/[.]/\\./g')
	sed -E \
		-e "s#${YARDLOCK_URL:-NOURL}#https://yardlock.example.com#g" \
		-e "s#${YARDLOCK_HOST:-NOHOST}#yardlock.example.com#g" \
		-e "s#${PKG_NAME_RE:-__nopkg__}#<pkg>#g" \
		-e "s#${PKG_VER_RE:-__nover__}#<ver>#g" \
		-e "s#(requests/)[0-9]+#\1<id>#g" \
		-e 's#(Request |request |Request: |status )[0-9]+#\1<id>#g' \
		-e 's#(version |item |Version |ID )[0-9]{2,}#\1<id>#g' \
		-e 's#^[0-9]+  #<id>  #' \
		-e 's#[0-9]{4}-[0-9]{2}-[0-9]{2}([T ][0-9:.]+Z?)?#<date>#g' \
		-e 's#[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z#<time>#g' \
		-e 's#checked: .*#checked: <per-scanner verdicts>#' \
		-e 's#/[A-Za-z0-9_.-]*\.tgz#/<file>.tgz#g'
}
# say: print through redact (the one place scenario output is produced)
say() { printf '%s\n' "$*" | redact; }
# sh_out: run a command, show its (redacted) output, never fail the script here. Result code in $RC.
RC=0
show() { local out; out=$("$@" 2>&1) && RC=0 || RC=$?; printf '%s\n' "$out" | redact; }

# ensure_request <name> <ver> <reason> <feed>...: file the request unless the version is already pending or approved
# in every given feed (re-requesting rescans, and the shared scan worker queues are long). Prints the request table.
ensure_request() {
	local name=$1 ver=$2 reason=$3 f s need=0 args=(); shift 3
	for f in "$@"; do
		s=$(feed_state "$name" "$ver" "$f")
		case "$s" in pending|approved) ;; *) need=1 ;; esac
		args+=(--feed "$f")
	done
	if [ "$need" = 0 ]; then say "request for $name@$ver already filed (resumed run)"; return 0; fi
	as alice yardlock request pkg npm "$name" "$ver" "${args[@]}" --reason "$reason" | redact
}
