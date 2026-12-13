#!/usr/bin/env bash
# Request everything the demo apps need as alice on feed sandbox, wait for auto-approval, then install and
# build for real: npm ci (services/web), go build (services/api), raw tool fetch (services/tools), docker
# build (images/). Idempotent: re-requesting approved versions is a no-op; downloads are verified, not repeated.
# Usage: scripts/bootstrap-apps.sh [--no-images]   (env: PERSONA=alice FEED=sandbox WAIT=900)
. "$(dirname "$0")/lib.sh"
persona=${PERSONA:-alice}; feed=${FEED:-sandbox}; wait_s=${WAIT:-900}
ensure_cli
export YARDLOCK_TOKEN; YARDLOCK_TOKEN=$(token "$persona") YARDLOCK_FEED=$feed
"$DEMO_DIR/client-config/render.sh" "$persona" "$feed"
cfg="$DEMO_STATE/client/$persona-$feed"
api() { curl -fsS ${YARDLOCK_CA:+--cacert "$YARDLOCK_CA"} -H "Authorization: Bearer $YARDLOCK_TOKEN" "$YARDLOCK_URL/api/v1/$1"; }

# request <args...>: file a request and wait until every item is approved (sandbox auto-approves clean versions).
# Returns 1 (and prints the request link) when a check flags items for human review (for example npm-heuristics
# warnings): an approver such as bob has to decide those; this script never approves anything itself.
request() {
	local out id deadline=$((SECONDS + wait_s)) st left
	out=$(yardlock request "$@" --feed "$feed" --reason "yardlock-demo apps" | tail -1) || die "request failed: $*"
	id=$(awk '{print $1}' <<<"$out")
	while :; do
		st=$(api "requests/$id")
		left=$(jq '[.items[] | select(.status != "approved")] | length' <<<"$st")
		[ "$left" = 0 ] && break
		if [ "$(jq -r .status <<<"$st")" = needs_review ]; then
			log "request $id: $left item(s) need an approver's decision: $(awk '{print $NF}' <<<"$out")"
			return 1
		fi
		[ $SECONDS -lt $deadline ] || die "request $id still has $left unapproved item(s) after ${wait_s}s"
		sleep 5
	done
	log "request $id approved ($*)"
}
pending=()
req() { request "$@" || pending+=("$*"); }

log "web: request package-lock.json"
req "$DEMO_DIR/services/web/package-lock.json"
log "api: request go.sum"
req "$DEMO_DIR/services/api/go.sum"
log "tools: request raw jq 1.7.1"
req pkg raw jqlang/jq 1.7.1
# Dockerfiles name the registry through build args, which `yardlock request <Dockerfile>` cannot expand
# (it would read the Yardlock host as an upstream), so request the pinned base images by digest.
log "images: request base images"
while read -r name digest; do req pkg oci "$name" "$digest"; done < <(
	sed -n 's/^FROM \${REGISTRY}\/\${FEED}\/\([^:@]*\)[^@]*@\(sha256:[a-f0-9]*\).*/\1 \2/p' "$DEMO_DIR"/images/Dockerfile.* | sort -u |
	awk '{n=$1; if (n !~ /^[^\/]*\./) {sub(/^library\//,"",n); n="docker.io/library/" n}; print n, $2}' )

log "web: npm ci through Yardlock"
if [[ " ${pending[*]:-} " == *package-lock.json* ]]; then log "web: skipped, waiting for review"; else (cd "$DEMO_DIR/services/web" && npm ci --ignore-scripts --userconfig "$cfg/npmrc" --cache "$DEMO_STATE/npm-cache" && npm run build); fi
log "api: go build through Yardlock"
(cd "$DEMO_DIR/services/api" && . "$cfg/goenv.sh" && GOMODCACHE="$DEMO_STATE/gomod" go build -o api .)
log "tools: fetch and verify jq"
"$DEMO_DIR/services/tools/fetch.sh" "$feed"
[ "${1:-}" = --no-images ] || { log "images: docker build"; "$DEMO_DIR/scripts/build-images.sh" "$persona" "$feed"; }

[ ${#pending[@]} = 0 ] || { log "NOT DONE, waiting for an approver: ${pending[*]}"; exit 3; }
log "apps bootstrap done"
