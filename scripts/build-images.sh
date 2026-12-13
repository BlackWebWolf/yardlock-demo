#!/usr/bin/env bash
# Build both images with base images pulled from Yardlock. Usage: scripts/build-images.sh [persona] [feed]
# Needs: approved base images/deps in the feed (scripts/bootstrap-apps.sh), a Docker daemon that trusts the
# Yardlock certificate for the registry host (see client-config/README.md; this script never edits daemon settings).
# Registry credentials go to a private DOCKER_CONFIG under .state; secrets reach the build as BuildKit secrets.
. "$(dirname "$0")/lib.sh"
persona=${1:-alice}; feed=${2:-sandbox}
tag=${IMAGE_TAG:-demo}
[ -n "${DOCKER_HOST:-}" ] || DOCKER_HOST=$(docker context inspect --format '{{.Endpoints.docker.Host}}'); export DOCKER_HOST
export DOCKER_CONFIG="$DEMO_STATE/docker"; mkdir -p "$DOCKER_CONFIG"
"$DEMO_DIR/client-config/render.sh" "$persona" "$feed"
cfg="$DEMO_STATE/client/$persona-$feed"; sec="$DEMO_STATE/build-secrets"; mkdir -p "$sec"; chmod 0700 "$sec"; umask 077
tok=$(cat "$cfg/token")
cp "$cfg/npmrc" "$sec/npmrc"
printf 'export GOPROXY=%s/%s/go GOFLAGS=-mod=mod\n' "$YARDLOCK_URL" "$feed" >"$sec/goenv"
printf '#!/bin/sh\nprintf "%s/\\n\\nAuthorization: Bearer %s\\n\\n"\n' "$YARDLOCK_URL" "$tok" >"$sec/goauth"
cp "${YARDLOCK_CA:-/etc/ssl/cert.pem}" "$sec/ca.crt"
printf '%s' "$tok" | docker login "$YARDLOCK_HOST" -u token --password-stdin >/dev/null
# --network host: the local stack's host name resolves to loopback, which a default build container cannot reach.
args=(--network host --build-arg "REGISTRY=$YARDLOCK_HOST" --build-arg "FEED=$feed"
      --secret "id=npmrc,src=$sec/npmrc" --secret "id=goenv,src=$sec/goenv" --secret "id=goauth,src=$sec/goauth" --secret "id=ca,src=$sec/ca.crt")
[ "$DEMO_MODE" = local ] || args=("${args[@]:2}")  # remote Yardlock is reachable by a normal build network
for n in web api; do
	DOCKER_BUILDKIT=1 docker build "${args[@]}" -f "$DEMO_DIR/images/Dockerfile.$n" -t "acme-shop-$n:$tag" "$DEMO_DIR"
done
