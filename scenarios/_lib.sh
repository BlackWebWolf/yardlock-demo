# Shared helpers for scenarios/NN-*.sh (sourced first). Not a scenario itself.
# shellcheck shell=bash
SCN_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$SCN_DIR/../scripts/lib.sh"
ensure_cli
EX_PREREQ=77   # exit code: a documented prerequisite of the stack is missing (not a wrong result)

say()  { printf '%s\n' "$*"; }
step() { printf '\n== %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
prereq() { printf 'PREREQUISITE MISSING: %s\nsee docs/yardlock-prerequisites.md and scenarios/README.md\n' "$*" >&2; exit "$EX_PREREQ"; }

# jget <python expr on d>: read JSON on stdin, print the expression.
jget() { python3 -I -c 'import json,sys; d=json.load(sys.stdin); print(eval(sys.argv[1]))' "$1"; }

# req_id <persona> <format> <name> <version> <feed> <reason>: file a request, print its id.
req_id() {
	local p=$1 f=$2 n=$3 v=$4 feed=$5 why=$6
	as "$p" yardlock request pkg "$f" "$n" "$v" --feed "$feed" --reason "$why" --json | jget 'd[0]["id"]'
}
# wait_decided <persona> <request-id> [seconds]: poll until the request is no longer scanning; print status JSON.
wait_decided() {
	local p=$1 id=$2 max=${3:-900} i out st=""
	for ((i = 0; i < max; i += 3)); do
		out=$(as "$p" yardlock status "$id" --json)
		st=$(printf '%s' "$out" | jget 'd["status"]')
		case $st in scanning | pending | quarantined) sleep 3 ;; *) printf '%s' "$out"; return 0 ;; esac
	done
	fail "request $id still $st after ${max}s"
}
# rotate <values...>: pick one by run id, so versions that must be new rotate between runs.
rotate() { local n=$(( 10#$(run_id | tail -c 3) % $# )); shift "$n"; echo "$1"; }
