#!/usr/bin/env bash
# Client configuration for one persona and feed, written by `yardlock setup` into .state/client/<persona>-<feed>/
# (untracked, mode 0700): npmrc, goauth, terraformrc, plus env.sh (the exports setup prints, and the token) and
# setup.txt (the full output: helm, docker and containerd lines). Nothing here is hand-written config any more:
# https://github.com/BlackWebWolf/yardlock/blob/main/docs/cli.md#client-configuration-yardlock-setup
# Usage: client-config/render.sh <persona> <feed>
. "$(dirname "$0")/../scripts/lib.sh"
ensure_cli
persona=${1:?usage: render.sh <persona> <feed>}; feed=${2:?usage: render.sh <persona> <feed>}
out="$DEMO_STATE/client/$persona-$feed"
mkdir -p "$out"; chmod 0700 "$DEMO_STATE/client" "$out"
umask 077
token "$persona" >"$out/token"; [ -s "$out/token" ] || die "no token for $persona"
# --ca only for the local stack (its CA is not publicly trusted); --repo/--modules are the demo's helm alias and
# terraform-module routing.
YARDLOCK_TOKEN=$(cat "$out/token") yardlock setup all --feed "$feed" --repo jetstack --modules ${YARDLOCK_CA:+--ca "$YARDLOCK_CA"} \
	--write --dir "$out" >"$out/setup.txt" 2>"$out/setup.log"
{ printf 'export YARDLOCK_TOKEN=%s YARDLOCK_FEED=%s\n' "$(cat "$out/token")" "$feed"; grep '^export ' "$out/setup.txt"; } >"$out/env.sh"
log "client config for $persona on $feed in $out (source env.sh; see setup.txt for helm/docker/containerd)"
