#!/usr/bin/env bash
# Build both images with base images pulled from Yardlock. Usage: scripts/build-images.sh [persona] [feed]
# Needs: approved base images/deps in the feed (scripts/bootstrap-apps.sh), a Docker daemon that trusts the
# Yardlock certificate for the registry host (see client-config/README.md; this script never edits daemon settings).
# Registry credentials go to a private DOCKER_CONFIG under .state; secrets reach the build as BuildKit secrets.
. "$(dirname "$0")/lib.sh"
persona=${1:-alice}; feed=${2:-sandbox}
tag=${IMAGE_TAG:-demo}
[ -n "${DOCKER_HOST:-}" ] || DOCKER_HOST=$(docker context inspect --format '{{.Endpoints.docker.Host}}'); export DOCKER_HOST
# A private DOCKER_CONFIG hides the CLI plugins (buildx) the user's config points at: keep their directory.
plugdir=$(docker info --format '{{range .ClientInfo.Plugins}}{{.Path}}{{"\n"}}{{end}}' 2>/dev/null | sed -n 's#/docker-buildx$##p' | head -1)
export DOCKER_CONFIG="$DEMO_STATE/docker"; mkdir -p "$DOCKER_CONFIG"
[ -z "$plugdir" ] || printf '{"cliPluginsExtraDirs":["%s"]}\n' "$plugdir" >"$DOCKER_CONFIG/config.json"
"$DEMO_DIR/client-config/render.sh" "$persona" "$feed"
cfg="$DEMO_STATE/client/$persona-$feed"; sec="$DEMO_STATE/build-secrets"; mkdir -p "$sec"; chmod 0700 "$sec"; umask 077
. "$cfg/env.sh"   # files written by `yardlock setup`: npmrc and goauth refer to ${YARDLOCK_TOKEN}, which a build does not have
tok=$YARDLOCK_TOKEN
# npm: setup's npmrc with the token filled in and the CA path of the build container
sed -e "s|\${YARDLOCK_TOKEN}|$tok|" -e 's|^cafile=.*|cafile=/run/ca.crt|' "$cfg/npmrc" >"$sec/npmrc"
# go: the exports setup printed (GOPROXY, GOFLAGS) plus the token the GOAUTH helper reads; the helper is setup's
{ grep -E '^export (GOPROXY|GOFLAGS)=' "$cfg/env.sh"; echo "export YARDLOCK_TOKEN=$tok"; } >"$sec/goenv"
cp "$cfg/goauth" "$sec/goauth"
cp "${YARDLOCK_CA:-/etc/ssl/cert.pem}" "$sec/ca.crt"
printf '%s' "$tok" | docker login "$YARDLOCK_HOST" -u token --password-stdin >/dev/null
# --network host: the local stack's host name resolves to loopback, which a default build container cannot reach.
args=(--network host --build-arg "REGISTRY=$YARDLOCK_HOST" --build-arg "FEED=$feed"
      --secret "id=npmrc,src=$sec/npmrc" --secret "id=goenv,src=$sec/goenv" --secret "id=goauth,src=$sec/goauth" --secret "id=ca,src=$sec/ca.crt")
[ "$DEMO_MODE" = local ] || args=("${args[@]:2}")  # remote Yardlock is reachable by a normal build network
# Pull the digest-pinned base images with the daemon first: its certs.d trust applies to `docker pull`, while the
# BuildKit built into dockerd does not read it for the token request, and uses a local image for a pinned FROM.
sed -n 's/^FROM \([^ ]*\).*/\1/p' "$DEMO_DIR"/images/Dockerfile.* | sort -u | sed -e "s|\${REGISTRY}|$YARDLOCK_HOST|" -e "s|\${FEED}|$feed|" |
	while read -r ref; do docker pull -q "$ref" >/dev/null && echo "pulled $ref" | sed "s|$YARDLOCK_HOST|<yardlock>|"; done
for n in web api; do
	DOCKER_BUILDKIT=1 docker build "${args[@]}" -f "$DEMO_DIR/images/Dockerfile.$n" -t "acme-shop-$n:$tag" "$DEMO_DIR"
done
