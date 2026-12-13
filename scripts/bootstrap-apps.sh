#!/usr/bin/env bash
# Request everything the demo apps need as alice on feed sandbox (target sandbox, so the request stops there), wait
# for the decision, then install and build for real: npm ci (services/web), go build (services/api), raw tool fetch
# (services/tools), docker build (images/). Idempotent: re-requesting approved versions is a no-op.
# Needs yardlock >= 0.3.0 (request <Dockerfile> with Yardlock FROM lines, --target, --wait, --exit-code).
# A request that needs a human (scan findings, see `yardlock status <id> --findings`) is reported, never approved
# here: an approver such as bob decides, then re-run. Exit 3 = waiting for an approver, 4 = rejected.
# Usage: scripts/bootstrap-apps.sh [web] [api] [tools] [images]   (default: all; env: PERSONA=alice FEED=sandbox WAIT=10m)
. "$(dirname "$0")/lib.sh"
. "$DEMO_DIR/scenarios/infra-lib.sh"   # run_tool/gocmd: Go on macOS ignores SSL_CERT_FILE, so it runs in the stack's clients network
persona=${PERSONA:-alice}; feed=${FEED:-sandbox}; wait=${WAIT:-10m}
steps=${*:-web api tools images}
ensure_cli
"$DEMO_DIR/client-config/render.sh" "$persona" "$feed"
cfg="$DEMO_STATE/client/$persona-$feed"
. "$cfg/env.sh"   # NPM_CONFIG_USERCONFIG, GOPROXY, GOFLAGS, GOAUTH, YARDLOCK_TOKEN, YARDLOCK_FEED

pending=() rejected=()
# req <request args...>: file a request for the sandbox only and wait. 0 approved, 8 still undecided (review), 9 refused.
req() {
	local rc=0
	# Idempotent: do not file a second request for what is approved (a repeated request for versions a person
	# approved after review stays pending, see docs/yardlock-prerequisites.md "0.3.0 re-run").
	if [ "$1" = pkg ]; then yardlock why "$2" "$3" "$4" --feed "$feed" --exit-code >/dev/null 2>&1 && { log "already approved: ${*:2}"; return 0; }
	else yardlock diff "$1" --feed "$feed" >/dev/null 2>&1 && { log "already approved: ${1##*/}"; return 0; }; fi
	yardlock request "$@" --feed "$feed" --target "$feed" --reason "yardlock-demo apps" --wait="$wait" --exit-code || rc=$?
	case $rc in 0) ;; 8) pending+=("$*") ;; 9) rejected+=("$*") ;; *) die "request failed (exit $rc): $*" ;; esac
	return 0
}
want() { [[ " $steps " == *" $1 "* ]]; }
dockerfile() {  # a copy whose ARG REGISTRY default is this server's host, which `request <Dockerfile>` maps to the upstream name
	mkdir -p "$DEMO_STATE/req"
	sed "s|^ARG REGISTRY=.*|ARG REGISTRY=$YARDLOCK_HOST|" "$DEMO_DIR/images/Dockerfile.$1" >"$DEMO_STATE/req/Dockerfile.$1"
	echo "$DEMO_STATE/req/Dockerfile.$1"
}
unapproved() { [[ " ${pending[*]:-} ${rejected[*]:-} " == *"$1"* ]]; }

want web && { log "web: request package-lock.json"; req "$DEMO_DIR/services/web/package-lock.json"; }
want api && { log "api: request go.sum"; req "$DEMO_DIR/services/api/go.sum"; }
want tools && { log "tools: request raw jq 1.7.1"; req pkg raw jqlang/jq 1.7.1; }
want images && for n in web api; do log "images: request images/Dockerfile.$n"; req "$(dockerfile $n)"; done

if want web; then
	if unapproved package-lock.json; then log "web: skipped, not approved"; else
		log "web: npm ci through Yardlock"
		(cd "$DEMO_DIR/services/web" && npm ci --ignore-scripts --cache "$DEMO_STATE/npm-cache" && npm run build)
	fi
fi
if want api; then
	if unapproved go.sum; then log "api: skipped, not approved"; else
		log "api: go build through Yardlock"
		export GOMODCACHE="$DEMO_STATE/gomod" GOCACHE="$DEMO_STATE/gocache" GOPATH="$DEMO_STATE/gopath" GOTOOLCHAIN=local
		RUN_TOOL_ENV="GOAUTH GOPROXY GOFLAGS GOMODCACHE GOCACHE GOPATH GOTOOLCHAIN YARDLOCK_TOKEN"
		(cd "$DEMO_DIR/services/api" && gocmd go build -o api . && ls -l api)
	fi
fi
want tools && { if unapproved jqlang/jq; then log "tools: skipped, not approved"; else log "tools: fetch and verify jq"; "$DEMO_DIR/services/tools/fetch.sh" "$feed"; fi; }
if want images; then
	if unapproved Dockerfile; then log "images: skipped, not approved"; else log "images: docker build"; "$DEMO_DIR/scripts/build-images.sh" "$persona" "$feed"; fi
fi

[ ${#rejected[@]} = 0 ] || { log "REJECTED by policy (change the dependency, see status --findings): ${rejected[*]}"; exit 4; }
[ ${#pending[@]} = 0 ] || { log "NOT DONE, waiting for an approver: ${pending[*]}"; exit 3; }
log "apps bootstrap done"
