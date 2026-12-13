# Sourced by every demo script. Works against the Yardlock local stack (default) or a remote Yardlock
# (YARDLOCK_URL + per-persona tokens in env). No real hosts or tokens live in this repo.
set -euo pipefail

DEMO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DEMO_STATE="${DEMO_STATE:-$DEMO_DIR/.state}"
mkdir -p "$DEMO_STATE" "$DEMO_DIR/.bin"
chmod 0700 "$DEMO_STATE"
export PATH="$DEMO_DIR/.bin:$PATH"

# A checkout of the yardlock repo (local stack + CLI source). Only needed in local mode.
YARDLOCK_REPO="${YARDLOCK_REPO:-$DEMO_DIR/../yardlock}"
YARDLOCK_LOCAL_STATE="${YARDLOCK_LOCAL_STATE_DIR:-$YARDLOCK_REPO/deploy/local/.state}"

if [ -n "${YARDLOCK_URL:-}" ] && [ "${DEMO_MODE:-}" != local ]; then
	DEMO_MODE=remote
else
	DEMO_MODE=local
	# The local stack's host name and port are chosen once and saved in its state (default yardlock.localhost:8443).
	_h=$(cat "$YARDLOCK_LOCAL_STATE/hostname" 2>/dev/null || echo yardlock.localhost)
	_p=$(cat "$YARDLOCK_LOCAL_STATE/public_port" 2>/dev/null || echo 8443)
	if [ "$_p" = 443 ]; then export YARDLOCK_URL="https://$_h"; else export YARDLOCK_URL="https://$_h:$_p"; fi
	unset _h _p
	# Trust only the local stack's CA, for every client (node, go, terraform, helm, curl).
	export YARDLOCK_CA="$YARDLOCK_LOCAL_STATE/ca.crt"
	export NODE_EXTRA_CA_CERTS="$YARDLOCK_CA" SSL_CERT_FILE="$YARDLOCK_CA" CURL_CA_BUNDLE="$YARDLOCK_CA"
fi
YARDLOCK_HOST="${YARDLOCK_URL#https://}"
export YARDLOCK_HOST DEMO_MODE

log() { printf '==> %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# token <persona>: alice bob carol dana eve. Env <PERSONA>_TOKEN wins; else the local stack's tokens.env.
token() {
	local var
	var=$(echo "$1" | tr '[:lower:]' '[:upper:]')_TOKEN
	if [ -n "${!var:-}" ]; then echo "${!var}"; return; fi
	[ "$DEMO_MODE" = local ] || die "set $var for the remote Yardlock"
	sed -n "s/^${var}=//p" "$YARDLOCK_LOCAL_STATE/tokens.env"
}

# as <persona> <cmd...>: run a command with YARDLOCK_TOKEN of that persona.
as() { local p=$1; shift; YARDLOCK_TOKEN=$(token "$p") "$@"; }

# yl: the yardlock CLI, built once from the yardlock checkout into .bin (or found on PATH).
ensure_cli() {
	if ! command -v yardlock >/dev/null; then
		log "building the yardlock CLI from $YARDLOCK_REPO"
		(cd "$YARDLOCK_REPO" && CGO_ENABLED=0 go build -o "$DEMO_DIR/.bin/yardlock" ./cmd/yardlock)
	fi
}

# stack <compose args...>: docker compose of the local Yardlock stack (yardlock repo's deploy/local).
stack() {
	[ "$DEMO_MODE" = local ] || die "this step needs the local stack (run the server-side command where your Yardlock runs)"
	# The demo's feeds (with the shadow feed `adopt`) and policy replace the stack's defaults (yardlock >= 0.3.0).
	( export YARDLOCK_LOCAL_FEEDS="${YARDLOCK_LOCAL_FEEDS:-$DEMO_DIR/policy/feeds.yaml}" \
		YARDLOCK_LOCAL_POLICY="${YARDLOCK_LOCAL_POLICY:-$DEMO_DIR/policy/policy.yaml}"
	  . "$YARDLOCK_REPO/deploy/local/lib.sh" && dc "$@" )
}
# operator <args...>: a server command with the gateway's config (feeds show|apply, shadow-report).
operator() { stack exec -T gateway /usr/local/bin/yardlock "$@"; }
# auditor <args...>: audit verify|anchor with the audit role.
auditor() { stack run --rm -T audit audit "$@"; }

# Unique-but-stable suffix per demo run, for things that must rotate (see scenarios/README.md).
run_id() { [ -s "$DEMO_STATE/run-id" ] || date -u +%Y%m%d%H%M%S >"$DEMO_STATE/run-id"; cat "$DEMO_STATE/run-id"; }
