# Helpers shared by scenarios 08-11 (sourced after scripts/lib.sh). Not a scenario itself.

# yl_json <field-path>: tiny JSON reader via python3 (e.g. state of the first feed).
feed_state() { # feed_state <format> <name> <version> <feed>  -> approved|pending|unknown|rejected|revoked...
	as alice yardlock why "$1" "$2" "$3" --feed "$4" --json | python3 -c 'import sys,json; print(json.load(sys.stdin)["feeds"][0]["state"])'
}

# client_env <persona> <feed>: write the client config with `yardlock setup` (client-config/render.sh) and source its
# exports (NPM_CONFIG_USERCONFIG, GOPROXY, GOFLAGS, GOAUTH, TF_CLI_CONFIG_FILE, YARDLOCK_TOKEN); sets $CLIENT_DIR.
client_env() {
	CLIENT_DIR="$DEMO_STATE/client/$1-$2"
	"$DEMO_DIR/client-config/render.sh" "$1" "$2" >/dev/null 2>&1
	. "$CLIENT_DIR/env.sh"
}

# needs_human <request-id>: true when nothing is scanning any more and at least one item waits for a decision.
needs_human() {
	as alice yardlock status "$1" --json | python3 -c '
import sys, json
d = json.load(sys.stdin); d = d[0] if isinstance(d, list) else d
st = [(i.get("outcome") or {}).get("kind") for i in d["items"] if i["status"] == "pending"]
sys.exit(0 if st and all(k == "needs_review" for k in st) else 1)'
}

# ensure_approved <format> <name> <version> <feed> [approver]
# Requests the version as alice (target = the feed, so the request stops there), waits for the decision with
# `status --wait --exit-code`, and has <approver> approve it when the policy sends it to review (the reason names
# the findings: only call this for versions whose review is justified). Idempotent: returns at once when approved.
ensure_approved() {
	local fmt=$1 name=$2 ver=$3 feed=$4 approver=${5:-bob} st i rid rc
	st=$(feed_state "$fmt" "$name" "$ver" "$feed")
	[ "$st" = approved ] && return 0
	case $st in rejected | revoked) die "$fmt $name@$ver is $st in $feed" ;; esac
	if [ "$st" = pending ]; then
		rid=$(as alice yardlock why "$fmt" "$name" "$ver" --feed "$feed" --json | python3 -c 'import sys,json; r=json.load(sys.stdin)["feeds"][0]; print(r.get("request_id") or "")')
	fi
	if [ -z "${rid:-}" ]; then
		rid=$(as alice yardlock request pkg "$fmt" "$name" "$ver" --feed "$feed" --target "$feed" --reason "demo: $fmt $name $ver" | awk 'NR==2{print $1}')
	fi
	echo "$rid" >"$DEMO_STATE/rid-$(echo "$fmt-$name-$ver-$feed" | tr '/:' '__')"
	for i in $(seq 1 40); do
		rc=0; as alice yardlock status "$rid" --wait=30s --exit-code >/dev/null 2>&1 || rc=$?
		case $rc in
		0) return 0 ;;
		9) die "$fmt $name@$ver was refused: yardlock status $rid --findings" ;;
		8) if needs_human "$rid"; then
			log "request $rid needs a human decision (scan findings: yardlock status $rid --findings); $approver decides"
			as "$approver" yardlock approve "$rid" --reason "${APPROVE_REASON:-demo: findings reviewed, accepted for the demo}" --feed "$feed" >/dev/null || true
		fi ;;
		*) die "status $rid failed (exit $rc)" ;;
		esac
	done
	die "$fmt $name@$ver not approved in $feed in time"
}

# Replace the stack's host name by yardlock.example.com in captured output (never commit the real one).
scrub() { sed -e "s#${YARDLOCK_HOST%%:*}#yardlock.example.com#g" -e "s#yardlock\\.example\\.com:[0-9]*#yardlock.example.com#g" -e 's#/requests/[0-9][0-9]*#/requests/<id>#g'; }

# run_tool <image> <cmd...>
# Go, Terraform and Helm on macOS verify TLS with the system keychain and ignore SSL_CERT_FILE, so a local-stack
# CA that is (deliberately) not installed system-wide is not trusted there. In local mode the tool therefore runs
# in a container on the stack's client network (reaches only the gateway, trusts only the stack CA), with the
# demo directory mounted at the same path. In remote mode (a real CA) it runs natively.
# Variables listed in RUN_TOOL_ENV are passed through (names only; values come from the caller's environment).
CLIENTS_IMAGE=${CLIENTS_IMAGE:-yardlock-clients:local}          # terraform, helm, crane (built by the stack)
GO_IMAGE=${GO_IMAGE:-golang:1.26-bookworm@sha256:3b99e9aac875be108f84977411858dff8155b1ee26f154a4c025139f7b3353ff}
RUN_TOOL_ENV=${RUN_TOOL_ENV:-}
RUN_TOOL_SET=${RUN_TOOL_SET:-}
run_tool() {
	local image=$1; shift
	if [ "$DEMO_MODE" != local ]; then "$@"; return; fi
	local args=() v
	docker image inspect "$image" >/dev/null 2>&1 || docker pull -q "$image" >/dev/null
	for v in $RUN_TOOL_ENV; do args+=(-e "$v"); done
	for v in $RUN_TOOL_SET; do args+=(-e "$v"); done   # K=V pairs set inside the container only
	docker run --rm -i --network "${YARDLOCK_CLIENTS_NETWORK:-yardlock-local_clients}" \
		-u "$(id -u):$(id -g)" -e HOME=/tmp/home -e SSL_CERT_FILE=/ca.crt -v "$YARDLOCK_CA:/ca.crt:ro" \
		-v "$DEMO_DIR:$DEMO_DIR" -w "$PWD" ${args[@]+"${args[@]}"} --entrypoint "$1" "$image" "${@:2}"
}
gocmd() { run_tool "$GO_IMAGE" "$@"; }

# request_id_of <format> <name> <version> <feed>: the request recorded the first time ensure_approved filed it.
request_id_of() { cat "$DEMO_STATE/rid-$(echo "$1-$2-$3-$4" | tr '/:' '__')" 2>/dev/null || true; }
